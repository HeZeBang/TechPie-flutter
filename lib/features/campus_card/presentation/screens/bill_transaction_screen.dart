import 'dart:async';

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/utils/platform.dart';

import '../../app/app_providers.dart';
import '../../domain/models/bill_models.dart';
import '../../domain/models/merchant_alias_models.dart';
import '../app/navigation.dart';
import '../icons/platform_icons.dart';
import '../theme/colors.dart';
import '../widgets/apple_wallet_components.dart';
import '../widgets/gp_state.dart';
import 'merchant_contribution_screen.dart';

final class BillTransactionScreen extends ConsumerWidget {
  const BillTransactionScreen({super.key, required this.transactionId});

  final String transactionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(transactionDetailProvider(transactionId));
    return Scaffold(
      body: AppleWalletPage(
        child: ApplePinnedHeaderLayout(
          leading: CampusCardHeaderAction(
            id: 'back',
            sfSymbol: 'chevron.left',
            icon: GpPlatformIcons.back(context),
            label: '返回',
            onPressed: () => popCampusCard(context),
          ),
          title: '交易详情',
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  ApplePinnedHeaderLayout.contentTop(context),
                  20,
                  ApplePinnedHeaderLayout.contentBottom(context, 52),
                ),
                sliver: SliverList.list(
                  children: [
                    switch (detail) {
                      AsyncError(:final error) => GpStateView.error(error),
                      AsyncValue(valueOrNull: final value?) =>
                        _Detail(record: value),
                      _ => const _BillTransactionSkeleton(),
                    },
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _BillTransactionSkeleton extends StatelessWidget {
  const _BillTransactionSkeleton();

  static const List<(double, double)> _rows = [
    (0.36, 118),
    (0.28, 92),
    (0.30, 68),
    (0.28, 56),
    (0.34, 132),
    (0.22, 64),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.gpColors;
    return TpSkeletonScope(
      child: Column(
        children: [
          const TpAvatarSkeleton(size: 72),
          const SizedBox(height: 18),
          const TpSkeletonText(
            fontSize: 48,
            lineHeight: 1.15,
            width: 168,
            alignment: Alignment.center,
          ),
          const SizedBox(height: 8),
          const TpSkeletonText(
            fontSize: 17,
            width: 148,
            alignment: Alignment.center,
          ),
          const TpSkeletonText(
            fontSize: 14,
            width: 136,
            alignment: Alignment.center,
          ),
          const SizedBox(height: 32),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              children: [
                for (var i = 0; i < _rows.length; i++)
                  TpCellSkeleton.copyable(
                    titleWidthFactor: _rows[i].$1,
                    valueWidth: _rows[i].$2,
                    showDivider: i < _rows.length - 1,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

final class _Detail extends ConsumerWidget {
  const _Detail({required this.record});

  final TransactionRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final officialAliases = ref.watch(merchantAliasConfigProvider);
    final effectiveAliases = ref.watch(effectiveMerchantAliasConfigProvider);
    final display = effectiveAliases.apply(record);
    final officialMatch =
        officialAliases.resolve(record.merchantId, record.posCode);
    final customNote =
        effectiveAliases.localNoteFor(record.merchantId, record.posCode);
    final amount = formatTransactionAmount(display);
    final date = record.hasValidDate
        ? DateFormat('yyyy-MM-dd HH:mm:ss').format(record.occurredAt.toLocal())
        : '时间未知';
    final extraDetails = record.details.entries.where(
      (entry) =>
          !_canonicalTransactionFields.contains(entry.key.toLowerCase()) &&
          !(record.merchantId != null &&
              _merchantFields.contains(entry.key.toLowerCase())) &&
          !(record.posCode != null &&
              _posFields.contains(entry.key.toLowerCase())),
    );
    return Column(
      children: [
        Icon(
          transactionIcon(context, display),
          size: 72,
          color: context.gpColors.action,
        ),
        const SizedBox(height: 18),
        Text(
          amount,
          style: TextStyle(
            color: context.gpColors.textPrimary,
            fontSize: 48,
            fontWeight: FontWeight.w500,
            letterSpacing: 0,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          display.displayMerchantName,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.gpColors.textSecondary, fontSize: 17),
        ),
        Text(
          date,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.gpColors.textSecondary, fontSize: 14),
        ),
        const SizedBox(height: 32),
        AppleSection(
          children: [
            AppleListRow(
              label: '原始商户名称',
              value: record.merchantName ?? record.title,
              valueMaxLines: null,
            ),
            if (customNote != null && officialMatch != null)
              AppleListRow(
                label: '收录商户名称',
                value: officialMatch.alias,
                valueMaxLines: null,
              ),
            if (record.merchantId != null)
              AppleListRow(
                key: const Key('local-merchant-note-row'),
                label: '本地商户备注',
                value: customNote ?? '未设置',
                valueMaxLines: null,
                onTap: () => unawaited(
                  _editLocalMerchantNote(
                    context,
                    ref,
                    merchantId: record.merchantId!,
                    posCode: record.posCode,
                    initialNote: customNote,
                    placeholder: officialMatch?.alias ??
                        record.merchantName ??
                        record.title,
                  ),
                ),
              ),
            if (record.merchantId != null)
              AppleListRow(
                label: '商户号',
                value: record.merchantId,
                valueMaxLines: null,
              ),
            if (record.posCode != null)
              AppleListRow(
                label: 'POS 代码',
                value: record.posCode,
                valueMaxLines: null,
              ),
            AppleListRow(
              label: '交易类型',
              value: record.title,
            ),
            AppleListRow(
              label: '交易流水号',
              value: record.id,
              valueMaxLines: null,
            ),
            if (record.location != null)
              AppleListRow(
                label: '所属单位',
                value: record.location,
              ),
            if (record.balance != null)
              AppleListRow(
                label: '余额',
                value: formatMoneyFen(record.balance!.value),
              ),
            for (final entry in extraDetails)
              AppleListRow(
                label: _detailLabel(context, entry.key),
                value: entry.value,
                valueMaxLines: null,
              ),
          ],
        ),
        if (record.kind == TransactionKind.consumption &&
            record.merchantId != null)
          _MerchantActions(
            key: ValueKey(record.id),
            record: record,
            aliases: officialAliases,
          ),
      ],
    );
  }

  String _detailLabel(BuildContext context, String key) {
    final label = switch (key.toLowerCase()) {
      'merchantno' || 'merno' || 'merchantid' => '商户号',
      'poscode' => 'POS 代码',
      'terminal' || 'terminalno' => '终端',
      'room' => '场所',
      'location' || 'address' || 'tradestation' => '交易地点',
      'channel' => '交易渠道',
      _ => null,
    };
    return label ?? '附加信息 ($key)';
  }
}

final class _MerchantActions extends ConsumerStatefulWidget {
  const _MerchantActions({
    super.key,
    required this.record,
    required this.aliases,
  });
  final TransactionRecord record;
  final MerchantAliasConfig aliases;

  @override
  ConsumerState<_MerchantActions> createState() => _MerchantActionsState();
}

final class _MerchantActionsState extends ConsumerState<_MerchantActions> {
  bool _invitation = false;

  bool get _unknown {
    final match =
        widget.aliases.resolve(widget.record.merchantId, widget.record.posCode);
    return match == null ||
        (widget.record.posCode != null && match.posCode == null);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_checkInvitation());
  }

  Future<void> _checkInvitation() async {
    final identity =
        merchantIdentityKey(widget.record.merchantId!, widget.record.posCode);
    final preferences = ref.read(merchantContributionPreferencesProvider);
    if (!_unknown ||
        await preferences.hasSeen(identity) ||
        !mounted ||
        !_unknown) {
      return;
    }
    setState(() => _invitation = true);
    await preferences.markSeen(identity);
  }

  void _open({required bool correction}) => unawaited(
        pushCampusCardPage<void>(
          context,
          builder: (_) => MerchantContributionScreen(
            merchantId: widget.record.merchantId!,
            posCode: widget.record.posCode,
            correction: correction,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final known = widget.aliases.containsMerchant(widget.record.merchantId!);
    final knownArea =
        widget.aliases.resolve(widget.record.merchantId, null) != null;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        children: [
          if (_invitation && _unknown)
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.record.posCode == null || !knownArea
                        ? '此商户尚未收录'
                        : '此收款终端尚未收录',
                  ),
                ),
                TpButton(
                  label: '跳过',
                  variant: TpButtonVariant.text,
                  size: TpButtonSize.small,
                  onPressed: () => setState(() => _invitation = false),
                ),
              ],
            ),
          if (_unknown)
            TpButton(
              label: '补充商户资料',
              icon: GpPlatformIcons.infoCircle(context),
              variant: TpButtonVariant.text,
              size: TpButtonSize.small,
              onPressed: () => _open(correction: false),
            ),
          if (known)
            TpButton(
              label: '纠正商户资料',
              icon: GpPlatformIcons.adjustment(context),
              variant: TpButtonVariant.text,
              size: TpButtonSize.small,
              onPressed: () => _open(correction: true),
            ),
        ],
      ),
    );
  }
}

const _merchantFields = {'merchantno', 'merno', 'merchantid'};
const _posFields = {'poscode', 'terminalno'};

Future<void> _editLocalMerchantNote(
  BuildContext context,
  WidgetRef ref, {
  required String merchantId,
  required String? posCode,
  required String? initialNote,
  required String placeholder,
}) async {
  Widget buildSheet(BuildContext sheetContext) =>
      ApplePinnedHeaderLayout.sheetInsets(
        sheetContext,
        _LocalMerchantNoteSheet(
          merchantId: merchantId,
          posCode: posCode,
          initialNote: initialNote,
          placeholder: placeholder,
        ),
      );
  final result = await (isIos()
      ? CNBottomSheet.show<String>(
          context: context,
          useRootNavigator: false,
          isScrollControlled: true,
          useSafeArea: true,
          builder: buildSheet,
        )
      : TpBottomSheet.show<String>(
          context: context,
          useRootNavigator: false,
          padding: EdgeInsets.zero,
          builder: buildSheet,
        ));
  if (result == null) return;
  await ref.read(localMerchantNotesProvider.notifier).setNote(
        merchantId: merchantId,
        posCode: posCode,
        note: result,
      );
}

final class _LocalMerchantNoteSheet extends StatefulWidget {
  const _LocalMerchantNoteSheet({
    required this.merchantId,
    required this.posCode,
    required this.initialNote,
    required this.placeholder,
  });

  final String merchantId;
  final String? posCode;
  final String? initialNote;
  final String placeholder;

  @override
  State<_LocalMerchantNoteSheet> createState() =>
      _LocalMerchantNoteSheetState();
}

final class _LocalMerchantNoteSheetState extends State<_LocalMerchantNoteSheet> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialNote ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final targetLabel = widget.posCode == null || widget.posCode!.trim().isEmpty
        ? '商户 ${widget.merchantId}'
        : '商户 ${widget.merchantId} · POS ${widget.posCode}';
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        10,
        20,
        (isIos() ? MediaQuery.viewInsetsOf(context).bottom : 0) + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '本地商户备注',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            '仅保存在本机（$targetLabel），优先显示于账单与消费提醒。',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: context.gpColors.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          TpTextField(
            key: const Key('local-merchant-note-input'),
            controller: _controller,
            autofocus: true,
            label: '自定义名称',
            hintText: '例如：${widget.placeholder}',
            inputFormatters: [
              LengthLimitingTextInputFormatter(
                LocalMerchantNotesController.maxNoteLength,
              ),
            ],
            onSubmitted: (value) => Navigator.pop(context, value.trim()),
          ),
          const SizedBox(height: 18),
          TpButton(
            key: const Key('local-merchant-note-save'),
            label: '保存备注',
            variant: TpButtonVariant.primary,
            size: TpButtonSize.large,
            expand: true,
            onPressed: () => Navigator.pop(context, _controller.text.trim()),
          ),
          if (widget.initialNote != null && widget.initialNote!.isNotEmpty) ...[
            const SizedBox(height: 8),
            TpButton(
              key: const Key('local-merchant-note-clear'),
              label: '清除本地备注',
              variant: TpButtonVariant.text,
              size: TpButtonSize.small,
              foregroundColor: context.gpColors.danger,
              onPressed: () => Navigator.pop(context, ''),
            ),
          ],
        ],
      ),
    );
  }
}

const _canonicalTransactionFields = <String>{
  'id',
  'journo',
  'serialno',
  'tradeno',
  'orderid',
  'txdate',
  'tradetime',
  'paytime',
  'txdatetime',
  'occurtime',
  'txname',
  'tradename',
  'summary',
  'mername',
  'merchantname',
  'merchant',
  'txamt',
  'amount',
  'tradeamt',
  'balance',
  'cardbal',
  'afterbalance',
  'txtype',
  'tradetype',
  'txcode',
  'type',
};
