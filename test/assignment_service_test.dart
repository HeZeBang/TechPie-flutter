import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage_ohos/flutter_secure_storage_ohos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/assignment.dart';
import 'package:techpie/models/assignment_overrides.dart';
import 'package:techpie/models/campus_identity.dart';
import 'package:techpie/models/third_party_account.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/schedule_service.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';

import 'support/eams_transport.dart';
import 'support/fake_ids_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Hydro retains cached deadlines for a failed domain after restart', () async {
    final due = DateTime.utc(2027, 2);
    var betaUnavailable = false;
    final fixture = await _identityFixture(
      (url, body) {
        expect(url.path, endsWith('/deadlines/hydro'));
        final domain = (body['args']['url'] as String).split('/').last;
        if (domain == 'beta' && betaUnavailable) {
          return http.Response('{"success":false,"error":"unavailable"}', 500);
        }
        final id = domain == 'alpha' && betaUnavailable ? 'alpha-new' : domain;
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [_assignmentJson(id: id, platform: 'hydro', due: due)],
          }),
          200,
        );
      },
      account: ThirdPartyAccount(
        platform: ThirdPartyPlatform.hydro,
        account: 'synthetic',
        token: 'synthetic-token',
        hydroDomains: ['alpha', 'beta'],
        boundAt: DateTime.utc(2026),
      ),
      cached: [],
    );
    final service = fixture.service;
    await service.fetchAssignments();
    expect(service.visibleAssignments.map((a) => a.id), unorderedEquals(['alpha', 'beta']));
    service.loadCached();
    betaUnavailable = true;
    await service.fetchPlatform('hydro');
    expect(service.platformErrors['hydro'], 'unavailable');
    expect(service.visibleAssignments.map((a) => a.id), unorderedEquals(['alpha-new', 'beta']));
    expect(fixture.storage.loadCachedAssignments().map((a) => a['id']), unorderedEquals(['alpha-new', 'beta']));
  });

  test('hidden assignments follow the bound provider account across replacements', () async {
    final item = _assignmentJson(
      id: 'shared-course-item',
      platform: 'gradescope',
      due: DateTime.utc(2027),
    );
    final fixture = await _identityFixture(
      (url, body) => http.Response(jsonEncode({'success': true, 'data': [item]}), 200),
      cached: [item],
    );
    final service = fixture.service;
    await service.hide(service.visibleAssignments.single);
    expect(service.visibleAssignments, isEmpty);
    final original = fixture.thirdParty.account(ThirdPartyPlatform.gradescope)!;
    await fixture.thirdParty.replaceAll([_gradescopeAccount('new-account', 'new-token')]);
    await service.fetchPlatform('gradescope');
    expect(service.visibleAssignments.map((a) => a.id), ['shared-course-item']);
    await fixture.thirdParty.replaceAll([original]);
    await service.fetchPlatform('gradescope');
    expect(service.assignments.single.id, 'shared-course-item');
    expect(service.visibleAssignments, isEmpty);
  });

  test('legacy hidden deadlines stay with the provider bound at upgrade', () async {
    final item = _assignmentJson(
      id: 'shared-course-item',
      platform: 'gradescope',
      due: DateTime.utc(2027),
    );
    final fixture = await _identityFixture(
      (url, body) => http.Response(jsonEncode({'success': true, 'data': [item]}), 200),
      cached: [item],
    );
    final service = fixture.service;
    await fixture.storage.saveAssignmentOverrides(
      AssignmentOverrides(hidden: {'gradescope:shared-course-item'}),
    );
    service.loadCached();
    expect(service.visibleAssignments, isEmpty);
    expect(service.hiddenKeys, {'gradescope:shared-course-item'});

    await fixture.thirdParty.replaceAll([_gradescopeAccount('new-account', 'new-token')]);
    await service.fetchPlatform('gradescope');
    expect(service.visibleAssignments.single.id, 'shared-course-item');
    expect(service.hiddenKeys, isEmpty);
  });

  test('retains legacy hidden deadlines until cloud sync restores their binding', () async {
    final item = _assignmentJson(
      id: 'cache-only',
      platform: 'gradescope',
      due: DateTime.utc(2027),
    );
    final fixture = await _identityFixture(
      (_, __) => _deadlineResponse([item]),
      cached: [item],
      bound: false,
    );
    final service = fixture.service;
    const hiddenKey = 'gradescope:cache-only';
    await fixture.storage.saveAssignmentOverrides(
      AssignmentOverrides(hidden: {hiddenKey}),
    );
    service.loadCached();
    expect(service.hiddenKeys, {hiddenKey});
    expect(fixture.storage.loadAssignmentOverrides().hidden, {hiddenKey});

    await fixture.thirdParty.replaceAll([_gradescopeAccount('restored', 'token')]);
    await service.fetchPlatform('gradescope');
    expect(service.assignments.single.id, 'cache-only');
    expect(service.visibleAssignments, isEmpty);
    expect(fixture.storage.loadAssignmentOverrides().hidden, isEmpty);

    service.loadCached();
    expect(service.hiddenKeys, {hiddenKey});
  });

  test('Hydro hidden deadlines survive domain changes for the same provider account', () async {
    final account = ThirdPartyAccount(
      platform: ThirdPartyPlatform.hydro,
      account: 'synthetic',
      token: 'synthetic-token',
      hydroDomains: ['alpha'],
      boundAt: DateTime.utc(2026),
    );
    final fixture = await _identityFixture(
      (url, body) {
        expect(url.path, endsWith('/deadlines/hydro'));
        final domain = (body['args']['url'] as String).split('/').last;
        expect(domain, anyOf('alpha', 'beta'));
        return _deadlineResponse([
          _assignmentJson(id: 'shared-id', platform: 'hydro', due: DateTime.utc(2027)),
        ]);
      },
      account: account,
      cached: [],
    );
    final service = fixture.service;
    await service.fetchPlatform('hydro');
    await service.hide(service.assignments.single);

    await fixture.thirdParty.replaceAll([
      account.copyWith(hydroDomains: ['alpha', 'beta']),
    ]);
    await service.fetchPlatform('hydro');
    expect(service.assignments.map((item) => item.hydroDomain), unorderedEquals(['alpha', 'beta']));
    expect(service.visibleAssignments.single.hydroDomain, 'beta');

    await fixture.thirdParty.replaceAll([account.copyWith(hydroDomains: ['beta'])]);
    await service.fetchPlatform('hydro');
    expect(service.visibleAssignments.single.hydroDomain, 'beta');

    await fixture.thirdParty.replaceAll([account.copyWith(hydroDomains: ['alpha', 'beta'])]);
    await service.fetchPlatform('hydro');
    expect(service.visibleAssignments.single.hydroDomain, 'beta');
    final alpha = service.assignments.singleWhere((item) => item.hydroDomain == 'alpha');
    expect(service.hiddenKeys, {AssignmentOverrides.keyFor(alpha)});
    await service.unhide(AssignmentOverrides.keyFor(alpha));
    expect(service.visibleAssignments, hasLength(2));
    await service.hide(alpha);

    await fixture.thirdParty.replaceAll([
      account.copyWith(hydroOrigin: 'https://another.example.com'),
    ]);
    await service.fetchPlatform('hydro');
    expect(service.visibleAssignments.single.hydroDomain, 'alpha');
  });

  for (final bound in [true, false]) {
    test('moves guest hidden deadlines while a hide is saving (already bound: $bound)', () async {
      final items = [
        for (final id in ['already-hidden', 'saving'])
          _assignmentJson(id: id, platform: 'gradescope', due: DateTime.utc(2027)),
      ];
      final fixture = await _identityFixture(
        (_, __) => _deadlineResponse(items),
        cached: items,
        signedIn: false,
        bound: bound,
        storageBuilder: _PausedOverrideStorage.new,
      );
      final service = fixture.service;
      final storage = fixture.storage as _PausedOverrideStorage;
      await service.hide(service.assignments.singleWhere((item) => item.id == 'already-hidden'));

      storage.pauseNextWrite = true;
      final saving = service.hide(service.assignments.singleWhere((item) => item.id == 'saving'));
      await storage.entered.future;
      try {
        await storage.saveSession(_fixtureSession);
        await fixture.auth.loadSession();
        if (!bound) {
          await fixture.thirdParty.replaceAll([_gradescopeAccount('restored', 'token')]);
        }
      } finally {
        storage.release.complete();
      }
      await saving;
      await service.fetchPlatform('gradescope');

      expect(service.hiddenKeys, {'gradescope:already-hidden', 'gradescope:saving'});
      expect(service.visibleAssignments, isEmpty);
      service.loadCached();
      expect(service.visibleAssignments, isEmpty);
    });
  }

  test('batch hides and restores visible deadlines with one update per action', () async {
    final fixture = await _identityFixture((_, __) => http.Response('', 500));
    final service = fixture.service;
    final initial = service.visibleAssignments;
    expect(service.visibleAssignments, same(initial));
    final epoch = service.identityEpoch;
    var notifications = 0;
    service.addListener(() => notifications++);

    await service.hideBatch(initial, epoch: epoch);
    expect(service.visibleAssignments, isEmpty);
    expect(notifications, 1);
    expect(fixture.storage.loadAssignmentOverrides().scopedHidden, hasLength(1));
    expect(fixture.storage.loadAssignmentOverrides().hidden, hasLength(1));
    await service.unhideBatch(initial.map(AssignmentOverrides.keyFor), epoch: epoch);
    expect(service.visibleAssignments, initial);
    expect(notifications, 2);
    expect(fixture.storage.loadAssignmentOverrides().scopedHidden, isEmpty);
    expect(fixture.storage.loadAssignmentOverrides().hidden, isEmpty);
  });

  test('batch restore rejects an outdated workspace epoch', () async {
    final fixture = await _identityFixture((_, __) => http.Response('', 500));
    final service = fixture.service;
    final assignment = service.visibleAssignments.first;
    await service.hide(assignment);
    final epoch = service.identityEpoch;
    await service.clearCache();

    await expectLater(
      service.unhideBatch([AssignmentOverrides.keyFor(assignment)], epoch: epoch),
      throwsStateError,
    );
    expect(service.isHidden(assignment), isTrue);
  });

  test('batch completion handles custom and imported deadlines', () async {
    final fixture = await _identityFixture((_, __) => http.Response('', 500));
    final service = fixture.service;
    await service.saveCustomDeadline(
      owner: service.customDeadlineOwner,
      title: 'Custom deadline',
      due: DateTime.utc(2027),
    );
    final targets = service.visibleAssignments;

    await service.setCompletedBatch(targets, true, epoch: service.identityEpoch);

    expect(service.visibleAssignments.every(service.isCompleted), isTrue);
    service.loadCached();
    expect(service.visibleAssignments.every(service.isCompleted), isTrue);
  });

  test('full refresh distinguishes unconfigured, failed and partial results', () async {
    final unconfigured = await _identityFixture(
      (_, __) => throw StateError('No requests expected'),
      bound: false,
    );
    expect(await unconfigured.service.fetchAssignments(), AssignmentRefreshOutcome.noSources);

    final failed = await _identityFixture((_, __) => http.Response('', 502));
    expect(await failed.service.fetchAssignments(), AssignmentRefreshOutcome.failed);

    final partial = await _identityFixture(
      (url, _) => url.path.endsWith('/deadlines/gradescope')
          ? http.Response('{"success":true,"data":[]}', 200)
          : http.Response('', 502),
      additionalAccounts: [
        ThirdPartyAccount(
          platform: ThirdPartyPlatform.hydro,
          account: 'hydro-user',
          token: 'hydro-token',
          hydroDomains: const ['test'],
          boundAt: DateTime.utc(2026),
        ),
      ],
    );
    expect(await partial.service.fetchAssignments(), AssignmentRefreshOutcome.partiallySucceeded);
  });

  for (final duringFetch in [false, true]) {
    test('boot fetches restored bindings once (during first fetch: $duringFetch)', () async {
      final pending = Completer<http.Response>();
      final requested = Completer<void>();
      final tokens = <String>[];
      final fixture = await _identityFixture(
        (_, body) {
          final token = body['token'] as String;
          tokens.add(token);
          if (token == 'old-token') {
            requested.complete();
            return pending.future;
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'data': [
                _assignmentJson(id: 'restored', platform: 'gradescope', due: DateTime.utc(2027)),
              ],
            }),
            200,
          );
        },
        bound: duringFetch,
        cached: const [],
      );

      final service = fixture.service;
      final first = service.fetchAssignments();
      if (duringFetch) {
        await requested.future;
      } else {
        expect(await first, AssignmentRefreshOutcome.noSources);
      }
      await fixture.thirdParty.applySyncMerge([_gradescopeAccount('new', 'new-token')], {});
      if (duringFetch) {
        pending.complete(http.Response('{"success":true,"data":[]}', 200));
        await first;
      }
      service.enableAutoRefetch();
      await Future<void>.delayed(Duration.zero);
      expect(tokens, [if (duringFetch) 'old-token', 'new-token']);
      expect(service.visibleAssignments.single.id, 'restored');
      expect(fixture.storage.loadCachedAssignments().single['id'], 'restored');
    });
  }

  test('boot does not repeat a refresh that already covered restored bindings', () async {
    var requests = 0;
    final fixture = await _identityFixture(
      (_, __) {
        requests++;
        return http.Response('{"success":true,"data":[]}', 200);
      },
      bound: false,
    );
    await fixture.thirdParty.applySyncMerge([_gradescopeAccount('new', 'new-token')], {});
    await fixture.service.fetchAssignments();
    fixture.service.enableAutoRefetch();
    await Future<void>.delayed(Duration.zero);
    expect(requests, 1);
  });

  test('boot does not fetch restored bindings after logout', () async {
    var requests = 0;
    final fixture = await _identityFixture(
      (_, __) {
        requests++;
        return http.Response('{"success":true,"data":[]}', 200);
      },
      bound: false,
    );
    await fixture.thirdParty.applySyncMerge([_gradescopeAccount('new', 'new-token')], {});
    await fixture.auth.logout();
    fixture.service.enableAutoRefetch();
    await Future<void>.delayed(Duration.zero);
    expect(requests, 0);
    expect(fixture.service.visibleAssignments, isEmpty);
  });

  test('Gradescope 401 without auto-renew records a platform error instead of failing silently', () async {
    final fixture = await _identityFixture(
      (url, _) {
        expect(url.path, endsWith('/deadlines/gradescope'));
        return http.Response('{"success":false,"error":"unauthorized"}', 401);
      },
      cached: const [],
    );

    final outcome = await fixture.service.fetchAssignments();

    expect(outcome, AssignmentRefreshOutcome.failed);
    expect(fixture.service.platformErrors['gradescope'], 'token 已失效，请重新绑定');
  });

  test('empty-token non-renewable Gradescope and Hydro bindings report platform errors', () async {
    final gsFixture = await _identityFixture(
      (_, __) => throw StateError('No network call expected for non-renewable empty token'),
      bound: false,
      cached: const [],
    );
    gsFixture.thirdParty.sessionTree.setAccount(
      ThirdPartyPlatform.gradescope,
      _gradescopeAccount('synthetic@example.edu', ''),
    );

    expect(await gsFixture.service.fetchAssignments(), AssignmentRefreshOutcome.failed);
    expect(gsFixture.service.platformErrors['gradescope'], 'token 已失效，请重新绑定');

    final hydroFixture = await _identityFixture(
      (_, __) => throw StateError('No network call expected for non-renewable empty token'),
      bound: false,
      cached: const [],
    );
    hydroFixture.thirdParty.sessionTree.setAccount(
      ThirdPartyPlatform.hydro,
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.hydro,
        account: 'synthetic-hydro',
        token: '',
        hydroDomains: const ['demo'],
        boundAt: DateTime.utc(2026),
      ),
    );

    expect(await hydroFixture.service.fetchAssignments(), AssignmentRefreshOutcome.failed);
    expect(hydroFixture.service.platformErrors['hydro'], 'token 已失效，请重新绑定');
  });

  test('empty-token Gradescope binding with auto-renew renews and loads Deadlines', () async {
    final paths = <String>[];
    final fixture = await _identityFixture(
      (url, body) {
        paths.add(url.path);
        if (url.path.endsWith('/auth/third-party/gradescope')) {
          expect(body['account'], 'synthetic@example.edu');
          expect(body['password'], 'synthetic-password');
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {'token': 'renewed-token'},
            }),
            200,
          );
        }
        expect(url.path, endsWith('/deadlines/gradescope'));
        expect(body['token'], 'renewed-token');
        return _deadlineResponse([
          _assignmentJson(
            id: 'renewed-gs',
            platform: 'gradescope',
            due: DateTime.utc(2027),
          ),
        ]);
      },
      account: ThirdPartyAccount(
        platform: ThirdPartyPlatform.gradescope,
        account: 'synthetic@example.edu',
        token: '',
        autoRenew: true,
        password: 'synthetic-password',
        boundAt: DateTime.utc(2026),
      ),
      cached: const [],
    );

    final outcome = await fixture.service.fetchAssignments();

    expect(outcome, AssignmentRefreshOutcome.succeeded);
    expect(fixture.service.platformErrors, isEmpty);
    expect(fixture.service.visibleAssignments.map((a) => a.id), ['renewed-gs']);
    expect(paths, [
      endsWith('/auth/third-party/gradescope'),
      endsWith('/deadlines/gradescope'),
    ]);
  });

  test('a second full refresh shares the pending result', () async {
    final response = Completer<http.Response>();
    final requested = Completer<void>();
    var requests = 0;
    final fixture = await _identityFixture((_, __) {
      requests++;
      if (!requested.isCompleted) requested.complete();
      return response.future;
    });
    final first = fixture.service.fetchAssignments();
    await requested.future;
    var secondCompleted = false;
    final second = fixture.service.fetchAssignments().then((_) {
      secondCompleted = true;
    });
    await Future<void>.delayed(Duration.zero);
    expect(secondCompleted, isFalse);
    response.complete(http.Response('{"success":true,"data":[]}', 200));
    await Future.wait([first, second]);
    expect(requests, 1);
  });

  test('a provider refresh shares that provider result from the full refresh', () async {
    final response = Completer<http.Response>();
    final requested = Completer<void>();
    var requests = 0;
    final fixture = await _identityFixture((_, __) {
      requests++;
      if (!requested.isCompleted) requested.complete();
      return response.future;
    });
    final all = fixture.service.fetchAssignments();
    await requested.future;
    final provider = fixture.service.fetchPlatform('gradescope');
    response.complete(http.Response('{"success":true,"data":[]}', 200));

    expect(await provider, AssignmentRefreshOutcome.succeeded);
    expect(await all, AssignmentRefreshOutcome.succeeded);
    expect(requests, 1);
  });

  test('large snapshots retain the same persisted assignment format', () async {
    final rows = List.generate(
      30,
      (index) => _assignmentJson(
        id: 'gradescope-$index',
        platform: 'Gradescope',
        due: DateTime.utc(2027, 1, 1 + index),
      ),
    );
    final fixture = await _identityFixture(
      (_, __) => http.Response(jsonEncode({'success': true, 'data': rows}), 200),
      cached: [],
    );

    expect(await fixture.service.fetchAssignments(), AssignmentRefreshOutcome.succeeded);
    final stored = fixture.storage.loadCachedAssignments().map(Assignment.fromJson);
    expect(stored.map((item) => item.id), rows.map((row) => row['id']));
    fixture.service.loadCached();
    expect(
      fixture.service.visibleAssignments.map((item) => item.id),
      stored.map((item) => item.id),
    );
  });

  test('a new account refresh waits for fresh data after an old 401', () async {
    final oldResponse = Completer<http.Response>();
    final newResponse = Completer<http.Response>();
    final oldRequested = Completer<void>();
    final newRequested = Completer<void>();
    var newRequests = 0;
    final fixture = await _identityFixture((url, body) {
      final token = body['token'];
      if (url.path.endsWith('/deadlines/gradescope') && token == 'old-token') {
        if (!oldRequested.isCompleted) oldRequested.complete();
        return oldResponse.future;
      }
      if (url.path.endsWith('/deadlines/gradescope') && token == 'new-token') {
        newRequests++;
        if (!newRequested.isCompleted) newRequested.complete();
        return newResponse.future;
      }
      return http.Response('', 401);
    });
    final service = fixture.service;
    service.enableAutoRefetch();
    final old = service.fetchAssignments();
    await oldRequested.future;
    await fixture.thirdParty.replaceAll([
      _gradescopeAccount('new-account', 'new-token'),
    ]);
    var currentCompleted = false;
    final current = service.fetchAssignments().then((_) {
      currentCompleted = true;
    });
    oldResponse.complete(http.Response('', 401));
    await old;
    await newRequested.future;
    expect(currentCompleted, isFalse);
    expect(fixture.thirdParty.account(ThirdPartyPlatform.gradescope)?.account, 'new-account');
    newResponse.complete(http.Response('{"success":true,"data":[]}', 200));
    await current;
    expect(newRequests, 1);
    expect(service.platformErrors, isEmpty);
  });

  test('Gradescope uses the Shanghai academic year across January and August', () async {
    var now = DateTime.utc(2026, 12, 31, 15, 59);
    final reads = <Uri>[];
    final fixture = await _identityFixture(
      (_, __) => _deadlineResponse([]),
      now: () => now,
      inner: MockClient((request) async {
        reads.add(request.url);
        return http.Response('[]', 200);
      }),
    );
    for (final (instant, year) in [
      (now, 2026),
      (DateTime.utc(2026, 12, 31, 16), 2026),
      (DateTime.utc(2027, 7, 31, 15, 59), 2026),
      (DateTime.utc(2027, 7, 31, 16), 2027),
    ]) {
      now = instant;
      await fixture.service.fetchPlatform('gradescope');
      expect(reads.single.toString(), 'https://www.gradescope.com/api/mobile/v1/courses/?min_year=$year');
      reads.clear();
    }
  });

  test('empty successful Gradescope proxy response recovers two courses and unpublished work', () async {
    final reads = <String>[];
    var failFirst = false;
    final fixture = await _identityFixture(
      (_, __) => _deadlineResponse([]),
      cached: [],
      inner: MockClient((request) async {
        expect(request.url.host, 'www.gradescope.com');
        expect(request.method, 'GET');
        expect(request.followRedirects, isFalse);
        expect(request.headers['access-token'], 'old-token');
        reads.add(request.url.path);
        if (request.url.path == '/api/mobile/v1/courses/') {
          return http.Response('[{"id":17,"name":"A"},{"id":18,"name":"B"}]', 200);
        }
        final course = int.parse(request.url.pathSegments[4]);
        if (failFirst && course == 17) return http.Response('', 502);
        final rows = [
          for (var i = 1; i <= 6; i++)
            {
              'course_id': course, 'id': course * 10 + i, 'title': 'HW $i',
              'due_date': '2027-01-02T19:00:00.000000-07:00',
              'final_due_date': '2027-01-09T19:00:00.000000-07:00',
              'student_submission': true,
              'published': course == 18 && i < 6,
              'total_points': 20,
              'submission': course == 18 && i == 6
                  ? null
                  : {'assignment_id': course * 10 + i, 'graded': true, 'score': '0.0'},
            },
        ];
        return http.Response(jsonEncode(rows), 200);
      }),
    );
    final service = fixture.service;
    expect(await service.fetchPlatform('gradescope'), AssignmentRefreshOutcome.succeeded);
    expect(reads, hasLength(3));
    expect(service.assignments, hasLength(12));
    final pending = service.assignments.singleWhere((a) => !a.submitted);
    expect(pending.due.toUtc(), DateTime.utc(2027, 1, 3, 2));
    expect(pending.lateDue!.toUtc(), DateTime.utc(2027, 1, 10, 2));
    expect(pending.url, 'https://www.gradescope.com/courses/18/assignments/186');
    expect(service.assignments.where((a) => a.graded), hasLength(5));
    expect(service.assignments.where((a) => a.score != null), hasLength(5));
    expect(fixture.storage.loadCachedAssignments(), hasLength(12));
    failFirst = true;
    expect(await service.fetchPlatform('gradescope'), AssignmentRefreshOutcome.partiallySucceeded);
    expect(service.assignments, hasLength(12));
    expect(service.platformErrors, contains('gradescope'));
  });

  test('failed Gradescope verification preserves cache, confirmed empty list clears it', () async {
    var response = http.Response('<html>login</html>', 200);
    final fixture = await _identityFixture(
      (_, __) => _deadlineResponse([]),
      inner: MockClient((_) async => response),
    );
    final service = fixture.service;
    expect(await service.fetchPlatform('gradescope'), AssignmentRefreshOutcome.failed);
    expect(service.assignments.map((a) => a.id), contains('old-cache'));
    response = http.Response('[]', 200);
    expect(await service.fetchPlatform('gradescope'), AssignmentRefreshOutcome.succeeded);
    expect(service.assignments.map((a) => a.id), isNot(contains('old-cache')));
  });

  test('publishes all deadlines before the Gradescope score lookup finishes', () async {
    final scoreRequested = Completer<void>();
    final scoreResponse = Completer<http.Response>();
    final assignment = {
      ..._assignmentJson(
        id: 'gradescope-deadline',
        platform: 'Gradescope',
        due: DateTime.utc(2027),
      ),
      'status': 'Submitted',
      'notes': 'Course note',
      'url': 'https://www.gradescope.com/courses/17/assignments/21',
    };
    final fixture = await _identityFixture(
      (url, _) {
        if (url.path.endsWith('/deadlines/gradescope')) {
          return _deadlineResponse([assignment]);
        }
        return http.Response('', 404);
      },
      account: FakeIdsClient.account('20240001'),
      additionalAccounts: [_gradescopeAccount('old-account', 'old-token')],
      idsClient: FakeIdsClient(),
      blackboardDeadlines: () async => [
        Assignment(
          id: 'blackboard-ready',
          platform: 'blackboard',
          due: DateTime.utc(2027),
          title: 'Blackboard assignment',
          course: 'Course',
        ),
      ],
      inner: MockClient((request) async {
        expect(request.url.host, 'www.gradescope.com');
        expect(request.url.path, '/api/mobile/v1/courses/17/assignments');
        expect(request.headers['access-token'], 'old-token');
        scoreRequested.complete();
        return scoreResponse.future;
      }),
    );

    final service = fixture.service;
    await service.fetchAssignments().timeout(const Duration(seconds: 5));
    await scoreRequested.future;
    expect(service.loading, isFalse);
    expect(service.assignments.map((item) => item.id), contains('blackboard-ready'));
    expect(service.assignments.singleWhere((item) => item.id == assignment['id']).status, 'Submitted');

    scoreResponse.complete(_gradescopeScoreResponse(17, 21, '0.0'));
    await pumpEventQueue();

    final result = service.assignments.singleWhere((item) => item.id == assignment['id']);
    expect(result.graded, isTrue);
    expect(result.score, '0 / 20');
    expect(result.notes, 'Course note');
    final cached = fixture.storage.loadCachedAssignments().singleWhere((item) => item['id'] == result.id);
    expect(cached['score'], '0 / 20');

    final editedDue = DateTime.utc(2027, 1, 2);
    await service.saveImportedDeadlineEdit(result, epoch: service.identityEpoch, due: editedDue);
    final edited = service.assignments.singleWhere((item) => item.id == result.id);
    expect(edited.due.toUtc(), editedDue);
    expect(edited.score, '0 / 20');
  });

  test('keeps failed Gradescope courses and clears unpublished or withdrawn scores', () async {
    final refreshedDue = DateTime.utc(2027, 1, 2);
    final incoming = [
      for (final course in [17, 18, 19])
        {
          ..._assignmentJson(id: '$course', platform: 'Gradescope', due: refreshedDue),
          'status': course == 19 ? 'Graded' : 'Submitted',
          'url': 'https://www.gradescope.com/courses/$course/assignments/21',
          if (course == 19) 'score': '18 / 20',
        },
    ];
    final requestedCourses = <String>[];
    final fixture = await _identityFixture(
      (_, __) => _deadlineResponse(incoming),
      cached: [
        for (final item in incoming)
          {
            ...item,
            'due': DateTime.utc(2027).millisecondsSinceEpoch ~/ 1000,
            'status': 'Graded',
            'score': '0 / 20',
          },
      ],
      inner: MockClient((request) async {
        final course = request.url.pathSegments[4];
        requestedCourses.add(course);
        return switch (course) {
          '17' => http.Response('', 503),
          '18' => _gradescopeScoreResponse(18, 21, '0.0', published: false),
          _ => throw StateError('Unexpected course: $course'),
        };
      }),
    );

    await fixture.service.fetchPlatform('gradescope');
    await pumpEventQueue();

    expect(requestedCourses, unorderedEquals(['17', '18']));
    final byId = {for (final item in fixture.service.assignments) item.id: item};
    expect((byId['17']!.status, byId['17']!.score), ('Graded', '0 / 20'));
    expect((byId['18']!.status, byId['18']!.score), ('Submitted', null));
    expect((byId['19']!.status, byId['19']!.score), ('Graded', '18 / 20'));
    expect(byId['17']!.due.toUtc(), refreshedDue);
    final cachedById = {
      for (final item in fixture.storage.loadCachedAssignments()) item['id']: item,
    };
    expect(cachedById['17']!['score'], '0 / 20');
    expect(cachedById['18']!['score'], isNull);
  });

  test('a delayed Gradescope grade cannot overwrite a newer refresh', () async {
    final oldResponse = Completer<http.Response>();
    final oldRequested = Completer<void>();
    var refreshes = 0;
    final assignment = {
      ..._assignmentJson(id: 'gs-21', platform: 'gradescope', due: DateTime.utc(2027)),
      'status': 'Submitted',
      'url': 'https://www.gradescope.com/courses/17/assignments/21',
    };
    final fixture = await _identityFixture(
      (_, __) => _deadlineResponse([
        ++refreshes == 1 ? assignment : {...assignment, 'status': 'Graded', 'score': '18 / 20'},
      ]),
      inner: MockClient((_) {
        oldRequested.complete();
        return oldResponse.future;
      }),
    );
    final service = fixture.service;
    await service.fetchPlatform('gradescope');
    await oldRequested.future;
    await service.fetchPlatform('gradescope');
    oldResponse.complete(_gradescopeScoreResponse(17, 21, '0.0'));
    await pumpEventQueue();

    expect(service.assignments.singleWhere((item) => item.id == 'gs-21').score, '18 / 20');
    expect(fixture.storage.loadCachedAssignments().singleWhere((item) => item['id'] == 'gs-21')['score'], '18 / 20');
  });

  test('clears cached Gradescope score when refreshed assignment URL cannot query scores', () async {
    final refreshedDue = DateTime.utc(2027, 1, 2);
    final incoming = [
      {
        ..._assignmentJson(id: 'missing-url', platform: 'Gradescope', due: refreshedDue),
        'status': 'Submitted',
      },
      {
        ..._assignmentJson(id: 'external-url', platform: 'Gradescope', due: refreshedDue),
        'status': 'Submitted',
        'url': 'https://example.com/courses/17/assignments/21',
      },
    ];
    final fixture = await _identityFixture(
      (_, __) => _deadlineResponse(incoming),
      cached: [
        for (final item in incoming)
          {
            ...item,
            'due': DateTime.utc(2027).millisecondsSinceEpoch ~/ 1000,
            'status': 'Graded',
            'score': '15 / 20',
          },
      ],
      inner: MockClient((request) async {
        fail('Unexpected direct Gradescope request to ${request.url}');
      }),
    );

    await fixture.service.fetchPlatform('gradescope');
    await pumpEventQueue();

    final byId = {for (final item in fixture.service.assignments) item.id: item};
    expect((byId['missing-url']!.status, byId['missing-url']!.score), ('Submitted', null));
    expect((byId['external-url']!.status, byId['external-url']!.score), ('Submitted', null));
    final cachedById = {
      for (final item in fixture.storage.loadCachedAssignments()) item['id']: item,
    };
    expect(cachedById['missing-url']!['score'], isNull);
    expect(cachedById['external-url']!['score'], isNull);
  });

  test('custom changes persist independently of an in-flight refresh', () async {
    final response = Completer<http.Response>();
    final requested = Completer<void>();
    final fixture = await _identityFixture((_, __) {
      requested.complete();
      return response.future;
    });
    final service = fixture.service;
    final owner = service.customDeadlineOwner;
    final due = DateTime(2027, 3, 1, 23, 59);
    final refresh = service.fetchAssignments();
    await requested.future;

    await Future.wait([
      service.saveCustomDeadline(owner: owner, title: 'First', due: due),
      service.saveCustomDeadline(owner: owner, title: 'Second', due: due),
    ]);
    final first = service.assignments.whereType<CustomDeadline>()
        .singleWhere((a) => a.title == 'First');
    await Future.wait([
      service.setCompleted(first, true),
      service.saveCustomDeadline(
        owner: owner,
        id: first.id,
        title: 'Edited',
        course: 'Course',
        notes: 'Bring printed copy',
        due: due.add(const Duration(hours: 1)),
      ),
    ]);

    response.complete(http.Response('{"success":true,"data":[]}', 200));
    await refresh;
    expect(fixture.storage.loadCachedAssignments().map((a) => a['id']), ['unrelated']);
    service.loadCached();
    expect(service.assignments.whereType<CustomDeadline>().map((a) => a.title), ['Second', 'Edited']);
    final edited = service.findCustomDeadline(first.id)!;
    expect(edited, isA<CustomDeadline>());
    expect(edited.course, 'Course');
    expect(edited.notes, 'Bring printed copy');
    expect(edited.due, due.add(const Duration(hours: 1)));
    expect(service.isCompleted(edited), isTrue);
    await service.toggleCompleted(edited);
    expect(service.findCustomDeadline(first.id)?.completed, isFalse);
    await service.deleteCustomDeadline(first.id, owner: owner);
    service.loadCached();
    expect(service.findCustomDeadline(first.id), isNull);
  });

  test('guest and account workspaces restore their own deadlines', () async {
    final fixture = await _identityFixture((_, __) => http.Response('', 503));
    final service = fixture.service;
    final session = fixture.auth.session!;
    final due = DateTime(2027, 3, 1, 23, 59);
    fixture.auth.onLogout = () async {
      await service.clearCache();
      await service.clearAllOverrides();
    };
    await service.saveCustomDeadline(owner: session.userId, title: 'Account', due: due);
    final accountDeadline = service.assignments.whereType<CustomDeadline>().single;
    await service.setCompleted(accountDeadline, true);
    await fixture.auth.logout();
    expect(service.assignments, isEmpty);
    expect(service.hasCachedData, isFalse);
    await expectLater(
      service.saveCustomDeadline(owner: session.userId, title: 'Stale draft', due: due),
      throwsStateError,
    );

    await service.saveCustomDeadline(owner: null, title: 'Guest', due: due);
    expect(service.hasCachedData, isTrue);
    expect(service.visibleAssignments.single.title, 'Guest');
    await fixture.storage.saveSession(session);
    await fixture.auth.loadSession();
    expect(service.visibleAssignments.single.title, 'Account');
    expect(service.isCompleted(service.visibleAssignments.single), isTrue);
    await fixture.auth.logout();
    expect(service.visibleAssignments.single.title, 'Guest');
  });

  test('IDS unbind clears campus deadlines and retains other cached sources', () async {
    final fixture = await _identityFixture(
      (_, __) => http.Response('unavailable', 503),
      account: FakeIdsClient.account('20240001'),
      cached: [
        for (final source in ['blackboard', 'exam', 'gradescope'])
          _assignmentJson(id: source, platform: source, due: DateTime.utc(2027)),
      ],
    );

    await fixture.thirdParty.unbind(ThirdPartyPlatform.ids);
    await Future<void>.delayed(Duration.zero);

    expect(fixture.service.assignments.map((a) => a.platform), ['gradescope']);
    expect(
      fixture.storage.loadCachedAssignments().map((a) => a['platform']),
      ['gradescope'],
    );
  });

  test('refresh imports submitted and pending Ecourse deadlines and preserves them on failure', () async {
    var failRefresh = false;
    var expireSession = true;
    final pages = <String>[];
    final ids = _EcourseIdsClient();
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.followRedirects, isFalse);
      expect(request.url.origin, 'https://ecourse.shanghaitech.edu.cn');
      expect(request.headers['cookie'], 'session=ecourse-mock');
      final page = request.url.queryParameters['page'];
      final key = '${request.url.path}:$page';
      pages.add(key);
      if (expireSession) {
        expireSession = false;
        return http.Response('', 302);
      }
      if (failRefresh && key == '/api/courses/102/homework-activities:1') {
        return http.Response('', 503);
      }
      if (key == '/api/courses/103/homework-activities:1') {
        return http.Response('', 403);
      }
      final response = switch (key) {
        '/api/my-courses:1' => {
            'page': 1,
            'pages': 2,
            'courses': [
              {'id': 101, 'name': '实验课'},
            ],
          },
        '/api/my-courses:2' => {
            'page': 2,
            'pages': 2,
            'courses': [
              {'id': 102, 'name': 'Empty course'},
              {'id': 103, 'name': 'Archived restricted course'},
            ],
          },
        '/api/courses/101/homework-activities:1' => {
            'page': 1,
            'pages': 2,
            'homework_activities': [
              {
                'id': 201,
                'title': '已交作业',
                'end_time': '2026-12-03T15:59:00Z',
                'deadline': '2026-12-03T15:59:00Z',
                'submitted': true,
                'submitted_status': '',
              },
              {
                'id': 299,
                'title': '旧学期遗留作业',
                'end_time': '2025-05-01T15:59:00Z',
                'deadline': '2025-05-01T15:59:00Z',
                'submitted': false,
                'submitted_status': '',
              },
            ],
          },
        '/api/courses/101/homework-activities:2' => {
            'page': 2,
            'pages': 2,
            'homework_activities': [
              {
                'id': 202,
                'title': '待交作业',
                'end_time': null,
                'deadline': '2026-12-04T15:59:00Z',
                'submitted': false,
                'submitted_status': '',
                'is_closed': true,
              },
            ],
          },
        '/api/courses/102/homework-activities:1' => {
            'end': 0,
            'homework_activities': <Object?>[],
            'page': 0,
            'page_size': 20,
            'pages': 0,
            'start': 0,
            'total': 0,
          },
        _ => throw StateError('Unexpected Ecourse request: $key'),
      };
      return http.Response.bytes(utf8.encode(jsonEncode(response)), 200);
    });
    final fixture = await _identityFixture(
      (_, __) => http.Response('', 503),
      account: FakeIdsClient.account('20240001'),
      cached: [_assignmentJson(id: 'existing', platform: 'gradescope', due: DateTime.utc(2027))],
      inner: client,
      idsClient: ids,
      now: () => DateTime.utc(2026, 11, 29),
    );
    final service = fixture.service;

    await service.fetchAssignments();

    expect(ids.ecourseMints, 2);
    expect(pages, [
      '/api/my-courses:1',
      '/api/my-courses:1',
      '/api/my-courses:2',
      '/api/courses/101/homework-activities:1',
      '/api/courses/101/homework-activities:2',
      '/api/courses/102/homework-activities:1',
      '/api/courses/103/homework-activities:1',
    ]);
    final assignments = service.visibleAssignments.where((item) => item.platform == 'ecourse').toList();
    expect(assignments.map((item) => item.id), ['101:201', '101:202']);
    expect(assignments.first.title, '已交作业');
    expect(assignments.first.course, '实验课');
    expect(assignments.first.due.toUtc(), DateTime.utc(2026, 12, 3, 15, 59));
    expect(service.isCompleted(assignments.first), isTrue);
    expect(assignments.last.due.toUtc(), DateTime.utc(2026, 12, 4, 15, 59));
    expect(service.isCompleted(assignments.last), isFalse);
    expect(service.platformErrors, isNot(contains('ecourse')));

    failRefresh = true;
    await service.fetchPlatform('ecourse');
    expect(service.platformErrors, contains('ecourse'));
    expect(service.visibleAssignments.map((item) => item.id), ['101:201', '101:202', 'existing']);

    await fixture.thirdParty.unbind(ThirdPartyPlatform.ids);
    expect(service.visibleAssignments.map((item) => item.id), ['existing']);
  });

  test('Blackboard refresh preserves a confirmed submission and content reference while its status is unknown', () async {
    final newDue = DateTime.utc(2027, 1, 10);
    String? nextStatus;
    final fixture = await _identityFixture(
      (_, __) => http.Response('not found', 404),
      account: FakeIdsClient.account('20240001'),
      cached: [
        {
          ..._assignmentJson(id: 'assignment', platform: 'blackboard', due: DateTime.utc(2027)),
          'status': 'Submitted',
        },
      ],
      blackboardDeadlines: () async => [
        Assignment(
          id: 'assignment',
          platform: 'blackboard',
          title: 'Homework',
          course: 'Course',
          due: newDue,
          status: nextStatus,
          blackboardContent: (courseId: 'c', contentId: 'item-1'),
        ),
      ],
    );

    await fixture.service.fetchPlatform('blackboard');
    expect(fixture.service.assignments.single.status, 'Submitted');
    expect(fixture.service.assignments.single.due, newDue);
    expect(
      fixture.service.assignments.single.blackboardContent,
      (courseId: 'c', contentId: 'item-1'),
    );
    expect(fixture.storage.loadCachedAssignments().single['status'], 'Submitted');

    nextStatus = 'Open';
    await fixture.service.fetchPlatform('blackboard');
    expect(fixture.service.assignments.single.status, 'Open');
    expect(fixture.storage.loadCachedAssignments().single['status'], 'Open');
  });

  for (final singlePlatform in [false, true]) {
    for (final expired in [false, true]) {
      test(
          'failed ${expired ? 'scheduled' : '401'} renewal does not repeat ${singlePlatform ? 'platform' : 'all'} sync',
          () async {
        var renewCalls = 0;
        var deadlineCalls = 0;
        final unexpectedRenewal = Completer<http.Response>();
        final fixture = await _identityFixture(
          (url, body) {
            if (url.path.endsWith('/auth/third-party/gradescope')) {
              renewCalls++;
              // Bound a regression's retry loop so the test can report it.
              if (renewCalls > 2) return unexpectedRenewal.future;
              return http.Response(
                jsonEncode({'success': false, 'error': 'server unavailable'}),
                500,
              );
            }
            if (url.path.endsWith('/deadlines/gradescope')) {
              deadlineCalls++;
              return http.Response('{"success":false}', 401);
            }
            return http.Response('not found', 404);
          },
          account: _gradescopeAccount('old-account', 'old-token').copyWith(
            autoRenew: true,
            password: 'synthetic-password',
            expire: DateTime.now()
                    .add(
                      expired
                          ? const Duration(days: -1)
                          : const Duration(days: 30),
                    )
                    .millisecondsSinceEpoch ~/
                1000,
          ),
        );
        fixture.service.enableAutoRefetch();
        final fetch = singlePlatform
            ? () => fixture.service.fetchPlatform('gradescope')
            : fixture.service.fetchAssignments;

        await fetch();
        await Future<void>.delayed(Duration.zero);

        expect(renewCalls, 1);
        expect(deadlineCalls, expired ? 0 : 1);
        expect(fixture.service.loading, isFalse);
        expect(fixture.thirdParty.renewStatus('gradescope')?.success, isFalse);
        expect(
          fixture.service.assignments.map((a) => a.id),
          ['old-cache', 'unrelated'],
        );

        await fetch();
        await Future<void>.delayed(Duration.zero);

        expect(renewCalls, 2, reason: 'an explicit retry remains available');
        expect(deadlineCalls, expired ? 0 : 2);
        expect(fixture.service.loading, isFalse);
      });
    }
  }

  for (final singlePlatform in [false, true]) {
    test(
        'account replacement rejects old ${singlePlatform ? 'platform' : 'all'} fetch and refetches',
        () async {
      final oldResponse = Completer<http.Response>();
      final requested = Completer<void>();
      final refreshed = Completer<void>();
      final fixture = await _identityFixture((url, body) {
        if (url.path.endsWith('/deadlines/gradescope')) {
          if (body['token'] == 'old-token') {
            if (!requested.isCompleted) requested.complete();
            return oldResponse.future;
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'data': [
                _assignmentJson(
                  id: 'new-account',
                  platform: 'gradescope',
                  due: DateTime.utc(2027),
                ),
              ],
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });
      fixture.service.enableAutoRefetch();
      fixture.service.addListener(() {
        if (!fixture.service.loading &&
            fixture.service.assignments.any((a) => a.id == 'new-account') &&
            !refreshed.isCompleted) {
          refreshed.complete();
        }
      });
      final fetch = singlePlatform
          ? fixture.service.fetchPlatform('gradescope')
          : fixture.service.fetchAssignments();
      await requested.future;
      await fixture.thirdParty
          .replaceAll([_gradescopeAccount('new-account', 'new-token')]);
      expect(fixture.service.identityEpoch, greaterThan(0));
      expect(fixture.service.assignments.map((a) => a.id), ['unrelated']);
      oldResponse.complete(
        http.Response(
          jsonEncode({
            'success': true,
            'data': [
              _assignmentJson(
                id: 'stale-response',
                platform: 'gradescope',
                due: DateTime.utc(2027),
              ),
            ],
          }),
          200,
        ),
      );
      await fetch;
      await refreshed.future.timeout(const Duration(seconds: 3));
      expect(
        fixture.service.assignments.map((a) => a.id),
        containsAll(['new-account', 'unrelated']),
      );
      expect(
        fixture.storage.loadCachedAssignments().map((a) => a['id']),
        isNot(contains('stale-response')),
      );
    });
  }

  test('reminder completion overrides follow the third-party binding', () async {
    final shared = _assignmentJson(
      id: 'shared-assignment',
      platform: 'gradescope',
      due: DateTime.utc(2027),
    );
    final fixture = await _identityFixture(
      (_, __) => http.Response(
        jsonEncode({'success': true, 'data': [shared]}),
        200,
      ),
      cached: [shared],
    );
    final service = fixture.service;
    final oldAssignment = service.assignments.single;
    final oldKey = service.reminderKeyFor(oldAssignment);
    await service.applyReminderCompletions(
      {oldKey: (assignment: oldAssignment, completedAt: 100)},
      epoch: service.identityEpoch,
    );
    service.loadCached();
    expect(service.isCompleted(service.assignments.single), isTrue);

    await fixture.thirdParty.replaceAll([
      _gradescopeAccount('new-account', 'new-token'),
    ]);
    await service.fetchPlatform('gradescope');
    final newAssignment = service.assignments.single;
    expect(service.reminderKeyFor(newAssignment), isNot(oldKey));
    expect(service.isCompleted(newAssignment), isFalse);
    expect(service.hasCompletionOverride(newAssignment), isFalse);
    await service.setCompleted(newAssignment, true);
    await service.clearCompletionOverride(newAssignment);
    expect(service.isCompleted(newAssignment), isFalse);

    await fixture.thirdParty.replaceAll([
      _gradescopeAccount('old-account', 'old-token'),
    ]);
    await service.fetchPlatform('gradescope');
    expect(service.isCompleted(service.assignments.single), isTrue);
  });

  test('imported edits survive refresh and reload within their source binding', () async {
    final originalDue = DateTime.utc(2027, 1, 4, 12, 30, 45);
    final originalLateDue = originalDue.add(const Duration(days: 1));
    final editedDue = originalDue.add(const Duration(hours: 2));
    final initial = {
      ..._assignmentJson(id: 'same-id', platform: 'gradescope', due: originalDue),
      'lateDue': originalLateDue.millisecondsSinceEpoch ~/ 1000,
      'url': 'https://example.test/assignment/same-id',
    };
    final latest = {
      ...initial,
      'title': 'Updated by source',
      'due': originalDue.subtract(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000,
      'status': 'Submitted',
    };
    final fixture = await _identityFixture(
      (_, __) => http.Response(
        jsonEncode({'success': true, 'data': [latest]}),
        200,
      ),
      cached: [initial],
    );
    final service = fixture.service;
    final original = service.assignments.single;
    final oldEpoch = service.identityEpoch;
    await expectLater(
      service.saveImportedDeadlineEdit(
        original,
        epoch: oldEpoch,
        lateDue: originalDue.subtract(const Duration(minutes: 1)),
      ),
      throwsArgumentError,
    );
    await service.saveImportedDeadlineEdit(original, epoch: oldEpoch, notes: 'Bring notes');
    expect(service.assignments.single.due.toUtc(), originalDue);
    expect(service.hasImportedDeadlineSourceEdit(original), isFalse);
    await service.saveImportedDeadlineEdit(original, epoch: oldEpoch, due: editedDue);
    expect(service.hasImportedDeadlineSourceEdit(original), isTrue);

    await service.fetchPlatform('gradescope');
    service.loadCached();
    final edited = service.assignments.single;
    expect(edited.due.toUtc(), editedDue);
    expect(edited.title, 'Updated by source');
    expect(edited.notes, 'Bring notes');
    expect(edited.url, original.url);
    expect(edited.effectiveLateDue?.toUtc(), originalLateDue);
    expect(service.isCompleted(edited), isTrue);
    expect(fixture.storage.loadCachedAssignments().single, isNot(contains('notes')));

    await fixture.thirdParty.replaceAll([_gradescopeAccount('new-account', 'new-token')]);
    await service.fetchPlatform('gradescope');
    expect(service.hasImportedDeadlineSourceEdit(service.assignments.single), isFalse);
    await expectLater(
      service.saveImportedDeadlineEdit(original, epoch: oldEpoch, title: 'Stale draft'),
      throwsStateError,
    );

    await fixture.thirdParty.replaceAll([_gradescopeAccount('old-account', 'old-token')]);
    await service.fetchPlatform('gradescope');
    expect(service.assignments.single.due.toUtc(), editedDue);
    await service.restoreImportedDeadline(edited, epoch: service.identityEpoch);
    service.loadCached();
    expect(service.assignments.single.due.millisecondsSinceEpoch ~/ 1000, latest['due']);
    expect(service.assignments.single.notes, 'Bring notes');
    expect(service.hasImportedDeadlineSourceEdit(service.assignments.single), isFalse);
  });

  test('scopes matching legacy reminder completions and keeps manual overrides', () async {
    final fixture = await _identityFixture(
      (_, __) => http.Response(
        jsonEncode({
          'success': true,
          'data': [
            _assignmentJson(id: 'old-cache', platform: 'gradescope', due: DateTime.utc(2027)),
          ],
        }),
        200,
      ),
    );
    final service = fixture.service;
    Assignment gradescopeAssignment() =>
        service.assignments.singleWhere((a) => a.platform == 'gradescope');
    final key = service.reminderKeyFor(gradescopeAssignment());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'assignment_overrides',
      jsonEncode({
        'completed': {
          'gradescope:old-cache': true,
          'synthetic:unrelated': true,
          'synthetic:manual-open': false,
        },
        'reminderCompletions': {key: 100},
      }),
    );
    service.loadCached();
    await service.readReminderSyncWork();
    expect(service.isCompleted(gradescopeAssignment()), isTrue);
    final unrelated =
        service.assignments.singleWhere((a) => a.platform == 'synthetic');
    expect(service.isCompleted(unrelated), isTrue);
    final saved = fixture.storage.loadAssignmentOverrides();
    expect(saved.completed, {
      'synthetic:unrelated': true,
      'synthetic:manual-open': false,
    });
    expect(saved.scopedCompleted, {key: true});
    expect(saved.reminderCompletions, {key: 100});

    await fixture.thirdParty.replaceAll([
      _gradescopeAccount('new-account', 'new-token'),
    ]);
    await service.fetchPlatform('gradescope');
    service.loadCached();
    expect(service.isCompleted(gradescopeAssignment()), isFalse);
    expect(service.isCompleted(unrelated), isTrue);
  });

  test('a renewal that rotates sid is not an account change', () async {
    var deadlineCalls = 0;
    final fixture = await _identityFixture(
      (url, body) {
        if (url.path.endsWith('/deadlines/gradescope')) deadlineCalls++;
        return http.Response('not found', 404);
      },
      account: _gradescopeAccount('old-account', 'old-token')
          .copyWith(sid: 'session-1'),
    );
    fixture.service.enableAutoRefetch();
    await fixture.thirdParty.replaceAll([
      _gradescopeAccount('old-account', 'renewed-token')
          .copyWith(sid: 'session-2'),
    ]);
    await Future<void>.delayed(Duration.zero);

    expect(fixture.service.identityEpoch, 0);
    expect(
      fixture.service.assignments.map((a) => a.id),
      ['old-cache', 'unrelated'],
    );
    // The new token is still worth a refetch.
    expect(deadlineCalls, 1);
  });

  test(
      'logout invalidates pending results and binding renewal cannot restore them',
      () async {
    final response = Completer<http.Response>();
    final requested = Completer<void>();
    final fixture = await _identityFixture((url, body) {
      requested.complete();
      return response.future;
    });
    fixture.service.enableAutoRefetch();
    final fetch = fixture.service.fetchAssignments();
    await requested.future;
    await fixture.auth.logout();
    await fixture.thirdParty
        .replaceAll([_gradescopeAccount('old-account', 'renewed-token')]);
    response.complete(
      http.Response(
        jsonEncode({
          'success': true,
          'data': [
            _assignmentJson(
              id: 'stale-response',
              platform: 'gradescope',
              due: DateTime.utc(2027),
            ),
          ],
        }),
        200,
      ),
    );
    await fetch;
    expect(fixture.service.assignments, isEmpty);
    expect(fixture.service.hasCachedData, isFalse);
    expect(fixture.storage.hasCachedAssignments, isFalse);
  });

  test('failed platform fetch keeps that platform cache', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    await storage.setScheduleSource('20240001|20240001', CampusScheduleSource.undergraduate);

    final oldBlackboard = _assignmentJson(
      id: 'blackboard-old',
      platform: 'blackboard',
      due: DateTime.utc(2026, 1, 10),
    );
    final oldGradescope = _assignmentJson(
      id: 'gradescope-old',
      platform: 'gradescope',
      due: DateTime.utc(2026, 1, 20),
    );
    await storage.saveCachedAssignments([
      oldBlackboard,
      oldGradescope,
      _assignmentJson(id: 'stable-legacy', platform: 'Blackboard', due: DateTime.utc(2026, 1, 6)),
    ]);
    // Primary account is the SSO identity session — no CASTGC on it.
    await storage.saveSession(
      UserSession(
        userId: 'user',
        userName: 'User',
        schoolName: 'School',
        createdAt: DateTime.utc(2026),
      ),
    );
    // Blackboard/exam fetches are gated on the IDS binding, not on the
    // primary UserSession. Bind one with the tgc the test expects.
    await storage.saveThirdPartyAccount(
      FakeIdsClient.account('20240001'),
    );
    await storage.saveThirdPartyAccount(
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.gradescope,
        account: 'gradescope@example.com',
        token: 'gradescope-token',
        boundAt: DateTime.utc(2026),
      ),
    );

    final httpClient = _AssignmentHttpClient((url, _) {
      if (url.path.endsWith('/deadlines/gradescope')) {
        return http.Response(
          jsonEncode({'success': false, 'error': 'upstream failed'}),
          502,
        );
      }
      return http.Response('not found', 404);
    });
    final auth = AuthService(storage, httpClient, UniAuthService());
    final tpAuth = ThirdPartyAuthService(storage, httpClient, idsClient: FakeIdsClient());
    final schedule = ScheduleService(storage, httpClient, auth, tpAuth);
    await auth.loadSession();
    await tpAuth.initialize();

    String? blackboardStatus = 'Graded';
    String? blackboardScore = '0 / 10';
    var scoreLookupFailed = false;
    final service = AssignmentService(
      storage,
      httpClient,
      auth,
      tpAuth,
      schedule,
      blackboardDeadlines: () async => [
        for (final id in ['blackboard-new', 'stable-legacy'])
          Assignment(
            id: id,
            platform: 'blackboard',
            title: 'Assignment',
            course: 'Course',
            due: DateTime.utc(2026, 1, blackboardScore == null ? 7 : 5),
            status: blackboardStatus,
            score: blackboardScore,
            scoreLookupFailed: scoreLookupFailed,
          ),
      ],
    )..loadCached();
    final previous = service.assignments.singleWhere((a) => a.id == 'stable-legacy');
    final reminderKey = service.reminderKeyFor(previous);
    await service.setCompleted(previous, true);
    await service.hide(previous);

    await service.fetchAssignments();

    final refreshed = service.assignments.singleWhere((a) => a.id == previous.id);
    expect(refreshed.score, '0 / 10');
    expect(service.reminderKeyFor(refreshed), reminderKey);
    expect(service.isCompleted(refreshed), isTrue);
    expect(service.isHidden(refreshed), isTrue);
    expect(
      service.assignments.map((a) => a.id),
      containsAll(['blackboard-new', 'gradescope-old']),
    );
    expect(
      service.assignments.map((a) => a.id),
      isNot(contains('blackboard-old')),
    );
    expect(service.platformErrors['gradescope'], 'upstream failed');

    final cachedIds =
        storage.loadCachedAssignments().map((a) => a['id']).toList();
    final cachedGrade = storage.loadCachedAssignments().singleWhere((a) => a['id'] == previous.id);
    expect(Assignment.fromJson(cachedGrade).score, '0 / 10');
    expect(cachedIds, containsAll(['blackboard-new', 'gradescope-old']));
    expect(cachedIds, isNot(contains('blackboard-old')));

    blackboardScore = null;
    scoreLookupFailed = true;
    await service.fetchPlatform('blackboard');
    final partiallyRefreshed = service.assignments.singleWhere((a) => a.id == previous.id);
    expect(partiallyRefreshed.status, 'Graded');
    expect(partiallyRefreshed.score, '0 / 10');
    expect(partiallyRefreshed.due.toUtc(), DateTime.utc(2026, 1, 7));

    blackboardStatus = null;
    scoreLookupFailed = false;
    await service.fetchPlatform('blackboard');
    expect(service.assignments.singleWhere((a) => a.id == previous.id).score, '0 / 10');

    blackboardStatus = 'Graded';
    await service.fetchPlatform('blackboard');
    expect(service.assignments.singleWhere((a) => a.id == previous.id).score, isNull);
    expect(storage.loadCachedAssignments().singleWhere((a) => a['id'] == previous.id)['score'], isNull);
  });

  test('fetches exam deadlines without replacing other semesters', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    await storage.setScheduleSource('20240001|20240001', CampusScheduleSource.undergraduate);
    await storage.setSelectedSemester('263');
    await storage.saveSession(
      UserSession(
        userId: 'user',
        userName: 'User',
        schoolName: 'School',
        createdAt: DateTime.utc(2026),
      ),
    );
    // Exam fetch reads cookies from the IDS binding, not UserSession.
    await storage.saveThirdPartyAccount(
      FakeIdsClient.account('20240001'),
    );

    final seenBodies = <Map<String, dynamic>>[];
    final httpClient = _AssignmentHttpClient((url, body) {
      seenBodies.add(body);
      if (url.path.endsWith('/deadlines/blackboard')) {
        return http.Response(
          jsonEncode({'success': true, 'data': <Object?>[]}),
          200,
        );
      }
      return http.Response('not found', 404);
    });
    final auth = AuthService(storage, httpClient, UniAuthService());
    final tpAuth = ThirdPartyAuthService(storage, httpClient, idsClient: FakeIdsClient());
    final eamsRequests = <http.Request>[];
    final server = MockClient((r) async {
      eamsRequests.add(r);
      return http.Response.bytes(
        utf8.encode(r.url.path.endsWith('/stdExamTable.action') ? examBatches : examTable),
        200,
      );
    });
    final schedule = ScheduleService(
      storage,
      httpClient,
      auth,
      tpAuth,
      eamsTransport: eamsTransport(server),
      eamsInterval: Duration.zero,
    );
    await auth.loadSession();
    await tpAuth.initialize();
    await schedule.loadCachedData();

    final otherSemesterExam = ExamAssignment(
      id: '262:batch:CS201:room',
      title: 'Other semester exam',
      course: 'Systems',
      due: DateTime(2026, 11, 20),
      semesterId: '262',
      location: '',
      batchName: '',
    );
    await storage.saveCachedAssignments([otherSemesterExam.toJson()]);
    final service =
        AssignmentService(storage, httpClient, auth, tpAuth, schedule)..loadCached();

    await service.fetchAssignments();

    expect(
      service.assignments,
      hasLength(2),
      reason: 'errors=${service.platformErrors}, bodies=$seenBodies',
    );
    final exam = service.assignments.singleWhere((item) => item.id != otherSemesterExam.id);
    expect(exam.platform, 'exam');
    expect(exam.kind, DeadlineKind.exam);
    expect(exam, isA<ExamAssignment>());
    final examDetails = exam as ExamAssignment;
    expect(examDetails.semesterId, '263');
    expect(examDetails.location, '教学中心204');
    expect(
      examDetails.shanghaiWallTimes,
      (start: DateTime.utc(2026, 4, 23, 15), end: DateTime.utc(2026, 4, 23, 16, 40)),
    );
    expect(exam.title, '操作系统I 期中考试');
    expect(exam.course, contains('教学中心204'));
    expect(exam.due, DateTime(2026, 4, 23, 15));
    expect(exam.lateDue, DateTime(2026, 4, 23, 16, 40));
    expect(exam.status, '正常');
    expect(exam.url, 'https://eams.shanghaitech.edu.cn/eams/seat?examRoom.id=7987');
    expect(eamsRequests.first.url.queryParameters, {'semester.id': '263'});
    expect(eamsRequests.last.url.queryParameters, {'examBatch.id': '1222'});
    for (final r in eamsRequests) {
      expect(r.headers['cookie'], contains('JSESSIONID=eams-mock'));
      expect(r.headers['cookie'], isNot(contains('CASTGC')));
    }
    final cached = storage.loadCachedAssignments().map(Assignment.fromJson).whereType<ExamAssignment>();
    expect(cached.map((item) => item.semesterId), unorderedEquals(['262', '263']));
  });
}

Map<String, dynamic> _assignmentJson({
  required String id,
  required String platform,
  required DateTime due,
}) =>
    {
      'id': id,
      'platform': platform,
      'title': id,
      'course': 'Course',
      'due': due.millisecondsSinceEpoch ~/ 1000,
    };

class _AssignmentHttpClient extends LoggingHttpClient {
  _AssignmentHttpClient(this._handler, {http.Client? inner}) : super(DebugLogger(), inner: inner);

  final FutureOr<http.Response> Function(Uri url, Map<String, dynamic> body)
      _handler;

  @override
  Future<http.Response> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
    String? tag,
  }) async {
    final decodedBody = body is String
        ? jsonDecode(body) as Map<String, dynamic>
        : <String, dynamic>{};
    return _handler(url, decodedBody);
  }
}

class _EcourseIdsClient extends FakeIdsClient {
  int ecourseMints = 0;

  @override
  Future<String> mintCookie(String nodeId, Map<String, dynamic> root) async {
    if (nodeId != 'ecourse') return super.mintCookie(nodeId, root);
    ecourseMints++;
    return 'session=ecourse-mock';
  }
}

http.Response _deadlineResponse(List<Map<String, Object?>> items) =>
    http.Response(jsonEncode({'success': true, 'data': items}), 200);

http.Response _gradescopeScoreResponse(
  int course,
  int assignment,
  String score, {
  bool published = true,
}) =>
    http.Response(
      jsonEncode([
        {
          'id': assignment,
          'course_id': course,
          'total_points': 20.0,
          'published': published,
          'submission': {'assignment_id': assignment, 'graded': true, 'score': score},
        },
      ]),
      200,
    );

ThirdPartyAccount _gradescopeAccount(String account, String token) =>
    ThirdPartyAccount(
      platform: ThirdPartyPlatform.gradescope,
      account: account,
      token: token,
      boundAt: DateTime.utc(2026),
    );

final _fixtureSession = UserSession(
  userId: 'synthetic-user',
  userName: 'Synthetic',
  schoolName: 'School',
  createdAt: DateTime.utc(2026),
);

class _PausedOverrideStorage extends StorageService {
  _PausedOverrideStorage(super.prefs);

  bool pauseNextWrite = false;
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> saveAssignmentOverrides(AssignmentOverrides overrides) async {
    if (pauseNextWrite) {
      pauseNextWrite = false;
      entered.complete();
      await release.future;
    }
    await super.saveAssignmentOverrides(overrides);
  }
}

Future<
    ({
      AssignmentService service,
      ThirdPartyAuthService thirdParty,
      AuthService auth,
      StorageService storage
    })> _identityFixture(
  FutureOr<http.Response> Function(Uri, Map<String, dynamic>) handler, {
  ThirdPartyAccount? account,
  List<ThirdPartyAccount> additionalAccounts = const [],
  List<Map<String, dynamic>>? cached,
  http.Client? inner,
  FakeIdsClient? idsClient,
  DateTime Function()? now,
  Future<List<Assignment>> Function()? blackboardDeadlines,
  bool signedIn = true,
  bool bound = true,
  StorageService Function(SharedPreferences)? storageBuilder,
}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final storage = (storageBuilder ?? StorageService.new)(prefs);
  if (account?.platform == ThirdPartyPlatform.ids) {
    await storage.setScheduleSource(
      '${account!.sid}|${account.account}', CampusScheduleSource.undergraduate,
    );
  }
  if (signedIn) await storage.saveSession(_fixtureSession);
  if (bound) {
    await storage.saveThirdPartyAccount(
      account ?? _gradescopeAccount('old-account', 'old-token'),
    );
  }
  for (final additional in additionalAccounts) {
    await storage.saveThirdPartyAccount(additional);
  }
  await storage.saveCachedAssignments(
    cached ?? [
      _assignmentJson(
        id: 'old-cache',
        platform: 'gradescope',
        due: DateTime.utc(2027),
      ),
      _assignmentJson(
        id: 'unrelated',
        platform: 'synthetic',
        due: DateTime.utc(2027),
      ),
    ],
  );
  final client = _AssignmentHttpClient(
    handler,
    inner: inner ?? MockClient((request) async {
      if (request.url.path == '/api/mobile/v1/courses/') return http.Response('[]', 200);
      return http.Response('', 404);
    }),
  );
  final auth = AuthService(storage, client, UniAuthService());
  final thirdParty = ThirdPartyAuthService(storage, client, idsClient: idsClient);
  await auth.loadSession();
  await thirdParty.initialize();
  final schedule = ScheduleService(storage, client, auth, thirdParty);
  final service = AssignmentService(
    storage,
    client,
    auth,
    thirdParty,
    schedule,
    blackboardDeadlines: blackboardDeadlines,
    now: now ?? DateTime.now,
  )..loadCached();
  addTearDown(() {
    service.dispose();
    schedule.dispose();
    thirdParty.dispose();
    auth.dispose();
    client.close();
  });
  return (
    service: service,
    thirdParty: thirdParty,
    auth: auth,
    storage: storage
  );
}
