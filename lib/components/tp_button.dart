import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
import 'tp_circular_progress.dart';
import 'tp_dialog.dart';
import 'tp_glass_surface.dart';
import 'tp_ripple.dart';

enum TpButtonVariant { primary, secondary, text, destructive, glass }

enum TpButtonSize { small, medium, large }

/// TechPie action button aligned with Telegram 12.4.0+:
///
/// - Uses design-system radii (`TpTokens.radiusS` for small, `TpTokens.radiusM`
///   for medium/large, or `TpTokens.radiusPill` when [pill] is true).
/// - Supports [TpButtonVariant.glass] for Liquid Glass floating chrome actions.
/// - Pairs Telegram's clipped press flood with [TgSprings.glassLiftOn] /
///   [TgSprings.glassLiftOff] press bounce (`0.96`).
class TpButton extends StatelessWidget {
  const TpButton({
    super.key,
    required this.label,
    this.subtitle,
    this.onPressed,
    this.variant = TpButtonVariant.primary,
    this.size = TpButtonSize.medium,
    this.icon,
    this.loading = false,
    this.expand = false,
    this.pill = false,
    this.foregroundColor,
    this.onLongPress,
    this.semanticLabel,
  }) : _confirmTitle = null,
       _confirmMessage = null,
       _confirmLabel = null,
       _cancelLabel = '取消',
       _onConfirmed = null;

  /// Two-step confirmation button (replaces a separate confirmation-button
  /// widget): tapping opens a [TpDialog] and runs [onConfirmed] only after the
  /// user explicitly confirms.
  const TpButton.confirm({
    super.key,
    required this.label,
    this.subtitle,
    required String confirmTitle,
    required VoidCallback? onConfirmed,
    String? confirmMessage,
    String? confirmLabel,
    String cancelLabel = '取消',
    this.variant = TpButtonVariant.destructive,
    this.size = TpButtonSize.medium,
    this.icon,
    this.loading = false,
    this.expand = false,
    this.pill = false,
    this.foregroundColor,
    this.semanticLabel,
  }) : onPressed = null,
       onLongPress = null,
       _confirmTitle = confirmTitle,
       _confirmMessage = confirmMessage,
       _confirmLabel = confirmLabel,
       _cancelLabel = cancelLabel,
       _onConfirmed = onConfirmed;

  final String label;
  final String? subtitle;
  final VoidCallback? onPressed;
  final TpButtonVariant variant;
  final TpButtonSize size;
  final IconData? icon;

  /// Replaces the label with a [TpCircularProgress] spinner and blocks taps.
  final bool loading;

  /// Stretches the button to the available width.
  final bool expand;

  /// Renders with a full capsule radius ([TpTokens.radiusPill]).
  final bool pill;

  /// Optional foreground color override (e.g. destructive tint on a text button).
  final Color? foregroundColor;

  final VoidCallback? onLongPress;
  final String? semanticLabel;

  final String? _confirmTitle;
  final String? _confirmMessage;
  final String? _confirmLabel;
  final String _cancelLabel;
  final VoidCallback? _onConfirmed;

  bool get _hasAction =>
      onPressed != null || (_confirmTitle != null && _onConfirmed != null);

  Future<void> _runConfirm(BuildContext context) async {
    final bool? ok = await TpDialog.show<bool>(
      context: context,
      title: _confirmTitle,
      message: _confirmMessage,
      actions: <TpDialogAction>[
        TpDialogAction(label: _cancelLabel, result: false),
        TpDialogAction(
          label: _confirmLabel ?? label,
          destructive: variant == TpButtonVariant.destructive,
          result: true,
        ),
      ],
    );
    if (ok == true) _onConfirmed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final Duration animDuration = appAnimationDuration(context, TgMotion.fast);
    final (Color baseFg, Color bg, Color? border) = _resolveColors(colors);
    final Color fg = foregroundColor ?? baseFg;
    final (double height, double hPad, double fontSize, double iconSize, double baseRadius) =
        switch (size) {
          TpButtonSize.small => (36.0, 14.0, 13.0, 16.0, TpTokens.radiusS),
          TpButtonSize.medium => (44.0, 18.0, 14.5, 18.0, TpTokens.radiusM),
          TpButtonSize.large => (52.0, 22.0, 16.0, 20.0, TpTokens.radiusM),
        };
    final bool enabled = _hasAction && !loading;
    final VoidCallback? resolvedTap = !enabled
        ? null
        : _confirmTitle != null
        ? () => unawaited(_runConfirm(context))
        : onPressed;
    final BorderRadius radius = BorderRadius.circular(
      pill ? TpTokens.radiusPill : baseRadius,
    );

    final Widget content = AnimatedSwitcher(
      duration: animDuration,
      switchInCurve: TgMotion.easeOutQuint,
      switchOutCurve: TgMotion.easeOutQuint,
      child: loading
          ? TpCircularProgress(
              key: const ValueKey<String>('tp-button-loading'),
              size: iconSize,
              strokeWidth: 2,
              color: fg,
            )
          : Row(
              key: const ValueKey<String>('tp-button-label'),
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                if (icon != null) ...<Widget>[
                  Icon(icon, size: iconSize, color: fg),
                  const SizedBox(width: TpTokens.space2),
                ],
                Flexible(
                  child: subtitle != null && subtitle!.isNotEmpty
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: fontSize,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.1,
                                color: fg,
                                fontFamilyFallback:
                                    TpTypography.fontFamilyFallback,
                              ),
                            ),
                            Text(
                              subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w400,
                                color: fg.withValues(alpha: 0.78),
                                fontFamilyFallback:
                                    TpTypography.fontFamilyFallback,
                              ),
                            ),
                          ],
                        )
                      : Text(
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

    final Widget inner = Container(
      constraints: BoxConstraints(minHeight: height),
      padding: EdgeInsets.symmetric(
        horizontal: hPad,
        vertical: subtitle != null && subtitle!.isNotEmpty ? 6 : 0,
      ),
      alignment: expand ? Alignment.center : null,
      decoration: variant == TpButtonVariant.glass
          ? null
          : BoxDecoration(
              color: bg,
              borderRadius: radius,
              border: border == null ? null : Border.all(color: border),
            ),
      child: content,
    );

    final Widget surface = variant == TpButtonVariant.glass
        ? TpGlassSurface(
            borderRadius: radius,
            elevated: true,
            child: inner,
          )
        : inner;

    final Widget button = TpRipple(
      onTap: resolvedTap,
      onLongPress: enabled ? onLongPress : null,
      color: fg,
      rippleAlpha: 0.16,
      borderRadius: radius,
      pressedScale: 0.985,
      enabled: enabled,
      child: surface,
    );

    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticLabel ?? label,
      child: AnimatedOpacity(
        opacity: !_hasAction && !loading ? 0.45 : 1,
        duration: animDuration,
        child: expand ? SizedBox(width: double.infinity, child: button) : button,
      ),
    );
  }

  (Color, Color, Color?) _resolveColors(TpColors colors) {
    return switch (variant) {
      TpButtonVariant.primary => (colors.onBrand, colors.brand, null),
      TpButtonVariant.secondary => (
          colors.brandInk,
          colors.opaqueBrandContainer,
          colors.brand.withValues(alpha: 0.22),
        ),
      TpButtonVariant.text => (colors.brandInk, Colors.transparent, null),
      TpButtonVariant.destructive => (Colors.white, colors.dangerRed, null),
      TpButtonVariant.glass => (colors.textPrimary, Colors.transparent, null),
    };
  }
}
