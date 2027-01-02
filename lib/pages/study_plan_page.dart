import 'dart:async';

import 'package:flutter/material.dart';

import '../components/components.dart';
import '../models/study_plan.dart';
import '../services/campus/campus_errors.dart';
import '../services/campus/campus_file_share.dart';
import '../services/service_provider.dart';
import '../services/study_plan_service.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_segmented_control.dart';
import '../widgets/adaptive_switch.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/campus_prerequisite_view.dart';
import '../widgets/coursebench/coursebench_inline_card.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import '../widgets/page_refresh.dart';

class StudyPlanPage extends StatefulWidget {
  const StudyPlanPage({super.key, this.service});
  final StudyPlanService? service;

  @override
  State<StudyPlanPage> createState() => _StudyPlanPageState();
}

class _StudyPlanPageState extends State<StudyPlanPage> {
  late final TpFloatingSearchController _search = TpFloatingSearchController()
    ..addListener(_onSearchStateChanged);
  StudyPlanService? _service;
  var _full = false, _unfinished = false, _busy = false, _exporting = false;
  String _query = '';
  String? _error;
  int _request = 0, _accountRevision = 0;

  void _onSearchStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _search
      ..removeListener(_onSearchStateChanged)
      ..dispose();
    _service?.removeListener(_changed);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final service = widget.service ??
        context
            .dependOnInheritedWidgetOfExactType<ServiceProvider>()
            ?.studyPlanService;
    if (_service == service) return;
    _service?.removeListener(_changed);
    _service = service?..addListener(_changed);
    _accountRevision = service?.accountRevision ?? 0;
    if (_isReady(service)) {
      unawaited(_load());
    }
  }

  bool _isReady(StudyPlanService? service) {
    if (service == null) return false;
    final id = service.account();
    return id.user?.isNotEmpty == true && id.ids?.isNotEmpty == true;
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    if (_service != null && _service!.accountRevision != _accountRevision) {
      _accountRevision = _service!.accountRevision;
      if (_isReady(_service)) {
        unawaited(_load());
      } else {
        setState(() {
          _busy = false;
          _error = null;
        });
      }
    }
  }

  String _friendlyError(Object e) => switch (e) {
        CampusRequestException(:final message) => message,
        FormatException(:final message) => message,
        _ => '培养计划读取失败，请重试',
      };

  bool _isGraduateAccount() {
    final sp = context
        .getElementForInheritedWidgetOfExactType<ServiceProvider>()
        ?.widget as ServiceProvider?;
    final schedule = sp?.scheduleService;
    return schedule != null &&
        (schedule.hasGraduateIdentity || schedule.isGraduate);
  }

  Future<void> _load({bool refresh = false}) async {
    final service = _service;
    if (!_isReady(service) || _isGraduateAccount()) return;
    final revision = ++_request;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await service!.load(full: _full, refresh: refresh);
      if (_full && (refresh || service.cached(full: false) == null)) {
        try {
          await service.load(full: false, refresh: refresh);
        } catch (_) {
          // Summary card is supplemental when viewing the full plan.
        }
      }
    } catch (e) {
      if (mounted && revision == _request) {
        setState(() => _error = _friendlyError(e));
      }
    } finally {
      if (mounted && revision == _request) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    final service = _service;
    if (service == null) return;
    setState(() => _exporting = true);
    try {
      final bytes = await service.exportPdf();
      final result = await CampusFileShare.openOrShare(
        scope: 'study_plan',
        filename: 'study-plan.pdf',
        bytes: bytes,
        mimeType: 'application/pdf',
      );
      if (!mounted) return;
      final message = switch (result.status) {
        CampusFileOpenStatus.opened => '已打开培养计划 PDF',
        CampusFileOpenStatus.shared => '已打开或分享培养计划 PDF',
        CampusFileOpenStatus.downloaded => '已开始下载培养计划 PDF',
        CampusFileOpenStatus.savedOnly => '已保存到 ${result.path ?? '本地'}',
      };
      showAdaptiveFeedback(
        context: context,
        message: message,
        style: CampusFileOpenStatus.savedOnly == result.status ||
                result.succeeded
            ? AdaptiveFeedbackStyle.success
            : AdaptiveFeedbackStyle.info,
      );
    } catch (e) {
      if (mounted) {
        showAdaptiveFeedback(
          context: context,
          message: _friendlyError(e),
          style: AdaptiveFeedbackStyle.error,
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  static int _statusRank(PlanCourseStatus s) => switch (s) {
        PlanCourseStatus.passed => 4,
        PlanCourseStatus.studying => 3,
        PlanCourseStatus.failed => 2,
        PlanCourseStatus.pending => 1,
        PlanCourseStatus.unknown => 0,
      };

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final schedule = context
        .dependOnInheritedWidgetOfExactType<ServiceProvider>()
        ?.scheduleService;
    final isGraduate = schedule != null &&
        (schedule.hasGraduateIdentity || schedule.isGraduate);
    final ready = _isReady(_service);
    final plan = _service?.cached(full: _full);
    final summary = _service?.cached(full: false);
    final modules = summary?.categories
            .expand((c) => c.descendants)
            .where((c) => c.met != null)
            .toList() ??
        [];
    final statuses = <String, PlanCourseStatus>{};
    if (_full && summary != null) {
      for (final root in summary.categories) {
        for (final group in root.descendants) {
          for (final course in group.courses) {
            final key = _courseKey(course.code);
            final current = statuses[key];
            if (current == null ||
                _statusRank(course.status) > _statusRank(current)) {
              statuses[key] = course.status;
            }
          }
        }
      }
    }
    final tiles = [
      for (final (index, category)
          in (plan?.categories ?? const <PlanCategoryProgress>[]).indexed)
        if (_tile(context, category, statuses, path: '$index:${category.name}')
            case final tile?)
          tile,
    ];
    final showInitialSkeleton = _busy && plan == null && _error == null;
    final topInset = AdaptiveNavigationScaffold.contentTopInsetOf(context);

    return AdaptiveNavigationScaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar:
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: '培养计划',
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
            if (ready && !isGraduate)
              IosNativeNavigationBarItem(
                id: 'search',
                sfSymbol: 'magnifyingglass',
                accessibilityLabel: '搜索培养计划',
                hidden: !_search.showAppBarAction,
                placementGroup: 'trailing-main',
              ),
            IosNativeNavigationBarItem(
              id: 'refresh',
              sfSymbol: 'arrow.clockwise',
              accessibilityLabel: '刷新',
              enabled: !_busy && ready,
              placementGroup: 'trailing-main',
            ),
            IosNativeNavigationBarItem(
              id: 'export',
              sfSymbol: 'doc.text',
              accessibilityLabel: '导出 PDF',
              enabled: !_exporting && ready,
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            switch (id) {
              case 'back':
                unawaited(maybePopAdaptivePage<void>(context));
              case 'search':
                _search.openFloating();
              case 'refresh':
                unawaited(_load(refresh: true));
              case 'export':
                unawaited(_export());
            }
          },
        ),
        material: () => BlurredAppBar(
          title: const Text('培养计划'),
          actions: [
            if (ready && !isGraduate)
              TpFloatingSearchAction(
                controller: _search,
                tooltip: '搜索培养计划',
              ),
            PageRefreshButton(
              onRefresh: () => _load(refresh: true),
              enabled: ready,
              refreshing: _busy,
            ),
            if (!isDesktop())
              TpIconButton(
                tooltip: '刷新',
                icon: TpIcons.refresh,
                onPressed: _busy || !ready ? null : () => _load(refresh: true),
              ),
            if (_exporting)
              const TpTooltip(
                message: '导出 PDF',
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: Center(
                    child: TpCircularProgress(size: 18, strokeWidth: 2),
                  ),
                ),
              )
            else
              TpIconButton(
                tooltip: '导出 PDF',
                icon: TpIcons.document,
                onPressed: !ready ? null : _export,
              ),
          ],
        ),
      ),
      body: !ready
          ? const CampusPrerequisiteView(
              icon: TpIcons.studyPlan,
              title: '培养计划',
              fallbackText: '请登录并绑定 IDS 后查看培养计划',
            )
          : isGraduate
              ? const TpChromeSafeBody(
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.all(TpTokens.pageHorizontalPadding),
                      child: TpPageBody(
                        maxWidth: 520,
                        child: TpStateCard.empty(
                          icon: TpIcons.graduation,
                          title: '仅支持本科教务培养计划',
                          message:
                              '当前绑定为研究生账号，本科教务系统暂不支持查询研究生培养计划，请前往 eGate 研究生系统查看。',
                        ),
                      ),
                    ),
                  ),
                )
              : TpFloatingSearchHost(
                  controller: _search,
                  maxWidth: 880,
                  hintText: '搜索模块、课程名或代码',
                  onChanged: (v) =>
                      setState(() => _query = v.trim().toLowerCase()),
                  onClear: () => setState(() => _query = ''),
                  child: PageRefreshIndicator(
                    onRefresh: () => _load(refresh: true),
                    child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  TpTokens.pageHorizontalPadding,
                  topInset + TpTokens.space4,
                  TpTokens.pageHorizontalPadding,
                  AppShellMetrics.bottomContentPaddingOf(context),
                ),
                children: [
                  TpPageBody(
                    maxWidth: 880,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (summary != null &&
                            (summary.categories.isNotEmpty ||
                                summary.requiredCredits != null)) ...[
                          TpCard(
                            padding: const EdgeInsets.all(TpTokens.space4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (summary.requiredCredits != null ||
                                    summary.completed != null)
                                  Text(
                                    '已完成 ${_n(summary.completed)} / ${_n(summary.requiredCredits)} 学分',
                                    style: TpTypography.cardTitle(colors),
                                  )
                                else if (modules.isNotEmpty)
                                  Text(
                                    '达标模块 ${modules.where((m) => m.met == true).length} / ${modules.length}',
                                    style: TpTypography.cardTitle(colors),
                                  ),
                                if (summary.completionPercent case final percent?) ...[
                                  const SizedBox(height: TpTokens.space2),
                                  Semantics(
                                    label: '学分完成度',
                                    child: TpProgressBar(
                                      progress: (percent / 100).clamp(0, 1),
                                      height: TpTokens.progressBarHeight,
                                    ),
                                  ),
                                ],
                                if (modules.isNotEmpty &&
                                    (summary.requiredCredits != null ||
                                        summary.completed != null)) ...[
                                  const SizedBox(height: TpTokens.space2),
                                  Text(
                                    '达标模块 ${modules.where((m) => m.met == true).length} / ${modules.length}',
                                    style: TpTypography.itemMeta(colors),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: TpTokens.space3),
                        ] else if (showInitialSkeleton && summary == null) ...[
                          const ExcludeSemantics(
                            child: _StudyPlanSummarySkeleton(),
                          ),
                          const SizedBox(height: TpTokens.space3),
                        ],
                        AdaptiveSegmentedControl(
                          value: _full ? 1 : 0,
                          segments: const ['完成进度', '完整方案'],
                          onChanged: (idx) {
                            setState(() => _full = idx == 1);
                            unawaited(_load());
                          },
                        ),
                        const SizedBox(height: TpTokens.space3),
                        TpFloatingSearchInline(
                          controller: _search,
                          hintText: '搜索模块、课程名或代码',
                          onChanged: (v) =>
                              setState(() => _query = v.trim().toLowerCase()),
                          onClear: () => setState(() => _query = ''),
                        ),
                        AdaptiveSwitchRow(
                          title: '仅看未完成',
                          value: _unfinished,
                          onChanged: (v) => setState(() => _unfinished = v),
                        ),
                        if (_busy && !showInitialSkeleton) ...[
                          const TpProgressBar(),
                          const SizedBox(height: TpTokens.space2),
                        ],
                        if (_error != null) ...[
                          TpStateCard.error(
                            title: '培养计划读取失败',
                            message: _error,
                            compact: true,
                            onPrimaryAction: () => _load(refresh: true),
                          ),
                          const SizedBox(height: TpTokens.space3),
                        ],
                        TpSkeletonTransition(
                          loading: showInitialSkeleton,
                          semanticLabel: '正在加载培养计划',
                          skeleton: const _StudyPlanModulesSkeleton(),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (plan != null && tiles.isEmpty)
                                TpStateCard.empty(
                                  icon: TpIcons.studyPlan,
                                  title: plan.categories.isEmpty
                                      ? '当前账号暂无培养计划'
                                      : '没有符合条件的课程或模块',
                                  compact: true,
                                ),
                              for (final tile in tiles)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: TpTokens.space2,
                                  ),
                                  child: TpCard(child: tile),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
    );
  }

  String _courseKey(String code) => code.trim().toUpperCase();

  String? _groupSubtitle(PlanCategoryProgress group) {
    if (group.requiredCredits != null && group.completed != null) {
      return '完成 ${_n(group.completed)} / ${_n(group.requiredCredits)} 学分${group.actual == null ? '' : ' · 实修 ${_n(group.actual)}'}';
    }
    if (group.requiredCredits != null) {
      return '要求 ${_n(group.requiredCredits)} 学分';
    }
    if (group.completed != null) {
      return '已完成 ${_n(group.completed)} 学分${group.actual == null ? '' : ' · 实修 ${_n(group.actual)}'}';
    }
    return null;
  }

  Widget? _tile(
    BuildContext context,
    PlanCategoryProgress group,
    Map<String, PlanCourseStatus> statuses, {
    required String path,
    bool parentMatches = false,
  }) {
    PlanCourseStatus status(PlanCourseItem course) =>
        statuses[_courseKey(course.code)] ?? course.status;
    final matches = parentMatches || group.name.toLowerCase().contains(_query);
    final children = [
      for (final (index, child) in group.children.indexed)
        if (_tile(
              context,
              child,
              statuses,
              path: '$path/$index:${child.name}',
              parentMatches: matches,
            )
            case final tile?)
          tile,
    ];
    final courses = group.courses
        .where(
          (c) =>
              (!_unfinished || status(c) != PlanCourseStatus.passed) &&
              (matches ||
                  '${c.name} ${c.code}'.toLowerCase().contains(_query)),
        )
        .toList();
    if (children.isEmpty &&
        courses.isEmpty &&
        (!matches ||
            (_unfinished &&
                group.met != false &&
                (group.met == true ||
                    group.courses.isNotEmpty ||
                    group.children.isNotEmpty)))) {
      return null;
    }
    final colors = context.tpColors;
    final subtitleText = _groupSubtitle(group);
    final Widget? metBadge = group.met == null
        ? null
        : TpBadge(
            label: group.met! ? '已达标' : '未达标',
            tone: group.met! ? TpBadgeTone.success : TpBadgeTone.warning,
          );
    if (children.isEmpty && courses.isEmpty) {
      return TpCell(
        title: group.name,
        titleMaxLines: null,
        subtitle: subtitleText,
        trailing: metBadge,
      );
    }
    final nestedBorder = BoxDecoration(
      border: Border(left: BorderSide(color: colors.divider, width: 1.5)),
    );
    return TpExpansionTile(
      key: PageStorageKey((_full, path, _query)),
      initiallyExpanded: _query.isNotEmpty,
      title: group.name,
      titleMaxLines: null,
      subtitle: subtitleText,
      trailing: metBadge,
      childrenPadding: EdgeInsets.only(
        left: group.depth < 3 ? TpTokens.space3 : TpTokens.space2,
      ),
      children: [
        for (final child in children)
          DecoratedBox(decoration: nestedBorder, child: child),
        for (var i = 0; i < courses.length; i++)
          DecoratedBox(
            decoration: nestedBorder,
            child: TpCell(
              title: courses[i].name,
              titleMaxLines: 2,
              subtitle: [
                courses[i].code,
                if (courses[i].credits != null) '${_n(courses[i].credits)} 学分',
                if (courses[i].term.isNotEmpty) courses[i].term,
                if (courses[i].requiredCourse != null)
                  courses[i].requiredCourse! ? '必修' : '选修',
                if (courses[i].department.isNotEmpty) courses[i].department,
              ].join(' · '),
              showDivider: i < courses.length - 1,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CourseBenchInlineBadge(
                    courseCode: courses[i].code,
                    courseName: courses[i].name,
                  ),
                  if (status(courses[i]) != PlanCourseStatus.unknown) ...[
                    const SizedBox(width: TpTokens.space1),
                    TpBadge(
                      label: status(courses[i]).label,
                      tone: switch (status(courses[i])) {
                        PlanCourseStatus.passed => TpBadgeTone.success,
                        PlanCourseStatus.studying => TpBadgeTone.info,
                        PlanCourseStatus.failed => TpBadgeTone.danger,
                        PlanCourseStatus.pending => TpBadgeTone.warning,
                        PlanCourseStatus.unknown => TpBadgeTone.muted,
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  String _n(double? n) => n == null
      ? '—'
      : n == n.roundToDouble()
          ? n.round().toString()
          : n.toString();
}

class _StudyPlanSummarySkeleton extends StatelessWidget {
  const _StudyPlanSummarySkeleton();

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpEnsureSkeletonScope(
      child: TpCard(
        padding: const EdgeInsets.all(TpTokens.space4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TpSkeletonText(
              style: TpTypography.cardTitle(colors),
              widthFactor: 0.56,
            ),
            const SizedBox(height: TpTokens.space2),
            const TpSkeleton(
              width: double.infinity,
              height: TpTokens.progressBarHeight,
              borderRadius: TpTokens.radiusBar,
            ),
            const SizedBox(height: TpTokens.space2),
            TpSkeletonText(
              style: TpTypography.itemMeta(colors),
              widthFactor: 0.36,
            ),
          ],
        ),
      ),
    );
  }
}

class _StudyPlanModulesSkeleton extends StatelessWidget {
  const _StudyPlanModulesSkeleton();

  static const _titleFactors = <double>[0.48, 0.58, 0.42, 0.54];
  static const _subtitleFactors = <double>[0.66, 0.72, 0.60, 0.68];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpSkeletonScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < _titleFactors.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: TpTokens.space2),
              child: TpCard(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: TpTokens.space4,
                    vertical: TpTokens.space3,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TpSkeletonText(
                              style: TpTypography.itemTitle(colors),
                              widthFactor: _titleFactors[i],
                            ),
                            TpSkeletonText(
                              style: TpTypography.itemMeta(colors),
                              widthFactor: _subtitleFactors[i],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: TpTokens.space2),
                      const TpSkeleton(
                        width: TpTokens.iconM,
                        height: TpTokens.iconM,
                        borderRadius: TpTokens.radiusXs,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
