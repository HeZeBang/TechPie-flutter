import 'dart:async';

import 'package:flutter/material.dart';

import '../../components/components.dart';
import '../../models/coursebench_models.dart';
import '../../services/coursebench_service.dart';
import '../../services/service_provider.dart';
import '../../theme/theme.dart';
import '../../widgets/adaptive_button.dart';
import '../../widgets/adaptive_feedback.dart';
import '../../widgets/adaptive_navigation_scaffold.dart';
import '../../widgets/adaptive_page_navigation.dart';
import '../../widgets/adaptive_segmented_control.dart';
import '../../widgets/adaptive_select.dart';
import '../../widgets/blurred_app_bar.dart';
import '../../widgets/coursebench/coursebench_comment_card.dart';
import '../../widgets/coursebench/coursebench_connect_dialog.dart';
import '../../widgets/coursebench/coursebench_markdown.dart';
import '../../widgets/coursebench/coursebench_rating_badge.dart';
import '../../widgets/coursebench/coursebench_reply_sheet.dart';
import '../../widgets/ios/ios_native_navigation_bar.dart';
import '../../widgets/page_refresh.dart';
import 'coursebench_course_detail_page.dart';
import 'coursebench_teacher_page.dart';
import 'coursebench_user_page.dart';

/// Main CourseBench hub page with Courses, Recent Reviews, and Teachers tabs,
/// search/institute/sort filters, offline cache fallback, and desktop split pane.
class CourseBenchHubPage extends StatefulWidget {
  const CourseBenchHubPage({
    super.key,
    this.initialSegment = 0,
  });

  final int initialSegment;

  @override
  State<CourseBenchHubPage> createState() => _CourseBenchHubPageState();
}

class _CourseBenchHubPageState extends State<CourseBenchHubPage> {
  static const String _allInstitute = '__all__';

  CourseBenchService? _service;
  late int _segment = widget.initialSegment.clamp(0, 2);
  late final TpFloatingSearchController _search = TpFloatingSearchController(
    enabled: _segment == 0 || _segment == 2,
  )..addListener(_onSearchStateChanged);

  String _query = '';
  String _courseInstitute = _allInstitute;
  String _courseSort = 'comments'; // comments | score | code
  String _teacherInstitute = _allInstitute;

  bool _loadingCourses = false;
  String? _coursesError;

  bool _loadingTeachers = false;
  String? _teachersError;
  bool _teachersLoaded = false;

  bool _loadingRecent = false;
  bool _loadingMoreRecent = false;
  String? _recentError;
  bool _recentLoaded = false;
  int _recentPage = 1;
  bool _recentHasMore = false;
  List<CourseBenchComment> _recentComments = const [];

  CourseBenchCourse? _selectedSplitCourse;

  void _onSearchStateChanged() {
    if (mounted) setState(() {});
  }

  void _onSearchTextChanged() {
    final next = _search.text.trim().toLowerCase();
    if (next != _query) {
      setState(() => _query = next);
    }
  }

  @override
  void initState() {
    super.initState();
    _search.textController.addListener(_onSearchTextChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ServiceProvider.of(context).courseBenchService;
    if (!identical(next, _service)) {
      _service?.removeListener(_onServiceUpdated);
      _service = next;
      _service?.addListener(_onServiceUpdated);
      if (next != null) {
        unawaited(_loadSegmentData(_segment));
      }
    }
  }

  @override
  void dispose() {
    _service?.removeListener(_onServiceUpdated);
    _search.textController.removeListener(_onSearchTextChanged);
    _search
      ..removeListener(_onSearchStateChanged)
      ..dispose();
    super.dispose();
  }

  void _onServiceUpdated() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadSegmentData(int segment, {bool forceRefresh = false}) async {
    switch (segment) {
      case 0:
        await _loadCourses(forceRefresh: forceRefresh);
        break;
      case 1:
        await _loadRecent(reset: true);
        break;
      case 2:
        await _loadTeachers(forceRefresh: forceRefresh);
        break;
    }
  }

  Future<void> _loadCourses({bool forceRefresh = false}) async {
    final service = _service;
    if (service == null) return;
    setState(() {
      _loadingCourses = true;
      _coursesError = null;
    });
    try {
      await service.loadCourses(forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() => _loadingCourses = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _coursesError = '$error';
        _loadingCourses = false;
      });
    }
  }

  Future<void> _loadTeachers({bool forceRefresh = false}) async {
    final service = _service;
    if (service == null) return;
    if (!forceRefresh && _teachersLoaded && service.teachers.isNotEmpty) return;
    setState(() {
      _loadingTeachers = true;
      _teachersError = null;
    });
    try {
      await service.loadTeachers(forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() {
        _loadingTeachers = false;
        _teachersLoaded = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _teachersError = '$error';
        _loadingTeachers = false;
      });
    }
  }

  Future<void> _loadRecent({bool reset = false}) async {
    final service = _service;
    if (service == null) return;
    if (!reset && _recentLoaded && _recentComments.isNotEmpty) return;
    setState(() {
      _loadingRecent = true;
      _recentError = null;
      if (reset) _recentPage = 1;
    });
    try {
      await service.getMyUserId().catchError((_) => 0);
      final page = await service.loadRecentComments(page: 1);
      if (!mounted) return;
      setState(() {
        _recentComments = page.comments;
        _recentPage = 1;
        _recentHasMore = page.hasMore;
        _recentLoaded = true;
        _loadingRecent = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _recentError = '$error';
        _loadingRecent = false;
      });
    }
  }

  Future<void> _loadMoreRecent() async {
    final service = _service;
    if (service == null || _loadingMoreRecent || !_recentHasMore) return;
    setState(() => _loadingMoreRecent = true);
    try {
      final nextPage = _recentPage + 1;
      final res = await service.loadRecentComments(page: nextPage);
      if (!mounted) return;
      setState(() {
        _recentComments = [..._recentComments, ...res.comments];
        _recentPage = nextPage;
        _recentHasMore = res.hasMore;
        _loadingMoreRecent = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loadingMoreRecent = false);
      showAdaptiveFeedback(
        context: context,
        message: '加载更多失败：$error',
        style: AdaptiveFeedbackStyle.error,
      );
    }
  }

  List<String> _instituteOptionsFrom(Iterable<String> rawInstitutes) {
    final extras = <String>{};
    for (final inst in rawInstitutes) {
      final trimmed = inst.trim();
      if (trimmed.isNotEmpty && !CourseBenchInstitute.catalog.containsKey(trimmed)) {
        extras.add(trimmed);
      }
    }
    return [
      ...CourseBenchInstitute.knownNames,
      ...extras.toList()..sort(),
    ];
  }

  List<CourseBenchCourse> _filteredCourses(CourseBenchService service) {
    final list = service.courses.where((c) {
      if (_courseInstitute != _allInstitute && c.institute.trim() != _courseInstitute) {
        return false;
      }
      if (_query.isNotEmpty) {
        final haystack = '${c.code} ${c.name} ${c.institute}'.toLowerCase();
        if (!haystack.contains(_query)) return false;
      }
      return true;
    }).toList();

    switch (_courseSort) {
      case 'score':
        list.sort((a, b) {
          final aEnough = a.tier.hasEnoughData ? 1 : 0;
          final bEnough = b.tier.hasEnoughData ? 1 : 0;
          if (aEnough != bEnough) return bEnough.compareTo(aEnough);
          final scoreDiff = b.averageScore.compareTo(a.averageScore);
          if (scoreDiff != 0) return scoreDiff;
          return b.commentNum.compareTo(a.commentNum);
        });
        break;
      case 'code':
        list.sort((a, b) => a.code.compareTo(b.code));
        break;
      case 'comments':
      default:
        list.sort((a, b) {
          final cnt = b.commentNum.compareTo(a.commentNum);
          if (cnt != 0) return cnt;
          return b.averageScore.compareTo(a.averageScore);
        });
        break;
    }
    return list;
  }

  List<CourseBenchTeacherBrief> _filteredTeachers(CourseBenchService service) {
    return service.teachers.where((t) {
      if (t.isPlaceholderOther) return false;
      if (_teacherInstitute != _allInstitute && t.institute.trim() != _teacherInstitute) {
        return false;
      }
      if (_query.isNotEmpty) {
        final haystack = '${t.name} ${t.institute} ${t.job}'.toLowerCase();
        if (!haystack.contains(_query)) return false;
      }
      return true;
    }).toList();
  }

  void _openCourse(CourseBenchCourse course, {required bool isSplitPane}) {
    if (isSplitPane) {
      setState(() => _selectedSplitCourse = course);
      return;
    }
    unawaited(
      pushAdaptivePage<void>(
        context,
        builder: (_) => CourseBenchCourseDetailPage(
          courseId: course.id,
          initialCourse: course,
        ),
      ),
    );
  }

  void _openCourseByBrief(
    CourseBenchCommentCourseBrief brief, {
    required bool isSplitPane,
  }) {
    final stub = CourseBenchCourse(
      id: brief.id,
      name: brief.name,
      code: brief.code,
      institute: brief.institute,
      credit: 0,
      scores: const [0, 0, 0, 0],
      commentNum: 0,
    );
    _openCourse(stub, isSplitPane: isSplitPane);
  }

  Future<void> _toggleRecentLike(CourseBenchComment comment, int targetStatus) async {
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
      await _loadRecent(reset: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final service = _service;

    return AdaptiveNavigationScaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar: AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      insetBodyTop: true,
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: 'CourseBench 评教',
          leadingItems: const [
            IosNativeNavigationBarItem(
              id: 'back',
              title: '返回',
              sfSymbol: 'chevron.left',
              accessibilityLabel: '返回',
              placementGroup: 'leading-main',
            ),
          ],
          trailingItems: [
            IosNativeNavigationBarItem(
              id: 'search',
              sfSymbol: 'magnifyingglass',
              accessibilityLabel: '搜索课程或教师',
              hidden: !_search.showAppBarAction,
              placementGroup: 'trailing-main',
            ),
            const IosNativeNavigationBarItem(
              id: 'mine',
              title: '我的',
              sfSymbol: 'person.crop.circle',
              accessibilityLabel: '我的评教',
              placementGroup: 'trailing-main',
            ),
            const IosNativeNavigationBarItem(
              id: 'web',
              title: '网页',
              sfSymbol: 'safari',
              accessibilityLabel: '打开 coursebench.org',
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'search') {
              _search.openFloating();
            } else if (id == 'mine') {
              unawaited(
                pushAdaptivePage<void>(context, builder: (_) => const CourseBenchUserPage()),
              );
            } else if (id == 'web') {
              unawaited(openCourseBenchWebPage(context, '/'));
            }
          },
        ),
        material: () => BlurredAppBar(
          title: const Text('CourseBench 评教'),
          actions: [
            TpFloatingSearchAction(
              controller: _search,
              tooltip: '搜索课程或教师',
            ),
            TpIconButton(
              tooltip: '我的评教',
              icon: TpIcons.profile,
              onPressed: () => unawaited(
                pushAdaptivePage<void>(context, builder: (_) => const CourseBenchUserPage()),
              ),
            ),
            PageRefreshButton(
              onRefresh: () => _loadSegmentData(_segment, forceRefresh: true),
              refreshing: _loadingCourses || _loadingRecent || _loadingTeachers,
            ),
            TpIconButton(
              tooltip: '在网页打开 CourseBench',
              icon: TpIcons.externalLink,
              onPressed: () => unawaited(openCourseBenchWebPage(context, '/')),
            ),
          ],
        ),
      ),
      body: service == null
          ? const Center(child: TpStateCard.error(title: 'CourseBench 服务不可用'))
          : LayoutBuilder(
              builder: (context, constraints) {
                final isSplit = constraints.maxWidth >= TpTokens.bentoBreakpoint;
                final master = _buildMasterColumn(
                  context,
                  service,
                  isSplit: isSplit,
                );

                if (!isSplit) {
                  return TpPageBody(maxWidth: 820, child: master);
                }

                return Row(
                  children: [
                    SizedBox(width: 390, child: master),
                    const TpDivider.vertical(width: 1),
                    Expanded(
                      child: _selectedSplitCourse == null
                          ? const Center(
                              child: TpStateCard.empty(
                                icon: TpIcons.courseBench,
                                title: '选择一门课程',
                                message: '在左侧课程列表或最新评教中点击课程，即可在此查看详细评分与同学评价',
                              ),
                            )
                          : CourseBenchCourseDetailView(
                              key: ValueKey(_selectedSplitCourse!.id),
                              courseId: _selectedSplitCourse!.id,
                              initialCourse: _selectedSplitCourse,
                              embedded: true,
                              onDataChanged: () => unawaited(
                                _loadSegmentData(_segment, forceRefresh: true),
                              ),
                            ),
                    ),
                  ],
                );
              },
            ),
    );
  }

  Widget _buildMasterColumn(
    BuildContext context,
    CourseBenchService service, {
    required bool isSplit,
  }) {
    final colors = context.tpColors;
    final searchHint = _segment == 0 ? '搜索课程名、课程代码或学院' : '搜索教师姓名或学院';
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            TpTokens.pageHorizontalPadding,
            TpTokens.space3,
            TpTokens.pageHorizontalPadding,
            TpTokens.space2,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AdaptiveSegmentedControl(
                value: _segment,
                segments: const ['课程', '最新评教', '教师'],
                onChanged: (idx) {
                  _search.enabled = idx == 0 || idx == 2;
                  _search.resetScroll();
                  setState(() => _segment = idx);
                  unawaited(_loadSegmentData(idx));
                },
              ),
              if (service.isOfflineFallback) ...[
                const SizedBox(height: TpTokens.space2),
                TpCard(
                  color: colors.surfaceSubtle,
                  padding: const EdgeInsets.symmetric(
                    horizontal: TpTokens.space3,
                    vertical: TpTokens.space2,
                  ),
                  child: Row(
                    children: [
                      Icon(TpIcons.wifiOff, size: TpTokens.iconS, color: colors.warningAmber),
                      const SizedBox(width: TpTokens.space2),
                      Expanded(
                        child: Text(
                          '网络不可用，当前显示离线缓存数据',
                          style: TpTypography.itemMeta(colors),
                        ),
                      ),
                      TpButton(
                        label: '重试',
                        variant: TpButtonVariant.text,
                        size: TpButtonSize.small,
                        onPressed: () =>
                            unawaited(_loadSegmentData(_segment, forceRefresh: true)),
                      ),
                    ],
                  ),
                ),
              ],
              if (_segment == 0 || _segment == 2) ...[
                const SizedBox(height: TpTokens.space2),
                if (_segment == 0)
                  Row(
                    children: [
                      Expanded(
                        child: AdaptiveSelect(
                          width: double.infinity,
                          value: _courseInstitute,
                          options: [
                            const AdaptiveSelectOption(value: _allInstitute, label: '全部学院'),
                            for (final inst
                                in _instituteOptionsFrom(service.courses.map((c) => c.institute)))
                              AdaptiveSelectOption(
                                value: inst,
                                label: CourseBenchInstitute.abbrOf(inst) == inst
                                    ? inst
                                    : '${CourseBenchInstitute.abbrOf(inst)} · $inst',
                              ),
                          ],
                          onChanged: (val) => setState(() => _courseInstitute = val),
                        ),
                      ),
                      const SizedBox(width: TpTokens.space2),
                      SizedBox(
                        width: 116,
                        child: AdaptiveSelect(
                          width: 116,
                          value: _courseSort,
                          options: const [
                            AdaptiveSelectOption(value: 'comments', label: '评价最多'),
                            AdaptiveSelectOption(value: 'score', label: '评分最高'),
                            AdaptiveSelectOption(value: 'code', label: '按代码'),
                          ],
                          onChanged: (val) => setState(() => _courseSort = val),
                        ),
                      ),
                    ],
                  )
                else
                  AdaptiveSelect(
                    width: double.infinity,
                    value: _teacherInstitute,
                    options: [
                      const AdaptiveSelectOption(value: _allInstitute, label: '全部学院'),
                      for (final inst
                          in _instituteOptionsFrom(service.teachers.map((t) => t.institute)))
                        AdaptiveSelectOption(value: inst, label: inst),
                    ],
                    onChanged: (val) => setState(() => _teacherInstitute = val),
                  ),
              ],
            ],
          ),
        ),
        Expanded(
          child: TpFloatingSearchHost(
            controller: _search,
            topOffset: 0.0,
            maxWidth: isSplit ? 390 : 820,
            hintText: searchHint,
            child: switch (_segment) {
              0 => _buildCoursesList(context, service, isSplit: isSplit),
              1 => _buildRecentList(context, service, isSplit: isSplit),
              _ => _buildTeachersList(context, service),
            },
          ),
        ),
      ],
    );
  }

  Widget _buildCoursesList(
    BuildContext context,
    CourseBenchService service, {
    required bool isSplit,
  }) {
    if (_loadingCourses && service.courses.isEmpty) {
      return TpSkeletonScope(
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(
            TpTokens.pageHorizontalPadding,
            TpTokens.space2 + TpFloatingSearchHost.floatingClearance,
            TpTokens.pageHorizontalPadding,
            TpTokens.space6,
          ),
          itemCount: 6,
          separatorBuilder: (_, __) => const SizedBox(height: TpTokens.space2),
          itemBuilder: (_, index) => _CourseCardSkeleton(index: index),
        ),
      );
    }
    if (_coursesError != null && service.courses.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          TpTokens.pageHorizontalPadding,
          TpTokens.space4 + TpFloatingSearchHost.floatingClearance,
          TpTokens.pageHorizontalPadding,
          TpTokens.pageHorizontalPadding,
        ),
        child: Center(
          child: TpStateCard.error(
            title: '加载课程列表失败',
            message: _coursesError,
            onPrimaryAction: () => unawaited(_loadCourses(forceRefresh: true)),
          ),
        ),
      );
    }

    final filtered = _filteredCourses(service);
    if (filtered.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: TpFloatingSearchHost.floatingClearance),
        child: Center(
          child: TpStateCard.empty(
            icon: TpIcons.search,
            title: '没有匹配的课程',
            message: '试试更换搜索关键词或学院筛选',
          ),
        ),
      );
    }

    return PageRefreshIndicator(
      onRefresh: () => _loadCourses(forceRefresh: true),
      child: ListView.separated(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(
          TpTokens.pageHorizontalPadding,
          TpTokens.space2 + TpFloatingSearchHost.floatingClearance,
          TpTokens.pageHorizontalPadding,
          TpTokens.space6,
        ),
        itemCount: filtered.length,
        separatorBuilder: (_, __) => const SizedBox(height: TpTokens.space2),
        itemBuilder: (context, index) {
          final course = filtered[index];
          final colors = context.tpColors;
          final isSelected = isSplit && _selectedSplitCourse?.id == course.id;
          return TpCard(
            color: isSelected ? colors.brandSoft : null,
            borderColor: isSelected ? colors.brand : null,
            padding: const EdgeInsets.all(TpTokens.space3),
            onTap: () => _openCourse(course, isSplitPane: isSplit),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: TpTokens.space1,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          CourseBenchInstituteBadge(institute: course.institute),
                          TpBadge(label: course.code, tone: TpBadgeTone.muted),
                        ],
                      ),
                      const SizedBox(height: TpTokens.space1 + 2),
                      Text(
                        course.name,
                        style: TpTypography.itemTitle(colors),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${course.credit == course.credit.roundToDouble() ? course.credit.round() : course.credit} 学分 · ${course.commentNum} 条评教',
                        style: TpTypography.itemMeta(colors),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: TpTokens.space2),
                CourseBenchRatingBadge(
                  score: course.averageScore,
                  commentNum: course.commentNum,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildRecentList(
    BuildContext context,
    CourseBenchService service, {
    required bool isSplit,
  }) {
    if (_loadingRecent && _recentComments.isEmpty) {
      return TpSkeletonScope(
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(
            TpTokens.pageHorizontalPadding,
            TpTokens.space1,
            TpTokens.pageHorizontalPadding,
            TpTokens.space6,
          ),
          itemCount: 3,
          separatorBuilder: (_, __) => const SizedBox(height: TpTokens.space3),
          itemBuilder: (_, index) => _RecentCommentCardSkeleton(index: index),
        ),
      );
    }
    if (_recentError != null && _recentComments.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(TpTokens.pageHorizontalPadding),
        child: Center(
          child: TpStateCard.error(
            title: '加载最新评教失败',
            message: _recentError,
            onPrimaryAction: () => unawaited(_loadRecent(reset: true)),
          ),
        ),
      );
    }
    if (_recentComments.isEmpty) {
      return const Center(child: TpStateCard.empty(title: '暂无最新评教'));
    }

    return PageRefreshIndicator(
      onRefresh: () => _loadRecent(reset: true),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(
          TpTokens.pageHorizontalPadding,
          TpTokens.space1,
          TpTokens.pageHorizontalPadding,
          TpTokens.space6,
        ),
        itemCount: _recentComments.length + (_recentHasMore ? 1 : 0),
        separatorBuilder: (_, __) => const SizedBox(height: TpTokens.space3),
        itemBuilder: (context, index) {
          if (index == _recentComments.length) {
            return Center(
              child: AdaptiveButton(
                onPressed: _loadingMoreRecent ? null : () => unawaited(_loadMoreRecent()),
                icon: TpIcons.expandMore,
                sfSymbol: 'chevron.down',
                label: '加载更多',
                loading: _loadingMoreRecent,
                width: 160,
              ),
            );
          }

          final c = _recentComments[index];
          return CourseBenchCommentCard(
            comment: c,
            viewerUserId: service.myUserId,
            showCourseHeader: true,
            onTapCourse: c.course == null
                ? null
                : () => _openCourseByBrief(c.course!, isSplitPane: isSplit),
            onTapUser: (!c.isAnonymous && c.user != null)
                ? () => unawaited(
                      pushAdaptivePage<void>(
                        context,
                        builder: (_) => CourseBenchUserPage(
                          userId: c.user!.id,
                          initialProfile: c.user,
                        ),
                      ),
                    )
                : null,
            onLike: () => unawaited(_toggleRecentLike(c, 1)),
            onDislike: () => unawaited(_toggleRecentLike(c, 2)),
            onReply: () => unawaited(
              showCourseBenchReplySheet(context, service: service, comment: c),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTeachersList(BuildContext context, CourseBenchService service) {
    if (_loadingTeachers && service.teachers.isEmpty) {
      return TpSkeletonScope(
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(
            TpTokens.pageHorizontalPadding,
            TpTokens.space2 + TpFloatingSearchHost.floatingClearance,
            TpTokens.pageHorizontalPadding,
            TpTokens.space6,
          ),
          itemCount: 6,
          separatorBuilder: (_, __) => const SizedBox(height: TpTokens.space2),
          itemBuilder: (_, index) => _TeacherCardSkeleton(index: index),
        ),
      );
    }
    if (_teachersError != null && service.teachers.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          TpTokens.pageHorizontalPadding,
          TpTokens.space4 + TpFloatingSearchHost.floatingClearance,
          TpTokens.pageHorizontalPadding,
          TpTokens.pageHorizontalPadding,
        ),
        child: Center(
          child: TpStateCard.error(
            title: '加载教师列表失败',
            message: _teachersError,
            onPrimaryAction: () => unawaited(_loadTeachers(forceRefresh: true)),
          ),
        ),
      );
    }

    final filtered = _filteredTeachers(service);
    if (filtered.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: TpFloatingSearchHost.floatingClearance),
        child: Center(
          child: TpStateCard.empty(
            icon: TpIcons.search,
            title: '没有匹配的教师',
            message: '试试更换姓名或学院条件',
          ),
        ),
      );
    }

    return PageRefreshIndicator(
      onRefresh: () => _loadTeachers(forceRefresh: true),
      child: ListView.separated(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(
          TpTokens.pageHorizontalPadding,
          TpTokens.space2 + TpFloatingSearchHost.floatingClearance,
          TpTokens.pageHorizontalPadding,
          TpTokens.space6,
        ),
        itemCount: filtered.length,
        separatorBuilder: (_, __) => const SizedBox(height: TpTokens.space2),
        itemBuilder: (context, index) {
          final teacher = filtered[index];
          final colors = context.tpColors;
          return TpCard(
            padding: const EdgeInsets.symmetric(
              horizontal: TpTokens.space3,
              vertical: TpTokens.space2 + 2,
            ),
            onTap: () => unawaited(
              pushAdaptivePage<void>(
                context,
                builder: (_) => CourseBenchTeacherPage(
                  teacherId: teacher.id,
                  initialTeacher: teacher,
                ),
              ),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: colors.brandSoft,
                  child: Text(
                    teacher.name.isNotEmpty ? teacher.name[0] : '师',
                    style: TpTypography.itemTitle(colors).copyWith(color: colors.brandInk),
                  ),
                ),
                const SizedBox(width: TpTokens.space3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(teacher.name, style: TpTypography.itemTitle(colors)),
                      if (teacher.institute.isNotEmpty || teacher.job.isNotEmpty)
                        Text(
                          [teacher.institute, teacher.job]
                              .where((s) => s.isNotEmpty)
                              .join(' · '),
                          style: TpTypography.itemMeta(colors),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                Icon(TpIcons.chevronRight, size: TpTokens.iconS, color: colors.textMuted),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _CourseCardSkeleton extends StatelessWidget {
  const _CourseCardSkeleton({required this.index});

  final int index;

  static const List<double> _titleFactors = [0.74, 0.58, 0.82, 0.64, 0.70, 0.60];
  static const List<double> _codeWidths = [60, 74, 64, 68, 56, 72];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final titleFactor = _titleFactors[index % _titleFactors.length];
    final codeWidth = _codeWidths[index % _codeWidths.length];

    return TpCard(
      padding: const EdgeInsets.all(TpTokens.space3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: TpTokens.space1,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const TpSkeleton.pill(width: 50, height: 20),
                    TpSkeleton.pill(width: codeWidth, height: 20),
                  ],
                ),
                const SizedBox(height: TpTokens.space1 + 2),
                TpSkeletonText(
                  style: TpTypography.itemTitle(colors),
                  widthFactor: titleFactor,
                ),
                const SizedBox(height: 2),
                TpSkeletonText(
                  style: TpTypography.itemMeta(colors),
                  widthFactor: 0.44,
                ),
              ],
            ),
          ),
          const SizedBox(width: TpTokens.space2),
          const TpSkeleton.pill(width: 82, height: 22),
        ],
      ),
    );
  }
}

class _RecentCommentCardSkeleton extends StatelessWidget {
  const _RecentCommentCardSkeleton({required this.index});

  final int index;

  static const List<double> _titleFactors = [0.62, 0.48, 0.70];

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
                        widthFactor: 0.74,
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
            lastLineWidthFactor: 0.66,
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

class _TeacherCardSkeleton extends StatelessWidget {
  const _TeacherCardSkeleton({required this.index});

  final int index;

  static const List<double> _nameFactors = [0.28, 0.36, 0.30, 0.40, 0.32, 0.34];
  static const List<double> _metaFactors = [0.62, 0.50, 0.68, 0.54, 0.58, 0.48];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final nameFactor = _nameFactors[index % _nameFactors.length];
    final metaFactor = _metaFactors[index % _metaFactors.length];

    return TpCard(
      padding: const EdgeInsets.symmetric(
        horizontal: TpTokens.space3,
        vertical: TpTokens.space2 + 2,
      ),
      child: Row(
        children: [
          const TpAvatarSkeleton(size: 36),
          const SizedBox(width: TpTokens.space3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TpSkeletonText(
                  style: TpTypography.itemTitle(colors),
                  widthFactor: nameFactor,
                ),
                TpSkeletonText(
                  style: TpTypography.itemMeta(colors),
                  widthFactor: metaFactor,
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
    );
  }
}
