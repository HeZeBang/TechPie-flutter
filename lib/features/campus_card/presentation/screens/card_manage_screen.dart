import 'dart:async';
import 'dart:convert';

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:techpie/services/campus/campus_file_share.dart';
import 'package:techpie/theme/tp_icons.dart';
import 'package:techpie/utils/platform.dart';
import 'package:techpie/widgets/adaptive_feedback.dart';
import 'package:techpie/widgets/adaptive_segmented_control.dart';
import 'package:techpie/widgets/page_refresh.dart';

import '../../app/app_providers.dart';
import '../../core/config/payment_code_preferences.dart';
import '../../domain/bill_analytics.dart';
import '../../domain/models/bill_models.dart';
import '../../domain/models/card_models.dart';
import '../../domain/ports/platform_ports.dart';
import '../app/navigation.dart';
import '../icons/platform_icons.dart';
import '../theme/colors.dart';
import '../widgets/apple_wallet_components.dart';
import '../widgets/gp_state.dart';
import 'bill_transaction_screen.dart';
import 'bind_card_screen.dart';
import 'offline_screen.dart';
import 'security_hub_screen.dart';
import 'settings_screen.dart';
import 'widget_setup_screen.dart';

/// eCard information and activity. OpenID account management lives in
/// TechPie's Account settings.
final class CardManageScreen extends ConsumerStatefulWidget {
  const CardManageScreen({super.key});

  @override
  ConsumerState<CardManageScreen> createState() => _CardManageScreenState();
}

class _CardManageScreenState extends ConsumerState<CardManageScreen>
    with SingleTickerProviderStateMixin {
  static final DateTimeRange _clearDateRangeSentinel = DateTimeRange(
    start: DateTime.utc(1900),
    end: DateTime.utc(1900),
  );

  int _segment = 0;
  DateTimeRange? _range;
  TransactionFilterKind _filterKind = TransactionFilterKind.all;
  late final TextEditingController _searchController;
  late final ScrollController _scrollController;
  late final AnimationController _tabController;
  late final Animation<double> _tabOpacity;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController()
      ..addListener(() {
        if (mounted) setState(() {});
      });
    _scrollController = ScrollController()..addListener(_loadMoreIfNeeded);
    _tabController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      value: 1,
    );
    _tabOpacity = _tabController.drive(CurveTween(curve: Curves.easeOutCubic));
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  TransactionDateRange get _transactionQuery => (
        begin: _range == null
            ? null
            : DateTime(
                _range!.start.year,
                _range!.start.month,
                _range!.start.day,
              ),
        end: _range == null
            ? null
            : DateTime(
                _range!.end.year,
                _range!.end.month,
                _range!.end.day,
                23,
                59,
                59,
              ),
      );

  void _loadMoreIfNeeded() {
    if (_segment != 1 ||
        !_scrollController.hasClients ||
        _scrollController.position.extentAfter > 240) {
      return;
    }
    unawaited(
      ref.read(transactionFeedProvider(_transactionQuery).notifier).loadMore(),
    );
  }

  Future<void> _setSegment(int value) async {
    if (value == _segment) return;
    await ref.read(appRuntimeProvider).feedback.play(FeedbackEvent.selection);
    if (!mounted) return;
    setState(() => _segment = value);
    if (MediaQuery.disableAnimationsOf(context)) {
      _tabController.value = 1;
    } else {
      unawaited(_tabController.forward(from: 0));
    }
  }

  Future<void> _refreshCard() async {
    final balance = ref.read(cardControllerProvider.notifier).refresh();
    try {
      if (_segment == 1) {
        final provider = transactionFeedProvider(_transactionQuery);
        ref.invalidate(provider);
        await Future.wait([balance, ref.read(provider.future)]);
      } else {
        await balance;
      }
    } catch (error) {
      if (!mounted) return;
      showAdaptiveFeedback(
        context: context,
        message: GpStateView.safeUiError(error),
        style: AdaptiveFeedbackStyle.error,
      );
    }
  }

  Future<void> _pickRange() async {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final selection = await _showCupertinoRangePicker();
      if (selection == null || !mounted) return;
      await ref.read(appRuntimeProvider).feedback.play(FeedbackEvent.selection);
      if (!mounted) return;
      setState(() => _range = selection.clear ? null : selection.range);
      return;
    }
    if (usesMacOsNativeControls()) {
      final selection = await _showMacOsRangePicker();
      if (selection == null || !mounted) return;
      await ref.read(appRuntimeProvider).feedback.play(FeedbackEvent.selection);
      if (!mounted) return;
      setState(() => _range = selection.clear ? null : selection.range);
      return;
    }
    final now = DateTime.now();
    final selected = await showDateRangePicker(
      context: context,
      useRootNavigator: false,
      initialDateRange: _range ??
          DateTimeRange(start: DateTime(now.year, now.month, 1), end: now),
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      saveText: '完成',
      helpText: '日期范围',
      builder: (pickerContext, child) => _AndroidDateRangePickerShell(
        onClear: () => Navigator.of(
          pickerContext,
        ).pop<DateTimeRange>(_clearDateRangeSentinel),
        child: child!,
      ),
    );
    if (selected == null || !mounted) return;
    await ref.read(appRuntimeProvider).feedback.play(FeedbackEvent.selection);
    if (!mounted) return;
    setState(() {
      _range = selected.start == _clearDateRangeSentinel.start &&
              selected.end == _clearDateRangeSentinel.end
          ? null
          : selected;
    });
  }

  Future<_DateRangeSelection?> _showCupertinoRangePicker() {
    final now = DateTime.now();
    var start = _range?.start ?? DateTime(now.year, now.month, 1);
    var end = _range?.end ?? now;
    var editingStart = true;
    return CNBottomSheet.show<_DateRangeSelection>(
      context: context,
      useRootNavigator: false,
      useSafeArea: true,
      builder: (sheetContext) => ApplePinnedHeaderLayout.sheetInsets(sheetContext, StatefulBuilder(
        builder: (context, setSheetState) => SizedBox(
          height: 390,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                child: Row(
                  children: [
                    CupertinoButton(
                      onPressed: () => Navigator.pop(
                        sheetContext,
                        const _DateRangeSelection.clear(),
                      ),
                      child: const Text('不指定日期'),
                    ),
                    const Spacer(),
                    CupertinoButton(
                      onPressed: () => Navigator.pop(
                        sheetContext,
                        _DateRangeSelection.range(
                          DateTimeRange(start: start, end: end),
                        ),
                      ),
                      child: const Text('完成'),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: SizedBox(
                  width: double.infinity,
                  child: AdaptiveSegmentedControl(
                    value: editingStart ? 0 : 1,
                    segments: const ['开始日期', '结束日期'],
                    onChanged: (index) =>
                        setSheetState(() => editingStart = index == 0),
                  ),
                ),
              ),
              Expanded(
                child: CupertinoDatePicker(
                  key: ValueKey(editingStart),
                  mode: CupertinoDatePickerMode.date,
                  initialDateTime: editingStart ? start : end,
                  minimumDate: DateTime(2020),
                  maximumDate: now.add(const Duration(days: 1)),
                  onDateTimeChanged: (value) {
                    setSheetState(() {
                      if (editingStart) {
                        start = value;
                        if (end.isBefore(start)) end = start;
                      } else {
                        end = value;
                        if (start.isAfter(end)) start = end;
                      }
                    });
                  },
                ),
              ),
            ],
          ),
        ),
      ),),
    );
  }

  Future<_DateRangeSelection?> _showMacOsRangePicker() {
    final now = DateTime.now();
    final firstDay = DateTime(2020);
    final lastDay = DateUtils.dateOnly(now.add(const Duration(days: 1)));
    DateTime clampDay(DateTime value) {
      final day = DateUtils.dateOnly(value);
      if (day.isBefore(firstDay)) return firstDay;
      if (day.isAfter(lastDay)) return lastDay;
      return day;
    }

    var start = clampDay(_range?.start ?? DateTime(now.year, now.month, 1));
    var end = clampDay(_range?.end ?? now);
    if (end.isBefore(start)) end = start;
    var editingStart = true;

    return showDialog<_DateRangeSelection>(
      context: context,
      useRootNavigator: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final theme = Theme.of(context);
          final rangeLabel =
              '${DateFormat('yyyy-MM-dd').format(start)} 至 ${DateFormat('yyyy-MM-dd').format(end)}';
          return Dialog(
            backgroundColor: theme.colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: theme.dividerColor.withValues(alpha: 0.4)),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                    child: Text(
                      '日期范围',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Column(
                      children: [
                        AdaptiveSegmentedControl(
                          value: editingStart ? 0 : 1,
                          segments: const ['开始日期', '结束日期'],
                          onChanged: (index) =>
                              setDialogState(() => editingStart = index == 0),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          rangeLabel,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: context.gpColors.textPrimary
                                .withValues(alpha: 0.65),
                          ),
                        ),
                      ],
                    ),
                  ),
                  CalendarDatePicker(
                    key: ValueKey(editingStart),
                    initialDate: editingStart ? start : end,
                    firstDate: firstDay,
                    lastDate: lastDay,
                    onDateChanged: (value) {
                      setDialogState(() {
                        if (editingStart) {
                          start = value;
                          if (end.isBefore(start)) end = start;
                        } else {
                          end = value;
                          if (start.isAfter(end)) start = end;
                        }
                      });
                    },
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(
                            dialogContext,
                            const _DateRangeSelection.clear(),
                          ),
                          child: const Text('不指定日期'),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('取消'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () => Navigator.pop(
                            dialogContext,
                            _DateRangeSelection.range(
                              DateTimeRange(start: start, end: end),
                            ),
                          ),
                          child: const Text('完成'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cardAsync = ref.watch(cardControllerProvider);
    final card = cardAsync.valueOrNull;

    return Scaffold(
      key: const Key('card-manage-page'),
      body: AppleWalletPage(
        child: ApplePinnedHeaderLayout(
          refreshAction: isDesktop() && card != null
              ? PageRefreshButton(onRefresh: _refreshCard)
              : null,
          leading: CampusCardHeaderAction(
            id: 'back',
            sfSymbol: 'chevron.left',
            icon: GpPlatformIcons.back(context),
            label: '返回',
            onPressed: () => popCampusCard(context),
          ),
          child: switch (cardAsync) {
            AsyncError(:final error) => Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  ApplePinnedHeaderLayout.contentTop(context),
                  20,
                  ApplePinnedHeaderLayout.contentBottom(context, 20),
                ),
                child: GpStateView.error(
                  error,
                  onRetry: () => ref.invalidate(cardControllerProvider),
                ),
              ),
            AsyncLoading() when card == null => const Center(
                child: CupertinoActivityIndicator(radius: 13),
              ),
            _ when card == null => Center(
                child: FilledButton(
                  onPressed: () => unawaited(pushCampusCardPage<void>(context, builder: (_) => const BindCardScreen())),
                  child: const Text('绑定卡片'),
                ),
              ),
            _ => CustomScrollView(
                controller: _scrollController,
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: [
                  EcardSliverRefreshControl(onRefresh: _refreshCard),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      20,
                      ApplePinnedHeaderLayout.contentTop(context),
                      20,
                      ApplePinnedHeaderLayout.contentBottom(context, 52),
                    ),
                    sliver: SliverMainAxisGroup(
                      slivers: [
                        SliverList.list(
                          children: [
                            Center(
                              child: SizedBox(
                                width: 164,
                                child: CampusWalletCard(
                                  card: card,
                                  compact: true,
                                  heroTag: 'card-details-thumbnail',
                                ),
                              ),
                            ),
                            const SizedBox(height: 22),
                            Text(
                              '校园卡',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: context.gpColors.textPrimary,
                                fontSize: 28,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.5,
                              ),
                            ),
                            const SizedBox(height: 26),
                            AppleSegmentedControl(
                              labels: const [
                                '信息',
                                '使用明细',
                              ],
                              selectedIndex: _segment,
                              onChanged: _setSegment,
                            ),
                            const SizedBox(height: 28),
                          ],
                        ),
                        SliverFadeTransition(
                          opacity: _tabOpacity,
                          sliver: _segment == 0
                              ? SliverToBoxAdapter(
                                  child: _InformationTab(
                                    key: const ValueKey('info'),
                                    card: card,
                                  ),
                                )
                              : _ActivitySliver(
                                  key: const ValueKey('activity'),
                                  range: _range,
                                  onPickRange: _pickRange,
                                  onSelectCurrentMonth: () {
                                    final now = DateTime.now();
                                    setState(() {
                                      _range = DateTimeRange(
                                        start: DateTime(now.year, now.month, 1),
                                        end: now,
                                      );
                                    });
                                  },
                                  searchController: _searchController,
                                  filterKind: _filterKind,
                                  onFilterChanged: (kind) =>
                                      setState(() => _filterKind = kind),
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
          },
        ),
      ),
    );
  }
}

final class _InformationTab extends ConsumerWidget {
  const _InformationTab({
    super.key,
    required this.card,
  });

  final CampusCard card;

  String _date(BuildContext context, DateTime? value) => value == null
      ? '—'
      : DateFormat('yyyy-MM-dd HH:mm:ss').format(value.toLocal());

  String _status(BuildContext context) => switch (card.status) {
        CampusCardStatus.normal => '正常',
        CampusCardStatus.lost => '挂失',
        CampusCardStatus.frozen ||
        CampusCardStatus.manualFrozen =>
          '冻结',
        CampusCardStatus.closed => '销户',
        CampusCardStatus.preclosed => '预销户',
        CampusCardStatus.unknown => '—',
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      children: [
        AppleSection(
          children: [
            AppleListRow(label: '姓名', value: card.ownerName),
            AppleListRow(
              label: '身份',
              value: card.positionName,
            ),
            AppleListRow(
              label: '所属单位',
              value: card.departmentName ?? card.schoolName ?? '—',
            ),
            AppleListRow(label: '账户状态', value: _status(context)),
            if (card.detailsAvailable)
              AppleListRow(label: '卡内余额', value: '¥${card.balance.toYuanFixed()}'),
            AppleListRow(
              label: '有效期',
              value: _date(context, card.validUntil),
            ),
            AppleListRow(
              label: '最近交易',
              value: _date(context, card.lastTransactionAt),
            ),
          ],
        ),
        const SizedBox(height: 18),
        AppleSection(
          children: [
            AppleListRow(
              key: const Key('ecard-recharge-guide-row'),
              icon: GpPlatformIcons.recharge(context),
              label: '充值指引',
              value: '支付宝 / 微信',
              onTap: () => unawaited(_showRechargeGuide(context, ref)),
            ),
            AppleListRow(
              icon: GpPlatformIcons.security(context),
              label: '安全中心',
              onTap: () => unawaited(pushCampusCardPage<void>(context, builder: (_) => const SecurityHubScreen())),
            ),
            AppleListRow(
              icon: GpPlatformIcons.offline(context),
              label: '离线授权',
              onTap: () => unawaited(pushCampusCardPage<void>(context, builder: (_) => const OfflineAuthorizationScreen())),
            ),
            AppleListRow(
              icon: GpPlatformIcons.settings(context),
              label: '设置',
              onTap: () => unawaited(pushCampusCardPage<void>(context, builder: (_) => const SettingsScreen())),
            ),
          ],
        ),
        if (Theme.of(context).platform == TargetPlatform.android ||
            Theme.of(context).platform == TargetPlatform.iOS) ...[
          const SizedBox(height: 18),
          AppleSection(
            footer: '将消费码放到主屏幕，轻触小组件即可打开。',
            children: [
              AppleListRow(
                key: const Key('add-pay-widget'),
                icon: GpPlatformIcons.homeWidget(context),
                label: '添加消费码小组件',
                onTap: () => unawaited(pushCampusCardPage<void>(context, builder: (_) => const WidgetSetupScreen())),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _showRechargeGuide(BuildContext context, WidgetRef ref) {
    final c = context.gpColors;
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: false,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => ApplePinnedHeaderLayout.sheetInsets(
        sheetContext,
        SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(GpPlatformIcons.recharge(sheetContext), color: c.action),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '校园卡充值指引',
                        style: TextStyle(
                          color: c.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        GpPlatformIcons.close(sheetContext),
                        color: c.textSecondary,
                      ),
                      onPressed: () => Navigator.pop(sheetContext),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: c.action.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '当前绑定卡号 / 账户标识',
                              style: TextStyle(
                                color: c.textSecondary,
                                fontSize: 12.5,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              card.id.isNotEmpty ? card.id : card.maskedNumber,
                              style: TextStyle(
                                color: c.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      FilledButton.tonalIcon(
                        key: const Key('ecard-copy-card-id'),
                        onPressed: () async {
                          final copyVal =
                              card.id.isNotEmpty ? card.id : card.maskedNumber;
                          await Clipboard.setData(ClipboardData(text: copyVal));
                          await ref
                              .read(appRuntimeProvider)
                              .feedback
                              .play(FeedbackEvent.selection);
                          if (!sheetContext.mounted) return;
                          showAdaptiveFeedback(
                            context: sheetContext,
                            message: '已复制卡号',
                            style: AdaptiveFeedbackStyle.success,
                          );
                        },
                        icon: const Icon(TpIcons.copy, size: 16),
                        label: const Text('复制'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const _RechargeStepRow(
                  step: '1',
                  title: '支付宝充值（推荐）',
                  detail: '打开支付宝 → 搜索「完美校园」或「支付宝校园一卡通」→ 选择「上海科技大学」，输入学工号/姓名即可实时充值。',
                ),
                const SizedBox(height: 12),
                const _RechargeStepRow(
                  step: '2',
                  title: '微信 / 企业微信充值',
                  detail: '进入微信「上海科技大学企业号 → 校园一卡通」在线充值。充值后可在校园卡页面下拉刷新余额，桌面端可点击刷新按钮。',
                ),
                const SizedBox(height: 12),
                const _RechargeStepRow(
                  step: '3',
                  title: '线下自助圈存机',
                  detail: '各食堂及宿舍楼大厅配备自助圈存终端，支持实体卡贴卡查询与充值领款。',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final class _RechargeStepRow extends StatelessWidget {
  const _RechargeStepRow({
    required this.step,
    required this.title,
    required this.detail,
  });

  final String step;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final c = context.gpColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.action.withValues(alpha: 0.14),
            shape: BoxShape.circle,
          ),
          child: Text(
            step,
            style: TextStyle(
              color: c.action,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: c.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                detail,
                style: TextStyle(
                  color: c.textSecondary,
                  fontSize: 13.5,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

final class _ActivitySliver extends ConsumerStatefulWidget {
  const _ActivitySliver({
    super.key,
    required this.range,
    required this.onPickRange,
    required this.onSelectCurrentMonth,
    required this.searchController,
    required this.filterKind,
    required this.onFilterChanged,
  });

  final DateTimeRange? range;
  final VoidCallback onPickRange;
  final VoidCallback onSelectCurrentMonth;
  final TextEditingController searchController;
  final TransactionFilterKind filterKind;
  final ValueChanged<TransactionFilterKind> onFilterChanged;

  @override
  ConsumerState<_ActivitySliver> createState() => _ActivitySliverState();
}

final class _ActivitySliverState extends ConsumerState<_ActivitySliver> {
  bool _exporting = false;

  Future<void> _exportCsv(
    TransactionFeedController feed,
    List<TransactionRecord> Function(List<TransactionRecord>) matching,
  ) async {
    setState(() => _exporting = true);
    try {
      final page = await feed.loadAll();
      if (!mounted) return;
      final records = matching(page.items);
      final csv = formatTransactionsCsv(records);
      final stamp = DateFormat('yyyyMMdd-HHmm').format(DateTime.now());
      final result = await CampusFileShare.openOrShare(
        scope: 'ecard_bills',
        filename: 'techpie-ecard-bills-$stamp.csv',
        bytes: utf8.encode(csv),
        mimeType: 'text/csv',
        preferShare: isIos() || isAndroid(),
      );
      if (!mounted) return;
      final message = switch (result.status) {
        CampusFileOpenStatus.shared => '已打开账单分享面板（${records.length} 笔）',
        CampusFileOpenStatus.opened ||
        CampusFileOpenStatus.downloaded =>
          '已导出 ${records.length} 笔账单 CSV',
        CampusFileOpenStatus.savedOnly =>
          '账单已保存至 ${result.path ?? '本地目录'}',
      };
      showAdaptiveFeedback(
        context: context,
        message: message,
        style: AdaptiveFeedbackStyle.success,
      );
    } catch (_) {
      if (!mounted) return;
      showAdaptiveFeedback(
        context: context,
        message: '导出账单失败，请稍后重试',
        style: AdaptiveFeedbackStyle.error,
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.gpColors;
    final range = widget.range;
    final query = (
      begin: range == null
          ? null
          : DateTime(range.start.year, range.start.month, range.start.day),
      end: range == null
          ? null
          : DateTime(
              range.end.year,
              range.end.month,
              range.end.day,
              23,
              59,
              59,
            ),
    );
    final provider = transactionFeedProvider(query);
    final transactions = ref.watch(provider);
    final showAllRecords =
        ref.watch(showAllTransactionRecordsProvider).valueOrNull ?? false;
    final aliases = ref.watch(effectiveMerchantAliasConfigProvider);
    final searchText = widget.searchController.text;
    final filterKind = widget.filterKind;
    final hasActiveFilter =
        searchText.trim().isNotEmpty || filterKind != TransactionFilterKind.all;
    final searching = hasActiveFilter && transactions.asData?.value.hasMore == true;
    if (searching) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(ref.read(provider.notifier).loadMore());
      });
    }
    List<TransactionRecord> matching(List<TransactionRecord> items) =>
        filterTransactions(
          items,
          aliases: aliases,
          showAllRecords: showAllRecords,
          query: searchText,
          filter: filterKind,
        );

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: AppleSection(
            children: [
              AppleListRow(
                label: '日期范围',
                value: range == null
                    ? '不指定日期'
                    : '${range.start.month}月${range.start.day}日'
                        ' 至 '
                        '${range.end.month}月${range.end.day}日',
                icon: GpPlatformIcons.calendar(context),
                onTap: widget.onPickRange,
              ),
              if (range == null)
                AppleListRow(
                  key: const Key('ecard-select-current-month'),
                  label: '快捷筛选本月账单',
                  value: '${DateTime.now().month}月1日 至今',
                  onTap: widget.onSelectCurrentMonth,
                ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 14)),
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: TextField(
                  key: const Key('ecard-tx-search'),
                  controller: widget.searchController,
                  textInputAction: TextInputAction.search,
                  style: TextStyle(color: c.textPrimary, fontSize: 15),
                  decoration: InputDecoration(
                    hintText: '搜索商户、备注或金额',
                    hintStyle: TextStyle(color: c.textSecondary, fontSize: 14.5),
                    prefixIcon: Icon(
                      TpIcons.search,
                      size: 18,
                      color: c.textSecondary,
                    ),
                    suffixIcon: searchText.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清除搜索',
                            icon: Icon(
                              GpPlatformIcons.closeCircleFilled(context),
                              size: 18,
                              color: c.textSecondary,
                            ),
                            onPressed: widget.searchController.clear,
                          ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final kind in TransactionFilterKind.values)
                    ChoiceChip(
                      key: ValueKey('ecard-filter-${kind.name}'),
                      label: Text(kind.label),
                      selected: filterKind == kind,
                      onSelected: (_) => widget.onFilterChanged(kind),
                    ),
                  if (transactions case AsyncData(:final value))
                    Builder(
                      builder: (context) {
                        if (!value.hasMore && matching(value.items).isEmpty) {
                          return const SizedBox.shrink();
                        }
                        return ActionChip(
                          key: const Key('ecard-tx-export-csv'),
                          avatar: Icon(
                            TpIcons.download,
                            size: 15,
                            color: c.action,
                          ),
                          label: Text(_exporting ? '正在导出' : '导出 CSV'),
                          onPressed: _exporting
                              ? null
                              : () => unawaited(
                                    _exportCsv(ref.read(provider.notifier), matching),
                                  ),
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
        switch (transactions) {
          AsyncData(:final value) => BuilderSliver(
              builder: (context) {
                final filtered = matching(value.items);
                final summary = summarizeTransactions(filtered);
                return SliverMainAxisGroup(
                  slivers: [
                    if (filtered.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: _TransactionSummaryCard(
                          key: const Key('ecard-tx-summary-card'),
                          summary: summary,
                          hasMore: value.hasMore,
                        ),
                      ),
                      const SliverToBoxAdapter(child: SizedBox(height: 12)),
                    ],
                    if (filtered.isNotEmpty || !searching)
                      TransactionList(
                        showAllRecords: true,
                        items: filtered,
                        emptyLabel: hasActiveFilter
                            ? '没有匹配的交易记录'
                            : '这个时间范围内没有交易',
                        onTap: (record) => unawaited(
                          pushCampusCardPage<void>(
                            context,
                            builder: (_) =>
                                BillTransactionScreen(transactionId: record.id),
                          ),
                        ),
                      ),
                    if (searching)
                      const SliverToBoxAdapter(
                        child: Center(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: CupertinoActivityIndicator(radius: 13),
                          ),
                        ),
                      )
                    else if (value.hasMore)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: CupertinoButton(
                            onPressed: () => unawaited(
                              ref
                                  .read(transactionFeedProvider(query).notifier)
                                  .loadMore(),
                            ),
                            child: const Text('加载更多'),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          AsyncError(:final error) => SliverToBoxAdapter(
              child: GpStateView.error(
                error,
                onRetry: () => ref.invalidate(transactionFeedProvider(query)),
              ),
            ),
          _ => const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(42),
                child: CupertinoActivityIndicator(radius: 13),
              ),
            ),
        },
      ],
    );
  }
}

final class BuilderSliver extends StatelessWidget {
  const BuilderSliver({super.key, required this.builder});

  final Widget Function(BuildContext context) builder;

  @override
  Widget build(BuildContext context) => builder(context);
}

final class _TransactionSummaryCard extends StatelessWidget {
  const _TransactionSummaryCard({
    super.key,
    required this.summary,
    required this.hasMore,
  });

  final TransactionSummary summary;
  final bool hasMore;

  @override
  Widget build(BuildContext context) {
    final c = context.gpColors;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '支出（${summary.expenseCount} 笔）',
                      style: TextStyle(color: c.textSecondary, fontSize: 12.5),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      formatMoneyFen(summary.totalExpenseFen, fixedDecimals: true),
                      style: TextStyle(
                        color: c.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '入账（${summary.incomeCount} 笔）',
                      style: TextStyle(color: c.textSecondary, fontSize: 12.5),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '+${formatMoneyFen(summary.totalIncomeFen, fixedDecimals: true)}',
                      style: TextStyle(
                        color: c.success,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (summary.totalExpenseFen > 0) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: SizedBox(
                height: 6,
                child: Row(
                  children: [
                    if (summary.diningExpenseFen > 0)
                      Expanded(
                        flex: summary.diningExpenseFen,
                        child: ColoredBox(color: c.action),
                      ),
                    if (summary.otherExpenseFen > 0)
                      Expanded(
                        flex: summary.otherExpenseFen,
                        child: ColoredBox(color: c.action.withValues(alpha: 0.28)),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 14,
              runSpacing: 4,
              children: [
                Text(
                  '餐饮 ${formatMoneyFen(summary.diningExpenseFen, fixedDecimals: true)}',
                  style: TextStyle(color: c.textSecondary, fontSize: 12.5),
                ),
                Text(
                  '其他 ${formatMoneyFen(summary.otherExpenseFen, fixedDecimals: true)}',
                  style: TextStyle(color: c.textSecondary, fontSize: 12.5),
                ),
              ],
            ),
          ],
          if (hasMore) ...[
            const SizedBox(height: 6),
            Text(
              '统计基于已加载的 ${summary.totalCount} 笔记录，上滑可加载更多',
              style: TextStyle(color: c.textDisabled, fontSize: 11.5),
            ),
          ],
        ],
      ),
    );
  }
}

final class _DateRangeSelection {
  const _DateRangeSelection.range(this.range) : clear = false;
  const _DateRangeSelection.clear()
      : clear = true,
        range = null;

  final bool clear;
  final DateTimeRange? range;
}

final class _AndroidDateRangePickerShell extends StatelessWidget {
  const _AndroidDateRangePickerShell({
    required this.child,
    required this.onClear,
  });

  final Widget child;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final actionColor = context.gpColors.action;
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        appBarTheme: theme.appBarTheme.copyWith(
          systemOverlayStyle: theme.brightness == Brightness.dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          Positioned(
            left: 24,
            right: 24,
            bottom: MediaQuery.paddingOf(context).bottom + 18,
            child: Material(
              color: Colors.transparent,
              child: OutlinedButton(
                key: const Key('android-date-range-clear'),
                onPressed: onClear,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  foregroundColor: actionColor,
                  backgroundColor: Color.alphaBlend(
                    actionColor.withValues(alpha: 0.08),
                    context.gpColors.surface,
                  ),
                  side: BorderSide(color: actionColor.withValues(alpha: 0.28)),
                  shape: const StadiumBorder(),
                ),
                child: const Text('不指定日期'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
