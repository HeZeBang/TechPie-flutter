import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../components/components.dart';
import '../services/auth_service.dart';
import '../services/ics/ics_export_service.dart';
import '../services/ics/ics_file_saver.dart';
import '../services/library_reservation_service.dart';
import '../services/library_sign_in_reminder_service.dart';
import '../services/service_provider.dart';
import '../services/third_party_auth_service.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import '../widgets/adaptive_alert_dialog.dart';
import '../widgets/adaptive_button.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_progress_indicator.dart';
import '../widgets/adaptive_segmented_control.dart';
import '../widgets/adaptive_switch.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/campus_prerequisite_view.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import '../widgets/page_refresh.dart';

class LibraryReservationRecordsPage extends StatefulWidget {
  const LibraryReservationRecordsPage({
    super.key,
    required this.service,
    required this.onCancelled,
  });

  final LibraryReservationService service;
  final VoidCallback onCancelled;

  @override
  State<LibraryReservationRecordsPage> createState() =>
      _LibraryReservationRecordsPageState();
}

class _LibraryReservationRecordsPageState
    extends State<LibraryReservationRecordsPage> {
  AuthService? _auth;
  ThirdPartyAuthService? _thirdPartyAuth;
  LibrarySignInReminderService? _reminders;
  String _identityKey = '';
  List<LibraryReservationRecord> _records = const [];
  bool _history = false;
  bool _loading = true;
  bool _hasMore = false;
  int _page = 1;
  int _request = 0;
  int _exportToken = 0;
  String? _error;
  String? _cancellingId;
  String? _exportingId;
  bool _confirming = false;

  bool get _isReady {
    final auth = _auth;
    final tpAuth = _thirdPartyAuth;
    if (auth == null || tpAuth == null) return false;
    return auth.isLoggedIn && tpAuth.hasIdsBinding;
  }

  String _computeIdentityKey() {
    if (!_isReady) return '';
    final userId = _auth?.session?.userId ?? '';
    final ids = _thirdPartyAuth?.idsAccount;
    final credentialId = ids?.raw['idsCredentialId']?.toString() ?? '';
    return '$userId|${ids?.account}|${ids?.boundAt.toIso8601String()}|$credentialId';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_auth != null) return;
    final services = ServiceProvider.of(context);
    _auth = services.authService;
    _thirdPartyAuth = services.thirdPartyAuthService;
    _reminders = services.librarySignInReminderService;
    _identityKey = _computeIdentityKey();
    _auth!.addListener(_onIdentityChanged);
    _thirdPartyAuth!.addListener(_onIdentityChanged);
    _thirdPartyAuth!.idsNode.addListener(_onIdentityChanged);
    if (_isReady) {
      unawaited(_load());
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _exportToken++;
    _auth?.removeListener(_onIdentityChanged);
    _thirdPartyAuth?.removeListener(_onIdentityChanged);
    _thirdPartyAuth?.idsNode.removeListener(_onIdentityChanged);
    super.dispose();
  }

  void _onIdentityChanged() {
    if (!mounted) return;
    final nextKey = _computeIdentityKey();
    if (nextKey == _identityKey) return;
    _identityKey = nextKey;
    _request++;
    _exportToken++;
    setState(() {
      _records = const [];
      _hasMore = false;
      _page = 1;
      _error = null;
      _cancellingId = null;
      _exportingId = null;
      _loading = nextKey.isNotEmpty;
    });
    if (nextKey.isNotEmpty) {
      unawaited(_load(page: 1));
    }
  }

  Future<void> _load({int? page}) async {
    if (_cancellingId != null || _confirming || _exportingId != null) return;
    if (!_isReady) {
      if (mounted) {
        setState(() {
          _loading = false;
          _records = const [];
          _hasMore = false;
          _error = null;
        });
      }
      return;
    }
    final expectedKey = _identityKey;
    final requestedPage = page ?? _page;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.service.listReservations(
        history: _history,
        page: requestedPage,
      );
      if (!mounted || request != _request || _identityKey != expectedKey) {
        return;
      }
      setState(() {
        _records = result.records;
        _hasMore = result.hasMore;
        _page = requestedPage;
        _loading = false;
      });
      if (!_history && requestedPage == 1 && (_reminders?.enabled ?? false)) {
        unawaited(_reminders?.synchronize(firstPage: result));
      }
    } catch (error) {
      if (!mounted || request != _request || _identityKey != expectedKey) {
        return;
      }
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  void _selectHistory(bool history) {
    if (_history == history ||
        _cancellingId != null ||
        _confirming ||
        _exportingId != null) {
      return;
    }
    setState(() {
      _history = history;
      _page = 1;
      _records = const [];
      _hasMore = false;
    });
    unawaited(_load(page: 1));
  }

  Future<void> _exportCalendar(LibraryReservationRecord record) async {
    if (_exportingId != null ||
        _loading ||
        _confirming ||
        _cancellingId != null ||
        !_isReady) {
      return;
    }
    final content = IcsExportService().buildLibraryReservationCalendar(record);
    if (content == null) {
      showAdaptiveFeedback(context: context, message: '没有可导出的预约时段');
      return;
    }

    final expectedKey = _identityKey;
    final token = ++_exportToken;
    setState(() => _exportingId = record.id);
    try {
      final file = await exportIcsFile(
        'library_reservation_${record.id}.ics',
        content,
        shareScope: 'library_calendar',
      );
      if (file == null ||
          !mounted ||
          token != _exportToken ||
          _identityKey != expectedKey) {
        return;
      }
      final path = file.filePath;
      final canOpen = file.launchUri != null;
      showAdaptiveFeedback(
        context: context,
        message: !canOpen && path != null
            ? '已导出日历文件\n$path'
            : '已导出日历文件',
        style: AdaptiveFeedbackStyle.success,
        duration: const Duration(seconds: 10),
        actionLabel: canOpen ? '打开文件' : null,
        onAction: canOpen
            ? () {
                if (!mounted || token != _exportToken || _identityKey != expectedKey) {
                  return;
                }
                unawaited(_openCalendarFile(file, expectedKey, token));
              }
            : null,
      );
    } catch (_) {
      if (!mounted || token != _exportToken || _identityKey != expectedKey) {
        return;
      }
      showAdaptiveFeedback(
        context: context,
        message: '日历文件导出失败，请重试',
        style: AdaptiveFeedbackStyle.error,
      );
    } finally {
      if (mounted && token == _exportToken) {
        setState(() => _exportingId = null);
      }
    }
  }

  Future<void> _openCalendarFile(
    SavedIcsFile file,
    String expectedKey,
    int token,
  ) async {
    if (!mounted || token != _exportToken || _identityKey != expectedKey) return;
    final opened = await openIcsFile(file);
    if (opened || !mounted || token != _exportToken || _identityKey != expectedKey) {
      return;
    }
    showAdaptiveFeedback(
      context: context,
      message: '无法打开日历文件，文件已保存\n${file.filePath ?? file.fileName}',
      duration: const Duration(seconds: 10),
    );
  }

  Future<void> _confirmCancel(LibraryReservationRecord record) async {
    if (_history ||
        _loading ||
        !record.canCancel ||
        _cancellingId != null ||
        _exportingId != null ||
        _confirming ||
        !_isReady) {
      return;
    }
    final expectedKey = _identityKey;
    setState(() => _confirming = true);
    final bool? confirmed;
    try {
      confirmed = await showAdaptiveAlertDialog<bool>(
        context: context,
        title: '取消预约？',
        message:
            '${record.name}\n${record.date}  ${record.startTime}–${record.endTime}',
        actions: const [
          AdaptiveAlertAction(label: '保留预约', value: false),
          AdaptiveAlertAction(
            label: '取消预约',
            value: true,
            isDestructive: true,
          ),
        ],
      );
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
    if (confirmed != true ||
        !mounted ||
        !_isReady ||
        _identityKey != expectedKey) {
      return;
    }

    final request = _request;
    setState(() => _cancellingId = record.id);
    try {
      await widget.service.cancelReservation(record);
      unawaited(_reminders?.reservationCancelled(record.id));
      if (!mounted || request != _request || _identityKey != expectedKey) {
        return;
      }
      widget.onCancelled();
      showAdaptiveFeedback(
        context: context,
        message: '预约已取消',
        style: AdaptiveFeedbackStyle.success,
      );
      setState(() => _cancellingId = null);
      await _load(page: 1);
    } catch (error) {
      if (!mounted || request != _request || _identityKey != expectedKey) {
        return;
      }
      setState(() => _cancellingId = null);
      showAdaptiveFeedback(
        context: context,
        message: error.toString(),
        style: AdaptiveFeedbackStyle.error,
      );
    }
  }

  TpBadgeTone _recordTone(LibraryReservationRecord record) {
    final label = record.statusLabel;
    if (record.canCancel || label.contains('待')) return TpBadgeTone.warning;
    if (label.contains('已签到') ||
        label.contains('使用中') ||
        label.contains('完成') ||
        label.contains('生效')) {
      return TpBadgeTone.success;
    }
    if (label.contains('违约') ||
        label.contains('失约') ||
        label.contains('异常')) {
      return TpBadgeTone.danger;
    }
    if (label.contains('取消') || label.contains('结束')) {
      return TpBadgeTone.muted;
    }
    return TpBadgeTone.info;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final topInset = AdaptiveNavigationScaffold.contentTopInsetOf(
      context,
      extra: TpTokens.space3,
    );
    final canRefresh =
        _isReady && !_loading && !_confirming && _cancellingId == null && _exportingId == null;

    return Scaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar:
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: '我的预约',
          leadingItems: const [
            IosNativeNavigationBarItem(
              id: 'back',
              title: '返回',
              sfSymbol: 'chevron.left',
              accessibilityLabel: '返回图书馆预约',
              placementGroup: 'leading-main',
            ),
          ],
          trailingItems: [
            IosNativeNavigationBarItem(
              id: 'refresh',
              sfSymbol: 'arrow.clockwise',
              accessibilityLabel: '刷新预约记录',
              enabled: canRefresh,
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') unawaited(maybePopAdaptivePage<void>(context));
            if (id == 'refresh' && canRefresh) unawaited(_load(page: 1));
          },
        ),
        material: () => BlurredAppBar(
          title: const Text('我的预约'),
          actions: [
            PageRefreshButton(
              onRefresh: () => _load(page: 1),
              enabled:
                  _isReady && !_confirming && _cancellingId == null && _exportingId == null,
              refreshing: _loading,
            ),
            if (!isDesktop())
              TpIconButton(
                tooltip: '刷新预约记录',
                onPressed: canRefresh ? () => unawaited(_load(page: 1)) : null,
                icon: TpIcons.refresh,
              ),
          ],
        ),
      ),
      body: !_isReady
          ? Padding(
              padding: EdgeInsets.only(top: topInset),
              child: const CampusPrerequisiteView(
                icon: TpIcons.library,
                title: '图书馆预约',
              ),
            )
          : PageRefreshIndicator(
              onRefresh: () => _load(page: 1),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  TpTokens.pageHorizontalPadding,
                  topInset,
                  TpTokens.pageHorizontalPadding,
                  MediaQuery.paddingOf(context).bottom + TpTokens.space5,
                ),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AdaptiveSegmentedControl(
                            value: _history ? 1 : 0,
                            segments: const ['当前预约', '历史记录'],
                            enabled: !_confirming && _cancellingId == null && _exportingId == null,
                            onChanged: (index) => _selectHistory(index == 1),
                          ),
                          const SizedBox(height: TpTokens.sectionGap),
                          if (_reminders case final reminders? when reminders.supported) ...[
                            _reminderSettings(reminders),
                            const SizedBox(height: TpTokens.sectionGap),
                          ],
                          TpSkeletonTransition(
                            loading: _loading && _records.isEmpty,
                            semanticLabel: '正在加载预约记录',
                            skeleton: _LibraryRecordListSkeleton(
                              showActions: !_history,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: _buildRecordsContent(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _reminderSettings(LibrarySignInReminderService reminders) {
    return ListenableBuilder(
      listenable: reminders,
      builder: (context, _) {
        final colors = context.tpColors;
        final needsNotifications = reminders.needsNotificationPermission;
        final hasExactAlarmRow = reminders.needsExactAlarmPermission;
        final hasPreviewRow = kDebugMode && reminders.enabled;
        return TpCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TpCell(
                title: '系统签到提醒',
                subtitle: '签到截止前 15 分钟通知',
                showDivider: needsNotifications || hasExactAlarmRow || hasPreviewRow,
                onTap: () => unawaited(reminders.setEnabled(!reminders.enabled)),
                trailing: AdaptiveSwitch(
                  value: reminders.enabled,
                  semanticLabel: '系统签到提醒',
                  onChanged: (value) => unawaited(reminders.setEnabled(value)),
                ),
              ),
              if (needsNotifications)
                TpCell(
                  icon: TpIcons.bell,
                  iconColor: colors.textSecondary,
                  title: '在系统设置中允许通知',
                  subtitle: 'TechPie 需要通知权限才能发送签到提醒。',
                  showChevron: true,
                  showDivider: hasExactAlarmRow || hasPreviewRow,
                  onTap: () => unawaited(reminders.openNotificationSettings()),
                ),
              if (hasExactAlarmRow)
                TpCell(
                  icon: TpIcons.clock,
                  iconColor: colors.textSecondary,
                  title: '允许准时提醒',
                  showChevron: true,
                  showDivider: hasPreviewRow,
                  onTap: () => unawaited(reminders.openExactAlarmSettings()),
                ),
              if (hasPreviewRow)
                TpCell(
                  icon: TpIcons.bell,
                  iconColor: colors.textSecondary,
                  title: '发送测试通知',
                  showChevron: true,
                  onTap: () async {
                    if (await reminders.preview() || !context.mounted) return;
                    showAdaptiveFeedback(
                      context: context,
                      message: '请在系统设置中允许 TechPie 发通知',
                      style: AdaptiveFeedbackStyle.info,
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _buildRecordsContent(BuildContext context) {
    final colors = context.tpColors;
    if (_loading && _records.isEmpty) {
      return const [];
    }
    if (_error != null && _records.isEmpty) {
      return [
        TpStateCard.error(
          title: '无法加载预约',
          message: _error,
          onPrimaryAction: () => unawaited(_load()),
        ),
      ];
    }

    final canPage =
        !_loading && !_confirming && _cancellingId == null && _exportingId == null;
    return [
      if (_error != null) ...[
        TpCard(
          color: colors.opaqueDangerContainer,
          borderColor: colors.dangerRed.withValues(alpha: 0.35),
          child: TpCell(
            icon: TpIcons.alertCircle,
            iconColor: colors.dangerRed,
            title: _error!,
            trailing: TpIconButton(
              tooltip: '重试',
              onPressed: () => unawaited(_load()),
              icon: TpIcons.refresh,
              color: colors.dangerRed,
            ),
          ),
        ),
        const SizedBox(height: TpTokens.sectionGap),
      ],
      if (_records.isEmpty)
        const TpStateCard.empty(
          icon: TpIcons.calendarCheck,
          title: '暂无预约',
          message: '这里还没有可显示的预约记录。',
        )
      else
        for (var i = 0; i < _records.length; i++) ...[
          if (i > 0) const SizedBox(height: TpTokens.sectionGap),
          _recordCard(context, _records[i]),
        ],
      if (_page > 1 || _hasMore) ...[
        const SizedBox(height: TpTokens.space4),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: TpTokens.space3,
          runSpacing: TpTokens.space2,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 112),
              child: AdaptiveButton(
                onPressed: _page > 1 && canPage
                    ? () => unawaited(_load(page: _page - 1))
                    : null,
                icon: TpIcons.chevronLeft,
                sfSymbol: 'chevron.left',
                label: '上一页',
                role: AdaptiveButtonRole.plain,
                height: 40,
              ),
            ),
            Semantics(
              label: '第 $_page 页',
              child: Text(
                '第 $_page 页',
                style: TpTypography.itemMeta(colors),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 112),
              child: AdaptiveButton(
                onPressed: _hasMore && canPage
                    ? () => unawaited(_load(page: _page + 1))
                    : null,
                icon: TpIcons.chevronRight,
                sfSymbol: 'chevron.right',
                label: '下一页',
                role: AdaptiveButtonRole.plain,
                height: 40,
              ),
            ),
          ],
        ),
      ],
      if (_loading && _records.isNotEmpty)
        const Padding(
          padding: EdgeInsets.only(top: TpTokens.space4),
          child: Center(child: AdaptiveActivityIndicator(size: 20)),
        ),
    ];
  }

  Widget _recordCard(BuildContext context, LibraryReservationRecord record) {
    final cancelling = _cancellingId == record.id;
    final cancellationUnconfirmed = widget.service.cancellationAwaitingConfirmation(record);
    final showActions = !_history && !cancellationUnconfirmed;
    final canExport = showActions && record.canExportCalendar;
    final canCancel = showActions && record.canCancel;
    final actionsEnabled =
        !_loading && !_confirming && _cancellingId == null && _exportingId == null;
    final signIn = record.signInWindow;
    return TpCard(
      padding: const EdgeInsets.fromLTRB(
        TpTokens.cardPaddingHorizontal,
        TpTokens.space3,
        TpTokens.cardPaddingHorizontal,
        TpTokens.space3,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      record.name,
                      style: TpTypography.cardTitle(context.tpColors),
                    ),
                    const SizedBox(height: TpTokens.space1),
                    Text(
                      '${record.typeLabel} · ${record.date} · '
                      '${record.startTime}–${record.endTime}',
                      style: TpTypography.itemMeta(context.tpColors),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: TpTokens.space2),
              TpBadge(
                label: record.statusLabel,
                tone: _recordTone(record),
              ),
            ],
          ),
          if (!_history && record.awaitsSignIn) ...[
            const SizedBox(height: TpTokens.space2),
            if (signIn.end case final deadline?)
              Text('请在 $deadline 前签到', style: TpTypography.itemTitle(context.tpColors)),
            if (signIn.start case final start?)
              Text('签到开始 $start', style: TpTypography.itemMeta(context.tpColors)),
            if (record.signInLocation case final location?)
              Text(location, style: TpTypography.itemMeta(context.tpColors)),
          ],
          if (cancellationUnconfirmed) ...[
            const SizedBox(height: TpTokens.space2),
            Text('取消结果待确认，请核对预约状态。', style: TpTypography.itemMeta(context.tpColors)),
          ],
          if (canExport || canCancel) ...[
            const SizedBox(height: TpTokens.space3),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: TpTokens.space2,
              runSpacing: TpTokens.space1,
              children: [
                if (canExport)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 132),
                    child: AdaptiveButton(
                      onPressed: actionsEnabled && _exportingId == null
                          ? () => unawaited(_exportCalendar(record))
                          : null,
                      icon: TpIcons.calendarPlus,
                      sfSymbol: 'calendar.badge.plus',
                      label: '导出日历',
                      role: AdaptiveButtonRole.plain,
                      loading: _exportingId == record.id,
                      height: 44,
                    ),
                  ),
                if (canCancel)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 132),
                    child: AdaptiveButton(
                      onPressed: actionsEnabled
                          ? () => unawaited(_confirmCancel(record))
                          : null,
                      icon: TpIcons.close,
                      sfSymbol: 'calendar.badge.minus',
                      label: '取消预约',
                      role: AdaptiveButtonRole.destructive,
                      loading: cancelling,
                      height: 44,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LibraryRecordListSkeleton extends StatelessWidget {
  const _LibraryRecordListSkeleton({required this.showActions});

  final bool showActions;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    const titleFactors = [0.54, 0.44, 0.60];
    const metaFactors = [0.76, 0.68, 0.72];

    return TpSkeletonScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < titleFactors.length; i++) ...[
            if (i > 0) const SizedBox(height: TpTokens.sectionGap),
            TpCard(
              padding: const EdgeInsets.fromLTRB(
                TpTokens.cardPaddingHorizontal,
                TpTokens.space3,
                TpTokens.cardPaddingHorizontal,
                TpTokens.space3,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TpSkeletonText(
                              style: TpTypography.cardTitle(colors),
                              widthFactor: titleFactors[i],
                            ),
                            const SizedBox(height: TpTokens.space1),
                            TpSkeletonText(
                              style: TpTypography.itemMeta(colors),
                              widthFactor: metaFactors[i],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: TpTokens.space2),
                      const TpSkeleton.pill(width: 52, height: 20),
                    ],
                  ),
                  if (showActions) ...[
                    const SizedBox(height: TpTokens.space3),
                    const Wrap(
                      alignment: WrapAlignment.end,
                      spacing: TpTokens.space2,
                      runSpacing: TpTokens.space1,
                      children: [
                        TpSkeleton(
                          width: 108,
                          height: 44,
                          borderRadius: TpTokens.radiusS,
                        ),
                        TpSkeleton(
                          width: 108,
                          height: 44,
                          borderRadius: TpTokens.radiusS,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
