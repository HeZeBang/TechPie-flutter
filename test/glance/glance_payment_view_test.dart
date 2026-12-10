import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/features/campus_card/app/app_providers.dart';
import 'package:techpie/features/campus_card/app/app_runtime.dart';
import 'package:techpie/features/campus_card/app/demo_runtime_factory.dart';
import 'package:techpie/features/campus_card/data/mock/demo_scenarios.dart';
import 'package:techpie/features/campus_card/domain/models/auth_models.dart';
import 'package:techpie/features/glance/presentation/glance_payment_view.dart';

Future<void> _pumpView(
  WidgetTester tester,
  AppRuntime runtime, {
  bool hideBalance = false,
  ProviderContainer? parent,
}) async {
  final app = MaterialApp(
    theme: ThemeData(useMaterial3: true),
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 294,
          height: 420,
          child: GlancePaymentView(
            runtime: runtime,
            hideBalance: hideBalance,
          ),
        ),
      ),
    ),
  );
  await tester.pumpWidget(
    parent == null ? app : UncontrolledProviderScope(container: parent, child: app),
  );
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late AppRuntime runtime;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    runtime = await buildDemoRuntime();
  });

  tearDown(() async {
    await runtime.dispose();
  });

  testWidgets('signed-in glance shows an online QR', (tester) async {
    await runtime.auth.signIn(const DemoAuthCredential());
    await _pumpView(tester, runtime);

    expect(find.byKey(const Key('glance-payment-qr')), findsOneWidget);
    expect(find.text('在线付款码'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('glance payment uses its runtime inside the full app provider scope', (tester) async {
    final hostRuntime = await buildDemoRuntime();
    final parent = ProviderContainer(
      overrides: [appRuntimeProvider.overrideWithValue(hostRuntime)],
    );
    addTearDown(() async {
      parent.dispose();
      await hostRuntime.dispose();
    });
    final hostAuth = await parent.read(authControllerProvider.future);
    await runtime.auth.signIn(const DemoAuthCredential());

    await _pumpView(tester, runtime, parent: parent);

    expect(find.byKey(const Key('glance-payment-qr')), findsOneWidget);
    expect((await parent.read(authControllerProvider.future)).state, hostAuth.state);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('glance retries an initial online generation failure in place', (tester) async {
    final scenario = DemoScenarioController(DemoScenario.onlinePaymentFailure);
    final failingRuntime = await buildDemoRuntime(scenarioController: scenario);
    addTearDown(failingRuntime.dispose);
    await failingRuntime.auth.signIn(const DemoAuthCredential());
    await _pumpView(tester, failingRuntime);
    expect(find.text('付款码加载失败'), findsOneWidget);

    scenario.scenario = DemoScenario.standard;
    await tester.tap(find.widgetWithText(TextButton, '重试'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const Key('glance-payment-qr')), findsOneWidget);
    expect(scenario.paymentCodeGeneration, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('glance ignores a stale retry in the background and starts again on resume',
      (tester) async {
    final scenario = DemoScenarioController(DemoScenario.onlinePaymentFailure);
    final failingRuntime = await buildDemoRuntime(scenarioController: scenario);
    addTearDown(failingRuntime.dispose);
    await failingRuntime.auth.signIn(const DemoAuthCredential());
    await _pumpView(tester, failingRuntime);
    final retry = tester.widget<TextButton>(find.widgetWithText(TextButton, '重试')).onPressed!;

    scenario.scenario = DemoScenario.standard;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    retry();
    retry();
    await tester.pump(const Duration(milliseconds: 100));
    expect(scenario.paymentCodeGeneration, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('glance-payment-qr')), findsOneWidget);
    expect(scenario.paymentCodeGeneration, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('the balance preference hides the amount on the glance', (
    tester,
  ) async {
    await runtime.auth.signIn(const DemoAuthCredential());
    await _pumpView(tester, runtime, hideBalance: true);

    expect(find.byKey(const Key('glance-payment-qr')), findsOneWidget);
    expect(find.textContaining('¥'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('backgrounding pauses the glance countdown immediately', (
    tester,
  ) async {
    await runtime.auth.signIn(const DemoAuthCredential());
    await _pumpView(tester, runtime);

    final countdown = find.textContaining('秒后刷新');
    expect(countdown, findsOneWidget);
    final before = tester.widget<Text>(countdown).data;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));

    expect(tester.widget<Text>(countdown).data, before);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('replacing the runtime releases the previous glance controllers', (tester) async {
    await runtime.auth.signIn(const DemoAuthCredential());
    await _pumpView(tester, runtime);
    final old = ProviderScope.containerOf(
      tester.element(find.byKey(const Key('glance-payment-qr'))),
      listen: false,
    );
    final replacement = await buildDemoRuntime();
    try {
      await replacement.auth.signIn(const DemoAuthCredential());
      await _pumpView(tester, replacement);
      expect(find.byKey(const Key('glance-payment-qr')), findsOneWidget);
      expect(() => old.read(paymentCodeControllerProvider), throwsStateError);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    } finally {
      await replacement.dispose();
    }
  });

  testWidgets('signed-out glance asks the user to open the full app', (
    tester,
  ) async {
    await _pumpView(tester, runtime);

    expect(find.text('校园卡未登录'), findsOneWidget);
    expect(find.byKey(const Key('glance-payment-qr')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('rear-sized landscape card renders the QR without overflow', (
    tester,
  ) async {
    await runtime.auth.signIn(const DemoAuthCredential());
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              height: 150,
              child: GlancePaymentView(runtime: runtime),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byKey(const Key('glance-payment-qr')), findsOneWidget);
    expect(find.text('在线付款码'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
