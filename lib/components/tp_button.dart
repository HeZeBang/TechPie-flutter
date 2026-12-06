import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/motion.dart';
import 'tp_ripple.dart';

enum TpButtonVariant { primary, secondary, text, destructive }

enum TpButtonSize { small, medium, large }

/// TechPie action button in the Telegram action-button idiom:
/// a 14 dp-radius filled block (not a Material pill), 14.5 sp semibold label,
/// press-bounce plus a clipped ripple flood; one tonal, one text and one
/// destructive variant share the same geometry so they can sit side by side.
class TpButton extends StatelessWidget {
  const TpButton({
    super.key,
    required this.label,
    this.onPressed,
    this.variant = TpButtonVariant.primary,
    this.size = TpButtonSize.medium,
    this.icon,
    this.loading = false,
    this.expand = false,
    this.onLongPress,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final TpButtonVariant variant;
  final TpButtonSize size;
  final IconData? icon;

  /// Replaces the label with a spinner and blocks taps.
  final bool loading;

  /// Stretches the button to the available width.
  final bool expand;

  final VoidCallback? onLongPress;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final (Color fg, Color bg, Color? border) = _resolveColors(colors);
    final (double height, double hPad, double fontSize, double iconSize) =
        switch (size) {
          TpButtonSize.small => (36.0, 14.0, 13.0, 16.0),
          TpButtonSize.medium => (44.0, 18.0, 14.5, 18.0),
          TpButtonSize.large => (52.0, 22.0, 16.0, 20.0),
        };
    final bool enabled = onPressed != null && !loading;
    final BorderRadius radius = BorderRadius.circular(14);

    final Widget content = AnimatedSwitcher(
      duration: TgMotion.fast,
      switchInCurve: TgMotion.easeOutQuint,
      switchOutCurve: TgMotion.easeOutQuint,
      child: loading
          ? SizedBox(
              key: const ValueKey<String>('tp-button-loading'),
              width: iconSize,
              height: iconSize,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(fg),
              ),
            )
          : Row(
              key: const ValueKey<String>('tp-button-label'),
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: iconSize, color: fg),
                  const SizedBox(width: TpTokens.space2),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: fontSize,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.1,
                      color: fg,
                      fontFamilyFallback: TpTypography.fontFamilyFallback,
                    ),
                  ),
                ),
              ],
            ),
    );

    final Widget button = TpRipple(
      onTap: enabled ? onPressed : null,
      onLongPress: enabled ? onLongPress : null,
      color: fg,
      rippleAlpha: 0.16,
      borderRadius: radius,
      pressedScale: 0.96,
      child: Container(
        height: height,
        padding: EdgeInsets.symmetric(horizontal: hPad),
        alignment: expand ? Alignment.center : null,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: radius,
          border: border == null ? null : Border.all(color: border),
        ),
        child: content,
      ),
    );

    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticLabel ?? label,
      child: AnimatedOpacity(
        opacity: onPressed == null && !loading ? 0.45 : 1,
        duration: TgMotion.fast,
        child: expand ? SizedBox(width: double.infinity, child: button) : button,
      ),
    );
  }

  (Color, Color, Color?) _resolveColors(TpColors colors) {
    return switch (variant) {
      TpButtonVariant.primary => (
          _contrastOn(colors.brand),
          colors.brand,
          null,
        ),
      TpButtonVariant.secondary => (
          colors.brandInk,
          colors.opaqueBrandContainer,
          colors.brand.withValues(alpha: 0.22),
        ),
      TpButtonVariant.text => (colors.brandInk, Colors.transparent, null),
      TpButtonVariant.destructive => (
          _contrastOn(colors.dangerRed),
          colors.dangerRed,
          null,
        ),
    };
  }

  /// Reads the foreground for a saturated fill: only genuinely light fills
  /// take dark ink, everything else takes white (Telegram's button rule).
  Color _contrastOn(Color background) =>
      background.computeLuminance() > 0.5
          ? TpTokens.lightTextPrimary
          : Colors.white;
}
