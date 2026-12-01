import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/ecard_sync_binding.dart';
import '../models/third_party_account.dart';
import 'api_base_url.dart';
import 'auth_service.dart';
import 'debug_logger.dart';
import 'storage_service.dart';
import 'sync_crypto.dart';
import 'sync_envelope.dart';
import 'third_party_auth_service.dart';

/// Thrown by [SyncService.pull] when the cloud has a sync blob but this device
/// has no cached master key — the caller must prompt for the master password
/// and call [restoreWithMasterPassword].
class NeedMasterPassword implements Exception {
  @override
  String toString() => 'Cloud sync needs the master password to decrypt';
}

/// Result of a setup/restore attempt carrying whether a fresh master password
/// was needed and a human-readable message.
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
    return m == null || m.isEmpty
        ? '$shortLabel (HTTP ${httpStatus ?? "?"})'
        : '$shortLabel: $m';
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
  // Stable per-device id, loaded once at boot and stamped onto every
  // locally-touched account / tombstone so the LWW merge converges.
  String _deviceId = '';
  // Latest per-platform deletion versions survive restart and successful
  // uploads, so a late old cloud copy cannot resurrect an unbound account.
  final List<SyncTombstone> _tombstones = [];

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

  bool get enabled => _storage.syncEnabled;
  bool get hasLocalKey => _cachedKey != null;
  bool get needsRestore => _needsRestore;
  DateTime? get lastSyncAt => _lastSyncAt;

  /// The most recent local mutation across all bindings (bind/rebind/renew),
  /// for comparison against [cloudLastModified] in the sync settings UI.
  /// Null when there are no local bindings at all.
  DateTime? get localLastModified {
    final times = [
      ..._tpAuth.accountsForSync.map((a) => a.updatedAt),
      ..._tombstones.map((t) => t.deletedAt),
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
    if (_cachedKey == null) return null;
    final blob = await _readBlob();
    if (blob == null) return null;
    final dot = blob.indexOf('.');
    if (dot <= 0) return null;
    final inner = blob.substring(dot + 1);
    final plain = await SyncCrypto.decrypt(inner, _cachedKey!.key);
    if (plain == null) return null;
    final remote = SyncEnvelope.decode(plain);
    if (remote == null) return null;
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
    final s = await _storage.loadSyncMasterKey();
    _cachedKey = await CachedSyncKey.fromStorageString(s);
    final iso = _storage.syncLastAt;
    _lastSyncAt = iso == null ? null : DateTime.tryParse(iso);
    _deviceId = await _storage.ensureDeviceId();
    notifyListeners();
  }

  /// Persist [key] to secure storage + memory.
  Future<void> _cacheKey(CachedSyncKey key) async {
    _cachedKey = key;
    await _storage.saveSyncMasterKey(await key.toStorageString());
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

  /// Fetch the signed-in user's full Casdoor user object (the `data` field of
  /// the get-account response). Returns null on transport failure.
  Future<Map<String, dynamic>?> _getAccount(
    String token, {
    String? expectedUserId,
  }) async {
    final uri = Uri.parse('$_casdoorBaseUrl/api/get-account');
    Future<http.Response?> fetch(String accessToken) async {
      try {
        return await _client.get(uri, headers: _authHeaders(accessToken));
      } catch (e) {
        _debugLog('get-account transport error: ${e.runtimeType}', uri: uri);
        return null;
      }
    }

    var resp = await fetch(token);
    if (resp == null) return null;
    if (expectedUserId != null && _auth.session?.userId != expectedUserId) {
      return null;
    }
    if (resp.statusCode == 401) {
      final renewal = await _auth.tryRenewSession(force: true);
      if (expectedUserId != null && _auth.session?.userId != expectedUserId) {
        return null;
      }
      final renewedToken = _token();
      if (renewal.isUsable && renewedToken != null && renewedToken.isNotEmpty) {
        resp = await fetch(renewedToken);
        if (resp == null) return null;
        if (expectedUserId != null && _auth.session?.userId != expectedUserId) {
          return null;
        }
      } else {
        _debugLog('get-account HTTP 401 (renewal: ${renewal.name})', uri: uri);
        return null;
      }
    }
    if (resp.statusCode != 200) {
      _debugLog('get-account HTTP ${resp.statusCode}', uri: uri);
      return null;
    }
    try {
      return jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (e) {
      _debugLog('get-account JSON decode error: ${e.runtimeType}', uri: uri);
      return null;
    }
  }

  Future<String?> _readBlob({
    bool requireReadableAccount = false,
    String? expectedUserId,
  }) async {
    final userId = expectedUserId ?? _auth.session?.userId;
    final token = _token();
    final account = token == null || token.isEmpty
        ? null
        : await _getAccount(token, expectedUserId: userId);
    if (userId != null && _auth.session?.userId != userId) {
      if (requireReadableAccount) throw StateError('未登录主账号');
      return null;
    }
    if (account == null || account['status'] == 'error') {
      if (requireReadableAccount) throw StateError('无法读取云端备份');
      return null;
    }
    final user = account['data'] is Map ? account['data'] as Map : account;
    final properties = user['properties'];
    final blob = properties is Map ? properties[_blobKey] : null;
    return blob is String && blob.isNotEmpty ? blob : null;
  }

  Future<SyncCasdoorResult> _writeBlob(
    String? blob, {
    required String? expected,
    required String? userId,
  }) async {
    const signedOut = SyncCasdoorResult(false, msg: '未登录主账号');
    if (userId == null || _auth.session?.userId != userId) return signedOut;
    final token = _token();
    if (token == null || token.isEmpty) return signedOut;
    final body = jsonEncode({'expected': expected, 'value': blob});
    Future<http.Response> write(String accessToken) => _client.post(
          _backupWriteUri,
          headers: _authHeaders(accessToken),
          body: body,
        );

    int? status;
    try {
      var response = await write(token);
      if (_auth.session?.userId != userId) return signedOut;
      if (response.statusCode == 401) {
        final renewal = await _auth.tryRenewSession(force: true);
        if (_auth.session?.userId != userId) return signedOut;
        final renewedToken = _token();
        if (renewal.isUsable && renewedToken != null && renewedToken.isNotEmpty) {
          response = await write(renewedToken);
        } else if (renewal == SessionRenewalResult.transientError) {
          return const SyncCasdoorResult(false, httpStatus: 401, msg: '网络异常，续期失败，请稍后重试');
        } else {
          return const SyncCasdoorResult(false, httpStatus: 401, msg: '登录已过期，请重新登录');
        }
      }
      if (_auth.session?.userId != userId) return signedOut;
      status = response.statusCode;
      _debugLog('backup write: HTTP $status', uri: _backupWriteUri);
      if (status == 401) {
        return const SyncCasdoorResult(false, httpStatus: 401, msg: '登录已过期，请重新登录');
      }
      if (status == 409) {
        return const SyncCasdoorResult(false, httpStatus: 409, msg: '云端备份已更新，请重试');
      }
      final result = jsonDecode(response.body);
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

  /// True if the cloud user has a sync blob (i.e. another device set up sync).
  /// Does not decrypt — just checks presence. Cheap probe for the UI.
  Future<bool> cloudHasBlob() async => (await _readBlob()) != null;

  /// Probe Casdoor on login / cold start for an existing cloud backup when this
  /// device does not yet have a cached key. Surfaces [needsRestore] without
  /// turning on [enabled], so background pushes remain disabled until the user
  /// enters the master password to restore.
  Future<bool> probeRemoteBackup() async {
    final userId = _auth.session?.userId;
    if (userId == null || userId.isEmpty) return false;
    if (enabled && _cachedKey != null) {
      if (_needsRestore) {
        _needsRestore = false;
        notifyListeners();
      }
      return false;
    }
    final blob = await _readBlob();
    if (_auth.session?.userId != userId) return false;
    if (blob != null && _cachedKey == null) {
      if (!_needsRestore) {
        _needsRestore = true;
        notifyListeners();
      }
      return true;
    }
    if (_needsRestore) {
      _needsRestore = false;
      notifyListeners();
    }
    return false;
  }

  /// Serialize the current local bindings + retained tombstones into the
  /// envelope plaintext. Accounts are stamped with this device's id and a
  /// fresh [updatedAt] only via [touchLocal]; already-stamped accounts pass
  /// through unchanged.
  Future<SyncEnvelope> _localEnvelope() async => SyncEnvelope.fromLocal(
        ecard: await _ecard?.readSyncBinding(),
        accounts: _tpAuth.accountsForSync,
        tombstones: _tombstones,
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
    final deviceId = await _storage.ensureDeviceId();
    final now = DateTime.now().toUtc();
    final tombstone = SyncTombstone(platform: platform, deletedAt: now, deviceId: deviceId);
    // Replace any existing tombstone for the same platform (keep newest).
    _tombstones.removeWhere((t) => t.platform == platform);
    _tombstones.add(tombstone);
    await _storage.saveThirdPartyTombstones(_tombstones);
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
  bool _pushPending = false;
  bool _applyingRemoteMerge = false;

  Future<SyncCasdoorResult> push() {
    final current = _pushInFlight;
    if (current != null) {
      _pushPending = true;
      return current;
    }
    final pending = _drainPushes().whenComplete(() => _pushInFlight = null);
    _pushInFlight = pending;
    return pending;
  }

  Future<SyncCasdoorResult> _drainPushes() async {
    late SyncCasdoorResult result;
    do {
      _pushPending = false;
      result = await _pushOnce();
    } while (_pushPending);
    return result;
  }

  Future<SyncCasdoorResult> _pushOnce() async {
    final key = _cachedKey;
    final userId = _auth.session?.userId;
    bool stillActive() =>
        enabled && identical(_cachedKey, key) && userId != null && _auth.session?.userId == userId;
    if (!stillActive()) {
      return const SyncCasdoorResult(false, msg: '云同步未开启或缺少主密码');
    }

    late SyncCasdoorResult res;
    late SyncEnvelope uploaded;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final remoteBlob = await _readBlob(requireReadableAccount: true, expectedUserId: userId);
        if (!stillActive()) return const SyncCasdoorResult(false, msg: '云同步已停止');
        if (remoteBlob == null) {
          res = const SyncCasdoorResult(false, msg: '云端备份已关闭');
          break;
        }
        final local = await _localEnvelope();
        if (!stillActive()) return const SyncCasdoorResult(false, msg: '云同步已停止');
        final dot = remoteBlob.indexOf('.');
        final plain = dot < 0
            ? null
            : await SyncCrypto.decrypt(remoteBlob.substring(dot + 1), key!.key);
        if (!stillActive()) return const SyncCasdoorResult(false, msg: '云同步已停止');
        final remote = plain == null ? null : SyncEnvelope.decode(plain);
        if (remote == null) throw StateError('无法解密云端备份');
        uploaded = local.mergeWith(remote);
        final inner = await SyncCrypto.encrypt(uploaded.encode(), key!.key);
        if (!stillActive()) return const SyncCasdoorResult(false, msg: '云同步已停止');
        res = await _writeBlob(
          '${base64.encode(key.salt)}.$inner',
          expected: remoteBlob,
          userId: userId,
        );
        if (!stillActive()) return const SyncCasdoorResult(false, msg: '云同步已停止');
      } catch (_) {
        if (!stillActive()) return const SyncCasdoorResult(false, msg: '云同步已停止');
        res = const SyncCasdoorResult(false, msg: '无法读取云端备份，请先恢复或重试云同步');
      }
      if (res.httpStatus != 409) break;
    }

    if (!stillActive()) return const SyncCasdoorResult(false, msg: '云同步已停止');
    _lastError = res.ok ? null : res.msg;
    if (res.ok) {
      final settled = (await _localEnvelope()).mergeWith(uploaded);
      if (!stillActive()) return const SyncCasdoorResult(false, msg: '云同步已停止');
      await _mergeTombstones(settled.tombstones);
      if (!stillActive()) return const SyncCasdoorResult(false, msg: '云同步已停止');
      final removed = ThirdPartyPlatform.values
          .where((p) => !settled.accounts.any((a) => a.platform == p))
          .toSet();
      _applyingRemoteMerge = true;
      try {
        await _tpAuth.applySyncMerge(settled.accounts, removed);
      } finally {
        _applyingRemoteMerge = false;
      }
      if (!stillActive()) return const SyncCasdoorResult(false, msg: '云同步已停止');
      await _tpAuth.markIdsBackedUp(uploaded.ids);
      if (!stillActive()) return const SyncCasdoorResult(false, msg: '云同步已停止');
      await _applyCampusSync(uploaded);
      if (!stillActive()) return const SyncCasdoorResult(false, msg: '云同步已停止');
      await _ecard?.applySyncBinding(settled.ecard);
      if (!stillActive()) return const SyncCasdoorResult(false, msg: '云同步已停止');
      _lastSyncAt = DateTime.now();
      await _storage.setSyncLastAt(_lastSyncAt!.toIso8601String());
    }
    notifyListeners();
    return res;
  }

  /// Pull the cloud blob and merge it with the local state using per-platform
  /// last-writer-wins (with [deviceId] tie-break and tombstones for
  /// deletions). Unlike a blind overwrite, a local binding newer than the
  /// cloud copy is preserved, and a cloud deletion (tombstone) newer than a
  /// local binding removes it locally. Throws [NeedMasterPassword] if no key
  /// is cached on this device.
  Future<void> pull() async {
    final userId = _auth.session?.userId;
    final key = _cachedKey;
    bool stillActive() =>
        enabled &&
        userId != null &&
        _auth.session?.userId == userId &&
        (key == null || identical(_cachedKey, key));
    if (!enabled || userId == null) return;
    final blob = await _readBlob(expectedUserId: userId);
    if (!enabled || _auth.session?.userId != userId) return;
    if (blob == null) return;
    if (_cachedKey == null) {
      _needsRestore = true;
      notifyListeners();
      throw NeedMasterPassword();
    }
    final activeKey = _cachedKey!;
    final dot = blob.indexOf('.');
    if (dot <= 0) return;
    final inner = blob.substring(dot + 1);
    final plain = await SyncCrypto.decrypt(inner, activeKey.key);
    if (!enabled || _auth.session?.userId != userId || !identical(_cachedKey, activeKey)) return;
    if (plain == null) {
      // Cached key no longer matches the cloud blob (master password was
      // changed on another device). Force re-entry.
      _needsRestore = true;
      await _clearCachedKey();
      notifyListeners();
      throw NeedMasterPassword();
    }
    final remote = SyncEnvelope.decode(plain);
    if (remote == null) return;
    final local = SyncEnvelope.fromLocal(
      ecard: await _ecard?.readSyncBinding(),
      accounts: _tpAuth.accountsForSync,
      tombstones: _tombstones,
    );
    if (!enabled || _auth.session?.userId != userId || !identical(_cachedKey, activeKey)) return;
    final merged = local.mergeWith(remote);
    await _mergeTombstones(merged.tombstones);
    if (!enabled || _auth.session?.userId != userId || !identical(_cachedKey, activeKey)) return;
    // Apply the merged account set locally. applySyncMerge does NOT record
    // tombstones (the merge already accounted for them); it just writes the
    // winning account per platform and clears platforms whose tombstone won.
    final removed = ThirdPartyPlatform.values
        .where(
          (p) => !merged.accounts.any((a) => a.platform == p),
        )
        .toSet();
    _applyingRemoteMerge = true;
    try {
      await _tpAuth.applySyncMerge(merged.accounts, removed);
    } finally {
      _applyingRemoteMerge = false;
    }
    if (!stillActive()) return;
    await _tpAuth.markIdsBackedUp(remote.ids);
    if (!stillActive()) return;
    await _applyCampusSync(merged);
    if (!stillActive()) return;
    await _ecard?.applySyncBinding(merged.ecard);
    if (!stillActive()) return;
    _lastSyncAt = DateTime.now();
    await _storage.setSyncLastAt(_lastSyncAt!.toIso8601String());
    _needsRestore = false;
    // If the merge produced a state that differs from the cloud (e.g. a local
    // account won), push the merged envelope back so other devices converge.
    if (!_envelopeEquals(remote, merged) && stillActive()) {
      await push();
    }
    notifyListeners();
  }

  /// Order-independent structural equality between two envelopes — enough to
  /// decide whether a pull changed anything worth pushing back.
  bool _envelopeEquals(SyncEnvelope a, SyncEnvelope b) {
    if (jsonEncode(a.ecard?.toJson()) != jsonEncode(b.ecard?.toJson())) return false;
    if (jsonEncode(a.unknown) != jsonEncode(b.unknown)) return false;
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
          ax.deviceId != bx.deviceId) {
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
          ta.deviceId != tb.deviceId) {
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

  /// First-time setup on a device that is not syncing yet: derive a key from
  /// [password] (fresh salt), cache it, and push current bindings.
  ///
  /// When the cloud already holds a backup — typically another device's — the
  /// caller confirms the overwrite and passes [overwriteRemote]. Without that
  /// confirmation the call refuses, so a thin local state cannot silently
  /// replace a good backup.
  Future<SyncOutcome> setupWithMasterPassword(
    String password, {
    bool overwriteRemote = false,
  }) async {
    if (password.isEmpty) {
      return const SyncOutcome(ok: false, message: '主密码不能为空');
    }
    final userId = _auth.session?.userId;
    final previous = await _readBlob(expectedUserId: userId);
    if (userId == null || _auth.session?.userId != userId) {
      return const SyncOutcome(ok: false, message: '未登录主账号');
    }
    final remoteExists = previous != null;
    if (remoteExists && !overwriteRemote) {
      // Cloud already has a backup — user should restore, not set up fresh.
      return const SyncOutcome(
        ok: false,
        message: '云端已存在备份，请改用「恢复」并输入主密码',
      );
    }
    final payload = await _localEnvelope();
    final encrypted = await SyncCrypto.encryptWithNewKey(payload.encode(), password);
    final res = await _writeBlob(
      encrypted.blob,
      expected: previous,
      userId: userId,
    );
    if (!res.ok) {
      _lastError = res.msg;
      return SyncOutcome(
        ok: false,
        message: res.describe('写入云端失败'),
      );
    }
    if (_auth.session?.userId != userId) {
      return const SyncOutcome(ok: false, message: '主账号已退出');
    }
    await _cacheKey(encrypted.cachedKey);
    await _tpAuth.markIdsBackedUp(payload.ids);
    await _storage.setSyncEnabled(true);
    _lastSyncAt = DateTime.now();
    await _storage.setSyncLastAt(_lastSyncAt!.toIso8601String());
    _needsRestore = false;
    _lastError = null;
    if (jsonEncode(payload.ids?.toJson()) !=
        jsonEncode(_tpAuth.idsBinding?.toJson())) {
      final latest = await push();
      if (!latest.ok) return SyncOutcome(ok: false, message: latest.describe('最新 IDS 绑定备份失败'));
    }
    notifyListeners();
    return SyncOutcome(
      ok: true,
      message: remoteExists ? '云同步已开启（已覆盖云端备份）' : '云同步已开启',
    );
  }

  /// Restore on a device that has a cloud blob but no cached key: verify
  /// [password] decrypts the blob, cache the key, then merge (same LWW as
  /// [pull]) so a non-empty local state is not blindly overwritten. On a
  /// truly fresh device the local side is empty and the merge result equals
  /// the cloud snapshot.
  Future<SyncOutcome> restoreWithMasterPassword(String password) async {
    final blob = await _readBlob();
    if (blob == null) {
      return const SyncOutcome(ok: false, message: '云端没有可恢复的备份');
    }
    final decrypted = await SyncCrypto.decryptAndDeriveKey(blob, password);
    if (decrypted == null) {
      return const SyncOutcome(ok: false, message: '主密码不正确');
    }
    final remote = SyncEnvelope.decode(decrypted.plaintext);
    if (remote == null) {
      return const SyncOutcome(ok: false, message: '云端备份格式损坏');
    }
    await _cacheKey(decrypted.cachedKey);
    final local = SyncEnvelope.fromLocal(
      ecard: await _ecard?.readSyncBinding(),
      accounts: _tpAuth.accountsForSync,
      tombstones: _tombstones,
    );
    final merged = local.mergeWith(remote);
    await _mergeTombstones(merged.tombstones);
    final removed = ThirdPartyPlatform.values
        .where((p) => !merged.accounts.any((a) => a.platform == p))
        .toSet();
    _applyingRemoteMerge = true;
    try {
      await _tpAuth.applySyncMerge(merged.accounts, removed);
    } finally {
      _applyingRemoteMerge = false;
    }
    await _tpAuth.markIdsBackedUp(remote.ids);
    await _applyCampusSync(merged);
    await _ecard?.applySyncBinding(merged.ecard);
    await _storage.setSyncEnabled(true);
    _lastSyncAt = DateTime.now();
    await _storage.setSyncLastAt(_lastSyncAt!.toIso8601String());
    _needsRestore = false;
    _lastError = null;
    // Push the merged envelope back so the cloud reflects this device's
    // local winners (and so other devices converge on the next pull).
    await push();
    notifyListeners();
    return const SyncOutcome(ok: true, message: '已从云端恢复绑定');
  }

  /// Change the master password: verify [oldPassword], re-encrypt current
  /// bindings with a fresh key (new salt), push, cache new key. Other devices'
  /// cached keys become invalid and will prompt for the new password.
  Future<SyncOutcome> changeMasterPassword(
    String oldPassword,
    String newPassword,
  ) async {
    if (newPassword.isEmpty) {
      return const SyncOutcome(ok: false, message: '新主密码不能为空');
    }
    final userId = _auth.session?.userId;
    final blob = await _readBlob(expectedUserId: userId);
    if (userId == null || _auth.session?.userId != userId) {
      return const SyncOutcome(ok: false, message: '未登录主账号');
    }
    if (blob == null) {
      return const SyncOutcome(ok: false, message: '云端没有备份，无法验证旧密码');
    }
    final plain = await SyncCrypto.decryptWithSalt(blob, oldPassword);
    if (plain == null) {
      return const SyncOutcome(ok: false, message: '旧主密码不正确');
    }
    final encrypted = await SyncCrypto.encryptWithNewKey(plain, newPassword);
    final res = await _writeBlob(
      encrypted.blob,
      expected: blob,
      userId: userId,
    );
    if (!res.ok) {
      _lastError = res.msg;
      return SyncOutcome(ok: false, message: res.describe('写入云端失败'));
    }
    if (_auth.session?.userId != userId) {
      return const SyncOutcome(ok: false, message: '主账号已退出');
    }
    await _cacheKey(encrypted.cachedKey);
    _lastSyncAt = DateTime.now();
    await _storage.setSyncLastAt(_lastSyncAt!.toIso8601String());
    _lastError = null;
    notifyListeners();
    return const SyncOutcome(ok: true, message: '主密码已更新');
  }

  /// Disable sync and wipe the cloud blob + local key. Bindings on this device
  /// are kept; other devices keep their local copies but lose cloud backup.
  Future<SyncOutcome> disable() async {
    final userId = _auth.session?.userId;
    final previous = await _readBlob(expectedUserId: userId);
    if (userId == null || _auth.session?.userId != userId) {
      return const SyncOutcome(ok: false, message: '未登录主账号');
    }
    final res = await _writeBlob(null, expected: previous, userId: userId);
    if (!res.ok) {
      _lastError = res.msg;
      return SyncOutcome(ok: false, message: res.describe('清除云端备份失败'));
    }
    if (_auth.session?.userId != userId) {
      return const SyncOutcome(ok: false, message: '主账号已退出');
    }
    await clearLocalStateOnLogout();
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
    _tombstones.clear();
    await _clearCachedKey();
    await _storage.saveThirdPartyTombstones(_tombstones);
    await _storage.setSyncEnabled(false);
    await _storage.setSyncLastAt('');
    notifyListeners();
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
