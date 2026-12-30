import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_ohos/flutter_secure_storage_ohos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/components/tp_chip.dart';
import 'package:techpie/models/home_layout.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/campus/campus_clients.dart';
import 'package:techpie/services/campus_card_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/ecard_bind_service.dart';
import 'package:techpie/services/egate_app_service.dart';
import 'package:techpie/services/holiday_travel_service.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/oa_gym_service.dart';
import 'package:techpie/services/schedule_service.dart';
import 'package:techpie/services/service_provider.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/student_allowance_service.dart';
import 'package:techpie/services/student_leave_service.dart';
import 'package:techpie/services/sync_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';
import 'package:techpie/services/update_service.dart';
import 'package:techpie/widgets/home/home_campus_service_widgets.dart';
import 'package:techpie/widgets/home/home_refresh_coordinator.dart';

import 'support/fake_ids_client.dart';

class _GymService extends OaGymService {
  _GymService(super.auth, super.storage, super.tpAuth);

  @override
  Future<void> ensureReady() async {}
}

class _ActivitiesService extends EgateAppService {
  _ActivitiesService(super.auth, super.storage, super.tpAuth, this.response);

  final Future<List<EgateAppSignRecord>>? response;

  @override
  Future<String> fetchSignMessage() async => '';

  @override
  Future<List<EgateAppSignRecord>> fetchSignHistory() async =>
      response ??
      const [
        EgateAppSignRecord(
          wid: 'older',
          activityName: '摄影交流',
          typeDisplay: '社团活动',
          statusDisplay: '已签到',
          date: '2026-09-20',
        ),
        EgateAppSignRecord(
          wid: 'newer',
          activityName: '开放日',
          typeDisplay: '校园活动',
          statusDisplay: '已签到',
          date: '2026-11-05',
        ),
      ];
}

Future<void> _pump(
  WidgetTester tester,
  HomeWidgetId id, {
  HomeWidgetSize size = HomeWidgetSize.small,
  bool narrow = false,
  HomeRefreshCoordinator? coordinator,
  ValueNotifier<bool>? visible,
  Future<List<EgateAppSignRecord>>? activityResponse,
}) async {
  if (narrow) {
    tester.view.physicalSize = const Size(320, 650);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});
  final storage = StorageService(await SharedPreferences.getInstance());
  await storage.saveSession(
    UserSession(
      userId: 'student',
      userName: 'Student',
      schoolName: 'ShanghaiTech',
      createdAt: DateTime(2026),
    ),
  );
  await storage.saveThirdPartyAccount(FakeIdsClient.account('bound'));
  Future<void> seed(String key, List<Map<String, String>> history) => storage.writeEmapCache(
        key,
        jsonEncode({
          'user': 'student',
          'ids': 'bound',
          'values': {'history': history},
        }),
      );
  await seed('student_leave', [
    {'SQBH': '1', 'QJLX_DISPLAY': '旧请假', 'SQRQ': '2026-09-12'},
    {
      'SQBH': '2',
      'QJLX_DISPLAY': '近期请假',
      'SQRQ': '2026-11-01',
      'SHZT_DISPLAY': '未通过',
    },
  ]);
  await seed('holiday_travel', [
    {'WID': '1', 'JJRDM_DISPLAY': '旧登记', 'DJRQ': '2026-09-01'},
    {
      'WID': '2',
      'JJRDM_DISPLAY': '近期登记',
      'DJRQ': '2026-11-14',
      'QRZT_DISPLAY': '已确认',
    },
  ]);
  final logger = DebugLogger();
  final http = LoggingHttpClient(logger);
  final uniAuth = UniAuthService();
  final auth = AuthService(storage, http, uniAuth);
  await auth.loadSession();
  final tpAuth = ThirdPartyAuthService(storage, http, idsClient: FakeIdsClient());
  await tpAuth.initialize();
  final schedule = ScheduleService(storage, http, auth, tpAuth);
  final assignments = AssignmentService(storage, http, auth, tpAuth, schedule);
  final clients = CampusClients(auth, tpAuth, storage: storage);
  final accounts = Listenable.merge([auth, tpAuth]);
  final leave = StudentLeaveService(clients.emap, storage, accounts);
  final travel = HolidayTravelService(clients.emap, storage, accounts);
  final card = CampusCardService(storage: storage);
  final gym = _GymService(auth, storage, tpAuth);
  final activities = _ActivitiesService(auth, storage, tpAuth, activityResponse);
  final theme = ThemeService(storage);
  final allowance = StudentAllowanceService(auth, tpAuth);
  addTearDown(() {
    allowance.dispose();
    leave.dispose();
    travel.dispose();
    clients.dispose();
    assignments.dispose();
    schedule.dispose();
    card.dispose();
    gym.dispose();
    activities.dispose();
    http.close();
  });
  final lifeWidget = Builder(
    builder: (context) => buildCampusServiceHomeWidget(context, id, size: size),
  );
  final content = visible == null
      ? lifeWidget
      : ValueListenableBuilder<bool>(
          valueListenable: visible,
          child: lifeWidget,
          builder: (_, shown, child) => shown ? child! : const SizedBox.shrink(),
        );
  await tester.pumpWidget(
    ServiceProvider(
      authService: auth,
      debugLogger: logger,
      storageService: storage,
      themeService: theme,
      scheduleService: schedule,
      assignmentService: assignments,
      thirdPartyAuthService: tpAuth,
      oaGymService: gym,
      egateAppService: activities,
      studentAllowanceService: allowance,
      studentLeaveService: leave,
      holidayTravelService: travel,
      uniAuthService: uniAuth,
      syncService: SyncService(auth, tpAuth, storage, ecard: card),
      updateService: UpdateService(),
      campusCardService: card,
      ecardBindService: EcardBindService(),
      child: MaterialApp(
        theme: narrow ? theme.darkTheme : theme.lightTheme,
        builder: narrow
            ? (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: const TextScaler.linear(1.5),
                  ),
                  child: child!,
                )
            : null,
        home: Scaffold(
          body: SingleChildScrollView(
            child: coordinator == null
                ? content
                : HomeRefreshScope(coordinator: coordinator, child: content),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the gym project opens the matching availability filter', (
    tester,
  ) async {
    await _pump(tester, HomeWidgetId.campusOaGym);
    await tester.tap(find.text('羽毛球'));
    await tester.pumpAndSettle();
    expect(find.text('查询条件'), findsOneWidget);
    final chip = tester.widget<TpChip>(
      find.widgetWithText(TpChip, '羽毛球'),
    );
    expect(chip.selected, isTrue);
  });

  testWidgets('small leave card shows the latest dated record and status', (
    tester,
  ) async {
    await _pump(tester, HomeWidgetId.campusStudentLeave, narrow: true);
    expect(find.text('近期请假'), findsOneWidget);
    expect(find.text('2026-11-01'), findsOneWidget);
    expect(find.text('未通过'), findsOneWidget);
    expect(find.text('旧请假'), findsNothing);
  });

  testWidgets('small travel card shows the latest dated record and status', (
    tester,
  ) async {
    await _pump(tester, HomeWidgetId.campusHolidayTravel, narrow: true);
    expect(find.text('近期登记'), findsOneWidget);
    expect(find.text('2026-11-14'), findsOneWidget);
    expect(find.text('已确认'), findsOneWidget);
    expect(find.text('旧登记'), findsNothing);
  });

  testWidgets('mobile activities keep scanning available beside latest check-in', (
    tester,
  ) async {
    await _pump(tester, HomeWidgetId.campusActivities, narrow: true);
    await tester.tap(find.byKey(const ValueKey('home.widget-refresh-campus_egate_xshd')));
    await tester.pumpAndSettle();
    expect(find.text('开放日'), findsOneWidget);
    expect(find.text('已签到'), findsOneWidget);
    expect(find.text('扫码签到'), findsOneWidget);
    expect(find.text('摄影交流'), findsNothing);
  });

  testWidgets('pending activity history can finish while Home is unmounted', (
    tester,
  ) async {
    final history = Completer<List<EgateAppSignRecord>>();
    final coordinator = HomeRefreshCoordinator();
    final visible = ValueNotifier(true);
    addTearDown(coordinator.dispose);
    addTearDown(visible.dispose);

    await _pump(
      tester,
      HomeWidgetId.campusActivities,
      coordinator: coordinator,
      visible: visible,
      activityResponse: history.future,
    );
    final refresh = coordinator.refresh([HomeWidgetId.campusActivities]);
    await tester.pump();
    visible.value = false;
    await tester.pump();
    history.complete(const []);
    await refresh;
    visible.value = true;
    await tester.pumpAndSettle();
    expect(find.text('暂无签到记录'), findsOneWidget);
  });

  testWidgets(
    'desktop activities offer manual check-in entry without camera',
    (tester) async {
      await _pump(tester, HomeWidgetId.campusActivities);
      expect(find.text('手动签到'), findsOneWidget);
      expect(find.text('扫码签到'), findsNothing);
      await tester.tap(find.text('手动签到'));
      await tester.pumpAndSettle();
      expect(find.text('手动输入签到内容'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );
}
