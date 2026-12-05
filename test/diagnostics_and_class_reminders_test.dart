import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/assignment.dart';
import 'package:techpie/models/course.dart';
import 'package:techpie/models/course_table.dart';
import 'package:techpie/models/custom_course.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/pages/debug_log_page.dart';
import 'package:techpie/pages/feedback_page.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/campus_card_service.dart';
import 'package:techpie/services/class_reminder_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/ecard_bind_service.dart';
import 'package:techpie/services/egate_app_service.dart';
import 'package:techpie/services/feedback_service.dart';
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
import 'package:techpie/widgets/adaptive_feedback.dart';

class _TestAuth extends AuthService {
  _TestAuth(super.storage, super.http, super.uniAuth, {this.signedIn = true});

  bool signedIn;

  @override
  bool get isLoggedIn => signedIn;

  @override
  UserSession? get session => signedIn
      ? UserSession(
          userId: '20260001',
          userName: '测试同学',
          schoolName: 'ShanghaiTech',
          createdAt: DateTime(2026, 1, 1),
        )
      : null;

  void setSignedIn(bool value) {
    signedIn = value;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('DebugLogger redacts sensitive keys/tokens and formats export & feedback tail',
      () {
    final logger = DebugLogger()..enabled = true;
    logger.log(
      method: 'POST',
      uri: Uri.parse('https://ids.shanghaitech.edu.cn/authserver/login?ticket=secret'),
      statusCode: 200,
      durationMicros: 12400,
      prepMicros: 3100,
      tag: 'IDS',
      requestSummary: {
        'step': 'login',
        'password': 'my-secret-password',
        'cookie': 'CASTGC=super-secret-tgc',
        'note': 'Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig',
      },
      responseSummary: {
        'ok': true,
        'accessToken': 'tok-123',
      },
    );

    expect(logger.entries, hasLength(1));
    final entry = logger.entries.single;
    expect(entry.url, 'https://ids.shanghaitech.edu.cn');
    expect(entry.requestBody, isNot(contains('my-secret-password')));
    expect(entry.requestBody, isNot(contains('super-secret-tgc')));
    expect(entry.requestBody, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
    expect(entry.requestBody, contains('[REDACTED]'));
    expect(entry.responseBody, isNot(contains('tok-123')));

    final exported = logger.formatForExport(appVersion: '1.1.1+33', platform: 'ios');
    expect(exported, contains('# TechPie Diagnostics Log (Sanitized)'));
    expect(exported, contains('https://ids.shanghaitech.edu.cn 200 12ms(prep:3ms) [IDS]'));
    expect(exported, isNot(contains('my-secret-password')));

    final tail = logger.formatTailForFeedback();
    expect(tail, contains('https://ids.shanghaitech.edu.cn 200'));
    expect(tail, isNot(contains('req=')));
  });

  test('reminders without a term calendar include dated classes only', () async {
    final now = DateTime(2026, 11, 30, 8);
    SharedPreferences.setMockInitialValues({'schedule_selected_semester': 'term1'});
    final storage = StorageService(await SharedPreferences.getInstance());
    const time = ClockCourseTime(startTime: '10:00', endTime: '10:45');
    await storage.saveCustomCourses('term1', [
      const CustomCourse(
        id: 'weekly',
        name: 'Weekly class',
        weekdays: [1],
        weeks: [1],
        time: time,
      ),
      CustomCourse(
        id: 'dated',
        name: 'Dated class',
        date: now,
        time: time,
      ),
    ]);
    final http = LoggingHttpClient(DebugLogger());
    final auth = _TestAuth(storage, http, UniAuthService(), signedIn: false);
    final bindings = ThirdPartyAuthService(storage, http);
    final schedule = ScheduleService(storage, http, auth, bindings);
    final assignments = AssignmentService(storage, http, auth, bindings, schedule);
    addTearDown(() {
      assignments.dispose();
      schedule.dispose();
      bindings.dispose();
      auth.dispose();
      http.close();
    });
    await schedule.loadCachedData();
    expect(schedule.termCalendar, isNull);
    expect(schedule.customCourses, hasLength(2));

    final reminders = buildUpcomingClassReminders(
      schedule: schedule,
      assignments: assignments,
      now: now,
      leadMinutes: 15,
    );
    expect(reminders.map((reminder) => reminder.title), ['即将上课 · Dated class']);
  });

  test('ClassReminderService schedules upcoming classes and exams and cancels on logout',
      () async {
    final now = DateTime(2026, 11, 30, 8, 0); // Monday 08:00 local
    final calls = <MethodCall>[];
    var permissionGranted = true;
    Completer<void>? scheduled;
    final releaseSchedule = Completer<void>();
    const channel = MethodChannel('test/class_reminders');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'schedule' && scheduled != null) {
        scheduled.complete();
        await releaseSchedule.future;
      }
      return call.method == 'requestPermission' ? permissionGranted : true;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final termBegin = DateTime(2026, 11, 23); // Week 2 starts 2026-11-30
    final termCalendar = TermCalendar(
      code: 200,
      schoolYearTerm: '2026-2027-1',
      termBegin: termBegin,
      snapshotDate: null,
      snapshotWeekOfTerm: null,
      allTeachWeeks: 16,
      allTermWeeks: 18,
      amClasses: 4,
      pmClasses: 5,
      eveClasses: 4,
    );
    const table = CourseTable(
      periods: [
        CoursePeriod(index: 3, timeRange: '10:00-10:45'),
        CoursePeriod(index: 4, timeRange: '10:55-11:40'),
      ],
      courses: [
        EamsCourse(
          name: '算法设计与分析',
          classroom: 'SIST 1A-101',
          teachers: '张老师',
          weeks: '01111100000000000',
          times: {
            1: [3, 4], // 10:00 - 11:40 on Monday
          },
        ),
      ],
    );
    final exam = ExamAssignment(
      id: 'exam-1',
      title: '计算机系统导论 期末考试',
      course: '计算机系统导论',
      due: DateTime(2026, 12, 1, 13, 30),
      lateDue: DateTime(2026, 12, 1, 15, 30),
      semesterId: 'term1',
      location: 'H1-202 座位 18',
      batchName: '期末考试',
    );

    SharedPreferences.setMockInitialValues({
      'privacy_accepted_v1': true,
      'schedule_selected_semester': 'term1',
      'schedule_term_begin_term1': jsonEncode(termCalendar.toJson()),
      'schedule_course_table_term1': jsonEncode(table.toJson()),
      'cached_assignments': jsonEncode([exam.toJson()]),
    });

    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    final logger = DebugLogger();
    final http = LoggingHttpClient(logger);
    final auth = _TestAuth(storage, http, UniAuthService());
    final tpAuth = ThirdPartyAuthService(storage, http);
    final schedule = ScheduleService(storage, http, auth, tpAuth);
    await schedule.loadCachedData();
    final assignments = AssignmentService(storage, http, auth, tpAuth, schedule)
      ..loadCached();
    addTearDown(() {
      schedule.dispose();
      assignments.dispose();
      http.close();
    });

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final service = ClassReminderService(
        storage,
        auth,
        schedule,
        assignments,
        channel: channel,
        now: () => now,
      );
      addTearDown(service.dispose);

      await service.setEnabled(true);
      expect(calls.map((c) => c.method), ['requestPermission', 'schedule']);
      final scheduledItems =
          ((calls.last.arguments as Map<Object?, Object?>)['items']
                  as List<Object?>)
              .cast<Map<Object?, Object?>>();
      expect(scheduledItems, isNotEmpty);

      final firstCourse = scheduledItems.firstWhere(
        (item) => (item['title'] as String).contains('算法设计与分析'),
      );
      expect(firstCourse['body'], contains('10:00'));
      expect(firstCourse['body'], contains('SIST 1A-101'));
      expect(firstCourse['body'], contains('还有 15 分钟上课'));
      expect(
        DateTime.fromMillisecondsSinceEpoch(firstCourse['expiresAt'] as int),
        DateTime(2026, 11, 30, 10),
      );
      expect(
        DateTime.fromMillisecondsSinceEpoch(firstCourse['fireAt'] as int),
        DateTime(2026, 11, 30, 9, 45),
      );

      final examItem = scheduledItems.firstWhere(
        (item) => (item['title'] as String).contains('计算机系统导论'),
      );
      expect(examItem['body'], contains('H1-202 座位 18'));
      expect(examItem['body'], contains('还有 15 分钟开考'));

      calls.clear();
      await service.setLeadMinutes(20);
      expect(calls.map((call) => call.method), ['permissionGranted', 'schedule']);
      final updatedCourse =
          ((calls.last.arguments as Map<Object?, Object?>)['items']
                  as List<Object?>)
              .cast<Map<Object?, Object?>>()
              .firstWhere(
                (item) => (item['title'] as String).contains('算法设计与分析'),
              );
      expect(
        DateTime.fromMillisecondsSinceEpoch(updatedCourse['fireAt'] as int),
        DateTime(2026, 11, 30, 9, 40),
      );

      await storage.saveSemesters(
        const SemesterInfo(
          semesters: {
            '2026-2027': {'秋': 'term1'},
            '2025-2026': {'春': 'previous-term'},
          },
          defaultSemester: 'term1',
          tableId: 'table',
        ),
      );
      await storage.saveTermCalendar(
        'previous-term',
        TermCalendar(
          code: 200,
          schoolYearTerm: '2025-2026-2',
          termBegin: DateTime(2026, 2, 23),
          snapshotDate: null,
          snapshotWeekOfTerm: null,
          allTeachWeeks: 16,
          allTermWeeks: 18,
          amClasses: 4,
          pmClasses: 5,
          eveClasses: 4,
        ),
      );
      await storage.saveCourseTable('previous-term', table);
      await schedule.loadCachedData();
      await schedule.selectSemester('previous-term');
      expect(schedule.selectedSemesterId, 'previous-term');
      await service.synchronize();
      final afterSelection = (calls.last.arguments as Map<Object?, Object?>)['items']
          as List<Object?>;
      expect(
        afterSelection.cast<Map<Object?, Object?>>().map((item) => item['title']),
        contains('即将上课 · 算法设计与分析'),
      );

      calls.clear();
      scheduled = Completer<void>();
      final publishing = service.synchronize();
      await scheduled.future;
      final clearing = service.clearOnLogout();
      await Future<void>.delayed(Duration.zero);
      expect(calls.map((call) => call.method), ['permissionGranted', 'schedule']);
      releaseSchedule.complete();
      await Future.wait([publishing, clearing]);
      expect(calls.last.method, 'cancelAll');

      await service.setEnabled(false);
      calls.clear();
      permissionGranted = false;
      var switchUpdates = 0;
      service.addListener(() => switchUpdates++);
      await service.setEnabled(true);
      expect(service.enabled, isFalse);
      expect(switchUpdates, 1);
      expect(calls.map((call) => call.method), ['requestPermission']);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('FeedbackPage opens while logged out and exposes QQ group + DebugLogPage',
      (tester) async {
    SharedPreferences.setMockInitialValues({'privacy_accepted_v1': true});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    final logger = DebugLogger();
    final http = LoggingHttpClient(logger);
    final uniAuth = UniAuthService();
    final auth = _TestAuth(storage, http, uniAuth, signedIn: false);
    final tpAuth = ThirdPartyAuthService(storage, http);
    final theme = ThemeService(storage);
    final schedule = ScheduleService(storage, http, auth, tpAuth);
    final assignments = AssignmentService(storage, http, auth, tpAuth, schedule);
    final card = CampusCardService();
    final allowance = StudentAllowanceService(auth, tpAuth);
    addTearDown(() {
      theme.dispose();
      schedule.dispose();
      assignments.dispose();
      card.dispose();
      allowance.dispose();
      http.close();
    });

    await tester.pumpWidget(
      ServiceProvider(
        authService: auth,
        debugLogger: logger,
        storageService: storage,
        themeService: theme,
        scheduleService: schedule,
        assignmentService: assignments,
        thirdPartyAuthService: tpAuth,
        oaGymService: OaGymService(auth, storage, tpAuth),
        egateAppService: EgateAppService(auth, storage, tpAuth),
        studentAllowanceService: allowance,
        uniAuthService: uniAuth,
        syncService: SyncService(auth, tpAuth, storage),
        updateService: UpdateService(),
        campusCardService: card,
        ecardBindService: EcardBindService(),
        child: MaterialApp(
          theme: theme.lightTheme,
          builder: (_, child) => AdaptiveFeedbackHost(
            key: adaptiveFeedbackHostKey,
            child: child!,
          ),
          home: FeedbackPage(
            service: FeedbackService(auth, 'https://example.invalid'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('未登录状态反馈指引'), findsOneWidget);
    expect(find.byKey(const ValueKey('feedback.copy-qq-group')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('feedback.open-diagnostics')));
    await tester.pumpAndSettle();
    expect(find.byType(DebugLogPage), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('diagnostics.toggle')));
    await tester.pumpAndSettle();
    expect(logger.enabled, isTrue);
    expect(storage.diagnosticsLoggingEnabled, isTrue);
  });
}
