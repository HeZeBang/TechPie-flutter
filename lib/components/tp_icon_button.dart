import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import 'tp_glass_surface.dart';
import 'tp_ripple.dart';
import 'tp_tooltip.dart';

enum TpIconButtonVariant { standard, tinted, glass }

/// Inherited default style for descendant [TpIconButton]s (used by frosted
/// [TpAppBar] / [TpNavScaffold] so leading and trailing actions share the same
/// circular Liquid Glass chrome automatically).
class TpIconButtonTheme extends InheritedWidget {
  const TpIconButtonTheme({
    super.key,
    required this.defaultVariant,
    required super.child,
  });

  final TpIconButtonVariant defaultVariant;

  static TpIconButtonTheme? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TpIconButtonTheme>();

  @override
  bool updateShouldNotify(covariant TpIconButtonTheme oldWidget) =>
      oldWidget.defaultVariant != defaultVariant;
}

/// Compact circular chrome action button with clipped press wave, subtle press
/// feedback, [TpTooltip], and Telegram 12.4.0+ Liquid Glass circular variant.
class TpIconButton extends StatelessWidget {
  const TpIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.size = 40,
    this.iconSize,
    this.selected = false,
    this.variant,
    this.color,
    this.tooltip,
    this.semanticLabel,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final double size;
  final double? iconSize;
  final bool selected;

  /// Explicit visual variant. When `null`, inherits from [TpIconButtonTheme]
  /// (e.g. circular glass chrome inside a frosted [TpAppBar]) or defaults to
  /// [TpIconButtonVariant.standard].
  final TpIconButtonVariant? variant;
  final Color? color;
  final String? tooltip;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final bool enabled = onPressed != null;
    final TpIconButtonVariant effectiveVariant =
        variant ??
        TpIconButtonTheme.maybeOf(context)?.defaultVariant ??
        TpIconButtonVariant.standard;
    final bool isGlass = effectiveVariant == TpIconButtonVariant.glass;
    final Color fg =
        color ??
        (selected || effectiveVariant == TpIconButtonVariant.tinted
            ? colors.brandInk
            : colors.textSecondary);
    final BorderRadius radius = BorderRadius.circular(TpTokens.radiusPill);

    final Widget glyph = SizedBox(
      width: size,
      height: size,
      child: Center(
        child: Icon(icon, size: iconSize ?? TpTokens.iconM, color: fg),
      ),
    );

    final Widget surface = isGlass
        ? TpGlassSurface(
            borderRadius: radius,
            elevated: false,
            tintColor: selected ? colors.opaqueBrandContainer : colors.surface,
            child: glyph,
          )
        : Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected || effectiveVariant == TpIconButtonVariant.tinted
                  ? colors.brandSoft
                  : Colors.transparent,
              borderRadius: radius,
            ),
            child: Icon(icon, size: iconSize ?? TpTokens.iconM, color: fg),
          );

    Widget button = TpRipple(
      onTap: onPressed,
      color: fg,
      borderRadius: radius,
      pressedScale: 0.97,
      enabled: enabled,
      child: surface,
    );

    if (tooltip != null && tooltip!.isNotEmpty) {
      button = TpTooltip(message: tooltip!, child: button);
    }

    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      label: semanticLabel ?? tooltip,
      child: Opacity(opacity: enabled ? 1 : 0.45, child: button),
    );
  }
}
