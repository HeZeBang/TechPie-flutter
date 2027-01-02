import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/assignment.dart';
import 'package:techpie/models/course.dart';
import 'package:techpie/models/custom_course.dart';
import 'package:techpie/pages/home_page.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/campus_card_service.dart';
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
import 'package:techpie/widgets/adaptive_slider.dart';
import 'package:techpie/widgets/app_shell/app_shell.dart';
import 'package:techpie/widgets/course_detail_panel.dart';
import 'package:techpie/widgets/design_system/design_system.dart';

class _SignedIn extends AuthService {
  _SignedIn(super.storage, super.http, super.uniAuth);

  @override
  bool get isLoggedIn => true;
}

class _Schedule extends ScheduleService {
  _Schedule(super.storage, super.http, super.auth, super.tpAuth, this.customCourses);

  @override
  final List<CustomCourse> customCourses;
}

class _Assignments extends AssignmentService {
  _Assignments(
    super.storage,
    super.http,
    super.auth,
    super.tpAuth,
    super.schedule,
    this.visibleAssignments,
  );

  @override
  final List<Assignment> visibleAssignments;
}

Future<void> _pumpHome(
  WidgetTester tester, {
  List<CustomCourse> courses = const [],
  List<Assignment> assignments = const [],
  bool dark = false,
  bool debug = false,
  double width = 760,
  double height = 1800,
  double scale = 1,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({
    'privacy_accepted_v1': true,
    'debug_mode': debug,
  });
  final storage = StorageService(await SharedPreferences.getInstance());
  final logger = DebugLogger();
  final http = LoggingHttpClient(logger);
  final uniAuth = UniAuthService();
  final auth = _SignedIn(storage, http, uniAuth);
  final linked = ThirdPartyAuthService(storage, http);
  final schedule = _Schedule(storage, http, auth, linked, courses);
  final deadlines = _Assignments(storage, http, auth, linked, schedule, assignments);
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
      child: MaterialApp(
        theme: dark ? theme.darkTheme : theme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
          ),
          child: child!,
        ),
        home: const HomePage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'today preview orders work in progress before ended classes and advances at course boundaries',
      (
    tester,
  ) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    CustomCourse course(String name, String start, String end, DateTime date) => CustomCourse(
          id: name,
          name: name,
          location: 'Room 201',
          time: ClockCourseTime(startTime: start, endTime: end),
          date: date,
        );
    await _pumpHome(
      tester,
      debug: true,
      courses: [
        course('Ended course', '08:00', '09:00', today),
        course('Current course', '10:00', '11:00', today),
        course('Later course', '12:00', '13:00', today),
        course('Tomorrow course', '10:00', '11:00', DateUtils.addDaysToDate(today, 1)),
      ],
    );

    final debugPanel = find.text('Debug: Time Override');
    await tester.ensureVisible(debugPanel);
    await tester.tap(debugPanel);
    await tester.pumpAndSettle();
    final slider = tester.widget<AdaptiveSlider>(find.byType(AdaptiveSlider));
    slider.onChanged!(10 * 60 + 30);
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('home.today-courses'));
    Finder inCard(String title) => find.descendant(of: card, matching: find.text(title));
    expect(tester.getTopLeft(inCard('Current course')).dy,
        lessThan(tester.getTopLeft(inCard('Later course')).dy),);
    expect(tester.getTopLeft(inCard('Later course')).dy,
        lessThan(tester.getTopLeft(inCard('Ended course')).dy),);
    expect(inCard('查看课表'), findsOneWidget);

    await tester.ensureVisible(inCard('Current course'));
    await tester.tap(inCard('Current course'));
    await tester.pumpAndSettle();
    expect(find.byType(CourseDetailContent), findsOneWidget);
    Navigator.of(tester.element(find.byType(CourseDetailContent))).pop();
    await tester.pumpAndSettle();

    slider.onChanged!(13 * 60);
    await tester.pumpAndSettle();
    expect(inCard('Tomorrow course'), findsOneWidget);
    expect(inCard('Ended course'), findsNothing);
    expect(find.textContaining('下一次上课'), findsOneWidget);
  });

  for (final (width, dark, term) in [
    (320.0, true, 'graduate:20261'),
    (960.0, false, 'undergrad-term'),
  ]) {
    testWidgets('deadline states and actions fit width $width with large text', (
      tester,
    ) async {
      appShellPendingDeadlines.value = false;
      addTearDown(() => appShellPendingDeadlines.value = false);
      final now = DateTime.now();
      Assignment homework(String name, Duration offset, {DateTime? lateDue}) => Assignment(
            id: name,
            title: name,
            course: 'Calculus',
            platform: 'gradescope',
            due: now.add(offset),
            lateDue: lateDue,
          );
      ExamAssignment exam(String name, Duration offset, Duration end) => ExamAssignment(
            id: name,
            title: name,
            course: 'Calculus',
            due: now.add(offset),
            lateDue: now.add(end),
            semesterId: term,
            notes: term == 'graduate:20261' ? '允许携带计算器' : '',
            location: 'Room 201',
            batchName: '',
          );

      await _pumpHome(
        tester,
        width: width,
        dark: dark,
        scale: 1.75,
        assignments: [
          homework('Overdue', const Duration(days: -1)),
          homework('Can submit late', const Duration(hours: -3),
              lateDue: now.add(const Duration(hours: 4)),),
          exam('Upcoming exam', const Duration(hours: 2), const Duration(hours: 3)),
          exam('Ended exam', const Duration(hours: -4), const Duration(hours: -3)),
        ],
      );
      final rows = tester.widgetList<TpProgressRow>(find.byType(TpProgressRow));
      expect(rows.map((row) => row.title), ['Upcoming exam', 'Can submit late']);
      expect(rows.first.subtitle, contains('考试'));
      expect(rows.last.subtitle, contains('作业'));
      expect(rows.last.trailingLabel, contains('迟交剩余'));
      expect(find.text('已逾期 1 项'), findsOneWidget);
      expect(find.text('查看全部'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final preview = find.text('Upcoming exam');
      await tester.ensureVisible(preview);
      await tester.tap(preview);
      await tester.pumpAndSettle();
      expect(find.text('考试地点'), findsOneWidget);
      expect(find.text('允许携带计算器'), term == 'graduate:20261' ? findsOneWidget : findsNothing);
      expect(find.text('Room 201'), findsOneWidget);
      expect(find.text('开始时间'), findsOneWidget);
      expect(find.text('结束时间'), findsOneWidget);
      expect(appShellPendingDeadlines.value, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'home scroll snaps cleanly out of mid-header fade zone to 0 or collapsed extent',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      CustomCourse course(String name, String start, String end) =>
          CustomCourse(
            id: name,
            name: name,
            location: 'Room 101',
            time: ClockCourseTime(startTime: start, endTime: end),
            date: today,
          );
      Assignment homework(String name, int hours) => Assignment(
            id: name,
            title: name,
            course: 'CS100',
            platform: 'gradescope',
            due: now.add(Duration(hours: hours)),
          );

      // Realistic phone viewport where the home feed scrolls comfortably past
      // HomePage.headerSnapExtent (56 dp).
      await _pumpHome(
        tester,
        width: 390,
        height: 640,
        courses: [
          course('Course 1', '08:00', '09:40'),
          course('Course 2', '10:00', '11:40'),
          course('Course 3', '14:00', '15:40'),
          course('Course 4', '16:00', '17:40'),
        ],
        assignments: [
          homework('HW 1', 5),
          homework('HW 2', 12),
          homework('HW 3', 24),
        ],
      );

      final scrollFinder = find.descendant(
        of: find.byKey(const ValueKey('home.scroll-body')),
        matching: find.byType(Scrollable),
      );
      ScrollPosition positionOf() =>
          tester.state<ScrollableState>(scrollFinder.first).position;

      expect(positionOf().maxScrollExtent, greaterThan(HomePage.headerSnapExtent));

      // 1. Small drag inside fade zone (< 45% of 56dp) enters mid-fade and
      //    snaps cleanly back to 0 on release.
      final gestureBack = await tester.startGesture(const Offset(195, 420));
      await gestureBack.moveBy(const Offset(0, -20));
      await tester.pump();
      await gestureBack.moveBy(const Offset(0, -18));
      await tester.pump();
      expect(positionOf().pixels, greaterThan(10));
      expect(positionOf().pixels, lessThan(HomePage.headerSnapExtent * 0.45));
      await gestureBack.up();
      await tester.pumpAndSettle();

      expect(positionOf().pixels, closeTo(0.0, 0.5));
      final headerOpacityAtRest = tester
          .widget<Opacity>(
            find.ancestor(
              of: find.byKey(const ValueKey('home.greeting-header')),
              matching: find.byType(Opacity),
            ).first,
          )
          .opacity;
      expect(headerOpacityAtRest, closeTo(1.0, 0.01));

      // 2. Drag past snap threshold (> 45% of 56dp, still mid-fade) snaps cleanly
      //    forward to HomePage.headerSnapExtent so header text is never half-faded.
      final gestureForward = await tester.startGesture(const Offset(195, 420));
      await gestureForward.moveBy(const Offset(0, -20));
      await tester.pump();
      await gestureForward.moveBy(const Offset(0, -36));
      await tester.pump();
      expect(
        positionOf().pixels,
        greaterThan(HomePage.headerSnapExtent * 0.45),
      );
      expect(positionOf().pixels, lessThan(HomePage.headerSnapExtent - 4));
      await gestureForward.up();
      await tester.pumpAndSettle();

      expect(positionOf().pixels, closeTo(HomePage.headerSnapExtent, 0.5));
      final headerOpacityCollapsed = tester
          .widget<Opacity>(
            find.ancestor(
              of: find.byKey(const ValueKey('home.greeting-header')),
              matching: find.byType(Opacity),
            ).first,
          )
          .opacity;
      expect(headerOpacityCollapsed, closeTo(0.0, 0.01));

      // 3. Brisk downward scroll glides smoothly past the header into the feed.
      await tester.fling(scrollFinder.first, const Offset(0, -260), 1200);
      await tester.pumpAndSettle();
      expect(
        positionOf().pixels,
        greaterThan(HomePage.headerSnapExtent + 40),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
