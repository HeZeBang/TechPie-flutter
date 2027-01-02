import 'dart:async';

import 'package:flutter/material.dart';

import '../components/components.dart';
import '../services/elrc_client.dart';
import '../services/elrc_history.dart';
import '../theme/theme.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
import 'app_shell/app_shell_metrics.dart';
import 'design_system/tp_tap_surface.dart';
import 'elrc_directory_swipe.dart';

part 'elrc_directory_timeline.dart';

typedef ElrcOpenLesson = void Function(ElrcCourse, ElrcLesson, Duration?);
typedef ElrcListLessons = Future<List<ElrcLesson>> Function(ElrcCourse);

/// Reserve the same search row, course header and progress track as the
/// directory. A wide window leaves its detail pane clear until selection.
class ElrcDirectorySkeleton extends StatelessWidget {
  const ElrcDirectorySkeleton({super.key, required this.loginOpen});
  final bool loginOpen;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpPageBody(
      maxWidth: 1440,
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= TpTokens.bentoBreakpoint;
          final list = ListView(
            primary: false,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              TpTokens.pageHorizontalPadding,
              TpTokens.space3,
              TpTokens.pageHorizontalPadding,
              AppShellMetrics.bottomContentPaddingOf(context),
            ),
            children: [
              const TpSkeleton(height: 44, borderRadius: TpTokens.radiusPill),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
                child: Text(
                  loginOpen ? '请在登录窗口完成校园认证' : '正在连接课程录播…',
                  style: TpTypography.itemMeta(colors),
                ),
              ),
              for (final width in const [.62, .76, .52, .69, .58])
                Padding(
                  padding: const EdgeInsets.only(top: TpTokens.space3),
                  child: _CardSection(
                    first: true,
                    last: true,
                    child: Padding(
                      padding: context.tpDensity.cardPadding,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  children: [
                                    TpSkeletonText(
                                      style: TpTypography.cardTitle(colors),
                                      widthFactor: width,
                                    ),
                                    const SizedBox(height: TpTokens.space1),
                                    TpSkeletonText(
                                      style: TpTypography.cardMeta(colors),
                                      widthFactor: .82,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: TpTokens.space2),
                              const TpSkeleton.circle(size: 28),
                            ],
                          ),
                          const SizedBox(height: TpTokens.space2),
                          const TpSkeleton(
                            height: TpTokens.progressBarHeight,
                            borderRadius: TpTokens.radiusBar,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
          if (!wide) return TpPageBody(child: list);
          return Row(
            children: [
              SizedBox(width: box.maxWidth * .34, child: list),
              const TpDivider.vertical(width: 1),
              const Spacer(),
            ],
          );
        },
      ),
    );
  }
}

/// The two instances (catalogue and player sidebar) share results, not
/// scroll controllers. Only built lesson rows request a synopsis.
class ElrcDirectory extends StatefulWidget {
  const ElrcDirectory({
    super.key,
    required this.courses,
    required this.history,
    required this.lessons,
    required this.open,
    this.compact = false,
    this.connected = true,
    this.initial,
    this.active,
    this.onSelected,
    this.summary,
    this.preload,
    this.materials,
    this.generation,
    this.login,
    this.resume,
    this.floatingSearch,
  });
  final List<ElrcCourse> courses;
  final ElrcHistory history;
  final ElrcListLessons lessons;
  final ElrcOpenLesson open;
  final ElrcCourse? initial;
  final String? active;
  final bool compact;

  /// Allow local search/selection while the cached directory is revalidated.
  /// No lesson, media or study requests can use a cached course object.
  final bool connected;
  final ValueChanged<ElrcCourse?>? onSelected;
  final String? Function(ElrcCourse, ElrcLesson)? summary;
  final Future<void> Function(ElrcCourse, ElrcLesson)? preload;
  final Listenable? materials;
  final Listenable? generation;
  final VoidCallback? login;
  final ValueChanged<ElrcWatch>? resume;

  /// Optional floating search controller used in mobile full-page mode
  /// (`!compact && !wide`) to collapse the inline search bar on scroll and
  /// present a floating shadowed search capsule over the course list.
  final TpFloatingSearchController? floatingSearch;
  @override
  State<ElrcDirectory> createState() => _ElrcDirectoryState();
}

class _ElrcDirectoryState extends State<ElrcDirectory> {
  final _query = TextEditingController();
  bool? _lastWide;
  ElrcCourse? _selected;
  final _expanded = <String>{};
  final _data = <String, ElrcCourseLessons>{};
  final _errors = <String, ElrcException>{};
  final _fetching = <String>{};
  final _visible = <String>{};
  final _pending = <String>{};
  int _background = 0;
  late Map<String, ElrcCourse> _courses = _index();
  Map<String, ElrcCourse> _index() => {for (final c in widget.courses) courseKey(c): c};

  TextEditingController get _effectiveQuery => widget.floatingSearch?.textController ?? _query;

  void _syncFloatingSearchMode(bool wide) {
    final floating = widget.floatingSearch;
    if (floating == null || widget.compact) return;
    if (_lastWide == wide) return;
    _lastWide = wide;
    final desired = !wide;
    if (floating.enabled == desired) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (identical(widget.floatingSearch, floating) && _lastWide == wide) {
        floating.enabled = desired;
      }
    });
  }

  @override
  void didUpdateWidget(ElrcDirectory oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.floatingSearch != widget.floatingSearch ||
        oldWidget.compact != widget.compact) {
      _lastWide = null;
    }
    if (identical(oldWidget.courses, widget.courses) && oldWidget.connected == widget.connected) {
      return;
    }
    final selected = _selected;
    _courses = _index();
    _selected = selected == null ? null : _courses[courseKey(selected)];
    _expanded.removeWhere((key) => !_courses.containsKey(key));
    _visible.removeWhere((key) => !_courses.containsKey(key));
    _pending
      ..clear()
      ..addAll(_visible);
    _data.clear();
    _fetching.clear();
    _errors.clear();
    // Retain search, scroll and expansion. Resolve selections only against
    // the new list, so a removed course cannot trigger a stale request.
    if (widget.connected) {
      // Wide layouts retain every previously visited heading. Only the
      // current selection should jump ahead of the bounded visible queue.
      if (_selected case final course?) unawaited(_expand(course));
      _drain();
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.initial case final c?) {
      _selected = c;
      _expanded.add(courseKey(c));
      unawaited(_expand(c));
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  // The overview API has no lesson counts. Limit background work to cards
  // that remain on screen, never fetch synopses until their rows are built.
  void _drain() {
    while (mounted && widget.connected && _pending.isNotEmpty && _background < 2) {
      final id = _pending.first;
      _pending.remove(id);
      final c = _courses[id];
      if (c == null) continue;
      if (_errors.containsKey(id) || _fetching.contains(id) || _data.containsKey(id)) continue;
      _background++;
      unawaited(
        _expand(c).whenComplete(() {
          _background--;
          _drain();
        }),
      );
    }
  }

  Future<void> _expand(ElrcCourse course) async {
    final key = courseKey(course);
    if (!widget.connected || _data.containsKey(key) || !_fetching.add(key)) return;
    final directory = _courses;
    bool current() => mounted && identical(directory, _courses);
    _errors.remove(key);
    try {
      final list = await widget.lessons(course);
      if (!current()) return;
      _data[key] = widget.history.catalogue(course, list);
    } on ElrcException catch (e) {
      if (!current()) return;
      if (e.message == '这门课程暂无录播课次') {
        _data[key] = widget.history.catalogue(course, const []);
      } else {
        _errors[key] = e;
      }
    } catch (_) {
      if (current()) _errors[key] = const ElrcException('课次加载失败');
    } finally {
      if (current()) {
        _fetching.remove(key);
        setState(() {});
      }
    }
  }

  void _toggle(ElrcCourse course, bool wide) {
    final key = courseKey(course);
    setState(() {
      if (!wide && _expanded.remove(key)) {
        _selected = null;
      } else {
        _selected = course;
        _expanded.add(key);
        unawaited(_expand(course));
      }
      widget.onSelected?.call(_selected);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.history,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final wide = !widget.compact && box.maxWidth >= TpTokens.bentoBreakpoint;
          _syncFloatingSearchMode(wide);
          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: box.maxWidth * .34, child: _catalog(context, true)),
                const TpDivider.vertical(width: 1),
                Expanded(child: _details(context)),
              ],
            );
          }
          final floatingSearch = !widget.compact ? widget.floatingSearch : null;
          final body = TpPageBody(
            child: _catalog(context, false, floatingSearch: floatingSearch),
          );
          if (floatingSearch == null) return body;
          return TpFloatingSearchHost(
            controller: floatingSearch,
            hintText: '搜索课程名称或编号',
            onChanged: (_) => setState(() {}),
            onClear: () => setState(() {}),
            child: body,
          );
        },
      ),
    );
  }

  Widget _lesson(ElrcCourse c, ElrcCourseLessons entries, int i) {
    final row = entries[i];
    final week = row.week;
    return _LessonRow(
      key: ValueKey(entries.ids[i]),
      course: c,
      lesson: row,
      id: entries.ids[i],
      number: i + 1,
      first: i == 0 || entries[i - 1].week != week,
      last: i == entries.length - 1 || entries[i + 1].week != week,
      directory: widget,
    );
  }

  Widget _details(BuildContext context) {
    final c = _selected;
    final colors = context.tpColors;
    if (c == null) {
      return Center(child: Text('选择左侧课程查看课次和简介', style: TpTypography.itemMeta(colors)));
    }
    final lessons = _data[courseKey(c)];
    final count = lessons?.length ?? 0;
    return ListView.builder(
      key: PageStorageKey('elrc.details.${courseKey(c)}'),
      primary: false,
      padding: EdgeInsets.fromLTRB(20, 16, 20, AppShellMetrics.bottomContentPaddingOf(context)),
      itemCount: count + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(c.name, style: TpTypography.pageTitle(colors)),
              const SizedBox(height: TpTokens.space2),
              if (count == 0)
                _status(c)
              else
                Padding(
                  padding: const EdgeInsets.only(bottom: TpTokens.space3),
                  child: Text('共 $count 个课次', style: TpTypography.itemMeta(colors)),
                ),
            ],
          );
        }
        return _CardSection(
          first: i == 1,
          last: i == count,
          child: _lesson(c, lessons!, i - 1),
        );
      },
    );
  }

  Widget _status(ElrcCourse c) {
    if (!widget.connected) {
      return Padding(
        padding: context.tpDensity.cardPadding,
        child: Text('课程同步后显示课次', style: TpTypography.itemMeta(context.tpColors)),
      );
    }
    final id = courseKey(c);
    final error = _errors[id];
    if (error != null) {
      return TpStateCard.error(
        title: error.message,
        compact: true,
        primaryActionLabel: '重试加载',
        onPrimaryAction: () {
          unawaited(_expand(c));
          setState(() {});
        },
        secondaryActionLabel: widget.login == null ? null : '重新登录',
        secondaryActionIcon: TpIcons.login,
        secondaryActionSfSymbol: 'person.crop.circle',
        onSecondaryAction: widget.login,
      );
    }
    if (_data[id]?.isEmpty == true) {
      return const TpStateCard.empty(title: '暂无课次', compact: true, icon: TpIcons.recordings);
    }
    return Semantics(
      container: true,
      label: '正在加载录播课次',
      child: ExcludeSemantics(
        child: TpEnsureSkeletonScope(child: _LessonsSkeleton(compact: widget.compact)),
      ),
    );
  }

  Widget _catalog(
    BuildContext context,
    bool wide, {
    TpFloatingSearchController? floatingSearch,
  }) {
    final colors = context.tpColors;
    final query = _effectiveQuery.text.trim().toLowerCase();
    final visible = _courses.entries
        .where(
          (item) => '${item.value.name} ${item.value.description} ${item.value.courseNo ?? ""}'
              .toLowerCase()
              .contains(query),
        )
        .toList();
    final history = widget.history;
    final watched = <String, int>{};
    ElrcWatch? resume;
    for (final w in history.items) {
      watched[w.course] = (watched[w.course] ?? 0) + 1;
      if (resume == null &&
          !w.completed &&
          w.position > 0 &&
          _courses.containsKey(w.course) &&
          (_data[w.course]?.byId.containsKey(w.id) ?? true)) {
        resume = w;
      }
    }
    // The first two rows animate inside the header. All remaining lessons
    // stay lazy, even when many courses expand into a single scroll view.
    const inline = 2;
    final rows = <(String, int)>[];
    for (final item in visible) {
      final id = item.key;
      rows.add((id, -1));
      if (!wide && _expanded.contains(id)) {
        for (var i = inline; i < (_data[id]?.length ?? 0); i++) {
          rows.add((id, i));
        }
      }
    }
    final hPad = widget.compact ? 8.0 : 16.0;
    final listView = ListView.builder(
      primary: wide || widget.compact ? false : null,
      cacheExtent: wide || _expanded.isEmpty ? 0 : null,
      key: PageStorageKey(
        wide
            ? 'elrc.navigation'
            : widget.compact
                ? 'elrc.sidebar'
                : 'elrc.catalog',
      ),
      padding: EdgeInsets.fromLTRB(
        hPad,
        4,
        hPad,
        widget.compact ? TpTokens.space5 : AppShellMetrics.bottomContentPaddingOf(context),
      ),
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: rows.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.connected && !widget.compact && query.isEmpty && resume != null) ...[
                const SizedBox(height: TpTokens.space1),
                _ContinueCard(
                  watch: resume,
                  number: history.numberOf(resume),
                  onTap: () => _resume(resume!),
                ),
                const SizedBox(height: TpTokens.space2),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                child: visible.isEmpty
                    ? const TpStateCard.empty(title: '没有匹配的课程', compact: true)
                    : Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: TpTokens.space2,
                        children: [
                          Text(
                            '课程列表 · ${visible.length} 门',
                            style: TpTypography.itemMeta(colors),
                          ),
                          if (!widget.compact)
                            Text(
                              widget.connected ? '右滑课次收藏 →' : '上次同步的课程',
                              style: TpTypography.cardMeta(colors),
                            ),
                        ],
                      ),
              ),
            ],
          );
        }
        final (id, i) = rows[index - 1];
        final course = _courses[id]!;
        final entries = _data[id];
        if (i >= 0) {
          return _CardSection(
            key: ValueKey(entries!.ids[i]),
            first: false,
            last: i == entries.length - 1,
            child: _lesson(course, entries, i),
          );
        }
        final expanded = !wide && _expanded.contains(id);
        final selected = wide && _selected == course;
        final count = entries?.length ?? history.lessonCount(id);
        final seen =
            entries?.ids.where((id) => history.lookup(id) != null).length ?? watched[id] ?? 0;
        final body = !expanded
            ? const SizedBox.shrink()
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const TpDivider(),
                  if (entries == null || entries.isEmpty)
                    _status(course)
                  else
                    for (var j = 0; j < entries.length && j < inline; j++)
                      _lesson(course, entries, j),
                ],
              );
        return Padding(
          key: ValueKey(id),
          padding: const EdgeInsets.only(top: TpTokens.space3),
          child: _CardSection(
            first: true,
            last: !expanded || (entries?.length ?? 0) <= inline,
            selected: selected,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _CourseHeading(
                  course: course,
                  wide: wide,
                  selected: selected,
                  expanded: expanded,
                  count: count,
                  seen: seen,
                  onTap: () => _toggle(course, wide),
                  onVisible: widget.compact
                      ? null
                      : () {
                          _visible.add(id);
                          _pending.add(id);
                          _drain();
                        },
                  onHidden: () {
                    _visible.remove(id);
                    _pending.remove(id);
                  },
                ),
                if (MediaQuery.disableAnimationsOf(context))
                  body
                else
                  AnimatedSize(
                    alignment: Alignment.topCenter,
                    duration: TgMotion.base,
                    curve: TgMotion.easeOutQuint,
                    child: body,
                  ),
              ],
            ),
          ),
        );
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (floatingSearch != null)
          TpFloatingSearchInline(
            controller: floatingSearch,
            collapsible: true,
            padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 8),
            hintText: '搜索课程名称或编号',
            onChanged: (_) => setState(() {}),
            onClear: () => setState(() {}),
          )
        else
          Padding(
            padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 8),
            child: TpTextField.search(
              controller: _effectiveQuery,
              hintText: widget.compact ? '搜索课程' : '搜索课程名称或编号',
              onChanged: (_) => setState(() {}),
              onClear: () => setState(() {}),
            ),
          ),
        Expanded(child: listView),
      ],
    );
  }

  Future<void> _resume(ElrcWatch watch) async {
    if (widget.resume case final callback?) {
      callback(watch);
      return;
    }
    final course = _courses[watch.course]!;
    await _expand(course);
    if (!mounted) return;
    final row = _data[watch.course]?.byId[watch.id];
    if (row != null) widget.open(course, row, null);
  }
}
