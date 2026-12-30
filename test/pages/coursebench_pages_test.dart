import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/coursebench_models.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/pages/coursebench/coursebench_course_detail_page.dart';
import 'package:techpie/pages/coursebench/coursebench_editor_page.dart';
import 'package:techpie/pages/coursebench/coursebench_hub_page.dart';
import 'package:techpie/pages/coursebench/coursebench_user_page.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/campus_card_service.dart';
import 'package:techpie/services/coursebench_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/ecard_bind_service.dart';
import 'package:techpie/services/egate_app_service.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/oa_gym_service.dart';
import 'package:techpie/services/schedule_service.dart';
import 'package:techpie/services/service_provider.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/student_allowance_service.dart';
import 'package:techpie/services/sync_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';
import 'package:techpie/services/update_service.dart';
import 'package:techpie/widgets/coursebench/coursebench_inline_card.dart';

class _WidgetAuthService extends AuthService {
  _WidgetAuthService(super.storage, super.http, super.uniAuth, {this.mockSession});

  UserSession? mockSession;

  @override
  UserSession? get session => mockSession;

  @override
  bool get isLoggedIn => mockSession != null;
}

http.Response _okResp(Object? data) => http.Response.bytes(
      utf8.encode(jsonEncode({'error': false, 'data': data})),
      200,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

Future<Widget> _buildTestHost({
  required SharedPreferences prefs,
  required CourseBenchService courseBenchService,
  required AuthService auth,
  required LoggingHttpClient httpClient,
  required Widget home,
}) async {
  final storage = StorageService(prefs);
  final logger = DebugLogger();
  final linked = ThirdPartyAuthService(storage, httpClient);
  final schedule = ScheduleService(storage, httpClient, auth, linked);
  final deadlines = AssignmentService(storage, httpClient, auth, linked, schedule);
  final theme = ThemeService(storage);
  final card = CampusCardService();
  final allowance = StudentAllowanceService(auth, linked);

  return ServiceProvider(
    authService: auth,
    debugLogger: logger,
    storageService: storage,
    courseBenchService: courseBenchService,
    themeService: theme,
    scheduleService: schedule,
    assignmentService: deadlines,
    thirdPartyAuthService: linked,
    oaGymService: OaGymService(auth, storage, linked),
    egateAppService: EgateAppService(auth, storage, linked),
    studentAllowanceService: allowance,
    uniAuthService: UniAuthService(),
    syncService: SyncService(auth, linked, storage),
    updateService: UpdateService(),
    campusCardService: card,
    ecardBindService: EcardBindService(),
    child: MaterialApp(
      theme: theme.lightTheme,
      home: home,
    ),
  );
}

void main() {
  testWidgets('CourseBenchHubPage switches 3 segments and supports desktop >=960dp split pane',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({'privacy_accepted_v1': true});
    final prefs = await SharedPreferences.getInstance();
    final logger = DebugLogger();
    final httpLogger = LoggingHttpClient(logger);
    addTearDown(httpLogger.close);
    final auth = _WidgetAuthService(StorageService(prefs), httpLogger, UniAuthService());

    final client = MockClient((req) async {
      switch (req.url.path) {
        case '/v1/course/all':
          return _okResp([
            {
              'id': 1,
              'name': '计算机体系结构',
              'code': 'CS110',
              'institute': '信息科学与技术学院',
              'credit': 4,
              'score': [4.8, 3.6, 3.5, 4.4],
              'comment_num': 20,
            },
            {
              'id': 2,
              'name': '物理实验',
              'code': 'PHYS1001',
              'institute': '物质科学与技术学院',
              'credit': 2,
              'score': [3.9, 3.0, 3.2, 4.0],
              'comment_num': 5,
            },
          ]);
        case '/v1/course/1':
          return _okResp({
            'id': 1,
            'name': '计算机体系结构',
            'code': 'CS110',
            'institute': '信息科学与技术学院',
            'credit': 4,
            'score': [4.8, 3.6, 3.5, 4.4],
            'comment_num': 20,
            'groups': [
              {
                'id': 11,
                'code': '',
                'score': [4.8, 3.6, 3.5, 4.4],
                'comment_num': 20,
                'teachers': [
                  {'id': 501, 'name': '张老师'},
                ],
              },
            ],
          });
        case '/v1/comment/course/1':
          return _okResp([
            {
              'id': 301,
              'title': '硬核好课',
              'content': '**RISC-V** 实验非常扎实',
              'post_time': 1700000000,
              'update_time': 1700000000,
              'semester': 202601,
              'is_anonymous': true,
              'like': 15,
              'dislike': 0,
              'like_status': 0,
              'score': [5, 3, 3, 5],
              'user': null,
              'is_fold': false,
              'is_covered': false,
            },
          ]);
        case '/v1/comment/recent/1':
          return _okResp({
            'page_count': 1,
            'has_more': false,
            'comments': [
              {
                'id': 401,
                'title': '近期推荐评价',
                'content': '老师讲得很细致',
                'post_time': 1700000100,
                'update_time': 1700000100,
                'semester': 202602,
                'is_anonymous': true,
                'like': 4,
                'dislike': 0,
                'like_status': 0,
                'score': [5, 4, 4, 4],
                'course': {
                  'id': 1,
                  'name': '计算机体系结构',
                  'code': 'CS110',
                  'institute': '信息科学与技术学院',
                },
                'group': {
                  'id': 11,
                  'code': '',
                  'teachers': [
                    {'id': 501, 'name': '张老师'},
                  ],
                },
              },
            ],
          });
        case '/v1/teacher/all':
          return _okResp([
            {
              'id': 501,
              'name': '张老师',
              'institute': '信息科学与技术学院',
              'job': '副教授',
              'introduction': '体系结构研究',
              'photo': '',
            },
          ]);
        default:
          return _okResp([]);
      }
    });

    final service = CourseBenchService(auth, prefs, client: client);
    addTearDown(service.dispose);

    await tester.pumpWidget(
      await _buildTestHost(
        prefs: prefs,
        courseBenchService: service,
        auth: auth,
        httpClient: httpLogger,
        home: const CourseBenchHubPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('计算机体系结构'), findsOneWidget);
    expect(find.text('物理实验'), findsOneWidget);

    // Click course opens embedded right split pane on >=960dp desktop width.
    await tester.tap(find.text('计算机体系结构'));
    await tester.pumpAndSettle();
    expect(find.text('硬核好课'), findsOneWidget);
    expect(find.text('写评教'), findsOneWidget);

    // Switch to Recent Reviews segment.
    await tester.tap(find.text('最新评教'));
    await tester.pumpAndSettle();
    expect(find.text('近期推荐评价'), findsOneWidget);

    // Switch to Teachers segment.
    await tester.tap(find.text('教师'));
    await tester.pumpAndSettle();
    expect(find.text('张老师'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CourseDetail folds moderated review until expanded and auto-matches teacher group',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final logger = DebugLogger();
    final httpLogger = LoggingHttpClient(logger);
    addTearDown(httpLogger.close);
    final auth = _WidgetAuthService(StorageService(prefs), httpLogger, UniAuthService());

    final requestedPaths = <String>[];
    final client = MockClient((req) async {
      requestedPaths.add(req.url.path);
      if (req.url.path == '/v1/course/9') {
        return _okResp({
          'id': 9,
          'name': '算法设计与分析',
          'code': 'CS101',
          'institute': '信息科学与技术学院',
          'credit': 4,
          'score': [4.5, 4.0, 3.8, 4.2],
          'comment_num': 4,
          'groups': [
            {
              'id': 91,
              'code': '',
              'score': [4.5, 4.0, 3.8, 4.2],
              'comment_num': 2,
              'teachers': [
                {'id': 1, 'name': '甲老师'},
              ],
            },
            {
              'id': 92,
              'code': '',
              'score': [4.7, 4.2, 4.0, 4.5],
              'comment_num': 2,
              'teachers': [
                {'id': 2, 'name': '乙老师'},
              ],
            },
          ],
        });
      }
      if (req.url.path == '/v1/comment/course_group/92') {
        return _okResp([
          {
            'id': 77,
            'title': '隐藏标题',
            'content': '需要点击展开才可见的正文',
            'post_time': 1700000200,
            'update_time': 1700000200,
            'semester': 202601,
            'is_anonymous': true,
            'like': 1,
            'dislike': 2,
            'like_status': 0,
            'score': [2, 2, 2, 2],
            'is_fold': true,
            'is_covered': false,
          },
        ]);
      }
      return _okResp([]);
    });

    final service = CourseBenchService(auth, prefs, client: client);
    addTearDown(service.dispose);

    await tester.pumpWidget(
      await _buildTestHost(
        prefs: prefs,
        courseBenchService: service,
        auth: auth,
        httpClient: httpLogger,
        home: const CourseBenchCourseDetailPage(
          courseId: 9,
          initialTeacherHint: '乙老师',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(requestedPaths, contains('/v1/comment/course_group/92'));
    final detailScroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('该评教已被折叠'),
      200,
      scrollable: detailScroll,
    );
    await tester.pumpAndSettle();
    expect(find.text('该评教已被折叠'), findsOneWidget);
    expect(find.text('需要点击展开才可见的正文', findRichText: true), findsNothing);

    await tester.ensureVisible(find.text('展开原文'));
    await tester.tap(find.text('展开原文'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('需要点击展开才可见的正文', findRichText: true),
      150,
      scrollable: detailScroll,
    );
    expect(
      find.text('需要点击展开才可见的正文', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('Editor restores per-user draft, toggles Markdown preview, and runs ensure consent on first publish',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final logger = DebugLogger();
    final httpLogger = LoggingHttpClient(logger);
    addTearDown(httpLogger.close);
    final auth = _WidgetAuthService(
      StorageService(prefs),
      httpLogger,
      UniAuthService(),
      mockSession: UserSession(
        userId: 'stu_draft',
        userName: 'Tester',
        schoolName: '上海科技大学',
        createdAt: DateTime(2026, 1, 1),
        geekpieToken: 'valid_jwt',
      ),
    );

    var ensureCalled = false;
    var postCalled = false;
    final client = MockClient((req) async {
      if (req.url.path == '/v1/user/my_id') {
        return _okResp({'id': ensureCalled ? 123 : 0});
      }
      if (req.url.path == '/v1/user/casdoor/ensure') {
        ensureCalled = true;
        return _okResp({'id': 123, 'nickname': 'Tester', 'has_casdoor_bound': true});
      }
      if (req.url.path == '/v1/comment/post') {
        postCalled = true;
        return _okResp({'comment_id': 555});
      }
      return _okResp({});
    });

    final service = CourseBenchService(auth, prefs, client: client);
    addTearDown(service.dispose);
    await service.saveDraft(
      CourseBenchDraft(
        groupId: 11,
        title: '草稿标题',
        content: '**Markdown 内容**',
        semester: 202601,
        isAnonymous: true,
        scores: const [5, 4, 4, 5],
        updatedAt: DateTime(2026, 6, 1),
      ),
    );

    const course = CourseBenchCourse(
      id: 1,
      name: '计算机导论',
      code: 'CS100',
      institute: '信息科学与技术学院',
      credit: 4,
      scores: [4.5, 4.0, 4.0, 4.5],
      commentNum: 10,
    );
    const groups = [
      CourseBenchCourseGroup(
        id: 11,
        code: '',
        scores: [4.5, 4.0, 4.0, 4.5],
        commentNum: 10,
        teachers: [CourseBenchTeacherBrief(id: 1, name: '王老师')],
      ),
    ];

    await tester.pumpWidget(
      await _buildTestHost(
        prefs: prefs,
        courseBenchService: service,
        auth: auth,
        httpClient: httpLogger,
        home: const CourseBenchEditorPage(
          course: course,
          groups: groups,
          initialGroupId: 11,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('发现上次未发布的本地草稿，是否恢复？'), findsOneWidget);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();

    final mainScrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('草稿标题'),
      200,
      scrollable: mainScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('草稿标题'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('预览'),
      -200,
      scrollable: mainScrollable,
    );
    await tester.ensureVisible(find.text('预览'));
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Markdown 内容', findRichText: true),
      200,
      scrollable: mainScrollable,
    );
    expect(find.text('Markdown 内容', findRichText: true), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('发布评教'),
      200,
      scrollable: mainScrollable,
    );
    await tester.ensureVisible(find.text('发布评教'));
    await tester.tap(find.text('发布评教'));
    await tester.pumpAndSettle();

    // First write consent dialog should appear.
    expect(find.text('关联 CourseBench 账号'), findsOneWidget);
    await tester.tap(find.text('同意并关联'));
    await tester.pumpAndSettle();

    expect(ensureCalled, isTrue);
    expect(postCalled, isTrue);
    expect(service.loadDraft(11), isNull);
  });

  testWidgets('CourseBenchUserPage prompts consent when Casdoor is not yet linked and CourseBenchInlineCard stays silent on miss',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final logger = DebugLogger();
    final httpLogger = LoggingHttpClient(logger);
    addTearDown(httpLogger.close);
    final auth = _WidgetAuthService(
      StorageService(prefs),
      httpLogger,
      UniAuthService(),
      mockSession: UserSession(
        userId: 'stu_unlinked',
        userName: 'Tester',
        schoolName: '上海科技大学',
        createdAt: DateTime(2026, 1, 1),
        geekpieToken: 'valid_jwt',
      ),
    );

    final client = MockClient((req) async {
      if (req.url.path == '/v1/course/all') {
        return _okResp([
          {
            'id': 1,
            'name': '线性代数',
            'code': 'MATH1112',
            'institute': '数学科学研究所',
            'credit': 4,
            'score': [4.6, 4.0, 3.8, 4.2],
            'comment_num': 8,
          },
        ]);
      }
      if (req.url.path == '/v1/user/my_id') {
        return _okResp({'id': 0});
      }
      return _okResp([]);
    });

    final service = CourseBenchService(auth, prefs, client: client);
    addTearDown(service.dispose);
    await service.loadCourses();

    await tester.pumpWidget(
      await _buildTestHost(
        prefs: prefs,
        courseBenchService: service,
        auth: auth,
        httpClient: httpLogger,
        home: const Scaffold(
          body: Column(
            children: [
              CourseBenchInlineCard(courseCode: 'MATH1112', courseName: '线性代数'),
              CourseBenchInlineCard(courseCode: 'UNKNOWN999', courseName: '未知课程'),
              Expanded(child: CourseBenchUserPage()),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('CourseBench 评教 · 8 条'), findsOneWidget);
    expect(find.text('未知课程'), findsNothing);
    expect(find.text('尚未关联 CourseBench 账号'), findsOneWidget);
    expect(find.text('关联 CourseBench 账号'), findsOneWidget);
  });
}
