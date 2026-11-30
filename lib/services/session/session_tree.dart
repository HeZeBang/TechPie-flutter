import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../models/third_party_account.dart';
import '../ecourse_client.dart';
import '../http_client.dart';
import 'cookie_provider.dart';
import 'session_node.dart';

/// The unified session tree.
///
/// Topology (built once at construction):
/// ```
/// SessionTree
/// ├── ids         (local IDS software Passkey login)
/// │   ├── eams        (child, local CAS login)
/// │   ├── elearning   (child, local CAS login)
/// │   ├── egateApp    (child, local CAS login)
/// │   └── oa          (child, local CAS login)
/// ├── gradescope  (top-level, account+password bind, bearer token)
/// └── hydro       (top-level, account+password bind, sid cookie)
/// ```
///
/// The facade ([ThirdPartyAuthService]) feeds account mutations in via
/// [setAccount]. Child nodes (eams/elearning) carry no account — their
/// credential is a derived cookie minted on demand from the parent's tgc.
class SessionTree extends ChangeNotifier {
  SessionTree({
    required this.persist,
    required this.http,
    required this.baseUrl,
    this.localAccountRenew,
    this.localCanRenew,
    this.localCookieMint,
    this.persistDerived,
    this.recordRenewStatus,
    this.persistProbe,
    this.persistRenewTimestamp,
    this.awaitHydration,
  }) {
    ids = SessionNode(
      id: 'ids',
      persist: persist,
      http: http,
      baseUrl: baseUrl,
      renewMode: RenewMode.idsPasskey,
      localAccountRenew: localAccountRenew,
      localCanRenew: localCanRenew,
      recordRenewStatus: recordRenewStatus,
      persistProbe: persistProbe,
      persistRenewTimestamp: persistRenewTimestamp,
      renewSchedule: RenewSchedule.idsDefault,
    );
    gradescope = SessionNode(
      id: 'gradescope',
      persist: persist,
      http: http,
      baseUrl: baseUrl,
      renewPath: '/auth/third-party/gradescope',
      renewMode: RenewMode.password,
      apiPath: 'gradescope',
      recordRenewStatus: recordRenewStatus,
      keepaliveConfig: const KeepaliveConfig(method: 'HEAD', path: '/'),
      persistProbe: persistProbe,
      persistRenewTimestamp: persistRenewTimestamp,
      renewSchedule: RenewSchedule.accountExpiry,
    );
    hydro = SessionNode(
      id: 'hydro',
      persist: persist,
      http: http,
      baseUrl: baseUrl,
      renewPath: '/auth/third-party/hydro',
      renewMode: RenewMode.password,
      apiPath: 'hydro',
      recordRenewStatus: recordRenewStatus,
      keepaliveConfig: const KeepaliveConfig(method: 'HEAD', path: '/'),
      persistProbe: persistProbe,
      persistRenewTimestamp: persistRenewTimestamp,
      renewSchedule: RenewSchedule.accountExpiry,
    );
    eams = SessionNode(
      id: 'eams',
      persist: persist,
      http: http,
      baseUrl: baseUrl,
      parent: ids,
      localCookieMint: localCookieMint,
      renewMode: RenewMode.parentCookie,
      persistDerived: persistDerived,
      recordRenewStatus: recordRenewStatus,
      persistProbe: persistProbe,
      persistRenewTimestamp: persistRenewTimestamp,
      renewSchedule: RenewSchedule.derivedCookie,
      keepaliveConfig: KeepaliveConfig(
        path: 'https://eams.shanghaitech.edu.cn/eams/stdDetail.action',
        bodyRegex: RegExp(r'姓名[：:]\s*</td>\s*<td[^>]*>([^<]+)</td>'),
      ),
    );
    elearning = SessionNode(
      id: 'elearning',
      persist: persist,
      http: http,
      baseUrl: baseUrl,
      parent: ids,
      localCookieMint: localCookieMint,
      renewMode: RenewMode.parentCookie,
      persistProbe: persistProbe,
      persistRenewTimestamp: persistRenewTimestamp,
      renewSchedule: RenewSchedule.derivedCookie,
      persistDerived: persistDerived,
      recordRenewStatus: recordRenewStatus,
      keepaliveConfig: KeepaliveConfig(
        path:
            'https://elearning.shanghaitech.edu.cn:8443/webapps/portal/execute/tabs/tabAction'
            '?tab_tab_group_id=_1_1',
        bodyRegex: RegExp(r'欢迎[，,]\s*(.+?)\s*&ndash;'),
      ),
    );
    ecourse = SessionNode(
      id: EcourseClient.platform,
      persist: persist,
      http: http,
      baseUrl: baseUrl,
      parent: ids,
      localCookieMint: localCookieMint,
      renewMode: RenewMode.parentCookie,
    );
    egateApp = SessionNode(
      id: 'egateApp',
      persist: persist,
      http: http,
      baseUrl: baseUrl,
      parent: ids,
      localCookieMint: localCookieMint,
      persistProbe: persistProbe,
      renewSchedule: RenewSchedule.derivedCookie,
      persistRenewTimestamp: persistRenewTimestamp,
      renewMode: RenewMode.parentCookie,
      persistDerived: persistDerived,
      recordRenewStatus: recordRenewStatus,
      keepaliveConfig: KeepaliveConfig(
        method: 'POST',
        path:
            'https://egate.shanghaitech.edu.cn/xsfw/sys/jbxxapp/modules/jbxx/hqdlxsjpcxx.do',
        preFlightPath:
            'https://egate.shanghaitech.edu.cn/xsfw/sys/funauthapp/api/getAppConfig/'
            'xshdapp-4770201649822494.do?v=0918614558578972',
        successCheck: (r) {
          if (r.statusCode != 200) return false;
          final data = jsonDecode(r.body);
          return data['code'] == '0';
        },
        displayText: (r) {
          final data = jsonDecode(r.body);
          final rows = ((data['datas'] as Map?)?['hqdlxsjpcxx']
              as Map?)?['rows'] as List?;
          return (rows?.firstOrNull as Map?)?['XSBH'] as String? ?? '';
        },
      ),
    );
    oa = SessionNode(
      id: 'oa', persist: persist, http: http, baseUrl: baseUrl,
      parent: ids, renewMode: RenewMode.parentCookie,
      localCookieMint: localCookieMint, persistDerived: persistDerived,
      recordRenewStatus: recordRenewStatus, persistRenewTimestamp: persistRenewTimestamp,
      renewSchedule: RenewSchedule.derivedCookie,
    );
    ids.attachChild(oa);
    ids.attachChild(eams);
    ids.attachChild(elearning);
    ids.attachChild(ecourse);
    ids.attachChild(egateApp);

    // Only top-level node notifications propagate up to the tree (facade →
    // UI / sync / auto-refetch). Child nodes (eams/elearning) mint cookies
    // as a side-effect of withCookie — their notifyListeners would otherwise
    // trigger _onDepsChanged → fetchAssignments → re-mint, a feedback loop.
    // Child notifications still fire for direct listeners on the node itself
    // (e.g. withCookie's epoch checks read node state directly, not via tree).
    for (final n in [ids, gradescope, hydro]) {
      n.addListener(notifyListeners);
    }
    for (final n in [ids, gradescope, hydro, eams, elearning, egateApp, oa]) {
      n.awaitHydration = awaitHydration;
    }
  }
  final Future<ThirdPartyAccount> Function(ThirdPartyAccount current)? localAccountRenew;
  final bool Function()? localCanRenew;
  final Future<String> Function(String nodeId, Map<String, dynamic> root)? localCookieMint;
  final PersistAccount persist;
  final PersistDerivedCookie? persistDerived;
  final PersistProbe? persistProbe;

  /// Optional boot gate shared by every node. Null means no gating.
  final Future<void> Function()? awaitHydration;
  final PersistRenewStatus? recordRenewStatus;
  final PersistRenewTimestamp? persistRenewTimestamp;
  final LoggingHttpClient http;
  final BaseUrlGetter baseUrl;

  late final SessionNode ids;
  late final SessionNode gradescope;
  late final SessionNode hydro;
  late final SessionNode eams;
  late final SessionNode elearning;
  late final SessionNode ecourse;
  late final SessionNode egateApp;
  late final SessionNode oa;

  /// All top-level nodes in a stable order.
  List<SessionNode> get roots => [ids, gradescope, hydro];

  /// Lookup a top-level node by [ThirdPartyPlatform]. Child nodes (eams/
  /// elearning) are accessed directly via [eams]/[elearning].
  SessionNode nodeFor(ThirdPartyPlatform p) => switch (p) {
        ThirdPartyPlatform.ids => ids,
        ThirdPartyPlatform.gradescope => gradescope,
        ThirdPartyPlatform.hydro => hydro,
      };

  /// Feed an account mutation from the facade into the matching top-level
  /// node. Used by bind/unbind/replaceAll/updateRaw. Child nodes ignore
  /// this (they carry no account).
  void setAccount(ThirdPartyPlatform p, ThirdPartyAccount? acc) {
    nodeFor(p).setAccount(acc);
  }

  /// Hydrate a child node's derived cookie from persistent storage at boot.
  /// Called by the facade after accounts are loaded so cold start can skip
  /// the SSO bounce if a valid derived cookie is still on disk.
  void setDerivedCookie(String nodeId, String? cookie) {
    final node = switch (nodeId) {
      'eams' => eams,
      'elearning' => elearning,
      'egateApp' => egateApp,
      'oa' => oa,
      _ => null,
    };
    node?.setDerivedCookie(cookie);
  }

  // -- The anti-storm 401-renew-retry helper (two-level) --

  /// Run [action] with the cookie view from [node]. On a response the caller
  /// flags as expired (via [isExpired]), renew the node exactly once (shared
  /// across all concurrent callers) and retry with the fresh cookie. If a
  /// concurrent renew already advanced the cookie epoch since [action]
  /// captured it, skip the renew entirely and just retry with the new cookie.
  ///
  /// For non-top-level nodes (eams/elearning), a failed first-level retry
  /// triggers a second-level fallback ONLY if the child's renew failure was
  /// a credential error (HTTP 401 = parent tgc stale). Server errors (5xx)
  /// and network failures do NOT escalate — re-minting the parent tgc won't
  /// fix a broken backend, so the escalation is skipped to avoid wasteful
  /// parent authentication attempts.
  ///
  /// Retry budget: at most 1 child renew (first level) + 1 parent renew +
  /// 1 child re-mint (second level) per withCookie call. The single-flight
  /// gate on each node ensures concurrent callers share these renews.
  ///
  /// [action] receives the current [CookieProvider] (non-null — callers
  /// gate on [node.isAvailable] first) and returns its result + whether the
  /// result should be treated as "cookie expired, please renew+retry".
  ///
  /// Returns the (possibly retried) result, or null if the node was
  /// unavailable or renew failed.
  Future<T?> withCookie<T>(
    SessionNode node,
    Future<CookieAction<T>> Function(CookieProvider provider) action,
  ) async {
    await awaitHydration?.call();
    int? parentEpochBeforeChildRenew;
    // First level: single-node renew-retry (handles initial minting + 401).
    var result = await _renewRetry(
      node,
      action,
      onBeforeRenew: () => parentEpochBeforeChildRenew = node.parent?.epoch,
    );
    if (result != null) return result;

    // Second level: for child nodes whose first-level retry returned null.
    // ONLY escalate to parent renew if the child's renew failure was a
    // credential error (HTTP 401 = parent tgc stale). A 500 from the
    // downstream endpoint is a server error — re-minting the parent tgc
    // won't fix it, so we skip the escalation and return null immediately.
    // Transient service errors do not need a new IDS login.
    if (node.parent == null) return null;
    if (!node.lastRenewWasCredentialError) return null;
    final parentOk = await node.parent!.renewIfNeeded(
      parentEpochBeforeChildRenew ?? node.parent!.epoch,
    );
    if (!parentOk) return null;
    final childOk = await node.renew();
    if (!childOk) return null;
    final cp = node.cookieProvider;
    if (cp == null) return null;
    final retried = await action(cp);
    return retried.value;
  }

  /// Single-node 401-renew-retry. If the node is not yet available (e.g. a
  /// child node whose downstream cookie hasn't been minted), attempt an
  /// initial renew first. Returns null if the renew failed (caller may
  /// attempt two-level fallback for child nodes).
  Future<T?> _renewRetry<T>(
    SessionNode node,
    Future<CookieAction<T>> Function(CookieProvider provider) action, {
    void Function()? onBeforeRenew,
  }) async {
    if (!await _ensureUsable(node, onBeforeChildRenew: onBeforeRenew)) return null;
    final beforeEpoch = node.epoch;
    var cp = node.cookieProvider;
    if (cp == null) return null;

    var result = await action(cp);
    if (!result.expired) return result.value;

    // 401: renew if the cookie hasn't already been refreshed since we read it.
    onBeforeRenew?.call();
    final ok = await node.renewIfNeeded(beforeEpoch);
    if (!ok) return null;

    cp = node.cookieProvider;
    if (cp == null) return null;
    final retried = await action(cp);
    return retried.value;
  }

  /// Brings [node] up to date for a caller that cannot come back with a 401 —
  /// a campus page in a webview, whose cookies are written into the browser
  /// store once, before it loads.
  ///
  /// The parent is renewed first when its own schedule is due, which cascades
  /// to clearing the child's downstream cookie, so the child re-mints against
  /// the new parent tgc. Best effort: null means nothing fresh could be
  /// produced (the page should still open and fall back to the campus SSO
  /// redirect).
  Future<CookieProvider?> freshCookie(SessionNode node) async {
    await awaitHydration?.call();
    return await _ensureUsable(node) ? node.cookieProvider : null;
  }

  /// Renews [node] when its schedule says it is due, parent first, minting the
  /// downstream cookie when it is missing. Returns whether the node can be
  /// read afterwards.
  Future<bool> _ensureUsable(
    SessionNode node, {
    void Function()? onBeforeChildRenew,
  }) async {
    if (node.parent != null &&
        node.parent!.canRenew &&
        (!node.parent!.isAvailable || node.parent!.isRenewDue)) {
      final parentOk = await node.parent!.renewIfDue();
      if (!parentOk) return false;
    }
    if (!node.isAvailable) {
      onBeforeChildRenew?.call();
      return node.renew();
    }
    if (node.canRenew && node.isRenewDue) {
      onBeforeChildRenew?.call();
      return node.renew();
    }
    return true;
  }

  @override
  void dispose() {
    for (final n in [ids, gradescope, hydro]) {
      n.removeListener(notifyListeners);
    }
    for (final n in [ids, gradescope, hydro, eams, elearning, ecourse, egateApp, oa]) {
      n.dispose();
    }
    super.dispose();
  }
}

/// The result of a cookie-bearing action, tagged by the caller so
/// [SessionTree.withCookie] knows whether to trigger a renew+retry.
class CookieAction<T> {
  final T value;
  final bool expired;
  const CookieAction(this.value, {required this.expired});
}
