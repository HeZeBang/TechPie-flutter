import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../utils/platform.dart';
import 'auth_service.dart';
import 'library_reservation_service.dart';
import 'storage_service.dart';
import 'third_party_auth_service.dart';

List<Map<String, Object>> buildLibrarySignInNotifications(
  Iterable<LibraryReservationRecord> records,
  DateTime now,
) {
  final items = <String, Map<String, Object>>{};
  for (final record in records) {
    final end = record.signInWindow.end;
    if (!record.awaitsSignIn || end == null) continue;
    final deadline = _campusInstant(record.date, end);
    if (deadline == null) continue;
    final fireAt = deadline.subtract(const Duration(minutes: 15));
    if (!fireAt.isAfter(now)) continue;
    items[record.id] = {
      'id': record.id,
      'fireAt': fireAt.millisecondsSinceEpoch,
      'expiresAt': deadline.millisecondsSinceEpoch,
      'title': '图书馆签到提醒',
      'body': [
        '${record.name}，请在 $end 前签到。',
        if (record.signInLocation case final location?) location,
      ].join('\n'),
    };
  }
  final sorted = items.values.toList()
    ..sort((a, b) => (a['fireAt']! as int).compareTo(b['fireAt']! as int));
  return sorted.take(48).toList(growable: false);
}

DateTime? _campusInstant(String reservationDate, String timeLabel) {
  final match = RegExp(
    r'^(?:(前一日|次日|\d{4}-\d{2}-\d{2}) )?(\d{2}:\d{2}(?::\d{2})?)$',
  ).firstMatch(timeLabel);
  if (match == null) return null;
  final datePart = match[1];
  if (datePart == '前一日' || datePart == '次日') {
    final instant = DateTime.tryParse('${reservationDate}T${match[2]}+08:00');
    return instant?.add(Duration(days: datePart == '前一日' ? -1 : 1));
  }
  return DateTime.tryParse('${datePart ?? reservationDate}T${match[2]}+08:00');
}

/// Mirrors the current library reservations into a separate OS notification
/// queue. The school is read only while TechPie is running.
final class LibrarySignInReminderService extends ChangeNotifier with WidgetsBindingObserver {
  LibrarySignInReminderService(this._storage, this._auth, this._bindings);

  static const _channel = MethodChannel('techpie/library_reminders');
  final StorageService _storage;
  final AuthService _auth;
  final ThirdPartyAuthService _bindings;
  final _cancelled = <String>{};
  Future<void> _nativeOperations = Future.value();
  String? _seenOwner;
  int _revision = 0;
  bool _started = false;
  bool _disposed = false;
  bool? _preciseDelivery;

  bool get supported => isAndroid() || isIos();
  bool get enabled => supported && _storage.librarySignInRemindersEnabled;
  bool get needsExactAlarmPermission => enabled && _preciseDelivery == false;
  String? get _owner => _storage.privacyAccepted && _auth.isLoggedIn && _bindings.hasIdsBinding
      ? _bindings.campusWebSession.owner
      : null;

  void start() {
    if (!supported || _started || _disposed) return;
    _started = true;
    _seenOwner = _owner;
    WidgetsBinding.instance.addObserver(this);
    _auth.addListener(_onIdentityChanged);
    _bindings.addListener(_onIdentityChanged);
    unawaited(synchronize());
  }

  void _onIdentityChanged() {
    final owner = _owner;
    if (owner == _seenOwner) return;
    _seenOwner = owner;
    _cancelled.clear();
    unawaited(synchronize());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && enabled) unawaited(synchronize());
  }

  Future<void> setEnabled(bool value) async {
    if (!supported || _disposed) return;
    await _storage.setLibrarySignInRemindersEnabled(value);
    if (_disposed) return;
    notifyListeners();
    if (value) await _invoke('requestPermission');
    await synchronize();
  }

  Future<void> synchronize() async {
    if (!supported || _disposed) return;
    final revision = ++_revision;
    final owner = enabled ? _owner : null;
    bool isCurrent() => !_disposed && _revision == revision;
    await _native(() async {
      if (!isCurrent() || _storage.librarySignInReminderOwner == owner) return;
      if (await _invoke('cancelAll')) {
        await _storage.setLibrarySignInReminderOwner(owner);
      }
    });
    if (!isCurrent() || owner == null || _storage.librarySignInReminderOwner != owner) return;
    if (isAndroid()) {
      final precise = await _invoke('canSchedulePrecisely');
      if (!isCurrent()) return;
      if (_preciseDelivery != precise) {
        _preciseDelivery = precise;
        notifyListeners();
      }
    }

    final school = LibraryReservationService(_bindings, auth: _auth);
    try {
      final records = <LibraryReservationRecord>[];
      for (var page = 1;; page++) {
        final result = await school.listReservations(history: false, page: page);
        if (!isCurrent()) return;
        records.addAll(result.records);
        if (!result.hasMore) break;
        if (page >= 20 || result.records.isEmpty) return;
      }
      final items = buildLibrarySignInNotifications(
        records.where((record) => !_cancelled.contains(record.id)),
        DateTime.now(),
      );
      await _native(() async {
        if (isCurrent()) await _invoke('schedule', {'items': items});
      });
    } on Exception {
      // Keep confirmed reminders when a school refresh fails.
    } finally {
      school.close();
    }
  }

  Future<void> reservationCancelled(String id) async {
    if (!enabled || _owner == null || _disposed) return;
    _cancelled.add(id);
    _revision++;
    await _native(() async {
      await _invoke('cancel', {'id': id});
    });
  }

  Future<void> clearOnLogout() async {
    if (!supported) return;
    _revision++;
    _cancelled.clear();
    await _native(() async {
      if (await _invoke('cancelAll')) await _storage.setLibrarySignInReminderOwner(null);
    });
  }

  Future<bool> preview() async {
    if (!kDebugMode || !enabled || _disposed) return false;
    return _invoke('preview', {
      'title': '图书馆签到提醒（测试）',
      'body': '这是一条测试通知。实际预约将在签到截止前提醒。',
    });
  }

  Future<void> openExactAlarmSettings() async {
    if (needsExactAlarmPermission) await _invoke('openAlarmSettings');
  }

  Future<void> _native(Future<void> Function() action) {
    final pending = _nativeOperations.then((_) => action());
    _nativeOperations = pending.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return pending;
  }

  Future<bool> _invoke(String method, [Map<String, Object>? arguments]) async {
    try {
      return await _channel.invokeMethod<bool>(method, arguments) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _revision++;
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
      _auth.removeListener(_onIdentityChanged);
      _bindings.removeListener(_onIdentityChanged);
    }
    super.dispose();
  }
}
