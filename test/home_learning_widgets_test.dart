import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/assignment.dart';
import 'package:techpie/models/catalog_course.dart';
import 'package:techpie/models/feature.dart';
import 'package:techpie/models/home_layout.dart';
import 'package:techpie/pages/generic_webview_page.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/campus_card_service.dart';
import 'package:techpie/services/course_catalog_service.dart';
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
import 'package:techpie/widgets/home/home_campus_service_widgets.dart';

class _SignedIn extends AuthService {
  _SignedIn(super.storage, super.http, super.uniAuth);

  @override
  bool get isLoggedIn => true;
}

class _Linked extends ThirdPartyAuthService {
  _Linked(super.storage, super.http);

  @override
  bool get hasIdsBinding => true;
}

class _Assignments extends AssignmentService {
  _Assignments(
    super.storage,
    super.http,
    super.auth,
    super.tpAuth,
    super.schedule,
    this.fixtures,
    this.supportsEcourseSync,
  );

  final List<Assignment> fixtures;

  @override
  List<Assignment> get visibleAssignments => fixtures.where((item) => !isHidden(item)).toList();

  @override
  bool get hasCachedData => true;

  @override
  final bool supportsEcourseSync;
}

class _Catalog extends ChangeNotifier implements CourseCatalogService {
  final requests = <Map<String, String>>[];

  String _owner = 'user';
  int _generation = 1;

  @override
  String get owner => _owner;

  @override
  int get generation => _generation;

  void switchAccount() {
    _owner = 'new-user';
    _generation++;
    notifyListeners();
  }

  @override
  List<String> get history => ['算法导论'];

  @override
  Future<Map<String, Map<String, String>>> options() async => {};

  @override
  Future<List<CatalogCourse>> search(Map<String, String> filters, int page) async {
    requests.add(filters);
    return [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<StorageService> _pump(
  WidgetTester tester,
  HomeWidgetId id, {
  List<Assignment> assignments = const [],
  CourseCatalogService? catalog,
  bool ecourseSupported = true,
  Assignment? hiddenAssignment,
}) async {
  SharedPreferences.setMockInitialValues({
    'privacy_accepted_v1': true,
  });
  final storage = StorageService(await SharedPreferences.getInstance());
  await storage.setDeadlinesShowAssignments(false);
  final logger = DebugLogger();
  final http = LoggingHttpClient(logger);
  final uniAuth = UniAuthService();
  final auth = _SignedIn(storage, http, uniAuth);
  final linked = _Linked(storage, http);
  final schedule = ScheduleService(storage, http, auth, linked);
  final deadlines = _Assignments(
    storage,
    http,
    auth,
    linked,
    schedule,
    assignments,
    ecourseSupported,
  );
  if (hiddenAssignment != null) await deadlines.hide(hiddenAssignment);
  final theme = ThemeService(storage);
  final card = CampusCardService();
  final allowance = StudentAllowanceService(auth, linked);
  addTearDown(http.close);
  addTearDown(card.dispose);
  addTearDown(allowance.dispose);
  await tester.pumpWidget(
    ServiceProvider(
      authService: auth,
      debugLogger: logger,
      storageService: storage,
      themeService: theme,
      scheduleService: schedule,
      assignmentService: deadlines,
      thirdPartyAuthService: linked,
      oaGymService: OaGymService(auth, storage, linked),
      egateAppService: EgateAppService(auth, storage, linked),
      studentAllowanceService: allowance,
      uniAuthService: uniAuth,
      syncService: SyncService(auth, linked, storage),
      updateService: UpdateService(),
      campusCardService: card,
      ecardBindService: EcardBindService(),
      courseCatalog: catalog,
      child: MaterialApp(
        theme: theme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => buildCampusServiceHomeWidget(context, id),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return storage;
}

Future<void> _expectMobileEcourse(WidgetTester tester, Finder button) async {
  await tester.tap(button);
  await tester.pumpAndSettle();
  final page = tester.widget<GenericWebViewPage>(find.byType(GenericWebViewPage));
  expect(page.url, 'https://ecourse.shanghaitech.edu.cn:8080/');
  expect(page.cookieType, CookieType.ecourse);
}

void main() {
  testWidgets('Ecourse opens in the app even if sync is unavailable', (tester) async {
    await _pump(tester, HomeWidgetId.campusEcourse, ecourseSupported: false);

    expect(find.byKey(const ValueKey('home.widget-campus_ecourse')), findsOneWidget);
    expect(find.textContaining('未交'), findsNothing);
    expect(find.text('尚未同步 E 云课堂作业'), findsNothing);

    await tester.tap(find.text('E云课堂'));
    await tester.pumpAndSettle();
    expect(find.text('E 云课堂作业'), findsOneWidget);
    expect(find.text('暂无法同步 E 云课堂作业'), findsOneWidget);
    expect(find.text('打开 E 云课堂网页'), findsOneWidget);
    expect(find.byType(GenericWebViewPage), findsNothing);
    await _expectMobileEcourse(tester, find.text('打开 E 云课堂网页'));
  });

  testWidgets('history keyword opens and runs the existing catalog search', (tester) async {
    final catalog = _Catalog();
    addTearDown(catalog.dispose);
    await _pump(tester, HomeWidgetId.campusCourseCatalog, catalog: catalog);

    await tester.tap(find.text('算法导论'));
    await tester.pumpAndSettle();

    expect(catalog.requests, [
      {'course.name': '算法导论'},
    ]);
    expect(find.widgetWithText(TextField, '算法导论'), findsOneWidget);

    catalog.switchAccount();
    await tester.pumpAndSettle();

    expect(catalog.requests, hasLength(1));
    expect(find.widgetWithText(TextField, '算法导论'), findsNothing);
  });

  testWidgets('Ecourse preview prioritizes outstanding work and opens a local source filter',
      (tester) async {
    final now = DateTime.now();
    const sourceUrl = 'https://example.test/assignment';
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    final launches = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(launcher, (call) async {
      launches.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));

    Assignment item(String title, int days, {String platform = 'ecourse', String? status}) =>
        Assignment(
          id: title,
          title: title,
          platform: platform,
          course: '课程名称',
          due: now.add(Duration(days: days)),
          status: status,
          url: sourceUrl,
        );

    final hidden = item('已忽略的作业', 1);
    final storage = await _pump(
      tester,
      HomeWidgetId.campusEcourse,
      assignments: [
        item('即将截止的作业', 1),
        item('已逾期的作业', -1),
        item('已经提交的作业', 2, status: 'Submitted'),
        item('Blackboard 作业', 1, platform: 'blackboard'),
        hidden,
      ],
      hiddenAssignment: hidden,
    );

    expect(find.text('2 项未交'), findsOneWidget);
    expect(find.text('即将截止的作业'), findsOneWidget);
    expect(find.text('已逾期的作业'), findsOneWidget);
    expect(find.text('已经提交的作业'), findsNothing);
    expect(find.text('Blackboard 作业'), findsNothing);
    expect(find.text('已忽略的作业'), findsNothing);
    await tester.tap(find.text('即将截止的作业'));
    await tester.pumpAndSettle();
    expect(find.text('截止时间'), findsOneWidget);
    expect(find.text('待完成'), findsOneWidget);
    expect(launches, isEmpty);
    await tester.tap(find.text('打开原网页'));
    await tester.pumpAndSettle();
    expect(launches, [sourceUrl]);
    Navigator.of(tester.element(find.text('截止时间'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(find.text('E 云课堂作业'), findsOneWidget);
    expect(find.text('即将截止的作业'), findsOneWidget);
    expect(find.text('Blackboard 作业'), findsNothing);
    expect(find.text('已忽略的作业'), findsNothing);
    expect(storage.deadlinesShowAssignments, isFalse);
    await tester.tap(find.text('即将截止的作业'));
    await tester.pumpAndSettle();
    expect(find.text('截止时间'), findsOneWidget);
    expect(launches, [sourceUrl]);
    Navigator.of(tester.element(find.text('截止时间'))).pop();
    await tester.pumpAndSettle();
    await _expectMobileEcourse(tester, find.byTooltip('打开 E 云课堂网页'));
  });
}
