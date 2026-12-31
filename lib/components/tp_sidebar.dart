import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
import '../widgets/app_shell/adaptive_destination_label.dart';
import 'tp_avatar.dart';
import 'tp_badge.dart';
import 'tp_divider.dart';
import 'tp_ripple.dart';
import 'tp_tooltip.dart';

/// One navigation entry inside [TpSidebar].
@immutable
class TpSidebarItem {
  const TpSidebarItem({
    required this.id,
    required this.label,
    required this.icon,
    this.shortLabel,
    this.activeIcon,
    this.badgeCount,
    this.badgeUrgent = true,
    this.collapsedDot = false,
    this.section,
    this.itemKey,
    this.badgeKey,
    this.badgeDotKey,
  });

  final String id;
  final String label;
  final String? shortLabel;
  final IconData icon;
  final IconData? activeIcon;
  final int? badgeCount;

  /// When true, renders the badge in [TpColors.dangerRed] / [TpColors.brand];
  /// when false, uses calm [TpColors.surfaceSubtle].
  final bool badgeUrgent;

  /// Renders a compact dot indicator over the icon when collapsed instead of a
  /// numeric badge, pairing with `'$label ($badgeCount)'` tooltip.
  final bool collapsedDot;

  /// Optional group heading rendered above the first item carrying this name.
  final String? section;

  final Key? itemKey;
  final Key? badgeKey;
  final Key? badgeDotKey;
}

/// Account summary entry anchored in the footer of [TpSidebar], matching the
/// desktop home shell's profile / settings footer.
@immutable
class TpSidebarAccount {
  const TpSidebarAccount({
    required this.name,
    this.subtitle,
    this.avatarText,
    this.image,
    this.signedIn = true,
    this.online = false,
    this.selected = false,
    this.trailingIcon = TpIcons.settings,
    this.onTap,
  });

  final String name;
  final String? subtitle;

  /// Optional override for the avatar initials (defaults to [name]).
  final String? avatarText;

  final ImageProvider? image;
  final bool signedIn;
  final bool online;
  final bool selected;
  final IconData? trailingIcon;
  final VoidCallback? onTap;
}

/// Collapsible desktop / tablet navigation sidebar pairing with mobile's
/// [TpBottomNavBar].
///
/// Driven by a single continuous animation controller (`collapsed ↔ expanded`)
/// so the width, section headings, labels, search trigger, badges, and
/// collapse/expand rail action glide in lockstep while keeping the brand
/// [logo], bottom [account] avatar, and every nav icon pinned on the exact
/// same vertical rail axis (zero horizontal jump).
class TpSidebar extends StatefulWidget {
  const TpSidebar({
    super.key,
    required this.items,
    required this.selectedId,
    required this.onSelected,
    this.collapsed = false,
    this.onCollapsedChanged,
    this.showToggleButton = true,
    this.topStrip,
    this.logo,
    this.onLogoTap,
    this.header,
    this.searchHint,
    this.searchShortcutHint,
    this.searchTooltip,
    this.onSearchTap,
    this.account,
    this.footer,
    this.collapseLabel = '收起侧栏',
    this.expandTooltip = '展开侧栏',
    this.expandedWidth = 220,
    this.collapsedWidth = 68,
    this.brandKey,
    this.searchTriggerKey,
    this.accountWidgetKey,
    this.toggleWidgetKey,
    this.semanticLabel,
  });

  final List<TpSidebarItem> items;
  final String selectedId;
  final ValueChanged<String> onSelected;
  final bool collapsed;
  final ValueChanged<bool>? onCollapsedChanged;
  final bool showToggleButton;

  /// Optional top strip above the brand header (e.g. macOS window drag bar).
  final Widget? topStrip;

  /// Square brand mark pinned to the top-left icon rail in BOTH expanded and
  /// collapsed states (e.g. `TpBrandMark(size: 24)`).
  final Widget? logo;

  /// Optional tap callback for the brand header / logo (e.g. jump home).
  final VoidCallback? onLogoTap;

  /// Wordmark or title displayed beside [logo] when expanded.
  final Widget? header;

  /// Optional command/search launcher pill below the brand header.
  final String? searchHint;
  final String? searchShortcutHint;
  final String? searchTooltip;
  final VoidCallback? onSearchTap;

  /// Optional account avatar entry anchored in the bottom chrome above the
  /// collapse/expand toggle.
  final TpSidebarAccount? account;

  /// Optional custom footer slot rendered above [account] and the toggle.
  final Widget? footer;

  /// Label displayed on the bottom collapse button when expanded.
  final String collapseLabel;

  /// Tooltip displayed on the bottom expand button when collapsed.
  final String expandTooltip;

  final double expandedWidth;
  final double collapsedWidth;
  final Key? brandKey;
  final Key? searchTriggerKey;
  final Key? accountWidgetKey;
  final Key? toggleWidgetKey;
  final String? semanticLabel;

  /// Default key of the collapse / expand toggle button, for tests.
  static const Key toggleKey = ValueKey<String>('tp-sidebar-toggle');

  /// Default key of the bottom account avatar tile, for tests.
  static const Key accountKey = ValueKey<String>('tp-sidebar-account');

  /// Default key of an individual nav item tile, for tests.
  static Key itemKey(String id) => ValueKey<String>('tp-sidebar-item-$id');

  @override
  State<TpSidebar> createState() => _TpSidebarState();
}

class _TpSidebarState extends State<TpSidebar>
    with SingleTickerProviderStateMixin {
  static const double _outerPad = TpTokens.space3;
  static const double _tileHeight = 40;

  late final AnimationController _expandController = AnimationController(
    vsync: this,
    duration: TgMotion.medium,
    value: widget.collapsed ? 0.0 : 1.0,
  );

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  double get _iconSlotWidth =>
      (widget.collapsedWidth - _outerPad * 2).clamp(32.0, double.infinity);

  double get _expandedInnerWidth =>
      (widget.expandedWidth - _outerPad * 2).clamp(
        _iconSlotWidth,
        double.infinity,
      );

  @override
  void didUpdateWidget(covariant TpSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.collapsed != widget.collapsed) {
      final double target = widget.collapsed ? 0.0 : 1.0;
      if (_reduceMotion) {
        _expandController.value = target;
      } else {
        unawaited(
          _expandController.animateTo(
            target,
            duration: TgMotion.medium,
            curve: TgMotion.easeOutQuint,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _expandController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final bool hasToggle =
        widget.showToggleButton && widget.onCollapsedChanged != null;

    return Semantics(
      container: true,
      label: widget.semanticLabel ?? '侧边导航',
      child: AnimatedBuilder(
        animation: _expandController,
        builder: (BuildContext context, Widget? _) {
          final double t = _expandController.value.clamp(0.0, 1.0);
          final double width = lerpDouble(
            widget.collapsedWidth,
            widget.expandedWidth,
            t,
          )!;
          final double labelOpacity = Curves.easeOut.transform(
            ((t - 0.18) / 0.82).clamp(0.0, 1.0),
          );
          final bool showCollapsedAffordances = t < 0.35;

          return Container(
            width: width,
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(
                right: BorderSide(color: colors.divider, width: 0.5),
              ),
            ),
            child: SafeArea(
              right: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (widget.topStrip != null) widget.topStrip!,
                  if (widget.logo != null || widget.header != null)
                    _buildBrandHeader(
                      colors: colors,
                      t: t,
                      labelOpacity: labelOpacity,
                    ),
                  if (widget.onSearchTap != null)
                    _buildSearchTrigger(
                      colors: colors,
                      labelOpacity: labelOpacity,
                      showCollapsedAffordances: showCollapsedAffordances,
                    ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: _outerPad,
                        vertical: TpTokens.space1,
                      ),
                      children: _buildNavChildren(
                        context: context,
                        colors: colors,
                        t: t,
                        labelOpacity: labelOpacity,
                        showCollapsedAffordances: showCollapsedAffordances,
                      ),
                    ),
                  ),
                  if (widget.footer != null ||
                      widget.account != null ||
                      hasToggle) ...<Widget>[
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: _outerPad),
                      child: TpDivider(),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        _outerPad,
                        TpTokens.space2,
                        _outerPad,
                        TpTokens.space2,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          if (widget.footer != null) ...<Widget>[
                            ClipRect(child: widget.footer!),
                            if (widget.account != null || hasToggle)
                              const SizedBox(height: TpTokens.space1),
                          ],
                          if (widget.account != null) ...<Widget>[
                            _buildAccountTile(
                              context: context,
                              colors: colors,
                              account: widget.account!,
                              labelOpacity: labelOpacity,
                              showCollapsedAffordances:
                                  showCollapsedAffordances,
                            ),
                            if (hasToggle)
                              const SizedBox(height: TpTokens.space1),
                          ],
                          if (hasToggle)
                            _buildCollapseToggle(
                              context: context,
                              colors: colors,
                              labelOpacity: labelOpacity,
                              showCollapsedAffordances:
                                  showCollapsedAffordances,
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBrandHeader({
    required TpColors colors,
    required double t,
    required double labelOpacity,
  }) {
    final BorderRadius radius = BorderRadius.circular(TpTokens.radiusS);
    final bool hasLogo = widget.logo != null;

    if (!hasLogo) {
      return ClipRect(
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          heightFactor: t,
          child: Opacity(
            opacity: labelOpacity,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                _outerPad + TpTokens.space1,
                widget.topStrip != null ? TpTokens.space1 : TpTokens.space3,
                _outerPad,
                TpTokens.space2,
              ),
              child: SizedBox(
                height: _tileHeight,
                child: OverflowBox(
                  alignment: AlignmentDirectional.centerStart,
                  minWidth: _expandedInnerWidth,
                  maxWidth: _expandedInnerWidth,
                  child: widget.header!,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final Widget content = SizedBox(
      height: _tileHeight,
      child: ClipRect(
        child: OverflowBox(
          alignment: AlignmentDirectional.centerStart,
          minWidth: _expandedInnerWidth,
          maxWidth: _expandedInnerWidth,
          child: Row(
            children: <Widget>[
              SizedBox(
                width: _iconSlotWidth,
                child: Center(child: widget.logo!),
              ),
              if (widget.header != null)
                Expanded(
                  child: Opacity(
                    opacity: labelOpacity,
                    child: Padding(
                      padding: const EdgeInsets.only(right: TpTokens.space2),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: widget.header!,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    final Widget brandTile = widget.onLogoTap == null
        ? SizedBox(key: widget.brandKey, child: content)
        : TpRipple(
            key: widget.brandKey,
            onTap: widget.onLogoTap,
            borderRadius: radius,
            pressedScale: 1,
            rippleAlpha: 0.08,
            child: content,
          );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        _outerPad,
        widget.topStrip != null ? TpTokens.space1 : TpTokens.space3,
        _outerPad,
        TpTokens.space2,
      ),
      child: brandTile,
    );
  }

  Widget _buildSearchTrigger({
    required TpColors colors,
    required double labelOpacity,
    required bool showCollapsedAffordances,
  }) {
    final BorderRadius radius = BorderRadius.circular(TpTokens.radiusS);
    final String hint = widget.searchHint ?? '搜索或跳转';

    Widget trigger = TpRipple(
      key: widget.searchTriggerKey,
      onTap: widget.onSearchTap,
      borderRadius: radius,
      pressedScale: 1,
      rippleAlpha: 0.08,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.isDark
              ? Colors.white.withValues(alpha: 0.06)
              : colors.textPrimary.withValues(alpha: 0.055),
          borderRadius: radius,
        ),
        child: SizedBox(
          height: 34,
          child: ClipRect(
            child: OverflowBox(
              alignment: AlignmentDirectional.centerStart,
              minWidth: _expandedInnerWidth,
              maxWidth: _expandedInnerWidth,
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: _iconSlotWidth,
                    child: Center(
                      child: Icon(
                        TpIcons.search,
                        size: 15,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Opacity(
                      opacity: labelOpacity,
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              hint,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TpTypography.itemMeta(colors),
                            ),
                          ),
                          if (widget.searchShortcutHint != null &&
                              widget.searchShortcutHint!.isNotEmpty) ...<Widget>[
                            const SizedBox(width: TpTokens.space1),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surface.withValues(
                                  alpha: colors.isDark ? 0.55 : 0.85,
                                ),
                                borderRadius: BorderRadius.circular(
                                  TpTokens.radiusXs,
                                ),
                                border: Border.all(
                                  color: colors.divider,
                                  width: 0.5,
                                ),
                              ),
                              child: Text(
                                widget.searchShortcutHint!,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: colors.textMuted,
                                  fontFamilyFallback:
                                      TpTypography.fontFamilyFallback,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: TpTokens.space2),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (showCollapsedAffordances && widget.searchTooltip != null) {
      trigger = TpTooltip(message: widget.searchTooltip!, child: trigger);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        _outerPad,
        0,
        _outerPad,
        TpTokens.space2,
      ),
      child: trigger,
    );
  }

  List<Widget> _buildNavChildren({
    required BuildContext context,
    required TpColors colors,
    required double t,
    required double labelOpacity,
    required bool showCollapsedAffordances,
  }) {
    final List<Widget> navChildren = <Widget>[];
    String? lastSection;

    for (final TpSidebarItem item in widget.items) {
      if (item.section != null && item.section != lastSection) {
        final bool hasPrevSection = lastSection != null;
        if (hasPrevSection) {
          navChildren.add(
            ClipRect(
              child: Align(
                alignment: Alignment.center,
                heightFactor: 1.0 - t,
                child: Opacity(
                  opacity: (1.0 - t).clamp(0.0, 1.0),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: TpTokens.space2,
                      vertical: TpTokens.space2,
                    ),
                    child: TpDivider(),
                  ),
                ),
              ),
            ),
          );
        }
        navChildren.add(
          ClipRect(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              heightFactor: t,
              child: Opacity(
                opacity: labelOpacity,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    TpTokens.space3,
                    hasPrevSection ? TpTokens.space3 : TpTokens.space1,
                    TpTokens.space2,
                    TpTokens.space1 + 2,
                  ),
                  child: SizedBox(
                    height: 18,
                    child: OverflowBox(
                      alignment: AlignmentDirectional.centerStart,
                      minWidth: _expandedInnerWidth - TpTokens.space3,
                      maxWidth: _expandedInnerWidth - TpTokens.space3,
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          item.section!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: colors.textMuted,
                            fontFamilyFallback: TpTypography.fontFamilyFallback,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }
      if (item.section != null) {
        lastSection = item.section;
      }
      navChildren.add(
        _sidebarTile(
          context: context,
          colors: colors,
          item: item,
          labelOpacity: labelOpacity,
          showCollapsedAffordances: showCollapsedAffordances,
        ),
      );
    }

    return navChildren;
  }

  Widget _sidebarTile({
    required BuildContext context,
    required TpColors colors,
    required TpSidebarItem item,
    required double labelOpacity,
    required bool showCollapsedAffordances,
  }) {
    final Duration duration = appAnimationDuration(context, TgMotion.fast);
    final bool selected = item.id == widget.selectedId;
    final Color fg = selected ? colors.brandInk : colors.textSecondary;
    final IconData glyph =
        selected ? (item.activeIcon ?? item.icon) : item.icon;
    final BorderRadius radius = BorderRadius.circular(TpTokens.radiusS);
    final bool hasBadge = item.badgeCount != null && item.badgeCount! > 0;

    Widget icon = Icon(glyph, size: 19, color: fg);
    if (hasBadge) {
      if (item.collapsedDot) {
        icon = Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            icon,
            if (showCollapsedAffordances)
              Positioned(
                top: -2,
                right: -3,
                child: Container(
                  key: item.badgeDotKey,
                  width: 8.5,
                  height: 8.5,
                  decoration: BoxDecoration(
                    color: item.badgeUrgent
                        ? colors.dangerRed
                        : colors.brand,
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.surface, width: 1.5),
                  ),
                ),
              ),
          ],
        );
      } else {
        icon = TpCountBadge(
          count: showCollapsedAffordances ? item.badgeCount! : 0,
          child: icon,
        );
      }
    }

    final TextStyle labelStyle = TextStyle(
      fontSize: 13.5,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      color: fg,
      fontFamilyFallback: TpTypography.fontFamilyFallback,
    );

    final Color badgeBg = item.badgeUrgent
        ? (item.collapsedDot ? colors.dangerRed : colors.brand)
        : colors.surfaceSubtle;
    final Color badgeFg = item.badgeUrgent ? colors.onBrand : colors.textMuted;

    Widget tile = Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: TpRipple(
        key: item.itemKey ?? TpSidebar.itemKey(item.id),
        onTap: () => widget.onSelected(item.id),
        borderRadius: radius,
        pressedScale: 1,
        rippleAlpha: 0.08,
        child: AnimatedContainer(
          duration: duration,
          curve: TgMotion.easeOutQuint,
          height: _tileHeight,
          decoration: BoxDecoration(
            color: selected
                ? colors.opaqueBrandContainer
                : Colors.transparent,
            borderRadius: radius,
          ),
          child: ClipRect(
            child: OverflowBox(
              alignment: AlignmentDirectional.centerStart,
              minWidth: _expandedInnerWidth,
              maxWidth: _expandedInnerWidth,
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: _iconSlotWidth,
                    child: Center(child: icon),
                  ),
                  Expanded(
                    child: Opacity(
                      opacity: labelOpacity,
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: item.shortLabel != null
                                ? AdaptiveDestinationLabel(
                                    label: item.label,
                                    shortLabel: item.shortLabel,
                                    style: labelStyle,
                                  )
                                : Text(
                                    item.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: labelStyle,
                                  ),
                          ),
                          if (hasBadge && !showCollapsedAffordances) ...<Widget>[
                            const SizedBox(width: TpTokens.space2),
                            Container(
                              key: item.badgeKey,
                              constraints: const BoxConstraints(minWidth: 18),
                              height: 18,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: badgeBg,
                                borderRadius: BorderRadius.circular(
                                  TpTokens.radiusPill,
                                ),
                              ),
                              child: Text(
                                item.badgeCount! > 99
                                    ? '99+'
                                    : '${item.badgeCount}',
                                maxLines: 1,
                                textAlign: TextAlign.center,
                                strutStyle: const StrutStyle(
                                  fontSize: 11,
                                  height: 1.0,
                                  leading: 0,
                                  forceStrutHeight: true,
                                  leadingDistribution:
                                      TextLeadingDistribution.even,
                                ),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  height: 1.0,
                                  leadingDistribution:
                                      TextLeadingDistribution.even,
                                  color: badgeFg,
                                  fontFeatures: TpTypography.tabularFigures,
                                  fontFamilyFallback:
                                      TpTypography.fontFamilyFallback,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: TpTokens.space3),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (showCollapsedAffordances) {
      final String tip = hasBadge && item.collapsedDot
          ? '${item.label} (${item.badgeCount! > 99 ? '99+' : item.badgeCount})'
          : item.label;
      tile = Tooltip(message: tip, child: tile);
    }

    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      child: tile,
    );
  }

  Widget _buildAccountTile({
    required BuildContext context,
    required TpColors colors,
    required TpSidebarAccount account,
    required double labelOpacity,
    required bool showCollapsedAffordances,
  }) {
    final Duration duration = appAnimationDuration(context, TgMotion.fast);
    final BorderRadius radius = BorderRadius.circular(TpTokens.radiusS);
    final bool selected = account.selected;

    final Widget avatar = account.signedIn
        ? TpAvatar(
            name: account.avatarText ?? account.name,
            image: account.image,
            size: 28,
            online: account.online,
          )
        : Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: colors.surfaceSubtle,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              TpIcons.profile,
              size: 15,
              color: selected ? colors.brandInk : colors.textMuted,
            ),
          );

    final Widget content = AnimatedContainer(
      duration: duration,
      curve: TgMotion.easeOutQuint,
      height: 46,
      decoration: BoxDecoration(
        color: selected ? colors.opaqueBrandContainer : Colors.transparent,
        borderRadius: radius,
      ),
      child: ClipRect(
        child: OverflowBox(
          alignment: AlignmentDirectional.centerStart,
          minWidth: _expandedInnerWidth,
          maxWidth: _expandedInnerWidth,
          child: Row(
            children: <Widget>[
              SizedBox(
                width: _iconSlotWidth,
                child: Center(child: avatar),
              ),
              Expanded(
                child: Opacity(
                  opacity: labelOpacity,
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              account.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                height: 1.2,
                                color: selected
                                    ? colors.brandInk
                                    : colors.textPrimary,
                                fontFamilyFallback:
                                    TpTypography.fontFamilyFallback,
                              ),
                            ),
                            if (account.subtitle != null &&
                                account.subtitle!.isNotEmpty)
                              Text(
                                account.subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TpTypography.cardMeta(colors).copyWith(
                                  fontSize: 11,
                                  height: 1.25,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (account.trailingIcon != null) ...<Widget>[
                        const SizedBox(width: TpTokens.space2),
                        Icon(
                          account.trailingIcon,
                          size: 15,
                          color: selected ? colors.brandInk : colors.textMuted,
                        ),
                      ],
                      const SizedBox(width: TpTokens.space3),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    Widget tile = TpRipple(
      key: widget.accountWidgetKey ?? TpSidebar.accountKey,
      onTap: account.onTap,
      borderRadius: radius,
      pressedScale: 1,
      rippleAlpha: 0.08,
      enabled: account.onTap != null,
      child: content,
    );

    if (showCollapsedAffordances) {
      final String tip = account.subtitle != null && account.subtitle!.isNotEmpty
          ? '${account.name} · ${account.subtitle}'
          : account.name;
      tile = Tooltip(message: tip, child: tile);
    }

    return Semantics(
      button: account.onTap != null,
      selected: selected,
      label: account.name,
      child: tile,
    );
  }

  Widget _buildCollapseToggle({
    required BuildContext context,
    required TpColors colors,
    required double labelOpacity,
    required bool showCollapsedAffordances,
  }) {
    final BorderRadius radius = BorderRadius.circular(TpTokens.radiusS);
    final Duration duration = appAnimationDuration(context, TgMotion.fast);

    Widget button = TpRipple(
      key: widget.toggleWidgetKey ?? TpSidebar.toggleKey,
      onTap: () => widget.onCollapsedChanged!(!widget.collapsed),
      borderRadius: radius,
      pressedScale: 1,
      rippleAlpha: 0.08,
      child: SizedBox(
        height: _tileHeight,
        child: ClipRect(
          child: OverflowBox(
            alignment: AlignmentDirectional.centerStart,
            minWidth: _expandedInnerWidth,
            maxWidth: _expandedInnerWidth,
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: _iconSlotWidth,
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: duration,
                      switchInCurve: TgMotion.easeOutQuint,
                      switchOutCurve: TgMotion.easeOutQuint,
                      child: Icon(
                        widget.collapsed
                            ? TpIcons.sidebarExpand
                            : TpIcons.sidebarCollapse,
                        key: ValueKey<bool>(widget.collapsed),
                        size: 18,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Opacity(
                    opacity: labelOpacity,
                    child: Padding(
                      padding: const EdgeInsets.only(right: TpTokens.space3),
                      child: Text(
                        widget.collapseLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: colors.textMuted,
                          fontFamilyFallback: TpTypography.fontFamilyFallback,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (showCollapsedAffordances) {
      button = Tooltip(message: widget.expandTooltip, child: button);
    }

    return Semantics(
      button: true,
      label: widget.collapsed ? widget.expandTooltip : widget.collapseLabel,
      child: button,
    );
  }
}
