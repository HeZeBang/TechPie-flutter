import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../widgets/design_system/tp_skeleton.dart';
import 'tp_ripple.dart';

/// Group caption laid out like Telegram's settings list: muted semibold text
/// sitting directly on the background (no band, no card), inset 16 dp so it
/// lines up with the cells below.
///
/// The optional [subtitle] is a separate explanatory line under the title.
class TpSectionHeader extends StatelessWidget {
  const TpSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.padding,
  });

  final String title;

  /// Explanatory line rendered under the header band, outside the gray cell.
  final String? subtitle;

  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;

    return Padding(
      padding: padding ?? EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              TpTokens.space4,
              TpTokens.space2 + 2,
              TpTokens.space4,
              subtitle == null || subtitle!.isEmpty ? 8 : 3,
            ),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TpTypography.itemMeta(colors).copyWith(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
                color: colors.textMuted,
              ),
            ),
          ),
          if (subtitle != null && subtitle!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                TpTokens.space4,
                0,
                TpTokens.space4,
                8,
              ),
              child: Text(
                subtitle!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TpTypography.itemMeta(colors).copyWith(
                  fontSize: 12,
                  color: colors.textMuted.withValues(alpha: 0.85),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Centred action row at the bottom of a group, like Telegram's
/// “Show More” / “Add Account” footer cells.
class TpSectionFooter extends StatelessWidget {
  const TpSectionFooter({
    super.key,
    required this.label,
    this.onTap,
    this.showDivider = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final Widget row = SizedBox(
      width: double.infinity,
      height: 48,
      child: Center(
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w500,
            letterSpacing: -0.1,
            color: onTap == null ? colors.textMuted : colors.brandInk,
            fontFamilyFallback: TpTypography.fontFamilyFallback,
          ),
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showDivider)
          Divider(height: 0.5, thickness: 0.5, color: colors.divider),
        if (onTap == null)
          row
        else
          Semantics(
            button: true,
            child: TpRipple(
              onTap: onTap,
              pressedScale: 1,
              rippleAlpha: 0.08,
              child: row,
            ),
          ),
      ],
    );
  }
}

/// 1:1 skeleton placeholder matching [TpSectionHeader]'s exact padding and
/// title/subtitle typography heights.
class TpSectionHeaderSkeleton extends StatelessWidget {
  const TpSectionHeaderSkeleton({
    super.key,
    this.width = 88,
    this.hasSubtitle = false,
    this.subtitleWidth = 180,
    this.padding,
  });

  final double width;
  final bool hasSubtitle;
  final double subtitleWidth;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final titleStyle = TpTypography.itemMeta(colors).copyWith(
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
    );
    final subtitleStyle = TpTypography.itemMeta(colors).copyWith(fontSize: 12);

    return TpEnsureSkeletonScope(
      child: Padding(
        padding: padding ?? EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                TpTokens.space4,
                TpTokens.space2 + 2,
                TpTokens.space4,
                hasSubtitle ? 3 : 8,
              ),
              child: TpSkeletonText(style: titleStyle, width: width),
            ),
            if (hasSubtitle)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  TpTokens.space4,
                  0,
                  TpTokens.space4,
                  8,
                ),
                child: TpSkeletonText(
                  style: subtitleStyle,
                  width: subtitleWidth,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
