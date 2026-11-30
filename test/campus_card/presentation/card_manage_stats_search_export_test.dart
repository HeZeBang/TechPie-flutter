import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/features/campus_card/app/app_providers.dart';
import 'package:techpie/features/campus_card/app/demo_runtime_factory.dart';
import 'package:techpie/features/campus_card/domain/bill_analytics.dart';
import 'package:techpie/features/campus_card/domain/models/bill_models.dart';
import 'package:techpie/features/campus_card/domain/models/merchant_alias_models.dart';
import 'package:techpie/features/campus_card/domain/money_fen.dart';
import 'package:techpie/features/campus_card/presentation/screens/card_manage_screen.dart';
import 'package:techpie/features/campus_card/presentation/theme/theme.dart';
import 'package:techpie/widgets/adaptive_feedback.dart';

void main() {
  test('bill_analytics summarizes dining/other expenses, filters, and formats CSV safely',
      () {
    final aliases = MerchantAliasConfig.decode(
      jsonEncode({
        'schemaVersion': 1,
        'version': 6,
        'updatedAt': '2026-11-30T00:00:00Z',
        'entries': [
          {
            'merchantId': '243000161',
            'posCode': '0202',
            'alias': '一食堂一楼 · 烧腊档口',
            'verifiedAt': '2026-11-30',
            'evidence': 'test',
            'enabled': true,
            'category': 'dining',
          },
        ],
      }),
    );
    final items = [
      TransactionRecord(
        id: 't1',
        occurredAt: DateTime(2026, 11, 20, 12, 10),
        title: '消费',
        amount: const MoneyFen(-1850),
        kind: TransactionKind.consumption,
        merchantId: '243000161',
        posCode: '0202',
        merchantName: '原始档口',
        balance: const MoneyFen(8150),
      ),
      TransactionRecord(
        id: 't2',
        occurredAt: DateTime(2026, 11, 20, 14, 0),
        title: '=危险公式商户',
        amount: const MoneyFen(-500),
        kind: TransactionKind.consumption,
        merchantName: '=SUM(A1:A2)',
        balance: const MoneyFen(7650),
      ),
      TransactionRecord(
        id: 't3',
        occurredAt: DateTime(2026, 11, 19, 9, 0),
        title: '支付宝圈存',
        amount: const MoneyFen(10000),
        kind: TransactionKind.recharge,
        balance: const MoneyFen(10000),
      ),
    ];

    final all = filterTransactions(items, aliases: aliases);
    expect(all, hasLength(3));

    final summary = summarizeTransactions(all);
    expect(summary.totalExpenseFen, 2350);
    expect(summary.diningExpenseFen, 1850);
    expect(summary.otherExpenseFen, 500);
    expect(summary.totalIncomeFen, 10000);
    expect(summary.expenseCount, 2);
    expect(summary.incomeCount, 1);

    final searched = filterTransactions(items, aliases: aliases, query: '烧腊');
    expect(searched.map((e) => e.id), ['t1']);

    final incomeOnly = filterTransactions(
      items,
      aliases: aliases,
      filter: TransactionFilterKind.income,
    );
    expect(incomeOnly.map((e) => e.id), ['t3']);

    final csv = formatTransactionsCsv(all);
    expect(csv.startsWith('\uFEFF交易时间,类型,商户名称,原始商户,金额(元),卡内余额(元),分类'), isTrue);
    expect(csv, contains('一食堂一楼 · 烧腊档口'));
    expect(csv, contains('-18.50'));
    expect(csv, contains('+100.00'));
    // Formula-leading characters are neutralized with a leading apostrophe.
    expect(csv, contains("'=SUM(A1:A2)"));
  });

  testWidgets('CardManageScreen renders recharge guide, summary card, search & filter chips',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final runtime = await buildDemoRuntime();
    addTearDown(runtime.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appRuntimeProvider.overrideWithValue(runtime)],
        child: MaterialApp(
          theme: GeekPayTheme.inherit(ThemeData.light(useMaterial3: true)),
          builder: (_, child) => AdaptiveFeedbackHost(
            key: adaptiveFeedbackHostKey,
            child: child!,
          ),
          home: const CardManageScreen(),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }

    // Open recharge guide sheet and copy card ID.
    await tester.ensureVisible(find.byKey(const Key('ecard-recharge-guide-row')));
    await tester.tap(find.byKey(const Key('ecard-recharge-guide-row')));
    await tester.pumpAndSettle();
    expect(find.text('校园卡充值指引'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ecard-copy-card-id')));
    await tester.pumpAndSettle();
    expect(copiedText, isNotNull);
    expect(copiedText, isNotEmpty);
    adaptiveFeedbackHostKey.currentState?.dismiss();
    Navigator.of(tester.element(find.text('校园卡充值指引'))).pop();
    await tester.pumpAndSettle();

    // Switch to activity tab and verify summary card, search & filter chips.
    await tester.tap(find.text('使用明细'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecard-tx-summary-card')), findsOneWidget);
    expect(find.byKey(const Key('ecard-tx-export-csv')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('ecard-tx-search')),
      '不存在的商户关键字XYZ',
    );
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的交易记录'), findsOneWidget);
    expect(find.byKey(const Key('ecard-tx-summary-card')), findsNothing);
  });
}
