import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';

export '../widgets/design_system/tp_badge.dart' show TpBadge, TpBadgeTone;

/// Numeric or dot status badge anchored to a child, entering and leaving with
/// a smooth scale/fade transition (respecting reduced-motion settings).
class TpCountBadge extends StatelessWidget {
  const TpCountBadge({
    super.key,
    required this.child,
    this.count = 0,
    this.maxCount = 99,
    this.dot = false,
    this.semanticLabel,
  });

  final Widget child;
  final int count;
  final int maxCount;
  final bool dot;
  final String? semanticLabel;

  static const Key badgeKey = ValueKey<String>('tp-count-badge');

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final Duration duration = appAnimationDuration(context, TgMotion.short);
    final bool visible = dot || count > 0;

    final Widget stacked = Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        child,
        PositionedDirectional(
          top: -4,
          end: -4,
          child: AnimatedSwitcher(
            duration: duration,
            switchInCurve: TgMotion.easeOutQuint,
            switchOutCurve: TgMotion.easeOutQuint,
            transitionBuilder: (Widget child, Animation<double> animation) =>
                ScaleTransition(
                  scale: animation,
                  child: FadeTransition(opacity: animation, child: child),
                ),
            child: visible
                ? _content(colors)
                : const SizedBox(
                    key: ValueKey<String>('tp-count-badge-empty'),
                  ),
          ),
        ),
      ],
    );

    if (semanticLabel == null) return stacked;
    return Semantics(label: semanticLabel, child: stacked);
  }

  Widget _content(TpColors colors) {
    if (dot) {
      return Container(
        key: badgeKey,
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: colors.brand,
          shape: BoxShape.circle,
          border: Border.all(color: colors.surface, width: 1.5),
        ),
      );
    }

    final String label = count > maxCount ? '$maxCount+' : '$count';
    return Container(
      key: badgeKey,
      constraints: const BoxConstraints(minWidth: 18),
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.brand,
        borderRadius: BorderRadius.circular(TpTokens.radiusPill),
        border: Border.all(color: colors.surface, width: 1.5),
      ),
      child: Text(
        label,
        maxLines: 1,
        textAlign: TextAlign.center,
        strutStyle: const StrutStyle(
          fontSize: 11,
          height: 1.0,
          leading: 0,
          forceStrutHeight: true,
          leadingDistribution: TextLeadingDistribution.even,
        ),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1.0,
          leadingDistribution: TextLeadingDistribution.even,
          color: colors.onBrand,
          fontFeatures: TpTypography.tabularFigures,
          fontFamilyFallback: TpTypography.fontFamilyFallback,
        ),
      ),
    );
  }
}
