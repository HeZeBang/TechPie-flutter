import 'package:flutter/material.dart';

import '../../models/coursebench_models.dart';
import '../../theme/theme.dart';

/// Compact pill displaying a CourseBench rating score and tier label (or `数据不足`).
class CourseBenchRatingBadge extends StatelessWidget {
  const CourseBenchRatingBadge({
    super.key,
    required this.score,
    required this.commentNum,
    this.compact = false,
  });

  final double score;
  final int commentNum;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tier = CourseBenchScore.tierOf(score, commentNum);
    final fg = tier.color;
    final bg = fg.withValues(alpha: context.tpColors.isDark ? 0.18 : 0.12);
    final label = tier.hasEnoughData
        ? (compact
            ? CourseBenchScore.formatScore(score)
            : '${CourseBenchScore.formatScore(score)} · ${tier.label}')
        : (compact ? '暂无评分' : tier.label);

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? TpTokens.space2 : TpTokens.space2,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(TpTokens.radiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            TpIcons.star,
            size: compact ? 11 : TpTokens.iconXs - 2,
            color: fg,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: TpTypography.badge(fg),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact pill displaying a ShanghaiTech institute abbreviation & brand color.
class CourseBenchInstituteBadge extends StatelessWidget {
  const CourseBenchInstituteBadge({
    super.key,
    required this.institute,
  });

  final String institute;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final abbr = CourseBenchInstitute.abbrOf(institute);
    final fg = CourseBenchInstitute.colorOf(institute, brightness: Theme.of(context).brightness);
    final bg = fg.withValues(alpha: colors.isDark ? 0.18 : 0.10);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: TpTokens.space2,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(TpTokens.radiusPill),
      ),
      child: Text(
        abbr,
        style: TpTypography.badge(fg),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
