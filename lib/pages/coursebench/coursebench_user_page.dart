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
import '../../widgets/blurred_app_bar.dart';
import '../../widgets/coursebench/coursebench_comment_card.dart';
import '../../widgets/coursebench/coursebench_connect_dialog.dart';
import '../../widgets/coursebench/coursebench_markdown.dart';
import '../../widgets/coursebench/coursebench_reply_sheet.dart';
import '../../widgets/ios/ios_native_navigation_bar.dart';
import '../../widgets/page_refresh.dart';
import '../../widgets/uni_auth_login.dart';
import 'coursebench_course_detail_page.dart';
import 'coursebench_editor_page.dart';

/// Displays either "My Reviews" ([userId] == null) or another user's public CourseBench profile.
class CourseBenchUserPage extends StatefulWidget {
  const CourseBenchUserPage({
    super.key,
    this.userId,
    this.initialProfile,
  });

  final int? userId;
  final CourseBenchUserProfile? initialProfile;

  @override
  State<CourseBenchUserPage> createState() => _CourseBenchUserPageState();
}

class _CourseBenchUserPageState extends State<CourseBenchUserPage> {
  CourseBenchService? _service;
  int? _resolvedUserId;
  CourseBenchUserProfile? _profile;
  List<CourseBenchComment> _comments = const [];
  bool _loading = true;
  bool _ensuring = false;
  String? _error;

  bool get _isSelfPage => widget.userId == null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ServiceProvider.of(context).courseBenchService;
    if (!identical(next, _service)) {
      _service?.removeListener(_onServiceChanged);
      _service = next;
      _service?.addListener(_onServiceChanged);
      if (next != null) {
        unawaited(_load());
      }
    }
  }

  @override
  void dispose() {
    _service?.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (!mounted) return;
    if (_isSelfPage && !(_service?.isLoggedIn ?? false)) {
      setState(() {
        _resolvedUserId = 0;
        _profile = null;
        _comments = const [];
        _loading = false;
      });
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
      int targetId;
      if (widget.userId != null) {
        targetId = widget.userId!;
        unawaited(service.getMyUserId().catchError((_) => 0));
      } else {
        if (!service.isLoggedIn) {
          if (!mounted) return;
          setState(() {
            _resolvedUserId = 0;
            _profile = null;
            _comments = const [];
            _loading = false;
          });
          return;
        }
        targetId = await service.getMyUserId(forceRefresh: true);
        if (targetId <= 0) {
          if (!mounted) return;
          setState(() {
            _resolvedUserId = 0;
            _profile = null;
            _comments = const [];
            _loading = false;
          });
          return;
        }
      }

      final profile = await service.getUserProfile(targetId);
      final comments = await service.getUserComments(targetId);
      if (!mounted) return;
      setState(() {
        _resolvedUserId = targetId;
        _profile = profile;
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

  Future<void> _signInAndLoad() async {
    await startUniAuthLogin(context);
    if (mounted) {
      await _load();
    }
  }

  Future<void> _linkAccountNow() async {
    final service = _service;
    if (service == null || _ensuring) return;
    setState(() => _ensuring = true);
    final ok = await showCourseBenchEnsureDialog(context, service);
    if (!mounted) return;
    setState(() => _ensuring = false);
    if (ok) {
      await _load();
    }
  }

  Future<void> _openCourseFromComment(CourseBenchComment comment) async {
    final c = comment.course;
    if (c == null) return;
    await pushAdaptivePage<void>(
      context,
      builder: (_) => CourseBenchCourseDetailPage(courseId: c.id),
    );
    if (mounted) {
      await _load();
    }
  }

  Future<void> _editComment(CourseBenchComment comment) async {
    final courseMeta = comment.course;
    if (courseMeta == null) return;
    final minimalCourse = CourseBenchCourse(
      id: courseMeta.id,
      name: courseMeta.name,
      code: courseMeta.code,
      institute: courseMeta.institute,
      credit: 0,
      scores: comment.scores,
      commentNum: 1,
    );
    final changed = await pushAdaptivePage<bool>(
      context,
      builder: (_) => CourseBenchEditorPage(
        course: minimalCourse,
        groups: const [],
        initialGroupId: comment.group?.id,
        existingComment: comment,
      ),
    );
    if (changed == true && mounted) {
      unawaited(
        _service?.loadCourses(forceRefresh: true).catchError((_) => const <CourseBenchCourse>[]) ??
            Future.value(),
      );
      await _load();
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

    final ok = await runCourseBenchWrite<bool>(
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
      await _load();
    }
  }

  Future<void> _toggleLike(CourseBenchComment comment, int targetStatus) async {
    final service = _service;
    if (service == null) return;
    if (comment.isOwnedBy(service.myUserId)) {
      showAdaptiveFeedback(context: context, message: '不能给自己的评教点赞');
      return;
    }
    final nextStatus = comment.likeStatus == targetStatus ? 0 : targetStatus;
    final ok = await runCourseBenchWrite<bool>(
      context,
      service,
      () async {
        await service.likeComment(commentId: comment.id, status: nextStatus);
        return true;
      },
      errorPrefix: '操作失败',
    );
    if (ok == true && mounted) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final service = _service;
    final profile = _profile ?? widget.initialProfile;
    final title = _isSelfPage ? '我的评教' : (profile?.displayName ?? '用户主页');
    final topInset = AdaptiveNavigationScaffold.contentTopInsetOf(
      context,
      extra: TpTokens.pageHorizontalPadding,
    );
    final webTarget = (_resolvedUserId ?? widget.userId ?? 0) > 0
        ? '/user/${_resolvedUserId ?? widget.userId}'
        : '/';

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
              title: '网页',
              sfSymbol: 'safari',
              accessibilityLabel: '在网页打开 CourseBench',
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'web') {
              unawaited(openCourseBenchWebPage(context, webTarget));
            }
          },
        ),
        material: () => BlurredAppBar(
          title: Text(title),
          actions: [
            TpIconButton(
              tooltip: '在网页打开',
              icon: TpIcons.externalLink,
              onPressed: () => unawaited(openCourseBenchWebPage(context, webTarget)),
            ),
          ],
        ),
      ),
      body: service == null
          ? const TpChromeSafeBody(
              child: Center(child: TpStateCard.error(title: 'CourseBench 服务不可用')),
            )
          : _loading && _profile == null && _resolvedUserId == null
              ? TpPageBody(
                  maxWidth: 800,
                  child: TpSkeletonScope(
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(
                        TpTokens.pageHorizontalPadding,
                        topInset,
                        TpTokens.pageHorizontalPadding,
                        TpTokens.space6,
                      ),
                      children: [
                        _UserPageSkeleton(isSelfPage: _isSelfPage),
                      ],
                    ),
                  ),
                )
              : _error != null && _profile == null && _resolvedUserId == null
                  ? TpChromeSafeBody(
                      child: Padding(
                        padding: const EdgeInsets.all(TpTokens.pageHorizontalPadding),
                        child: Center(
                          child: TpStateCard.error(
                            title: '加载个人信息失败',
                            message: _error,
                            onPrimaryAction: () => unawaited(_load()),
                          ),
                        ),
                      ),
                    )
                  : _buildLoadedBody(context, service, profile, topInset, webTarget),
    );
  }

  Widget _buildLoadedBody(
    BuildContext context,
    CourseBenchService service,
    CourseBenchUserProfile? profile,
    double topInset,
    String webTarget,
  ) {
    final colors = context.tpColors;

    if (_isSelfPage && !service.isLoggedIn) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          TpTokens.pageHorizontalPadding,
          topInset,
          TpTokens.pageHorizontalPadding,
          TpTokens.space5,
        ),
        child: Center(
          child: TpStateCard.prerequisite(
            title: '登录后查看我的评教',
            message: '使用 GeekPie 统一身份账号登录后，即可管理你的 CourseBench 评教并发表新评价。',
            primaryActionLabel: '使用 GeekPie 登录',
            onPrimaryAction: () => unawaited(_signInAndLoad()),
          ),
        ),
      );
    }

    if (_isSelfPage && (_resolvedUserId == null || _resolvedUserId! <= 0)) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          TpTokens.pageHorizontalPadding,
          topInset,
          TpTokens.pageHorizontalPadding,
          TpTokens.space5,
        ),
        child: Center(
          child: TpStateCard.prerequisite(
            icon: TpIcons.userCheck,
            title: '尚未关联 CourseBench 账号',
            message:
                '当前 GeekPie 账号尚未在 CourseBench（coursebench.org）绑定或创建账号。仅浏览评教无需关联；关联后即可查看历史评教、发表评价、点赞与回复。',
            primaryActionLabel: '关联 CourseBench 账号',
            primaryLoading: _ensuring,
            onPrimaryAction: _ensuring ? null : () => unawaited(_linkAccountNow()),
            secondaryActionLabel: '前往网页版',
            onSecondaryAction: () => unawaited(openCourseBenchWebPage(context, '/')),
          ),
        ),
      );
    }

    return PageRefreshIndicator(
      onRefresh: _load,
      child: TpPageBody(
        maxWidth: 800,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            TpTokens.pageHorizontalPadding,
            topInset,
            TpTokens.pageHorizontalPadding,
            TpTokens.space6,
          ),
          children: [
            if (profile != null)
              TpCard(
                padding: const EdgeInsets.all(TpTokens.space4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 22,
                          backgroundColor: colors.brandSoft,
                          child: Text(
                            profile.displayName.isNotEmpty ? profile.displayName[0] : '同',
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
                                profile.displayName,
                                style: TpTypography.cardTitle(colors).copyWith(fontSize: 17),
                              ),
                              if (profile.email.isNotEmpty)
                                Text(
                                  profile.email,
                                  style: TpTypography.itemMeta(colors),
                                ),
                            ],
                          ),
                        ),
                        if (profile.hasCasdoorBound)
                          const TpBadge(
                            label: '已绑定 GeekPie',
                            tone: TpBadgeTone.success,
                          ),
                      ],
                    ),
                    const SizedBox(height: TpTokens.space3),
                    Wrap(
                      spacing: TpTokens.space2,
                      runSpacing: TpTokens.space1,
                      children: [
                        if (profile.gradeLabel.isNotEmpty)
                          TpBadge(label: profile.gradeLabel, tone: TpBadgeTone.info),
                        if (profile.year > 0)
                          TpBadge(label: '${profile.year} 级', tone: TpBadgeTone.muted),
                        if (profile.reward >= 0)
                          TpBadge(
                            label: '激励积分 ${profile.reward}',
                            tone: TpBadgeTone.brand,
                          ),
                      ],
                    ),
                    if (_isSelfPage) ...[
                      const SizedBox(height: TpTokens.space3),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: AdaptiveButton(
                          onPressed: () =>
                              unawaited(openCourseBenchWebPage(context, webTarget)),
                          icon: TpIcons.externalLink,
                          sfSymbol: 'safari',
                          label: '在网页端管理头像、榜单与账号设置',
                          role: AdaptiveButtonRole.plain,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            const SizedBox(height: TpTokens.space4),
            Text(
              '评教记录 (${_comments.length})',
              style: TpTypography.cardTitle(colors),
            ),
            const SizedBox(height: TpTokens.space2),
            if (_comments.isEmpty)
              const TpStateCard.empty(
                icon: TpIcons.messageCircle,
                title: '暂无评教记录',
                message: '发表过的课程评教将显示在这里',
              )
            else
              for (var i = 0; i < _comments.length; i++) ...[
                CourseBenchCommentCard(
                  comment: _comments[i],
                  viewerUserId: service.myUserId,
                  showCourseHeader: true,
                  onTapCourse: () => unawaited(_openCourseFromComment(_comments[i])),
                  onLike: () => unawaited(_toggleLike(_comments[i], 1)),
                  onDislike: () => unawaited(_toggleLike(_comments[i], 2)),
                  onReply: () => unawaited(
                    showCourseBenchReplySheet(
                      context,
                      service: service,
                      comment: _comments[i],
                    ),
                  ),
                  onEdit: _comments[i].isOwnedBy(service.myUserId)
                      ? () => unawaited(_editComment(_comments[i]))
                      : null,
                  onDelete: _comments[i].isOwnedBy(service.myUserId)
                      ? () => unawaited(_deleteComment(_comments[i]))
                      : null,
                ),
                if (i < _comments.length - 1) const SizedBox(height: TpTokens.space3),
              ],
          ],
        ),
      ),
    );
  }
}

class _UserPageSkeleton extends StatelessWidget {
  const _UserPageSkeleton({required this.isSelfPage});

  final bool isSelfPage;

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
                  const TpAvatarSkeleton(size: 44),
                  const SizedBox(width: TpTokens.space3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TpSkeletonText(
                          style: TpTypography.cardTitle(colors).copyWith(fontSize: 17),
                          widthFactor: 0.42,
                        ),
                        TpSkeletonText(
                          style: TpTypography.itemMeta(colors),
                          widthFactor: 0.62,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: TpTokens.space2),
                  const TpSkeleton.pill(width: 84, height: 20),
                ],
              ),
              const SizedBox(height: TpTokens.space3),
              const Wrap(
                spacing: TpTokens.space2,
                runSpacing: TpTokens.space1,
                children: [
                  TpSkeleton.pill(width: 56, height: 20),
                  TpSkeleton.pill(width: 52, height: 20),
                  TpSkeleton.pill(width: 78, height: 20),
                ],
              ),
              if (isSelfPage) ...[
                const SizedBox(height: TpTokens.space3),
                TpSkeletonText(
                  style: TpTypography.itemMeta(colors),
                  width: 196,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: TpTokens.space4),
        TpSkeletonText(
          style: TpTypography.cardTitle(colors),
          width: 100,
        ),
        const SizedBox(height: TpTokens.space2),
        const _UserCommentCardSkeleton(index: 0),
        const SizedBox(height: TpTokens.space3),
        const _UserCommentCardSkeleton(index: 1),
      ],
    );
  }
}

class _UserCommentCardSkeleton extends StatelessWidget {
  const _UserCommentCardSkeleton({required this.index});

  final int index;

  static const List<double> _titleFactors = [0.60, 0.48];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final titleFactor = _titleFactors[index % _titleFactors.length];

    return TpCard(
      padding: const EdgeInsets.all(TpTokens.space4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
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
                const TpSkeleton.pill(width: 48, height: 20),
                const SizedBox(width: TpTokens.space2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TpSkeletonText(
                        style: TpTypography.itemTitle(colors).copyWith(fontSize: 13.5),
                        widthFactor: 0.72,
                      ),
                      TpSkeletonText(
                        style: TpTypography.itemMeta(colors),
                        widthFactor: 0.34,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: TpTokens.space2),
                const TpSkeleton(
                  width: TpTokens.iconS,
                  height: TpTokens.iconS,
                  borderRadius: TpTokens.radiusXs,
                ),
              ],
            ),
          ),
          const SizedBox(height: TpTokens.space3),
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
            lines: 2,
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
