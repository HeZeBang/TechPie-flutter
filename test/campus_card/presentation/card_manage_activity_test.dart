import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/features/campus_card/app/app_providers.dart';
import 'package:techpie/features/campus_card/app/app_runtime.dart';
import 'package:techpie/features/campus_card/app/demo_runtime_factory.dart';
import 'package:techpie/features/campus_card/data/repositories/ecard_transaction_history_repository.dart';
import 'package:techpie/features/campus_card/domain/bill_analytics.dart';
import 'package:techpie/features/campus_card/presentation/screens/card_manage_screen.dart';
import 'package:techpie/features/campus_card/presentation/theme/theme.dart';

import '../support/fake_ecard_transport.dart';

Future<(FakeEcardTransport, AppRuntime)> historyFixture() async {
  SharedPreferences.setMockInitialValues({});
  final fake = FakeEcardTransport();
  for (final (index, merchant) in [(0, '商户甲'), (1, '商户乙')]) {
    fake.enqueue('GET', '/selftrade/queryCardSelfTradeList', {
      'success': true,
      'resultData': {
        'currentPage': index,
        'totalpage': 2,
        'rows': [
          {
            'id': 'TX-$index',
            'txdate': '2026-11-${20 - index} 08:30:00',
            'txname': '消费',
            'txamt': '-100',
            'mername': merchant,
          },
        ],
      },
    });
  }
  final demo = await buildDemoRuntime();
  addTearDown(demo.dispose);
  final runtime = AppRuntime(
    environment: demo.environment,
    capabilities: demo.capabilities,
    auth: demo.auth,
    cards: demo.cards,
    paymentCodes: demo.paymentCodes,
    scanPayments: demo.scanPayments,
    transactions: EcardTransactionHistoryRepository(
      fake,
      subjectReader: () async => 'synthetic',
    ),
    securitySettings: demo.securitySettings,
    offlinePayments: demo.offlinePayments,
    brightness: demo.brightness,
    connectivity: demo.connectivity,
    lifecycle: demo.lifecycle,
    feedback: demo.feedback,
  );
  return (fake, runtime);
}

Future<FakeEcardTransport> openActivity(WidgetTester tester) async {
  final (fake, runtime) = await historyFixture();
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appRuntimeProvider.overrideWithValue(runtime)],
      child: MaterialApp(
        theme: GeekPayTheme.inherit(ThemeData.light(useMaterial3: true)),
        home: const CardManageScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('使用明细'));
  await tester.pumpAndSettle();
  expect(fake.requests, hasLength(1));
  return fake;
}

void main() {
  testWidgets('a search continues when the only match is on history page two', (tester) async {
    final fake = await openActivity(tester);
    await tester.enterText(find.byKey(const Key('ecard-tx-search')), '商户乙');
    await tester.pumpAndSettle();
    expect(fake.requests.map((r) => r.data['pageNumber']), [0, 1]);
    expect(find.text('没有匹配的交易记录'), findsNothing);
    expect(
      find.byWidgetPredicate((widget) => widget is Text && widget.data == '商户乙'),
      findsOneWidget,
    );
  });

  test('CSV export loads pages the list has not loaded', () async {
    final (fake, runtime) = await historyFixture();
    final container = ProviderContainer(
      overrides: [appRuntimeProvider.overrideWithValue(runtime)],
    );
    addTearDown(container.dispose);
    final feed = transactionFeedProvider((begin: null, end: null));
    await container.read(feed.future);
    expect(fake.requests, hasLength(1));

    final page = await container.read(feed.notifier).loadAll();
    final csv = formatTransactionsCsv(page.items);
    expect(fake.requests.map((r) => r.data['pageNumber']), [0, 1]);
    expect(csv, contains('商户甲'));
    expect(csv, contains('商户乙'));
  });
}
