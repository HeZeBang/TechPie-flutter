import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import 'tp_glass_surface.dart';
import 'tp_ripple.dart';
import 'tp_tooltip.dart';

enum TpFabVariant { primary, glass }

/// Telegram 12.4.0+ floating action button: circular 56 dp or extended capsule
/// button with Liquid Glass option, spring press bounce and clipped ripple.
class TpFab extends StatelessWidget {
  const TpFab({
    super.key,
    required this.icon,
    this.label,
    this.onPressed,
    this.variant = TpFabVariant.primary,
    this.size = 56,
    this.tooltip,
    this.semanticLabel,
  });

  final IconData icon;
  final String? label;
  final VoidCallback? onPressed;
  final TpFabVariant variant;
  final double size;
  final String? tooltip;
  final String? semanticLabel;

  bool get _extended => label != null && label!.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final bool enabled = onPressed != null;
    final bool isGlass = variant == TpFabVariant.glass;
    final Color fg = isGlass ? colors.brandInk : colors.onBrand;
    final BorderRadius radius = BorderRadius.circular(TpTokens.radiusPill);

    final Widget content = _extended
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: TpTokens.iconM, color: fg),
                const SizedBox(width: TpTokens.space2),
                Text(
                  label!,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.1,
                    color: fg,
                    fontFamilyFallback: TpTypography.fontFamilyFallback,
                  ),
                ),
              ],
            ),
          )
        : Center(
            child: Icon(
              icon,
              size: size < 52 ? TpTokens.iconM : TpTokens.iconL,
              color: fg,
            ),
          );

    final Widget sized = ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: size,
        minHeight: size,
        maxHeight: size,
      ),
      child: content,
    );

    Widget surface;
    if (isGlass) {
      surface = TpGlassSurface(
        borderRadius: radius,
        elevated: true,
        child: sized,
      );
    } else {
      surface = DecoratedBox(
        decoration: BoxDecoration(
          color: colors.brand,
          borderRadius: radius,
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: colors.brand.withValues(alpha: colors.isDark ? 0.36 : 0.28),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: sized,
      );
    }

    Widget button = TpRipple(
      onTap: onPressed,
      color: fg,
      rippleAlpha: 0.16,
      borderRadius: radius,
      pressedScale: 0.98,
      enabled: enabled,
      child: surface,
    );

    if (tooltip != null && tooltip!.isNotEmpty) {
      button = TpTooltip(message: tooltip!, child: button);
    }

    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticLabel ?? label ?? tooltip,
      child: Opacity(opacity: enabled ? 1 : 0.45, child: button),
    );
  }
}
