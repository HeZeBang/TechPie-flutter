import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import 'tp_button.dart';
import 'tp_icon_button.dart';

enum TpBannerTone { neutral, info, success, warning, danger, brand }

/// Inline contextual notice / callout banner with semantic tinting, optional
/// action button and dismiss affordance.
///
/// Covers recurring in-page notices (account rebind prompts, offline warnings,
/// privacy/telemetry callouts) using the unified TechPie surface tokens.
class TpBanner extends StatelessWidget {
  const TpBanner({
    super.key,
    required this.message,
    this.title,
    this.tone = TpBannerTone.info,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.onDismiss,
    this.semanticLabel,
  });

  final String? title;
  final String message;
  final TpBannerTone tone;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onDismiss;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final (Color accent, Color background, IconData defaultIcon) =
        _resolveTone(colors);
    final IconData resolvedIcon = icon ?? defaultIcon;

    final bool isSingleLine = (title == null || title!.isEmpty) &&
        (actionLabel == null || onAction == null);

    return Semantics(
      container: true,
      label: semanticLabel ?? (title != null ? '$title，$message' : message),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: TpTokens.space3,
          vertical: isSingleLine ? TpTokens.space2 + 2 : TpTokens.space3,
        ),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(TpTokens.radiusM),
          border: Border.all(
            color: accent.withValues(alpha: colors.isDark ? 0.28 : 0.18),
            width: 0.75,
          ),
        ),
        child: Row(
          crossAxisAlignment: isSingleLine
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: EdgeInsets.only(top: isSingleLine ? 0 : 2),
              child: Icon(resolvedIcon, size: TpTokens.iconM, color: accent),
            ),
            const SizedBox(width: TpTokens.space3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (title != null && title!.isNotEmpty) ...<Widget>[
                    Text(
                      title!,
                      style: TpTypography.itemTitle(colors).copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                  ],
                  Text(
                    message,
                    style: TpTypography.itemMeta(colors).copyWith(
                      color: colors.textSecondary,
                      height: 1.4,
                    ),
                  ),
                  if (actionLabel != null && onAction != null) ...<Widget>[
                    const SizedBox(height: TpTokens.space2),
                    TpButton(
                      label: actionLabel!,
                      size: TpButtonSize.small,
                      variant: tone == TpBannerTone.danger
                          ? TpButtonVariant.destructive
                          : TpButtonVariant.secondary,
                      onPressed: onAction,
                    ),
                  ],
                ],
              ),
            ),
            if (onDismiss != null) ...<Widget>[
              const SizedBox(width: TpTokens.space1),
              TpIconButton(
                icon: TpIcons.close,
                size: 28,
                iconSize: TpTokens.iconS,
                tooltip: '关闭提示',
                onPressed: onDismiss,
              ),
            ],
          ],
        ),
      ),
    );
  }

  (Color, Color, IconData) _resolveTone(TpColors colors) {
    final double tintAlpha = colors.isDark ? 0.16 : 0.09;
    return switch (tone) {
      TpBannerTone.neutral => (
          colors.textSecondary,
          colors.surfaceSubtle,
          TpIcons.info,
        ),
      TpBannerTone.info => (
          colors.infoBlue,
          Color.alphaBlend(
            colors.infoBlue.withValues(alpha: tintAlpha),
            colors.surface,
          ),
          TpIcons.info,
        ),
      TpBannerTone.success => (
          colors.successGreen,
          colors.opaqueSuccessContainer,
          TpIcons.checkCircle,
        ),
      TpBannerTone.warning => (
          colors.warningAmber,
          Color.alphaBlend(
            colors.warningAmber.withValues(alpha: tintAlpha),
            colors.surface,
          ),
          TpIcons.alertCircle,
        ),
      TpBannerTone.danger => (
          colors.dangerRed,
          colors.opaqueDangerContainer,
          TpIcons.alertCircle,
        ),
      TpBannerTone.brand => (
          colors.brandInk,
          colors.opaqueBrandContainer,
          TpIcons.sparkles,
        ),
    };
  }
}
