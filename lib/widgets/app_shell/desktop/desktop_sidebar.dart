import 'package:flutter/material.dart';

import '../../../components/tp_sidebar.dart';
import '../../design_system/tp_brand_mark.dart';
import '../app_destination.dart';
import 'desktop_sidebar_tokens.dart';
import 'macos_window_drag.dart';

/// Desktop AppShell sidebar backed directly by PieUI's [TpSidebar].
class DesktopSidebar extends StatelessWidget {
  final List<AppDestination> destinations;
  final int selectedIndex;
  final bool collapsed;
  final bool showToggleButton;
  final double? expandedWidth;
  final Map<int, SidebarBadgeData> badges;
  final ValueChanged<int> onSelected;
  final VoidCallback onToggleCollapsed;
  final VoidCallback? onOpenCommandPalette;
  final VoidCallback? onBrandTap;
  final DesktopSidebarAccountSummary? accountSummary;
  final int? accountDestinationIndex;
  final VoidCallback? onOpenAccount;

  const DesktopSidebar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.collapsed,
    this.showToggleButton = true,
    this.expandedWidth,
    this.badges = const <int, SidebarBadgeData>{},
    required this.onSelected,
    required this.onToggleCollapsed,
    this.onOpenCommandPalette,
    this.onBrandTap,
    this.accountSummary,
    this.accountDestinationIndex,
    this.onOpenAccount,
  });

  @override
  Widget build(BuildContext context) {
    final bool isMac = isMacOsDesktop();
    final String shortcutLabel = isMac ? '⌘K' : 'Ctrl K';
    final String searchTooltip = isMac ? '快速命令 (⌘K)' : '快速命令 (Ctrl+K)';
    final String toggleShortcut = isMac ? '⌘\\' : 'Ctrl+\\';

    final bool showAccountFooter =
        accountSummary != null || accountDestinationIndex != null;
    final DesktopSidebarAccountSummary resolvedSummary =
        accountSummary ??
        const DesktopSidebarAccountSummary(
          displayName: '我的',
          avatarText: '',
          isLoggedIn: false,
        );
    final bool accountSelected =
        accountDestinationIndex != null &&
        selectedIndex == accountDestinationIndex;
    final String accountName = resolvedSummary.isLoggedIn
        ? resolvedSummary.displayName
        : '点击登录';
    final String accountStatus = resolvedSummary.isLoggedIn
        ? (resolvedSummary.boundPlatformCount > 0
              ? '已绑定 ${resolvedSummary.boundPlatformCount} 项服务'
              : '已登录校园账号')
        : '登录校园账号';

    return TpSidebar(
      collapsed: collapsed,
      showToggleButton: showToggleButton,
      onCollapsedChanged: (_) => onToggleCollapsed(),
      expandedWidth: expandedWidth ?? DesktopSidebarTokens.maxExpandedWidth,
      collapsedWidth: DesktopSidebarTokens.collapsedWidth,
      topStrip: isMac
          ? const MacOsWindowDragRegion(
              child: SizedBox(
                height: DesktopSidebarTokens.macOsTitlebarRowHeight,
              ),
            )
          : null,
      logo: const TpBrandMark(
        size: DesktopSidebarTokens.brandIconSize,
        semanticLabel: 'TechPie',
      ),
      header: const TpBrandWordmark(fontSize: 17.5),
      onLogoTap: onBrandTap,
      brandKey: const ValueKey('desktop.sidebar-brand'),
      searchHint: '搜索或跳转',
      searchShortcutHint: shortcutLabel,
      searchTooltip: searchTooltip,
      onSearchTap: onOpenCommandPalette,
      searchTriggerKey: const ValueKey('desktop.command-palette-trigger'),
      collapseLabel: '收起侧栏',
      expandTooltip: '展开侧边栏 ($toggleShortcut)',
      toggleWidgetKey: const ValueKey('desktop.sidebar-toggle'),
      selectedId: '$selectedIndex',
      onSelected: (String id) {
        final int? parsed = int.tryParse(id);
        if (parsed != null) onSelected(parsed);
      },
      items: <TpSidebarItem>[
        for (int index = 0; index < destinations.length; index++)
          if (index != accountDestinationIndex)
            TpSidebarItem(
              id: '$index',
              label: destinations[index].label,
              shortLabel: destinations[index].shortLabel,
              icon: destinations[index].icon,
              activeIcon: destinations[index].selectedIcon,
              badgeCount: badges[index]?.count,
              badgeUrgent: badges[index]?.urgent ?? false,
              collapsedDot: true,
              itemKey: destinations[index].label == '校园服务'
                  ? const ValueKey('desktop.sidebar-campus-services')
                  : ValueKey('desktop.sidebar-nav-$index'),
              badgeKey: ValueKey('sidebar-badge-${destinations[index].label}'),
              badgeDotKey: ValueKey(
                'sidebar-badge-dot-${destinations[index].label}',
              ),
            ),
      ],
      account: !showAccountFooter
          ? null
          : TpSidebarAccount(
              name: accountName,
              subtitle: accountStatus,
              avatarText: resolvedSummary.avatarText.isNotEmpty
                  ? resolvedSummary.avatarText
                  : resolvedSummary.displayName,
              signedIn: resolvedSummary.isLoggedIn,
              selected: accountSelected,
              onTap:
                  onOpenAccount ??
                  (accountDestinationIndex != null
                      ? () => onSelected(accountDestinationIndex!)
                      : null),
            ),
      accountWidgetKey: const ValueKey('desktop.sidebar-account'),
    );
  }
}
