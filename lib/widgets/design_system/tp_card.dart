import 'package:flutter/material.dart';

import '../../theme/tp_colors.dart';
import '../../theme/tp_density.dart';
import '../../theme/tp_tokens.dart';
import '../../theme/tp_typography.dart';
import 'tp_ripple.dart';

/// Unified surface-contrast card container for TechPie.
///
/// Light (`#FFFFFF` over `#F2F2F7`) and standard Dark (`#1C1C1E` over `#0A0A0A`)
/// modes rely purely on surface-to-canvas contrast with no outer border,
/// matching the campus card grouped-section style. True pure-black AMOLED mode
/// (`#000000` over `#000000`) adds a subtle hairline border (`TpTokens.amoledBorder`)
/// so grouped cells stay clearly distinguishable.
///
/// Padding contract: rows, lists, images and grids own their internal geometry
/// (pass `padding: EdgeInsets.zero` to keep them edge-to-edge), while a **plain
/// text body** (`Text`/`RichText`/`SelectableText`) gets
/// [TpDensity.cardPadding] automatically so copy never touches the border.
class TpCard extends StatelessWidget {
  const TpCard({
    super.key,
    required this.child,
    this.title,
    this.trailing,
    this.leadingIcon,
    this.padding,
    this.headerPadding,
    this.onTap,
    this.onLongPress,
    this.color,
    this.borderColor,
    this.borderWidth = 0.75,
    this.borderRadius = TpTokens.radiusM,
    this.enablePressScale = true,
    this.pressedScale = 0.98,
  });

  final Widget child;
  final String? title;
  final Widget? trailing;
  final IconData? leadingIcon;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? headerPadding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;
  final Color? borderColor;
  final double borderWidth;
  final double borderRadius;
  final bool enablePressScale;
  final double pressedScale;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final density = context.tpDensity;
    final resolvedBorder = borderColor ?? colors.border;
    final radius = BorderRadius.circular(borderRadius);

    // A leaf text body has no internal geometry of its own: give it the card's
    // safe margin. Structured children (rows, grids, images) keep their own.
    final EdgeInsetsGeometry? bodyPadding =
        padding ??
        (_isLeafText(child) ? density.cardPadding : null);

    Widget content = child;
    if (title != null) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: headerPadding ?? density.cardHeaderPadding,
            child: Row(
              children: [
                if (leadingIcon != null) ...[
                  Icon(
                    leadingIcon,
                    size: TpTokens.iconS,
                    color: colors.brandInk,
                  ),
                  const SizedBox(width: TpTokens.space2),
                ],
                Expanded(
                  child: Text(
                    title!,
                    style: TpTypography.cardTitle(colors),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: TpTokens.space2),
                  Flexible(
                    flex: 0,
                    child: DefaultTextStyle(
                      style: TpTypography.cardMeta(colors),
                      child: trailing!,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (bodyPadding != null)
            Padding(padding: bodyPadding, child: child)
          else
            child,
        ],
      );
    } else if (bodyPadding != null) {
      content = Padding(padding: bodyPadding, child: child);
    }

    final shape = RoundedRectangleBorder(
      borderRadius: radius,
      side: resolvedBorder == Colors.transparent
          ? BorderSide.none
          : BorderSide(color: resolvedBorder, width: borderWidth),
    );

    final interactive = onTap != null || onLongPress != null;
    return Material(
      color: color ?? colors.surface,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: !interactive
          ? content
          : TpRipple(
              onTap: onTap,
              onLongPress: onLongPress,
              borderRadius: radius,
              pressedScale: enablePressScale ? pressedScale : 1,
              rippleAlpha: 0.06,
              child: content,
            ),
    );
  }
}

bool _isLeafText(Widget child) =>
    child is Text || child is RichText || child is SelectableText;
