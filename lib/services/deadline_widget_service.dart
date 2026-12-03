import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../models/assignment.dart';
import '../models/assignment_overrides.dart';
import 'assignment_service.dart';

typedef OpenDeadlinesHandler = Future<void> Function();

/// Publishes display-only data; native widgets never receive account credentials.
class DeadlineWidgetService with WidgetsBindingObserver {
  DeadlineWidgetService(
    this._assignments, {
    MethodChannel? channel,
    DateTime Function()? now,
    bool enabled = true,
  })  : _channel = channel ?? const MethodChannel('techpie/deadline_widgets'),
        _enabled = enabled,
        _linux = !kIsWeb && defaultTargetPlatform == TargetPlatform.linux,
        _now = now ?? DateTime.now;

  final AssignmentService _assignments;
  final MethodChannel _channel;
  final DateTime Function() _now;
  final bool _linux;
  bool _enabled;
  bool get enabled => _enabled;

  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
    _lastPublished = null;
    await _publish();
  }

  OpenDeadlinesHandler? _handler;
  bool _pendingRoute = false;
  bool _dispatching = false;
  bool _disposed = false;
  bool _routesInitialized = false;
  bool _initialized = false;
  String? _lastPublished;
  Future<void> _writes = Future.value();

  /// Register the native route channel and consume any cold-launch widget tap
  /// before the first frame, performing zero secure-storage reads.
  void initializeRoutes() {
    if (_routesInitialized || _disposed) return;
    _routesInitialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openDeadlines') await _open();
    });
    unawaited(_consumeRoute());
  }

  void initialize() {
    if (_initialized || _disposed) return;
    _initialized = true;
    initializeRoutes();
    _assignments.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    _changed();
  }

  static List<Map<String, Object>> displayItems(
    Iterable<Assignment> assignments,
    bool Function(Assignment) completed,
    DateTime now,
  ) {
    int displayedDue(Assignment assignment) =>
        (assignment.due.isAfter(now) ? assignment.due : assignment.effectiveDue)
            .millisecondsSinceEpoch;
    final items = assignments
        .where((a) => !completed(a) && a.effectiveDue.isAfter(now))
        .toList()
      ..sort((a, b) {
        final order = displayedDue(a).compareTo(displayedDue(b));
        return order != 0
            ? order
            : AssignmentOverrides.keyFor(a).compareTo(AssignmentOverrides.keyFor(b));
      });
    return [
      for (final a in items)
        {
          'id': AssignmentOverrides.keyFor(a),
          // Schema v1 shares the assignment icon for all non-exam deadlines.
          'kind': a is CustomDeadline ? DeadlineKind.assignment.id : a.kind.id,
          'title': a.title,
          // Exam titles already name the course, so the line under them is
          // where to go — the same choice the Deadlines and Home pages make.
          'subtitle': switch (a) {
            ExamAssignment(:final location) => location.trim(),
            CustomDeadline(:final course, :final location) =>
              course.trim().isNotEmpty ? course.trim() : location.trim(),
            _ => a.course,
          },
          'dueAt': a.due.toUtc().millisecondsSinceEpoch / 1000,
          if (a.effectiveLateDue case final late? when late.millisecondsSinceEpoch > a.due.millisecondsSinceEpoch)
            'lateDueAt': late.toUtc().millisecondsSinceEpoch / 1000,
        },
    ];
  }

  static List<Map<String, Object>> _linuxItems(List<Map<String, Object>> items) {
    final result = <Map<String, Object>>[];
    final ids = <String>{};
    var bytes = 1024; // Reserve the envelope and list separators.
    num dueAt(Map<String, Object> item) => (item['lateDueAt'] ?? item['dueAt'])! as num;
    final chronological = List.of(items)..sort((a, b) {
      final order = dueAt(a).compareTo(dueAt(b));
      return order == 0 ? (a['id']! as String).compareTo(b['id']! as String) : order;
    });
    for (final item in chronological) {
      final id = item['id']! as String;
      // Keep the installed Linux extensions' strict five-field format.
      final due = dueAt(item);
      if (utf8.encode(id).length > 4096 || !ids.add(id) || due < 0 || due > 253402300799) continue;
      final row = <String, Object>{
        'id': id,
        'kind': item['kind']!,
        'title': String.fromCharCodes((item['title']! as String).runes.take(256)),
        'course': String.fromCharCodes((item['subtitle']! as String).runes.take(128)),
        'dueAt': due,
      };
      final size = utf8.encode(jsonEncode(row)).length + 1;
      if (bytes + size > 262144) break;
      result.add(row);
      bytes += size;
      if (result.length == 512) break;
    }
    return result;
  }

  void _changed() => unawaited(_publish());

  Future<void> _publish() async {
    final epoch = _assignments.identityEpoch;
    final ready = _enabled && (_linux || _assignments.hasCachedData);
    final display = _assignments.hasCachedData
        ? displayItems(
            _assignments.visibleAssignments,
            _assignments.isCompleted,
            _now(),
          )
        : <Map<String, Object>>[];
    final items = _linux ? _linuxItems(display) : display;
    final content = ready ? jsonEncode(items) : null;
    _writes = _writes.then((_) async {
      if (_disposed ||
          epoch != _assignments.identityEpoch ||
          ready != (_enabled && (_linux || _assignments.hasCachedData))) {
        return;
      }
      if (_lastPublished == content && content != null) return;
      try {
        if (!ready) {
          await _channel.invokeMethod<void>('clear');
        } else {
          await _channel.invokeMethod<void>(
            'publish',
            jsonEncode({
              'schemaVersion': 1,
              'writtenAt': _now().toUtc().millisecondsSinceEpoch / 1000,
              'items': items,
            }),
          );
        }
        _lastPublished = content;
      } on MissingPluginException {
        // Unsupported platforms keep using the regular deadlines page.
      } on PlatformException {
        // Retry on the next change/foreground event; never block the app.
      }
    });
    await _writes;
  }

  Future<void> flush() => _writes;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _disposed) return;
    _changed();
  }

  void setOpenHandler(OpenDeadlinesHandler handler) {
    _handler = handler;
    if (_pendingRoute) unawaited(_open());
  }

  void clearOpenHandler() => _handler = null;

  Future<void> _consumeRoute() async {
    try {
      if (await _channel.invokeMethod<bool>('consumePendingRoute') == true) {
        await _open();
      }
    } on MissingPluginException {
      // A missing native bridge does not delay app navigation.
    } on PlatformException {
      // Retry when a later native route event arrives.
    }
  }

  Future<void> _open() async {
    if (_disposed) return;
    if (_handler == null || _dispatching) {
      _pendingRoute = true;
      return;
    }
    _pendingRoute = false;
    _dispatching = true;
    try {
      await _handler!();
      try {
        await _channel.invokeMethod<void>('acknowledgePendingRoute');
      } on MissingPluginException {
        // Tests may dispatch without a native peer.
      } on PlatformException {
        // The destination is already visible.
      }
    } finally {
      _dispatching = false;
      if (_pendingRoute) unawaited(_open());
    }
  }

  void dispose() {
    _disposed = true;
    _handler = null;
    if (_routesInitialized) {
      _channel.setMethodCallHandler(null);
    }
    if (!_initialized) return;
    _assignments.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
  }
}
