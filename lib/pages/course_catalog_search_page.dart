import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../components/components.dart';
import '../models/catalog_course.dart';
import '../services/campus/campus_errors.dart';
import '../services/course_catalog_service.dart';
import '../services/service_provider.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_progress_indicator.dart';
import '../widgets/adaptive_select.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/campus_prerequisite_view.dart';
import '../widgets/coursebench/coursebench_inline_card.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';

class CourseCatalogSearchPage extends StatefulWidget {
  const CourseCatalogSearchPage({super.key, this.service, this.initialKeyword});

  final CourseCatalogService? service;
  final String? initialKeyword;

  @override
  State<CourseCatalogSearchPage> createState() => _CourseCatalogSearchPageState();
}

class _CourseCatalogSearchPageState extends State<CourseCatalogSearchPage> {
  ({CourseCatalogService service, int generation})? _initialCatalog;

  @override
  Widget build(BuildContext context) {
    final catalog = widget.service ??
        context
            .dependOnInheritedWidgetOfExactType<ServiceProvider>()
            ?.courseCatalog;
    if (catalog == null) {
      return AdaptiveNavigationScaffold(
        backgroundColor: context.tpColors.canvas,
        extendBodyBehindAppBar:
            AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
        insetBodyTop: true,
        appBar: AdaptiveNavigationScaffold.adaptiveBar(
          ios: () => IosNativeNavigationBar(
            title: '本科课程目录',
            leadingItems: const [
              IosNativeNavigationBarItem(
                id: 'back',
                title: '返回',
                sfSymbol: 'chevron.left',
                accessibilityLabel: '返回',
                placementGroup: 'leading-main',
              ),
            ],
            onItemPressed: (_) => unawaited(maybePopAdaptivePage<void>(context)),
          ),
          material: () => const BlurredAppBar(title: Text('本科课程目录')),
        ),
        body: const CampusPrerequisiteView(
          icon: TpIcons.course,
          title: '本科课程目录',
          fallbackText: '请登录并绑定学校账号',
        ),
      );
    }
    _initialCatalog ??= (service: catalog, generation: catalog.generation);
    return ListenableBuilder(
      listenable: catalog,
      builder: (context, _) => _Search(
        key: ValueKey((catalog, catalog.generation)),
        catalog: catalog,
        initialKeyword:
            _initialCatalog == (service: catalog, generation: catalog.generation)
                ? widget.initialKeyword
                : null,
      ),
    );
  }
}

class _Search extends StatefulWidget {
  const _Search({super.key, required this.catalog, this.initialKeyword});
  final CourseCatalogService catalog;
  final String? initialKeyword;

  @override
  State<_Search> createState() => _SearchState();
}

class _SearchState extends State<_Search> {
  static const _textFilterLabels = {
    'course.credits': '学分',
    'course.period': '总学时',
    'course.weekHour': '周学时',
    'course.weeks': '周数',
    'syllabus.subjectTeacher.name': '教师',
  };
  static const _numericFilterKeys = {
    'course.credits',
    'course.period',
    'course.weekHour',
    'course.weeks',
  };

  late final keyword = TextEditingController(text: widget.initialKeyword);
  late final TpFloatingSearchController _search = TpFloatingSearchController(
    textController: keyword,
  )..addListener(_onSearchStateChanged);
  late final Map<String, TextEditingController> _filterControllers = {
    for (final key in _textFilterLabels.keys) key: TextEditingController(),
  };

  void _onSearchStateChanged() {
    if (mounted) setState(() {});
  }
  final filters = <String, String>{};
  final courses = <CatalogCourse>[];
  Map<String, Map<String, String>> options = {};
  Timer? debounce;
  int revision = 0, page = 0;
  bool busy = false, more = false;
  String? error, filterError;

  @override
  void initState() {
    super.initState();
    if (widget.catalog.owner == null) return;
    unawaited(loadOptions());
    if (keyword.text.trim().isNotEmpty) unawaited(search());
  }

  Future<void> loadOptions() async {
    try {
      final values = await widget.catalog.options();
      if (mounted) {
        setState(() {
          options = values;
          filterError = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => filterError =
              e is CampusRequestException ? e.message : '筛选项加载失败',
        );
      }
    }
  }

  bool get _hasAnyCriteria =>
      keyword.text.trim().isNotEmpty ||
      filters.values.any((v) => v.trim().isNotEmpty);

  void queueSearch({bool clearResults = true}) {
    debounce?.cancel();
    revision++;
    setState(() {
      page = 0;
      more = false;
      busy = false;
      if (clearResults) courses.clear();
      error = null;
    });
    if (!_hasAnyCriteria) return;
    debounce = Timer(const Duration(milliseconds: 450), () => search());
  }

  void resetFilters() {
    filters.clear();
    for (final controller in _filterControllers.values) {
      controller.clear();
    }
    queueSearch(clearResults: !_hasAnyCriteria);
  }

  String _courseKey(CatalogCourse c) =>
      '${c.code}\u0000${c.name}\u0000${c.teacher}\u0000${c.department}';

  Future<void> search({bool append = false}) async {
    debounce?.cancel();
    final rev = ++revision;
    final next = append ? page + 1 : 1;
    final text = keyword.text.trim();
    final isCode =
        RegExp(r'^[a-zA-Z]+[- ]?\d', caseSensitive: false).hasMatch(text);
    setState(() {
      busy = true;
      error = null;
      if (!append) {
        courses.clear();
        page = 0;
        more = false;
      }
    });
    try {
      final rows = await widget.catalog.search(
        {
          ...filters,
          if (text.isNotEmpty) (isCode ? 'course.code' : 'course.name'): text,
        },
        next,
      );
      if (!mounted || rev != revision) return;
      setState(() {
        if (append) {
          final seen = courses.map(_courseKey).toSet();
          final fresh = rows.where((c) => seen.add(_courseKey(c))).toList();
          courses.addAll(fresh);
          page = next;
          more = fresh.isNotEmpty &&
              rows.length == CourseCatalogService.pageSize;
        } else {
          courses.addAll(rows);
          page = next;
          more = rows.length == CourseCatalogService.pageSize;
        }
      });
    } catch (e) {
      if (mounted && rev == revision) {
        setState(
          () => error = e is CampusRequestException ? e.message : '课程检索失败',
        );
      }
    } finally {
      if (mounted && rev == revision) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    debounce?.cancel();
    _search
      ..removeListener(_onSearchStateChanged)
      ..dispose();
    keyword.dispose();
    for (final controller in _filterControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _copyCourseCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) {
      showAdaptiveFeedback(
        context: context,
        message: '已复制课程代码 $code',
        style: AdaptiveFeedbackStyle.success,
      );
    }
  }

  void detail(CatalogCourse c) => AdaptiveNavigationScaffold.showSheet<void>(
        context: context,
        expandable: true,
        scrollBuilder: (sheetContext, scrollController, padding) {
          final colors = sheetContext.tpColors;
          return SingleChildScrollView(
            controller: scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: padding,
            child: TpPageBody(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      c.name,
                      style:
                          TpTypography.cardTitle(colors).copyWith(fontSize: 17),
                    ),
                    if (c.code.isNotEmpty) ...[
                      const SizedBox(height: TpTokens.space2),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TpButton(
                          variant: TpButtonVariant.text,
                          size: TpButtonSize.small,
                          onPressed: () => _copyCourseCode(c.code),
                          icon: TpIcons.copy,
                          label: '复制代码 ${c.code}',
                        ),
                      ),
                    ],
                    const SizedBox(height: TpTokens.space3),
                    Builder(
                      builder: (_) {
                        final entries = c.details.entries
                            .where((d) => d.value.isNotEmpty)
                            .toList();
                        return TpCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < entries.length; i++) ...[
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: TpTokens.cardPaddingHorizontal,
                                    vertical: TpTokens.space3,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        entries[i].key,
                                        style: TpTypography.itemMeta(colors),
                                      ),
                                      const SizedBox(height: 2),
                                      SelectableText(
                                        entries[i].value,
                                        style: TpTypography.itemTitle(colors),
                                      ),
                                    ],
                                  ),
                                ),
                                if (i < entries.length - 1)
                                  const Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal:
                                          TpTokens.cardPaddingHorizontal,
                                    ),
                                    child: TpDivider(),
                                  ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                    CourseBenchInlineCard(
                      courseCode: c.code,
                      courseName: c.name,
                    ),
                  ],
                ),
              ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final activeFilterCount =
        filters.values.where((v) => v.trim().isNotEmpty).length;
    final hasFilters = activeFilterCount > 0;
    final showInitialSkeleton = busy && page == 0 && courses.isEmpty;

    return AdaptiveNavigationScaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar:
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      insetBodyTop: true,
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: '本科课程目录',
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
            if (widget.catalog.owner != null)
              IosNativeNavigationBarItem(
                id: 'search',
                sfSymbol: 'magnifyingglass',
                accessibilityLabel: '搜索课程',
                hidden: !_search.showAppBarAction,
                placementGroup: 'trailing-main',
              ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'search') {
              _search.openFloating();
            }
          },
        ),
        material: () => BlurredAppBar(
          title: const Text('本科课程目录'),
          actions: [
            if (widget.catalog.owner != null)
              TpFloatingSearchAction(
                controller: _search,
                tooltip: '搜索课程',
              ),
          ],
        ),
      ),
      body: widget.catalog.owner == null
          ? const CampusPrerequisiteView(
              icon: TpIcons.course,
              title: '本科课程目录',
              fallbackText: '请登录并绑定学校账号',
            )
          : TpFloatingSearchHost(
              controller: _search,
              maxWidth: 880,
              hintText: '课程名称或代码',
              onChanged: (_) => queueSearch(),
              onSubmitted: (_) => search(),
              onClear: () => queueSearch(),
              suffix: TpIconButton(
                tooltip: '搜索',
                size: 28,
                iconSize: TpTokens.iconS,
                icon: TpIcons.search,
                onPressed: () => search(),
              ),
              child: TpPageBody(
                maxWidth: 880,
                child: ListView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(
                    TpTokens.pageHorizontalPadding,
                    TpTokens.space4,
                    TpTokens.pageHorizontalPadding,
                    AppShellMetrics.bottomContentPaddingOf(context),
                  ),
                  children: [
                    TpFloatingSearchInline(
                      controller: _search,
                      hintText: '课程名称或代码',
                      suffix: TpIconButton(
                        tooltip: '搜索',
                        size: 28,
                        iconSize: TpTokens.iconS,
                        icon: TpIcons.search,
                        onPressed: () => search(),
                      ),
                      onChanged: (_) => queueSearch(),
                      onSubmitted: (_) => search(),
                      onClear: () => queueSearch(),
                    ),
                      if (widget.catalog.history.isNotEmpty) ...[
                        const SizedBox(height: TpTokens.space2),
                        Wrap(
                          spacing: TpTokens.space2,
                          runSpacing: TpTokens.space1,
                          children: [
                            for (final h in widget.catalog.history)
                              TpChip(
                                label: h,
                                variant: TpChipVariant.action,
                                onTap: () {
                                  keyword.text = h;
                                  keyword.selection = TextSelection.collapsed(
                                    offset: h.length,
                                  );
                                  unawaited(search());
                                },
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: TpTokens.space3),
                      TpCard(
                        child: TpExpansionTile(
                          leading: Icon(
                            TpIcons.filter,
                            size: TpTokens.iconM,
                            color: colors.textSecondary,
                          ),
                          title: '筛选条件',
                          trailing: activeFilterCount > 0
                              ? TpBadge(
                                  label: '$activeFilterCount',
                                  tone: TpBadgeTone.brand,
                                )
                              : null,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                TpTokens.space3,
                                TpTokens.space2,
                                TpTokens.space3,
                                TpTokens.space3,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (filterError != null)
                                    TpButton(
                                      variant: TpButtonVariant.text,
                                      size: TpButtonSize.small,
                                      onPressed: loadOptions,
                                      label: '$filterError · 重试',
                                    ),
                                  for (final f in
                                      CourseCatalogService.dictionaryFields.entries)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: TpTokens.space3,
                                      ),
                                      child: Builder(
                                        builder: (context) {
                                          final selected = filters[f.key] ?? '';
                                          final valid = selected.isEmpty ||
                                                  (options[f.key]
                                                          ?.containsKey(selected) ??
                                                      false)
                                              ? selected
                                              : '';
                                          return AdaptiveSelect(
                                            key: ValueKey(
                                              '${f.key}:${options[f.key]?.length ?? 0}:$valid',
                                            ),
                                            label: f.value,
                                            width: double.infinity,
                                            value: valid,
                                            placeholder: '不限',
                                            options: [
                                              const AdaptiveSelectOption(
                                                value: '',
                                                label: '不限',
                                              ),
                                              for (final opt
                                                  in (options[f.key] ?? {})
                                                      .entries
                                                      .where((e) => e.key != ''))
                                                AdaptiveSelectOption(
                                                  value: opt.key,
                                                  label: opt.value,
                                                ),
                                            ],
                                            onChanged: (v) {
                                              setState(() => filters[f.key] = v);
                                              queueSearch();
                                            },
                                          );
                                        },
                                      ),
                                    ),
                                  for (final f in _textFilterLabels.entries)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: TpTokens.space3,
                                      ),
                                      child: TpTextField(
                                        controller: _filterControllers[f.key],
                                        hintText: f.value,
                                        keyboardType:
                                            _numericFilterKeys.contains(f.key)
                                                ? const TextInputType
                                                    .numberWithOptions(
                                                    decimal: true,
                                                  )
                                                : null,
                                        onChanged: (v) {
                                          filters[f.key] = v.trim();
                                          queueSearch();
                                        },
                                      ),
                                    ),
                                  if (hasFilters)
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: TpButton(
                                        variant: TpButtonVariant.text,
                                        size: TpButtonSize.small,
                                        onPressed: resetFilters,
                                        label: '重置筛选',
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (error != null) ...[
                        const SizedBox(height: TpTokens.space3),
                        TpStateCard.error(
                          title: '课程检索失败',
                          message: error,
                          compact: true,
                          onPrimaryAction: () => search(append: page > 0),
                        ),
                      ],
                      TpSkeletonTransition(
                        loading: showInitialSkeleton,
                        semanticLabel: '正在检索课程',
                        skeleton: const _CourseCatalogResultsSkeleton(),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (page == 0 &&
                                courses.isEmpty &&
                                !busy &&
                                error == null)
                              const Padding(
                                padding: EdgeInsets.only(top: TpTokens.space4),
                                child: TpStateCard.empty(
                                  icon: TpIcons.course,
                                  title: '输入课程名称、代码或筛选条件开始检索',
                                  compact: true,
                                ),
                              ),
                            if (page > 0 && courses.isEmpty && !busy)
                              const Padding(
                                padding: EdgeInsets.only(top: TpTokens.space4),
                                child: TpStateCard.empty(
                                  icon: TpIcons.search,
                                  title: '没有符合条件的课程',
                                  compact: true,
                                ),
                              ),
                            if (courses.isNotEmpty) ...[
                              const SizedBox(height: TpTokens.space3),
                              Padding(
                                padding: const EdgeInsets.only(
                                  bottom: TpTokens.space2,
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      '检索结果',
                                      style: TpTypography.cardTitle(colors),
                                    ),
                                    const Spacer(),
                                    TpBadge(
                                      label: '${courses.length} 门',
                                      tone: TpBadgeTone.muted,
                                    ),
                                  ],
                                ),
                              ),
                              for (final c in courses)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: TpTokens.space2,
                                  ),
                                  child: TpCard(
                                    child: TpCell(
                                      title: c.name,
                                      subtitle: [
                                        c.code,
                                        c.department,
                                        if (c.credits.isNotEmpty)
                                          '${c.credits} 学分',
                                        c.teacher,
                                      ]
                                          .where((s) => s.isNotEmpty)
                                          .join(' · '),
                                      showChevron: true,
                                      onTap: () => detail(c),
                                    ),
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                      if (more && busy)
                        const Padding(
                          padding: EdgeInsets.all(TpTokens.space4),
                          child: Center(child: AdaptiveActivityIndicator()),
                        ),
                      if (more && !busy)
                        Padding(
                          padding: const EdgeInsets.only(top: TpTokens.space2),
                          child: Center(
                            child: TpButton(
                              variant: TpButtonVariant.text,
                              size: TpButtonSize.small,
                              onPressed: () => search(append: true),
                              label: '加载更多',
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _CourseCatalogResultsSkeleton extends StatelessWidget {
  const _CourseCatalogResultsSkeleton();

  static const _titleFactors = <double>[0.58, 0.46, 0.68, 0.52];
  static const _subtitleFactors = <double>[0.80, 0.72, 0.84, 0.76];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpSkeletonScope(
      child: Padding(
        padding: const EdgeInsets.only(top: TpTokens.space3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: TpTokens.space2),
              child: Row(
                children: [
                  TpSkeletonText(
                    style: TpTypography.cardTitle(colors),
                    width: 64,
                  ),
                  const Spacer(),
                  const TpSkeleton.pill(width: 44, height: 22),
                ],
              ),
            ),
            for (var i = 0; i < _titleFactors.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: TpTokens.space2),
                child: TpCard(
                  child: TpCellSkeleton(
                    hasLeading: false,
                    hasSubtitle: true,
                    showChevron: true,
                    titleWidthFactor: _titleFactors[i],
                    subtitleWidthFactor: _subtitleFactors[i],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
