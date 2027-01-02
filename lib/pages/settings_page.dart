import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../components/components.dart';
import '../models/third_party_account.dart';
import '../services/api_base_url.dart';
import '../services/auth_service.dart';
import '../services/class_reminder_service.dart';
import '../services/deadline_widget_service.dart';
import '../services/debug_logger.dart';
import '../services/feedback_service.dart';
import '../services/http_client.dart';
import '../services/island_service.dart';
import '../services/service_provider.dart';
import '../services/storage_service.dart';
import '../services/sync_service.dart';
import '../services/theme_service.dart';
import '../services/uni_auth_service.dart';
import '../services/update_service.dart';
import '../theme/theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/platform.dart';
import '../utils/product_version.dart';
import '../utils/reactive_projections.dart';
import '../utils/tg_springs.dart';
import '../utils/user_display_name.dart';
import '../widgets/adaptive_alert_dialog.dart';
import '../widgets/adaptive_button.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_progress_indicator.dart';
import '../widgets/adaptive_select.dart';
import '../widgets/adaptive_switch.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/desktop_popup.dart';
import '../widgets/experience_plan_notice.dart';
import '../widgets/ids_rebind_banner.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import '../widgets/uni_auth_login.dart';
import '../widgets/update_dialogs.dart';
import 'account_deletion_page.dart';
import 'announcement_history_page.dart';
import 'contributors_page.dart';
import 'debug_log_page.dart';
import 'developer_options_page.dart';
import 'feedback_page.dart';
import 'huawei_watch_page.dart';
import 'sync_settings_page.dart';
import 'third_party_accounts_page.dart';
import 'third_party_bind_page.dart';
import 'watch_settings_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  /// The stack a settings subpage is pushed onto in the tablet (600–959dp)
  /// band. On desktop (>= 960dp), DesktopShell already wraps this tab in a
  /// content Navigator, so mounting a second one would be redundant.
  final _nestedNavigatorKey = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    if (usesSidebarLayout(context) && !usesDesktopSidebarShell(context)) {
      return NavigatorPopHandler(
        onPopWithResult: (_) => _nestedNavigatorKey.currentState?.pop(),
        child: Navigator(
          key: _nestedNavigatorKey,
          onGenerateRoute: (settings) => adaptivePageRoute<void>(
            settings: settings,
            builder: (_) => const _SettingsBody(),
          ),
        ),
      );
    }

    return const _SettingsBody();
  }
}

class _SettingsBody extends StatefulWidget {
  const _SettingsBody();

  @override
  State<_SettingsBody> createState() => _SettingsBodyState();
}

class _SettingsBodyState extends State<_SettingsBody> {
  static const double _loggedOutAvatarSize = 72.0;

  String _appVersion = '';
  bool _checkingUpdate = false;
  bool _wasVisible = false;
  IslandCapability? _islandCapability;
  final ValueNotifier<double> _profileScrollOffset = ValueNotifier<double>(0.0);
  final GlobalKey _scrollContentKey = GlobalKey();
  bool? _lastLoggedIn;
  double? _lastSnapExtent;
  bool _reconcilingScroll = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAppVersion());
  }

  @override
  void dispose() {
    _profileScrollOffset.dispose();
    super.dispose();
  }

  void _syncProfileScrollOffset(double pixels) {
    final double next = pixels.clamp(-80.0, 360.0);
    if ((next - _profileScrollOffset.value).abs() >= 0.05 ||
        (next == 0.0 && _profileScrollOffset.value != 0.0)) {
      _profileScrollOffset.value = next;
    }
  }

  bool _onProfileScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    _syncProfileScrollOffset(notification.metrics.pixels);
    return false;
  }

  bool _onProfileScrollMetrics(ScrollMetricsNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    _syncProfileScrollOffset(notification.metrics.pixels);
    return false;
  }

  void _scheduleScrollReconciliation({
    required double previousSnapExtent,
    required double nextSnapExtent,
  }) {
    if (_reconcilingScroll) return;
    _reconcilingScroll = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reconcilingScroll = false;
      if (!mounted) return;
      final contentContext = _scrollContentKey.currentContext;
      final position = contentContext != null
          ? Scrollable.maybeOf(contentContext)?.position
          : null;
      if (position == null ||
          !position.hasPixels ||
          !position.hasContentDimensions) {
        return;
      }
      final double current = position.pixels;
      final bool wasSnapped =
          previousSnapExtent > 0 && (current - previousSnapExtent).abs() <= 4.0;
      final bool inIntermediateZone =
          current > 0.5 && current < nextSnapExtent - 0.5;

      double target = current;
      if (wasSnapped) {
        target = position.maxScrollExtent >= nextSnapExtent
            ? nextSnapExtent
            : 0.0;
      } else if (inIntermediateZone) {
        target = current >= nextSnapExtent * 0.45 &&
                position.maxScrollExtent >= nextSnapExtent
            ? nextSnapExtent
            : 0.0;
      }
      target = target.clamp(position.minScrollExtent, position.maxScrollExtent);

      if ((target - current).abs() > 0.5) {
        position.jumpTo(target);
      } else {
        _syncProfileScrollOffset(current);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // ignore: deprecated_member_use
    final isVisible = TickerMode.of(context);
    if (isVisible && !_wasVisible) unawaited(_loadIslandCapability());
    _wasVisible = isVisible;
  }

  Future<void> _loadIslandCapability() async {
    final island = ServiceProvider.of(context).islandService;
    if (island == null || !island.supported) return;
    final capability = await island.capability();
    if (mounted) setState(() => _islandCapability = capability);
  }

  Future<void> _setIslandEnabled(IslandService island, bool value) async {
    await island.setEnabled(value);
    if (!mounted) return;
    setState(() {});
    await _loadIslandCapability();
  }

  Future<void> _setDeadlineWidgetsEnabled(
    StorageService storage,
    DeadlineWidgetService widgetService,
    bool value,
  ) async {
    await storage.setDeadlineWidgetsEnabled(value);
    await widgetService.setEnabled(value);
    if (mounted) setState(() {});
  }

  String get _islandSubtitle {
    final capability = _islandCapability;
    if (capability == null) return '显示当前课程、下一节课和即将到期的 Deadline';
    if (!capability.notificationsEnabled) return '请允许 TechPie 发送通知';
    return switch (capability.displayBackend) {
      'hyper_island' => '通过 HyperOS 超级岛显示',
      'live_update' => '通过 Android 实时通知显示',
      _ when capability.islandLikely && !capability.islandGranted =>
        '尚未授权 HyperOS 超级岛，当前通过普通常驻通知显示',
      _ => '通过普通常驻通知显示（非 HyperOS 超级岛）',
    };
  }

  Future<void> _loadAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      if (info.version.isEmpty) {
        debugPrint(
          'PackageInfo returned an empty version '
          '(appName="${info.appName}", packageName="${info.packageName}", '
          'buildNumber="${info.buildNumber}")',
        );
      }
      setState(() {
        _appVersion = info.buildNumber.isNotEmpty
            ? '${info.version}+${info.buildNumber}'
            : info.version;
      });
    } catch (error) {
      debugPrint('PackageInfo.fromPlatform failed: ${error.runtimeType}');
    }
  }

  Future<void> _checkForUpdate() async {
    final updateService = ServiceProvider.of(context).updateService;
    final source = updateService.source;
    final current = ProductVersion.tryParse(_appVersion);
    if (current == null) {
      await showAdaptiveAlertDialog<void>(
        context: context,
        title: '无法检查更新',
        message: '无法识别当前版本号（$_appVersion）。',
        actions: const [AdaptiveAlertAction<void>(label: '好')],
      );
      return;
    }

    setState(() => _checkingUpdate = true);
    try {
      final release = await updateService.checkForUpdate(
        current,
        source: source,
      );
      if (!mounted) return;

      if (release == null) {
        await showUpToDateDialog(context, _appVersion, source: source);
        return;
      }
      await showUpdateAvailableDialog(context, release);
    } on UpdateCheckException catch (error) {
      if (!mounted) return;
      await showUpdateFailureDialog(
        context,
        message: error.message,
        source: source,
      );
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  @override
  Widget build(BuildContext context) => _buildSettingsScaffold(context);

  Widget _buildSettingsScaffold(BuildContext context) {
    final colors = context.tpColors;
    final sp = ServiceProvider.of(context);
    final auth = sp.authService;
    final logger = sp.debugLogger;
    final storage = sp.storageService;
    final themeService = sp.themeService;
    final tpAuth = sp.thirdPartyAuthService;
    final campusCard = sp.campusCardService;
    final updateSourceLabel = sp.updateService.source.label;
    final media = MediaQuery.of(context);
    final statusTop = math.max(media.padding.top, media.viewPadding.top);
    final bool useFloatingAbsorption =
        AdaptiveNavigationScaffold.extendsBodyBehindAppBar();
    // Leave a comfortable breathing margin (24dp) below the status bar so the
    // centered hero avatar never feels cramped against the top edge, while
    // avoiding a huge 56dp toolbar + extra 20pt void.
    final double listTopPadding =
        useFloatingAbsorption ? (statusTop + TpTokens.space5) : 0.0;
    final double restAvatarTop = listTopPadding;

    return ListenableBuilder(
      listenable: Listenable.merge([
        auth,
        themeService,
        tpAuth,
        campusCard,
        sp.syncService,
        if (sp.telemetry != null) sp.telemetry!,
        if (sp.spendingAlertService != null) sp.spendingAlertService!,
        if (sp.classReminderService != null) sp.classReminderService!,
        if (sp.librarySignInReminderService != null)
          sp.librarySignInReminderService!,
      ]),
      builder: (context, _) {
        final session = auth.session;
        final displayName = resolveUserDisplayName(
          session: session,
          idsRealName: tpAuth.idsAccount?.name,
          campusCardOwnerName: campusCard.cachedOwnerName,
        );
        final resolvedTitle = session != null
            ? (displayName.isNotEmpty ? displayName : session.userId)
            : '登录 TechPie';
        final resolvedSubtitle = session != null
            ? 'GeekPie Uni-Auth'
            : '通过 GeekPie Uni-Auth 同步课表与校园服务';
        final Widget? resolvedBadge = session != null
            ? const TpBadge(
                label: '在线',
                tone: TpBadgeTone.success,
              )
            : null;
        final avatarLabel =
            session != null ? userAvatarLabel(displayName) : '';
        final List<TpPopupMenuItem> moreMenuItems = <TpPopupMenuItem>[
          if (session != null) ...<TpPopupMenuItem>[
            TpPopupMenuItem(
              icon: TpIcons.linkedAccounts,
              label: '第三方账号',
              onTap: () => unawaited(
                pushAdaptivePage<void>(
                  context,
                  builder: (_) => const ThirdPartyAccountsPage(),
                ),
              ),
            ),
            TpPopupMenuItem(
              icon: TpIcons.sync,
              label: '云同步',
              onTap: () => unawaited(
                pushAdaptivePage<void>(
                  context,
                  builder: (_) => const SyncSettingsPage(),
                ),
              ),
            ),
          ] else
            TpPopupMenuItem(
              icon: TpIcons.login,
              label: '通过 GeekPie Uni-Auth 登录',
              onTap: () => unawaited(startUniAuthLogin(context)),
            ),
          TpPopupMenuItem(
            icon: TpIcons.refresh,
            label: '检查更新',
            enabled: _appVersion.isNotEmpty && !_checkingUpdate,
            onTap: () => unawaited(
              sp.announcements?.duringUpdatePrompt(_checkForUpdate) ??
                  _checkForUpdate(),
            ),
          ),
          if (session != null) ...<TpPopupMenuItem>[
            const TpPopupMenuItem.gap(),
            TpPopupMenuItem(
              icon: TpIcons.logout,
              label: '退出登录',
              destructive: true,
              onTap: () => unawaited(_confirmLogout(auth)),
            ),
          ],
        ];
        final appBar = AdaptiveNavigationScaffold.adaptiveBar(
          ios: () => IosNativeNavigationBar(
            title: resolvedTitle,
            largeTitleMode: true,
          ),
          // Title & GeekPie Uni-Auth glide smoothly into the top-left of this
          // bar via TpProfileAbsorptionOverlay; top-right '...' balances the bar.
          material: () => BlurredAppBar(
            actions: <Widget>[
              TpPopupMenuButton(
                key: const ValueKey('settings.more-menu'),
                icon: TpIcons.more,
                tooltip: '更多操作',
                items: moreMenuItems,
              ),
            ],
          ),
        );
        // Match avatar slot, collapseDistance, snapExtent, and frost delay to
        // the true hero geometry in both signed-in (88dp avatar -> first card)
        // and signed-out (72dp brand badge -> login CTA button) states.
        final double avatarSize = session == null
            ? _loggedOutAvatarSize
            : TpProfileHeader.defaultAvatarSize;
        final double appBarBottom = statusTop + adaptiveTopBarHeight();
        final TpProfileHeaderMetrics profileMetrics =
            TpProfileHeaderMetrics.resolve(
          context,
          listTopPadding: listTopPadding,
          appBarBottom: appBarBottom,
          avatarSize: avatarSize,
          hasSubtitle: resolvedSubtitle.isNotEmpty || resolvedBadge != null,
          hasAction: session == null,
          bottomPadding: TpTokens.space4,
        );
        final double snapExtent = profileMetrics.snapExtent;
        final double collapseDistance = profileMetrics.collapseDistance;
        final double frostStartOffset = profileMetrics.frostStartOffset;
        if (useFloatingAbsorption) {
          final bool isLoggedIn = session != null;
          final double? previousSnapExtent = _lastSnapExtent;
          final bool authChanged =
              _lastLoggedIn != null && _lastLoggedIn != isLoggedIn;
          final bool snapChanged = previousSnapExtent != null &&
              (previousSnapExtent - snapExtent).abs() > 0.5;
          _lastLoggedIn = isLoggedIn;
          _lastSnapExtent = snapExtent;
          if (authChanged || snapChanged) {
            _scheduleScrollReconciliation(
              previousSnapExtent: previousSnapExtent ?? snapExtent,
              nextSnapExtent: snapExtent,
            );
          }
        }
        final boundCount =
            tpAuth.boundPlatforms.length + (campusCard.configured ? 1 : 0);
            final island = sp.islandService;
            final spending = sp.spendingAlertService;
            final classReminders = sp.classReminderService;
            final libraryReminders = sp.librarySignInReminderService;
            final hasDeadlineWidgets =
                isLinux() && sp.deadlineWidgetService != null;
            final hasIsland = island != null && island.supported;
            final hasSpending = spending != null && spending.supported;
            final hasClassReminders =
                classReminders != null && classReminders.supported;

            final deviceEntries = <Widget Function(bool showDivider)>[
              if (_showsHuaweiWatch)
                (showDivider) => TpCell(
                      icon: TpIcons.watch,
                      iconColor: colors.textSecondary,
                      title: 'Huawei Watch',
                      showChevron: true,
                      showDivider: showDivider,
                      onTap: () => unawaited(
                        pushAdaptivePage<void>(
                          context,
                          builder: (_) => const HuaweiWatchPage(),
                        ),
                      ),
                    ),
              if (supportsAppleWatch())
                (showDivider) => TpCell(
                      icon: TpIcons.watch,
                      iconColor: colors.textSecondary,
                      title: 'Apple Watch',
                      showChevron: true,
                      showDivider: showDivider,
                      onTap: () => unawaited(
                        pushAdaptivePage<void>(
                          context,
                          builder: (_) => const WatchSettingsPage(),
                        ),
                      ),
                    ),
              if (hasDeadlineWidgets)
                (showDivider) => TpCell(
                      key: const ValueKey('settings.deadline-widgets'),
                      icon: TpIcons.activities,
                      iconColor: colors.textSecondary,
                      title: '桌面小组件',
                      subtitle: '与桌面共享 Deadline 的标题与时间；TechPie 关闭时展示本地缓存',
                      showDivider: showDivider,
                      trailing: AdaptiveSwitch(
                        value: storage.deadlineWidgetsEnabled,
                        onChanged: (value) => unawaited(
                          _setDeadlineWidgetsEnabled(
                            storage,
                            sp.deadlineWidgetService!,
                            value,
                          ),
                        ),
                      ),
                      onTap: () => unawaited(
                        _setDeadlineWidgetsEnabled(
                          storage,
                          sp.deadlineWidgetService!,
                          !storage.deadlineWidgetsEnabled,
                        ),
                      ),
                    ),
              if (hasIsland)
                (showDivider) => TpCell(
                      key: const ValueKey('settings.island'),
                      icon: TpIcons.bellRing,
                      iconColor: colors.textSecondary,
                      title: '课程与 Deadline 通知',
                      subtitle: _islandSubtitle,
                      showDivider: showDivider,
                      trailing: AdaptiveSwitch(
                        value: storage.islandEnabled,
                        onChanged: (value) =>
                            unawaited(_setIslandEnabled(island, value)),
                      ),
                      onTap: () => unawaited(
                        _setIslandEnabled(island, !storage.islandEnabled),
                      ),
                    ),
              if (hasSpending)
                (showDivider) => TpCell(
                      key: const ValueKey('settings.spending-alerts'),
                      icon: TpIcons.bell,
                      iconColor: colors.textSecondary,
                      title: '校园卡消费提醒',
                      subtitle: '刷新发现新消费时通知；后台检查受系统调度限制',
                      showDivider: showDivider,
                      trailing: AdaptiveSwitch(
                        value: spending.enabled,
                        onChanged: (value) =>
                            unawaited(spending.setEnabled(value)),
                      ),
                      onTap: () =>
                          unawaited(spending.setEnabled(!spending.enabled)),
                    ),
              if (hasClassReminders)
                (showDivider) => TpCell(
                      key: const ValueKey('settings.class-reminders'),
                      icon: TpIcons.clock,
                      iconColor: colors.textSecondary,
                      title: '课前与考前提醒',
                      subtitle: '在上课和考试开始前发送本地通知（含教室与考场信息）',
                      showDivider: showDivider,
                      trailing: AdaptiveSwitch(
                        value: classReminders.enabled,
                        onChanged: (value) =>
                            unawaited(classReminders.setEnabled(value)),
                      ),
                      onTap: () => unawaited(
                        classReminders.setEnabled(!classReminders.enabled),
                      ),
                    ),
              if (hasClassReminders && classReminders.enabled)
                (showDivider) => TpCell(
                      key: const ValueKey('settings.class-reminder-lead'),
                      icon: TpIcons.sliders,
                      iconColor: colors.textSecondary,
                      title: '提前提醒时间',
                      showDivider: showDivider,
                      trailing: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 132),
                        child: AdaptiveSelect(
                          accessibilityLabel: '提前提醒时间',
                          value: '${classReminders.leadMinutes}',
                          useIosNativeMenu: true,
                          width: 124,
                          options: [
                            for (final m
                                in ClassReminderService.supportedLeadMinutes)
                              AdaptiveSelectOption(
                                value: '$m',
                                label: '提前 $m 分钟',
                              ),
                          ],
                          onChanged: (value) => unawaited(
                            classReminders.setLeadMinutes(int.parse(value)),
                          ),
                        ),
                      ),
                    ),
              if (libraryReminders != null && libraryReminders.supported)
                (showDivider) => TpCell(
                      key: const ValueKey('settings.library-sign-in-reminders'),
                      icon: TpIcons.library,
                      iconColor: colors.textSecondary,
                      title: '图书馆签到提醒',
                      subtitle: '签到截止前 15 分钟通知',
                      showDivider: showDivider,
                      trailing: AdaptiveSwitch(
                        value: libraryReminders.enabled,
                        onChanged: (value) => unawaited(libraryReminders.setEnabled(value)),
                      ),
                      onTap: () =>
                          unawaited(libraryReminders.setEnabled(!libraryReminders.enabled)),
                    ),
              if (libraryReminders != null && libraryReminders.needsNotificationPermission)
                (showDivider) => TpCell(
                      title: '在系统设置中允许通知',
                      subtitle: 'TechPie 需要通知权限才能发送图书馆签到提醒。',
                      icon: TpIcons.bell,
                      iconColor: colors.textSecondary,
                      showChevron: true,
                      showDivider: showDivider,
                      onTap: () => unawaited(libraryReminders.openNotificationSettings()),
                    ),
              if (libraryReminders != null && libraryReminders.needsExactAlarmPermission)
                (showDivider) => TpCell(
                      title: '允许图书馆准时提醒',
                      icon: TpIcons.clock,
                      iconColor: colors.textSecondary,
                      showChevron: true,
                      showDivider: showDivider,
                      onTap: () => unawaited(libraryReminders.openExactAlarmSettings()),
                    ),
            ];

            return Stack(
              children: [
                AdaptiveNavigationScaffold(
                  extendBodyBehindAppBar:
                      AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
                  clipBodyBelowAppBar: true,
                  appBarScrollStartOffset: frostStartOffset,
                  appBarScrollFadeDistance: 32.0,
                  appBar: appBar,
                  body: ColoredBox(
                    color: colors.canvas,
                    child: NotificationListener<ScrollMetricsNotification>(
                      onNotification: _onProfileScrollMetrics,
                      child: NotificationListener<ScrollNotification>(
                        onNotification: _onProfileScroll,
                        child: ListView(
                          physics: useFloatingAbsorption
                              ? TpProfileSnapScrollPhysics(
                                  snapExtent: snapExtent,
                                )
                              : null,
                          padding: EdgeInsets.fromLTRB(
                            TpTokens.pageHorizontalPadding,
                            listTopPadding,
                            TpTokens.pageHorizontalPadding,
                            AppShellMetrics.bottomContentPaddingOf(context),
                          ),
                          children: [
                            TpPageBody(
                              key: _scrollContentKey,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  // 0. Telegram-style separated centered profile hero
                                  TpProfileHeader(
                                    key: const ValueKey(
                                      'settings.profile-header',
                                    ),
                                    title: resolvedTitle,
                                    avatarName: avatarLabel,
                                    avatarSize: avatarSize,
                                    avatar: session == null
                                        ? const TpBrandMark(
                                            size: _loggedOutAvatarSize,
                                            variant: TpBrandMarkVariant.badge,
                                          )
                                        : null,
                                    online: session != null,
                                    subtitle: resolvedSubtitle,
                                    badge: resolvedBadge,
                                    action: session == null
                                        ? AdaptiveButton(
                                            key: const ValueKey(
                                              'settings.login-cta',
                                            ),
                                            icon: TpIcons.login,
                                            sfSymbol:
                                                'person.crop.circle.badge.plus',
                                            label: '通过 GeekPie Uni-Auth 登录',
                                            role: AdaptiveButtonRole.prominent,
                                            height: 44,
                                            accessibilityLabel: '登录 TechPie',
                                            onPressed: () => unawaited(
                                              startUniAuthLogin(context),
                                            ),
                                          )
                                        : null,
                                    hideAvatarForOverlay: useFloatingAbsorption,
                                    hideTitleForOverlay: useFloatingAbsorption,
                                    scrollOffsetListenable:
                                        _profileScrollOffset,
                                    collapseDistance: collapseDistance,
                                    padding: const EdgeInsets.only(
                                      bottom: TpTokens.space4,
                                    ),
                                  ),

                                if (tpAuth.needsIdsRebind ||
                                    storage.debugForceIdsRebindBanner) ...[
                                  IdsRebindBanner(
                                    onRebind: () => unawaited(
                                      pushAdaptivePage<void>(
                                        context,
                                        rootNavigator: true,
                                        builder: (_) =>
                                            const ThirdPartyBindPage(
                                          platform: ThirdPartyPlatform.ids,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: TpTokens.sectionGap),
                                ],

                                // 1. 账号与绑定（与居中大头像剥离的纯操作卡片）
                                _buildAccountSection(
                                  context: context,
                                  colors: colors,
                                  auth: auth,
                                  syncService: sp.syncService,
                                  boundCount: boundCount,
                                ),
                      const SizedBox(height: TpTokens.sectionGap),

                      // 2. 外观
                      TpSectionCard(
                        title: '外观',
                        children: [
                          _buildThemeModeRow(colors, themeService),
                          if (themeService.supportsColorSchemeSelection)
                            _buildThemeColorRow(context, colors, themeService),
                        ],
                      ),

                      // 3. 设备与提醒
                      if (deviceEntries.isNotEmpty) ...[
                        const SizedBox(height: TpTokens.sectionGap),
                        TpSectionCard(
                          title: '设备与提醒',
                          children: [
                            for (var i = 0; i < deviceEntries.length; i++)
                              deviceEntries[i](i < deviceEntries.length - 1),
                          ],
                        ),
                      ],

                      // 4. 网络（仅桌面端）
                      if (supportsInAppProxy()) ...[
                        const SizedBox(height: TpTokens.sectionGap),
                        TpSectionCard(
                          title: '网络',
                          children: [
                            TpCell(
                              key: const ValueKey('settings.app-proxy-address'),
                              icon: TpIcons.globe,
                              iconColor: colors.textSecondary,
                              title: '应用代理',
                              subtitle: '通过 HTTP 代理转发应用与登录请求',
                              value: _proxyValueLabel(storage),
                              showChevron: true,
                              onTap: () => unawaited(
                                _showProxySettings(storage, sp.uniAuthService),
                              ),
                            ),
                          ],
                        ),
                      ],

                      const SizedBox(height: TpTokens.sectionGap),

                      // 5. 支持与关于
                      TpSectionCard(
                        title: '支持与关于',
                        children: [
                          if (sp.announcements case final announcements?)
                            TpCell(
                              icon: TpIcons.bell,
                              iconColor: colors.textSecondary,
                              title: '历史公告',
                              showChevron: true,
                              onTap: () => unawaited(
                                pushAdaptivePage<void>(
                                  context,
                                  builder: (_) => AnnouncementHistoryPage(service: announcements),
                                ),
                              ),
                            ),
                          TpCell(
                            icon: TpIcons.feedback,
                            iconColor: colors.textSecondary,
                            title: '问题反馈 / 功能建议',
                            showChevron: true,
                            showDivider: true,
                            onTap: () => unawaited(
                              pushAdaptivePage<void>(
                                context,
                                builder: (_) => FeedbackPage(
                                  telemetry: sp.telemetry,
                                  service: FeedbackService(
                                    auth,
                                    apiBaseUrl(sp.storageService),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          _SettingsLogRow(logger: logger),
                          if (sp.telemetry case final metrics?) ...[
                            TpCell(
                              key: const ValueKey('settings.usage-statistics'),
                              icon: TpIcons.privacy,
                              iconColor: colors.textSecondary,
                              title: '用户体验计划',
                              subtitle: metrics.enabled
                                  ? '已参与，感谢帮助我们改进 TechPie（可随时关闭）'
                                  : '未参与，开启后仅发送匿名统计以帮助改进体验',
                              showDivider: true,
                              trailing: AdaptiveSwitch(
                                value: metrics.enabled,
                                onChanged: (value) => changeExperiencePlan(context, metrics, value),
                              ),
                              onTap: () => changeExperiencePlan(context, metrics, !metrics.enabled),
                            ),
                            TpCell(
                              icon: TpIcons.info,
                              iconColor: colors.textSecondary,
                              title: '查看用户体验计划说明',
                              showChevron: true,
                              showDivider: true,
                              onTap: () => unawaited(
                                showTgMorphDialog<void>(
                                  context: context,
                                  barrierColor:
                                      Colors.black.withValues(alpha: 0.42),
                                  builder: (_) => const ExperiencePlanNotice(),
                                ),
                              ),
                            ),
                          ],
                          TpCell(
                            icon: TpIcons.privacy,
                            iconColor: colors.textSecondary,
                            title: '隐私政策与使用支持',
                            showDivider: true,
                            trailing: Icon(
                              TpIcons.externalLink,
                              size: TpTokens.iconS,
                              color: colors.textMuted,
                            ),
                            onTap: () => unawaited(
                              launchUrl(
                                Uri.parse('https://techpie.geekpie.club/privacy'),
                                mode: LaunchMode.externalApplication,
                              ),
                            ),
                          ),
                          TpCell(
                            key: const ValueKey('settings.contributors'),
                            icon: TpIcons.gitBranch,
                            iconColor: colors.textSecondary,
                            title: '贡献者',
                            showChevron: true,
                            showDivider: true,
                            onTap: () => unawaited(
                              pushAdaptivePage<void>(
                                context,
                                builder: (_) => const ContributorsPage(),
                              ),
                            ),
                          ),
                          TpCell(
                            key: const ValueKey('settings.check-update'),
                            icon: TpIcons.refresh,
                            iconColor: colors.textSecondary,
                            title: '检查更新',
                            subtitle: _checkingUpdate
                                ? '正在检查最新版本…'
                                : (_appVersion.isEmpty
                                    ? '当前版本未知'
                                    : '点击检查 $updateSourceLabel 最新版本'),
                            value: _appVersion.isEmpty ? null : 'v$_appVersion',
                            trailing: _checkingUpdate
                                ? const AdaptiveActivityIndicator(
                                    size: 18,
                                    strokeWidth: 2,
                                  )
                                : null,
                            showChevron: !_checkingUpdate,
                            onTap: _appVersion.isEmpty || _checkingUpdate
                                ? null
                                : () => unawaited(
                                    sp.announcements?.duringUpdatePrompt(_checkForUpdate) ?? _checkForUpdate(),
                                  ),
                          ),
                        ],
                      ),

                      // 6. 账号操作（退出登录在前，注销账号在后）
                      if (auth.isLoggedIn) ...[
                        const SizedBox(height: TpTokens.sectionGap),
                        TpSectionCard(
                          title: '账号操作',
                          children: [
                            TpCell(
                              key: const ValueKey('settings.logout'),
                              icon: TpIcons.logout,
                              iconColor: colors.textSecondary,
                              title: '退出登录',
                              showDivider: true,
                              onTap: () => unawaited(_confirmLogout(auth)),
                            ),
                            TpCell(
                              key: const ValueKey('settings.delete-account'),
                              icon: TpIcons.delete,
                              title: '注销账号',
                              destructive: true,
                              showChevron: true,
                              onTap: () => unawaited(
                                pushAdaptivePage<void>(
                                  context,
                                  builder: (_) =>
                                      AccountDeletionPage(auth: auth),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],

                      // 7. 开发者选项（非 Release 折叠为单行入口）
                      if (!kReleaseMode) ...[
                        const SizedBox(height: TpTokens.sectionGap),
                        TpSectionCard(
                          title: '开发者',
                          children: [
                            _SettingsLogRow(logger: logger, developer: true),
                          ],
                        ),
                      ],
                      const SizedBox(height: TpTokens.space6),
                      const _SettingsBrandFooter(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
      if (useFloatingAbsorption)
        Positioned.fill(
          child: TpProfileAbsorptionOverlay(
            scrollOffset: _profileScrollOffset,
            restAvatarTop: restAvatarTop,
            avatarSize: avatarSize,
            collapseDistance: collapseDistance,
            avatarName: avatarLabel,
            title: resolvedTitle,
            subtitle: resolvedSubtitle,
            badge: resolvedBadge,
            dockedTitleRight: 56.0,
            customAvatar: session == null
                ? const TpBrandMark(
                    size: _loggedOutAvatarSize,
                    variant: TpBrandMarkVariant.badge,
                  )
                : null,
            online: session != null,
          ),
        ),
    ],
  );
      },
    );
  }

  Widget _buildAccountSection({
    required BuildContext context,
    required TpColors colors,
    required AuthService auth,
    required SyncService syncService,
    required int boundCount,
  }) {
    return TpSectionCard(
      title: '账号与同步',
      children: [
        TpCell(
          icon: TpIcons.linkedAccounts,
          iconColor: colors.textSecondary,
          title: '第三方账号',
          subtitle: '已绑定 $boundCount / 4 项 · IDS / eCard / Gradescope / Hydro',
          showChevron: true,
          showDivider: auth.isLoggedIn,
          onTap: () => unawaited(
            pushAdaptivePage<void>(
              context,
              builder: (_) => const ThirdPartyAccountsPage(),
            ),
          ),
        ),
        if (auth.isLoggedIn)
          TpCell(
            icon: TpIcons.sync,
            iconColor: colors.textSecondary,
            title: '云同步',
            subtitle: _cloudSyncSubtitle(syncService),
            showChevron: true,
            onTap: () => unawaited(
              pushAdaptivePage<void>(
                context,
                builder: (_) => const SyncSettingsPage(),
              ),
            ),
          ),
      ],
    );
  }

  bool get _showsHuaweiWatch => isAndroid();

  Widget _buildThemeModeRow(
    TpColors colors,
    ThemeService themeService,
  ) {
    final hasNext = themeService.supportsColorSchemeSelection;
    return AdaptiveNavigationScaffold.adaptiveChrome(
      ios: () => TpCell(
        icon: _themeModeIcon(themeService.mode),
        iconColor: colors.textSecondary,
        title: '主题模式',
        showDivider: hasNext,
        trailing: AdaptiveSelect(
          value: themeService.mode.name,
          placeholder: '选择主题',
          accessibilityLabel: '主题模式',
          shrinkWrap: true,
          iosButtonStyle: CNButtonStyle.plain,
          iosTint: colors.brandInk,
          options: [
            for (final mode in AppThemeMode.values)
              AdaptiveSelectOption(
                value: mode.name,
                label: mode.label,
                sfSymbol: switch (mode) {
                  AppThemeMode.system => 'circle.lefthalf.filled',
                  AppThemeMode.light => 'sun.max',
                  AppThemeMode.dark => 'moon',
                  AppThemeMode.amoled => 'moon.fill',
                },
              ),
          ],
          onChanged: (value) {
            final mode = AppThemeMode.values.firstWhere(
              (item) => item.name == value,
              orElse: () => AppThemeMode.system,
            );
            unawaited(themeService.setMode(mode));
          },
        ),
      ),
      material: () => Builder(
        builder: (tileContext) => TpCell(
          icon: _themeModeIcon(themeService.mode),
          iconColor: colors.textSecondary,
          title: '主题模式',
          value: themeService.mode.label,
          showChevron: true,
          showDivider: hasNext,
          onTap: () => _showThemePicker(tileContext, themeService),
        ),
      ),
    );
  }

  Widget _buildThemeColorRow(
    BuildContext context,
    TpColors colors,
    ThemeService themeService,
  ) {
    final brightness = Theme.of(context).brightness;
    return AdaptiveNavigationScaffold.adaptiveChrome(
      ios: () => TpCell(
        icon: TpIcons.sparkles,
        iconColor: colors.textSecondary,
        title: '主题色',
        trailing: AdaptiveSelect(
          value: themeService.colorScheme.name,
          placeholder: '选择主题色',
          accessibilityLabel: '主题色',
          shrinkWrap: true,
          iosButtonStyle: CNButtonStyle.plain,
          iosTint: colors.brandInk,
          options: [
            for (final scheme in AppColorScheme.values)
              AdaptiveSelectOption(
                value: scheme.name,
                label: themeService.colorSchemeLabel(scheme),
                sfSymbol: 'circle.fill',
                sfSymbolColor:
                    themeService.previewColorForScheme(scheme, brightness),
              ),
          ],
          onChanged: (value) => unawaited(
            themeService.setColorScheme(AppColorScheme.values.byName(value)),
          ),
        ),
      ),
      material: () => Builder(
        builder: (tileContext) => TpCell(
          icon: TpIcons.sparkles,
          iconColor: colors.textSecondary,
          title: '主题色',
          value: _colorSubtitle(themeService),
          showChevron: true,
          onTap: () => _showColorPicker(tileContext, themeService),
        ),
      ),
    );
  }

  IconData _themeModeIcon(AppThemeMode mode) => switch (mode) {
        AppThemeMode.system => TpIcons.smartphone,
        AppThemeMode.light => TpIcons.sun,
        AppThemeMode.dark => TpIcons.moon,
        AppThemeMode.amoled => TpIcons.amoled,
      };

  Future<void> _confirmLogout(AuthService auth) async {
    final ok = await showAdaptiveAlertDialog<bool>(
      context: context,
      title: '退出登录',
      message: '将清除当前设备上的登录状态和相关缓存数据。',
      actions: const [
        AdaptiveAlertAction<bool>(label: '取消', value: false),
        AdaptiveAlertAction<bool>(
          label: '退出登录',
          value: true,
          isDestructive: true,
        ),
      ],
    );

    if (ok == true) {
      await auth.logout();
    }
  }

  String _proxyValueLabel(StorageService storage) {
    if (storage.appProxyEnabled && storage.appProxyUrl.isNotEmpty) {
      return storage.appProxyUrl;
    }
    if (storage.appProxyUrl.isNotEmpty) {
      return '已停用';
    }
    return '跟随系统';
  }

  Future<void> _showProxySettings(
    StorageService storage,
    UniAuthService uniAuth,
  ) async {
    final result = await showTgMorphDialog<({bool enabled, String url})>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder: (_) => _ProxySettingsDialog(
        initialEnabled: storage.appProxyEnabled,
        initialUrl: storage.appProxyUrl,
      ),
    );
    if (result == null || !mounted) return;
    final proxy = normalizeAppProxy(result.url);
    if (result.enabled && !isValidAppProxy(proxy)) {
      await showAdaptiveAlertDialog<void>(
        context: context,
        title: '代理地址无效',
        message: '请使用 host:port 格式，例如 127.0.0.1:7890。',
        actions: const [AdaptiveAlertAction<void>(label: '好')],
      );
      return;
    }
    if (proxy.isEmpty || isValidAppProxy(proxy)) {
      await storage.setAppProxyUrl(proxy);
    }
    final active = result.enabled && isValidAppProxy(proxy);
    await storage.setAppProxyEnabled(active);
    final applied = active ? proxy : '';
    configureAppProxy(applied);
    uniAuth.setProxyUrl(applied);
    if (mounted) setState(() {});
  }

  void _showThemePicker(BuildContext context, ThemeService themeService) {
    if (usesSidebarLayout(context)) {
      showDesktopPopover(
        anchorContext: context,
        width: 260,
        placement: DesktopPopoverPlacement.belowEnd,
        offset: const Offset(0, 8),
        scrollable: true,
        builder: (context, close) {
          final theme = Theme.of(context);
          return DesktopPopoverSurface(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                  child: Text('选择主题模式', style: theme.textTheme.titleSmall),
                ),
                const TpDivider(height: 1),
                _ThemeModeOptions(
                  themeService: themeService,
                  desktop: true,
                  onSelected: (mode) {
                    unawaited(themeService.setMode(mode));
                    close();
                  },
                ),
              ],
            ),
          );
        },
      );
      return;
    }

    unawaited(
      AdaptiveNavigationScaffold.showSheet<void>(
        context: context,
        useRootNavigator: true,
        expandable: false,
        builder: (context, contentPadding) => Padding(
          padding: EdgeInsets.only(bottom: contentPadding.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                  '选择主题模式',
                  style: TpTypography.cardTitle(context.tpColors),
                ),
              ),
              _ThemeModeOptions(
                themeService: themeService,
                onSelected: (mode) {
                  unawaited(themeService.setMode(mode));
                  Navigator.pop(context);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _colorSubtitle(ThemeService themeService) {
    final label = themeService.colorSchemeLabel(themeService.colorScheme);
    if (themeService.colorScheme == AppColorScheme.system &&
        !themeService.systemDynamicColorAvailable) {
      return '$label（不可用，已回退科技红）';
    }
    return label;
  }

  void _showColorPicker(BuildContext context, ThemeService themeService) {
    if (usesSidebarLayout(context)) {
      showDesktopPopover(
        anchorContext: context,
        width: 260,
        placement: DesktopPopoverPlacement.belowEnd,
        offset: const Offset(0, 8),
        builder: (context, close) {
          final theme = Theme.of(context);
          final colors = context.tpColors;
          return DesktopPopoverSurface(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                    child: Text('选择主题色', style: theme.textTheme.titleSmall),
                  ),
                  const TpDivider(height: 1),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final scheme in AppColorScheme.values)
                            DesktopMenuRow(
                              selected: themeService.colorScheme == scheme,
                              leading: _ColorSwatchDot(
                                color: themeService.previewColorForScheme(
                                  scheme,
                                  theme.brightness,
                                ),
                              ),
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      themeService.colorSchemeLabel(scheme),
                                      style:
                                          theme.textTheme.bodyMedium?.copyWith(
                                        fontWeight:
                                            themeService.colorScheme == scheme
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                      ),
                                    ),
                                  ),
                                  if (themeService.colorScheme == scheme)
                                    Icon(
                                      TpIcons.check,
                                      size: TpTokens.iconS,
                                      color: colors.brandInk,
                                    ),
                                ],
                              ),
                              onTap: () {
                                unawaited(themeService.setColorScheme(scheme));
                                close();
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
      return;
    }

    unawaited(
      AdaptiveNavigationScaffold.showSheet<void>(
        context: context,
        useRootNavigator: true,
        expandable: true,
        title: '选择主题色',
        scrollBuilder: (context, scrollController, contentPadding) {
          final colors = context.tpColors;
          final brightness = Theme.of(context).brightness;
          return ListView.builder(
            controller: scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(bottom: contentPadding.bottom),
            itemCount: AppColorScheme.values.length,
            itemBuilder: (context, index) {
              final scheme = AppColorScheme.values[index];
              return TpCell(
                leading: _ColorSwatchDot(
                  color: themeService.previewColorForScheme(
                    scheme,
                    brightness,
                  ),
                ),
                title: themeService.colorSchemeLabel(scheme),
                trailing: themeService.colorScheme == scheme
                    ? Icon(
                        TpIcons.check,
                        size: TpTokens.iconS,
                        color: colors.brandInk,
                      )
                    : null,
                onTap: () {
                  unawaited(themeService.setColorScheme(scheme));
                  Navigator.pop(context);
                },
              );
            },
          );
        },
      ),
    );
  }

  String _cloudSyncSubtitle(SyncService sync) {
    if (!sync.enabled) return '未开启';
    final at = sync.lastSyncAt;
    if (at == null) return '已开启 · 尚未同步';
    return '已开启 · 上次同步 ${_shortTime(at)}';
  }

  String _shortTime(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }
}

class _ColorSwatchDot extends StatelessWidget {
  const _ColorSwatchDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: colors.divider),
      ),
    );
  }
}

class _ThemeModeOptions extends StatelessWidget {
  const _ThemeModeOptions({
    required this.themeService,
    required this.onSelected,
    this.desktop = false,
  });

  final ThemeService themeService;
  final ValueChanged<AppThemeMode> onSelected;
  final bool desktop;

  static IconData _iconForMode(AppThemeMode mode) => switch (mode) {
        AppThemeMode.system => TpIcons.smartphone,
        AppThemeMode.light => TpIcons.sun,
        AppThemeMode.dark => TpIcons.moon,
        AppThemeMode.amoled => TpIcons.amoled,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.tpColors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final mode in AppThemeMode.values)
          if (desktop)
            DesktopMenuRow(
              selected: themeService.mode == mode,
              leading: Icon(_iconForMode(mode), size: 18),
              title: Row(
                children: [
                  Expanded(
                    child: Text(
                      mode.label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: themeService.mode == mode
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (themeService.mode == mode)
                    Icon(
                      TpIcons.check,
                      size: TpTokens.iconS,
                      color: colors.brandInk,
                    ),
                ],
              ),
              onTap: () => onSelected(mode),
            )
          else
            TpCell(
              icon: _iconForMode(mode),
              iconColor: themeService.mode == mode
                  ? colors.brandInk
                  : colors.textMuted,
              title: mode.label,
              trailing: themeService.mode == mode
                  ? Icon(
                      TpIcons.check,
                      size: TpTokens.iconS,
                      color: colors.brandInk,
                    )
                  : null,
              onTap: () => onSelected(mode),
            ),
      ],
    );
  }
}

class _ProxySettingsDialog extends StatefulWidget {
  const _ProxySettingsDialog({
    required this.initialEnabled,
    required this.initialUrl,
  });

  final bool initialEnabled;
  final String initialUrl;

  @override
  State<_ProxySettingsDialog> createState() => _ProxySettingsDialogState();
}

class _ProxySettingsDialogState extends State<_ProxySettingsDialog> {
  late final TextEditingController _controller;
  late bool _enabled;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialUrl);
    _enabled = widget.initialEnabled;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.pop(
      context,
      (enabled: _enabled, url: _controller.text.trim()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return TpDialog(
      title: '应用代理',
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: context.tpColors.surfaceSubtle,
              borderRadius: BorderRadius.circular(TpTokens.radiusS),
            ),
            child: AdaptiveSwitchRow(
              key: const ValueKey('settings.app-proxy-enabled'),
              title: '启用应用代理',
              subtitle: '使用自定义 HTTP 代理转发请求',
              value: _enabled,
              onChanged: (value) => setState(() => _enabled = value),
            ),
          ),
          const SizedBox(height: TpTokens.space3),
          TpTextField(
            controller: _controller,
            autofocus: true,
            label: '代理地址 (host:port)',
            hintText: '127.0.0.1:7890',
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: <TpDialogAction>[
        const TpDialogAction(label: '取消'),
        TpDialogAction(
          label: '保存',
          isDefault: true,
          resultBuilder: () => (enabled: _enabled, url: _controller.text.trim()),
        ),
      ],
    );
  }
}

class _SettingsLogRow extends StatelessWidget {
  const _SettingsLogRow({required this.logger, this.developer = false});

  final DebugLogger logger;
  final bool developer;

  @override
  Widget build(BuildContext context) {
    return SelectListenableBuilder<DebugLogger, (bool, int)>(
      listenable: logger,
      selector: (logger) =>
          (logger.enabled, logger.enabled ? logger.entryCount : 0),
      builder: (context, value, _) {
        final (enabled, count) = value;
        return TpCell(
          key: ValueKey(
            developer ? 'settings.developer-options' : 'settings.diagnostics-logs',
          ),
          icon: developer ? TpIcons.code : TpIcons.document,
          iconColor: context.tpColors.textSecondary,
          title: developer ? '开发者选项' : '诊断日志',
          subtitle: developer
              ? enabled
                  ? '调试日志已开启 · $count 条记录'
                  : '调试开关、本地服务与诊断工具'
              : enabled
                  ? '已开启脱敏记录 · $count 条'
                  : '按需记录脱敏请求耗时，用于排查网络异常',
          showChevron: true,
          showDivider: !developer,
          onTap: () => unawaited(
            pushAdaptivePage<void>(
              context,
              builder: (_) => developer
                  ? const DeveloperOptionsPage()
                  : const DebugLogPage(),
            ),
          ),
        );
      },
    );
  }
}

class _SettingsBrandFooter extends StatelessWidget {
  const _SettingsBrandFooter();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      key: ValueKey('settings.brand-footer'),
      padding: EdgeInsets.only(top: TpTokens.space2, bottom: TpTokens.space4),
      child: TpBrandLockup(
        markSize: 22,
        wordmarkSize: 15,
        subtitleSize: 11.5,
        axis: Axis.vertical,
        showSubtitle: true,
        subtitlePrefix: 'ShanghaiTech · GeekPie',
        subtitleAccentSuffix: '',
      ),
    );
  }
}
