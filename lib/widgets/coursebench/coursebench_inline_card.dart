import 'dart:async';

import 'package:flutter/material.dart';

import '../../components/components.dart';
import '../../models/coursebench_models.dart';
import '../../pages/coursebench/coursebench_course_detail_page.dart';
import '../../services/coursebench_service.dart';
import '../../services/service_provider.dart';
import '../../theme/theme.dart';
import '../adaptive_page_navigation.dart';
import 'coursebench_rating_badge.dart';

/// Non-blocking inline card linking an academic course view directly to its
/// matched CourseBench detail page. Returns [SizedBox.shrink] if unmatched or
/// unavailable without blocking the host page.
class CourseBenchInlineCard extends StatefulWidget {
  const CourseBenchInlineCard({
    super.key,
    this.courseCode,
    this.courseName,
    this.teachers,
    this.padding = const EdgeInsets.only(top: TpTokens.space3),
  });

  final String? courseCode;
  final String? courseName;
  final String? teachers;
  final EdgeInsetsGeometry padding;

  @override
  State<CourseBenchInlineCard> createState() => _CourseBenchInlineCardState();
}

class _CourseBenchInlineCardState extends State<CourseBenchInlineCard> {
  CourseBenchService? _requestedService;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final service =
        context.dependOnInheritedWidgetOfExactType<ServiceProvider>()?.courseBenchService;
    if (service != null && !identical(service, _requestedService)) {
      _requestedService = service;
      if (!service.hasCourseCache) {
        unawaited(service.loadCourses().then((_) {}, onError: (_) {}));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service =
        context.dependOnInheritedWidgetOfExactType<ServiceProvider>()?.courseBenchService;
    if (service == null) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final matched = service.matchCourse(
          code: widget.courseCode,
          name: widget.courseName,
        );
        if (matched == null) return const SizedBox.shrink();
        final colors = context.tpColors;

        return Padding(
          padding: widget.padding,
          child: TpCard(
            color: colors.surfaceSubtle,
            padding: const EdgeInsets.symmetric(
              horizontal: TpTokens.space3,
              vertical: TpTokens.space2 + 2,
            ),
            onTap: () => unawaited(
              pushAdaptivePage<void>(
                context,
                builder: (_) => CourseBenchCourseDetailPage(
                  courseId: matched.id,
                  initialCourse: matched,
                  initialTeacherHint: widget.teachers,
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(TpIcons.courseBench, size: TpTokens.iconS, color: colors.brandInk),
                const SizedBox(width: TpTokens.space2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'CourseBench 评教 · ${matched.commentNum} 条',
                        style: TpTypography.itemTitle(colors).copyWith(fontSize: 13),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${matched.code} ${matched.name}',
                        style: TpTypography.itemMeta(colors),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: TpTokens.space2),
                CourseBenchRatingBadge(
                  score: matched.averageScore,
                  commentNum: matched.commentNum,
                  compact: true,
                ),
                const SizedBox(width: TpTokens.space1),
                Icon(TpIcons.chevronRight, size: TpTokens.iconS, color: colors.textMuted),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Compact clickable CourseBench rating badge for dense academic list rows
/// (Grades & Study Plan). Returns [SizedBox.shrink] silently when unmatched.
class CourseBenchInlineBadge extends StatefulWidget {
  const CourseBenchInlineBadge({
    super.key,
    this.courseCode,
    this.courseName,
    this.margin = EdgeInsets.zero,
  });

  final String? courseCode;
  final String? courseName;
  final EdgeInsetsGeometry margin;

  @override
  State<CourseBenchInlineBadge> createState() => _CourseBenchInlineBadgeState();
}

class _CourseBenchInlineBadgeState extends State<CourseBenchInlineBadge> {
  CourseBenchService? _requestedService;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final service =
        context.dependOnInheritedWidgetOfExactType<ServiceProvider>()?.courseBenchService;
    if (service != null && !identical(service, _requestedService)) {
      _requestedService = service;
      if (!service.hasCourseCache) {
        unawaited(service.loadCourses().then((_) {}, onError: (_) {}));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service =
        context.dependOnInheritedWidgetOfExactType<ServiceProvider>()?.courseBenchService;
    if (service == null) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final matched = service.matchCourse(
          code: widget.courseCode,
          name: widget.courseName,
        );
        if (matched == null) return const SizedBox.shrink();
        final tier = matched.tier;
        final fg = tier.hasEnoughData ? tier.color : context.tpColors.textMuted;
        final label = tier.hasEnoughData
            ? CourseBenchScore.formatScore(matched.averageScore)
            : '评教';

        return Padding(
          padding: widget.margin,
          child: TpTooltip(
            message: '查看 ${matched.name} 的 CourseBench 评教',
            child: TpRipple(
              borderRadius: BorderRadius.circular(TpTokens.radiusPill),
              color: fg,
              pressedScale: 0.985,
              rippleAlpha: 0.10,
              onTap: () => unawaited(
                pushAdaptivePage<void>(
                  context,
                  builder: (_) => CourseBenchCourseDetailPage(
                    courseId: matched.id,
                    initialCourse: matched,
                  ),
                ),
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: fg.withValues(alpha: context.tpColors.isDark ? 0.18 : 0.10),
                  borderRadius: BorderRadius.circular(TpTokens.radiusPill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(TpIcons.star, size: 11, color: fg),
                    const SizedBox(width: 3),
                    Text(label, style: TpTypography.badge(fg)),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
