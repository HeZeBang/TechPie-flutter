import 'dart:async';

import 'package:flutter/material.dart';

import '../../components/components.dart';
import '../../models/coursebench_models.dart';
import '../../services/coursebench_service.dart';
import '../../services/service_provider.dart';
import '../../theme/theme.dart';
import '../../widgets/adaptive_alert_dialog.dart';
import '../../widgets/adaptive_button.dart';
import '../../widgets/adaptive_feedback.dart';
import '../../widgets/adaptive_navigation_scaffold.dart';
import '../../widgets/adaptive_page_navigation.dart';
import '../../widgets/adaptive_segmented_control.dart';
import '../../widgets/blurred_app_bar.dart';
import '../../widgets/coursebench/coursebench_comment_card.dart';
import '../../widgets/coursebench/coursebench_connect_dialog.dart';
import '../../widgets/coursebench/coursebench_markdown.dart';
import '../../widgets/coursebench/coursebench_rating_badge.dart';
import '../../widgets/coursebench/coursebench_reply_sheet.dart';
import '../../widgets/coursebench/coursebench_score_bars.dart';
import '../../widgets/ios/ios_native_navigation_bar.dart';
import '../../widgets/page_refresh.dart';
import 'coursebench_editor_page.dart';
import 'coursebench_teacher_page.dart';
import 'coursebench_user_page.dart';

/// Standalone page displaying CourseBench course ratings, teaching groups, and reviews.
class CourseBenchCourseDetailPage extends StatelessWidget {
  const CourseBenchCourseDetailPage({
    super.key,
    required this.courseId,
    this.initialCourse,
    this.initialTeacherHint,
  });

  final int courseId;
  final CourseBenchCourse? initialCourse;
  final String? initialTeacherHint;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final title = initialCourse != null ? '${initialCourse!.code} ${initialCourse!.name}' : '课程评教详情';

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
              accessibilityLabel: '在网页打开 CourseBench',
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'web') {
              unawaited(openCourseBenchWebPage(context, '/course/$courseId'));
            }
          },
        ),
        material: () => BlurredAppBar(
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            TpIconButton(
              tooltip: '在网页打开',
              icon: TpIcons.externalLink,
              onPressed: () => unawaited(openCourseBenchWebPage(context, '/course/$courseId')),
            ),
          ],
        ),
      ),
      body: CourseBenchCourseDetailView(
        courseId: courseId,
        initialCourse: initialCourse,
        initialTeacherHint: initialTeacherHint,
      ),
    );
  }
}

/// Reusable detail body shared by [CourseBenchCourseDetailPage] and desktop split pane.
class CourseBenchCourseDetailView extends StatefulWidget {
  const CourseBenchCourseDetailView({
    super.key,
    required this.courseId,
    this.initialCourse,
    this.initialTeacherHint,
    this.embedded = false,
    this.onDataChanged,
  });

  final int courseId;
  final CourseBenchCourse? initialCourse;
  final String? initialTeacherHint;
  final bool embedded;
  final VoidCallback? onDataChanged;

  @override
  State<CourseBenchCourseDetailView> createState() => _CourseBenchCourseDetailViewState();
}

class _CourseBenchCourseDetailViewState extends State<CourseBenchCourseDetailView> {
  CourseBenchService? _service;
  CourseBenchCourseDetail? _detail;
  List<CourseBenchComment> _comments = const [];
  int? _selectedGroupId;
  bool _appliedInitialTeacherHint = false;
  int _sortMode = 0; // 0: latest, 1: hottest
  bool _loading = true;
  bool _loadingComments = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ServiceProvider.of(context).courseBenchService;
    if (!identical(next, _service)) {
      _service = next;
      if (next != null) {
        unawaited(_loadAll());
      }
    }
  }

  @override
  void didUpdateWidget(covariant CourseBenchCourseDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.courseId != widget.courseId) {
      _detail = null;
      _comments = const [];
      _selectedGroupId = null;
      _appliedInitialTeacherHint = false;
      _error = null;
      if (_service != null) {
        unawaited(_loadAll());
      }
    }
  }

  Future<void> _loadAll() async {
    final service = _service;
    if (service == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detailFuture = service.getCourseDetail(widget.courseId);
      final viewerFuture = service.getMyUserId().catchError((_) => 0);
      final detail = await detailFuture;
      await viewerFuture;

      if (!_appliedInitialTeacherHint && widget.initialTeacherHint != null) {
        _appliedInitialTeacherHint = true;
        final matchedGroup = service.matchCourseGroup(detail, widget.initialTeacherHint);
        if (matchedGroup != null) {
          _selectedGroupId = matchedGroup.id;
        }
      }

      final comments = _selectedGroupId == null
          ? await service.getCourseComments(widget.courseId)
          : await service.getCourseGroupComments(_selectedGroupId!);

      if (!mounted) return;
      setState(() {
        _detail = detail;
        _comments = comments;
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

  Future<void> _selectGroup(int? groupId) async {
    final service = _service;
    if (service == null || _selectedGroupId == groupId) return;
    setState(() {
      _selectedGroupId = groupId;
      _loadingComments = true;
    });
    try {
      final comments = groupId == null
          ? await service.getCourseComments(widget.courseId)
          : await service.getCourseGroupComments(groupId);
      if (!mounted) return;
      setState(() {
        _comments = comments;
        _loadingComments = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loadingComments = false);
      showAdaptiveFeedback(
        context: context,
        message: '筛选授课组失败：$error',
        style: AdaptiveFeedbackStyle.error,
      );
    }
  }

  List<CourseBenchComment> _sortedComments() {
    final copy = List<CourseBenchComment>.from(_comments);
    if (_sortMode == 1) {
      copy.sort((a, b) {
        final scoreDiff = (b.like - b.dislike).compareTo(a.like - a.dislike);
        if (scoreDiff != 0) return scoreDiff;
        return b.updateTime.compareTo(a.updateTime);
      });
    } else {
      copy.sort((a, b) => b.updateTime.compareTo(a.updateTime));
    }
    return copy;
  }

  Future<void> _openWriteEditor({CourseBenchComment? existing}) async {
    final detail = _detail;
    final service = _service;
    if (detail == null || service == null) return;
    if (detail.groups.isEmpty && existing == null) {
      showAdaptiveFeedback(
        context: context,
        message: '该课程暂无可选授课组，请在 CourseBench 网页端反馈',
        style: AdaptiveFeedbackStyle.error,
      );
      return;
    }

    final changed = await pushAdaptivePage<bool>(
      context,
      builder: (_) => CourseBenchEditorPage(
        course: detail.course,
        groups: detail.groups,
        initialGroupId: _selectedGroupId ?? detail.groups.firstOrNull?.id,
        existingComment: existing,
      ),
    );
    if (changed == true && mounted) {
      unawaited(service.loadCourses(forceRefresh: true).catchError((_) => const <CourseBenchCourse>[]));
      await _loadAll();
      widget.onDataChanged?.call();
    }
  }

  Future<void> _toggleCommentLike(CourseBenchComment comment, int targetStatus) async {
    final service = _service;
    if (service == null) return;
    if (comment.isOwnedBy(service.myUserId)) {
      showAdaptiveFeedback(context: context, message: '不能给自己的评教点赞');
      return;
    }
    final nextStatus = comment.likeStatus == targetStatus ? 0 : targetStatus;
    final ok = await runCourseBenchWrite(
      context,
      service,
      () async {
        await service.likeComment(commentId: comment.id, status: nextStatus);
        return true;
      },
      errorPrefix: '操作失败',
    );
    if (ok == true && mounted) {
      await _loadAll();
    }
  }

  Future<void> _deleteComment(CourseBenchComment comment) async {
    final service = _service;
    if (service == null) return;
    final confirmed = await showAdaptiveAlertDialog<bool>(
      context: context,
      title: '删除评教',
      message: '确认删除《${comment.title}》？此操作不可撤销。',
      actions: const [
        AdaptiveAlertAction<bool>(label: '取消', value: false, isCancel: true),
        AdaptiveAlertAction<bool>(label: '删除', value: true, isDestructive: true),
      ],
    );
    if (confirmed != true || !mounted) return;
    final ok = await runCourseBenchWrite(
      context,
      service,
      () async {
        await service.deleteComment(comment.id);
        return true;
      },
      errorPrefix: '删除失败',
    );
    if (ok == true && mounted) {
      showAdaptiveFeedback(
        context: context,
        message: '已删除评教',
        style: AdaptiveFeedbackStyle.success,
      );
      unawaited(service.loadCourses(forceRefresh: true).catchError((_) => const <CourseBenchCourse>[]));
      await _loadAll();
      widget.onDataChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final service = _service;
    if (service == null) {
      return const TpChromeSafeBody(
        child: Center(
          child: TpStateCard.error(
            title: 'CourseBench 服务不可用',
            message: '请稍后重试',
          ),
        ),
      );
    }

    final topInset = widget.embedded
        ? TpTokens.pageHorizontalPadding
        : AdaptiveNavigationScaffold.contentTopInsetOf(
            context,
            extra: TpTokens.pageHorizontalPadding,
          );

    if (_loading && _detail == null) {
      return TpPageBody(
        maxWidth: 820,
        child: TpSkeletonScope(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              TpTokens.pageHorizontalPadding,
              topInset,
              TpTokens.pageHorizontalPadding,
              TpTokens.space6,
            ),
            children: const [
              _CourseDetailSkeleton(),
            ],
          ),
        ),
      );
    }

    if (_error != null && _detail == null) {
      return TpChromeSafeBody(
        child: Padding(
          padding: const EdgeInsets.all(TpTokens.pageHorizontalPadding),
          child: Center(
            child: TpStateCard.error(
              title: '加载课程详情失败',
              message: _error,
              onPrimaryAction: () => unawaited(_loadAll()),
            ),
          ),
        ),
      );
    }

    final course = _detail?.course ?? widget.initialCourse;
    if (course == null) {
      return const TpChromeSafeBody(
        child: Center(child: TpStateCard.empty(title: '未找到课程')),
      );
    }

    final detail = _detail;
    final selectedGroup = detail?.groups.where((g) => g.id == _selectedGroupId).firstOrNull;
    final displayScores = selectedGroup?.scores ?? course.scores;
    final displayAvg = selectedGroup?.averageScore ?? course.averageScore;
    final displayCount = selectedGroup?.commentNum ?? course.commentNum;
    final comments = _sortedComments();

    return PageRefreshIndicator(
      onRefresh: _loadAll,
      child: TpPageBody(
        maxWidth: 820,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            TpTokens.pageHorizontalPadding,
            topInset,
            TpTokens.pageHorizontalPadding,
            TpTokens.space6,
          ),
          children: [
            TpCard(
              padding: const EdgeInsets.all(TpTokens.space4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CourseBenchInstituteBadge(institute: course.institute),
                      const SizedBox(width: TpTokens.space2),
                      TpBadge(label: course.code, tone: TpBadgeTone.muted),
                      const SizedBox(width: TpTokens.space2),
                      TpBadge(
                        label: '${course.credit == course.credit.roundToDouble() ? course.credit.round() : course.credit} 学分',
                        tone: TpBadgeTone.info,
                      ),
                      const Spacer(),
                      CourseBenchRatingBadge(
                        score: displayAvg,
                        commentNum: displayCount,
                      ),
                    ],
                  ),
                  const SizedBox(height: TpTokens.space3),
                  Text(
                    course.name,
                    style: TpTypography.cardTitle(colors).copyWith(fontSize: 19),
                  ),
                  const SizedBox(height: TpTokens.space1),
                  Text(
                    '${course.institute} · 共 ${course.commentNum} 条评教'
                    '${selectedGroup != null ? '（当前授课组 $displayCount 条）' : ''}',
                    style: TpTypography.itemMeta(colors),
                  ),
                  const SizedBox(height: TpTokens.space4),
                  CourseBenchScoreBars(
                    scores: displayScores,
                    commentNum: displayCount,
                  ),
                  const SizedBox(height: TpTokens.space4),
                  Wrap(
                    spacing: TpTokens.space2,
                    runSpacing: TpTokens.space2,
                    children: [
                      AdaptiveButton(
                        onPressed: () => unawaited(_openWriteEditor()),
                        icon: TpIcons.edit,
                        sfSymbol: 'square.and.pencil',
                        label: '写评教',
                        role: AdaptiveButtonRole.prominent,
                        width: 124,
                      ),
                      AdaptiveButton(
                        onPressed: () => unawaited(
                          openCourseBenchWebPage(context, '/course/${course.id}'),
                        ),
                        icon: TpIcons.externalLink,
                        sfSymbol: 'safari',
                        label: '网页查看',
                        role: AdaptiveButtonRole.standard,
                        width: 124,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (detail != null && detail.groups.isNotEmpty) ...[
              const SizedBox(height: TpTokens.space3),
              TpCard(
                title: '授课组与教师',
                leadingIcon: TpIcons.graduation,
                padding: const EdgeInsets.fromLTRB(
                  TpTokens.space4,
                  TpTokens.space1,
                  TpTokens.space4,
                  TpTokens.space4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: TpTokens.space2,
                      runSpacing: TpTokens.space2,
                      children: [
                        TpChip(
                          label: '全部授课组 (${detail.course.commentNum})',
                          variant: TpChipVariant.choice,
                          selected: _selectedGroupId == null,
                          onTap: () => unawaited(_selectGroup(null)),
                        ),
                        for (final g in detail.groups)
                          TpChip(
                            label: '${g.teacherDisplay} (${g.commentNum})',
                            variant: TpChipVariant.choice,
                            selected: _selectedGroupId == g.id,
                            onTap: () => unawaited(_selectGroup(g.id)),
                          ),
                      ],
                    ),
                    if (_uniqueRealTeachers(detail).isNotEmpty) ...[
                      const SizedBox(height: TpTokens.space3),
                      Wrap(
                        spacing: TpTokens.space2,
                        runSpacing: TpTokens.space1,
                        children: [
                          for (final t in _uniqueRealTeachers(detail))
                            TpChip(
                              label: '教师主页：${t.name}',
                              variant: TpChipVariant.action,
                              icon: TpIcons.profile,
                              onTap: () => unawaited(
                                pushAdaptivePage<void>(
                                  context,
                                  builder: (_) => CourseBenchTeacherPage(
                                    teacherId: t.id,
                                    initialTeacher: t,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: TpTokens.space4),
            Row(
              children: [
                Text(
                  '课程评教 (${comments.length})',
                  style: TpTypography.cardTitle(colors),
                ),
                const Spacer(),
                AdaptiveSegmentedControl(
                  value: _sortMode,
                  segments: const ['最新', '最热'],
                  shrinkWrap: true,
                  height: 32,
                  onChanged: (idx) => setState(() => _sortMode = idx),
                ),
              ],
            ),
            const SizedBox(height: TpTokens.space3),
            if (_loadingComments)
              const TpSkeletonScope(
                child: Column(
                  children: [
                    _CourseCommentCardSkeleton(index: 0),
                    SizedBox(height: TpTokens.space3),
                    _CourseCommentCardSkeleton(index: 1),
                    SizedBox(height: TpTokens.space3),
                    _CourseCommentCardSkeleton(index: 2),
                  ],
                ),
              )
            else if (comments.isEmpty)
              TpStateCard.empty(
                icon: TpIcons.messageCircle,
                title: '暂无评教',
                message: '还没有同学评价该授课组，来分享你的真实课程体验吧',
                primaryActionLabel: '写第一条评教',
                primaryActionIcon: TpIcons.edit,
                primaryActionSfSymbol: 'square.and.pencil',
                onPrimaryAction: () => unawaited(_openWriteEditor()),
              )
            else
              for (var i = 0; i < comments.length; i++) ...[
                CourseBenchCommentCard(
                  comment: comments[i],
                  viewerUserId: service.myUserId,
                  onLike: () => unawaited(_toggleCommentLike(comments[i], 1)),
                  onDislike: () => unawaited(_toggleCommentLike(comments[i], 2)),
                  onReply: () => unawaited(
                    showCourseBenchReplySheet(
                      context,
                      service: service,
                      comment: comments[i],
                    ),
                  ),
                  onTapUser: (!comments[i].isAnonymous && comments[i].user != null)
                      ? () => unawaited(
                            pushAdaptivePage<void>(
                              context,
                              builder: (_) => CourseBenchUserPage(
                                userId: comments[i].user!.id,
                                initialProfile: comments[i].user,
                              ),
                            ),
                          )
                      : null,
                  onEdit: comments[i].isOwnedBy(service.myUserId)
                      ? () => unawaited(_openWriteEditor(existing: comments[i]))
                      : null,
                  onDelete: comments[i].isOwnedBy(service.myUserId)
                      ? () => unawaited(_deleteComment(comments[i]))
                      : null,
                ),
                if (i < comments.length - 1)
                  const SizedBox(height: TpTokens.space3),
              ],
          ],
        ),
      ),
    );
  }

  List<CourseBenchTeacherBrief> _uniqueRealTeachers(CourseBenchCourseDetail detail) {
    final seen = <int>{};
    final out = <CourseBenchTeacherBrief>[];
    final sourceGroups = _selectedGroupId == null
        ? detail.groups
        : detail.groups.where((g) => g.id == _selectedGroupId);
    for (final g in sourceGroups) {
      for (final t in g.teachers) {
        if (!t.isPlaceholderOther && seen.add(t.id)) {
          out.add(t);
        }
      }
    }
    return out;
  }
}

class _CourseDetailSkeleton extends StatelessWidget {
  const _CourseDetailSkeleton();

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
              const Row(
                children: [
                  TpSkeleton.pill(width: 50, height: 20),
                  SizedBox(width: TpTokens.space2),
                  TpSkeleton.pill(width: 60, height: 20),
                  SizedBox(width: TpTokens.space2),
                  TpSkeleton.pill(width: 48, height: 20),
                  Spacer(),
                  TpSkeleton.pill(width: 84, height: 22),
                ],
              ),
              const SizedBox(height: TpTokens.space3),
              TpSkeletonText(
                style: TpTypography.cardTitle(colors).copyWith(fontSize: 19),
                widthFactor: 0.66,
              ),
              const SizedBox(height: TpTokens.space1),
              TpSkeletonText(
                style: TpTypography.itemMeta(colors),
                widthFactor: 0.52,
              ),
              const SizedBox(height: TpTokens.space4),
              for (var i = 0; i < 4; i++) ...[
                Row(
                  children: [
                    SizedBox(
                      width: 64,
                      child: TpSkeletonText(
                        style: TpTypography.itemMeta(colors),
                        width: 48,
                      ),
                    ),
                    const SizedBox(width: TpTokens.space2),
                    const Expanded(
                      child: TpSkeleton(
                        height: 6,
                        borderRadius: TpTokens.radiusPill,
                      ),
                    ),
                    const SizedBox(width: TpTokens.space3),
                    SizedBox(
                      width: 72,
                      child: TpSkeletonText(
                        style: TpTypography.cardMeta(colors),
                        width: 52,
                        alignment: Alignment.centerRight,
                      ),
                    ),
                  ],
                ),
                if (i < 3) const SizedBox(height: TpTokens.space2),
              ],
              const SizedBox(height: TpTokens.space4),
              const Wrap(
                spacing: TpTokens.space2,
                runSpacing: TpTokens.space2,
                children: [
                  TpSkeleton(
                    width: 124,
                    height: 40,
                    borderRadius: TpTokens.radiusS,
                  ),
                  TpSkeleton(
                    width: 124,
                    height: 40,
                    borderRadius: TpTokens.radiusS,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: TpTokens.space3),
        TpCard(
          padding: const EdgeInsets.all(TpTokens.space4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const TpSkeleton(
                    width: TpTokens.iconS,
                    height: TpTokens.iconS,
                    borderRadius: TpTokens.radiusXs,
                  ),
                  const SizedBox(width: TpTokens.space2),
                  TpSkeletonText(
                    style: TpTypography.cardTitle(colors),
                    width: 96,
                  ),
                ],
              ),
              const SizedBox(height: TpTokens.space3),
              const Wrap(
                spacing: TpTokens.space2,
                runSpacing: TpTokens.space2,
                children: [
                  TpSkeleton.pill(width: 112, height: 32),
                  TpSkeleton.pill(width: 86, height: 32),
                  TpSkeleton.pill(width: 94, height: 32),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: TpTokens.space4),
        Row(
          children: [
            TpSkeletonText(
              style: TpTypography.cardTitle(colors),
              width: 96,
            ),
            const Spacer(),
            const TpSkeleton(
              width: 108,
              height: 32,
              borderRadius: TpTokens.radiusS,
            ),
          ],
        ),
        const SizedBox(height: TpTokens.space3),
        const _CourseCommentCardSkeleton(index: 0),
        const SizedBox(height: TpTokens.space3),
        const _CourseCommentCardSkeleton(index: 1),
      ],
    );
  }
}

class _CourseCommentCardSkeleton extends StatelessWidget {
  const _CourseCommentCardSkeleton({required this.index});

  final int index;

  static const List<double> _titleFactors = [0.58, 0.46, 0.64];
  static const List<int> _bodyLines = [3, 2, 3];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final titleFactor = _titleFactors[index % _titleFactors.length];
    final bodyLines = _bodyLines[index % _bodyLines.length];

    return TpCard(
      padding: const EdgeInsets.all(TpTokens.space4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const TpAvatarSkeleton(size: 28),
              const SizedBox(width: TpTokens.space2),
              TpSkeletonText(
                style: TpTypography.itemTitle(colors).copyWith(fontSize: 13.5),
                width: 72,
              ),
              const SizedBox(width: TpTokens.space2),
              const TpSkeleton.pill(width: 56, height: 20),
              const Spacer(),
              TpSkeletonText(
                style: TpTypography.itemMeta(colors),
                width: 52,
                alignment: Alignment.centerRight,
              ),
            ],
          ),
          const SizedBox(height: 2),
          TpSkeletonText(
            style: TpTypography.itemMeta(colors).copyWith(fontSize: 11.5),
            width: 108,
          ),
          const SizedBox(height: TpTokens.space3),
          TpSkeletonText(
            style: TpTypography.cardTitle(colors),
            widthFactor: titleFactor,
          ),
          const SizedBox(height: TpTokens.space2),
          const Wrap(
            spacing: TpTokens.space2,
            runSpacing: TpTokens.space1,
            children: [
              TpSkeleton.pill(width: 74, height: 20),
              TpSkeleton.pill(width: 78, height: 20),
              TpSkeleton.pill(width: 70, height: 20),
              TpSkeleton.pill(width: 76, height: 20),
            ],
          ),
          const SizedBox(height: TpTokens.space3),
          TpSkeletonText(
            style: TpTypography.itemTitle(colors).copyWith(fontWeight: FontWeight.w400),
            lines: bodyLines,
            lastLineWidthFactor: 0.64,
          ),
          const SizedBox(height: TpTokens.space3),
          const Row(
            children: [
              TpSkeleton.pill(width: 52, height: 26),
              SizedBox(width: TpTokens.space2),
              TpSkeleton.pill(width: 52, height: 26),
              SizedBox(width: TpTokens.space2),
              TpSkeleton.pill(width: 58, height: 26),
            ],
          ),
        ],
      ),
    );
  }
}
