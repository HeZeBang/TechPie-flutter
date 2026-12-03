import 'package:flutter/material.dart';

import '../../models/coursebench_models.dart';
import '../../theme/theme.dart';

/// Displays the 4 CourseBench scoring dimensions as labeled progress bars.
class CourseBenchScoreBars extends StatelessWidget {
  const CourseBenchScoreBars({
    super.key,
    required this.scores,
    required this.commentNum,
    this.showInsufficientNote = true,
  });

  final List<double> scores;
  final int commentNum;
  final bool showInsufficientNote;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final hasAnyScore = scores.any((s) => s > 0);
    final isInsufficient = commentNum < CourseBenchScore.enoughDataThreshold;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < CourseBenchScore.dimensionCount; i++) ...[
          _buildRow(
            context,
            label: CourseBenchScore.dimensionLabels[i],
            value: i < scores.length ? scores[i] : 0,
            dimIndex: i,
            hasData: hasAnyScore && commentNum > 0,
          ),
          if (i < CourseBenchScore.dimensionCount - 1)
            const SizedBox(height: TpTokens.space2),
        ],
        if (showInsufficientNote && isInsufficient) ...[
          const SizedBox(height: TpTokens.space2),
          Text(
            commentNum == 0
                ? '暂无评价数据'
                : '评价不足 ${CourseBenchScore.enoughDataThreshold} 条（当前 $commentNum 条），仅作参考',
            style: TpTypography.itemMeta(colors),
          ),
        ],
      ],
    );
  }

  Widget _buildRow(
    BuildContext context, {
    required String label,
    required double value,
    required int dimIndex,
    required bool hasData,
  }) {
    final colors = context.tpColors;
    final (scaleLabel, barColor) = hasData && value > 0
        ? CourseBenchScore.dimensionInfo(dimIndex, value)
        : ('—', colors.textMuted);
    final fraction = hasData && value > 0 ? (value / 5.0).clamp(0.0, 1.0) : 0.0;

    return Row(
      children: [
        SizedBox(
          width: 64,
          child: Text(label, style: TpTypography.itemMeta(colors)),
        ),
        const SizedBox(width: TpTokens.space2),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(TpTokens.radiusPill),
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 6,
              backgroundColor: colors.surfaceSubtle,
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
        ),
        const SizedBox(width: TpTokens.space3),
        SizedBox(
          width: 72,
          child: Text(
            hasData && value > 0
                ? '${value.toStringAsFixed(1)} $scaleLabel'
                : '暂无',
            textAlign: TextAlign.end,
            style: TpTypography.cardMeta(colors).copyWith(
              color: hasData && value > 0 ? barColor : colors.textMuted,
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
