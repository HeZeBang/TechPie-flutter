import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/coursebench_models.dart';
import '../../services/coursebench_service.dart';
import '../../services/service_provider.dart';
import '../../theme/theme.dart';
import '../../widgets/adaptive_navigation_scaffold.dart';
import '../../widgets/adaptive_page_navigation.dart';
import '../../widgets/adaptive_progress_indicator.dart';
import '../../widgets/blurred_app_bar.dart';
import '../../widgets/coursebench/coursebench_markdown.dart';
import '../../widgets/coursebench/coursebench_rating_badge.dart';
import '../../widgets/design_system/design_system.dart';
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

    return Scaffold(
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
            IconButton(
              tooltip: '在网页打开',
              icon: const Icon(TpIcons.externalLink),
              onPressed: () => unawaited(
                openCourseBenchWebPage(context, '/teacher/${widget.teacherId}'),
              ),
            ),
          ],
        ),
      ),
      body: _loading && _detail == null
          ? Padding(
              padding: EdgeInsets.only(top: topInset),
              child: const Center(child: AdaptiveActivityIndicator()),
            )
          : _error != null && _detail == null
              ? Padding(
                  padding: const EdgeInsets.all(TpTokens.pageHorizontalPadding),
                  child: Center(
                    child: TpStateCard.error(
                      title: '加载教师信息失败',
                      message: _error,
                      onPrimaryAction: () => unawaited(_load()),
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
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          title: Text(course.name, style: TpTypography.itemTitle(colors)),
          subtitle: Text(
            '${course.code} · ${course.commentNum} 条评教',
            style: TpTypography.itemMeta(colors),
          ),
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
        ),
        if (showDivider) Divider(height: 1, color: colors.divider),
      ],
    );
  }
}
