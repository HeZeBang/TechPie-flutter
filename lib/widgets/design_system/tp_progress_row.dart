import 'dart:async';

import 'package:flutter/material.dart';

import '../../components/tp_divider.dart';
import '../../theme/tp_colors.dart';
import '../../theme/tp_tokens.dart';
import '../../theme/tp_typography.dart';
import '../../utils/motion.dart';
import 'tp_ripple.dart';
import 'tp_skeleton.dart';

/// Deadline/task row featuring title, urgency countdown, optional subtitle,
/// and a rounded progress indicator bar.
class TpProgressRow extends StatelessWidget {
  const TpProgressRow({
    super.key,
    required this.title,
    required this.trailingLabel,
    required this.progress,
    required this.color,
    this.trailingColor,
    this.highlightTrailing = false,
    this.subtitle,
    this.onTap,
    this.showDivider = false,
    this.padding = const EdgeInsets.symmetric(
      horizontal: TpTokens.cardPaddingHorizontal,
      vertical: 11,
    ),
  });

  final String title;
  final String trailingLabel;
  final double progress;
  final Color color;
  final Color? trailingColor;
  final bool highlightTrailing;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool showDivider;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final resolvedTrailingColor = trailingColor ?? color;
    final textScale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final Widget trailing = highlightTrailing
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
            decoration: BoxDecoration(
              color: resolvedTrailingColor.withValues(
                alpha: colors.isDark ? 0.08 : 0.10,
              ),
              borderRadius: BorderRadius.circular(TpTokens.radiusPill),
            ),
            child: Text(
              trailingLabel,
              style: TpTypography.badge(resolvedTrailingColor),
            ),
          )
        : Text(
            trailingLabel,
            style: TpTypography.badge(resolvedTrailingColor),
          );
    final titleText = Text(
      title,
      style: TpTypography.itemTitle(colors),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );

    final body = Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 250 * textScale) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleText,
                    const SizedBox(height: TpTokens.space1),
                    trailing,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: titleText),
                  const SizedBox(width: TpTokens.space2),
                  trailing,
                ],
              );
            },
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              subtitle!,
              style: TpTypography.itemMeta(colors),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          const SizedBox(height: 7),
          TpProgressBar(
            progress: progress,
            color: color,
            height: TpTokens.progressBarHeight,
          ),
        ],
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onTap == null)
          body
        else
          TpRipple(
            onTap: onTap,
            pressedScale: 1,
            rippleAlpha: 0.08,
            child: body,
          ),
        if (showDivider)
          const TpDivider(
            indent: TpTokens.cardPaddingHorizontal,
            endIndent: TpTokens.cardPaddingHorizontal,
          ),
      ],
    );
  }
}

/// Reusable thin rounded progress bar (3dp height, subtle neutral track).
///
/// Pass `progress: null` for an indeterminate Telegram-style sweeping bar.
class TpProgressBar extends StatefulWidget {
  const TpProgressBar({
    super.key,
    this.progress,
    this.color,
    this.height = 3.0,
  });

  final double? progress;
  final Color? color;
  final double height;

  @override
  State<TpProgressBar> createState() => _TpProgressBarState();
}

class _TpProgressBarState extends State<TpProgressBar>
    with SingleTickerProviderStateMixin {
  AnimationController? _indeterminate;

  bool get _isIndeterminate => widget.progress == null;

  @override
  void didUpdateWidget(covariant TpProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.progress == null) != _isIndeterminate) {
      _syncController();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncController();
  }

  void _syncController() {
    final bool reduceMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_isIndeterminate && !reduceMotion) {
      if (_indeterminate == null) {
        _indeterminate = AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 1400),
        );
        unawaited(_indeterminate!.repeat());
      } else if (!_indeterminate!.isAnimating) {
        unawaited(_indeterminate!.repeat());
      }
    } else {
      _indeterminate?.stop();
    }
  }

  @override
  void dispose() {
    _indeterminate?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final Color barColor = widget.color ?? colors.brand;
    final BorderRadius radius = BorderRadius.circular(TpTokens.radiusBar);

    if (!_isIndeterminate) {
      return ClipRRect(
        borderRadius: radius,
        child: Container(
          height: widget.height,
          color: colors.surfaceSubtle,
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: widget.progress!.clamp(0.0, 1.0),
            child: Container(
              decoration: BoxDecoration(
                color: barColor,
                borderRadius: radius,
              ),
            ),
          ),
        ),
      );
    }

    final AnimationController? ctrl = _indeterminate;
    if (ctrl == null || !ctrl.isAnimating) {
      return ClipRRect(
        borderRadius: radius,
        child: Container(
          height: widget.height,
          color: colors.surfaceSubtle,
          alignment: Alignment.center,
          child: FractionallySizedBox(
            widthFactor: 0.36,
            child: Container(
              decoration: BoxDecoration(
                color: barColor,
                borderRadius: radius,
              ),
            ),
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: ColoredBox(
          color: colors.surfaceSubtle,
          child: AnimatedBuilder(
            animation: ctrl,
            builder: (BuildContext context, Widget? child) {
              final double t = TgMotion.ease.transform(ctrl.value);
              return LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  final double width = constraints.maxWidth;
                  final double barWidth = width * 0.36;
                  final double left = -barWidth + (width + barWidth) * t;
                  return Stack(
                    children: <Widget>[
                      Positioned(
                        left: left,
                        top: 0,
                        bottom: 0,
                        width: barWidth,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: barColor,
                            borderRadius: radius,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 1:1 skeleton placeholder matching [TpProgressRow]'s exact padding,
/// title + trailing countdown pill, optional subtitle, 3dp progress bar, and
/// divider.
class TpProgressRowSkeleton extends StatelessWidget {
  const TpProgressRowSkeleton({
    super.key,
    this.hasSubtitle = true,
    this.showDivider = false,
    this.titleWidthFactor = 0.62,
    this.subtitleWidthFactor = 0.46,
    this.trailingWidth = 48,
    this.padding = const EdgeInsets.symmetric(
      horizontal: TpTokens.cardPaddingHorizontal,
      vertical: 11,
    ),
  });

  final bool hasSubtitle;
  final bool showDivider;
  final double titleWidthFactor;
  final double subtitleWidthFactor;
  final double trailingWidth;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpEnsureSkeletonScope(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TpSkeletonText(
                        style: TpTypography.itemTitle(colors),
                        widthFactor: titleWidthFactor,
                      ),
                    ),
                    const SizedBox(width: TpTokens.space2),
                    TpSkeleton.pill(width: trailingWidth, height: 18),
                  ],
                ),
                if (hasSubtitle) ...[
                  const SizedBox(height: 3),
                  TpSkeletonText(
                    style: TpTypography.itemMeta(colors),
                    widthFactor: subtitleWidthFactor,
                  ),
                ],
                const SizedBox(height: 7),
                const TpSkeleton(
                  width: double.infinity,
                  height: TpTokens.progressBarHeight,
                  borderRadius: TpTokens.radiusBar,
                ),
              ],
            ),
          ),
          if (showDivider)
            const TpDivider(
              indent: TpTokens.cardPaddingHorizontal,
              endIndent: TpTokens.cardPaddingHorizontal,
            ),
        ],
      ),
    );
  }
}
