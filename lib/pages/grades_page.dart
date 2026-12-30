import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../components/components.dart';
import '../models/grade_record.dart';
import '../services/campus/campus_errors.dart';
import '../services/grade_service.dart';
import '../services/service_provider.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import '../utils/tg_springs.dart';
import '../widgets/adaptive_checkbox.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_segmented_control.dart';
import '../widgets/adaptive_select.dart';
import '../widgets/adaptive_switch.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/campus_prerequisite_view.dart';
import '../widgets/coursebench/coursebench_inline_card.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import '../widgets/page_refresh.dart';

class GradesPage extends StatelessWidget {
  const GradesPage({super.key, this.service});
  final GradeService? service;

  @override
  Widget build(BuildContext context) {
    final grades = service ??
        context.dependOnInheritedWidgetOfExactType<ServiceProvider>()?.gradeService;
    if (grades == null) {
      return AdaptiveNavigationScaffold(
        backgroundColor: context.tpColors.canvas,
        extendBodyBehindAppBar:
            AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
        appBar: AdaptiveNavigationScaffold.adaptiveBar(
          ios: () => IosNativeNavigationBar(
            title: '成绩与 GPA',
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
          material: () => const BlurredAppBar(title: Text('成绩与 GPA')),
        ),
        body: const CampusPrerequisiteView(
          icon: TpIcons.trophy,
          title: '成绩与 GPA',
          fallbackText: '请登录并绑定学校账号后查看成绩',
        ),
      );
    }
    return ListenableBuilder(
      listenable: grades,
      builder: (context, _) =>
          _GradesView(key: ValueKey(grades.generation), grades: grades),
    );
  }
}

class _TrialCourseEntry {
  const _TrialCourseEntry(this.id, this.grade);

  final int id;
  final CourseGrade grade;
}

class _GradesView extends StatefulWidget {
  const _GradesView({super.key, required this.grades});
  final GradeService grades;

  @override
  State<_GradesView> createState() => _GradesViewState();
}

class _GradesViewState extends State<_GradesView> {
  final _searchCtrl = TextEditingController();
  GradeScope scope = GradeScope.major;
  bool english = false, busy = false, simulating = false, _showSearch = false;
  String? term, error;
  String _query = '';
  int _request = 0;
  int _nextTrialId = 1;
  final Set<String> _omittedCourseKeys = <String>{};
  final Set<int> _omittedTrialIds = <int>{};
  final List<_TrialCourseEntry> _hypothetical = <_TrialCourseEntry>[];

  bool _isGraduateAccount() {
    final sp = context
        .getElementForInheritedWidgetOfExactType<ServiceProvider>()
        ?.widget as ServiceProvider?;
    final schedule = sp?.scheduleService;
    return schedule != null &&
        (schedule.hasGraduateIdentity || schedule.isGraduate);
  }

  static List<String> _buildCourseKeys(List<CourseGrade> courses) {
    final counts = <String, int>{};
    return [
      for (final g in courses)
        () {
          final base =
              '${g.semester}|${g.courseCode}|${g.courseName}|${g.credits}|${g.scoreText}';
          final n = counts[base] = (counts[base] ?? 0) + 1;
          return '$base#$n';
        }(),
    ];
  }

  @override
  void initState() {
    super.initState();
    if (widget.grades.ready && !_isGraduateAccount()) {
      unawaited(refresh(clearTrial: false));
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> refresh({bool clearTrial = false}) async {
    if (_isGraduateAccount()) return;
    final rev = ++_request;
    setState(() {
      busy = true;
      error = null;
      if (clearTrial) {
        _omittedCourseKeys.clear();
        _omittedTrialIds.clear();
        _hypothetical.clear();
        simulating = false;
      }
    });
    final grades = widget.grades;
    try {
      if (english) {
        if (grades.semesters.isEmpty) await grades.loadEnglishTerms();
        if (!mounted || rev != _request) return;
        term ??= grades.semesters.keys.firstOrNull;
        if (term != null) await grades.loadEnglish(term!);
      } else {
        await grades.refresh(scope);
        if (!mounted || rev != _request) return;
        if (!grades.courses(scope).any((g) => g.semester == term)) {
          term = null;
        }
      }
    } catch (e) {
      if (mounted && rev == _request) {
        error = e is CampusRequestException ? e.message : '成绩读取失败，请重试';
      }
    } finally {
      if (mounted && rev == _request) setState(() => busy = false);
    }
  }

  Future<void> addCourse() async {
    final generation = widget.grades.generation;
    final grade = await showTgMorphDialog<CourseGrade>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder: (_) => const _TrialDialog(),
    );
    if (grade != null && mounted && generation == widget.grades.generation) {
      setState(() => _hypothetical.add(_TrialCourseEntry(_nextTrialId++, grade)));
    }
  }

  void _resetSimulation() {
    setState(() {
      _omittedCourseKeys.clear();
      _omittedTrialIds.clear();
      _hypothetical.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final service = widget.grades;
    final schedule = context
        .dependOnInheritedWidgetOfExactType<ServiceProvider>()
        ?.scheduleService;
    final isGraduate = schedule != null &&
        (schedule.hasGraduateIdentity || schedule.isGraduate);
    final all = service.courses(scope);
    final query = (!english && _showSearch) ? _query.trim().toLowerCase() : '';
    final termCourses = all.where((g) => term == null || g.semester == term).toList();
    final termCourseKeys = _buildCourseKeys(termCourses);
    final keyedShown = <(String, CourseGrade)>[
      for (var i = 0; i < termCourses.length; i++)
        if (query.isEmpty ||
            '${termCourses[i].courseName} ${termCourses[i].courseCode} ${termCourses[i].semester}'
                .toLowerCase()
                .contains(query))
          (termCourseKeys[i], termCourses[i]),
    ];
    final summary = GradeSummary.of(termCourses);
    final activeCourses = simulating
        ? [
            for (var i = 0; i < termCourses.length; i++)
              if (!_omittedCourseKeys.contains(termCourseKeys[i])) termCourses[i],
            for (final entry in _hypothetical)
              if (!_omittedTrialIds.contains(entry.id)) entry.grade,
          ]
        : termCourses;
    final activeSummary = simulating ? GradeSummary.of(activeCourses) : summary;
    final gpaDelta = (simulating && summary.gpa != null && activeSummary.gpa != null)
        ? activeSummary.gpa! - summary.gpa!
        : null;

    final terms = english
        ? service.semesters
        : {
            for (final g in all)
              if (g.semester.isNotEmpty) g.semester: g.semester,
          };
    final validTermValue = term != null && terms.containsKey(term)
        ? term
        : (english ? null : '');
    final updated = service.updated(scope);
    final theme = Theme.of(context);
    final englishRows = service.english(validTermValue ?? '').where((g) {
      if (query.isEmpty) return true;
      return '${g.exam} ${g.semester} ${g.score}'.toLowerCase().contains(query);
    }).toList();
    final hasCachedData = english
        ? service.english(validTermValue ?? '').isNotEmpty
        : all.isNotEmpty;
    final showInitialSkeleton = busy && !hasCachedData && error == null;

    return AdaptiveNavigationScaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar:
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: '成绩与 GPA',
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
            if (!english && service.ready)
              IosNativeNavigationBarItem(
                id: 'search',
                sfSymbol: _showSearch ? 'xmark' : 'magnifyingglass',
                accessibilityLabel: _showSearch ? '收起搜索' : '搜索课程',
                placementGroup: 'trailing-main',
              ),
            IosNativeNavigationBarItem(
              id: 'refresh',
              sfSymbol: 'arrow.clockwise',
              accessibilityLabel: '刷新',
              enabled: !busy && service.ready,
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            switch (id) {
              case 'back':
                unawaited(maybePopAdaptivePage<void>(context));
              case 'search':
                setState(() {
                  _showSearch = !_showSearch;
                  if (!_showSearch) {
                    _searchCtrl.clear();
                    _query = '';
                  }
                });
              case 'refresh':
                unawaited(refresh(clearTrial: false));
            }
          },
        ),
        material: () => BlurredAppBar(
          title: const Text('成绩与 GPA'),
          actions: [
            if (!english && service.ready)
              TpIconButton(
                tooltip: _showSearch ? '收起搜索' : '搜索课程',
                icon: _showSearch ? TpIcons.close : TpIcons.search,
                onPressed: () => setState(() {
                  _showSearch = !_showSearch;
                  if (!_showSearch) {
                    _searchCtrl.clear();
                    _query = '';
                  }
                }),
              ),
            PageRefreshButton(
              onRefresh: () => refresh(clearTrial: false),
              enabled: service.ready,
              refreshing: busy,
            ),
            if (!isDesktop())
              TpIconButton(
                tooltip: '刷新',
                onPressed: busy || !service.ready
                    ? null
                    : () => refresh(clearTrial: false),
                icon: TpIcons.refresh,
              ),
          ],
        ),
      ),
      body: !service.ready
          ? const CampusPrerequisiteView(
              icon: TpIcons.trophy,
              title: '成绩与 GPA',
              fallbackText: '请登录并绑定学校账号后查看成绩',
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
                          title: '仅支持本科教务成绩查询',
                          message:
                              '当前绑定为研究生账号，本科教务系统暂不支持查询研究生成绩，请前往 eGate 研究生系统查看。',
                        ),
                      ),
                    ),
                  ),
                )
              : PageRefreshIndicator(
              onRefresh: () => refresh(clearTrial: false),
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(
                  TpTokens.pageHorizontalPadding,
                  AdaptiveNavigationScaffold.contentTopInsetOf(
                    context,
                    extra: TpTokens.space4,
                  ),
                  TpTokens.pageHorizontalPadding,
                  AppShellMetrics.bottomContentPaddingOf(context),
                ),
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  TpPageBody(
                    maxWidth: 880,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AdaptiveSegmentedControl(
                          value: english
                              ? GradeScope.values.length
                              : GradeScope.values.indexOf(scope),
                          segments: [
                            for (final s in GradeScope.values) s.label,
                            '英语成绩',
                          ],
                          onChanged: (idx) {
                            setState(() {
                              if (idx == GradeScope.values.length) {
                                english = true;
                              } else {
                                scope = GradeScope.values[idx];
                                english = false;
                              }
                              term = null;
                              simulating = false;
                              _hypothetical.clear();
                              _omittedCourseKeys.clear();
                              _omittedTrialIds.clear();
                            });
                            unawaited(refresh(clearTrial: true));
                          },
                        ),
                        if (!english && _showSearch) ...[
                          const SizedBox(height: TpTokens.space3),
                          Row(
                            children: [
                              Expanded(
                                child: TpTextField(
                                  controller: _searchCtrl,
                                  hintText: '搜索课程名称或代码',
                                  prefixIcon: TpIcons.search,
                                  textInputAction: TextInputAction.search,
                                  showClearButton: false,
                                  suffix: _query.isEmpty
                                      ? null
                                      : TpIconButton(
                                          tooltip: '清除搜索',
                                          size: 28,
                                          iconSize: TpTokens.iconS - 2,
                                          onPressed: () {
                                            _searchCtrl.clear();
                                            setState(() => _query = '');
                                          },
                                          icon: TpIcons.close,
                                        ),
                                  onChanged: (v) => setState(() => _query = v),
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (terms.isNotEmpty) ...[
                          const SizedBox(height: TpTokens.space2),
                          AdaptiveSelect(
                            width: double.infinity,
                            enabled: !busy,
                            value: validTermValue,
                            placeholder: '选择学期',
                            options: [
                              if (!english)
                                const AdaptiveSelectOption(
                                  value: '',
                                  label: '全部学期',
                                ),
                              for (final t in terms.entries)
                                AdaptiveSelectOption(
                                  value: t.key,
                                  label: t.value,
                                ),
                            ],
                            onChanged: (v) {
                              setState(() {
                                term = v.isEmpty ? null : v;
                                _hypothetical.clear();
                                _omittedCourseKeys.clear();
                                _omittedTrialIds.clear();
                              });
                              if (english) unawaited(refresh());
                            },
                          ),
                        ],
                        if (busy && !showInitialSkeleton) ...[
                          const SizedBox(height: TpTokens.space2),
                          const TpProgressBar(),
                        ],
                        if (error != null) ...[
                          const SizedBox(height: TpTokens.space3),
                          TpStateCard.error(
                            title: '成绩读取失败',
                            message: error,
                            compact: true,
                            onPrimaryAction: () => refresh(clearTrial: false),
                          ),
                        ],
                        if (!english) ...[
                          const SizedBox(height: TpTokens.space3),
                          TpSkeletonTransition(
                            loading: showInitialSkeleton,
                            semanticLabel: '正在加载成绩',
                            skeleton: const _GradesOverviewSkeleton(),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TpCard(
                                  padding:
                                      const EdgeInsets.all(TpTokens.space4),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(
                                            simulating ? '预测 GPA' : '加权 GPA',
                                            style: theme.textTheme.labelLarge,
                                          ),
                                          if (gpaDelta != null &&
                                              gpaDelta.abs() >= 0.005) ...[
                                            const SizedBox(
                                              width: TpTokens.space2,
                                            ),
                                            TpBadge(
                                              label:
                                                  '${gpaDelta >= 0 ? '+' : ''}${gpaDelta.toStringAsFixed(2)}',
                                              tone: gpaDelta >= 0
                                                  ? TpBadgeTone.success
                                                  : TpBadgeTone.danger,
                                            ),
                                          ],
                                        ],
                                      ),
                                      Text(
                                        activeSummary.gpa?.toStringAsFixed(2) ??
                                            '—',
                                        style: theme.textTheme.displaySmall
                                            ?.copyWith(
                                          color: colors.brandInk,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: TpTokens.space1),
                                      Text(
                                        '已获 ${activeSummary.earnedCredits} 学分 · 计入 GPA ${activeSummary.gradedCredits} 学分',
                                        style: TpTypography.itemTitle(colors),
                                      ),
                                      Text(
                                        '${activeSummary.courseCount} 门课程 · ${activeCourses.map((g) => g.semester).where((s) => s.isNotEmpty).toSet().length} 个学期',
                                        style: TpTypography.itemMeta(colors),
                                      ),
                                      if (updated != null)
                                        Text(
                                          '更新于 ${DateFormat('yyyy-MM-dd HH:mm').format(updated.toLocal())}',
                                          style: TpTypography.itemMeta(colors),
                                        ),
                                      const TpDivider(height: TpTokens.space5),
                                      AdaptiveSwitchRow(
                                        title: '本地 GPA 试算',
                                        value: simulating,
                                        onChanged: (v) => setState(() {
                                          simulating = v;
                                          _omittedCourseKeys.clear();
                                          _omittedTrialIds.clear();
                                          _hypothetical.clear();
                                        }),
                                      ),
                                      if (simulating)
                                        Wrap(
                                          spacing: TpTokens.space2,
                                          children: [
                                            TpButton(
                                              variant: TpButtonVariant.text,
                                              size: TpButtonSize.small,
                                              onPressed: addCourse,
                                              icon: TpIcons.add,
                                              label: '添加假设课程',
                                            ),
                                            if (_hypothetical.isNotEmpty ||
                                                _omittedCourseKeys.isNotEmpty)
                                              TpButton(
                                                variant: TpButtonVariant.text,
                                                size: TpButtonSize.small,
                                                onPressed: _resetSimulation,
                                                icon: TpIcons.reset,
                                                label: '重置试算',
                                              ),
                                          ],
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: TpTokens.space3),
                                if (keyedShown.isEmpty &&
                                    _hypothetical.isEmpty &&
                                    !busy &&
                                    error == null)
                                  const TpStateCard.empty(
                                    icon: TpIcons.trophy,
                                    title: '暂无课程成绩',
                                    compact: true,
                                  ),
                                if (keyedShown.isNotEmpty ||
                                    _hypothetical.isNotEmpty)
                                  TpCard(
                                    child: Column(
                                      children: [
                                        for (var i = 0;
                                            i < keyedShown.length;
                                            i++)
                                          _gradeRow(
                                            context,
                                            grade: keyedShown[i].$2,
                                            simulating: simulating,
                                            included: !_omittedCourseKeys
                                                .contains(keyedShown[i].$1),
                                            showDivider:
                                                i < keyedShown.length - 1 ||
                                                    _hypothetical.isNotEmpty,
                                            onToggle: () => setState(() {
                                              final courseKey =
                                                  keyedShown[i].$1;
                                              if (!_omittedCourseKeys
                                                  .remove(courseKey)) {
                                                _omittedCourseKeys
                                                    .add(courseKey);
                                              }
                                            }),
                                          ),
                                        for (var i = 0;
                                            i < _hypothetical.length;
                                            i++)
                                          _gradeRow(
                                            context,
                                            grade: _hypothetical[i].grade,
                                            simulating: simulating,
                                            included: !_omittedTrialIds
                                                .contains(_hypothetical[i].id),
                                            showDivider:
                                                i < _hypothetical.length - 1,
                                            onToggle: () => setState(() {
                                              final entryId =
                                                  _hypothetical[i].id;
                                              if (!_omittedTrialIds
                                                  .remove(entryId)) {
                                                _omittedTrialIds.add(entryId);
                                              }
                                            }),
                                            onDelete: () => setState(() {
                                              final entryId =
                                                  _hypothetical[i].id;
                                              _omittedTrialIds.remove(entryId);
                                              _hypothetical.removeWhere(
                                                (e) => e.id == entryId,
                                              );
                                            }),
                                          ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ] else ...[
                          const SizedBox(height: TpTokens.space3),
                          TpSkeletonTransition(
                            loading: showInitialSkeleton,
                            semanticLabel: '正在加载英语成绩',
                            skeleton: const _EnglishGradesSkeleton(),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (englishRows.isEmpty &&
                                    !busy &&
                                    error == null)
                                  const TpStateCard.empty(
                                    icon: TpIcons.trophy,
                                    title: '该学期暂无英语成绩',
                                    compact: true,
                                  ),
                                if (englishRows.isNotEmpty)
                                  TpCard(
                                    child: Column(
                                      children: [
                                        for (var i = 0;
                                            i < englishRows.length;
                                            i++)
                                          TpCell(
                                            title: englishRows[i].exam,
                                            subtitle: [
                                              englishRows[i].semester,
                                              englishRows[i].status,
                                            ]
                                                .where((s) => s.isNotEmpty)
                                                .join(' · '),
                                            showDivider:
                                                i < englishRows.length - 1,
                                            trailing: TpBadge(
                                              label: englishRows[i].score,
                                              tone: TpBadgeTone.brand,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _gradeRow(
    BuildContext context, {
    required CourseGrade grade,
    required bool simulating,
    required bool included,
    required bool showDivider,
    required VoidCallback onToggle,
    VoidCallback? onDelete,
  }) {
    final colors = context.tpColors;
    final subtitleText = [
      grade.semester,
      grade.courseCode,
      grade.courseType,
      '${grade.credits} 学分',
      if (grade.isRetake) '重修／补考',
      if (grade.passed != null) grade.passed! ? '通过' : '未通过',
    ].where((s) => s.isNotEmpty).join(' · ');

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: TpTokens.cardPaddingHorizontal,
            vertical: TpTokens.space3,
          ),
          child: Row(
            children: [
              if (simulating) ...[
                AdaptiveCheckbox(
                  value: included,
                  semanticLabel: grade.courseName,
                  onChanged: (_) => onToggle(),
                ),
                const SizedBox(width: TpTokens.space2),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            grade.courseName,
                            style: TpTypography.itemTitle(colors).copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        CourseBenchInlineBadge(
                          courseCode: grade.courseCode,
                          courseName: grade.courseName,
                          margin: const EdgeInsets.only(left: TpTokens.space2),
                        ),
                        if (grade.isRetake) ...[
                          const SizedBox(width: TpTokens.space2),
                          const TpBadge(
                            label: '重修/补考',
                            tone: TpBadgeTone.warning,
                          ),
                        ],
                      ],
                    ),
                    if (subtitleText.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitleText,
                        style: TpTypography.itemMeta(colors),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: TpTokens.space2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    [
                      grade.scoreText,
                      if (grade.gradePoint != null) '绩点 ${grade.gradePoint}',
                    ].where((s) => s.isNotEmpty).join('\n'),
                    textAlign: TextAlign.end,
                    style: TpTypography.itemTitle(colors).copyWith(
                      color: grade.passed == false
                          ? colors.dangerRed
                          : colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (onDelete != null) ...[
                    const SizedBox(width: TpTokens.space1),
                    TpIconButton(
                      tooltip: '移除假设课程',
                      size: 32,
                      iconSize: TpTokens.iconS,
                      icon: TpIcons.delete,
                      onPressed: onDelete,
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        if (showDivider)
          const Padding(
            padding: EdgeInsets.symmetric(
              horizontal: TpTokens.cardPaddingHorizontal,
            ),
            child: TpDivider(),
          ),
      ],
    );
  }
}

class _GradesOverviewSkeleton extends StatelessWidget {
  const _GradesOverviewSkeleton();

  static const _titleFactors = <double>[0.62, 0.48, 0.72, 0.56, 0.66];
  static const _subtitleFactors = <double>[0.82, 0.68, 0.86, 0.74, 0.78];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final theme = Theme.of(context);
    return TpSkeletonScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpCard(
            padding: const EdgeInsets.all(TpTokens.space4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TpSkeletonText(style: theme.textTheme.labelLarge, width: 64),
                TpSkeletonText(style: theme.textTheme.displaySmall, width: 92),
                const SizedBox(height: TpTokens.space1),
                TpSkeletonText(
                  style: TpTypography.itemTitle(colors),
                  widthFactor: 0.68,
                ),
                TpSkeletonText(
                  style: TpTypography.itemMeta(colors),
                  widthFactor: 0.44,
                ),
                const TpDivider(height: TpTokens.space5),
                const TpCellSkeleton(
                  hasSubtitle: false,
                  hasTrailing: true,
                  trailingWidth: 44,
                  trailingHeight: 26,
                  trailingIsPill: true,
                  titleWidthFactor: 0.36,
                ),
              ],
            ),
          ),
          const SizedBox(height: TpTokens.space3),
          TpCard(
            child: Column(
              children: [
                for (var i = 0; i < _titleFactors.length; i++)
                  _GradeRowSkeleton(
                    titleWidthFactor: _titleFactors[i],
                    subtitleWidthFactor: _subtitleFactors[i],
                    showDivider: i < _titleFactors.length - 1,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GradeRowSkeleton extends StatelessWidget {
  const _GradeRowSkeleton({
    required this.titleWidthFactor,
    required this.subtitleWidthFactor,
    required this.showDivider,
  });

  final double titleWidthFactor;
  final double subtitleWidthFactor;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: TpTokens.cardPaddingHorizontal,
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
                      widthFactor: titleWidthFactor,
                    ),
                    const SizedBox(height: 2),
                    TpSkeletonText(
                      style: TpTypography.itemMeta(colors),
                      widthFactor: subtitleWidthFactor,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: TpTokens.space2),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  TpSkeletonText(
                    style: TpTypography.itemTitle(colors),
                    width: 28,
                    alignment: Alignment.centerRight,
                  ),
                  TpSkeletonText(
                    style: TpTypography.itemTitle(colors),
                    width: 52,
                    alignment: Alignment.centerRight,
                  ),
                ],
              ),
            ],
          ),
        ),
        if (showDivider)
          const Padding(
            padding: EdgeInsets.symmetric(
              horizontal: TpTokens.cardPaddingHorizontal,
            ),
            child: TpDivider(),
          ),
      ],
    );
  }
}

class _EnglishGradesSkeleton extends StatelessWidget {
  const _EnglishGradesSkeleton();

  static const _titleFactors = <double>[0.52, 0.44, 0.58, 0.48];
  static const _subtitleFactors = <double>[0.62, 0.54, 0.66, 0.58];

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
                hasTrailing: true,
                trailingWidth: 48,
                trailingHeight: 22,
                trailingIsPill: true,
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

class _TrialDialog extends StatefulWidget {
  const _TrialDialog();

  @override
  State<_TrialDialog> createState() => _TrialDialogState();
}

class _TrialDialogState extends State<_TrialDialog> {
  static const _gpaPresets = <double>[
    4.0,
    3.7,
    3.3,
    3.0,
    2.7,
    2.3,
    2.0,
    1.7,
    1.0,
    0.0,
  ];
  final _pointCtrl = TextEditingController();
  double? credits, point;
  String _courseName = '';

  @override
  void dispose() {
    _pointCtrl.dispose();
    super.dispose();
  }

  bool get _valid =>
      credits?.isFinite == true &&
      credits! > 0 &&
      point?.isFinite == true &&
      point! >= 0 &&
      point! <= 4;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpDialog(
      scrollable: true,
      title: '添加假设课程',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TpTextField(
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              textInputAction: TextInputAction.next,
              label: '学分',
              onChanged: (v) => setState(() => credits = double.tryParse(v.trim())),
            ),
          ),
          TpTextField(
            controller: _pointCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: TextInputAction.next,
            label: '预期绩点',
            helperText: '请输入 0.0 - 4.0 之间的绩点',
            onChanged: (v) => setState(() => point = double.tryParse(v.trim())),
          ),
          const SizedBox(height: TpTokens.space2),
          Wrap(
            spacing: TpTokens.space1,
            runSpacing: TpTokens.space1,
            children: [
              for (final preset in _gpaPresets)
                TpChip(
                  label: preset.toStringAsFixed(1),
                  variant: TpChipVariant.choice,
                  selected: point == preset,
                  onTap: () => setState(() {
                    point = preset;
                    _pointCtrl.text = preset.toStringAsFixed(1);
                  }),
                ),
            ],
          ),
          const SizedBox(height: TpTokens.space3),
          TpTextField(
            label: '课程名称（选填）',
            onChanged: (v) => _courseName = v.trim(),
          ),
          if ((credits != null || point != null) && !_valid) ...[
            const SizedBox(height: TpTokens.space2),
            Text(
              '请填写大于 0 的学分和 0–4 范围内的预期绩点',
              style: TpTypography.itemMeta(colors).copyWith(
                color: colors.dangerRed,
              ),
            ),
          ],
        ],
      ),
      actions: <TpDialogAction>[
        const TpDialogAction(label: '取消'),
        TpDialogAction(
          label: '添加',
          isDefault: true,
          enabled: _valid,
          resultBuilder: () => CourseGrade(
            semester: '',
            courseCode: '',
            courseName: _courseName.isEmpty ? '假设课程' : _courseName,
            courseType: '试算',
            credits: credits!,
            scoreText: '',
            gradePoint: point,
            passed: point! > 0,
            isRetake: false,
          ),
        ),
      ],
    );
  }
}
