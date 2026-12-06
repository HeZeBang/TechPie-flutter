import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_typography.dart';
import '../utils/motion.dart';

export '../widgets/design_system/tp_badge.dart' show TpBadge, TpBadgeTone;

/// Numeric or dot status badge anchored to a child, entering and leaving with
/// a scale spring so counters do not pop.
///
/// The soft label pill lives in [TpBadge] (the design-system atom); this is the
/// Telegram counter/dot overlay used on avatars, list rows and tab icons.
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
    final colors = context.tpColors;
    final bool visible = dot || count > 0;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        PositionedDirectional(
          top: -4,
          end: -4,
          child: AnimatedSwitcher(
            duration: TgMotion.short,
            switchInCurve: TgMotion.easeOutQuint,
            switchOutCurve: TgMotion.easeOutQuint,
            transitionBuilder: (child, animation) => ScaleTransition(
              scale: animation,
              child: FadeTransition(opacity: animation, child: child),
            ),
            child: visible
                ? _content(colors)
                : const SizedBox(key: ValueKey<String>('tp-count-badge-empty')),
          ),
        ),
      ],
    );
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
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: colors.surface, width: 1.5),
      ),
      child: Text(
        label,
        maxLines: 1,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1,
          color: colors.brand.computeLuminance() > 0.5
              ? colors.textPrimary
              : Colors.white,
          fontFeatures: TpTypography.tabularFigures,
          fontFamilyFallback: TpTypography.fontFamilyFallback,
        ),
      ),
    );
  }
}
