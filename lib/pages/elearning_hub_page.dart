import 'dart:async';

import 'package:flutter/material.dart';

import '../components/components.dart';
import '../models/elearning_models.dart';
import '../services/campus/campus_errors.dart';
import '../services/campus/campus_session.dart';
import '../services/elearning_service.dart';
import '../services/service_provider.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_segmented_control.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/campus_prerequisite_view.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import 'elearning_course_detail_page.dart';

class ElearningHubPage extends StatelessWidget {
  const ElearningHubPage({super.key, this.initialAnnouncement, this.owner});

  final BlackboardAnnouncement? initialAnnouncement;
  final CampusIdentity? owner;

  @override
  Widget build(BuildContext context) => BlackboardSessionView(
        owner: owner,
        builder: (context, service) => _Hub(
          key: ValueKey((service, service.client.session.identity())),
          service: service,
          initialAnnouncement: initialAnnouncement,
        ),
      );
}

class _Hub extends StatefulWidget {
  const _Hub({
    super.key,
    required this.service,
    required this.initialAnnouncement,
  });
  final ElearningService service;
  final BlackboardAnnouncement? initialAnnouncement;

  @override
  State<_Hub> createState() => _HubState();
}

class _HubState extends State<_Hub> with SingleTickerProviderStateMixin {
  late int _tabIndex = widget.initialAnnouncement == null ? 0 : 1;
  late final TpFloatingSearchController _search = TpFloatingSearchController(
    enabled: _tabIndex == 0,
  )..addListener(_onSearchStateChanged);
  late final TabController _tabs = TabController(
    initialIndex: _tabIndex,
    length: 2,
    vsync: this,
  )..addListener(_onTabChanged);
  final GlobalKey<BlackboardListState<BlackboardCourse>> _coursesKey =
      GlobalKey();
  final GlobalKey<BlackboardListState<BlackboardAnnouncement>>
      _announcementsKey = GlobalKey();
  String query = '';

  void _onSearchStateChanged() {
    if (mounted) setState(() {});
  }

  void _onTabChanged() {
    if (!mounted || _tabIndex == _tabs.index) return;
    _search.enabled = _tabs.index == 0;
    _search.resetScroll();
    setState(() => _tabIndex = _tabs.index);
  }

  void _refreshActiveTab() {
    if (_tabs.index == 0) {
      _coursesKey.currentState?.triggerRefresh();
    } else {
      _announcementsKey.currentState?.triggerRefresh();
    }
  }

  @override
  void dispose() {
    _tabs
      ..removeListener(_onTabChanged)
      ..dispose();
    _search
      ..removeListener(_onSearchStateChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return AdaptiveNavigationScaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar:
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      insetBodyTop: true,
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: 'Blackboard 课程',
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
              accessibilityLabel: '搜索课程',
              hidden: !_search.showAppBarAction,
              placementGroup: 'trailing-main',
            ),
            const IosNativeNavigationBarItem(
              id: 'refresh',
              sfSymbol: 'arrow.clockwise',
              accessibilityLabel: '刷新',
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'search') {
              _search.openFloating();
            } else if (id == 'refresh') {
              _refreshActiveTab();
            }
          },
        ),
        material: () => BlurredAppBar(
          title: const Text('Blackboard 课程'),
          actions: [
            TpFloatingSearchAction(
              controller: _search,
              tooltip: '搜索课程',
            ),
            TpIconButton(
              tooltip: '刷新',
              icon: TpIcons.refresh,
              onPressed: _refreshActiveTab,
            ),
          ],
        ),
      ),
      body: TpFloatingSearchHost(
        controller: _search,
        maxWidth: 880,
        hintText: '搜索课程名称或代码',
        onChanged: (value) =>
            setState(() => query = value.trim().toLowerCase()),
        onClear: () => setState(() => query = ''),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                TpTokens.pageHorizontalPadding,
                TpTokens.space3,
                TpTokens.pageHorizontalPadding,
                TpTokens.space2,
              ),
              child: TpPageBody(
                maxWidth: 880,
                child: AdaptiveSegmentedControl(
                  value: _tabIndex,
                  segments: const ['我的课程', '公告'],
                  onChanged: _tabs.animateTo,
                ),
              ),
            ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  BlackboardList<BlackboardCourse>(
                    key: _coursesKey,
                    load: () => widget.service.courses(),
                    refresh: () => widget.service.courses(refresh: true),
                    cached: widget.service.cachedCourses,
                    empty: '暂无课程',
                    skeleton: const _BlackboardCoursesSkeleton(),
                    header: [
                      TpFloatingSearchInline(
                        controller: _search,
                        hintText: '搜索课程名称或代码',
                        onChanged: (value) =>
                            setState(() => query = value.trim().toLowerCase()),
                        onClear: () => setState(() => query = ''),
                      ),
                      const SizedBox(height: TpTokens.space2),
                    ],
                    buildRows: (context, items) {
                          final terms = <String, List<BlackboardCourse>>{};
                          for (final course in items.where(
                            (c) => '${c.name} ${c.code}'
                                .toLowerCase()
                                .contains(query),
                          )) {
                            (terms[course.term.isEmpty ? '其他学期' : course.term] ??=
                                    [])
                                .add(course);
                          }
                          final termEntries = terms.entries.toList();
                          final orderedTerms = [
                            for (var i = 0; i < termEntries.length; i++)
                              (index: i, entry: termEntries[i]),
                          ]..sort((a, b) {
                              final byTerm = compareBlackboardTermNames(
                                a.entry.key,
                                b.entry.key,
                              );
                              return byTerm != 0
                                  ? byTerm
                                  : a.index.compareTo(b.index);
                            });
                          return [
                            if (orderedTerms.isEmpty)
                              const TpStateCard.empty(
                                icon: TpIcons.search,
                                title: '没有匹配的课程',
                                compact: true,
                              ),
                            for (final item in orderedTerms) ...[
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: TpTokens.space3,
                                  bottom: TpTokens.space2,
                                ),
                                child: Text(
                                  item.entry.key,
                                  style: TpTypography.cardTitle(colors),
                                ),
                              ),
                              TpCard(
                                child: Column(
                                  children: [
                                    for (var i = 0;
                                        i < item.entry.value.length;
                                        i++)
                                      TpCell(
                                        title: item.entry.value[i].name,
                                        subtitle: item.entry.value[i].code,
                                        showChevron: true,
                                        showDivider:
                                            i < item.entry.value.length - 1,
                                        onTap: () => openBlackboardCourse(
                                          context,
                                          widget.service,
                                          item.entry.value[i],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ];
                        },
                      ),
                  BlackboardList<BlackboardAnnouncement>(
                    key: _announcementsKey,
                    load: () => widget.service.announcements(),
                    cached: widget.initialAnnouncement == null
                        ? widget.service.cachedAnnouncements
                        : const [],
                    empty: '暂无公告',
                    skeleton: const BlackboardAnnouncementSkeleton(),
                    buildRows: (context, items) {
                      final selected = widget.initialAnnouncement;
                      final expanded = selected == null
                          ? null
                          : items.where((notice) {
                              return notice.title == selected.title &&
                                  notice.text.startsWith(selected.text);
                            }).firstOrNull;
                      return announcementRows(
                        context,
                        items,
                        expanded: expanded,
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

List<Widget> announcementRows(
  BuildContext context,
  List<BlackboardAnnouncement> items, {
  BlackboardAnnouncement? expanded,
}) =>
    [
      for (final notice in items)
        Padding(
          key: expanded == null ? null : ObjectKey(notice),
          padding: const EdgeInsets.only(bottom: TpTokens.space2),
          child: TpCard(
            child: TpExpansionTile(
              title: notice.title,
              initiallyExpanded: identical(notice, expanded),
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: SelectableText(notice.text),
                  ),
                ),
              ],
            ),
          ),
        ),
    ];

Future<void> openBlackboardCourse(
  BuildContext context,
  ElearningService service,
  BlackboardCourse course,
) =>
    pushAdaptivePage<void>(
      context,
      builder: (_) => ElearningCourseDetailPage(
        course: course,
        owner: service.client.session.identity(),
      ),
    );

class BlackboardSessionView extends StatelessWidget {
  const BlackboardSessionView({super.key, this.owner, required this.builder});
  final CampusIdentity? owner;
  final Widget Function(BuildContext, ElearningService) builder;

  @override
  Widget build(BuildContext context) {
    final provider = ServiceProvider.of(context);
    return ListenableBuilder(
      listenable:
          Listenable.merge([provider.authService, provider.thirdPartyAuthService]),
      builder: (context, _) {
        final service = provider.campusClients?.blackboard;
        final current = service?.client.session.identity();
        if (service == null ||
            current?.ids == null ||
            current?.user == null ||
            (owner != null && owner != current)) {
          return AdaptiveNavigationScaffold(
            backgroundColor: context.tpColors.canvas,
            extendBodyBehindAppBar:
                AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
            insetBodyTop: true,
            appBar: AdaptiveNavigationScaffold.adaptiveBar(
              ios: () => IosNativeNavigationBar(
                title: 'Blackboard 课程',
                leadingItems: const [
                  IosNativeNavigationBarItem(
                    id: 'back',
                    title: '返回',
                    sfSymbol: 'chevron.left',
                    accessibilityLabel: '返回',
                    placementGroup: 'leading-main',
                  ),
                ],
                onItemPressed: (_) =>
                    unawaited(maybePopAdaptivePage<void>(context)),
              ),
              material: () =>
                  const BlurredAppBar(title: Text('Blackboard 课程')),
            ),
            body: CampusPrerequisiteView(
              icon: TpIcons.graduation,
              title: 'Blackboard 课程',
              fallbackText: '请使用已绑定 IDS 的原账号打开课程',
              message: owner != null
                  ? '当前登录或绑定的 IDS 账号与打开课程时不一致，请切换回原账号或重新打开课程。'
                  : 'Blackboard 课程复用已绑定的校园 IDS 登录态。',
            ),
          );
        }
        return builder(context, service);
      },
    );
  }
}

class BlackboardList<T> extends StatefulWidget {
  const BlackboardList({
    super.key,
    required this.load,
    this.refresh,
    required this.empty,
    required this.buildRows,
    this.cached = const [],
    this.header = const [],
    this.skeleton,
    this.errorBuilder,
  });

  final Future<List<T>> Function() load;
  final Future<List<T>> Function()? refresh;
  final List<T> cached;
  final String empty;
  final List<Widget> Function(BuildContext, List<T>) buildRows;
  final List<Widget> header;
  final Widget? skeleton;
  final Widget? Function(
    BuildContext context,
    Object? error,
    VoidCallback retry,
  )? errorBuilder;

  @override
  State<BlackboardList<T>> createState() => BlackboardListState<T>();
}

class BlackboardListState<T> extends State<BlackboardList<T>> {
  late Future<List<T>> response = widget.load();
  int _refreshRevision = 0;

  int get refreshRevision => _refreshRevision;

  Future<List<T>> _reload() {
    _refreshRevision++;
    return (widget.refresh ?? widget.load)();
  }

  void triggerRefresh() {
    if (!mounted) return;
    setState(() => response = _reload());
  }

  String _errorMessage(Object? error) => switch (error) {
        CampusRequestException(:final message) => message,
        _ => '读取失败，请重试',
      };

  @override
  Widget build(BuildContext context) => FutureBuilder<List<T>>(
        future: response,
        builder: (context, snapshot) {
          final items = snapshot.data ?? widget.cached;
          final loading = snapshot.connectionState != ConnectionState.done;
          final showInitialSkeleton = loading && items.isEmpty;
          return RefreshIndicator.adaptive(
            onRefresh: () async {
              setState(() => response = _reload());
              try {
                await response;
              } catch (_) {/* The list displays the retry action. */}
            },
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                TpTokens.pageHorizontalPadding,
                TpTokens.space3,
                TpTokens.pageHorizontalPadding,
                AppShellMetrics.bottomContentPaddingOf(context),
              ),
              children: [
                TpPageBody(
                  maxWidth: 880,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (loading && !showInitialSkeleton) ...[
                        const TpProgressBar(),
                        const SizedBox(height: TpTokens.space2),
                      ],
                      if (snapshot.hasError) ...[
                        widget.errorBuilder?.call(
                              context,
                              snapshot.error,
                              triggerRefresh,
                            ) ??
                            TpStateCard.error(
                              title: items.isEmpty
                                  ? _errorMessage(snapshot.error)
                                  : '${_errorMessage(snapshot.error)}（显示上次保存的内容）',
                              compact: true,
                              onPrimaryAction: triggerRefresh,
                            ),
                        const SizedBox(height: TpTokens.space3),
                      ],
                      ...widget.header,
                      TpSkeletonTransition(
                        loading: showInitialSkeleton,
                        semanticLabel: '正在加载内容',
                        skeleton: widget.skeleton ??
                            const _DefaultBlackboardListSkeleton(),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!loading &&
                                !snapshot.hasError &&
                                items.isEmpty &&
                                widget.header.isEmpty)
                              TpStateCard.empty(
                                icon: TpIcons.graduation,
                                title: widget.empty,
                                compact: true,
                              ),
                            if (items.isNotEmpty)
                              ...widget.buildRows(context, items),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      );
}

class BlackboardTimetableLink extends StatelessWidget {
  const BlackboardTimetableLink(this.courseName, {super.key});
  final String courseName;

  @override
  Widget build(BuildContext context) {
    final provider =
        context.dependOnInheritedWidgetOfExactType<ServiceProvider>();
    final service = provider?.campusClients?.blackboard;
    if (service == null || provider == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable:
          Listenable.merge([provider.authService, provider.thirdPartyAuthService]),
      builder: (context, _) {
        final user = service.client.session.identity();
        if (user.user == null || user.ids == null) {
          return const SizedBox.shrink();
        }
        return _CourseMatch(
          key: ValueKey((service, user)),
          service: service,
          name: courseName,
        );
      },
    );
  }
}

class _CourseMatch extends StatefulWidget {
  const _CourseMatch({super.key, required this.service, required this.name});
  final ElearningService service;
  final String name;

  @override
  State<_CourseMatch> createState() => _CourseMatchState();
}

class _CourseMatchState extends State<_CourseMatch> {
  late final load = widget.service.courses();

  @override
  Widget build(BuildContext context) => FutureBuilder<List<BlackboardCourse>>(
        future: load,
        builder: (context, data) {
          final course = matchBlackboardCourse(
            widget.name,
            data.data ?? widget.service.cachedCourses,
          );
          return course == null
              ? const SizedBox.shrink()
              : TpButton(
                  variant: TpButtonVariant.text,
                  size: TpButtonSize.small,
                  icon: TpIcons.graduation,
                  onPressed: () =>
                      openBlackboardCourse(context, widget.service, course),
                  label: '打开 Blackboard 课件与公告',
                );
        },
      );
}

class _BlackboardCoursesSkeleton extends StatelessWidget {
  const _BlackboardCoursesSkeleton();

  static const _titleFactors = <double>[0.62, 0.50, 0.72, 0.56];
  static const _codeFactors = <double>[0.34, 0.28, 0.38, 0.32];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpSkeletonScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(
              top: TpTokens.space3,
              bottom: TpTokens.space2,
            ),
            child: TpSkeletonText(
              style: TpTypography.cardTitle(colors),
              width: 120,
            ),
          ),
          TpCard(
            child: Column(
              children: [
                for (var i = 0; i < _titleFactors.length; i++)
                  TpCellSkeleton(
                    hasLeading: false,
                    hasSubtitle: true,
                    showChevron: true,
                    showDivider: i < _titleFactors.length - 1,
                    titleWidthFactor: _titleFactors[i],
                    subtitleWidthFactor: _codeFactors[i],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 1:1 skeleton matching [announcementRows]'s stacked [TpCard] +
/// single-line [TpExpansionTile] rows.
class BlackboardAnnouncementSkeleton extends StatelessWidget {
  const BlackboardAnnouncementSkeleton({super.key});

  static const _titleFactors = <double>[0.68, 0.52, 0.74, 0.60];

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
                        child: TpSkeletonText(
                          style: TpTypography.itemTitle(colors),
                          widthFactor: _titleFactors[i],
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

class _DefaultBlackboardListSkeleton extends StatelessWidget {
  const _DefaultBlackboardListSkeleton();

  static const _titleFactors = <double>[0.60, 0.48, 0.68, 0.54];
  static const _subtitleFactors = <double>[0.72, 0.62, 0.78, 0.66];

  @override
  Widget build(BuildContext context) {
    return TpSkeletonScope(
      child: TpCard(
        child: Column(
          children: [
            for (var i = 0; i < _titleFactors.length; i++)
              TpCellSkeleton(
                hasLeading: false,
                hasSubtitle: true,
                showDivider: i < _titleFactors.length - 1,
                titleWidthFactor: _titleFactors[i],
                subtitleWidthFactor: _subtitleFactors[i],
              ),
          ],
        ),
      ),
    );
  }
}
