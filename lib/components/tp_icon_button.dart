import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import 'tp_ripple.dart';

/// Compact chrome action: a single icon in a rounded square hit target with
/// the shared press wave, an optional selected tint and an optional tooltip.
class TpIconButton extends StatelessWidget {
  const TpIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.size = 40,
    this.iconSize,
    this.selected = false,
    this.tooltip,
    this.semanticLabel,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final double size;
  final double? iconSize;
  final bool selected;
  final String? tooltip;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final bool enabled = onPressed != null;
    final Color fg = selected ? colors.brandInk : colors.textSecondary;
    final BorderRadius radius = BorderRadius.circular(TpTokens.radiusS);

    Widget button = TpRipple(
      onTap: onPressed,
      color: fg,
      borderRadius: radius,
      pressedScale: 0.92,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? colors.brandSoft : Colors.transparent,
          borderRadius: radius,
        ),
        child: Icon(icon, size: iconSize ?? TpTokens.iconM, color: fg),
      ),
    );

    if (tooltip != null) {
      button = Tooltip(message: tooltip!, child: button);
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
