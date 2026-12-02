import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../features/campus_card/core/async_mutex.dart';
import '../models/user_session.dart';
import '../utils/user_display_name.dart';
import 'api_base_url.dart';
import 'debug_logger.dart';
import 'http_client.dart';
import 'storage_service.dart';
import 'uni_auth_service.dart';

/// Result of attempting to renew the GeekPie Uni-Auth (Casdoor) SSO session.
///
/// Separating [expired] from [transientError] keeps offline launches, DNS/TLS
/// hiccups, timeouts, and 5xx outages from falsely telling the user their
/// login expired.
enum SessionRenewalResult {
  /// The stored access token still has plenty of lifetime left; no network
  /// request was sent.
  skipped,

  /// The refresh token grant succeeded and the updated tokens are usable.
  renewed,

  /// No logged-in session or no stored refresh token (legacy session).
  unavailable,

  /// Casdoor explicitly rejected the refresh token (`invalid_grant` /
  /// `invalid_token`). The user must sign in again.
  expired,

  /// Network, timeout, proxy, 5xx, storage, or other transient failure. The
  /// stored refresh token may still succeed once connectivity recovers.
  transientError;

  /// True when the session can be used right now (fresh enough to skip or just
  /// renewed).
  bool get isUsable => this == skipped || this == renewed;

  /// True only when the server explicitly rejected the refresh grant.
  bool get isExpired => this == expired;
}

class AuthSessionChangedException implements Exception {
  const AuthSessionChangedException();

  @override
  String toString() => '登录状态已变化，请重新登录';
}

/// AuthService owns ONLY the primary account: the GeekPie Uni-Auth (Casdoor)
/// SSO identity session. It knows nothing about CASTGC, IDS, or any
/// campus-system credential — those live in [ThirdPartyAuthService] (the IDS
/// binding) and are the single source of truth for every CASTGC-dependent
/// feature. Keeping that boundary means an SSO-only user is correctly "logged
/// in" without implying they can reach eGate-gated services.
class AuthService extends ChangeNotifier {
  final StorageService _storage;
  final LoggingHttpClient _http;
  final UniAuthService _uniAuth;

  late final _sessionCommits = AsyncMutex();
  int _sessionGeneration = 0;
  UserSession? _session;
  bool _loading = false;

  String get _baseUrl => apiBaseUrl(_storage);

  UserSession? get session => _session;
  bool get isLoggedIn => _session != null;
  bool get loading => _loading;
  int get sessionGeneration => _sessionGeneration;

  /// Commits local work only while the originating sign-in is still current.
  /// Authentication changes wait for this short persistence phase.
  Future<T?> commitForSession<T>(
    int generation,
    Future<T> Function() commit,
  ) =>
      _sessionCommits.protect(() async {
        if (_session == null || _sessionGeneration != generation) return null;
        return await commit();
      });

  // Optional callback fired after primary-account logout so dependent
  // services (e.g. third-party bindings) can clear themselves. Injected
  // post-construction from main.dart to avoid circular construction.
  Future<void> Function()? onLogout;

  /// Fired after a successful SSO login (post-save). SyncService uses it to
  /// pull cloud bindings onto a freshly-logged-in device. Injected from
  /// main.dart to avoid a circular construction dependency.
  Future<void> Function()? onLogin;

  AuthService(this._storage, this._http, this._uniAuth, {DebugLogger? logger}) : _logger = logger;

  final DebugLogger? _logger;

  // -- Initialization & token renewal --

  /// Load the persisted session from secure storage. Pure local I/O —
  /// safe to await on the boot critical path. Network token renewal is
  /// the caller's responsibility (kick it off after `runApp`).
  Future<void> loadSession() => _sessionCommits.protect(() async {
        _session = await _storage.loadSession();
        _sessionGeneration++;
        notifyListeners();
      });

  /// Backwards-compatible alias. Network renew is no longer awaited here;
  /// use [tryRenewSession] explicitly if you need it.
  Future<void> initialize() => loadSession();

  /// How close to expiry the access token has to be before a refresh token is
  /// spent on renewing it. Casdoor rotates refresh tokens on use and the access
  /// token lives for days here, so renewing on every launch would churn
  /// credentials for nothing.
  static const renewWindow = Duration(hours: 12);

  /// Whether the stored access token is close enough to expiry to be worth
  /// renewing. An unknown or unreadable expiry renews: not knowing is a reason
  /// to check, not to wait.
  static bool needsRenewal(String? expiresAt, DateTime now, Duration window) {
    final parsed = DateTime.tryParse(expiresAt ?? '');
    if (parsed == null) return true;
    return parsed.isBefore(now.add(window));
  }

  Future<SessionRenewalResult>? _renewal;

  /// Renew the SSO access token via Casdoor's refresh-token grant, unless it
  /// still has [renewWindow] left and [force] is not set. On success the rotated
  /// tokens are persisted into the session. Returns a [SessionRenewalResult]
  /// (no throw) so callers can distinguish a genuinely expired/revoked grant
  /// ([SessionRenewalResult.expired]) from offline/timeout/5xx failures
  /// ([SessionRenewalResult.transientError]) and legacy sessions without a
  /// refresh token ([SessionRenewalResult.unavailable]).
  ///
  /// Single-flight: Casdoor rotates the refresh token, so two concurrent
  /// renewals would consume each other's credential and one would be refused —
  /// which looks exactly like a dead session.
  Future<SessionRenewalResult> tryRenewSession({bool force = false}) {
    final active = _renewal;
    if (active != null) return active;
    if (_session == null) {
      return Future.value(SessionRenewalResult.unavailable);
    }
    if (!force &&
        !needsRenewal(
          _session?.geekpieExpiresAt,
          DateTime.now(),
          renewWindow,
        )) {
      final left = _timeLeft();
      final line = 'token refresh: skipped, $left left';
      if (kDebugMode) debugPrint('[sso] $line');
      _logger?.log(
        method: 'SSO',
        uri: Uri.https('auth.geekpie.club'),
        tag: 'SSO',
        responseSummary: {'event': line},
      );
      return Future.value(SessionRenewalResult.skipped);
    }
    late final Future<SessionRenewalResult> operation;
    operation = _performRenewal().whenComplete(() {
      if (identical(_renewal, operation)) _renewal = null;
    });
    _renewal = operation;
    return operation;
  }

  /// How much of the access token is left, for the trace line.
  String _timeLeft() {
    final expiry = DateTime.tryParse(_session?.geekpieExpiresAt ?? '');
    if (expiry == null) return 'unknown';
    final left = expiry.difference(DateTime.now());
    if (left.isNegative) return 'expired';
    final hours = left.inHours;
    return hours >= 24 ? '${hours ~/ 24}d ${hours % 24}h' : '${hours}h';
  }

  Future<SessionRenewalResult> _performRenewal() async {
    final session = _session;
    final generation = _sessionGeneration;
    if (session == null) return SessionRenewalResult.unavailable;
    final refreshToken = session.geekpieRefreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      return SessionRenewalResult.unavailable;
    }

    try {
      final tokens = await _uniAuth.refresh(refreshToken);
      final committed = await commitForSession(generation, () async {
        final current = _session!;
        if (current.geekpieRefreshToken != refreshToken) {
          return SessionRenewalResult.unavailable;
        }
        final rotated = tokens.refreshToken;
        final jwtDisplayName = casdoorDisplayNameFromJwt(
          tokens.accessToken,
          currentSessionUserName: current.userName,
        );
        final updated = current.copyWith(
          userName: jwtDisplayName ?? current.userName,
          geekpieToken: tokens.accessToken,
          geekpieExpiresAt: tokens.expiresAt ?? current.geekpieExpiresAt,
          geekpieRefreshToken: rotated != null && rotated.isNotEmpty ? rotated : refreshToken,
        );
        try {
          await _storage.saveSession(updated);
        } catch (error) {
          if (updated.geekpieRefreshToken == refreshToken) {
            _logRenewalOutcome(SessionRenewalResult.transientError, error);
            return SessionRenewalResult.transientError;
          }
          // The old credential may no longer be accepted after rotation.
          _logRenewalOutcome(SessionRenewalResult.renewed, error);
        }
        _session = updated;
        notifyListeners();
        return SessionRenewalResult.renewed;
      });
      return committed ?? SessionRenewalResult.unavailable;
    } on SsoRefreshException catch (e) {
      if (_sessionGeneration != generation ||
          _session?.userId != session.userId ||
          _session?.geekpieRefreshToken != refreshToken) {
        return SessionRenewalResult.unavailable;
      }
      final result =
          e.isInvalidGrant ? SessionRenewalResult.expired : SessionRenewalResult.transientError;
      _logRenewalOutcome(result, e);
      return result;
    } catch (e) {
      if (_sessionGeneration != generation ||
          _session?.userId != session.userId ||
          _session?.geekpieRefreshToken != refreshToken) {
        return SessionRenewalResult.unavailable;
      }
      _logRenewalOutcome(
        SessionRenewalResult.transientError,
        e,
      );
      return SessionRenewalResult.transientError;
    }
  }

  void _logRenewalOutcome(
    SessionRenewalResult result,
    Object error,
  ) {
    final parts = <String>[
      'token refresh: outcome=${result.name}',
      'error=${error.runtimeType}',
      if (error is SsoRefreshException && error.statusCode != null) 'status=${error.statusCode}',
      if (error is SsoRefreshException &&
          const {
            'invalid_grant',
            'invalid_token',
            'invalid_client',
            'server_error',
            'temporarily_unavailable',
          }.contains(error.oauthError))
        'oauth=${error.oauthError}',
      if (error is SsoRefreshException && error.cause != null) 'cause=${error.cause.runtimeType}',
    ];
    final line = parts.join(' ');
    if (kDebugMode) debugPrint('[sso] $line');
    _logger?.log(
      method: 'SSO',
      uri: Uri.https('auth.geekpie.club'),
      statusCode: error is SsoRefreshException ? error.statusCode : null,
      tag: 'SSO',
      error: line,
    );
  }

  // -- GeekPie Uni-Auth Login --

  Future<UserSession> geekpieLogin(SsoTokens tokens) async {
    final generation = _sessionGeneration;
    _loading = true;
    notifyListeners();
    try {
      final resp = await _http.post(
        Uri.parse('$_baseUrl/auth/geekpie'),
        headers: _jsonHeaders(),
        body: jsonEncode({'token': tokens.accessToken}),
        tag: 'geekpieLogin',
      );

      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['success'] != true) {
        throw Exception(data['error'] as String? ?? 'Login failed');
      }

      final rawUserName = data['userName'] as String? ?? '';
      final resolvedUserName = casdoorDisplayNameFromJwt(
            tokens.accessToken,
            currentSessionUserName: rawUserName,
          ) ??
          rawUserName;

      final next = UserSession(
        userId: data['userId'] as String? ?? '',
        userName: resolvedUserName,
        schoolName: '上海科技大学',
        createdAt: DateTime.now(),
        geekpieToken: tokens.accessToken,
        geekpieExpiresAt: tokens.expiresAt,
        geekpieRefreshToken: tokens.refreshToken,
      );

      await _sessionCommits.protect(() async {
        if (_sessionGeneration != generation) {
          throw const AuthSessionChangedException();
        }
        if (_session != null && _session?.userId != next.userId) {
          await _logout();
        }
        await _storage.saveSession(next);
        _renewal = null;
        _session = next;
        _sessionGeneration++;
        notifyListeners();
      });
      final hook = onLogin;
      if (hook != null) {
        // Fire-and-forget: a sync pull failure must not break login UX.
        unawaited(hook());
      }
      return next;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> deleteAccount({
    required String expectedUserId,
  }) async {
    final generation = _sessionGeneration;
    void checkIdentity() {
      if (expectedUserId.isEmpty ||
          _session?.userId != expectedUserId ||
          _sessionGeneration != generation) {
        throw Exception('登录账号已变化，请重新打开注销页面。');
      }
    }

    checkIdentity();
    await tryRenewSession();
    checkIdentity();
    final token = _session?.geekpieToken;
    if (token == null || token.isEmpty) {
      throw Exception('登录已失效，请重新登录。');
    }
    await _uniAuth.deleteAccount(token, expectedUserId);
    await commitForSession(generation, () async {
      try {
        await _storage.setSyncEnabled(false);
        await _storage.clearSyncMasterKey();
        await _storage.saveThirdPartyTombstones([]);
        await _storage.setSyncLastAt('');
        await _storage.clearSyncOwner();
      } finally {
        await _logout();
      }
    });
  }

  // -- Logout --

  Future<void> logout() => _sessionCommits.protect(_logout);

  Future<void> _logout() async {
    _renewal = null;
    _session = null;
    _sessionGeneration++;
    notifyListeners();
    try {
      await _storage.clearSession();
    } finally {
      final hook = onLogout;
      if (hook != null) {
        try {
          await hook();
        } catch (_) {}
      }
      notifyListeners();
    }
  }

  // -- Private helpers --

  Map<String, String> _jsonHeaders() => {
        'Content-Type': 'application/json; charset=UTF-8',
      };
}
