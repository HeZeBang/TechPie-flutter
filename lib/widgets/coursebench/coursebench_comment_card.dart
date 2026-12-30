import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../components/components.dart';
import '../../models/coursebench_models.dart';
import '../../theme/theme.dart';
import 'coursebench_markdown.dart';
import 'coursebench_rating_badge.dart';

/// Card displaying a single CourseBench review with 4-dimension scores,
/// moderation fold/cover handling, Markdown body, and interaction controls.
class CourseBenchCommentCard extends StatefulWidget {
  const CourseBenchCommentCard({
    super.key,
    required this.comment,
    this.viewerUserId,
    this.showCourseHeader = false,
    this.onLike,
    this.onDislike,
    this.onReply,
    this.onTapCourse,
    this.onTapUser,
    this.onEdit,
    this.onDelete,
  });

  final CourseBenchComment comment;
  final int? viewerUserId;
  final bool showCourseHeader;
  final VoidCallback? onLike;
  final VoidCallback? onDislike;
  final VoidCallback? onReply;
  final VoidCallback? onTapCourse;
  final VoidCallback? onTapUser;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  State<CourseBenchCommentCard> createState() => _CourseBenchCommentCardState();
}

class _CourseBenchCommentCardState extends State<CourseBenchCommentCard> {
  static final DateFormat _dateFormat = DateFormat('yyyy-MM-dd HH:mm');
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = !widget.comment.isFold;
  }

  @override
  void didUpdateWidget(covariant CourseBenchCommentCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.comment.id != widget.comment.id) {
      _expanded = !widget.comment.isFold;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final c = widget.comment;
    final isOwn = c.isOwnedBy(widget.viewerUserId);
    final authorName =
        c.isAnonymous ? (isOwn ? '我（匿名发布）' : '匿名同学') : (c.user?.displayName ?? '匿名同学');
    final canTapAuthor = !c.isAnonymous && c.user != null && widget.onTapUser != null;
    final postTimeText = c.updateTime > 0
        ? _dateFormat.format(DateTime.fromMillisecondsSinceEpoch(c.updateTime * 1000))
        : '';

    return TpCard(
      padding: const EdgeInsets.all(TpTokens.space4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.showCourseHeader && c.course != null) ...[
            TpRipple(
              borderRadius: BorderRadius.circular(TpTokens.radiusS),
              pressedScale: 1,
              rippleAlpha: 0.08,
              onTap: widget.onTapCourse,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: TpTokens.space3,
                  vertical: TpTokens.space2,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(TpTokens.radiusS),
                ),
                child: Row(
                  children: [
                    CourseBenchInstituteBadge(institute: c.course!.institute),
                    const SizedBox(width: TpTokens.space2),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${c.course!.code} · ${c.course!.name}',
                            style: TpTypography.itemTitle(colors).copyWith(fontSize: 13.5),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (c.group != null && c.group!.teacherDisplay.isNotEmpty)
                            Text(
                              c.group!.teacherDisplay,
                              style: TpTypography.itemMeta(colors),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    if (widget.onTapCourse != null)
                      Icon(TpIcons.chevronRight, size: TpTokens.iconS, color: colors.textMuted),
                  ],
                ),
              ),
            ),
            const SizedBox(height: TpTokens.space3),
          ],
          Row(
            children: [
              TpRipple(
                borderRadius: BorderRadius.circular(TpTokens.radiusPill),
                pressedScale: 1,
                rippleAlpha: 0.08,
                onTap: canTapAuthor ? widget.onTapUser : null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TpAvatar(
                      name: c.isAnonymous
                          ? '匿'
                          : (authorName.isNotEmpty ? authorName : '同'),
                      size: 28,
                    ),
                    const SizedBox(width: TpTokens.space2),
                    Text(
                      authorName,
                      style: TpTypography.itemTitle(colors).copyWith(
                        fontSize: 13.5,
                        color: canTapAuthor ? colors.brandInk : colors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: TpTokens.space2),
              if (c.semester > 0)
                TpBadge(label: c.semesterLabel, tone: TpBadgeTone.muted),
              const Spacer(),
              if (!widget.showCourseHeader && c.group != null && c.group!.teacherDisplay.isNotEmpty)
                Flexible(
                  child: Text(
                    c.group!.teacherDisplay,
                    style: TpTypography.itemMeta(colors),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
          if (postTimeText.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(postTimeText, style: TpTypography.itemMeta(colors).copyWith(fontSize: 11.5)),
          ],
          const SizedBox(height: TpTokens.space3),
          if (c.isCovered || c.isFold) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: TpTokens.space3,
                vertical: TpTokens.space2,
              ),
              margin: const EdgeInsets.only(bottom: TpTokens.space2),
              decoration: BoxDecoration(
                color: colors.warningAmber.withValues(alpha: colors.isDark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(TpTokens.radiusS),
              ),
              child: Row(
                children: [
                  Icon(TpIcons.warning, size: TpTokens.iconS, color: colors.warningAmber),
                  const SizedBox(width: TpTokens.space2),
                  Expanded(
                    child: Text(
                      c.isCovered
                          ? '该评教已被社区管理替换显示${c.coverReason.isNotEmpty ? '：${c.coverReason}' : ''}'
                          : '该评教已被折叠',
                      style: TpTypography.itemMeta(colors).copyWith(color: colors.warningAmber),
                    ),
                  ),
                  if (c.isFold)
                    TpButton(
                      label: _expanded ? '收起' : '展开原文',
                      variant: TpButtonVariant.text,
                      size: TpButtonSize.small,
                      onPressed: () => setState(() => _expanded = !_expanded),
                    ),
                ],
              ),
            ),
          ],
          if (_expanded) ...[
            if (c.displayTitle.isNotEmpty) ...[
              Text(
                c.displayTitle,
                style: TpTypography.cardTitle(colors),
              ),
              const SizedBox(height: TpTokens.space2),
            ],
            Wrap(
              spacing: TpTokens.space2,
              runSpacing: TpTokens.space1,
              children: [
                for (var i = 0; i < CourseBenchScore.dimensionCount; i++)
                  if (i < c.scores.length && c.scores[i] > 0)
                    _DimensionChip(
                      label: CourseBenchScore.dimensionLabels[i],
                      value: c.scores[i],
                      dimIndex: i,
                    ),
              ],
            ),
            const SizedBox(height: TpTokens.space3),
            CourseBenchMarkdown(data: c.displayContent),
          ],
          const SizedBox(height: TpTokens.space3),
          Row(
            children: [
              _ActionPill(
                icon: TpIcons.thumbsUp,
                label: '${c.like}',
                active: c.likeStatus == 1,
                activeColor: colors.brandInk,
                onTap: widget.onLike,
              ),
              const SizedBox(width: TpTokens.space2),
              _ActionPill(
                icon: TpIcons.thumbsDown,
                label: '${c.dislike}',
                active: c.likeStatus == 2,
                activeColor: colors.dangerRed,
                onTap: widget.onDislike,
              ),
              const SizedBox(width: TpTokens.space2),
              _ActionPill(
                icon: TpIcons.messageCircle,
                label: '回复',
                active: false,
                activeColor: colors.brandInk,
                onTap: widget.onReply,
              ),
              const Spacer(),
              if (isOwn && widget.onEdit != null)
                TpIconButton(
                  tooltip: '编辑评教',
                  icon: TpIcons.edit,
                  iconSize: TpTokens.iconS,
                  color: colors.textSecondary,
                  onPressed: widget.onEdit,
                ),
              if (isOwn && widget.onEdit != null && widget.onDelete != null)
                const SizedBox(width: TpTokens.space1),
              if (isOwn && widget.onDelete != null)
                TpIconButton(
                  tooltip: '删除评教',
                  icon: TpIcons.delete,
                  iconSize: TpTokens.iconS,
                  color: colors.dangerRed,
                  onPressed: widget.onDelete,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DimensionChip extends StatelessWidget {
  const _DimensionChip({
    required this.label,
    required this.value,
    required this.dimIndex,
  });

  final String label;
  final double value;
  final int dimIndex;

  @override
  Widget build(BuildContext context) {
    final (scaleLabel, color) = CourseBenchScore.dimensionInfo(dimIndex, value);
    final bg = color.withValues(alpha: context.tpColors.isDark ? 0.18 : 0.10);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: TpTokens.space2, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(TpTokens.radiusPill),
      ),
      child: Text(
        '$label ${value.toStringAsFixed(value == value.roundToDouble() ? 0 : 1)} ($scaleLabel)',
        style: TpTypography.badge(color),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.activeColor,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final Color activeColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final fg = active ? activeColor : colors.textSecondary;
    final bg = active
        ? activeColor.withValues(alpha: colors.isDark ? 0.18 : 0.10)
        : colors.surfaceSubtle;

    return TpRipple(
      borderRadius: BorderRadius.circular(TpTokens.radiusPill),
      color: active ? activeColor : null,
      pressedScale: 0.985,
      rippleAlpha: 0.10,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: TpTokens.space3,
          vertical: TpTokens.space1 + 2,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(TpTokens.radiusPill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: TpTokens.iconXs, color: fg),
            const SizedBox(width: 4),
            Text(
              label,
              style: TpTypography.badge(fg),
            ),
          ],
        ),
      ),
    );
  }
}
