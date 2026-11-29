import 'dart:async';
import 'dart:collection';

import 'package:flutter/widgets.dart';

import '../../models/home_layout.dart';

enum HomeRefreshStatus { idle, loading, succeeded, failed }

/// Shares reads between automatic refresh, pull to refresh, and retries.
class HomeRefreshCoordinator extends ChangeNotifier {
  HomeRefreshCoordinator({this.maxConcurrent = 3}) : assert(maxConcurrent > 0);

  final int maxConcurrent;
  final _registrations = <HomeWidgetId, LinkedHashMap<Object, Future<void> Function()>>{};
  final _statuses = <HomeWidgetId, HomeRefreshStatus>{};
  final _snapshots = <HomeWidgetId, Object>{};
  final _requests = <HomeWidgetId, _HomeRefreshRequest>{};
  final _queue = Queue<_HomeRefreshRequest>();
  Object? _identity;
  int _generation = 0;
  final _runningIds = <HomeWidgetId>{};
  bool _disposed = false;

  HomeRefreshStatus statusOf(HomeWidgetId id) => _statuses[id] ?? HomeRefreshStatus.idle;

  int get generation => _generation;

  T? snapshotOf<T extends Object>(HomeWidgetId id) {
    final snapshot = _snapshots[id];
    return snapshot is T ? snapshot : null;
  }

  void saveSnapshot(HomeWidgetId id, Object snapshot, {int? generation}) {
    if (_disposed || (generation != null && generation != _generation)) return;
    _snapshots[id] = snapshot;
  }

  void setIdentity(Object identity) {
    if (identity == _identity) return;
    _identity = identity;
    _generation++;
    _snapshots.clear();
    for (final request in _queue) {
      request.completer.complete();
    }
    _queue.clear();
    _requests.clear();
    _statuses.clear();
    notifyListeners();
  }

  void invalidate(HomeWidgetId id) {
    _snapshots.remove(id);
    final request = _requests.remove(id);
    if (request != null && _queue.remove(request)) {
      request.completer.complete();
    }
    if (_statuses.remove(id) != null) notifyListeners();
  }

  void register(HomeWidgetId id, Object owner, Future<void> Function() action) {
    (_registrations[id] ??= LinkedHashMap())[owner] = action;
  }

  void unregister(HomeWidgetId id, Object owner) {
    _registrations[id]?.remove(owner);
    if (_registrations[id]?.isEmpty ?? false) _registrations.remove(id);
  }

  bool canRefresh(HomeWidgetId id) => _registrations.containsKey(id);

  Future<void> refresh(Iterable<HomeWidgetId> ids) async {
    if (_disposed) return;
    final pending = <Future<void>>[];
    for (final id in ids) {
      final current = _requests[id];
      if (current != null) {
        pending.add(current.completer.future);
      } else if (canRefresh(id)) {
        final request = _HomeRefreshRequest(id);
        _requests[id] = request;
        _queue.add(request);
        pending.add(request.completer.future);
        _statuses[id] = HomeRefreshStatus.loading;
      }
    }
    _pump();
    if (pending.isNotEmpty) notifyListeners();
    await Future.wait(pending);
  }

  void _pump() {
    // Old account requests still use a slot until they finish. A new request
    // for the same service waits so it cannot join the old account's fetch.
    for (var remaining = _queue.length;
        !_disposed && _runningIds.length < maxConcurrent && remaining > 0 && _queue.isNotEmpty;
        remaining--) {
      final request = _queue.removeFirst();
      if (_runningIds.contains(request.id)) {
        _queue.add(request);
        continue;
      }
      final action = _registrations[request.id]?.values.first;
      if (action == null) {
        _requests.remove(request.id);
        _statuses.remove(request.id);
        request.completer.complete();
        continue;
      }
      _runningIds.add(request.id);
      unawaited(_run(request, action));
    }
  }

  Future<void> _run(
    _HomeRefreshRequest request,
    Future<void> Function() action,
  ) async {
    var status = HomeRefreshStatus.succeeded;
    try {
      await action();
    } catch (_) {
      status = HomeRefreshStatus.failed;
    }
    _runningIds.remove(request.id);
    if (!_disposed && identical(_requests[request.id], request)) {
      _requests.remove(request.id);
      _statuses[request.id] = status;
      notifyListeners();
    }
    request.completer.complete();
    _pump();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final request in _queue) {
      request.completer.complete();
    }
    _queue.clear();
    _registrations.clear();
    _snapshots.clear();
    super.dispose();
  }
}

class _HomeRefreshRequest {
  _HomeRefreshRequest(this.id);

  final HomeWidgetId id;
  final completer = Completer<void>();
}

class HomeRefreshScope extends InheritedNotifier<HomeRefreshCoordinator> {
  const HomeRefreshScope({
    super.key,
    required HomeRefreshCoordinator coordinator,
    required super.child,
  }) : super(notifier: coordinator);

  static HomeRefreshCoordinator? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HomeRefreshScope>()?.notifier;
}
