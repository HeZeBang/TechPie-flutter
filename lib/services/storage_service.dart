import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
// NOTE: import the OHOS package, not the upstream `flutter_secure_storage`.
// Despite the name, `flutter_secure_storage_ohos` is a hard fork (declares
// `library flutter_secure_storage;` and ships its own FlutterSecureStorage
// class with OhosOptions) — it is NOT a federated platform implementation.
// Importing the upstream facade falls through to UNSUPPORTED_PLATFORM on OHOS
// and crashes at boot. Keep this import as-is on the OHOS branch.
import 'package:flutter_secure_storage_ohos/flutter_secure_storage_ohos.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/assignment.dart';
import '../models/assignment_overrides.dart';
import '../models/campus_identity.dart';
import '../models/course_table.dart';
import '../models/custom_course.dart';
import '../models/graduate_schedule.dart';
import '../models/home_layout.dart';
import '../models/ids_passkey.dart';
import '../models/oa_gym.dart';
import '../models/quick_shortcuts.dart';
import '../models/renew_status.dart';
import '../models/third_party_account.dart';
import '../models/user_session.dart';
import '../utils/secure_storage.dart';
import 'startup_trace.dart';
import 'sync_envelope.dart';

class StorageService {
  static const _sessionKey = 'user_session';
  static const _debugModeKey = 'debug_mode';
  static const _schoolNameKey = 'cached_school_name';
  static const _phoneKey = 'cached_phone';
  static const _themeModeKey = 'theme_mode';
  static const _colorSchemeKey = 'color_scheme';
  static const _useLocalhostKey = 'use_localhost';
  static const _syncEnabledKey = 'sync_enabled';
  static const _syncOwnerKey = 'sync_owner';
  static const _syncLastAtKey = 'sync_last_at';
  static const _syncMasterKeyKey = 'sync_master_key'; // secure storage
  static const _deviceIdKey = 'device_id';
  static const _hideCampusCardBalanceKey = 'hide_campus_card_balance';
  static const _desktopSidebarCollapsedKey = 'desktop_sidebar_collapsed';
  static const _scheduleViewModeKey = 'schedule_view_mode';
  static const _scheduleShowSaturdayKey = 'schedule_show_saturday';
  static const _scheduleShowSundayKey = 'schedule_show_sunday';
  static const _scheduleShowGhostCoursesKey = 'schedule_show_ghost_courses';
  static const _deadlinesShowAssignmentsKey = 'deadlines_show_assignments';
  static const _deadlinesShowExamsKey = 'deadlines_show_exams';
  static const _homeMobileLayoutKey = 'home_mobile_layout_v1';
  static const _homeDesktopLayoutKey = 'home_desktop_layout_v1';
  static const _proxyUrlKey = 'app_proxy_url';
  static const _proxyEnabledKey = 'app_proxy_enabled';

  final FlutterSecureStorage _secure;
  final SharedPreferences _prefs;

  StorageService(this._prefs)
      : _secure = appSecureStorage,
        hideCampusCardBalanceNotifier = ValueNotifier<bool>(
          _prefs.getBool(_hideCampusCardBalanceKey) ?? false,
        );

  final ValueNotifier<int> pinnedQuickFeaturesVersion = ValueNotifier<int>(0);
  final ValueNotifier<bool> hideCampusCardBalanceNotifier;

  /// Every secure read in the boot path goes through here so the trace can
  /// show both the key and the platform-channel cost. Values are never logged.
  Future<String?> _readSecure(String key) async {
    if (!startupTraceEnabled) return _secure.read(key: key);
    final watch = Stopwatch()..start();
    final value = await _secure.read(key: key);
    StartupTrace.mark('secure.read $key ${watch.elapsedMilliseconds}ms');
    return value;
  }

  String? get campusWebOwner => _prefs.getString('campus_web_owner');
  Future<void> setCampusWebOwner(String owner) => _prefs.setString('campus_web_owner', owner);

  List<String>? get pinnedQuickFeatureIds => _prefs.getStringList('pinned_quick_features');
  Future<void> setPinnedQuickFeatureIds(List<String> ids) async {
    await _prefs.setStringList('pinned_quick_features', pinnedShortcutIds(ids));
    pinnedQuickFeaturesVersion.value++;
  }

  HomeMobileLayout get homeMobileLayout =>
      HomeMobileLayout.decode(_prefs.getString(_homeMobileLayoutKey));
  Future<void> setHomeMobileLayout(HomeMobileLayout layout) =>
      _prefs.setString(_homeMobileLayoutKey, layout.encode());

  HomeDesktopLayout get homeDesktopLayout =>
      HomeDesktopLayout.decode(_prefs.getString(_homeDesktopLayoutKey));
  Future<void> setHomeDesktopLayout(HomeDesktopLayout layout) =>
      _prefs.setString(_homeDesktopLayoutKey, layout.encode());

  String _studyPlanKey(bool full) =>
      '${_campusCachePrefix}study_plan_${full ? 'catalog' : 'progress'}';

  Map<String, dynamic>? studyPlanCache(bool full) {
    final value = _prefs.getString(_studyPlanKey(full));
    if (value == null) return null;
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } catch (_) {}
    unawaited(clearStudyPlanCache(full));
    return null;
  }

  Future<void> saveStudyPlanCache(bool full, Map<String, dynamic> entry) =>
      _prefs.setString(_studyPlanKey(full), jsonEncode(entry));
  Future<void> clearStudyPlanCache(bool full) => _prefs.remove(_studyPlanKey(full));

  bool get islandEnabled => _prefs.getBool('island_enabled') ?? false;
  Future<void> setIslandEnabled(bool value) => _prefs.setBool('island_enabled', value);

  // Secure session storage
  Future<void> saveSession(UserSession session) async {
    await _secure.write(key: _sessionKey, value: jsonEncode(session.toJson()));
  }

  Future<UserSession?> loadSession() async {
    final raw = await _readSecure(_sessionKey);
    if (raw == null) return null;
    return UserSession.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  static const _emapCachePrefix = 'emap_cache_';
  static const _campusCachePrefix = 'campus_cache_';
  // One replaceable directory snapshot. Campus logout/unbind purges it with
  // the other campus_cache_ entries; it contains no web session credentials.
  static const _elrcDirectoryKey = '${_campusCachePrefix}elrc_directory_v1';
  String? get elrcDirectory => _prefs.getString(_elrcDirectoryKey);
  Future<void> saveElrcDirectory(String? data) => data == null
      ? _prefs.remove(_elrcDirectoryKey)
      : _prefs.setString(_elrcDirectoryKey, data);

  static const _activityVenueAttemptPrefix = '${_emapCachePrefix}activity_venue_attempts_';

  String? readEmapCache(String feature) => _prefs.getString('$_emapCachePrefix$feature');

  Future<void> writeEmapCache(String feature, String? value) => value == null
      ? _prefs.remove('$_emapCachePrefix$feature')
      : _prefs.setString('$_emapCachePrefix$feature', value);

  String? readActivityVenueAttempts(String owner) =>
      _prefs.getString('$_activityVenueAttemptPrefix$owner');

  Future<bool> writeActivityVenueAttempts(String owner, String value) =>
      _prefs.setString('$_activityVenueAttemptPrefix$owner', value);

  Future<bool> removeActivityVenueAttempts(String owner) =>
      _prefs.remove('$_activityVenueAttemptPrefix$owner');

  Future<void> clearActivityVenueAttempts() async {
    final keys = _prefs
        .getKeys()
        .where((k) => k.startsWith(_activityVenueAttemptPrefix))
        .toList();
    for (final key in keys) {
      await _prefs.remove(key);
    }
  }

  bool _isScheduleCacheKey(String key) =>
      key == _semestersKey ||
      key == _selectedSemesterKey ||
      key == 'schedule_campus_identity' ||
      key == 'graduate_schedule' ||
      key == 'graduate_schedule_v2' ||
      key == 'graduate_schedule_owner' ||
      key.startsWith('graduate_scheme_') ||
      key.startsWith(_courseTablePrefix) ||
      key.startsWith(_termBeginPrefix) ||
      key.startsWith('cached_course_table') ||
      key.startsWith('cached_term_begin');

  int _campusCacheEpoch = 0;
  int get campusCacheEpoch => _campusCacheEpoch;

  Future<void> clearCampusCaches({bool includeSchedule = true}) async {
    _campusCacheEpoch++;
    final keys = _prefs
        .getKeys()
        .where(
          (k) =>
              // Keep unresolved writes available to the same account after reauthentication.
              (k.startsWith(_emapCachePrefix) && !k.startsWith(_activityVenueAttemptPrefix)) ||
              k.startsWith(_campusCachePrefix) ||
              (includeSchedule && _isScheduleCacheKey(k)),
        )
        .toList();
    for (final key in keys) {
      await _prefs.remove(key);
    }
  }

  Future<void> clearSession() async {
    await _secure.delete(key: _sessionKey);
    await clearCampusCaches();
  }

  Future<void> saveIdsCandidate(String account, IdsPasskey credential) =>
      _secure.write(key: 'third_party_ids_pending', value: jsonEncode({'account': account, 'credential': credential.toJson()}));

  Future<({String account, IdsPasskey credential})?> loadIdsCandidate() async {
    final value = await _readSecure('third_party_ids_pending');
    if (value == null) return null;
    final json = jsonDecode(value) as Map<String, dynamic>;
    return (account: json['account'] as String, credential: IdsPasskey.fromJson((json['credential'] as Map).cast<String, dynamic>()));
  }

  Future<void> clearIdsCandidate() => _secure.delete(key: 'third_party_ids_pending');
  String? get idsBackedUpId => _prefs.getString('third_party_ids_backed_up_id');
  Future<void> markIdsBackedUp(String id) => _prefs.setString('third_party_ids_backed_up_id', id);

  List<SyncTombstone> loadThirdPartyTombstones() =>
      (jsonDecode(_prefs.getString('third_party_tombstones') ?? '[]') as List)
          .map((entry) => SyncTombstone.tryFromJson((entry as Map).cast<String, dynamic>()))
          .whereType<SyncTombstone>()
          .toList();
  Future<void> saveThirdPartyTombstones(List<SyncTombstone> tombstones) =>
      _prefs.setString('third_party_tombstones', jsonEncode(tombstones.map((t) => t.toJson()).toList()));

  // Secure third-party account storage (one secure key per platform)
  static const _thirdPartyKeyPrefix = 'third_party_';
  static const _legacyCampusIdsCheckedKey = 'legacy_campus_ids_checked_v1';
  static const _legacyCampusKeys = [
    '${_thirdPartyKeyPrefix}cpdaily',
    '${_thirdPartyKeyPrefix}egate',
  ];
  String _thirdPartyKey(ThirdPartyPlatform p) => '$_thirdPartyKeyPrefix${p.id}';

  Future<void> saveThirdPartyAccount(ThirdPartyAccount acc) async {
    await _secure.write(
      key: _thirdPartyKey(acc.platform),
      value: jsonEncode(acc.toJson()),
    );
  }

  Future<void> _purgeInvalidThirdPartySlot(ThirdPartyPlatform p) async {
    await _secure.delete(key: _thirdPartyKey(p));
    if (p != ThirdPartyPlatform.ids) {
      await clearRenewStatus(p.id);
      await saveNextRenewTimestamp(p.id, null);
    }
  }

  Future<ThirdPartyAccount?> loadThirdPartyAccount(ThirdPartyPlatform p) async {
    final raw = await _readSecure(_thirdPartyKey(p));
    if (raw == null) return null;
    try {
      final account = ThirdPartyAccount.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      if (account.platform != p) {
        await _purgeInvalidThirdPartySlot(p);
        return null;
      }
      return account;
    } catch (_) {
      await _purgeInvalidThirdPartySlot(p);
      return null;
    }
  }

  Future<List<ThirdPartyAccount>> loadAllThirdPartyAccounts() async {
    final accounts = await Future.wait(
      ThirdPartyPlatform.values.map(
        (platform) => platform == ThirdPartyPlatform.ids
            ? _loadIdsAccount()
            : loadThirdPartyAccount(platform),
      ),
    );
    return accounts.whereType<ThirdPartyAccount>().toList();
  }

  Future<ThirdPartyAccount?> _loadIdsAccount() async {
    var account = await loadThirdPartyAccount(ThirdPartyPlatform.ids);
    if (_prefs.getBool(_legacyCampusIdsCheckedKey) == true) return account;

    // New writes use ids. Probe the prior keys once for existing installs.
    if (account == null) {
      for (final legacyKey in _legacyCampusKeys) {
        final raw = await _readSecure(legacyKey);
        if (raw == null) continue;
        try {
          account = ThirdPartyAccount.fromJson(
            jsonDecode(raw) as Map<String, dynamic>,
          );
        } catch (_) {
          continue;
        }
        await saveThirdPartyAccount(account);
        await _secure.delete(key: legacyKey);
        break;
      }
    }
    await _prefs.setBool(_legacyCampusIdsCheckedKey, true);
    return account;
  }

  Future<void> clearThirdPartyAccount(ThirdPartyPlatform p) async {
    await _secure.delete(key: _thirdPartyKey(p));
    if (p == ThirdPartyPlatform.ids) {
      for (final key in _legacyCampusKeys) {
        await _secure.delete(key: key);
      }
      await clearCampusCaches(includeSchedule: false);
    }
  }

  Future<void> clearAllThirdPartyAccounts() async {
    for (final p in ThirdPartyPlatform.values) {
      await clearThirdPartyAccount(p);
    }
  }

  // Derived downstream cookies
  // CASTGC, persisted so cold start skips the SSO bounce. Keyed by node id.
  static const _derivedCookieKeyPrefix = 'derived_cookie_';

  Future<void> saveDerivedCookie(String nodeId, String cookie) async {
    await _secure.write(
      key: '$_derivedCookieKeyPrefix$nodeId',
      value: cookie,
    );
  }

  Future<String?> loadDerivedCookie(String nodeId) async {
    return _readSecure('$_derivedCookieKeyPrefix$nodeId');
  }

  Future<void> clearDerivedCookie(String nodeId) async {
    await _secure.delete(key: '$_derivedCookieKeyPrefix$nodeId');
  }

  Future<void> clearAllDerivedCookies() async {
    for (final id in const ['eams', 'elearning', 'egateApp', 'oa']) {
      await _secure.delete(key: '$_derivedCookieKeyPrefix$id');
    }
  }

  // Renew status (last attempt outcome per session-node id: ids,
  // gradescope, hydro, eams, elearning). Local-only UI signal, never synced.
  static const _renewStatusKeyPrefix = 'renew_status_';

  Future<void> saveRenewStatus(String nodeId, RenewStatus status) => _prefs.setString(
        '$_renewStatusKeyPrefix$nodeId',
        jsonEncode(status.toJson()),
      );

  RenewStatus? loadRenewStatus(String nodeId) {
    final raw = _prefs.getString('$_renewStatusKeyPrefix$nodeId');
    if (raw == null) return null;
    try {
      return RenewStatus.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearRenewStatus(String nodeId) =>
      _prefs.remove('$_renewStatusKeyPrefix$nodeId');

  // Session-node renewal schedule. Local-only runtime state; never synced.
  static const _nextRenewKeyPrefix = 'next_renew_';

  Future<void> saveNextRenewTimestamp(
    String nodeId,
    DateTime? timestamp,
  ) async {
    final key = '$_nextRenewKeyPrefix$nodeId';
    if (timestamp == null) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, timestamp.toIso8601String());
    }
  }

  DateTime? loadNextRenewTimestamp(String nodeId) {
    final raw = _prefs.getString('$_nextRenewKeyPrefix$nodeId');
    return raw == null ? null : DateTime.tryParse(raw);
  }

  /// Notifications are opt-in and never change the upstream release defaults.
  bool get spendingAlertsEnabled => _prefs.getBool('spending_alerts_enabled') ?? false;
  Future<void> setSpendingAlertsEnabled(bool value) => _prefs.setBool('spending_alerts_enabled', value);
  Future<void> reloadNotificationPreferences() => _prefs.reload();

  bool get classRemindersEnabled =>
      _prefs.getBool('class_reminders_enabled') ?? false;
  Future<void> setClassRemindersEnabled(bool value) =>
      _prefs.setBool('class_reminders_enabled', value);

  bool get librarySignInRemindersEnabled =>
      _prefs.getBool('library_sign_in_reminders_enabled') ?? false;
  Future<void> setLibrarySignInRemindersEnabled(bool value) =>
      _prefs.setBool('library_sign_in_reminders_enabled', value);

  String? get librarySignInReminderOwner =>
      _prefs.getString('library_sign_in_reminder_owner');
  Future<void> setLibrarySignInReminderOwner(String? owner) async {
    if (owner == null) {
      await _prefs.remove('library_sign_in_reminder_owner');
    } else {
      await _prefs.setString('library_sign_in_reminder_owner', owner);
    }
  }

  int get classReminderLeadMinutes {
    final raw = _prefs.getInt('class_reminder_lead_minutes') ?? 15;
    return const {10, 15, 20, 30}.contains(raw) ? raw : 15;
  }

  Future<void> setClassReminderLeadMinutes(int minutes) =>
      _prefs.setInt('class_reminder_lead_minutes', minutes);

  /// Opt-in sanitized in-memory diagnostics ring buffer (safe in release builds).
  bool get diagnosticsLoggingEnabled =>
      _prefs.getBool('diagnostics_logging_enabled') ?? false;
  Future<void> setDiagnosticsLoggingEnabled(bool value) =>
      _prefs.setBool('diagnostics_logging_enabled', value);

  // SharedPreferences for non-sensitive data
  bool get debugMode =>
      !kReleaseMode && (_prefs.getBool(_debugModeKey) ?? false);
  Future<void> setDebugMode(bool value) => _prefs.setBool(_debugModeKey, value);

  bool get effectiveDiagnosticsEnabled =>
      diagnosticsLoggingEnabled || debugMode;

  bool get debugForceIdsRebindBanner =>
      !kReleaseMode && (_prefs.getBool('debug_force_ids_rebind_banner') ?? false);
  Future<void> setDebugForceIdsRebindBanner(bool value) =>
      _prefs.setBool('debug_force_ids_rebind_banner', value);

  String get cachedSchoolName => _prefs.getString(_schoolNameKey) ?? '';
  Future<void> setCachedSchoolName(String name) => _prefs.setString(_schoolNameKey, name);

  String get cachedPhone => _prefs.getString(_phoneKey) ?? '';
  Future<void> setCachedPhone(String phone) => _prefs.setString(_phoneKey, phone);

  String get themeMode => _prefs.getString(_themeModeKey) ?? 'system';
  Future<void> setThemeMode(String mode) => _prefs.setString(_themeModeKey, mode);

  static const _colorSchemeDefaultMigratedV1Key =
      'color_scheme_default_techred_v1';

  String get colorScheme => _prefs.getString(_colorSchemeKey) ?? 'techRed';
  Future<void> setColorScheme(String scheme) => _prefs.setString(_colorSchemeKey, scheme);

  String _systemAccentCacheKey(bool dark) =>
      'system_accent_v1_${dark ? 'dark' : 'light'}';

  (int, int)? cachedSystemAccentArgb({required bool dark}) {
    final values = _prefs.getStringList(_systemAccentCacheKey(dark));
    if (values == null || values.length != 2) return null;
    final primary = int.tryParse(values[0]);
    final onPrimary = int.tryParse(values[1]);
    return primary == null || onPrimary == null ? null : (primary, onPrimary);
  }

  Future<void> saveSystemAccentArgb(
    (int, int)? colors, {
    required bool dark,
  }) {
    final key = _systemAccentCacheKey(dark);
    return colors == null
        ? _prefs.remove(key)
        : _prefs.setStringList(key, ['${colors.$1}', '${colors.$2}']);
  }

  /// Migrates legacy installs that stored the pre-v1.1 `'system'` default
  /// accent to `'techRed'` once, while preserving future user selections.
  Future<void> migrateLegacyDefaultColorScheme() async {
    if (_prefs.getBool(_colorSchemeDefaultMigratedV1Key) ?? false) return;
    if (_prefs.getString(_colorSchemeKey) == 'system') {
      await _prefs.setString(_colorSchemeKey, 'techRed');
    }
    await _prefs.setBool(_colorSchemeDefaultMigratedV1Key, true);
  }

  bool get hideCampusCardBalance =>
      _prefs.getBool(_hideCampusCardBalanceKey) ?? false;
  Future<void> setHideCampusCardBalance(bool value) async {
    await _prefs.setBool(_hideCampusCardBalanceKey, value);
    hideCampusCardBalanceNotifier.value = value;
  }

  bool get desktopSidebarCollapsed =>
      _prefs.getBool(_desktopSidebarCollapsedKey) ?? false;
  Future<void> setDesktopSidebarCollapsed(bool value) =>
      _prefs.setBool(_desktopSidebarCollapsedKey, value);

  String get scheduleViewMode =>
      _prefs.getString(_scheduleViewModeKey) ?? 'week';
  Future<void> setScheduleViewMode(String mode) =>
      _prefs.setString(_scheduleViewModeKey, mode);

  /// `null` means the user has never overridden Saturday visibility, so
  /// SchedulePage shows Saturday only when the active semester has Saturday
  /// classes or exams.
  bool? get scheduleShowSaturday => _prefs.getBool(_scheduleShowSaturdayKey);
  Future<void> setScheduleShowSaturday(bool value) =>
      _prefs.setBool(_scheduleShowSaturdayKey, value);

  /// `null` means the user has never overridden Sunday visibility.
  bool? get scheduleShowSunday => _prefs.getBool(_scheduleShowSundayKey);
  Future<void> setScheduleShowSunday(bool value) =>
      _prefs.setBool(_scheduleShowSundayKey, value);

  bool get scheduleShowGhostCourses =>
      _prefs.getBool(_scheduleShowGhostCoursesKey) ?? false;
  Future<void> setScheduleShowGhostCourses(bool value) =>
      _prefs.setBool(_scheduleShowGhostCoursesKey, value);

  bool get deadlinesShowAssignments =>
      _prefs.getBool(_deadlinesShowAssignmentsKey) ?? true;
  Future<void> setDeadlinesShowAssignments(bool value) =>
      _prefs.setBool(_deadlinesShowAssignmentsKey, value);

  bool get deadlinesShowExams =>
      _prefs.getBool(_deadlinesShowExamsKey) ?? true;
  Future<void> setDeadlinesShowExams(bool value) =>
      _prefs.setBool(_deadlinesShowExamsKey, value);

  String get appProxyUrl => _prefs.getString(_proxyUrlKey) ?? '';
  Future<void> setAppProxyUrl(String value) => _prefs.setString(_proxyUrlKey, value);
  bool get appProxyEnabled => _prefs.getBool(_proxyEnabledKey) ?? false;
  Future<void> setAppProxyEnabled(bool value) => _prefs.setBool(_proxyEnabledKey, value);

  // Whether this device has been shown the privacy policy and agreed to it. A
  // store requires the answer before the app does anything on the user's behalf,
  // so it is read on the very first frame (see PrivacyGate) and checked again at
  // every sign-in entry.
  static const _privacyAcceptedKey = 'privacy_accepted_v1';
  bool get privacyAccepted => _prefs.getBool(_privacyAcceptedKey) ?? false;
  Future<void> setPrivacyAccepted(bool value) =>
      _prefs.setBool(_privacyAcceptedKey, value);

  bool get useLocalhost =>
      !kReleaseMode && (_prefs.getBool(_useLocalhostKey) ?? false);
  Future<void> setUseLocalhost(bool value) =>
      _prefs.setBool(_useLocalhostKey, value);

  // Cloud-sync settings. The master-password-derived key is the one sensitive
  // piece — it lives in secure storage, never in SharedPreferences.
  bool get syncEnabled => _prefs.getBool(_syncEnabledKey) ?? false;
  Future<void> setSyncEnabled(bool value) => _prefs.setBool(_syncEnabledKey, value);

  String? get syncOwner => _prefs.getString(_syncOwnerKey);
  Future<void> setSyncOwner(String owner) => _prefs.setString(_syncOwnerKey, owner);
  Future<void> clearSyncOwner() => _prefs.remove(_syncOwnerKey);

  String? get syncLastAt => _prefs.getString(_syncLastAtKey);
  Future<void> setSyncLastAt(String iso) => _prefs.setString(_syncLastAtKey, iso);

  Future<String?> loadSyncMasterKey() => _readSecure(_syncMasterKeyKey);
  Future<void> saveSyncMasterKey(String serialized) =>
      _secure.write(key: _syncMasterKeyKey, value: serialized);
  Future<void> clearSyncMasterKey() => _secure.delete(key: _syncMasterKeyKey);

  // Stable per-device identifier used as the cloud-sync LWW tie-breaker.
  // Generated lazily on first access (16 random bytes → 32 hex chars) and
  // persisted in SharedPreferences; never leaves the device except inside
  // encrypted sync blobs.
  Future<String> ensureDeviceId() async {
    var id = _prefs.getString(_deviceIdKey);
    if (id == null || id.isEmpty) {
      final rnd = Random.secure();
      id = List<int>.generate(16, (_) => rnd.nextInt(256))
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      await _prefs.setString(_deviceIdKey, id);
    }
    return id;
  }

  String _academicCertificateKey(String owner, String kind) =>
      '${_campusCachePrefix}certificate_${jsonEncode([owner, kind])}';

  String? academicCertificateCache(String owner, String kind) =>
      _prefs.getString(_academicCertificateKey(owner, kind));

  Future<void> saveAcademicCertificateCache(String owner, String kind, String value) =>
      _prefs.setString(_academicCertificateKey(owner, kind), value);

  Future<void> clearAcademicCertificateCache(String owner) async {
    final prefix = '${_campusCachePrefix}certificate_[${jsonEncode(owner)},';
    await Future.wait(_prefs.getKeys().where((k) => k.startsWith(prefix)).map(_prefs.remove));
  }

  String _pnpMinorKey(String owner) => '${_campusCachePrefix}pnp_minor_history_$owner';

  String? pnpMinorHistory(String owner) => _prefs.getString(_pnpMinorKey(owner));
  Future<void> savePnpMinorHistory(String owner, String value) =>
      _prefs.setString(_pnpMinorKey(owner), value);
  Future<void> clearPnpMinorHistory(String owner) => _prefs.remove(_pnpMinorKey(owner));

  List<String> catalogHistory(String owner) =>
      _prefs.getStringList('${_campusCachePrefix}catalog_history_$owner') ?? [];
  Future<void> saveCatalogHistory(String owner, List<String> terms) =>
      _prefs.setStringList('${_campusCachePrefix}catalog_history_$owner', terms);
  Future<void> clearCatalogHistory(String owner) =>
      _prefs.remove('${_campusCachePrefix}catalog_history_$owner');

  String _gradeKey(String owner, String scope) =>
      '${_campusCachePrefix}grades_${jsonEncode([owner, scope])}';

  String? loadGradeCache(String owner, String scope) => _prefs.getString(_gradeKey(owner, scope));

  Future<void> saveGradeCache(String owner, String scope, String data) =>
      _prefs.setString(_gradeKey(owner, scope), data);

  Future<void> clearGradeCache(String owner) async {
    final prefix = '${_campusCachePrefix}grades_[${jsonEncode(owner)},';
    await Future.wait(_prefs.getKeys().where((key) => key.startsWith(prefix)).map(_prefs.remove));
  }

  // Schedule cache
  static const _semestersKey = 'schedule_semesters';
  static const _courseTablePrefix = 'schedule_course_table_';
  static const _termBeginPrefix = 'schedule_term_begin_';
  static const _selectedSemesterKey = 'schedule_selected_semester';
  static const _scheduleSourceKey = 'schedule_source_preference';

  String _shortNameKey(String? owner, String course) =>
      'schedule_short_name_${jsonEncode([owner, course])}';

  String? courseShortName(String? owner, String course) =>
      _prefs.getString(_shortNameKey(owner, course));

  Future<void> setCourseShortName(String? owner, String course, String? name) async {
    final key = _shortNameKey(owner, course);
    final saved = name == null ? await _prefs.remove(key) : await _prefs.setString(key, name);
    if (!saved) throw StateError('保存课表简称失败');
  }

  CampusIdentity? loadCampusIdentity(String owner) {
    final raw = _prefs.getString('schedule_campus_identity');
    if (raw == null) return null;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      return data['owner'] == owner ? CampusIdentity.fromJson(data) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveCampusIdentity(String owner, CampusIdentity identity) => _prefs.setString(
        'schedule_campus_identity',
        jsonEncode({'owner': owner, ...identity.toJson()}),
      );

  Future<void> clearCampusIdentity() => _prefs.remove('schedule_campus_identity');

  CampusScheduleSource scheduleSourceFor(String? owner) {
    if (owner == null) return CampusScheduleSource.automatic;
    final sources = CampusScheduleSource.values.asNameMap();
    final source = _prefs.getString('${_scheduleSourceKey}_$owner');
    if (source != null) return sources[source] ?? CampusScheduleSource.automatic;

    // Older installations saved one preference together with its owner.
    final raw = _prefs.getString(_scheduleSourceKey);
    if (raw == null) return CampusScheduleSource.automatic;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['owner'] == owner) {
        return sources[data['source']] ?? CampusScheduleSource.automatic;
      }
    } catch (_) {
      return CampusScheduleSource.automatic;
    }
    return CampusScheduleSource.automatic;
  }

  Future<void> setScheduleSource(String owner, CampusScheduleSource source) =>
      _prefs.setString('${_scheduleSourceKey}_$owner', source.name);

  String? get graduateScheduleOwner {
    final current = _prefs.getString('graduate_schedule_v2');
    final raw = current ?? _prefs.getString('graduate_schedule');
    if (raw == null) return null;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      return current == null ? _prefs.getString('graduate_schedule_owner') : data['owner'] as String?;
    } catch (_) {
      return null;
    }
  }

  String? graduateSchemeFor(String semesterId) => _prefs.getString('graduate_scheme_$semesterId');

  Future<void> setGraduateScheme(String semesterId, String scheme) =>
      _prefs.setString('graduate_scheme_$semesterId', scheme);

  GraduateSchedule? loadGraduateSchedule() {
    final raw = _prefs.getString('graduate_schedule_v2') ?? _prefs.getString('graduate_schedule');
    if (raw == null) return null;
    try {
      return GraduateSchedule.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveGraduateSchedule(String owner, GraduateSchedule schedule) =>
      // Keep the owner and response in one preference write.
      _prefs.setString('graduate_schedule_v2', jsonEncode({...schedule.toJson(), 'owner': owner}));

  Future<void> clearGraduateScheduleCache() async {
    final keys = _prefs.getKeys().where(
      (key) =>
        key == 'graduate_schedule' ||
        key == 'graduate_schedule_v2' ||
        key == 'graduate_schedule_owner' ||
        key.startsWith('$_courseTablePrefix$graduateSemesterPrefix') ||
        key.startsWith('$_termBeginPrefix$graduateSemesterPrefix') ||
        key.startsWith('graduate_scheme_'),
    ).toList();
    if (loadSemesters()?.info.tableId == graduateTableId) keys.add(_semestersKey);
    if (selectedSemester?.startsWith(graduateSemesterPrefix) == true) {
      keys.add(_selectedSemesterKey);
    }
    await Future.wait(keys.map(_prefs.remove));
  }

  Future<void> saveSemesters(SemesterInfo info, {String? owner}) =>
      _prefs.setString(_semestersKey, jsonEncode({...info.toJson(), 'owner': owner}));

  ({SemesterInfo info, String? owner})? loadSemesters() {
    final raw = _prefs.getString(_semestersKey);
    if (raw == null) return null;
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return (info: SemesterInfo.fromJson(json), owner: json['owner'] as String?);
  }

  Future<void> saveCourseTable(String semesterId, CourseTable table, {String? owner}) =>
      _prefs.setString(
        '$_courseTablePrefix$semesterId',
        jsonEncode({...table.toJson(), if (owner != null) 'owner': owner}),
      );

  Future<void> adoptLegacyCourseTable(String semesterId, String? owner, String watchOwner) async {
    final key = '$_courseTablePrefix$semesterId';
    final raw = _prefs.getString(key);
    if (raw == null || semesterId.startsWith(graduateSemesterPrefix)) return;
    final row = jsonDecode(raw) as Map<String, dynamic>;
    if (row['owner'] != null || row['watchOwner'] != null) return;
    if (owner == null) {
      row['watchOwner'] = watchOwner;
    } else {
      row['owner'] = owner;
    }
    await _prefs.setString(key, jsonEncode(row));
  }

  CourseTable? loadCourseTable(String semesterId, {String? owner, String? watchOwner}) {
    final raw = _prefs.getString('$_courseTablePrefix$semesterId');
    if (raw == null) return null;
    final json = jsonDecode(raw) as Map<String, dynamic>;
    if (semesterId.startsWith(graduateSemesterPrefix) && (owner == null || json['owner'] != owner)) {
      return null;
    }
    if (watchOwner != null) {
      // Older watch builds stored a manual adoption in the owner field.
      final savedOwner = json['owner'] ?? json['watchOwner'];
      if (savedOwner != (owner ?? watchOwner)) return null;
    } else if (json['owner'] != null && json['owner'] != owner) {
      return null;
    }
    return CourseTable.fromJson(json);
  }

  Future<void> saveTermCalendar(String key, TermCalendar info) =>
      _prefs.setString('$_termBeginPrefix$key', jsonEncode(info.toJson()));

  TermCalendar? loadTermCalendar(String key) {
    final raw = _prefs.getString('$_termBeginPrefix$key');
    if (raw == null) return null;
    try {
      return TermCalendar.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  String? get selectedSemester => _prefs.getString(_selectedSemesterKey);
  Future<void> setSelectedSemester(String id) => _prefs.setString(_selectedSemesterKey, id);

  static const _customCoursesPrefix = 'schedule_custom_courses_';
  static const _customCoursesMigratedPrefix = 'schedule_custom_courses_migrated_';

  String? _customCoursesKey(String semesterId, String? owner) {
    if (semesterId.startsWith(graduateSemesterPrefix)) {
      // Older graduate entries have no owner and cannot be assigned safely.
      return owner == null ? null : '$_customCoursesPrefix${semesterId}_$owner';
    }
    return owner == null
        ? '$_customCoursesPrefix$semesterId'
        : '$_customCoursesPrefix${semesterId}_$owner';
  }

  String? _migrateLegacyUndergraduateCustomCourses(
    String semesterId,
    String owner,
  ) {
    final scopedKey = '$_customCoursesPrefix${semesterId}_$owner';
    final existingScoped = _prefs.getString(scopedKey);
    if (existingScoped != null) return existingScoped;

    final migratedKey = '$_customCoursesMigratedPrefix$semesterId';
    if (_prefs.getString(migratedKey) != null) return null;

    final legacyKey = '$_customCoursesPrefix$semesterId';
    final legacyRaw = _prefs.getString(legacyKey);
    if (legacyRaw == null) return null;

    final cachedOwner = loadSemesters()?.owner;
    if (cachedOwner != null && cachedOwner != owner) return null;

    unawaited(_prefs.setString(scopedKey, legacyRaw));
    unawaited(_prefs.setString(migratedKey, owner));
    unawaited(_prefs.remove(legacyKey));
    return legacyRaw;
  }

  Future<void> saveCustomCourses(
    String semesterId,
    List<CustomCourse> courses, {
    String? owner,
  }) async {
    final key = _customCoursesKey(semesterId, owner);
    if (key == null) return;
    if (owner != null && !semesterId.startsWith(graduateSemesterPrefix)) {
      final migratedKey = '$_customCoursesMigratedPrefix$semesterId';
      final legacyKey = '$_customCoursesPrefix$semesterId';
      if (_prefs.getString(migratedKey) == null &&
          _prefs.containsKey(legacyKey)) {
        final cachedOwner = loadSemesters()?.owner;
        if (cachedOwner == null || cachedOwner == owner) {
          await _prefs.setString(migratedKey, owner);
          await _prefs.remove(legacyKey);
        }
      }
    }
    await _prefs.setString(key, jsonEncode(courses.map((course) => course.toJson()).toList()));
  }

  List<CustomCourse> loadCustomCourses(String semesterId, {String? owner}) {
    final key = _customCoursesKey(semesterId, owner);
    final raw = key == null
        ? null
        : (owner != null && !semesterId.startsWith(graduateSemesterPrefix)
            ? _migrateLegacyUndergraduateCustomCourses(semesterId, owner)
            : _prefs.getString(key));
    if (raw == null) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final courses = <CustomCourse>[];
      for (final item in decoded) {
        try {
          if (item is! Map) continue;
          courses.add(CustomCourse.fromJson(item.cast<String, dynamic>()));
        } catch (error) {
          debugPrint('Skipping invalid custom course: ${error.runtimeType}');
        }
      }
      return courses;
    } catch (error) {
      debugPrint('Failed to read custom courses: ${error.runtimeType}');
      return const [];
    }
  }

  static const _blackboardIndexKey = '${_campusCachePrefix}blackboard_index';

  Map<String, dynamic>? get blackboardIndex {
    final value = _prefs.getString(_blackboardIndexKey);
    if (value == null) return null;
    try {
      return jsonDecode(value) as Map<String, dynamic>;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> saveBlackboardIndex(Map<String, dynamic> index) =>
      _prefs.setString(_blackboardIndexKey, jsonEncode(index));
  Future<void> clearBlackboardIndex() => _prefs.remove(_blackboardIndexKey);

  // Assignments cache (non-sensitive — stored as JSON in SharedPreferences)
  static const _assignmentsKey = 'cached_assignments';

  bool get hasCachedAssignments => _prefs.containsKey(_assignmentsKey);

  bool get deadlineWidgetsEnabled => _prefs.getBool('deadline_widgets_enabled') ?? false;

  Future<void> setDeadlineWidgetsEnabled(bool enabled) async {
    await _prefs.setBool('deadline_widgets_enabled', enabled);
  }

  Future<void> saveCachedAssignments(List<Map<String, dynamic>> items) =>
      saveCachedAssignmentsJson(jsonEncode(items));

  Future<void> saveCachedAssignmentsJson(String encodedJson) =>
      _prefs.setString(_assignmentsKey, encodedJson);

  List<Map<String, dynamic>> loadCachedAssignments() {
    final raw = _prefs.getString(_assignmentsKey);
    if (raw == null) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> clearCachedAssignments() => _prefs.remove(_assignmentsKey);

  static String _customDeadlinesKey(String? owner) => owner == null
      ? 'custom_deadlines_guest'
      : 'custom_deadlines_account_${Uri.encodeComponent(owner)}';

  Future<void> saveCustomDeadlines(
    String? owner,
    Iterable<CustomDeadline> deadlines,
    Map<String, DeadlineReminderChange> reminderChanges,
  ) async {
    final items = deadlines.map((deadline) => deadline.toJson()).toList();
    final saved = await _prefs.setString(
      _customDeadlinesKey(owner),
      jsonEncode(
        reminderChanges.isEmpty
            ? items
            : {
                'deadlines': items,
                'reminderChanges': reminderChanges.map((key, change) => MapEntry(key, change.name)),
              },
      ),
    );
    if (!saved) throw StateError('Could not save custom deadlines');
  }

  ({
    Map<String, CustomDeadline> deadlines,
    Map<String, DeadlineReminderChange> reminderChanges,
  })? loadCustomDeadlines(String? owner) {
    final raw = _prefs.getString(_customDeadlinesKey(owner));
    if (raw == null) return null;
    final deadlines = <String, CustomDeadline>{};
    var reminderChanges = <String, DeadlineReminderChange>{};
    try {
      final decoded = jsonDecode(raw);
      final items = (decoded is Map ? decoded['deadlines'] : decoded) as List<dynamic>;
      if (decoded is Map) {
        reminderChanges = DeadlineReminderChange.decode(decoded['reminderChanges']);
      }
      for (final item in items.whereType<Map<String, dynamic>>()) {
        try {
          final deadline = CustomDeadline.fromJson(item);
          deadlines[deadline.id] = deadline;
        } catch (_) {
          debugPrint('Skipping invalid custom deadline');
        }
      }
    } catch (_) {
      debugPrint('Could not read custom deadlines');
    }
    return (deadlines: deadlines, reminderChanges: reminderChanges);
  }

  // Local user overrides on assignments (completion flips + hidden ids).
  static const _assignmentOverridesKey = 'assignment_overrides';

  Future<void> saveAssignmentOverrides(AssignmentOverrides ov) async {
    if (!await _prefs.setString(_assignmentOverridesKey, jsonEncode(ov.toJson()))) {
      throw StateError('Could not save assignment overrides');
    }
  }

  AssignmentOverrides loadAssignmentOverrides() {
    final raw = _prefs.getString(_assignmentOverridesKey);
    if (raw == null) return AssignmentOverrides();
    try {
      return AssignmentOverrides.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return AssignmentOverrides();
    }
  }

  Future<void> clearAssignmentOverrides() => _prefs.remove(_assignmentOverridesKey);

  // Local reservation contact details, scoped to the primary and eGate
  // accounts. Keep the old unscoped record, but do not assign it to a new user.
  static const _oaBookingProfileKey = 'oa_booking_profile';

  String _bookingProfileKey(String? owner) => owner == null
      ? _oaBookingProfileKey
      : '${_oaBookingProfileKey}_v2_${Uri.encodeComponent(owner)}';

  Future<void> saveOaBookingProfile(
    OaBookingProfile profile, {
    String? owner,
    OaBookingProfile? schoolProfile,
  }) {
    final data = profile.toJson();
    final school =
        schoolProfile?.toJson() ?? _bookingProfileRecord(owner)['school'];
    if (school is Map) data['school'] = school;
    return _prefs.setString(_bookingProfileKey(owner), jsonEncode(data));
  }

  Map<String, dynamic> _bookingProfileRecord(String? owner) {
    final raw = _prefs.getString(_bookingProfileKey(owner));
    if (raw == null) return const {};
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return const {};
    }
  }

  OaBookingProfile loadOaBookingProfile({String? owner}) =>
      _parseBookingProfile(_bookingProfileRecord(owner));

  OaBookingProfile loadOaSchoolProfile({required String owner}) =>
      _parseBookingProfile(_bookingProfileRecord(owner)['school']);

  OaBookingProfile _parseBookingProfile(Object? value) {
    try {
      return OaBookingProfile.fromJson(
        (value as Map?)?.cast<String, dynamic>() ?? const {},
      );
    } catch (_) {
      return const OaBookingProfile(name: '', phone: '', email: '');
    }
  }
}
