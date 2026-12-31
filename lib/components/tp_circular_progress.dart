import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';

/// Brand-coloured activity spinner with an optional caption.
class TpCircularProgress extends StatelessWidget {
  const TpCircularProgress({
    super.key,
    this.size = 20,
    this.strokeWidth = 2,
    this.color,
    this.label,
    this.semanticLabel,
  });

  final double size;
  final double strokeWidth;
  final Color? color;
  final String? label;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final Widget spinner = SizedBox(
      width: size,
      height: size,
      child: CircularProgressIndicator(
        strokeWidth: strokeWidth,
        semanticsLabel: semanticLabel,
        valueColor: AlwaysStoppedAnimation<Color>(color ?? colors.brand),
      ),
    );
    if (label == null) return spinner;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        spinner,
        const SizedBox(width: TpTokens.space2),
        Text(
          label!,
          style: TpTypography.itemMeta(colors).copyWith(
            color: colors.textSecondary,
          ),
        ),
      ],
    );
  }
}
