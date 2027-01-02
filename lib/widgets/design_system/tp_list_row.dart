import 'package:flutter/material.dart';

import '../../components/tp_divider.dart';
import '../../theme/tp_colors.dart';
import '../../theme/tp_density.dart';
import '../../theme/tp_icons.dart';
import '../../theme/tp_tokens.dart';
import '../../theme/tp_typography.dart';
import 'tp_ripple.dart';
import 'tp_skeleton.dart';

/// Unified grouped list row for settings, account hubs, and detail sheets.
class TpListRow extends StatelessWidget {
  const TpListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.value,
    this.icon,
    this.leading,
    this.iconColor,
    this.trailing,
    this.onTap,
    this.showChevron = false,
    this.showDivider = false,
    this.destructive = false,
    this.titleMaxLines = 1,
    this.subtitleMaxLines = 2,
  });

  final String title;
  final String? subtitle;
  final String? value;
  final IconData? icon;
  final Widget? leading;
  final Color? iconColor;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool showChevron;
  final bool showDivider;
  final bool destructive;
  final int? titleMaxLines;
  final int? subtitleMaxLines;

  /// Horizontal leading inset of a row's bottom [TpDivider] so it aligns with
  /// the title column (past any leading icon or widget).
  static double dividerIndentFor(
    TpDensity density, {
    required bool hasLeading,
  }) => hasLeading
      ? density.cardPaddingHorizontal + density.iconSize + TpTokens.space3
      : density.cardPaddingHorizontal;

  /// Inset hairline [TpDivider] shared by [TpListRow], [TpListRowSkeleton],
  /// [TpCell], and [TpCellSkeleton].
  static Widget buildDivider(
    BuildContext context, {
    required bool hasLeading,
  }) {
    final density = context.tpDensity;
    return TpDivider(
      indent: dividerIndentFor(density, hasLeading: hasLeading),
      endIndent: density.cardPaddingHorizontal,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final density = context.tpDensity;
    final effectiveTitleColor =
        destructive ? colors.dangerRed : colors.textPrimary;
    final effectiveIconColor =
        iconColor ?? (destructive ? colors.dangerRed : colors.brandInk);
    final hasLeading = leading != null || icon != null;

    final row = Padding(
      padding: density.rowPadding,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth;
          final maxValueWidth = maxWidth.isFinite
              ? (maxWidth * 0.42).clamp(64.0, 160.0)
              : 160.0;
          final maxTrailingWidth = maxWidth.isFinite
              ? (maxWidth * 0.58).clamp(48.0, maxWidth)
              : double.infinity;

          return Row(
            children: [
              if (leading != null) ...[
                SizedBox(
                  width: density.iconSize,
                  height: density.iconSize,
                  child: Center(child: leading),
                ),
                const SizedBox(width: TpTokens.space3),
              ] else if (icon != null) ...[
                Icon(
                  icon,
                  size: density.iconSize,
                  color: effectiveIconColor,
                ),
                const SizedBox(width: TpTokens.space3),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TpTypography.itemTitle(colors).copyWith(
                        fontWeight: FontWeight.w500,
                        color: effectiveTitleColor,
                      ),
                      maxLines: titleMaxLines,
                      overflow: titleMaxLines == null
                          ? TextOverflow.visible
                          : TextOverflow.ellipsis,
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: TpTypography.itemMeta(colors),
                        maxLines: subtitleMaxLines,
                        overflow: subtitleMaxLines == null
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              if (value != null && value!.isNotEmpty) ...[
                const SizedBox(width: TpTokens.space2),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxValueWidth),
                  child: Text(
                    value!,
                    style: TpTypography.itemMeta(colors),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
              if (trailing != null) ...[
                const SizedBox(width: TpTokens.space2),
                Flexible(
                  flex: 0,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxTrailingWidth),
                    child: trailing!,
                  ),
                ),
              ] else if (showChevron) ...[
                const SizedBox(width: TpTokens.space1),
                Icon(
                  TpIcons.chevronRight,
                  size: TpTokens.iconS,
                  color: colors.textMuted,
                ),
              ],
            ],
          );
        },
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onTap == null)
          row
        else
          TpRipple(
            onTap: onTap,
            pressedScale: 1,
            rippleAlpha: 0.08,
            child: row,
          ),
        if (showDivider) TpListRow.buildDivider(context, hasLeading: hasLeading),
      ],
    );
  }
}

/// 1:1 skeleton placeholder matching [TpListRow]'s exact [TpDensity] padding,
/// leading icon slot, title/subtitle typography heights, trailing/chevron slot,
/// and inset [TpDivider].
class TpListRowSkeleton extends StatelessWidget {
  const TpListRowSkeleton({
    super.key,
    this.hasLeading = false,
    this.leadingIsCircle = false,
    this.hasSubtitle = false,
    this.subtitleLines = 1,
    this.hasValue = false,
    this.valueWidth = 52,
    this.hasTrailing = false,
    this.trailingWidth = 48,
    this.trailingHeight = 20,
    this.trailingSlotSize,
    this.trailingIsPill = true,
    this.showChevron = false,
    this.showDivider = false,
    this.titleWidthFactor = 0.54,
    this.subtitleWidthFactor = 0.76,
  });

  final bool hasLeading;
  final bool leadingIsCircle;
  final bool hasSubtitle;
  final int subtitleLines;
  final bool hasValue;
  final double valueWidth;
  final bool hasTrailing;
  final double trailingWidth;
  final double trailingHeight;
  final Size? trailingSlotSize;
  final bool trailingIsPill;
  final bool showChevron;
  final bool showDivider;
  final double titleWidthFactor;
  final double subtitleWidthFactor;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final density = context.tpDensity;

    return TpEnsureSkeletonScope(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: density.rowPadding,
            child: Row(
              children: [
                if (hasLeading) ...[
                  TpSkeleton(
                    width: density.iconSize,
                    height: density.iconSize,
                    isCircle: leadingIsCircle,
                    borderRadius: TpTokens.radiusXs,
                  ),
                  const SizedBox(width: TpTokens.space3),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TpSkeletonText(
                        style: TpTypography.itemTitle(colors),
                        widthFactor: titleWidthFactor,
                      ),
                      if (hasSubtitle) ...[
                        const SizedBox(height: 2),
                        TpSkeletonText(
                          style: TpTypography.itemMeta(colors),
                          lines: subtitleLines,
                          widthFactor: subtitleWidthFactor,
                          lastLineWidthFactor:
                              (subtitleWidthFactor - 0.14).clamp(0.35, 0.9),
                        ),
                      ],
                    ],
                  ),
                ),
                if (hasValue) ...[
                  const SizedBox(width: TpTokens.space2),
                  TpSkeletonText(
                    style: TpTypography.itemMeta(colors),
                    width: valueWidth,
                    alignment: Alignment.centerRight,
                  ),
                ],
                if (hasTrailing) ...[
                  const SizedBox(width: TpTokens.space2),
                  if (trailingSlotSize != null)
                    SizedBox(
                      width: trailingSlotSize!.width,
                      height: trailingSlotSize!.height,
                      child: Center(
                        child: TpSkeleton(
                          width: trailingWidth,
                          height: trailingHeight,
                          borderRadius: trailingIsPill
                              ? TpTokens.radiusPill
                              : TpTokens.radiusS,
                        ),
                      ),
                    )
                  else
                    TpSkeleton(
                      width: trailingWidth,
                      height: trailingHeight,
                      borderRadius: trailingIsPill
                          ? TpTokens.radiusPill
                          : TpTokens.radiusS,
                    ),
                ] else if (showChevron) ...[
                  const SizedBox(width: TpTokens.space1),
                  const TpSkeleton(
                    width: TpTokens.iconS,
                    height: TpTokens.iconS,
                    borderRadius: TpTokens.radiusXs,
                  ),
                ],
              ],
            ),
          ),
          if (showDivider)
            TpListRow.buildDivider(context, hasLeading: hasLeading),
        ],
      ),
    );
  }
}
