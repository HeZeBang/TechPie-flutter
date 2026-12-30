import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:techpie/models/feature.dart';
import 'package:techpie/models/third_party_account.dart';
import 'package:techpie/pages/campus_session_handle.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/ids/campus_http.dart';
import 'package:techpie/services/session/session_node.dart';
import 'package:techpie/services/session/session_tree.dart';
import 'package:techpie/services/third_party_auth_service.dart';

/// Verifies the anti-renew-storm guarantees of the unified SessionNode tree:
///   1. Concurrent renew() calls share ONE in-flight renew (single-flight).
///   2. renewIfNeeded(beforeEpoch) skips when a concurrent renew already
///      advanced the epoch — the caller re-reads fresh cookies instead.
///   3. withCookie retries a 401 exactly once with the fresh cookie, and two
///      concurrent withCookie callers share a single renew.
///   4. Child nodes (eams/elearning) mint downstream cookies from the parent
///      ids tgc; parent renew cascades to clear child derived cookies.
///   5. Two-level retry: a child 401 caused by a stale parent tgc triggers
///      parent renew → child re-mint → retry.
///   6. freshCookie — the webview pre-flight — renews a due node (parent first,
///      so the child re-mints against the new tgc) and leaves a node that is
///      not due untouched.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _CountingClient client;
  late LoggingHttpClient httpClient;
  late List<String> probeDisplays;
  late SessionTree tree;

  /// Seed a software-Passkey session. Local renewals rotate tgc and cookies.
  ThirdPartyAccount seedAccount({String tgc = 'tgc-v0'}) => ThirdPartyAccount(
        platform: ThirdPartyPlatform.ids,
        account: 'student',
        sid: '2024xxxx',
        name: 'Test',
        token: 'tok',
        expire: DateTime.now()
                .add(const Duration(days: 30))
                .millisecondsSinceEpoch ~/
            1000,
        raw: {
          'authMethod': 'passkey',
          'tgc': tgc,
          'cookies': 'JSESSIONID=js-v0',
        },
        boundAt: DateTime.now(),
      );
  setUp(() {
    client = _CountingClient();
    probeDisplays = [];
    final logger = DebugLogger();
    httpClient = LoggingHttpClient(logger, inner: client);
    tree = SessionTree(
      persist: (_, {force = false}) async {},
      localAccountRenew: client.renewAccount,
      localCookieMint: client.mintCookie,
      http: httpClient,
      baseUrl: () => 'https://backend.test',
      persistProbe: (_, result) async => probeDisplays.add(result.display),
    );
    tree.ids.setAccount(seedAccount());
  });

  test('concurrent renew() calls share one local renewal (single-flight)',
      () async {
    final results = await Future.wait([
      tree.ids.renew(),
      tree.ids.renew(),
      tree.ids.renew(),
    ]);
    expect(results, [true, true, true]);
    expect(client.renewCalls, 1);
    // Cookie advanced to v1.
    expect(
      tree.ids.cookieProvider!.cookies,
      contains('CASTGC=tgc-v1'),
    );
  });

  test('Passkey renewal schedules the next refresh ten minutes after success', () async {
    final before = DateTime.now();
    await tree.ids.renew();

    final next = tree.ids.nextRenewTimestamp;
    expect(next, isNotNull);
    expect(next!.isAfter(before.add(const Duration(minutes: 9))), true);
    expect(next.isBefore(before.add(const Duration(minutes: 11))), true);
  });

  test('derived cookie schedules the next renewal ten minutes after success',
      () async {
    final before = DateTime.now();
    await tree.eams.renew();

    final next = tree.eams.nextRenewTimestamp;
    expect(next, isNotNull);
    expect(next!.isAfter(before.add(const Duration(minutes: 9))), true);
    expect(next.isBefore(before.add(const Duration(minutes: 11))), true);
  });

  test('ecourse WebView gets the site session cookie at the ecourse host', () {
    tree.ecourse.setDerivedCookie('session=ecourse-fixture');

    final handle = CampusSessionHandle.forFeature(
      _WebViewBindings(tree),
      CookieType.ecourse,
    );
    final cookie = handle.cookies.single;
    expect(
      (cookie.name, cookie.value, cookie.domain, cookie.path),
      ('session', 'ecourse-fixture', 'ecourse.shanghaitech.edu.cn', '/'),
    );
  });

  test('renewIfNeeded skips when epoch already advanced by a concurrent renew',
      () async {
    final epochBefore = tree.ids.epoch;
    // Fire a renew in the background (don't await yet).
    final pending = tree.ids.renew();
    // While it's in-flight, renewIfNeeded(epochBefore) should join the same
    // in-flight renew rather than starting a second one.
    final second = tree.ids.renewIfNeeded(epochBefore);
    await Future.wait([pending, second]);
    expect(client.renewCalls, 1);
  });

  test('renewIfNeeded does NOT skip when epoch is still current', () async {
    final epochBefore = tree.ids.epoch;
    // No concurrent renew — renewIfNeeded must actually run.
    final ok = await tree.ids.renewIfNeeded(epochBefore);
    expect(ok, true);
    expect(client.renewCalls, 1);
    expect(tree.ids.epoch, greaterThan(epochBefore));
  });

  test('withCookie retries 401 once with refreshed cookie', () async {
    // First request to /fetch returns 401; retry (after renew) returns 200.
    client.fetchStatuses = [401, 200];
    client.fetchBodies = [
      '{}',
      jsonEncode({'ok': true}),
    ];

    final resp = await tree.withCookie<http.Response>(
      tree.ids,
      (cp) async {
        final r = await httpClient.post(
          Uri.parse('https://backend.test/fetch'),
          body: jsonEncode({'cookies': cp.cookies}),
        );
        return CookieAction(r, expired: r.statusCode == 401);
      },
    );
    expect(resp, isNotNull);
    expect(resp!.statusCode, 200);
    expect(client.renewCalls, 1);
    expect(client.fetchCalls, 2);
  });

  test('two concurrent withCookie callers share ONE renew on simultaneous 401',
      () async {
    // Both callers get 401 on first attempt, 200 after renew.
    client.fetchStatuses = [401, 401, 200, 200];
    client.fetchBodies = ['{}', '{}', '{"a":1}', '{"b":2}'];

    final results = await Future.wait([
      tree.withCookie<http.Response>(
        tree.ids,
        (cp) async {
          final r = await httpClient.post(
            Uri.parse('https://backend.test/fetch'),
            body: jsonEncode({'cookies': cp.cookies}),
          );
          return CookieAction(r, expired: r.statusCode == 401);
        },
      ),
      tree.withCookie<http.Response>(
        tree.ids,
        (cp) async {
          final r = await httpClient.post(
            Uri.parse('https://backend.test/fetch'),
            body: jsonEncode({'cookies': cp.cookies}),
          );
          return CookieAction(r, expired: r.statusCode == 401);
        },
      ),
    ]);

    // Exactly one renew across both concurrent 401-retry cycles.
    expect(client.renewCalls, 1);
    expect(
      results.every((r) => r != null && r.statusCode == 200),
      true,
      reason: 'both callers should succeed after the shared renew',
    );
  });

  test('staggered 401 skips redundant renew when another caller already bumped epoch',
      () async {
    final releaseSlow = Completer<void>();
    final fastFinished = Completer<void>();
    var firstSlow = true;

    final slowFuture = tree.withCookie<int>(tree.ids, (cp) async {
      if (firstSlow) {
        firstSlow = false;
        await releaseSlow.future;
        return const CookieAction(401, expired: true);
      }
      expect(cp.cookies, contains('CASTGC=tgc-v1'));
      return const CookieAction(200, expired: false);
    });

    var firstFast = true;
    final fastResult = await tree.withCookie<int>(tree.ids, (cp) async {
      if (firstFast) {
        firstFast = false;
        return const CookieAction(401, expired: true);
      }
      return const CookieAction(200, expired: false);
    });
    fastFinished.complete();
    await fastFinished.future;

    // Fast caller already renewed epoch 0 → 1; now slow caller's stale 401 lands.
    releaseSlow.complete();
    final slowResult = await slowFuture;

    expect(fastResult, 200);
    expect(slowResult, 200);
    expect(client.renewCalls, 1, reason: 'stale 401 must reuse epoch 1 instead of renewing again');
  });

  test('withCookie proactively renews when the schedule is due', () async {
    await tree.ids.renew();
    tree.ids.seedNextRenewTimestamp(
      DateTime.now().subtract(const Duration(seconds: 1)),
    );
    client.fetchStatuses = [200];
    client.fetchBodies = ['{}'];

    final response = await tree.withCookie<http.Response>(
      tree.ids,
      (cp) async {
        final r = await httpClient.post(
          Uri.parse('https://backend.test/fetch'),
          body: jsonEncode({'cookies': cp.cookies}),
        );
        return CookieAction(r, expired: false);
      },
    );

    expect(response?.statusCode, 200);
    expect(client.renewCalls, 2);
  });

  // -- Webview pre-flight (freshCookie) tests --

  test('freshCookie renews a due node and hands over the new cookie', () async {
    await tree.ids.renew();
    tree.ids.seedNextRenewTimestamp(
      DateTime.now().subtract(const Duration(seconds: 1)),
    );
    final beforeEpoch = tree.ids.epoch;

    final cp = await tree.freshCookie(tree.ids);

    expect(client.renewCalls, 2);
    expect(tree.ids.epoch, greaterThan(beforeEpoch));
    expect(cp?.cookies, 'JSESSIONID=js-v2; CASTGC=tgc-v2');
  });

  test('freshCookie leaves a node alone while its schedule is not due',
      () async {
    await tree.ids.renew();

    final cp = await tree.freshCookie(tree.ids);

    expect(client.renewCalls, 1);
    expect(cp?.cookies, 'JSESSIONID=js-v1; CASTGC=tgc-v1');
  });

  test('freshCookie renews a stale parent before re-minting the child',
      () async {
    await tree.eams.renew();
    tree.ids.seedNextRenewTimestamp(
      DateTime.now().subtract(const Duration(seconds: 1)),
    );

    final cp = await tree.freshCookie(tree.eams);

    // Parent first: its renew cascades to clearing the child's derived cookie,
    // which is then minted again against the new tgc.
    expect(client.renewCalls, 1);
    expect(client.eamsCalls, 2);
    expect(client.lastParentTgc, 'tgc-v1');
    expect(cp?.cookies, 'JSESSIONID=eams-v2');
  });

  // -- Child node (eams/elearning) downstream renew tests --

  test('eams doRenew mints downstream cookie from parent tgc', () async {
    // Downstream renew returns a token (cookie string).
    final ok = await tree.eams.renew();
    expect(ok, true);
    expect(client.eamsCalls, 1);
    expect(tree.eams.cookieProvider, isNotNull);
    expect(tree.eams.cookieProvider!.cookies, 'JSESSIONID=eams-v1');
    // The renew POST body used the parent's current tgc.
    expect(client.lastParentTgc, 'tgc-v0');
  });

  test('eams isAvailable is false until doRenew succeeds', () {
    expect(tree.eams.isAvailable, false);
  });

  test('eams cookieProvider is null until doRenew succeeds', () {
    expect(tree.eams.cookieProvider, isNull);
  });

  test('parent ids renew clears eams derived cookie (cascade)', () async {
    // First mint the eams cookie.
    await tree.eams.renew();
    expect(tree.eams.isAvailable, true);
    // Now renew the parent — the child's derived cookie must be cleared.
    final ok = await tree.ids.renew();
    expect(ok, true);
    expect(tree.eams.isAvailable, false);
    expect(tree.eams.cookieProvider, isNull);
  });

  test('successful child renew runs a silent keepalive probe', () async {
    final ok = await tree.eams.renew();

    expect(ok, true);
    expect(probeDisplays, ['Probe User']);
  });

  test('child 401 retry: eams renew succeeds (single-level, fresh parent)',
      () async {
    // Mint the eams cookie first.
    await tree.eams.renew();
    expect(client.eamsCalls, 1);

    // Fetch returns 401 (eams cookie stale), then 200 after re-mint.
    client.fetchStatuses = [401, 200];
    client.fetchBodies = [
      '{}',
      jsonEncode({'ok': true}),
    ];

    final resp = await tree.withCookie<http.Response>(
      tree.eams,
      (cp) async {
        final r = await httpClient.post(
          Uri.parse('https://backend.test/fetch'),
          body: jsonEncode({'cookies': cp.cookies}),
        );
        return CookieAction(r, expired: r.statusCode == 401);
      },
    );

    // Single-level retry: eams renew (2nd eams call) succeeds because the
    // parent tgc is still fresh. No parent renew needed.
    expect(resp, isNotNull);
    expect(resp!.statusCode, 200);
    expect(client.renewCalls, 0);
    expect(client.eamsCalls, 2);
  });

  test(
      'two-level retry: eams renew 401 (stale parent tgc) triggers parent renew',
      () async {
    // Reset parent to a stale tgc that the eams endpoint rejects.
    tree.ids.setAccount(seedAccount(tgc: 'tgc-stale'));
    // Configure eams renew to fail on the stale tgc, then succeed after the
    // parent renews (rotating tgc to v1).
    client.eamsStatuses = [401, 200];
    client.eamsTokens = [null, 'JSESSIONID=eams-fresh'];

    // Configure the fetch path to return 200 (the fetch itself is fine once
    // the eams cookie is minted).
    client.fetchStatuses = [200];
    client.fetchBodies = [
      jsonEncode({'ok': true}),
    ];

    final resp = await tree.withCookie<http.Response>(
      tree.eams,
      (cp) async {
        final r = await httpClient.post(
          Uri.parse('https://backend.test/fetch'),
          body: jsonEncode({'cookies': cp.cookies}),
        );
        return CookieAction(r, expired: r.statusCode == 401);
      },
    );

    expect(resp, isNotNull);
    expect(resp!.statusCode, 200);
    // Parent was renewed (tgc rotated to v1).
    expect(client.renewCalls, 1);
    // Eams was minted twice: first (failed 401), then after parent renew.
    expect(client.eamsCalls, 2);
    expect(
      tree.eams.cookieProvider!.cookies,
      'JSESSIONID=eams-fresh',
    );
  });

  test('server error (500) does NOT trigger parent renew escalation', () async {
    // Eams renew returns 500 (backend error). The two-level fallback must
    // NOT escalate to parent renew — a server error isn't a credential
    // issue, and re-minting the parent tgc won't fix it.
    client.eamsStatuses = [500];

    final resp = await tree.withCookie<http.Response>(
      tree.eams,
      (cp) async {
        final r = await httpClient.post(
          Uri.parse('https://backend.test/fetch'),
          body: jsonEncode({'cookies': cp.cookies}),
        );
        return CookieAction(r, expired: r.statusCode == 401);
      },
    );

    expect(resp, isNull);
    // Parent renew was NOT called (no escalation on 500).
    expect(client.renewCalls, 0);
    // Eams renew was attempted once (first-level minting).
    expect(client.eamsCalls, 1);
  });

  test('concurrent renew calls share the identical Future', () async {
    final first = tree.ids.renew();
    final second = tree.ids.renew();
    expect(identical(first, second), isTrue);
    await Future.wait([first, second]);
    expect(client.renewCalls, 1);
  });

  test('renewIfDue waits for the boot hydration gate', () async {
    final gate = Completer<void>();
    final gated = SessionTree(
      persist: (_, {force = false}) async {},
      localAccountRenew: client.renewAccount,
      localCookieMint: client.mintCookie,
      http: httpClient,
      baseUrl: () => 'https://backend.test',
      awaitHydration: () => gate.future,
    );
    gated.ids.setAccount(seedAccount());

    final pending = gated.eams.renewIfDue();
    await Future<void>.delayed(Duration.zero);
    expect(client.eamsCalls, 0);
    gate.complete();
    expect(await pending, isTrue);
    expect(client.eamsCalls, 1);
  });

  test('withCookie waits for the boot hydration gate', () async {
    final gate = Completer<void>();
    final gated = SessionTree(
      persist: (_, {force = false}) async {},
      localAccountRenew: client.renewAccount,
      localCookieMint: client.mintCookie,
      http: httpClient,
      baseUrl: () => 'https://backend.test',
      awaitHydration: () => gate.future,
    );
    gated.ids.setAccount(seedAccount());

    var called = false;
    final pending = gated.withCookie<bool>(
      gated.ids,
      (cp) async {
        called = true;
        return const CookieAction(true, expired: false);
      },
    );
    await Future<void>.delayed(Duration.zero);
    expect(called, isFalse);

    gate.complete();
    expect(await pending, isTrue);
    expect(called, isTrue);
  });
}

class _WebViewBindings extends Fake implements ThirdPartyAuthService {
  _WebViewBindings(this.sessionTree);

  @override
  final SessionTree sessionTree;

  @override
  SessionNode get idsNode => sessionTree.ids;
}

/// Controlled local session renewals plus HTTP responses for business requests
/// and probes. Cookie suffixes make each successful renewal observable.
class _CountingClient extends http.BaseClient {
  int renewCalls = 0;
  int eamsCalls = 0;
  int fetchCalls = 0;
  List<int> fetchStatuses = const [];
  List<String> fetchBodies = const [];
  List<int> eamsStatuses = const [];
  List<String?> eamsTokens = const [];
  String? lastParentTgc;
  int _renewVersion = 0;
  int _eamsVersion = 0;

  Future<ThirdPartyAccount> renewAccount(ThirdPartyAccount current) async {
    renewCalls++;
    _renewVersion++;
    return current.copyWith(raw: {
      ...current.raw,
      'tgc': 'tgc-v$_renewVersion',
      'cookies': 'JSESSIONID=js-v$_renewVersion',
    },);
  }

  Future<String> mintCookie(String nodeId, Map<String, dynamic> raw) async {
    expect(nodeId, 'eams');
    eamsCalls++;
    lastParentTgc = raw['tgc'] as String;
    _eamsVersion++;
    final index = eamsCalls - 1;
    final status = index < eamsStatuses.length ? eamsStatuses[index] : 200;
    if (status != 200) {
      throw IdsException('synthetic mint failure', credentialRejected: status == 401);
    }
    final token = index < eamsTokens.length ? eamsTokens[index] : 'JSESSIONID=eams-v$_eamsVersion';
    if (token == null || token.isEmpty) throw const IdsException('synthetic missing cookie');
    return token;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final url = request.url.toString();

    if (url.contains('eams.shanghaitech.edu.cn/eams/stdDetail.action')) {
      return _resp('姓名：</td><td>Probe User</td>', 200);
    }

    // Other paths (fetch) consume from the configured sequences.
    fetchCalls++;
    final idx = fetchCalls - 1;
    final status = idx < fetchStatuses.length ? fetchStatuses[idx] : 200;
    final respBody = idx < fetchBodies.length ? fetchBodies[idx] : '{}';
    return _resp(respBody, status);
  }

  http.StreamedResponse _resp(String body, int status) {
    final bytes = utf8.encode(body);
    return http.StreamedResponse(
      http.ByteStream.fromBytes(bytes),
      status,
      request: null,
      headers: {'content-type': 'application/json'},
    );
  }
}
