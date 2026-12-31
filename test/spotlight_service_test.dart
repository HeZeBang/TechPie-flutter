import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage_ohos/flutter_secure_storage_ohos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/main.dart';
import 'package:techpie/models/assignment.dart';
import 'package:techpie/models/feature.dart';
import 'package:techpie/models/third_party_account.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/pages/assignments_page.dart';
import 'package:techpie/pages/grades_page.dart';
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
import 'package:techpie/services/spotlight_service.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/sync_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';
import 'package:techpie/services/update_service.dart';
import 'package:techpie/theme/tp_icons.dart';
import 'package:techpie/widgets/app_shell/app_shell.dart';
import 'package:techpie/widgets/app_shell/desktop/desktop_command_palette.dart';

class _SignedInAuth extends AuthService {
  _SignedInAuth(super.storage, super.http, super.uniAuth);

  @override
  bool get isLoggedIn => true;

  @override
  UserSession? get session => UserSession(
        userId: '20260001',
        userName: '测试用户',
        schoolName: 'ShanghaiTech',
        createdAt: DateTime(2026, 1, 1),
      );
}

class _BoundThirdParty extends ThirdPartyAuthService {
  _BoundThirdParty(super.storage, super.http);

  static final ThirdPartyAccount _ids = ThirdPartyAccount(
    platform: ThirdPartyPlatform.ids,
    account: '20260001',
    sid: '20260001',
    name: '测试用户',
    email: 'test@example.edu.cn',
    token: 'mock-token',
    boundAt: DateTime(2026, 1, 1),
  );

  @override
  bool get hasIdsBinding => true;

  @override
  ThirdPartyAccount? get idsAccount => _ids;

  @override
  List<ThirdPartyPlatform> get boundPlatforms => const [ThirdPartyPlatform.ids];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    appShellPendingCommandId.value = null;
  });

  group('SpotlightService', () {
    test('serializeCommands filters blanks, deduplicates IDs, and trims fields',
        () {
      final serialized = SpotlightService.serializeCommands([
        DesktopCommandItem(
          id: ' tab.home ',
          title: ' 首页 ',
          subtitle: ' 今日课程 ',
          group: ' 导航 ',
          icon: TpIcons.home,
          keywords: const [' home ', '', 'shou ye'],
          onExecute: () {},
        ),
        DesktopCommandItem(
          id: 'tab.home',
          title: '重复项',
          group: '导航',
          icon: TpIcons.home,
          onExecute: () {},
        ),
        DesktopCommandItem(
          id: '',
          title: '空 ID',
          group: '导航',
          icon: TpIcons.home,
          onExecute: () {},
        ),
      ]);

      expect(serialized, hasLength(1));
      expect(serialized.first, {
        'id': 'tab.home',
        'title': '首页',
        'subtitle': '今日课程',
        'group': '导航',
        'aliases': const <String>[],
        'keywords': ['home', 'shou ye', 'shouye'],
        'rankingHint': 85,
      });
    });

    test('rankingHint prioritizes schedule, deadlines, and ELRC', () {
      expect(SpotlightService.rankingHintFor('tab.schedule'), 100);
      expect(SpotlightService.rankingHintFor('tab.deadlines'), 100);
      expect(SpotlightService.rankingHintFor('feature.elrc_recordings'), 100);
      expect(SpotlightService.rankingHintFor('tab.home'), 85);
      expect(SpotlightService.rankingHintFor('feature.grades'), 80);
      expect(SpotlightService.rankingHintFor('action.refresh'), 50);
    });

    test('donateCommandUsage sends serialized item with aliases and rankingHint',
        () async {
      const channel = MethodChannel('techpie/spotlight_donate_test');
      Map<Object?, Object?>? donated;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'donateUsage') {
          donated = call.arguments as Map<Object?, Object?>;
          return true;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final service = SpotlightService(channel: channel, enabled: true);
      await service.donateCommandUsage(
        DesktopCommandItem(
          id: 'tab.schedule',
          title: '课表',
          subtitle: '查看周课表与课程详情',
          group: '导航',
          icon: TpIcons.schedule,
          aliases: const ['cls'],
          keywords: const ['schedule', 'ke biao'],
          onExecute: () {},
        ),
      );

      expect(donated, isNotNull);
      expect(donated!['id'], 'tab.schedule');
      expect(donated!['aliases'], ['cls']);
      expect(donated!['rankingHint'], 100);
      expect(donated!['keywords'], containsAll(['cls', 'ke biao', 'kebiao']));
      service.dispose();
    });

    test('DesktopCommandItem matches Chinese IME spaced and apostrophe pinyin',
        () {
      final scheduleItem = DesktopCommandItem(
        id: 'tab.schedule',
        title: '课表',
        subtitle: '查看周课表与课程详情',
        group: '导航',
        icon: TpIcons.schedule,
        aliases: const ['cls'],
        keywords: const ['schedule', 'ke biao', 'timetable'],
        onExecute: () {},
      );

      expect(scheduleItem.matches('ke biao'), isTrue);
      expect(scheduleItem.matches("ke'biao"), isTrue);
      expect(scheduleItem.matches('kebiao'), isTrue);
      expect(scheduleItem.matches('cls'), isTrue);
    });

    test('serializeDeadlines emits ddl:<course> summaries and individual items',
        () {
      final now = DateTime(2026, 11, 28, 12, 0);
      final items = [
        Assignment(
          id: 'a1',
          platform: 'Gradescope',
          title: 'Lab 3',
          course: 'CS100 计算机导论',
          due: DateTime(2026, 11, 30, 23, 59),
        ),
        Assignment(
          id: 'a2',
          platform: 'Blackboard',
          title: 'HW 4',
          course: 'CS100 计算机导论',
          due: DateTime(2026, 12, 3, 23, 59),
        ),
        Assignment(
          id: 'a3',
          platform: 'Blackboard',
          title: 'Completed HW',
          course: 'CS100 计算机导论',
          due: DateTime(2026, 12, 1, 23, 59),
          status: 'Submitted',
        ),
        Assignment(
          id: 'a4',
          platform: 'Blackboard',
          title: 'Past Due',
          course: 'MATH101',
          due: DateTime(2026, 11, 20, 23, 59),
        ),
      ];

      final serialized = SpotlightService.serializeDeadlines(
        items,
        (a) => a.submitted,
        now: now,
      );

      // 1 per-course summary + 2 active individual items (completed & past-due excluded).
      expect(serialized, hasLength(3));
      final courseSummary = serialized.first;
      expect(courseSummary['id'], startsWith('deadline.course.cs100_计算机导论_'));
      expect(courseSummary['title'], 'DDL: CS100 计算机导论 — Lab 3 (11/30 23:59) · 共 2 项');
      expect(courseSummary['subtitle'], 'Lab 3 · HW 4');
      expect(courseSummary['group'], 'Deadline');
      expect(
        courseSummary['aliases'],
        containsAll([
          'ddl:CS100 计算机导论',
          'ddl CS100 计算机导论',
          'ddl:CS100',
          'ddl CS100',
          'CS100',
        ]),
      );
      expect(courseSummary['rankingHint'], 95);
      expect(courseSummary['dueAt'], items.first.due.toUtc().millisecondsSinceEpoch / 1000);
      expect(
        courseSummary['expiresAt'],
        items.first.due.toUtc().millisecondsSinceEpoch / 1000,
      );

      final individual = serialized[1];
      expect(individual['id'], 'deadline.item.Gradescope:a1');
      expect(individual['title'], 'DDL: CS100 计算机导论 · Lab 3 (11/30 23:59)');
      expect(individual['subtitle'], '作业 · Gradescope');
      expect(individual['group'], 'Deadline');
      expect(individual['rankingHint'], 85);
      expect(
        individual['expiresAt'],
        items.first.due.toUtc().millisecondsSinceEpoch / 1000,
      );
    });

    test('serializeDeadlines prevents ID collisions, normalizes courses, and extracts embedded course codes',
        () {
      final now = DateTime(2026, 11, 28, 12, 0);
      final due = DateTime(2026, 11, 30, 23, 59);
      final serialized = SpotlightService.serializeDeadlines(
        [
          Assignment(
            id: 'same-id',
            platform: 'Gradescope',
            title: 'Lab A',
            course: 'CS 100',
            due: due,
          ),
          Assignment(
            id: 'same-id',
            platform: 'Blackboard',
            title: 'HW B',
            course: 'CS_100',
            due: due.add(const Duration(hours: 1)),
          ),
          Assignment(
            id: 'sym',
            platform: 'Blackboard',
            title: 'Symbol Course',
            course: '---',
            due: due.add(const Duration(hours: 2)),
          ),
          Assignment(
            id: 'norm1',
            platform: 'Blackboard',
            title: 'Normalized 1',
            course: '高等数学  MATH101',
            due: due.add(const Duration(hours: 3)),
          ),
          Assignment(
            id: 'norm2',
            platform: 'Blackboard',
            title: 'Normalized 2',
            course: '高等数学 math101',
            due: due.add(const Duration(hours: 4)),
          ),
        ],
        (_) => false,
        now: now,
      );

      final summaries = serialized
          .where((e) => (e['id'] as String).startsWith('deadline.course.'))
          .toList();
      final items = serialized
          .where((e) => (e['id'] as String).startsWith('deadline.item.'))
          .toList();

      // 4 distinct courses (the two whitespace/casing variants merged into one), 5 items.
      expect(summaries, hasLength(4));
      expect(summaries.map((e) => e['id']).toSet(), hasLength(4));
      expect(items, hasLength(5));
      expect(
        items.map((e) => e['id']).toSet(),
        containsAll(['deadline.item.Gradescope:same-id', 'deadline.item.Blackboard:same-id']),
      );

      final symSummary = summaries.firstWhere((e) => (e['title'] as String).contains('Symbol Course'));
      expect(symSummary['id'], startsWith('deadline.course.c_'));

      final mathSummary = summaries.firstWhere((e) => (e['title'] as String).contains('Normalized 1'));
      expect(mathSummary['title'], contains('共 2 项'));
      expect(mathSummary['aliases'], containsAll(['ddl:MATH101', 'ddl MATH101', 'MATH101']));
    });

    test('serializeDeadlines handles Gradescope lateDue and ExamAssignment lifecycle',
        () {
      final regularDue = DateTime(2026, 11, 29, 23, 59);
      final lateDue = DateTime(2026, 12, 2, 23, 59);
      final gsItem = Assignment(
        id: 'gs1',
        platform: 'Gradescope',
        title: 'Project 1',
        course: 'CS110',
        due: regularDue,
        lateDue: lateDue,
      );
      final examStart = DateTime(2026, 11, 30, 14, 0);
      final examEnd = DateTime(2026, 11, 30, 16, 0);
      final exam = ExamAssignment(
        id: 'ex1',
        title: '期中考试',
        course: 'CS110',
        due: examStart,
        lateDue: examEnd,
        semesterId: '2026f',
        location: '教东 101',
        batchName: '期中',
      );

      // Before regularDue & before examStart.
      final beforeDue = DateTime(2026, 11, 29, 12, 0);
      final beforePayload = SpotlightService.serializeDeadlines(
        [gsItem, exam],
        (_) => false,
        now: beforeDue,
      );
      final courseBefore = beforePayload.first;
      expect(courseBefore['title'], contains('Project 1 (11/29 23:59)'));
      expect(
        courseBefore['expiresAt'],
        regularDue.toUtc().millisecondsSinceEpoch / 1000,
      );
      final gsBefore = beforePayload.firstWhere((e) => e['id'] == 'deadline.item.Gradescope:gs1');
      expect(gsBefore['dueAt'], regularDue.toUtc().millisecondsSinceEpoch / 1000);
      expect(gsBefore['expiresAt'], lateDue.toUtc().millisecondsSinceEpoch / 1000);

      // Inside late-due window and while exam is in progress.
      final duringBoth = DateTime(2026, 11, 30, 15, 0);
      final activePayload = SpotlightService.serializeDeadlines(
        [gsItem, exam],
        (_) => false,
        now: duringBoth,
      );
      final examActive = activePayload.firstWhere(
        (e) => e['id'] == 'deadline.item.${exam.platform}:ex1',
      );
      expect(examActive['title'], contains('进行中'));
      expect(examActive['subtitle'], contains('考试'));
      expect(examActive['keywords'], containsAll(['考试', '进行中']));
      expect(examActive['dueAt'], examEnd.toUtc().millisecondsSinceEpoch / 1000);
      expect(examActive['expiresAt'], examEnd.toUtc().millisecondsSinceEpoch / 1000);

      final gsLate = activePayload.firstWhere((e) => e['id'] == 'deadline.item.Gradescope:gs1');
      expect(gsLate['title'], contains('迟交 12/02 23:59'));
      expect(gsLate['keywords'], contains('迟交'));
      expect(gsLate['dueAt'], lateDue.toUtc().millisecondsSinceEpoch / 1000);

      // After exam ended: exam excluded, late-window assignment remains.
      final afterExam = DateTime(2026, 11, 30, 17, 0);
      final afterExamPayload = SpotlightService.serializeDeadlines(
        [gsItem, exam],
        (_) => false,
        now: afterExam,
      );
      expect(
        afterExamPayload.where((e) => (e['id'] as String).endsWith(':ex1')),
        isEmpty,
      );
      expect(
        afterExamPayload.where((e) => e['id'] == 'deadline.item.Gradescope:gs1'),
        hasLength(1),
      );
    });

    test('syncCommands and syncDeadlines retry when native bridge returns false',
        () async {
      const channel = MethodChannel('techpie/spotlight_false_retry_test');
      var syncItemCalls = 0;
      var syncDeadlineCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'syncItems') {
          syncItemCalls++;
          return syncItemCalls > 1;
        }
        if (call.method == 'syncDeadlines') {
          syncDeadlineCalls++;
          return syncDeadlineCalls > 1;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final now = DateTime(2026, 11, 28, 12, 0);
      final service = SpotlightService(
        channel: channel,
        enabled: true,
        now: () => now,
      );
      final cmdItems = [
        DesktopCommandItem(
          id: 'tab.schedule',
          title: '课表',
          subtitle: '查看周课表',
          group: '导航',
          icon: TpIcons.schedule,
          onExecute: () {},
        ),
      ];
      final deadlines = [
        Assignment(
          id: 'a1',
          platform: 'Gradescope',
          title: 'Lab 1',
          course: 'CS100',
          due: now.add(const Duration(hours: 5)),
        ),
      ];

      await service.syncCommands(cmdItems);
      await service.syncCommands(cmdItems);
      await service.syncCommands(cmdItems);
      expect(syncItemCalls, 2);

      await service.syncDeadlines(deadlines, (_) => false, now: now);
      await service.syncDeadlines(deadlines, (_) => false, now: now);
      await service.syncDeadlines(deadlines, (_) => false, now: now);
      expect(syncDeadlineCalls, 2);

      service.dispose();
    });

    test('attachAssignments gates by isAllowed, refreshes via transition timer, and cleans up on dispose',
        () async {
      const channel = MethodChannel('techpie/spotlight_attach_test');
      final methods = <String>[];
      final syncedBatches = <List<Map<Object?, Object?>>>[];
      final secondSync = Completer<void>();

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        if (call.method == 'syncDeadlines') {
          syncedBatches.add(
            (call.arguments as List).cast<Map<Object?, Object?>>(),
          );
          if (syncedBatches.length == 2 && !secondSync.isCompleted) {
            secondSync.complete();
          }
          return true;
        }
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      var currentTime = DateTime.utc(2026, 11, 28, 12, 0, 0, 940);
      final firstDue = DateTime.utc(2026, 11, 28, 12, 0, 1);
      final laterDue = DateTime.utc(2026, 11, 28, 14, 0, 0);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final storage = StorageService(await SharedPreferences.getInstance());
      final logger = DebugLogger();
      final http = LoggingHttpClient(logger);
      final auth = AuthService(storage, http, UniAuthService());
      final tpAuth = ThirdPartyAuthService(storage, http);
      final schedule = ScheduleService(storage, http, auth, tpAuth);
      await storage.saveCachedAssignments([
        Assignment(
          id: 'soon',
          platform: 'Gradescope',
          title: 'Soon Lab',
          course: 'CS100',
          due: firstDue,
        ).toJson(),
        Assignment(
          id: 'later',
          platform: 'Blackboard',
          title: 'Later HW',
          course: 'CS100',
          due: laterDue,
        ).toJson(),
      ]);
      final assignments = AssignmentService(storage, http, auth, tpAuth, schedule)
        ..loadCached();

      var allowed = false;
      final service = SpotlightService(
        channel: channel,
        enabled: true,
        now: () => currentTime,
      );
      addTearDown(() {
        service.dispose();
        assignments.dispose();
        schedule.dispose();
        tpAuth.dispose();
        auth.dispose();
        http.close();
      });

      service.attachAssignments(assignments, isAllowed: () => allowed);
      await service.flush();
      expect(methods, ['clearDeadlines']);
      expect(syncedBatches, isEmpty);

      // Grant permission -> syncs both items.
      allowed = true;
      service.refreshDeadlines();
      await service.flush();
      expect(syncedBatches, hasLength(1));
      expect(syncedBatches.last.first['title'], contains('共 2 项'));

      // Advance logical clock to firstDue so when the 60ms transition timer fires,
      // the first item is expired and Spotlight re-syncs to Later HW.
      currentTime = firstDue;
      await secondSync.future.timeout(const Duration(seconds: 2));
      await service.flush();
      expect(syncedBatches, hasLength(2));
      expect(syncedBatches.last.first['title'], contains('Later HW'));

      // Revoking permission clears deadlines cleanly.
      allowed = false;
      service.refreshDeadlines();
      await service.flush();
      expect(methods.last, 'clearDeadlines');

      // Disposing stops further syncs even when assignments notify.
      allowed = true;
      service.dispose();
      final countBefore = methods.length;
      await assignments.clearCache();
      await service.flush();
      expect(methods.length, countBefore);
    });

    test('syncCommands deduplicates identical payloads and retries on failure',
        () async {
      const channel = MethodChannel('techpie/spotlight_sync_test');
      var syncCalls = 0;
      var failOnce = true;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'syncItems') {
          syncCalls++;
          if (failOnce) {
            failOnce = false;
            throw PlatformException(code: 'INDEX_ERR');
          }
          return true;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final service = SpotlightService(channel: channel, enabled: true);
      final items = [
        DesktopCommandItem(
          id: 'tab.schedule',
          title: '课表',
          subtitle: '查看周课表',
          group: '导航',
          icon: TpIcons.schedule,
          keywords: const ['schedule'],
          onExecute: () {},
        ),
      ];

      // First attempt fails -> digest reset so next sync retries.
      await service.syncCommands(items);
      expect(syncCalls, 1);

      // Second attempt succeeds.
      await service.syncCommands(items);
      expect(syncCalls, 2);

      // Identical payload is skipped.
      await service.syncCommands(items);
      expect(syncCalls, 2);

      service.dispose();
    });

    test('consumes pending cold-start command and handles warm-start openCommand',
        () async {
      const channel = MethodChannel('techpie/spotlight_dispatch_test');
      var ackCount = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'consumePendingCommand':
            return 'feature.grades';
          case 'acknowledgePendingCommand':
            ackCount++;
            return null;
          default:
            return null;
        }
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final received = <String>[];
      final service = SpotlightService(channel: channel, enabled: true);
      service.initialize(onOpenCommand: received.add);
      await Future<void>.delayed(Duration.zero);

      expect(received, ['feature.grades']);
      expect(ackCount, 1);

      // Simulate native warm-start callback from SpotlightBridge.
      final codec = const StandardMethodCodec();
      final message =
          codec.encodeMethodCall(const MethodCall('openCommand', 'tab.schedule'));
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(channel.name, message, (_) {});

      expect(received, ['feature.grades', 'tab.schedule']);
      expect(ackCount, 2);

      service.dispose();
    });
  });

  group('AppShell Spotlight mirroring', () {
    testWidgets(
      'mirrors command palette items into Spotlight and executes Spotlight commands',
      (tester) async {
        const channel = MethodChannel('techpie/spotlight_shell_test');
        List<Map<Object?, Object?>>? syncedPayload;
        var acks = 0;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'syncItems':
              syncedPayload =
                  (call.arguments as List).cast<Map<Object?, Object?>>();
              return true;
            case 'consumePendingCommand':
              return null;
            case 'acknowledgePendingCommand':
              acks++;
              return null;
            default:
              return null;
          }
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues({'privacy_accepted_v1': true});
        final storage = StorageService(await SharedPreferences.getInstance());
        final logger = DebugLogger();
        final http = LoggingHttpClient(logger);
        addTearDown(http.close);
        final uniAuth = UniAuthService();
        final auth = _SignedInAuth(storage, http, uniAuth);
        final tpAuth = _BoundThirdParty(storage, http);
        final schedule = ScheduleService(storage, http, auth, tpAuth);
        await schedule.loadCachedData();
        final assignments =
            AssignmentService(storage, http, auth, tpAuth, schedule)
              ..loadCached();
        final campusCard = CampusCardService();
        final spotlight = SpotlightService(channel: channel, enabled: true)
          ..initialize();

        await tester.pumpWidget(
          TechPieApp(
            authService: auth,
            debugLogger: logger,
            storageService: storage,
            themeService: ThemeService(storage),
            scheduleService: schedule,
            assignmentService: assignments,
            thirdPartyAuthService: tpAuth,
            oaGymService: OaGymService(auth, storage, tpAuth),
            egateAppService: EgateAppService(auth, storage, tpAuth),
            uniAuthService: uniAuth,
            syncService: SyncService(auth, tpAuth, storage),
            updateService: UpdateService(),
            campusCardService: campusCard,
            ecardBindService: EcardBindService(),
            spotlightService: spotlight,
          ),
        );
        await tester.pumpAndSettle();
        await spotlight.flush();

        // Verify command palette items (tabs, campus features, actions) were synced.
        expect(syncedPayload, isNotNull);
        final byId = {
          for (final item in syncedPayload!) item['id'] as String: item,
        };
        expect(
          byId.keys,
          containsAll([
            'tab.home',
            'tab.schedule',
            'tab.deadlines',
            'action.refresh',
          ]),
        );
        expect(
          (byId['tab.schedule']!['keywords'] as List),
          contains('cls'),
        );
        expect(
          (byId['tab.deadlines']!['keywords'] as List),
          contains('ddl'),
        );
        for (final feature in featureEntries) {
          expect(byId.keys, contains('feature.${feature.id}'));
        }

        // Simulate Spotlight opening the Schedule tab.
        const codec = StandardMethodCodec();
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(const MethodCall('openCommand', 'tab.schedule')),
          (_) {},
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(SchedulePage), findsOneWidget);
        expect(acks, 1);

        // Simulate Spotlight opening the Grades campus service.
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(
            const MethodCall('openCommand', 'feature.grades'),
          ),
          (_) {},
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(GradesPage), findsOneWidget);
        expect(acks, 2);

        // Stable sidebar title in Spotlight payload.
        expect(byId['action.toggle_sidebar']!['title'], '切换侧边栏');

        // Switching back to Home via Spotlight while GradesPage is pushed in the
        // Home tab unwinds GradesPage back to root.
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(const MethodCall('openCommand', 'tab.home')),
          (_) {},
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(acks, 3);

        // Simulate Spotlight opening a course deadline item (`deadline.course.*`).
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(
            const MethodCall('openCommand', 'deadline.course.cs100'),
          ),
          (_) {},
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(AssignmentsPage), findsOneWidget);
        expect(acks, 4);

        // Push a covering root route above AppShell and ensure `deadline.*`
        // activation pops it cleanly back to the Deadlines tab.
        unawaited(
          Navigator.of(
            tester.element(find.byType(AppShell)),
            rootNavigator: true,
          ).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Covering Root Route')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Covering Root Route'), findsOneWidget);

        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(
            const MethodCall('openCommand', 'deadline.item.Gradescope:a1'),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
        expect(find.text('Covering Root Route'), findsNothing);
        expect(find.byType(AssignmentsPage), findsOneWidget);
        expect(acks, 5);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  });
}
