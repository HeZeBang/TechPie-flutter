import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/motion.dart';

/// PieUI-styled tooltip: dark-tinted compact pill with crisp contrast in both
/// light and dark themes.
class TpTooltip extends StatelessWidget {
  const TpTooltip({
    super.key,
    required this.message,
    required this.child,
    this.waitDuration = TgMotion.long,
  });

  final String message;
  final Widget child;
  final Duration waitDuration;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    return Tooltip(
      message: message,
      waitDuration: waitDuration,
      padding: const EdgeInsets.symmetric(
        horizontal: TpTokens.space2,
        vertical: TpTokens.space1,
      ),
      decoration: BoxDecoration(
        color: colors.textPrimary.withValues(alpha: colors.isDark ? 0.92 : 0.88),
        borderRadius: BorderRadius.circular(TpTokens.radiusXs),
      ),
      textStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: colors.surface,
        fontFamilyFallback: TpTypography.fontFamilyFallback,
      ),
      child: child,
    );
  }
}
