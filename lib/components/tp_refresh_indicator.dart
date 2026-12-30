import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../utils/adaptive_motion.dart';
import 'tp_glass_surface.dart';
import 'tp_icon_button.dart';
import 'tp_nav_scaffold.dart';
import 'tp_ripple.dart';
import 'tp_tooltip.dart';

/// Pull-to-refresh themed with the PieUI brand color using platform-adaptive
/// indicator physics. Automatically inherits the top frosted [TpAppBar]
/// clearance when mounted inside [TpNavScaffold] unless [edgeOffset] is
/// explicitly overridden.
class TpRefreshIndicator extends StatelessWidget {
  const TpRefreshIndicator({
    super.key,
    required this.onRefresh,
    required this.child,
    this.edgeOffset,
    this.notificationPredicate = defaultScrollNotificationPredicate,
  });

  final RefreshCallback onRefresh;
  final Widget child;
  final double? edgeOffset;
  final ScrollNotificationPredicate notificationPredicate;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final double resolvedOffset =
        edgeOffset ?? TpChromeInsets.maybeOf(context)?.top ?? 0;
    return RefreshIndicator.adaptive(
      onRefresh: onRefresh,
      color: colors.brand,
      backgroundColor: colors.surface,
      displacement: 32,
      edgeOffset: resolvedOffset,
      notificationPredicate: notificationPredicate,
      child: child,
    );
  }
}

/// Toolbar / desktop-friendly refresh button paired with [TpRefreshIndicator]:
/// keeps the button frame stationary while smoothly spinning only the refresh
/// icon when [refreshing] is true (respecting reduced-motion settings).
class TpRefreshButton extends StatefulWidget {
  const TpRefreshButton({
    super.key,
    required this.onRefresh,
    this.refreshing = false,
    this.tooltip = '刷新',
    this.size = 40,
    this.variant,
  });

  final VoidCallback? onRefresh;
  final bool refreshing;
  final String tooltip;
  final double size;
  final TpIconButtonVariant? variant;

  @override
  State<TpRefreshButton> createState() => _TpRefreshButtonState();
}

class _TpRefreshButtonState extends State<TpRefreshButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncSpin();
  }

  @override
  void didUpdateWidget(covariant TpRefreshButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshing != widget.refreshing) {
      _syncSpin();
    }
  }

  void _syncSpin() {
    final bool animate = appAnimationsEnabled(context);
    if (widget.refreshing && animate) {
      if (!_spin.isAnimating) unawaited(_spin.repeat());
    } else {
      _spin.stop();
      _spin.value = 0;
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final bool enabled = !widget.refreshing && widget.onRefresh != null;
    final TpIconButtonVariant effectiveVariant =
        widget.variant ??
        TpIconButtonTheme.maybeOf(context)?.defaultVariant ??
        TpIconButtonVariant.standard;
    final bool isGlass = effectiveVariant == TpIconButtonVariant.glass;
    final Color fg = effectiveVariant == TpIconButtonVariant.tinted
        ? colors.brandInk
        : colors.textSecondary;
    final BorderRadius radius = BorderRadius.circular(TpTokens.radiusPill);

    final Widget icon = RotationTransition(
      turns: _spin,
      child: Icon(TpIcons.refresh, size: TpTokens.iconM, color: fg),
    );

    final Widget box = SizedBox(
      width: widget.size,
      height: widget.size,
      child: Center(child: icon),
    );

    final Widget surface = isGlass
        ? TpGlassSurface(borderRadius: radius, elevated: false, child: box)
        : Container(
            width: widget.size,
            height: widget.size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: effectiveVariant == TpIconButtonVariant.tinted
                  ? colors.brandSoft
                  : Colors.transparent,
              borderRadius: radius,
            ),
            child: icon,
          );

    Widget button = TpRipple(
      onTap: enabled ? widget.onRefresh : null,
      color: fg,
      borderRadius: radius,
      pressedScale: 0.97,
      enabled: enabled,
      child: surface,
    );

    if (widget.tooltip.isNotEmpty) {
      button = TpTooltip(message: widget.tooltip, child: button);
    }

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.tooltip,
      child: Opacity(opacity: enabled ? 1 : 0.65, child: button),
    );
  }
}
