import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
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
    this.activeIcon,
    this.badgeCount,
    this.section,
  });

  final String id;
  final String label;
  final IconData icon;
  final IconData? activeIcon;
  final int? badgeCount;

  /// Optional group heading rendered above the first item carrying this name.
  final String? section;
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
/// so the width, section headings, labels, badges, and collapse/expand rail
/// action glide in lockstep while keeping the brand [logo] and every nav icon
/// pinned on the exact same vertical rail axis (zero horizontal jump).
class TpSidebar extends StatefulWidget {
  const TpSidebar({
    super.key,
    required this.items,
    required this.selectedId,
    required this.onSelected,
    this.collapsed = false,
    this.onCollapsedChanged,
    this.logo,
    this.onLogoTap,
    this.header,
    this.account,
    this.footer,
    this.collapseLabel = '收起侧栏',
    this.expandTooltip = '展开侧栏',
    this.expandedWidth = 220,
    this.collapsedWidth = 68,
    this.semanticLabel,
  });

  final List<TpSidebarItem> items;
  final String selectedId;
  final ValueChanged<String> onSelected;
  final bool collapsed;
  final ValueChanged<bool>? onCollapsedChanged;

  /// Square brand mark pinned to the top-left icon rail in BOTH expanded and
  /// collapsed states (e.g. `TpBrandMark(size: 24)`).
  final Widget? logo;

  /// Optional tap callback for the brand header / logo (e.g. jump home).
  final VoidCallback? onLogoTap;

  /// Wordmark or title displayed beside [logo] when expanded.
  final Widget? header;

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
  final String? semanticLabel;

  /// Key of the collapse / expand toggle button, for tests.
  static const Key toggleKey = ValueKey<String>('tp-sidebar-toggle');

  /// Key of the bottom account avatar tile, for tests.
  static const Key accountKey = ValueKey<String>('tp-sidebar-account');

  /// Key of an individual nav item tile, for tests.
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
                  if (widget.logo != null || widget.header != null)
                    _buildBrandHeader(
                      colors: colors,
                      t: t,
                      labelOpacity: labelOpacity,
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
                      widget.onCollapsedChanged != null) ...<Widget>[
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
                            if (widget.account != null ||
                                widget.onCollapsedChanged != null)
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
                            if (widget.onCollapsedChanged != null)
                              const SizedBox(height: TpTokens.space1),
                          ],
                          if (widget.onCollapsedChanged != null)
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

    // When only a text header is supplied (no logo mark), fold it smoothly.
    if (!hasLogo) {
      return ClipRect(
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          heightFactor: t,
          child: Opacity(
            opacity: labelOpacity,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                _outerPad + TpTokens.space1,
                TpTokens.space3,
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
        ? content
        : TpRipple(
            onTap: widget.onLogoTap,
            borderRadius: radius,
            pressedScale: 1,
            rippleAlpha: 0.08,
            child: content,
          );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        _outerPad,
        TpTokens.space3,
        _outerPad,
        TpTokens.space2,
      ),
      child: brandTile,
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
      icon = TpCountBadge(
        count: showCollapsedAffordances ? item.badgeCount! : 0,
        child: icon,
      );
    }

    Widget tile = Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: TpRipple(
        key: TpSidebar.itemKey(item.id),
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
                            child: Text(
                              item.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: fg,
                                fontFamilyFallback:
                                    TpTypography.fontFamilyFallback,
                              ),
                            ),
                          ),
                          if (hasBadge) ...<Widget>[
                            const SizedBox(width: TpTokens.space2),
                            Container(
                              constraints: const BoxConstraints(minWidth: 18),
                              height: 18,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: selected
                                    ? colors.brand
                                    : colors.textPrimary.withValues(
                                        alpha: colors.isDark ? 0.18 : 0.10,
                                      ),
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
                                  color: selected
                                      ? colors.onBrand
                                      : colors.textMuted,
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
      tile = TpTooltip(message: item.label, child: tile);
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
      key: TpSidebar.accountKey,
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
      tile = TpTooltip(message: tip, child: tile);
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
      key: TpSidebar.toggleKey,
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
      button = TpTooltip(message: widget.expandTooltip, child: button);
    }

    return Semantics(
      button: true,
      label: widget.collapsed ? widget.expandTooltip : widget.collapseLabel,
      child: button,
    );
  }
}
