import 'dart:async';
import 'dart:convert';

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
    for (final (index, date) in record.reservationDates.indexed) {
      if (!(index == 0 ? record.awaitsSignIn : record.canRemindOnLaterDays)) continue;
      final end = index == 0 ? record.signInWindow.end : record.dailySignInDeadline;
      if (end == null) continue;
      final deadline = _campusInstant(date, end);
      if (deadline == null) continue;
      final fireAt = deadline.subtract(const Duration(minutes: 15));
      if (!fireAt.isAfter(now)) continue;
      final campusDeadline = deadline.toUtc().add(const Duration(hours: 8));
      final deadlineDate =
          '${campusDeadline.year.toString().padLeft(4, '0')}-'
          '${campusDeadline.month.toString().padLeft(2, '0')}-'
          '${campusDeadline.day.toString().padLeft(2, '0')}';
      final id = '${record.id}:$deadlineDate';
      items.putIfAbsent(
        id,
        () => {
          'id': id,
          'fireAt': fireAt.millisecondsSinceEpoch,
          'expiresAt': deadline.millisecondsSinceEpoch,
          'title': '图书馆签到提醒',
          'body': [
            '${record.name}，请在 $end 前签到。',
            if (record.signInLocation case final location?) location,
          ].join('\n'),
        },
      );
    }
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
  LibrarySignInReminderService(
    this._storage,
    this._auth,
    this._bindings, {
    LibraryReservationService? reservationService,
    MethodChannel? channel,
  })  : _providedReservations = reservationService,
        _channel = channel ?? _defaultChannel;

  static const _defaultChannel = MethodChannel('techpie/library_reminders');
  final StorageService _storage;
  final AuthService _auth;
  final ThirdPartyAuthService _bindings;
  final LibraryReservationService? _providedReservations;
  final MethodChannel _channel;
  LibraryReservationService? _ownedReservations;
  LibraryReservationService get reservations =>
      _providedReservations ??
      (_ownedReservations ??= LibraryReservationService(_bindings, auth: _auth));
  final _cancelled = <String>{};
  Future<void> _nativeOperations = Future.value();
  Future<void>? _activeSync;
  DateTime? _lastReadAttempt;
  String? _seenOwner;
  int _revision = 0;
  bool _started = false;
  bool _disposed = false;
  bool _requestingPermission = false;
  bool _notificationPermissionDenied = false;
  bool? _preciseDelivery;

  bool get supported => isAndroid() || isIos() || isMacOs();
  bool get enabled => supported && _storage.librarySignInRemindersEnabled;
  bool get needsNotificationPermission => supported && _notificationPermissionDenied;
  bool get needsExactAlarmPermission => enabled && _preciseDelivery == false;
  String? get _owner {
    if (!_storage.privacyAccepted || !_auth.isLoggedIn || !_bindings.hasIdsBinding) {
      return null;
    }
    final ids = _bindings.idsAccount;
    if (ids == null) return null;
    final userId = _auth.session?.userId ?? '';
    final credentialId = ids.raw['idsCredentialId']?.toString() ?? '';
    return jsonEncode([
      userId,
      ids.account,
      ids.boundAt.toIso8601String(),
      credentialId,
    ]);
  }

  void start() {
    if (!supported || _started || _disposed) return;
    _started = true;
    _seenOwner = _owner;
    WidgetsBinding.instance.addObserver(this);
    _auth.addListener(_onIdentityChanged);
    _bindings.addListener(_onIdentityChanged);
    _bindings.idsNode.addListener(_onIdentityChanged);
    unawaited(synchronize());
  }

  void _onIdentityChanged() {
    final owner = _owner;
    if (owner == _seenOwner) return;
    _seenOwner = owner;
    _cancelled.clear();
    _lastReadAttempt = null;
    unawaited(synchronize(force: true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (enabled) {
      unawaited(synchronize());
    } else if (needsNotificationPermission && !_requestingPermission) {
      unawaited(_recheckNotificationPermission());
    }
  }

  Future<void> setEnabled(bool value) async {
    if (!supported || _disposed || _requestingPermission) return;
    if (value) {
      _requestingPermission = true;
      try {
        final granted = await _notificationPermission('requestPermission');
        if (_disposed) return;
        if (granted != null) _notificationPermissionDenied = !granted;
        if (granted != true) {
          notifyListeners();
          return;
        }
      } finally {
        _requestingPermission = false;
      }
    }
    await _storage.setLibrarySignInRemindersEnabled(value);
    if (_disposed) return;
    notifyListeners();
    await _synchronizeQueue(
      force: true,
      firstPage: null,
      checkPermission: false,
    );
  }

  Future<void> synchronize({
    bool force = false,
    LibraryReservationPageData? firstPage,
  }) =>
      _synchronizeQueue(
        force: force,
        firstPage: firstPage,
        checkPermission: true,
      );

  Future<void> _synchronizeQueue({
    required bool force,
    required LibraryReservationPageData? firstPage,
    required bool checkPermission,
  }) {
    if (!supported || _disposed) return Future.value();
    final active = _activeSync;
    if (active != null && !force && firstPage == null) return active;
    final operation = _synchronize(
      force: force,
      firstPage: firstPage,
      checkPermission: checkPermission,
    );
    _activeSync = operation;
    return operation.whenComplete(() {
      if (identical(_activeSync, operation)) _activeSync = null;
    });
  }

  Future<void> _synchronize({
    required bool force,
    required LibraryReservationPageData? firstPage,
    required bool checkPermission,
  }) async {
    final revision = ++_revision;
    bool isCurrent() => !_disposed && _revision == revision;
    await _bindings.deferredHydration;
    if (!isCurrent()) return;
    if (enabled &&
        checkPermission &&
        await _notificationPermission('permissionGranted') == false) {
      if (!isCurrent()) return;
      await _storage.setLibrarySignInRemindersEnabled(false);
      if (!isCurrent()) return;
      _notificationPermissionDenied = true;
      notifyListeners();
    }
    if (!isCurrent()) return;
    final owner = enabled ? _owner : null;
    await _native(() async {
      if (!isCurrent() || _storage.librarySignInReminderOwner == owner) return;
      if (await _invoke('cancelAll')) {
        await _storage.setLibrarySignInReminderOwner(owner);
      }
    });
    if (!isCurrent() || owner == null || _storage.librarySignInReminderOwner != owner) return;
    var preciseChanged = false;
    if (isAndroid()) {
      final precise = await _invoke('canSchedulePrecisely');
      if (!isCurrent()) return;
      if (_preciseDelivery != precise) {
        preciseChanged = true;
        _preciseDelivery = precise;
        notifyListeners();
      }
    }

    final lastAttempt = _lastReadAttempt;
    final now = DateTime.now();
    if (!force &&
        !preciseChanged &&
        firstPage == null &&
        lastAttempt != null &&
        now.difference(lastAttempt) < const Duration(minutes: 2)) {
      return;
    }
    _lastReadAttempt = now;
    try {
      final records = firstPage != null && !firstPage.hasMore
          ? firstPage.records
          : await reservations.currentReservations(firstPage: firstPage);
      if (!isCurrent() || _owner != owner) return;
      final items = buildLibrarySignInNotifications(
        records.where((record) => !_cancelled.contains(record.id)),
        DateTime.now(),
      );
      await _native(() async {
        if (isCurrent()) await _invoke('schedule', {'items': items});
      });
    } on Exception {
      // Keep confirmed reminders when a school refresh fails.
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
    _lastReadAttempt = null;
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

  Future<bool> openNotificationSettings() =>
      _invoke('openNotificationSettings');

  Future<void> _recheckNotificationPermission() async {
    final granted = await _notificationPermission('permissionGranted');
    if (!_disposed && !_requestingPermission && granted != null) {
      _setNotificationPermissionDenied(!granted);
    }
  }

  void _setNotificationPermissionDenied(bool denied) {
    if (_notificationPermissionDenied == denied) return;
    _notificationPermissionDenied = denied;
    notifyListeners();
  }

  Future<void> openExactAlarmSettings() async {
    if (needsExactAlarmPermission) await _invoke('openAlarmSettings');
  }

  Future<void> _native(Future<void> Function() action) {
    final pending = _nativeOperations.then((_) => action());
    _nativeOperations = pending.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return pending;
  }

  Future<bool?> _notificationPermission(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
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
    _ownedReservations?.close();
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
      _auth.removeListener(_onIdentityChanged);
      _bindings.removeListener(_onIdentityChanged);
      _bindings.idsNode.removeListener(_onIdentityChanged);
    }
    super.dispose();
  }
}
