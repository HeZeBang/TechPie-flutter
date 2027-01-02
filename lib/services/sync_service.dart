import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../features/campus_card/core/async_mutex.dart';
import '../models/ecard_sync_binding.dart';
import '../models/third_party_account.dart';
import 'api_base_url.dart';
import 'auth_service.dart';
import 'debug_logger.dart';
import 'storage_service.dart';
import 'sync_crypto.dart';
import 'sync_envelope.dart';
import 'third_party_auth_service.dart';

class SyncBackupPreview {
  const SyncBackupPreview._(this._service, this._generation, this._blob);

  final SyncService _service;
  final int _generation;
  final String? _blob;

  bool get exists => _blob != null;
}

class SyncBackupReadFailure implements Exception {
  const SyncBackupReadFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Result of a sync action, including whether it needs the master password.
class SyncOutcome {
  final bool ok;
  final String message;
  final bool needMasterPassword;
  const SyncOutcome({
    required this.ok,
    required this.message,
    this.needMasterPassword = false,
  });
}

/// Result of writing a cloud backup.
class SyncCasdoorResult {
  final bool ok;
  final int? httpStatus;
  final String? msg;
  const SyncCasdoorResult(this.ok, {this.httpStatus, this.msg});

  String describe(String shortLabel) {
    if (ok) return shortLabel;
    final m = msg;
    return m == null || m.isEmpty ? '$shortLabel (HTTP ${httpStatus ?? "?"})' : '$shortLabel: $m';
  }
}

/// End-to-end-encrypted cloud sync of third-party account bindings.
///
/// The encrypted blob stays in Casdoor's user properties. TechPie applies
/// writes through a versioned endpoint so devices can merge concurrent edits.
///
///
/// The blob is AES-256-GCM encrypted with a key derived (PBKDF2, 200k iters)
/// from a user-chosen master password. The server only ever sees ciphertext.
/// Each device caches the derived key in secure storage so it does not need to
/// re-prompt on every push; a new device restores by entering the password once.
class SyncService extends ChangeNotifier {
  static const String _casdoorBaseUrl = 'https://auth.geekpie.club';
  static const String _blobKey = 'techpie_sync';
  static const _requestTimeout = Duration(seconds: 15);
  static final _backupWriteUri = Uri.parse('$prodApiBaseUrl/sync/backup');

  final AuthService _auth;
  final ThirdPartyAuthService _tpAuth;
  final StorageService _storage;
  final http.Client _client;
  final EcardSyncStore? _ecard;
  final DebugLogger? _logger;
  CachedSyncKey? _cachedKey;
  bool _needsRestore = false;
  DateTime? _lastSyncAt;
  String? _lastError;
  int? _remoteNewerSchemaVersion;
  // Stable per-device id, loaded once at boot and stamped onto every
  // locally-touched account / tombstone so the LWW merge converges.
  String _deviceId = '';
  // Latest per-platform deletion versions survive restart and successful
  // uploads, so a late old cloud copy cannot resurrect an unbound account.
  final List<SyncTombstone> _tombstones = [];
  final _syncStateWrites = AsyncMutex();

  SyncService(
    this._auth,
    this._tpAuth,
    this._storage, {
    http.Client? client,
    EcardSyncStore? ecard,
    DebugLogger? logger,
  })  : _ecard = ecard,
        _client = client ?? http.Client(),
        _logger = logger {
    _tombstones.addAll(_storage.loadThirdPartyTombstones());
  }

  String? get _sessionOwner {
    final id = _auth.session?.userId;
    return id == null || id.isEmpty ? null : sha256.convert(utf8.encode(id)).toString();
  }

  bool get _ownsSyncState {
    final owner = _storage.syncOwner;
    final current = _sessionOwner;
    return current != null && (owner == null || owner == current);
  }

  bool get enabled => _ownsSyncState && _storage.syncEnabled;
  int get sessionGeneration => _auth.sessionGeneration;
  bool _isCurrentSession(int generation) =>
      (_auth.session?.userId.isNotEmpty ?? false) && sessionGeneration == generation;

  bool get hasLocalKey => _ownsSyncState && _cachedKey != null;
  bool get needsRestore => _auth.isLoggedIn && _needsRestore;
  DateTime? get lastSyncAt => _ownsSyncState ? _lastSyncAt : null;

  /// Non-null when the cloud backup was written by a newer schema version than
  /// [SyncSchema.current]. Uploads are paused until this app is updated so an
  /// older build can never overwrite or downgrade newer-schema data.
  int? get remoteNewerSchemaVersion =>
      _ownsSyncState ? _remoteNewerSchemaVersion : null;
  bool get remoteSchemaTooNew => remoteNewerSchemaVersion != null;

  static String _newerSchemaWriteBlockedMessage(int version) =>
      '云端备份来自更新版本的 TechPie（格式 v$version），已暂停本机上传以防覆盖新数据，请先更新应用';

  static String _newerSchemaReadOnlyRestoreMessage(int version) =>
      '已恢复兼容绑定；云端备份来自更新版本（v$version），已暂停本机上传，请更新应用';

  static String _unreadableSchemaMessage(int version) =>
      '云端备份需要更新版本的 TechPie（格式 v$version），请先更新应用后再同步';

  bool _recordRemoteSchema(SyncEnvelope remote) {
    final next = remote.isFromNewerSchema ? remote.v : null;
    if (_remoteNewerSchemaVersion == next) return false;
    _remoteNewerSchemaVersion = next;
    return true;
  }

  /// The most recent local mutation across all bindings (bind/rebind/renew),
  /// for comparison against [cloudLastModified] in the sync settings UI.
  /// Null when there are no local bindings at all.
  DateTime? get localLastModified {
    final times = [
      ..._tpAuth.accountsForSync.map((a) => a.updatedAt),
      if (_ownsSyncState) ..._tombstones.map((t) => t.deletedAt),
    ];
    if (times.isEmpty) return null;
    return times.reduce(
      (a, b) => a.isAfter(b) ? a : b,
    );
  }

  /// Best-effort read of the cloud blob's most recent modification time,
  /// without merging or writing anything back — just for the "local vs
  /// cloud version" comparison in the sync settings UI. Returns null if
  /// there's no cloud blob, or this device has no cached key to decrypt it
  /// (surface as "cloud version unknown" rather than attempting a merge).
  Future<DateTime?> cloudLastModified() async {
    final generation = sessionGeneration;
    final key = _cachedKey;
    if (key == null || !_ownsSyncState) return null;
    final String? blob;
    try {
      blob = await _readBlob(generation);
    } on SyncBackupReadFailure {
      return null;
    }
    if (blob == null) return null;
    final SyncEnvelope? remote;
    try {
      remote = await _decryptEnvelope(blob, key);
    } on SyncBackupReadFailure {
      return null;
    }
    if (remote == null || !_isCurrentSession(generation) || !identical(_cachedKey, key)) {
      return null;
    }
    if (_recordRemoteSchema(remote)) {
      notifyListeners();
    }
    if (remote.isUnreadableByCurrentSchema) return null;
    final times = [
      ...remote.accounts.map((a) => a.updatedAt),
      ...remote.tombstones.map((t) => t.deletedAt),
    ];
    if (times.isEmpty) return null;
    return times.reduce((a, b) => a.isAfter(b) ? a : b);
  }

  /// Human-readable text from the most recent failed Casdoor call (for the
  /// "立即备份/恢复" toasts). Null when the last call succeeded.
  String? get lastError => _lastError;

  /// Load the cached derived key (if any) from secure storage and the stable
  /// device id from SharedPreferences. Call at boot.
  Future<void> loadCachedKey() async {
    final generation = sessionGeneration;
    _deviceId = await _storage.ensureDeviceId();
    await _auth.commitForSession(generation, () async {
      await _syncStateWrites.protect(_discardForeignSyncState);
      _cachedKey = await CachedSyncKey.fromStorageString(await _storage.loadSyncMasterKey());
      if (_cachedKey != null) _needsRestore = false;
      final owner = _sessionOwner;
      if (owner != null && _storage.syncOwner == null && (_storage.syncEnabled || _tombstones.isNotEmpty)) {
        await _storage.setSyncOwner(owner);
      }
      final iso = _storage.syncLastAt;
      _lastSyncAt = iso == null ? null : DateTime.tryParse(iso);
      notifyListeners();
    });
  }

  /// Persist [key] to secure storage + memory.
  Future<void> _cacheKey(CachedSyncKey key) async {
    final owner = _sessionOwner!;
    await _storage.setSyncOwner(owner);
    await _storage.saveSyncMasterKey(await key.toStorageString());
    _cachedKey = key;
  }

  Future<void> _clearCachedKey() async {
    _cachedKey = null;
    await _storage.clearSyncMasterKey();
  }

  void _debugLog(String s, {Uri? uri}) {
    // Sync HTTP traffic deliberately bypasses LoggingHttpClient (the blob and
    // the bearer stay out of the request log), so this is the only client-side
    // trace of what Casdoor answered. It goes to the console *and* to the app's
    // own log, so a device that cannot be attached to a terminal can still be
    // read: settings → Developer → Debug mode → View Logs.
    if (kDebugMode) debugPrint('[sync] $s');
    _logger?.log(
      method: 'SYNC',
      uri: uri ?? Uri.parse(_casdoorBaseUrl),
      tag: 'Sync',
      responseSummary: {'event': s},
    );
  }

  // -- Casdoor HTTP -------------------------------------------------------------

  String? _token() => _auth.session?.geekpieToken;

  Map<String, String> _authHeaders(String token) => {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json; charset=UTF-8',
      };

  static const _sessionChanged = SyncBackupReadFailure('登录状态已变化，请重新操作');
  static const _unreadableBackup = SyncBackupReadFailure('无法检查云端备份，请检查网络或重新登录');

  // Casdoor can reject a stale bearer in a successful HTTP response.
  // Only this explicit rejection should spend a rotating refresh token.
  bool _accountTokenRejected(http.Response response) {
    if (response.statusCode == 401) return true;
    if (response.statusCode != 200) return false;
    try {
      final body = jsonDecode(response.body);
      return body is Map &&
          body['status'] == 'error' &&
          body['msg'] == "Access token doesn't exist in database";
    } on FormatException {
      return false;
    }
  }

  /// Null denotes a verified, absent backup. HTTP and decoding failures must
  /// never be treated as permission to create or overwrite a cloud backup.
  Future<String?> _readBlob(int generation) async {
    if (!_isCurrentSession(generation)) throw _sessionChanged;
    final token = _token();
    if (token == null || token.isEmpty) throw _unreadableBackup;
    final uri = Uri.parse('$_casdoorBaseUrl/api/get-account');

    Future<http.Response> fetch(String accessToken) async {
      try {
        return await _client.get(uri, headers: _authHeaders(accessToken)).timeout(_requestTimeout);
      } on Exception catch (error) {
        _debugLog('get-account transport error: ${error.runtimeType}', uri: uri);
        throw _unreadableBackup;
      }
    }

    var response = await fetch(token);
    if (!_isCurrentSession(generation)) throw _sessionChanged;
    if (_accountTokenRejected(response)) {
      final renewal = await _auth.tryRenewSession(force: true);
      if (!_isCurrentSession(generation)) throw _sessionChanged;
      final renewedToken = _token();
      if (!renewal.isUsable || renewedToken == null || renewedToken.isEmpty) {
        _debugLog('get-account token rejected (renewal: ${renewal.name})', uri: uri);
        throw renewal == SessionRenewalResult.transientError
            ? const SyncBackupReadFailure('网络异常，续期失败，请稍后重试')
            : const SyncBackupReadFailure('登录已过期，请重新登录');
      }
      response = await fetch(renewedToken);
      if (!_isCurrentSession(generation)) throw _sessionChanged;
    }
    if (_accountTokenRejected(response)) {
      throw const SyncBackupReadFailure('登录已过期，请重新登录');
    }
    if (response.statusCode != 200) {
      _debugLog('get-account HTTP ${response.statusCode}', uri: uri);
      throw _unreadableBackup;
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      _debugLog('get-account returned invalid JSON', uri: uri);
      throw _unreadableBackup;
    }
    if (decoded is! Map || decoded['status'] != 'ok' || decoded['data'] is! Map) {
      _debugLog('get-account returned an unexpected status or account shape', uri: uri);
      throw _unreadableBackup;
    }
    final properties = (decoded['data'] as Map)['properties'];
    if (properties == null) return null;
    if (properties is! Map) throw _unreadableBackup;
    final blob = properties[_blobKey];
    if (blob == null || blob == '') return null;
    if (blob is! String) throw _unreadableBackup;
    return blob;
  }

  Future<SyncCasdoorResult> _writeBlob(
    String? blob, {
    required String? expected,
    required int generation,
    int? schemaVersion,
    bool allowDowngrade = false,
  }) async {
    const signedOut = SyncCasdoorResult(false, msg: '登录状态已变化，请重新操作');
    if (!_isCurrentSession(generation)) return signedOut;
    final token = _token();
    if (token == null || token.isEmpty) return signedOut;
    final body = jsonEncode({
      'expected': expected,
      'value': blob,
      if (blob != null && schemaVersion != null) 'schemaVersion': schemaVersion,
      if (allowDowngrade) 'allowDowngrade': true,
    });
    Future<http.Response> write(String accessToken) => _client
        .post(
          _backupWriteUri,
          headers: _authHeaders(accessToken),
          body: body,
        )
        .timeout(_requestTimeout);

    int? status;
    try {
      var response = await write(token);
      if (!_isCurrentSession(generation)) return signedOut;
      if (response.statusCode == 401) {
        final renewal = await _auth.tryRenewSession(force: true);
        if (!_isCurrentSession(generation)) return signedOut;
        final renewedToken = _token();
        if (renewal.isUsable && renewedToken != null && renewedToken.isNotEmpty) {
          response = await write(renewedToken);
        } else if (renewal == SessionRenewalResult.transientError) {
          return const SyncCasdoorResult(false, httpStatus: 401, msg: '网络异常，续期失败，请稍后重试');
        } else {
          return const SyncCasdoorResult(false, httpStatus: 401, msg: '登录已过期，请重新登录');
        }
      }
      if (!_isCurrentSession(generation)) return signedOut;
      status = response.statusCode;
      _debugLog('backup write: HTTP $status', uri: _backupWriteUri);
      if (status == 401) {
        return const SyncCasdoorResult(false, httpStatus: 401, msg: '登录已过期，请重新登录');
      }
      if (status == 409) {
        return const SyncCasdoorResult(false, httpStatus: 409, msg: '云端备份已更新，请重试');
      }
      final result = jsonDecode(response.body);
      if (status == 426 || (result is Map && result['code'] == 'SYNC_SCHEMA_TOO_NEW')) {
        final serverSchema = result is Map ? (result['schemaVersion'] as num?)?.toInt() : null;
        final reportedVersion =
            serverSchema != null && serverSchema > SyncSchema.current
                ? serverSchema
                : SyncSchema.current + 1;
        _remoteNewerSchemaVersion = reportedVersion;
        final msg = (result is Map ? result['error']?.toString() : null) ??
            _newerSchemaWriteBlockedMessage(reportedVersion);
        _lastError = msg;
        notifyListeners();
        return SyncCasdoorResult(false, httpStatus: status, msg: msg);
      }
      return SyncCasdoorResult(
        status == 200 && result is Map && result['success'] == true,
        httpStatus: status,
        msg: result is Map ? result['error']?.toString() : null,
      );
    } on FormatException {
      return SyncCasdoorResult(false, httpStatus: status, msg: '云同步服务暂不可用');
    } on Exception catch (error) {
      _debugLog('backup write transport error: ${error.runtimeType}', uri: _backupWriteUri);
      return const SyncCasdoorResult(false, msg: '未能确认云端写入结果');
    }
  }

  // -- Public API ---------------------------------------------------------------

  Future<SyncBackupPreview> inspectRemoteBackup() async {
    final generation = sessionGeneration;
    final blob = await _readBlob(generation);
    return SyncBackupPreview._(this, generation, blob);
  }

  Future<bool> cloudHasBlob() async => (await inspectRemoteBackup()).exists;

  /// Surface a restorable backup on login or cold start without enabling sync.
  Future<bool> probeRemoteBackup() async {
    if (!_auth.isLoggedIn) return false;
    final generation = sessionGeneration;
    if (enabled && _cachedKey != null) {
      if (_needsRestore) {
        _needsRestore = false;
        notifyListeners();
      }
      return false;
    }
    final String? blob;
    try {
      blob = await _readBlob(generation);
    } on SyncBackupReadFailure {
      return false;
    }
    if (!_isCurrentSession(generation)) return false;
    final needsRestore = blob != null && SyncCrypto.hasValidBlobFormat(blob) && !hasLocalKey;
    if (_needsRestore != needsRestore) {
      _needsRestore = needsRestore;
      notifyListeners();
    }
    return needsRestore;
  }

  /// Serialize the current local bindings + retained tombstones into the
  /// envelope plaintext. Accounts are stamped with this device's id and a
  /// fresh [updatedAt] only via [touchLocal]; already-stamped accounts pass
  /// through unchanged.
  Future<SyncEnvelope> _localEnvelope() async => SyncEnvelope.fromLocal(
        ecard: await _ecard?.readSyncBinding(),
        accounts: _tpAuth.accountsForSync,
        tombstones: _ownsSyncState ? _tombstones : const [],
      );

  /// Stamp [acc] with this device's id and the current wall clock, producing
  /// a new [ThirdPartyAccount] that wins LWW against any older copy. Called
  /// by [ThirdPartyAuthService] mutation paths via the public [touchLocal].
  ThirdPartyAccount touchLocal(ThirdPartyAccount acc) {
    return acc.copyWith(
      updatedAt: DateTime.now(),
      deviceId: _deviceId,
    );
  }

  /// Record that [platform] was deliberately unbound on this device. The
  /// tombstone is carried in the next push and participates in LWW merge so a
  /// remote account older than this deletion is not resurrected on pull.
  Future<SyncTombstone> recordTombstone(ThirdPartyPlatform platform) async {
    final generation = sessionGeneration;
    final deviceId = await _storage.ensureDeviceId();
    final tombstone = SyncTombstone(
      platform: platform,
      deletedAt: DateTime.now().toUtc(),
      deviceId: deviceId,
    );
    await _syncStateWrites.protect(() async {
      if (generation != sessionGeneration) return;
      final owner = _sessionOwner;
      if (owner == null && _storage.syncOwner != null) return;
      await _discardForeignSyncState();
      if (owner != null && _storage.syncOwner == null) {
        await _storage.setSyncOwner(owner);
      }
      await _mergeTombstones([tombstone]);
    });
    return tombstone;
  }

  Future<void> _mergeTombstones(List<SyncTombstone> incoming) async {
    for (final tomb in incoming) {
      final current = _tombstones.where((t) => t.platform == tomb.platform).firstOrNull;
      if (current != null && current.compareVersionTo(tomb) >= 0) continue;
      _tombstones.removeWhere((t) => t.platform == tomb.platform);
      _tombstones.add(tomb);
    }
    await _storage.saveThirdPartyTombstones(_tombstones);
  }

  /// Push current local bindings to the cloud (encrypted). Requires a cached
  /// key (i.e. the device has already been set up / restored). Returns a result
  /// whose [msg] carries Casdoor's error text on failure. On success pending
  /// deletion versions remain local as well as in the cloud blob.
  Future<SyncCasdoorResult>? _pushInFlight;
  int? _pushGeneration;
  bool _pushPending = false;
  bool _applyingRemoteMerge = false;

  Future<SyncCasdoorResult> push() {
    final generation = sessionGeneration;
    final current = _pushInFlight;
    if (current != null && _pushGeneration == generation) {
      _pushPending = true;
      return current;
    }
    late final Future<SyncCasdoorResult> pending;
    pending = _drainPushes(generation).whenComplete(() {
      if (identical(_pushInFlight, pending)) _pushInFlight = null;
    });
    _pushGeneration = generation;
    _pushInFlight = pending;
    return pending;
  }

  Future<SyncCasdoorResult> _drainPushes(int generation) async {
    late SyncCasdoorResult result;
    do {
      _pushPending = false;
      result = await _pushOnce(generation);
    } while (_pushPending && _isCurrentSession(generation));
    return result;
  }

  Future<SyncCasdoorResult> _pushOnce(int generation) async {
    final key = _cachedKey;
    bool stillActive() => enabled && identical(_cachedKey, key) && _isCurrentSession(generation);
    const stopped = SyncCasdoorResult(false, msg: '云同步已停止');
    if (key == null || !stillActive()) {
      return const SyncCasdoorResult(false, msg: '云同步未开启或缺少主密码');
    }

    late SyncCasdoorResult result;
    late SyncEnvelope uploaded;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final remoteBlob = await _readBlob(generation);
        if (!stillActive()) return stopped;
        if (remoteBlob == null) {
          result = const SyncCasdoorResult(false, msg: '云端备份已关闭');
          break;
        }
        final local = await _localEnvelope();
        final remote = await _decryptEnvelope(remoteBlob, key);
        if (!stillActive()) return stopped;
        if (remote == null) {
          result = const SyncCasdoorResult(false, msg: '无法解密云端备份');
          break;
        }
        _recordRemoteSchema(remote);
        if (remote.isFromNewerSchema || remote.isUnreadableByCurrentSchema) {
          result = SyncCasdoorResult(
            false,
            msg: _newerSchemaWriteBlockedMessage(remote.v),
          );
          break;
        }
        uploaded = local.mergeWith(remote);
        final inner = await SyncCrypto.encrypt(uploaded.encode(), key.key);
        if (!stillActive()) return stopped;
        result = await _writeBlob(
          '${base64.encode(key.salt)}.$inner',
          expected: remoteBlob,
          generation: generation,
          schemaVersion: uploaded.v,
        );
      } on SyncBackupReadFailure catch (error) {
        result = SyncCasdoorResult(false, msg: error.message);
      }
      if (!stillActive()) return stopped;
      if (result.httpStatus != 409) break;
    }

    if (!result.ok) {
      _lastError = result.msg;
      notifyListeners();
      return result;
    }
    final applied = await _commitEnvelope(generation, (applyEcard) async {
      if (!stillActive()) return false;
      final settled = (await _localEnvelope()).mergeWith(uploaded);
      await _applyEnvelope(settled, cloudCopy: uploaded, applyEcard: applyEcard);
      await _markSynced();
      notifyListeners();
      return true;
    });
    return applied == true ? result : stopped;
  }

  SyncOutcome _restored({bool uploaded = true}) {
    final platforms = _tpAuth.accounts.map((account) => account.platform.label).join('、');
    final bindings = platforms.isEmpty ? '本机暂无第三方账号绑定' : '本机已绑定 $platforms';
    final message = uploaded ? '已从云端恢复' : '已在本机恢复，未能更新云端备份';
    return SyncOutcome(ok: true, message: '$message。$bindings');
  }

  /// Merge the current cloud backup into the device.
  Future<SyncOutcome> pull() async {
    const stopped = SyncOutcome(ok: false, message: '云同步已停止，请重新操作');
    if (!enabled) return const SyncOutcome(ok: false, message: '云同步未开启');
    final generation = sessionGeneration;
    final key = _cachedKey;
    final String? blob;
    try {
      blob = await _readBlob(generation);
    } on SyncBackupReadFailure catch (error) {
      return SyncOutcome(ok: false, message: error.message);
    }
    if (blob == null) {
      return const SyncOutcome(ok: false, message: '云端没有可恢复的备份');
    }
    if (key == null && !SyncCrypto.hasValidBlobFormat(blob)) {
      return const SyncOutcome(ok: false, message: '云端备份格式损坏');
    }
    final SyncEnvelope? remote;
    try {
      remote = key == null ? null : await _decryptEnvelope(blob, key);
    } on SyncBackupReadFailure catch (error) {
      return SyncOutcome(ok: false, message: error.message);
    }
    final cloud = remote;
    if (cloud == null) {
      final canRestore = await _auth.commitForSession(generation, () async {
        if (!enabled || !identical(_cachedKey, key)) return false;
        _needsRestore = true;
        if (key != null) await _clearCachedKey();
        notifyListeners();
        return true;
      });
      if (canRestore != true) return stopped;
      return const SyncOutcome(
        ok: false,
        message: '需要主密码，请在下方输入',
        needMasterPassword: true,
      );
    }

    if (cloud.isUnreadableByCurrentSchema) {
      final message = _unreadableSchemaMessage(cloud.v);
      await _auth.commitForSession(generation, () async {
        if (!enabled || !identical(_cachedKey, key)) return;
        _remoteNewerSchemaVersion = cloud.v;
        _lastError = message;
        notifyListeners();
      });
      return SyncOutcome(ok: false, message: message);
    }

    final needsUpload = await _commitEnvelope(generation, (applyEcard) async {
      if (!enabled || !identical(_cachedKey, key)) return null;
      _recordRemoteSchema(cloud);
      final merged = (await _localEnvelope()).mergeWith(cloud);
      await _applyEnvelope(merged, cloudCopy: cloud, applyEcard: applyEcard);
      await _markSynced();
      notifyListeners();
      if (cloud.isFromNewerSchema) return false;
      return cloud.sanitized || !_envelopeEquals(cloud, merged);
    });
    if (needsUpload == null || !_isCurrentSession(generation)) return stopped;
    if (cloud.isFromNewerSchema) {
      return SyncOutcome(
        ok: true,
        message: _newerSchemaReadOnlyRestoreMessage(cloud.v),
      );
    }
    if (needsUpload) {
      final uploaded = await push();
      if (!_isCurrentSession(generation)) return stopped;
      if (!uploaded.ok) {
        return _restored(uploaded: false);
      }
    }
    if (!_isCurrentSession(generation)) return stopped;
    return _restored();
  }

  /// Decode only after authenticated decryption has succeeded. A readable
  /// backup with invalid JSON is a format failure, not a credential prompt.
  Future<SyncEnvelope?> _decryptEnvelope(String blob, CachedSyncKey key) async {
    if (!SyncCrypto.hasValidBlobFormat(blob)) {
      throw const SyncBackupReadFailure('云端备份格式损坏');
    }
    final dot = blob.indexOf('.');
    final plain = await SyncCrypto.decrypt(blob.substring(dot + 1), key.key);
    if (plain == null) return null;
    final envelope = SyncEnvelope.decode(plain);
    if (envelope == null) throw const SyncBackupReadFailure('云端备份格式损坏');
    return envelope;
  }

  Future<T?> _commitEnvelope<T>(
    int generation,
    Future<T> Function(Future<void> Function(EcardSyncBinding?) applyEcard) action,
  ) {
    Future<T?> commit(Future<void> Function(EcardSyncBinding?) applyEcard) =>
        _auth.commitForSession(generation, () => action(applyEcard));
    // Acquiring the eCard lock can wait for an interactive network sign-in.
    // Leave account transitions free to finish while waiting for that lock.
    return _ecard?.withSyncBindingLock(commit) ?? commit((_) async {});
  }

  Future<void> _applyEnvelope(
    SyncEnvelope envelope, {
    required SyncEnvelope cloudCopy,
    required Future<void> Function(EcardSyncBinding?) applyEcard,
  }) async {
    await _syncStateWrites.protect(() => _mergeTombstones(envelope.tombstones));
    final removed = ThirdPartyPlatform.values
        .where((platform) => !envelope.accounts.any((account) => account.platform == platform))
        .toSet();
    _applyingRemoteMerge = true;
    try {
      await _tpAuth.applySyncMerge(envelope.accounts, removed);
      await _tpAuth.markIdsBackedUp(cloudCopy.ids);
      await _applyCampusSync(envelope);
      await applyEcard(envelope.ecard);
    } finally {
      _applyingRemoteMerge = false;
    }
  }

  Future<void> _markSynced() async {
    _lastSyncAt = DateTime.now();
    await _storage.setSyncLastAt(_lastSyncAt!.toIso8601String());
    _needsRestore = false;
    _lastError = null;
  }

  /// Order-independent structural equality between two envelopes — enough to
  /// decide whether a pull changed anything worth pushing back.
  bool _envelopeEquals(SyncEnvelope a, SyncEnvelope b) {
    if (a.v != b.v || a.minReaderVersion != b.minReaderVersion) return false;
    if (jsonEncode(a.ecard?.toJson()) != jsonEncode(b.ecard?.toJson())) return false;
    if (jsonEncode(a.unparsedEcard) != jsonEncode(b.unparsedEcard)) return false;
    if (jsonEncode(a.unknown) != jsonEncode(b.unknown)) return false;
    if (jsonEncode(a.unknownAccounts) != jsonEncode(b.unknownAccounts)) return false;
    if (jsonEncode(a.unknownTombstones) != jsonEncode(b.unknownTombstones)) return false;
    if (a.accounts.length != b.accounts.length) return false;
    if (a.tombstones.length != b.tombstones.length) return false;
    final aAccounts = {for (final acc in a.accounts) acc.platform: acc};
    final bAccounts = {for (final acc in b.accounts) acc.platform: acc};
    if (aAccounts.length != bAccounts.length) return false;
    for (final entry in aAccounts.entries) {
      final ax = entry.value;
      final bx = bAccounts[entry.key];
      if (bx == null) return false;
      if (ax.token != bx.token ||
          ax.account != bx.account ||
          ax.sid != bx.sid ||
          ax.expire != bx.expire ||
          ax.autoRenew != bx.autoRenew ||
          ax.password != bx.password ||
          ax.hydroOrigin != bx.hydroOrigin ||
          !listEquals(ax.hydroDomains, bx.hydroDomains) ||
          ax.raw['authMethod'] != bx.raw['authMethod'] ||
          ax.raw['idsCredentialId'] != bx.raw['idsCredentialId'] ||
          ax.updatedAt != bx.updatedAt ||
          ax.deviceId != bx.deviceId ||
          jsonEncode(ax.extraFields) != jsonEncode(bx.extraFields)) {
        return false;
      }
    }
    final aTombs = {for (final t in a.tombstones) t.platform: t};
    final bTombs = {for (final t in b.tombstones) t.platform: t};
    if (aTombs.length != bTombs.length) return false;
    for (final entry in aTombs.entries) {
      final ta = entry.value;
      final tb = bTombs[entry.key];
      if (tb == null ||
          ta.deletedAt != tb.deletedAt ||
          ta.deviceId != tb.deviceId ||
          jsonEncode(ta.extraFields) != jsonEncode(tb.extraFields)) {
        return false;
      }
    }
    return true;
  }

  Future<void> _applyCampusSync(SyncEnvelope envelope) async {
    await _tpAuth.applyIdsSyncBinding(envelope.ids);
    await _tpAuth.applyLegacyCampusSync(
      envelope.accounts.where((a) => a.platform == ThirdPartyPlatform.ids).firstOrNull,
      envelope.tombstones.where((t) => t.platform == ThirdPartyPlatform.ids).firstOrNull,
    );
  }

  static const _changedOutcome = SyncOutcome(
    ok: false,
    message: '登录状态已变化，请重新操作',
  );

  /// Set up sync with current device bindings. An existing backup can only be
  /// replaced using the exact version that the user confirmed on this device.
  Future<SyncOutcome> setupWithMasterPassword(
    String password, {
    SyncBackupPreview? confirmedBackup,
  }) async {
    if (password.isEmpty) {
      return const SyncOutcome(ok: false, message: '主密码不能为空');
    }
    final generation = sessionGeneration;
    final String? previous;
    if (confirmedBackup != null) {
      if (!identical(confirmedBackup._service, this) ||
          confirmedBackup._generation != generation ||
          !_isCurrentSession(generation)) {
        return _changedOutcome;
      }
      previous = confirmedBackup._blob;
    } else {
      try {
        previous = await _readBlob(generation);
      } on SyncBackupReadFailure catch (error) {
        return SyncOutcome(ok: false, message: error.message);
      }
      if (previous != null) {
        return const SyncOutcome(
          ok: false,
          message: '云端已存在备份，请改用「恢复」并输入主密码',
        );
      }
    }

    final payload = await _localEnvelope();
    if (!_isCurrentSession(generation)) return _changedOutcome;
    final encrypted = await SyncCrypto.encryptWithNewKey(payload.encode(), password);
    final result = await _writeBlob(
      encrypted.blob,
      expected: previous,
      generation: generation,
      schemaVersion: payload.v,
      allowDowngrade: previous != null,
    );
    if (!result.ok) return SyncOutcome(ok: false, message: result.describe('写入云端失败'));

    final applied = await _auth.commitForSession(generation, () async {
      await _syncStateWrites.protect(_discardForeignSyncState);
      await _cacheKey(encrypted.cachedKey);
      await _tpAuth.markIdsBackedUp(payload.ids);
      _remoteNewerSchemaVersion = null;
      await _markSynced();
      await _storage.setSyncEnabled(true);
      notifyListeners();
      return true;
    });
    if (applied != true || !_isCurrentSession(generation)) return _changedOutcome;

    if (jsonEncode(payload.ids?.toJson()) != jsonEncode(_tpAuth.idsBinding?.toJson())) {
      final latest = await push();
      if (!latest.ok) return SyncOutcome(ok: false, message: latest.describe('最新 IDS 绑定备份失败'));
    }
    return SyncOutcome(
      ok: true,
      message: previous != null ? '云同步已开启（已覆盖云端备份）' : '云同步已开启',
    );
  }

  /// Restore a backup and merge the device bindings. The settings page tells
  /// the user that local bindings are included before authorizing this action.
  Future<SyncOutcome> restoreWithMasterPassword(
    String password, {
    int? expectedSession,
  }) async {
    final generation = expectedSession ?? sessionGeneration;
    final String? blob;
    try {
      blob = await _readBlob(generation);
    } on SyncBackupReadFailure catch (error) {
      return SyncOutcome(ok: false, message: error.message);
    }
    if (blob == null) {
      return const SyncOutcome(ok: false, message: '云端没有可恢复的备份');
    }
    if (!SyncCrypto.hasValidBlobFormat(blob)) {
      return const SyncOutcome(ok: false, message: '云端备份格式损坏');
    }
    final decrypted = await SyncCrypto.decryptAndDeriveKey(blob, password);
    if (!_isCurrentSession(generation)) return _changedOutcome;
    if (decrypted == null) {
      return const SyncOutcome(ok: false, message: '主密码不正确');
    }
    final remote = SyncEnvelope.decode(decrypted.plaintext);
    if (remote == null) {
      return const SyncOutcome(ok: false, message: '云端备份格式损坏');
    }
    if (remote.isUnreadableByCurrentSchema) {
      final message = _unreadableSchemaMessage(remote.v);
      await _auth.commitForSession(generation, () async {
        _remoteNewerSchemaVersion = remote.v;
        _lastError = message;
        notifyListeners();
      });
      return SyncOutcome(ok: false, message: message);
    }
    final applied = await _commitEnvelope(generation, (applyEcard) async {
      await _syncStateWrites.protect(_discardForeignSyncState);
      _recordRemoteSchema(remote);
      final merged = (await _localEnvelope()).mergeWith(remote);
      await _applyEnvelope(merged, cloudCopy: remote, applyEcard: applyEcard);
      await _cacheKey(decrypted.cachedKey);
      await _markSynced();
      await _storage.setSyncEnabled(true);
      notifyListeners();
      return true;
    });
    if (applied != true || !_isCurrentSession(generation)) return _changedOutcome;

    if (remote.isFromNewerSchema) {
      return SyncOutcome(
        ok: true,
        message: _newerSchemaReadOnlyRestoreMessage(remote.v),
      );
    }

    final uploaded = await push();
    if (!_isCurrentSession(generation)) return _changedOutcome;
    if (!uploaded.ok) {
      return _restored(uploaded: false);
    }
    return _restored();
  }

  /// Re-encrypt the confirmed cloud version with a new key.
  Future<SyncOutcome> changeMasterPassword(
    String oldPassword,
    String newPassword, {
    int? expectedSession,
  }) async {
    if (newPassword.isEmpty) {
      return const SyncOutcome(ok: false, message: '新主密码不能为空');
    }
    final generation = expectedSession ?? sessionGeneration;
    final String? blob;
    try {
      blob = await _readBlob(generation);
    } on SyncBackupReadFailure catch (error) {
      return SyncOutcome(ok: false, message: error.message);
    }
    if (blob == null) {
      return const SyncOutcome(ok: false, message: '云端没有备份，无法验证旧密码');
    }
    if (!SyncCrypto.hasValidBlobFormat(blob)) {
      return const SyncOutcome(ok: false, message: '云端备份格式损坏');
    }
    final plain = await SyncCrypto.decryptWithSalt(blob, oldPassword);
    if (!_isCurrentSession(generation)) return _changedOutcome;
    if (plain == null) {
      return const SyncOutcome(ok: false, message: '旧主密码不正确');
    }
    final decoded = SyncEnvelope.decode(plain);
    if (decoded == null) {
      return const SyncOutcome(ok: false, message: '云端备份格式损坏');
    }
    final encrypted = await SyncCrypto.encryptWithNewKey(plain, newPassword);
    final result = await _writeBlob(
      encrypted.blob,
      expected: blob,
      generation: generation,
      schemaVersion: decoded.v,
    );
    if (!result.ok) return SyncOutcome(ok: false, message: result.describe('写入云端失败'));

    final applied = await _auth.commitForSession(generation, () async {
      await _syncStateWrites.protect(_discardForeignSyncState);
      await _cacheKey(encrypted.cachedKey);
      await _markSynced();
      notifyListeners();
      return true;
    });
    if (applied != true) return _changedOutcome;
    return const SyncOutcome(ok: true, message: '主密码已更新');
  }

  /// Clear cloud backup and local sync state while leaving device bindings.
  Future<SyncOutcome> disable({int? expectedSession}) async {
    final generation = expectedSession ?? sessionGeneration;
    final String? previous;
    try {
      previous = await _readBlob(generation);
    } on SyncBackupReadFailure catch (error) {
      return SyncOutcome(ok: false, message: error.message);
    }
    final result = await _writeBlob(null, expected: previous, generation: generation);
    if (!result.ok) return SyncOutcome(ok: false, message: result.describe('清除云端备份失败'));

    final applied = await _auth.commitForSession(generation, () async {
      await clearLocalStateOnLogout();
      return true;
    });
    if (applied != true) return _changedOutcome;
    return const SyncOutcome(ok: true, message: '云同步已关闭');
  }

  /// Clear local sync state and cached encryption key on primary-account logout
  /// without touching the remote Casdoor blob, so User B never inherits User A's
  /// sync key or enabled state while User A's cloud backup remains intact.
  Future<void> clearLocalStateOnLogout() async {
    _pushPending = false;
    _needsRestore = false;
    _lastSyncAt = null;
    _lastError = null;
    _lastPushAt = null;
    _remoteNewerSchemaVersion = null;
    await _syncStateWrites.protect(_clearStoredSyncState);
    notifyListeners();
  }

  Future<void> _discardForeignSyncState() async {
    if (_ownsSyncState || _storage.syncOwner == null) return;
    await _clearStoredSyncState();
    _needsRestore = false;
    _lastSyncAt = null;
    _lastError = null;
    _lastPushAt = null;
    _remoteNewerSchemaVersion = null;
  }

  Future<void> _clearStoredSyncState() async {
    await _storage.setSyncEnabled(false);
    await _clearCachedKey();
    await _clearSyncTombstones();
    await _storage.setSyncLastAt('');
    // Keep ownership recorded until the key and deletions are gone.
    await _storage.clearSyncOwner();
  }

  Future<void> _clearSyncTombstones() async {
    _tombstones.clear();
    await _storage.saveThirdPartyTombstones(_tombstones);
  }

  /// Called by the UI after the user dismisses the restore banner without
  /// acting — keeps the flag so we don't re-show every rebuild, but still
  /// leaves sync "enabled" so a later password entry can restore.
  void acknowledgeNeedsRestore() {
    _needsRestore = false;
    notifyListeners();
  }

  /// Best-effort push with throttling. Called from binding mutation hooks
  /// (bind/unbind/renew) so the cloud stays in sync without spamming Casdoor.
  /// Swallows all errors — it's a background backup, not a user action.
  DateTime? _lastPushAt;
  Future<void> pushIfDue({Duration throttle = const Duration(seconds: 30)}) async {
    if (!enabled || _cachedKey == null || _applyingRemoteMerge) return;
    final now = DateTime.now();
    if (_lastPushAt != null && now.difference(_lastPushAt!) < throttle) return;
    _lastPushAt = now;
    try {
      await push();
    } catch (_) {
      // Background sync failures are non-fatal; the next explicit action retries.
    }
  }

  /// Force-push current bindings to the cloud, bypassing the throttle.
  /// Used after unbind/clearAll so a binding removal is immediately
  /// reflected in the cloud blob — without this, a throttled pushIfDue
  /// skip would leave the stale binding in the cloud, and the next boot's
  /// pull would restore it.
  Future<void> forcePush() async {
    if (!enabled || _cachedKey == null) return;
    _lastPushAt = DateTime.now();
    try {
      await push();
    } catch (_) {
      // Non-fatal — next explicit sync retries.
    }
  }
}
