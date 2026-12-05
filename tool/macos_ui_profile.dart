// Run with: flutter run -d macos --profile -t tool/macos_ui_profile.dart
// Uses only synthetic data and a mocked preferences store.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/assignment.dart';
import 'package:techpie/models/course_table.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/pages/assignments_page.dart';
import 'package:techpie/pages/schedule_page.dart';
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
import 'package:techpie/widgets/app_shell/app_shell.dart';

class _FixtureAuth extends AuthService {
  _FixtureAuth(super.storage, super.http, super.uniAuth);

  @override
  final session = UserSession(
    userId: 'fixture',
    userName: 'Profile Fixture',
    schoolName: 'ShanghaiTech',
    createdAt: DateTime(2026, 1, 1),
  );

  @override
  bool get isLoggedIn => true;
}

class _FixtureBinding extends ThirdPartyAuthService {
  _FixtureBinding(super.storage, super.http);

  @override
  bool get hasIdsBinding => true;
}

class _FixtureSchedule extends ScheduleService {
  _FixtureSchedule(super.storage, super.http, super.auth, super.tpAuth);

  @override
  Future<void> fetchAll() async {}
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 200));

Element? _find(Element root, bool Function(Element) matches) {
  if (matches(root)) return root;
  Element? result;
  root.visitChildren((child) {
    result ??= _find(child, matches);
  });
  return result;
}

ScrollPosition _verticalList(Element page) {
  final scrollable = _find(page, (element) {
    if (element is! StatefulElement || element.state is! ScrollableState) {
      return false;
    }
    final position = (element.state as ScrollableState).position;
    return position.axis == Axis.vertical &&
        position.hasContentDimensions &&
        position.maxScrollExtent > 500;
  })! as StatefulElement;
  return (scrollable.state as ScrollableState).position;
}

Future<void> _scroll(Element page) async {
  final position = _verticalList(page);
  final distance = math.min(position.maxScrollExtent - position.pixels, 4000.0);
  final start = position.pixels;
  await position.animateTo(start + distance,
      duration: const Duration(milliseconds: 850), curve: Curves.linear,);
  await position.animateTo(start,
      duration: const Duration(milliseconds: 850), curve: Curves.linear,);
}

Future<void> main() async {
  final clock = Stopwatch()..start();
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();
  final monday = DateUtils.addDaysToDate(now, 1 - now.weekday);
  final term = TermCalendar(
    code: 1,
    schoolYearTerm: '2026-2027-1',
    termBegin: DateUtils.addDaysToDate(monday, -14),
    snapshotDate: null,
    snapshotWeekOfTerm: null,
    allTeachWeeks: 20,
    allTermWeeks: 20,
    amClasses: 4,
    pmClasses: 5,
    eveClasses: 4,
  );
  final table = CourseTable(
    periods: const [
      CoursePeriod(index: 1, timeRange: '08:15-09:00'),
      CoursePeriod(index: 2, timeRange: '09:10-09:55'),
    ],
    courses: [
      for (var i = 0; i < 25; i++)
        EamsCourse(
          name: 'Fixture course $i',
          classroom: 'Classroom $i',
          teachers: 'Instructor',
          weeks: '011111111111111111111',
          times: {
            1 + i % 5: [1 + i % 2],
          },
        ),
    ],
  );
  // The fixture must never read or write the installed app's preferences.
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues({
    'schedule_selected_semester': 'fixture',
    'schedule_view_mode': 'agenda',
    'schedule_term_begin_fixture': jsonEncode(term.toJson()),
    'schedule_course_table_fixture': jsonEncode(table.toJson()),
    'cached_assignments': jsonEncode([
      for (var i = 0; i < 1000; i++)
        Assignment(
          id: 'fixture-$i',
          platform: 'gradescope',
          title: 'Practice $i',
          course: 'CS${i % 10}',
          due: now.add(Duration(days: 1, minutes: i)),
        ).toJson(),
    ]),
  });

  final storage = StorageService(await SharedPreferences.getInstance());
  final logger = DebugLogger();
  final http = LoggingHttpClient(logger);
  final uniAuth = UniAuthService();
  final auth = _FixtureAuth(storage, http, uniAuth);
  final thirdParty = _FixtureBinding(storage, http);
  final schedule = _FixtureSchedule(storage, http, auth, thirdParty);
  final assignments = AssignmentService(storage, http, auth, thirdParty, schedule);
  await schedule.loadCachedData();
  assignments.loadCached();
  final theme = ThemeService(storage);
  final shell = GlobalKey();
  final viewportScale = ValueNotifier(1.0);
  runApp(ServiceProvider(
    authService: auth,
    debugLogger: logger,
    storageService: storage,
    themeService: theme,
    scheduleService: schedule,
    assignmentService: assignments,
    thirdPartyAuthService: thirdParty,
    oaGymService: OaGymService(auth, storage, thirdParty),
    egateAppService: EgateAppService(auth, storage, thirdParty),
    studentAllowanceService: StudentAllowanceService(auth, thirdParty),
    uniAuthService: uniAuth,
    syncService: SyncService(auth, thirdParty, storage),
    updateService: UpdateService(),
    campusCardService: CampusCardService(),
    ecardBindService: EcardBindService(),
    child: MaterialApp(
      theme: theme.lightTheme,
      builder: (context, child) => ValueListenableBuilder(
        valueListenable: viewportScale,
        builder: (context, scale, _) {
          final media = MediaQuery.of(context);
          final size = Size(media.size.width * scale, media.size.height);
          return Center(
            child: SizedBox.fromSize(
              size: size,
              child: MediaQuery(data: media.copyWith(size: size), child: child!),
            ),
          );
        },
      ),
      home: AppShell(key: shell),
    ),
  ),);
  await binding.waitUntilFirstFrameRasterized;
  stdout.writeln(jsonEncode({'fixtureFirstFrameUs': clock.elapsedMicroseconds}));
  final root = shell.currentContext! as Element;
  Element page<T extends Widget>() => _find(root, (el) => el.widget is T)!;
  final frames = <FrameTiming>[];
  void record(List<FrameTiming> timings) => frames.addAll(timings);
  SchedulerBinding.instance.addTimingsCallback(record);

  Future<void> measure(String label, Future<void> Function() action) async {
    frames.clear();
    await action();
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    final builds = frames.map((frame) => frame.buildDuration.inMicroseconds).toList()..sort();
    final rasters = frames.map((frame) => frame.rasterDuration.inMicroseconds).toList()..sort();
    if (builds.isEmpty) throw StateError('No frames recorded for $label');
    final index = (builds.length * .95).ceil() - 1;
    final period = 1000000 / binding.platformDispatcher.views.first.display.refreshRate;
    stdout.writeln(jsonEncode({
      'scenario': label,
      'frames': builds.length,
      'buildP95Us': builds[index],
      'rasterP95Us': rasters[index],
      'overFrameBudget': frames
          .where((frame) =>
              frame.buildDuration.inMicroseconds > period ||
              frame.rasterDuration.inMicroseconds > period,)
          .length,
    }),);
  }

  await _settle();
  await measure('switchTabs', () async {
    for (var round = 0; round < 3; round++) {
      for (final tab in [
        AppShell.deadlinesTabIndex,
        AppShell.scheduleTabIndex,
        AppShell.homeTabIndex,
      ]) {
        appShellPendingTab.value = tab;
        await _settle();
      }
    }
  });
  appShellPendingTab.value = AppShell.deadlinesTabIndex;
  await _settle();
  final deadlines = page<AssignmentsPage>();
  await measure('deadlineScroll', () => _scroll(deadlines));
  final search = _find(
      deadlines, (el) => el.widget is IconButton && (el.widget as IconButton).tooltip == '搜索截止事项',)!;
  (search.widget as IconButton).onPressed!();
  await _settle();
  final field = _find(deadlines, (el) => el.widget is EditableText)! as StatefulElement;
  final input = field.state as EditableTextState;
  await measure('deadlineSearch', () async {
    for (final query in [
      'p',
      'pr',
      'practice',
      'practice 8',
      'practice 80',
      'practice',
      'practice 9',
      '',
    ]) {
      input.updateEditingValue(TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      ),);
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
  });
  appShellPendingTab.value = AppShell.scheduleTabIndex;
  await _settle();
  final agenda = page<SchedulePage>();
  await measure('agendaScroll', () => _scroll(agenda));
  await measure('viewportResize', () async {
    for (var step = 0; step < 50; step++) {
      viewportScale.value = step < 25 ? 1 - step / 100 : .75 + (step - 25) / 100;
      await binding.endOfFrame;
    }
  });
  SchedulerBinding.instance.removeTimingsCallback(record);
  stdout.writeln('TECHPIE_PROFILE_COMPLETE');
  await stdout.flush();
  exit(0);
}
