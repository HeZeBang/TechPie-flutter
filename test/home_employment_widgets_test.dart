import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_ohos/flutter_secure_storage_ohos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/campus_job.dart';
import 'package:techpie/models/home_layout.dart';
import 'package:techpie/models/ids_passkey.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/pages/campus_jobs_page.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/campus/campus_clients.dart';
import 'package:techpie/services/campus/emap_client.dart';
import 'package:techpie/services/campus_card_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/ecard_bind_service.dart';
import 'package:techpie/services/egate_app_service.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/oa_gym_service.dart';
import 'package:techpie/services/schedule_service.dart';
import 'package:techpie/services/service_provider.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/student_allowance_client.dart';
import 'package:techpie/services/student_allowance_service.dart';
import 'package:techpie/services/sync_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';
import 'package:techpie/services/update_service.dart';
import 'package:techpie/widgets/home/home_campus_service_widgets.dart';
import 'package:techpie/widgets/home/home_refresh_coordinator.dart';

import 'campus/campus_fixture.dart';
import 'support/fake_ids_client.dart';
import 'support/student_allowance_finance_fixture.dart';

void main() {
  testWidgets('jobs keep prior results on partial failure and open the matching list',
      (tester) async {
    var failWorkStudy = false;
    var assistantName = '程序设计助教';
    final campus = CampusFixture('https://egate.shanghaitech.edu.cn', (request) {
      if (request.uri.path.contains('/getAppConfig/')) return respond({});
      final assistant = request.uri.path.contains('/zjglapp_shanghaitech/');
      if (!assistant && failWorkStudy) return respond({}, status: 503);
      return respond({
        'code': 0,
        'datas': {
          'ksqdgwcx': {
            'rows': [
              {
                'GWMC': assistant ? assistantName : '图书馆助理',
                'DWMC': assistant ? '信息学院' : '图书馆',
                'WID': 'job',
              },
            ],
            'totalSize': 1,
          },
        },
      });
    });
    final fixture = await _Fixture.create(
      clients: _EgateClients(EmapClient(campus.session)),
    );
    await tester.pumpWidget(fixture.host(HomeWidgetId.campusJobs));
    final update = find.byKey(const ValueKey('home.widget-refresh-campus_jobs'));

    await tester.tap(update);
    await tester.pumpAndSettle();
    expect(find.text('程序设计助教'), findsOneWidget);
    expect(find.text('图书馆助理'), findsOneWidget);
    expect(find.text('信息学院'), findsOneWidget);
    expect(find.text('在招 1 项'), findsNWidgets(2));

    assistantName = '数据库助教';
    failWorkStudy = true;
    await tester.tap(update);
    await tester.pumpAndSettle();
    expect(find.text('数据库助教'), findsOneWidget);
    expect(find.text('图书馆助理'), findsOneWidget);
    expect(find.text('上次查询 1 项'), findsOneWidget);

    await tester.tap(find.text('数据库助教'));
    await tester.pumpAndSettle();
    final panels = tester.widget<CampusJobPanels>(find.byType(CampusJobPanels));
    expect(panels.initialProgram, CampusJobProgram.teachingAssistant);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an in-flight jobs refresh survives temporarily leaving Home', (tester) async {
    final started = Completer<void>();
    final release = Completer<void>();
    final campus = CampusFixture('https://egate.shanghaitech.edu.cn', (request) async {
      if (request.uri.path.contains('/getAppConfig/')) return respond({});
      final assistant = request.uri.path.contains('/zjglapp_shanghaitech/');
      if (assistant) {
        started.complete();
        await release.future;
      }
      return respond({
        'code': 0,
        'datas': {
          'ksqdgwcx': {
            'rows': [
              {
                'GWMC': assistant ? '程序设计助教' : '图书馆助理',
                'WID': 'job',
              },
            ],
            'totalSize': 1,
          },
        },
      });
    });
    final fixture = await _Fixture.create(
      clients: _EgateClients(EmapClient(campus.session)),
    );
    final coordinator = HomeRefreshCoordinator();
    addTearDown(coordinator.dispose);
    final home = fixture.host(HomeWidgetId.campusJobs, coordinator: coordinator);
    await tester.pumpWidget(home);
    final refresh = coordinator.refresh([HomeWidgetId.campusJobs]);
    await tester.pump();
    for (var tick = 0; tick < 10 && !started.isCompleted; tick++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(started.isCompleted, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    release.complete();
    for (var tick = 0;
        tick < 10 && coordinator.statusOf(HomeWidgetId.campusJobs) == HomeRefreshStatus.loading;
        tick++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(coordinator.statusOf(HomeWidgetId.campusJobs), HomeRefreshStatus.succeeded);
    await refresh;
    await tester.pumpWidget(home);
    await tester.pumpAndSettle();
    expect(find.text('程序设计助教'), findsOneWidget);
    expect(find.text('图书馆助理'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('allowance is on demand, sized, and clears across a rebind', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = await _Fixture.create();
    final coordinator = HomeRefreshCoordinator();
    addTearDown(coordinator.dispose);
    final size = ValueNotifier(HomeWidgetSize.small);
    addTearDown(size.dispose);
    await tester.pumpWidget(
      fixture.host(
        HomeWidgetId.campusStudentAllowance,
        coordinator: coordinator,
        size: size,
      ),
    );
    await coordinator.refresh([HomeWidgetId.campusStudentAllowance]);
    await tester.pumpAndSettle();
    expect(fixture.finance.requests, isEmpty);
    await tester.tap(find.text('查询近三个月津贴'));
    await tester.pumpAndSettle();
    expect(find.text('¥1,429.25'), findsOneWidget);
    expect(find.text('2026年2月'), findsNothing);

    size.value = HomeWidgetSize.large;
    await tester.pumpAndSettle();
    expect(find.text('2026年2月'), findsOneWidget);
    expect(find.text('¥1,239.25'), findsOneWidget);
    expect(find.text('2026年1月'), findsOneWidget);

    await fixture.accounts.applyIdsSyncBinding(
      IdsSyncBinding(
        credential: FakeIdsClient.key('20260002'),
        updatedAt: DateTime.utc(2027),
        deviceId: 'fixture',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('¥1,429.25'), findsNothing);
    expect(find.text('查询近三个月津贴'), findsOneWidget);
    expect(
      fixture.finance.requests.where(
        (request) => request.uri.path == StudentAllowanceFinanceFixture.queryPath,
      ),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _OfflineSchedule extends ScheduleService {
  _OfflineSchedule(super.storage, super.http, super.auth, super.tpAuth);

  @override
  void requestFetch({bool force = false}) {}
}

class _EgateClients implements CampusClients {
  _EgateClients(this.emap);

  @override
  final EmapClient emap;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Fixture {
  _Fixture({
    required this.storage,
    required this.auth,
    required this.accounts,
    required this.uni,
    required this.logger,
    required this.http,
    required this.finance,
    required this.allowance,
    required this.clients,
  });

  final StorageService storage;
  final AuthService auth;
  final ThirdPartyAuthService accounts;
  final UniAuthService uni;
  final DebugLogger logger;
  final LoggingHttpClient http;
  final StudentAllowanceFinanceFixture finance;
  final StudentAllowanceService allowance;
  final CampusClients? clients;

  static Future<_Fixture> create({CampusClients? clients}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final storage = StorageService(await SharedPreferences.getInstance());
    await storage.saveSession(
      UserSession(
        userId: 'fixture-primary',
        userName: 'Fixture',
        schoolName: 'School',
        createdAt: DateTime.utc(2026),
      ),
    );
    await storage.saveThirdPartyAccount(FakeIdsClient.account('20260001'));
    final logger = DebugLogger();
    final http = LoggingHttpClient(
      logger,
      inner: MockClient((_) async => throw StateError('Unexpected backend call')),
    );
    addTearDown(http.close);
    final uni = UniAuthService();
    final auth = AuthService(storage, http, uni);
    await auth.loadSession();
    final accounts = ThirdPartyAuthService(storage, http, idsClient: FakeIdsClient());
    await accounts.initialize();
    final finance = StudentAllowanceFinanceFixture();
    final allowance = StudentAllowanceService(
      auth,
      accounts,
      client: StudentAllowanceClient(http: finance.dio),
    );
    addTearDown(allowance.dispose);
    return _Fixture(
      storage: storage,
      auth: auth,
      accounts: accounts,
      uni: uni,
      logger: logger,
      http: http,
      finance: finance,
      allowance: allowance,
      clients: clients,
    );
  }

  Widget host(
    HomeWidgetId id, {
    HomeRefreshCoordinator? coordinator,
    ValueNotifier<HomeWidgetSize>? size,
  }) {
    final schedule = _OfflineSchedule(storage, http, auth, accounts);
    final assignments = AssignmentService(storage, http, auth, accounts, schedule);
    final oaGym = OaGymService(auth, storage, accounts);
    final egate = EgateAppService(auth, storage, accounts);
    final campusCard = CampusCardService();
    addTearDown(schedule.dispose);
    addTearDown(assignments.dispose);
    addTearDown(oaGym.dispose);
    addTearDown(egate.dispose);
    addTearDown(campusCard.dispose);
    final previews = Builder(
      builder: (context) => ListView(
        children: [
          if (size == null)
            buildCampusServiceHomeWidget(context, id)
          else
            ValueListenableBuilder(
              valueListenable: size,
              builder: (context, value, _) =>
                  buildCampusServiceHomeWidget(context, id, size: value),
            ),
        ],
      ),
    );
    return ServiceProvider(
      authService: auth,
      debugLogger: logger,
      storageService: storage,
      themeService: ThemeService(storage),
      scheduleService: schedule,
      assignmentService: assignments,
      thirdPartyAuthService: accounts,
      oaGymService: oaGym,
      egateAppService: egate,
      studentAllowanceService: allowance,
      uniAuthService: uni,
      syncService: SyncService(auth, accounts, storage),
      updateService: UpdateService(),
      campusCardService: campusCard,
      ecardBindService: EcardBindService(),
      campusClients: clients,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.4)),
          child: child!,
        ),
        home: Scaffold(
          body: coordinator == null
              ? previews
              : HomeRefreshScope(coordinator: coordinator, child: previews),
        ),
      ),
    );
  }
}
