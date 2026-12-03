import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/coursebench_models.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/coursebench_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/uni_auth_service.dart';

class _TestAuthService extends AuthService {
  _TestAuthService(super.storage, super.http, super.uniAuth);

  UserSession? _mockSession;
  int _mockGeneration = 1;
  SessionRenewalResult renewResult = SessionRenewalResult.renewed;
  String? renewedToken = 'fresh_jwt_token';
  int renewCalls = 0;

  void setTestSession(UserSession? session, {bool bumpGeneration = true}) {
    _mockSession = session;
    if (bumpGeneration) {
      _mockGeneration++;
    }
    notifyListeners();
  }

  @override
  UserSession? get session => _mockSession;

  @override
  bool get isLoggedIn => _mockSession != null;

  @override
  int get sessionGeneration => _mockGeneration;

  @override
  Future<SessionRenewalResult> tryRenewSession({bool force = false}) async {
    renewCalls += 1;
    if (renewResult == SessionRenewalResult.renewed &&
        _mockSession != null &&
        renewedToken != null) {
      _mockSession = _mockSession!.copyWith(geekpieToken: renewedToken);
    }
    return renewResult;
  }
}

UserSession _makeSession(String uid, {String token = 'token_1'}) => UserSession(
      userId: uid,
      userName: 'Tester',
      schoolName: '上海科技大学',
      createdAt: DateTime(2026, 1, 1),
      geekpieToken: token,
    );

http.Response _okResp(Object? data, {int statusCode = 200}) => http.Response.bytes(
      utf8.encode(jsonEncode({'error': false, 'data': data})),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

http.Response _errResp(String code, String msg, {int statusCode = 400}) =>
    http.Response.bytes(
      utf8.encode(
        jsonEncode({
          'error': true,
          'code': code,
          'msg': msg,
          'timestamp': '2026-12-04T00:00:00Z',
          'full_msg': msg,
        }),
      ),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

Map<String, dynamic> _sampleCourseJson({
  int id = 1,
  String code = 'CS100',
  String name = '计算机导论',
  String institute = '信息科学与技术学院',
  int commentNum = 12,
  List<double> score = const [4.5, 4.0, 4.0, 4.5],
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'institute': institute,
      'credit': 4,
      'comment_num': commentNum,
      'score': score,
    };

void main() {
  test('score tier and semester format helpers match CourseBench semantics', () {
    expect(CourseBenchScore.tierOf(5.0, 2).hasEnoughData, isFalse);
    expect(CourseBenchScore.tierOf(5.0, 2).label, '数据不足');
    expect(CourseBenchScore.tierOf(4.6, 10).label, '特别好评');
    expect(CourseBenchScore.tierOf(2.1, 10).label, '特别差评');
    expect(CourseBenchSemester.format(202601), '2026 秋学期');
    expect(CourseBenchSemester.format(202602), '2026 春学期');
    expect(CourseBenchSemester.format(202603), '2026 暑学期');
    expect(CourseBenchInstitute.abbrOf('信息科学与技术学院'), 'SIST');
  });

  test('loadCourses caches for 6h, supports SWR refresh and offline fallback', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    final httpLogger = LoggingHttpClient(DebugLogger());
    addTearDown(httpLogger.close);
    final auth = _TestAuthService(storage, httpLogger, UniAuthService());

    var now = DateTime(2026, 6, 1, 10, 0);
    var calls = 0;
    var failNetwork = false;
    final mockClient = MockClient((req) async {
      expect(req.url.path, '/v1/course/all');
      calls += 1;
      if (failNetwork) {
        return http.Response('down', 502);
      }
      return _okResp([
        _sampleCourseJson(id: 1, code: 'CS100', name: '计算机导论', commentNum: 10),
        if (calls >= 2)
          _sampleCourseJson(id: 2, code: 'CS101', name: '算法设计', commentNum: 8),
      ]);
    });

    final service = CourseBenchService(
      auth,
      prefs,
      client: mockClient,
      clock: () => now,
    );
    addTearDown(service.dispose);

    // 1. Cold fetch hits network once.
    final initial = await service.loadCourses();
    expect(initial, hasLength(1));
    expect(calls, 1);

    // 2. Within 6h TTL returns memory/cache with 0 network calls.
    now = now.add(const Duration(hours: 3));
    final cached = await service.loadCourses();
    expect(cached, hasLength(1));
    expect(calls, 1);

    // 3. Past 6h TTL uses SWR: returns cached 1 immediately, triggers background refresh.
    now = now.add(const Duration(hours: 4));
    final swr = await service.loadCourses();
    expect(swr, hasLength(1));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(calls, 2);
    expect(service.courses, hasLength(2));
    expect(service.isOfflineFallback, isFalse);

    // 4. Forced refresh failure falls back to stale cache & sets offline flag.
    failNetwork = true;
    final offline = await service.loadCourses(forceRefresh: true);
    expect(offline, hasLength(2));
    expect(service.isOfflineFallback, isTrue);
  });

  test('matchCourse and matchCourseGroup resolve EAMS/Catalog courses accurately', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    final httpLogger = LoggingHttpClient(DebugLogger());
    addTearDown(httpLogger.close);
    final auth = _TestAuthService(storage, httpLogger, UniAuthService());

    final client = MockClient((req) async {
      if (req.url.path == '/v1/course/all') {
        return _okResp([
          _sampleCourseJson(id: 1, code: 'CS100', name: '计算机导论'),
          _sampleCourseJson(id: 2, code: 'GEHA1111', name: '现代科技史'),
        ]);
      }
      return http.Response('not found', 404);
    });

    final service = CourseBenchService(auth, prefs, client: client);
    addTearDown(service.dispose);
    await service.loadCourses();

    expect(service.matchCourse(code: 'cs-100')?.id, 1);
    expect(service.matchCourse(name: '[CS100] 计算机导论')?.id, 1);
    expect(service.matchCourse(name: '现代科技史(GEHA1111)')?.id, 2);
    expect(service.matchCourse(name: '现代科技史')?.id, 2);
    expect(service.matchCourse(name: '完全不存在的课程'), isNull);

    final detailJson = <String, dynamic>{
      ..._sampleCourseJson(id: 1, code: 'CS100', name: '计算机导论'),
      'groups': const [
        {
          'id': 11,
          'code': '',
          'score': [4, 4, 4, 4],
          'comment_num': 3,
          'teachers': [
            {'id': 101, 'name': '张三'},
          ],
        },
        {
          'id': 12,
          'code': '',
          'score': [5, 5, 5, 5],
          'comment_num': 6,
          'teachers': [
            {'id': 102, 'name': '李四'},
            {'id': 103, 'name': '王五'},
          ],
        },
      ],
    };
    final detail = CourseBenchCourseDetail.fromJson(detailJson);

    expect(service.matchCourseGroup(detail, '王五，李四')?.id, 12);
    expect(service.matchCourseGroup(detail, '赵六'), isNull);
  });

  test('Bearer auth retries once on 401 after renewal and throws 403/35 without auto-creating account', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    final httpLogger = LoggingHttpClient(DebugLogger());
    addTearDown(httpLogger.close);
    final auth = _TestAuthService(storage, httpLogger, UniAuthService());
    auth.setTestSession(_makeSession('stu_1', token: 'expired_jwt'));

    final seenAuthHeaders = <String?>[];
    var mode = 'renew_and_retry';

    final client = MockClient((req) async {
      seenAuthHeaders.add(req.headers['authorization']);
      if (req.url.path == '/v1/user/my_id') {
        if (mode == 'renew_and_retry') {
          if (req.headers['authorization'] == 'Bearer expired_jwt') {
            return _errResp('36', 'Bearer 登录凭据无效或已过期', statusCode: 401);
          }
          return _okResp({'id': 42});
        }
      }
      if (req.url.path == '/v1/comment/post') {
        if (mode == 'unlinked') {
          return _errResp('35', '请先创建或绑定 CourseBench 账号', statusCode: 403);
        }
        return _okResp({'comment_id': 99});
      }
      if (req.url.path == '/v1/user/casdoor/ensure') {
        return _okResp({
          'id': 42,
          'email': 'tester@shanghaitech.edu.cn',
          'nickname': 'Tester',
          'has_casdoor_bound': true,
        });
      }
      return http.Response('unexpected ${req.url.path}', 404);
    });

    final service = CourseBenchService(auth, prefs, client: client);
    addTearDown(service.dispose);

    // 1. 401 triggers single renewal + retry.
    final uid = await service.getMyUserId();
    expect(uid, 42);
    expect(auth.renewCalls, 1);
    expect(seenAuthHeaders, ['Bearer expired_jwt', 'Bearer fresh_jwt_token']);

    // 2. Switching user resets cached user ID.
    auth.setTestSession(_makeSession('stu_2', token: 'jwt_user_2'));
    expect(service.myUserId, isNull);

    // 3. HTTP 403 code=35 throws CourseBenchAccountNotLinkedException.
    mode = 'unlinked';
    await expectLater(
      () => service.postComment(
        groupId: 10,
        title: '好课',
        content: '推荐',
        semester: 202601,
        isAnonymous: true,
        scores: const [5, 4, 4, 5],
      ),
      throwsA(isA<CourseBenchAccountNotLinkedException>()),
    );

    // 4. Explicit ensureCasdoorAccount populates profile + myUserId.
    final profile = await service.ensureCasdoorAccount();
    expect(profile.id, 42);
    expect(profile.hasCasdoorBound, isTrue);
    expect(service.myUserId, 42);
  });

  test('drafts are isolated per authenticated user and cleared after publish', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    final httpLogger = LoggingHttpClient(DebugLogger());
    addTearDown(httpLogger.close);
    final auth = _TestAuthService(storage, httpLogger, UniAuthService());
    final service = CourseBenchService(
      auth,
      prefs,
      client: MockClient((_) async => _okResp({})),
    );
    addTearDown(service.dispose);

    auth.setTestSession(_makeSession('user_a'));
    await service.saveDraft(
      CourseBenchDraft(
        groupId: 7,
        title: 'User A Draft',
        content: 'Great course',
        semester: 202601,
        isAnonymous: true,
        scores: const [5, 4, 4, 5],
        updatedAt: DateTime(2026, 6, 1),
      ),
    );
    expect(service.loadDraft(7)?.title, 'User A Draft');

    auth.setTestSession(_makeSession('user_b'));
    expect(service.loadDraft(7), isNull);

    auth.setTestSession(_makeSession('user_a'));
    expect(service.loadDraft(7)?.title, 'User A Draft');
    await service.clearDraft(7);
    expect(service.loadDraft(7), isNull);
  });
}
