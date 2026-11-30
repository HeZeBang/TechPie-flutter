import 'package:intl/intl.dart';

import 'models/bill_models.dart';
import 'models/merchant_alias_models.dart';
import 'money_fen.dart';

enum TransactionFilterKind {
  all('全部'),
  expense('消费'),
  income('入账');

  const TransactionFilterKind(this.label);
  final String label;
}

final class TransactionSummary {
  const TransactionSummary({
    required this.totalExpenseFen,
    required this.diningExpenseFen,
    required this.otherExpenseFen,
    required this.totalIncomeFen,
    required this.expenseCount,
    required this.incomeCount,
  });

  final int totalExpenseFen;
  final int diningExpenseFen;
  final int otherExpenseFen;
  final int totalIncomeFen;
  final int expenseCount;
  final int incomeCount;

  int get totalCount => expenseCount + incomeCount;

  double get diningRatio =>
      totalExpenseFen <= 0 ? 0.0 : (diningExpenseFen / totalExpenseFen).clamp(0.0, 1.0);
}

bool _isIncoming(TransactionRecord record) =>
    record.amount.value > 0 && record.kind != TransactionKind.consumption;

bool _isExpense(TransactionRecord record) =>
    record.kind == TransactionKind.consumption || record.amount.value < 0;

/// Filters and resolves merchant aliases/notes on [items] for display, summary
/// aggregation, and CSV export.
List<TransactionRecord> filterTransactions(
  List<TransactionRecord> items, {
  MerchantAliasConfig aliases = const MerchantAliasConfig.empty(),
  bool showAllRecords = false,
  String query = '',
  TransactionFilterKind filter = TransactionFilterKind.all,
}) {
  final needle = query.trim().toLowerCase();
  final out = <TransactionRecord>[];
  for (final raw in items) {
    if (!isTransactionVisible(raw, showAllRecords: showAllRecords)) continue;
    if (filter == TransactionFilterKind.expense && !_isExpense(raw)) continue;
    if (filter == TransactionFilterKind.income && !_isIncoming(raw)) continue;

    final resolved = aliases.apply(raw);
    if (needle.isNotEmpty) {
      final yuan = MoneyFen(raw.amount.value.abs()).toYuanFixed();
      final haystack = [
        resolved.displayMerchantName,
        raw.merchantName ?? '',
        raw.location ?? '',
        raw.title,
        yuan,
      ].join(' ').toLowerCase();
      if (!haystack.contains(needle)) continue;
    }
    out.add(resolved);
  }
  return out;
}

TransactionSummary summarizeTransactions(Iterable<TransactionRecord> items) {
  var totalExpenseFen = 0;
  var diningExpenseFen = 0;
  var otherExpenseFen = 0;
  var totalIncomeFen = 0;
  var expenseCount = 0;
  var incomeCount = 0;

  for (final record in items) {
    final fen = record.amount.value.abs();
    if (_isIncoming(record)) {
      totalIncomeFen += fen;
      incomeCount++;
    } else if (_isExpense(record)) {
      totalExpenseFen += fen;
      expenseCount++;
      if (record.isDining) {
        diningExpenseFen += fen;
      } else {
        otherExpenseFen += fen;
      }
    }
  }

  return TransactionSummary(
    totalExpenseFen: totalExpenseFen,
    diningExpenseFen: diningExpenseFen,
    otherExpenseFen: otherExpenseFen,
    totalIncomeFen: totalIncomeFen,
    expenseCount: expenseCount,
    incomeCount: incomeCount,
  );
}

/// Formats [items] into an UTF-8 BOM CSV string safe for Excel/Numbers.
String formatTransactionsCsv(Iterable<TransactionRecord> items) {
  final sorted = items.toList()
    ..sort((a, b) {
      if (a.hasValidDate != b.hasValidDate) return a.hasValidDate ? -1 : 1;
      final cmp = b.occurredAt.compareTo(a.occurredAt);
      return cmp != 0 ? cmp : a.id.compareTo(b.id);
    });

  final dateFmt = DateFormat('yyyy-MM-dd HH:mm:ss');
  final buf = StringBuffer('\uFEFF')
    ..writeln('交易时间,类型,商户名称,原始商户,金额(元),卡内余额(元),分类');

  for (final record in sorted) {
    final time = record.hasValidDate
        ? dateFmt.format(record.occurredAt.toLocal())
        : (record.rawDateText ?? '未知');
    final incoming = _isIncoming(record);
    final kindLabel = switch (record.kind) {
      TransactionKind.consumption => '消费',
      TransactionKind.recharge => '充值',
      TransactionKind.creditReplenishment => '领款/圈存',
      TransactionKind.subsidy => '补助',
      TransactionKind.transfer => '转账',
      TransactionKind.refund => '退款',
      TransactionKind.adjustment => '调账',
    };
    final amountYuan = MoneyFen(record.amount.value.abs()).toYuanFixed();
    final signedAmount = record.amount.value == 0
        ? '0.00'
        : '${incoming ? '+' : '-'}$amountYuan';
    final balanceYuan = record.balance?.toYuanFixed() ?? '';
    final category = switch ((incoming, _isExpense(record), record.isDining)) {
      (true, _, _) => '入账',
      (_, true, true) => '餐饮消费',
      (_, true, false) => '其他消费',
      _ => '账户操作',
    };

    buf.writeln(
      [
        _csvCell(time),
        _csvCell(kindLabel),
        _csvCell(record.displayMerchantName),
        _csvCell(record.merchantName ?? record.title),
        signedAmount,
        balanceYuan,
        _csvCell(category),
      ].join(','),
    );
  }
  return buf.toString();
}

String _csvCell(String raw) {
  var text = raw.replaceAll('\r\n', ' ').replaceAll('\n', ' ').trim();
  if (text.isNotEmpty && const {'=', '+', '-', '@'}.contains(text[0])) {
    text = "'$text";
  }
  if (text.contains(',') || text.contains('"')) {
    return '"${text.replaceAll('"', '""')}"';
  }
  return text;
}
