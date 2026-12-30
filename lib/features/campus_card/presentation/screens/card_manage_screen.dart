import 'dart:async';
import 'dart:convert';

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/services/campus/campus_file_share.dart';
import 'package:techpie/theme/tp_icons.dart';
import 'package:techpie/theme/tp_tokens.dart';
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
    if (isIos()) {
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
    final overlay = Overlay.of(context);
    final clearEntry = OverlayEntry(
      builder: (overlayContext) => Positioned(
        left: 24,
        right: 24,
        bottom: MediaQuery.paddingOf(overlayContext).bottom + 18,
        child: Material(
          color: Colors.transparent,
          child: TpButton(
            key: const Key('android-date-range-clear'),
            label: '不指定日期',
            variant: TpButtonVariant.secondary,
            size: TpButtonSize.large,
            expand: true,
            pill: true,
            onPressed: () => Navigator.of(
              overlayContext,
              rootNavigator: false,
            ).pop<DateTimeRange>(_clearDateRangeSentinel),
          ),
        ),
      ),
    );
    final pickerFuture = showTpDateRangePicker(
      context: context,
      useRootNavigator: false,
      initialDateRange: _range ??
          DateTimeRange(start: DateTime(now.year, now.month, 1), end: now),
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      saveText: '完成',
      helpText: '日期范围',
    );
    overlay.insert(clearEntry);
    DateTimeRange? selected;
    try {
      selected = await pickerFuture;
    } finally {
      if (clearEntry.mounted) clearEntry.remove();
      clearEntry.dispose();
    }
    if (selected == null || !mounted) return;
    final picked = selected;
    await ref.read(appRuntimeProvider).feedback.play(FeedbackEvent.selection);
    if (!mounted) return;
    setState(() {
      _range = picked.start == _clearDateRangeSentinel.start &&
              picked.end == _clearDateRangeSentinel.end
          ? null
          : picked;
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

    return TpDialog.show<_DateRangeSelection>(
      context: context,
      useRootNavigator: false,
      title: '日期范围',
      maxWidth: 420,
      content: StatefulBuilder(
        builder: (context, setDialogState) {
          final theme = Theme.of(context);
          final rangeLabel =
              '${DateFormat('yyyy-MM-dd').format(start)} 至 ${DateFormat('yyyy-MM-dd').format(end)}';
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const TpDivider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 12, 0, 8),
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
              const TpDivider(height: 1),
            ],
          );
        },
      ),
      actions: [
        const TpDialogAction(
          label: '不指定日期',
          result: _DateRangeSelection.clear(),
        ),
        const TpDialogAction(label: '取消'),
        TpDialogAction(
          label: '完成',
          isDefault: true,
          resultBuilder: () => _DateRangeSelection.range(
            DateTimeRange(start: start, end: end),
          ),
        ),
      ],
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
            AsyncLoading() when card == null => SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  20,
                  ApplePinnedHeaderLayout.contentTop(context),
                  20,
                  ApplePinnedHeaderLayout.contentBottom(context, 52),
                ),
                child: const _CardManageLoadingSkeleton(),
              ),
            _ when card == null => Center(
                child: TpButton(
                  label: '绑定卡片',
                  variant: TpButtonVariant.primary,
                  onPressed: () => unawaited(pushCampusCardPage<void>(context, builder: (_) => const BindCardScreen())),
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
    return TpBottomSheet.show<void>(
      context: context,
      useRootNavigator: false,
      padding: EdgeInsets.zero,
      builder: (sheetContext) => ApplePinnedHeaderLayout.sheetInsets(
        sheetContext,
        SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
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
                  TpIconButton(
                    icon: GpPlatformIcons.close(sheetContext),
                    color: c.textSecondary,
                    tooltip: '关闭',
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
                    TpButton(
                      key: const Key('ecard-copy-card-id'),
                      label: '复制',
                      icon: TpIcons.copy,
                      variant: TpButtonVariant.secondary,
                      size: TpButtonSize.small,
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
              TpTextField.search(
                key: const Key('ecard-tx-search'),
                controller: widget.searchController,
                hintText: '搜索商户、备注或金额',
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final kind in TransactionFilterKind.values)
                    TpChip(
                      key: ValueKey('ecard-filter-${kind.name}'),
                      label: kind.label,
                      variant: TpChipVariant.choice,
                      selected: filterKind == kind,
                      onTap: () => widget.onFilterChanged(kind),
                    ),
                  if (transactions case AsyncData(:final value))
                    Builder(
                      builder: (context) {
                        if (!value.hasMore && matching(value.items).isEmpty) {
                          return const SizedBox.shrink();
                        }
                        return TpChip(
                          key: const Key('ecard-tx-export-csv'),
                          label: _exporting ? '正在导出' : '导出 CSV',
                          variant: TpChipVariant.action,
                          icon: TpIcons.download,
                          enabled: !_exporting,
                          onTap: () => unawaited(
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
          AsyncError(:final error) => SliverToBoxAdapter(
              child: GpStateView.error(
                error,
                onRetry: () => ref.invalidate(transactionFeedProvider(query)),
              ),
            ),
          AsyncValue(valueOrNull: final value?) => BuilderSliver(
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
                      SliverToBoxAdapter(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: isIos()
                                ? const CupertinoActivityIndicator(radius: 13)
                                : const TpCircularProgress(
                                    size: 26,
                                    strokeWidth: 2.5,
                                  ),
                          ),
                        ),
                      )
                    else if (value.hasMore)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Center(
                            child: TpButton(
                              label: '加载更多',
                              variant: TpButtonVariant.text,
                              onPressed: () => unawaited(
                                ref
                                    .read(
                                      transactionFeedProvider(query).notifier,
                                    )
                                    .loadMore(),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          _ => const SliverToBoxAdapter(
              child: _ActivityLoadingSkeleton(),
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

final class _CardManageLoadingSkeleton extends StatelessWidget {
  const _CardManageLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    return const TpSkeletonScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: SizedBox(
              width: 164,
              child: AspectRatio(
                aspectRatio: 707 / 445,
                child: TpSkeleton(
                  width: double.infinity,
                  height: double.infinity,
                  borderRadius: 10,
                ),
              ),
            ),
          ),
          SizedBox(height: 22),
          TpSkeletonText(
            fontSize: 28,
            lineHeight: 1.2,
            width: 96,
            alignment: Alignment.center,
          ),
          SizedBox(height: 26),
          TpSkeleton(
            width: double.infinity,
            height: 36,
            borderRadius: TpTokens.radiusS,
          ),
          SizedBox(height: 28),
          _AppleSectionSkeleton(
            rowCount: 7,
            hasLeadingIcon: false,
            hasValue: true,
            hasChevron: false,
          ),
          SizedBox(height: 18),
          _AppleSectionSkeleton(
            rowCount: 4,
            hasLeadingIcon: true,
            hasValue: false,
            hasChevron: true,
          ),
        ],
      ),
    );
  }
}

final class _AppleSectionSkeleton extends StatelessWidget {
  const _AppleSectionSkeleton({
    required this.rowCount,
    required this.hasLeadingIcon,
    required this.hasValue,
    required this.hasChevron,
  });

  final int rowCount;
  final bool hasLeadingIcon;
  final bool hasValue;
  final bool hasChevron;

  static const List<double> _labelWidths = [52, 68, 76, 60, 72, 64, 80];
  static const List<double> _valueWidths = [74, 58, 108, 44, 68, 124, 124];

  @override
  Widget build(BuildContext context) {
    final c = context.gpColors;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rowCount; i++) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                child: Row(
                  children: [
                    if (hasLeadingIcon) ...[
                      const TpSkeleton(
                        width: 24,
                        height: 24,
                        borderRadius: TpTokens.radiusXs,
                      ),
                      const SizedBox(width: 14),
                    ],
                    Expanded(
                      child: TpSkeletonText(
                        fontSize: 16,
                        lineHeight: 1.5,
                        width: _labelWidths[i % _labelWidths.length],
                      ),
                    ),
                    if (hasValue) ...[
                      const SizedBox(width: 12),
                      TpSkeletonText(
                        fontSize: 15,
                        width: _valueWidths[i % _valueWidths.length],
                        alignment: Alignment.centerRight,
                      ),
                    ],
                    if (hasChevron) ...[
                      const SizedBox(width: 8),
                      const TpSkeleton(
                        width: 17,
                        height: 17,
                        borderRadius: TpTokens.radiusXs,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (i < rowCount - 1)
              Padding(
                padding: const EdgeInsets.only(left: 18, right: 18),
                child: TpDivider(height: 1, color: c.border),
              ),
          ],
        ],
      ),
    );
  }
}

final class _ActivityLoadingSkeleton extends StatelessWidget {
  const _ActivityLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    final c = context.gpColors;
    const merchantFactors = [0.68, 0.54, 0.76, 0.60];
    const amountWidths = [58.0, 52.0, 64.0, 54.0];

    return TpSkeletonScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TpSkeletonText(fontSize: 12.5, width: 76),
                          SizedBox(height: 4),
                          TpSkeletonText(fontSize: 20, width: 92),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          TpSkeletonText(
                            fontSize: 12.5,
                            width: 72,
                            alignment: Alignment.centerRight,
                          ),
                          SizedBox(height: 4),
                          TpSkeletonText(
                            fontSize: 18,
                            width: 82,
                            alignment: Alignment.centerRight,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 12),
                TpSkeleton(
                  width: double.infinity,
                  height: 6,
                  borderRadius: TpTokens.radiusPill,
                ),
                SizedBox(height: 8),
                Row(
                  children: [
                    TpSkeletonText(fontSize: 12.5, width: 78),
                    SizedBox(width: 14),
                    TpSkeletonText(fontSize: 12.5, width: 74),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 18, 4, 10),
            child: TpSkeletonText(fontSize: 14, width: 88),
          ),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              children: [
                for (var i = 0; i < merchantFactors.length; i++) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                    child: Row(
                      children: [
                        const TpSkeleton(
                          width: 42,
                          height: 42,
                          borderRadius: 11,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TpSkeletonText(
                                fontSize: 16,
                                widthFactor: merchantFactors[i],
                              ),
                              const SizedBox(height: 2),
                              const TpSkeletonText(fontSize: 13, width: 64),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        TpSkeletonText(
                          fontSize: 15,
                          width: amountWidths[i],
                          alignment: Alignment.centerRight,
                        ),
                        const SizedBox(width: 5),
                        const TpSkeleton(
                          width: 15,
                          height: 15,
                          borderRadius: TpTokens.radiusXs,
                        ),
                      ],
                    ),
                  ),
                  if (i < merchantFactors.length - 1)
                    Padding(
                      padding: const EdgeInsets.only(left: 72, right: 18),
                      child: TpDivider(height: 1, color: c.border),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
