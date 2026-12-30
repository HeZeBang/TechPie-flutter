import 'dart:convert';

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/components/tp_ripple.dart';
import 'package:techpie/features/campus_card/app/app_runtime.dart';
import 'package:techpie/features/campus_card/app/demo_runtime_factory.dart';
import 'package:techpie/features/campus_card/data/mock/in_memory_ports.dart';
import 'package:techpie/main.dart';
import 'package:techpie/models/course.dart';
import 'package:techpie/models/course_table.dart';
import 'package:techpie/models/custom_course.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/campus_card_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/ecard_bind_service.dart';
import 'package:techpie/services/egate_app_service.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/oa_gym_service.dart';
import 'package:techpie/services/schedule_service.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/sync_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';
import 'package:techpie/services/update_service.dart';
import 'package:techpie/widgets/adaptive_navigation_scaffold.dart';
import 'package:techpie/widgets/course_block_label.dart';
import 'package:techpie/widgets/ios/ios_native_navigation_bar.dart';

/// The timetable only draws for a signed-in user with a campus session.
class _SignedIn extends AuthService {
  _SignedIn(super.storage, super.http, super.uniAuth);

  @override
  bool get isLoggedIn => true;
}

class _Bound extends ThirdPartyAuthService {
  _Bound(super.storage, super.http);

  @override
  bool get hasIdsBinding => true;
}

void main() {
  late AppRuntime runtime;

  setUp(() async {
    // Seven weeks and a day into term: the current week is the 8th.
    final termBegin = DateTime.now().subtract(const Duration(days: 7 * 7 + 1));
    SharedPreferences.setMockInitialValues({
      // This test is about the timetable's first frame, not the consent gate.
      'privacy_accepted_v1': true,
      'schedule_selected_semester': 'term',
      'schedule_term_begin_term': jsonEncode(
        TermCalendar(
          code: 200,
          schoolYearTerm: '',
          termBegin: termBegin,
          snapshotDate: null,
          snapshotWeekOfTerm: null,
          allTeachWeeks: 16,
          allTermWeeks: 18,
          amClasses: 0,
          pmClasses: 0,
          eveClasses: 0,
        ).toJson(),
      ),
    });
    runtime = await buildDemoRuntime();
  });

  tearDown(() => runtime.dispose());

  Future<ScheduleService> pumpApp(WidgetTester tester) async {
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    final logger = DebugLogger();
    final http = LoggingHttpClient(logger);
    final uniAuth = UniAuthService();
    final auth = _SignedIn(storage, http, uniAuth);
    final tpAuth = _Bound(storage, http);
    final schedule = ScheduleService(storage, http, auth, tpAuth);
    await schedule.loadCachedData();
    expect(schedule.currentWeek(), 8);

    await tester.pumpWidget(
      TechPieApp(
        authService: auth,
        debugLogger: logger,
        storageService: storage,
        themeService: ThemeService(storage),
        scheduleService: schedule,
        assignmentService: AssignmentService(storage, http, auth, tpAuth, schedule),
        thirdPartyAuthService: tpAuth,
        oaGymService: OaGymService(auth, storage, tpAuth),
        egateAppService: EgateAppService(auth, storage, tpAuth),
        uniAuthService: uniAuth,
        syncService: SyncService(auth, tpAuth, storage),
        updateService: UpdateService(),
        ecardBindService: EcardBindService(),
        campusCardService: CampusCardService.withStore(
          InMemorySecureCredentialStore(),
          runtimeFactory: () => runtime,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Drain CNTabBar's 500ms PlatformViewGuard timer created on iOS mount.
    await tester.pump(const Duration(milliseconds: 500));
    return schedule;
  }

  testWidgets(
    'the first visit draws the current week from its first frame',
    (tester) async {
      await pumpApp(tester);

      tester.widget<CNTabBar>(find.byType(CNTabBar)).onTap(1);
      // One frame: the page as it is first drawn, before any post-frame jump.
      await tester.pump();

      // With no timetable cached, each week is drawn as its empty state.
      expect(find.byKey(const ValueKey<String>('empty-8')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('empty-1')), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'going back to this week keeps the title on this week while the pager flies',
    (tester) async {
      await pumpApp(tester);
      tester.widget<CNTabBar>(find.byType(CNTabBar)).onTap(1);
      await tester.pump(const Duration(seconds: 1));

      IosNativeNavigationBar bar() => tester
          .widgetList<AdaptiveNavigationScaffold>(
            find.byType(AdaptiveNavigationScaffold),
          )
          .map((w) => w.appBar)
          .whereType<IosNativeNavigationBar>()
          .first;

      final pager = tester.widget<PageView>(find.byType(PageView)).controller!;
      pager.jumpToPage(11);
      await tester.pump(const Duration(seconds: 1));
      expect(bar().title, '第 12 周');

      expect(
        bar().trailingItems.any((item) => item.id == 'currentWeek'),
        isTrue,
      );
      bar().onItemPressed!('currentWeek');
      final titles = <String?>[];
      for (var frame = 0; frame < 40; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        titles.add(bar().title);
      }

      expect(pager.page, 7);
      // Not 第 8 周 → 第 11 周 → … → 第 8 周: the pages the animation flies
      // over must not take the title back.
      expect(titles.toSet(), {'第 8 周'});
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  testWidgets(
    'a course update preserves the week selected on a phone',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final schedule = await pumpApp(tester);
      tester.widget<CNTabBar>(find.byType(CNTabBar)).onTap(1);
      await tester.pumpAndSettle();

      final pager = tester.widget<PageView>(find.byType(PageView)).controller!;
      pager.jumpToPage(11);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('empty-12')), findsOneWidget);

      await schedule.saveCustomCourse(
        'term',
        const CustomCourse(
          id: 'studio',
          name: 'Studio',
          weekdays: [1],
          weeks: [8],
          time: PeriodCourseTime(startPeriod: 1, endPeriod: 1),
        ),
      );
      await tester.pumpAndSettle();

      expect(pager.page, 11);
      expect(find.byKey(const ValueKey<String>('empty-12')), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'desktop arrows change the week and Command-T returns to this week',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpApp(tester);
      await tester.tap(find.text('课表').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('empty-8')), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('empty-9')), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('empty-8')), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
  testWidgets(
    'weekly grid paints a single background and opens desktop course details from a context menu',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('schedule_show_ghost_courses', true);
      final schedule = await pumpApp(tester);
      final emptyCourses = schedule.customCourses;
      for (final (id, name, week) in [
        ('studio', 'Studio', 8),
        ('lab', 'Lab', 8),
        ('tutorial', 'Tutorial', 9),
      ]) {
        await schedule.saveCustomCourse(
          'term',
          CustomCourse(
            id: id,
            name: name,
            weekdays: const [1],
            weeks: [week],
            time: const PeriodCourseTime(startPeriod: 1, endPeriod: 1),
          ),
        );
      }
      final customCourses = schedule.customCourses;
      expect(customCourses, hasLength(3));
      expect(customCourses, isNot(same(emptyCourses)));
      expect(schedule.customCourses, same(customCourses));
      await tester.tap(find.text('课表').first);
      await tester.pumpAndSettle();

      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.painter.runtimeType.toString() == '_TimetableGridPainter',
        ),
        findsOneWidget,
      );
      final studio = find.widgetWithText(CourseBlockLabel, 'Studio');
      final lab = find.widgetWithText(CourseBlockLabel, 'Lab');
      final tutorial = find.widgetWithText(CourseBlockLabel, 'Tutorial');
      expect(tester.getRect(studio).overlaps(tester.getRect(lab)), isFalse);
      expect(find.ancestor(of: tutorial, matching: find.byType(Opacity)), findsNothing);

      final studioButton = find.ancestor(of: studio, matching: find.byType(TpRipple)).first;
      await tester.tap(studioButton, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.text('编辑自定义课程'), findsOneWidget);
      await tester.tap(find.text('查看课程详情'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('desktop.inspector')), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
