import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/features/campus_card/domain/bill_analytics.dart';
import 'package:techpie/features/campus_card/domain/models/bill_models.dart';
import 'package:techpie/features/campus_card/domain/models/merchant_alias_models.dart';
import 'package:techpie/features/campus_card/domain/money_fen.dart';
import 'package:techpie/features/campus_card/presentation/theme/theme.dart';
import 'package:techpie/features/campus_card/presentation/widgets/apple_wallet_components.dart';

void main() {
  test('a zero-yuan spending-limit edit does not count as spending', () {
    final edit = TransactionRecord(
      id: 'ACTION-1',
      occurredAt: DateTime(2026, 9, 2, 22, 32, 54),
      title: '持卡人修改消费限额',
      amount: MoneyFen.zero,
      kind: TransactionKind.adjustment,
    );
    expect(summarizeTransactions([edit]).expenseCount, 0);
    expect(filterTransactions([edit], filter: TransactionFilterKind.expense), isEmpty);
    expect(formatTransactionsCsv([edit]), contains('账户操作'));
    expect(formatTransactionsCsv([edit]), isNot(contains('其他消费')));
  });

  testWidgets('a merchant note resolved during filtering remains visible in the list',
      (tester) async {
    final transaction = TransactionRecord(
      id: 'TX-001',
      occurredAt: DateTime(2026, 9, 2),
      title: '消费',
      amount: const MoneyFen(-100),
      kind: TransactionKind.consumption,
      merchantId: 'SYNTHETIC',
      merchantName: '原始商户',
    );
    final aliases = const MerchantAliasConfig.empty().withLocalNotes({
      merchantIdentityKey('SYNTHETIC', null): '自定义备注',
    });
    final filtered = filterTransactions([transaction], aliases: aliases, query: '自定义备注');
    expect(filtered.single.displayMerchantName, '自定义备注');
    await tester.pumpWidget(
      MaterialApp(
        theme: GeekPayTheme.inherit(ThemeData.light()),
        home: Scaffold(
          body: CustomScrollView(
            slivers: [TransactionList(items: filtered, showAllRecords: true)],
          ),
        ),
      ),
    );
    expect(find.text('自定义备注'), findsOneWidget);
  });
}
