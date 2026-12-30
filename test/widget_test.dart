import 'dart:async';
import 'dart:convert';

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage_ohos/flutter_secure_storage_ohos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show Response;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/components/tp_ripple.dart';
import 'package:techpie/features/campus_card/data/mock/in_memory_ports.dart';
import 'package:techpie/main.dart';
import 'package:techpie/models/feature.dart';
import 'package:techpie/pages/assignments_page.dart';
import 'package:techpie/pages/campus_feature_navigation.dart';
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
import 'package:techpie/services/usage_telemetry.dart';
import 'package:techpie/theme/tp_icons.dart';
import 'package:techpie/widgets/app_shell/app_shell.dart';
import 'package:techpie/widgets/app_shell/tg_bottom_nav_bar.dart';
import 'package:techpie/widgets/uni_auth_login.dart';

class _SignedInAuth extends AuthService {
  _SignedInAuth(super.storage, super.http, super.uniAuth);

  @override
  bool get isLoggedIn => true;
}

class _RestoreTestLogin extends UniAuthService {
  @override
  Future<SsoTokens> login(BuildContext context) async => const SsoTokens(accessToken: 'test-token');
}

class _RestoreTestSync extends SyncService {
  _RestoreTestSync(super.auth, super.tpAuth, super.storage);

  String? restoredPassword;
  int? restoredSession;

  @override
  Future<bool> probeRemoteBackup() async => true;

  @override
  Future<SyncOutcome> restoreWithMasterPassword(String password, {int? expectedSession}) async {
    restoredPassword = password;
    restoredSession = expectedSession;
    return const SyncOutcome(ok: true, message: '已恢复云端备份');
  }
}

void main() {
  testWidgets('login restores the cloud backup with the autofilled master password', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({'privacy_accepted_v1': true});
    FlutterSecureStorage.setMockInitialValues({});
    final storage = StorageService(await SharedPreferences.getInstance());
    final logger = DebugLogger();
    final http = LoggingHttpClient(
      logger,
      inner: MockClient((request) async {
        if (request.url.path != '/api/auth/geekpie') return Response('', 404);
        return Response('{"success":true,"userId":"test-user","userName":"Test User"}', 200);
      }),
    );
    addTearDown(http.close);
    final login = _RestoreTestLogin();
    final auth = AuthService(storage, http, login);
    final thirdParty = ThirdPartyAuthService(storage, http);
    final sync = _RestoreTestSync(auth, thirdParty, storage);
    final schedule = ScheduleService(storage, http, auth, thirdParty);
    await tester.pumpWidget(
      TechPieApp(
        authService: auth,
        debugLogger: logger,
        storageService: storage,
        themeService: ThemeService(storage),
        scheduleService: schedule,
        assignmentService: AssignmentService(storage, http, auth, thirdParty, schedule),
        thirdPartyAuthService: thirdParty,
        oaGymService: OaGymService(auth, storage, thirdParty),
        egateAppService: EgateAppService(auth, storage, thirdParty),
        uniAuthService: login,
        syncService: sync,
        updateService: UpdateService(),
        campusCardService: CampusCardService(),
        ecardBindService: EcardBindService(),
      ),
    );

    await startUniAuthLogin(tester.element(find.byType(AppShell)));
    await tester.pumpAndSettle();
    expect(find.text('发现云端备份'), findsOneWidget);
    expect(sync.restoredPassword, isNull);

    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    const password = 'test-master-password';
    final input = tester.state<EditableTextState>(find.byType(EditableText));
    expect(input.textInputConfiguration.autofillConfiguration.autofillHints, [AutofillHints.password]);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.textInput.name,
      const JSONMethodCodec().encodeMethodCall(
        MethodCall('TextInputClient.updateEditingStateWithTag', [
          -1,
          {
            input.autofillId: const TextEditingValue(text: password).toJSON(),
          },
        ]),
      ),
      null,
    );
    await tester.pumpAndSettle();
    expect(input.widget.controller.text, password);

    final confirm = find.ancestor(
      of: find.text('合并绑定并恢复'),
      matching: find.byType(TpRipple),
    );
    expect(tester.widget<TpRipple>(confirm).onTap, isNotNull);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text('输入主密码恢复'), findsNothing);
    expect(sync.restoredPassword, password);
    expect(sync.restoredSession, auth.sessionGeneration);
    expect(find.text('已恢复云端备份'), findsOneWidget);
  });

  testWidgets('iOS-style destination switching lazily preserves visited pages',
      (
    WidgetTester tester,
  ) async {
    var selectedIndex = 0;
    late StateSetter setHostState;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return AppDestinationSwitcher(
              pages: const [
                _StatefulDestination(label: 'First'),
                _StatefulDestination(label: 'Second'),
              ],
              selectedIndex: selectedIndex,
              previousSelectedIndex: 0,
              preserveVisitedPages: true,
              animationsEnabled: true,
            );
          },
        ),
      ),
    );

    expect(find.text('First: 0'), findsOneWidget);
    expect(find.text('Second: 0'), findsNothing);
    await tester.tap(find.text('First: 0'));
    await tester.pump();

    setHostState(() => selectedIndex = 1);
    await tester.pump();
    expect(find.text('First: 1'), findsNothing);
    expect(find.text('Second: 0'), findsOneWidget);

    setHostState(() => selectedIndex = 0);
    await tester.pump();
    expect(find.text('First: 1'), findsOneWidget);
    expect(find.text('Second: 0'), findsNothing);
  });

  for (final optIn in [false, true]) {
    testWidgets('desktop opens after privacy consent with usage statistics set to $optIn', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({if (optIn) 'privacy_accepted_v1': true});
      final prefs = await SharedPreferences.getInstance();
      final opened = <String>[];
      final withdrawals = <String>[];
      final metrics = UsageTelemetry(
        prefs,
        endpoint: Uri.parse('http://localhost/api/telemetry'),
        version: '1.1.0',
        platform: 'linux',
        existingInstall: optIn,
        clientFactory: () => MockClient((request) async {
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          if (payload['withdraw'] == true) {
            withdrawals.add(payload['installation'] as String);
            return Response('', 204);
          }
          final events = payload['events'] as List<dynamic>;
          opened.addAll(events.where((e) => e['kind'] == 'feature_open').map((e) => e['feature'] as String));
          return Response('', 204);
        }),
      );
      final storage = StorageService(prefs);
      final logger = DebugLogger();
      final http = LoggingHttpClient(logger);
      final uniAuth = UniAuthService();
      final auth = _SignedInAuth(storage, http, uniAuth);
      final theme = ThemeService(storage);
      final tpAuth = ThirdPartyAuthService(storage, http);
      final schedule = ScheduleService(storage, http, auth, tpAuth);
      final assignments =
          AssignmentService(storage, http, auth, tpAuth, schedule);
      final oaGym = OaGymService(auth, storage, tpAuth);
      final egateApp = EgateAppService(auth, storage, tpAuth);
      final sync = SyncService(auth, tpAuth, storage);

      await tester.pumpWidget(
        TechPieApp(
          telemetry: metrics,
          authService: auth,
          debugLogger: logger,
          storageService: storage,
          themeService: theme,
          scheduleService: schedule,
          assignmentService: assignments,
          thirdPartyAuthService: tpAuth,
          oaGymService: oaGym,
          egateAppService: egateApp,
          uniAuthService: uniAuth,
          syncService: sync,
          updateService: UpdateService(),
          campusCardService: CampusCardService(),
          ecardBindService: EcardBindService(),
        ),
      );

      if (!optIn) {
        await tester.tap(find.text('同意并继续'));
        await tester.pumpAndSettle();
      }
      expect(metrics.enabled, isFalse);
      expect(find.text('用户体验计划'), findsOneWidget);
      expect(find.byType(AppShell), findsNothing);
      await tester.tapAt(const Offset(3, 3));
      await tester.pump();
      expect(metrics.hasDecision, isFalse);
      await tester.tap(find.text(optIn ? '加入计划' : '暂不参与'));
      await tester.pumpAndSettle();
      expect(metrics.enabled, optIn);
      expect(storage.privacyAccepted, isTrue);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.text('首页'), findsWidgets);
      expect(find.text('课表'), findsWidgets);
      expect(find.text('Deadlines'), findsWidgets);
      expect(
        find.byKey(const ValueKey('desktop.sidebar-account')),
        findsOneWidget,
      );
      if (optIn) {
        await tester.tap(find.byKey(const ValueKey('desktop.sidebar-account')));
        await tester.pumpAndSettle();
        final plan = find.byKey(const ValueKey('settings.usage-statistics'));
        await tester.scrollUntilVisible(plan, 240, scrollable: find.byType(Scrollable).last);
        final review = find.text('查看用户体验计划说明');
        await tester.scrollUntilVisible(
          review,
          240,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.ensureVisible(review);
        await tester.pumpAndSettle();
        await tester.tap(review);
        await tester.pumpAndSettle();
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        expect(metrics.enabled, isTrue);
        await tester.ensureVisible(plan);
        await tester.tap(plan);
        await tester.pumpAndSettle();
        expect(metrics.enabled, isFalse);
        await tester.tap(plan);
        await tester.pumpAndSettle();
        await tester.tap(find.text('加入计划'));
        await tester.pumpAndSettle();
        expect(metrics.enabled, isTrue);
        await tester.tap(find.text('首页').first);
        await tester.pumpAndSettle();
      }
      final feature = featureEntries.firstWhere((entry) => entry.id == 'student_allowance');
      unawaited(
        openCampusFeature(tester.element(find.byType(AppShell)), feature),
      );
      await tester.pumpAndSettle();
      await metrics.flush();
      expect(opened.where((id) => id == feature.id), hasLength(optIn ? 1 : 0));
      expect(withdrawals, hasLength(optIn ? 1 : 0));
      await tester.pumpWidget(const SizedBox());
      metrics.dispose();
    });
  }

  testWidgets('deadline widget cold and repeated warm routes reuse the page',
      (tester) async {
    appShellPendingDeadlines.value = true;
    addTearDown(() => appShellPendingDeadlines.value = false);
    SharedPreferences.setMockInitialValues({
      // These tests are about the shell, not the first-launch consent.
      'privacy_accepted_v1': true,
    });
    final storage = StorageService(await SharedPreferences.getInstance());
    final logger = DebugLogger();
    final http = LoggingHttpClient(logger);
    final uniAuth = UniAuthService();
    final auth = AuthService(storage, http, uniAuth);
    final tpAuth = ThirdPartyAuthService(storage, http);
    final schedule = ScheduleService(storage, http, auth, tpAuth);
    final assignments = AssignmentService(storage, http, auth, tpAuth, schedule);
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
        campusCardService: CampusCardService(),
        ecardBindService: EcardBindService(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AssignmentsPage), findsOneWidget);
    expect(appShellPendingDeadlines.value, isFalse);
    final original = tester.element(find.byType(AssignmentsPage));
    for (var i = 0; i < 2; i++) {
      appShellPendingDeadlines.value = true;
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(AssignmentsPage)), same(original));
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      // A widget tap must also unwind the preserved stack of an inactive tab.
      unawaited(
        Navigator.of(original).push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Deadline detail')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Deadline detail'), findsOneWidget);
      tester.widget<CNTabBar>(find.byType(CNTabBar)).onTap(0);
    } else {
      await tester.tap(find.text('首页').first);
    }
    await tester.pumpAndSettle();
    expect(find.byType(AssignmentsPage), findsNothing);
    appShellPendingDeadlines.value = true;
    await tester.pumpAndSettle();
    expect(find.byType(AssignmentsPage), findsOneWidget);
    expect(appShellPendingDeadlines.value, isFalse);
    expect(find.text('Deadline detail'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),);

  testWidgets('Navigation switches pages', (WidgetTester tester) async {
    const bindingChannel = MethodChannel('techpie/ecard_bind');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(bindingChannel, (call) async => 'unsupported');
    addTearDown(() => messenger.setMockMethodCallHandler(bindingChannel, null));
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      // These tests are about the shell, not the first-launch consent.
      'privacy_accepted_v1': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    final logger = DebugLogger();
    final http = LoggingHttpClient(logger);
    final uniAuth = UniAuthService();
    final auth = AuthService(storage, http, uniAuth);
    final tpAuth = ThirdPartyAuthService(storage, http);
    final schedule = ScheduleService(storage, http, auth, tpAuth);
    final assignments =
        AssignmentService(storage, http, auth, tpAuth, schedule);
    final oaGym = OaGymService(auth, storage, tpAuth);
    final egateApp = EgateAppService(auth, storage, tpAuth);
    final sync = SyncService(auth, tpAuth, storage);

    await tester.pumpWidget(
      TechPieApp(
        authService: auth,
        debugLogger: logger,
        storageService: storage,
        themeService: ThemeService(storage),
        scheduleService: schedule,
        assignmentService: assignments,
        thirdPartyAuthService: tpAuth,
        oaGymService: oaGym,
        egateAppService: egateApp,
        uniAuthService: uniAuth,
        syncService: sync,
        updateService: UpdateService(),
        campusCardService: CampusCardService.withStore(InMemorySecureCredentialStore()),
        ecardBindService: EcardBindService(),
      ),
    );

    expect(find.byType(TgBottomNavBar), findsOneWidget);
    // Starts on Home
    expect(find.byKey(const ValueKey('home.greeting-header')), findsOneWidget);
    expect(find.byKey(const ValueKey('home.campus-card-strip')), findsOneWidget);
    expect(find.text('校园卡'), findsWidgets);
    expect(find.text('消费码'), findsNothing);

    // Tap Schedule
    await tester.tap(find.text('课表').first);
    await tester.pumpAndSettle();
    // Not logged in, so shows login prompt
    expect(find.byIcon(TpIcons.schedule), findsWidgets);
    expect(find.text('登录以查看课表'), findsOneWidget);

    // Tap Deadlines (compact bottom bar falls back to "DDL" when narrow while keeping "Deadlines" semantics)
    await tester.tap(find.bySemanticsLabel('Deadlines').first);
    await tester.pumpAndSettle();
    expect(find.text('连接课程平台以获取Deadlines'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);

    // Tap Settings (我的)
    await tester.tap(find.text('我的').first);
    await tester.pumpAndSettle();
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('支持与关于'), findsOneWidget);
    expect(find.text('OPENID'), findsNothing);
    expect(find.text('第三方账号'), findsOneWidget);
    await tester.tap(find.text('第三方账号'));
    await tester.pumpAndSettle();
    expect(find.text('eCard'), findsOneWidget);
    expect(find.byIcon(TpIcons.wallet), findsOneWidget);
    await tester.tap(find.text('eCard'));
    await tester.pumpAndSettle();
    expect(find.text('eCard'), findsWidgets);
    expect(find.text('Open Cloud sync'), findsOneWidget);
    expect(find.textContaining('OPENID'), findsNothing);
  });
}

class _StatefulDestination extends StatefulWidget {
  const _StatefulDestination({required this.label});

  final String label;

  @override
  State<_StatefulDestination> createState() => _StatefulDestinationState();
}

class _StatefulDestinationState extends State<_StatefulDestination> {
  var _count = 0;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: () => setState(() => _count++),
      child: Text('${widget.label}: $_count'),
    );
  }
}
