import 'dart:async';

import 'package:flutter/material.dart';

import '../../components/components.dart';
import '../../models/coursebench_models.dart';
import '../../services/coursebench_service.dart';
import '../../services/service_provider.dart';
import '../../theme/theme.dart';
import '../../widgets/adaptive_navigation_scaffold.dart';
import '../../widgets/adaptive_page_navigation.dart';
import '../../widgets/blurred_app_bar.dart';
import '../../widgets/coursebench/coursebench_markdown.dart';
import '../../widgets/coursebench/coursebench_rating_badge.dart';
import '../../widgets/ios/ios_native_navigation_bar.dart';
import '../../widgets/page_refresh.dart';
import 'coursebench_course_detail_page.dart';

/// Displays CourseBench profile details and taught courses for a single teacher.
class CourseBenchTeacherPage extends StatefulWidget {
  const CourseBenchTeacherPage({
    super.key,
    required this.teacherId,
    this.initialTeacher,
  });

  final int teacherId;
  final CourseBenchTeacherBrief? initialTeacher;

  @override
  State<CourseBenchTeacherPage> createState() => _CourseBenchTeacherPageState();
}

class _CourseBenchTeacherPageState extends State<CourseBenchTeacherPage> {
  CourseBenchService? _service;
  CourseBenchTeacherDetail? _detail;
  bool _loading = true;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ServiceProvider.of(context).courseBenchService;
    if (!identical(next, _service)) {
      _service = next;
      if (next != null) {
        unawaited(_load());
      }
    }
  }

  Future<void> _load() async {
    final service = _service;
    if (service == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await service.getTeacherDetail(widget.teacherId);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final teacher = _detail?.teacher ?? widget.initialTeacher;
    final title = teacher?.name.isNotEmpty == true ? teacher!.name : '教师详情';
    final topInset = AdaptiveNavigationScaffold.contentTopInsetOf(
      context,
      extra: TpTokens.pageHorizontalPadding,
    );

    return AdaptiveNavigationScaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar: AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: title,
          leadingItems: const [
            IosNativeNavigationBarItem(
              id: 'back',
              title: '返回',
              sfSymbol: 'chevron.left',
              accessibilityLabel: '返回',
              placementGroup: 'leading-main',
            ),
          ],
          trailingItems: const [
            IosNativeNavigationBarItem(
              id: 'web',
              title: '网页打开',
              sfSymbol: 'safari',
              accessibilityLabel: '在网页打开教师主页',
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'web') {
              unawaited(openCourseBenchWebPage(context, '/teacher/${widget.teacherId}'));
            }
          },
        ),
        material: () => BlurredAppBar(
          title: Text(title),
          actions: [
            TpIconButton(
              tooltip: '在网页打开',
              icon: TpIcons.externalLink,
              onPressed: () => unawaited(
                openCourseBenchWebPage(context, '/teacher/${widget.teacherId}'),
              ),
            ),
          ],
        ),
      ),
      body: _loading && _detail == null
          ? TpPageBody(
              maxWidth: 780,
              child: TpSkeletonScope(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    TpTokens.pageHorizontalPadding,
                    topInset,
                    TpTokens.pageHorizontalPadding,
                    TpTokens.space6,
                  ),
                  children: const [
                    _TeacherPageSkeleton(),
                  ],
                ),
              ),
            )
          : _error != null && _detail == null
              ? TpChromeSafeBody(
                  child: Padding(
                    padding: const EdgeInsets.all(TpTokens.pageHorizontalPadding),
                    child: Center(
                      child: TpStateCard.error(
                        title: '加载教师信息失败',
                        message: _error,
                        onPrimaryAction: () => unawaited(_load()),
                      ),
                    ),
                  ),
                )
              : PageRefreshIndicator(
                  onRefresh: _load,
                  child: TpPageBody(
                    maxWidth: 780,
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(
                        TpTokens.pageHorizontalPadding,
                        topInset,
                        TpTokens.pageHorizontalPadding,
                        TpTokens.space6,
                      ),
                      children: [
                        if (teacher != null)
                          TpCard(
                            padding: const EdgeInsets.all(TpTokens.space4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 24,
                                      backgroundColor: colors.brandSoft,
                                      child: Text(
                                        teacher.name.isNotEmpty ? teacher.name[0] : '师',
                                        style: TpTypography.cardTitle(colors)
                                            .copyWith(color: colors.brandInk),
                                      ),
                                    ),
                                    const SizedBox(width: TpTokens.space3),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            teacher.name,
                                            style: TpTypography.cardTitle(colors)
                                                .copyWith(fontSize: 18),
                                          ),
                                          if (teacher.job.isNotEmpty ||
                                              teacher.institute.isNotEmpty) ...[
                                            const SizedBox(height: 4),
                                            Wrap(
                                              spacing: TpTokens.space2,
                                              runSpacing: TpTokens.space1,
                                              children: [
                                                if (teacher.institute.isNotEmpty)
                                                  CourseBenchInstituteBadge(
                                                    institute: teacher.institute,
                                                  ),
                                                if (teacher.job.isNotEmpty)
                                                  TpBadge(
                                                    label: teacher.job,
                                                    tone: TpBadgeTone.muted,
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                if (teacher.introduction.trim().isNotEmpty) ...[
                                  const SizedBox(height: TpTokens.space3),
                                  Text(
                                    teacher.introduction,
                                    style: TpTypography.itemTitle(colors)
                                        .copyWith(fontWeight: FontWeight.w400),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        const SizedBox(height: TpTokens.space4),
                        Text(
                          '授课课程 (${_detail?.courses.length ?? 0})',
                          style: TpTypography.cardTitle(colors),
                        ),
                        const SizedBox(height: TpTokens.space2),
                        if (_detail == null || _detail!.courses.isEmpty)
                          const TpStateCard.empty(
                            title: '暂无关联课程',
                            compact: true,
                          )
                        else
                          TpCard(
                            child: Column(
                              children: [
                                for (var i = 0; i < _detail!.courses.length; i++) ...[
                                  _CourseItemRow(
                                    course: _detail!.courses[i],
                                    showDivider: i < _detail!.courses.length - 1,
                                    onTap: () => unawaited(
                                      pushAdaptivePage<void>(
                                        context,
                                        builder: (_) => CourseBenchCourseDetailPage(
                                          courseId: _detail!.courses[i].id,
                                          initialCourse: _detail!.courses[i],
                                          initialTeacherHint: teacher?.name,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
    );
  }
}

class _CourseItemRow extends StatelessWidget {
  const _CourseItemRow({
    required this.course,
    required this.showDivider,
    required this.onTap,
  });

  final CourseBenchCourse course;
  final bool showDivider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpCell(
      title: course.name,
      subtitle: '${course.code} · ${course.commentNum} 条评教',
      showDivider: showDivider,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CourseBenchRatingBadge(
            score: course.averageScore,
            commentNum: course.commentNum,
            compact: true,
          ),
          const SizedBox(width: TpTokens.space1),
          Icon(TpIcons.chevronRight, size: TpTokens.iconS, color: colors.textMuted),
        ],
      ),
      onTap: onTap,
    );
  }
}

class _TeacherPageSkeleton extends StatelessWidget {
  const _TeacherPageSkeleton();

  static const List<double> _courseTitleFactors = [0.64, 0.52, 0.72, 0.58];
  static const List<double> _courseSubFactors = [0.42, 0.36, 0.46, 0.40];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TpCard(
          padding: const EdgeInsets.all(TpTokens.space4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const TpAvatarSkeleton(size: 48),
                  const SizedBox(width: TpTokens.space3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TpSkeletonText(
                          style: TpTypography.cardTitle(colors).copyWith(fontSize: 18),
                          widthFactor: 0.36,
                        ),
                        const SizedBox(height: 4),
                        const Wrap(
                          spacing: TpTokens.space2,
                          runSpacing: TpTokens.space1,
                          children: [
                            TpSkeleton.pill(width: 54, height: 20),
                            TpSkeleton.pill(width: 52, height: 20),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: TpTokens.space3),
              TpSkeletonText(
                style: TpTypography.itemTitle(colors).copyWith(fontWeight: FontWeight.w400),
                lines: 2,
                lastLineWidthFactor: 0.68,
              ),
            ],
          ),
        ),
        const SizedBox(height: TpTokens.space4),
        TpSkeletonText(
          style: TpTypography.cardTitle(colors),
          width: 108,
        ),
        const SizedBox(height: TpTokens.space2),
        TpCard(
          child: Column(
            children: [
              for (var i = 0; i < _courseTitleFactors.length; i++)
                TpCellSkeleton(
                  hasSubtitle: true,
                  hasTrailing: true,
                  trailingWidth: 74,
                  trailingHeight: 20,
                  trailingIsPill: true,
                  showDivider: i < _courseTitleFactors.length - 1,
                  titleWidthFactor: _courseTitleFactors[i],
                  subtitleWidthFactor: _courseSubFactors[i],
                ),
            ],
          ),
        ),
      ],
    );
  }
}
