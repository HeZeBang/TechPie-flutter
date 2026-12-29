import 'dart:async';

import 'package:flutter/material.dart';

import '../services/elrc_client.dart';
import '../services/elrc_history.dart';
import '../theme/theme.dart';
import 'design_system/design_system.dart';
import 'elrc_directory_swipe.dart';

part 'elrc_directory_timeline.dart';

typedef ElrcOpenLesson = void Function(ElrcCourse, ElrcLesson, Duration?);
typedef ElrcListLessons = Future<List<ElrcLesson>> Function(ElrcCourse);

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
    this.initial,
    this.active,
    this.onSelected,
    this.summary,
    this.preload,
    this.materials,
    this.generation,
    this.login,
    this.resume,
  });
  final List<ElrcCourse> courses;
  final ElrcHistory history;
  final ElrcListLessons lessons;
  final ElrcOpenLesson open;
  final ElrcCourse? initial;
  final String? active;
  final bool compact;
  final ValueChanged<ElrcCourse?>? onSelected;
  final String? Function(ElrcCourse, ElrcLesson)? summary;
  final Future<void> Function(ElrcCourse, ElrcLesson)? preload;
  final Listenable? materials;
  final Listenable? generation;
  final VoidCallback? login;
  final ValueChanged<ElrcWatch>? resume;
  @override
  State<ElrcDirectory> createState() => _ElrcDirectoryState();
}

class _ElrcDirectoryState extends State<ElrcDirectory> {
  final _query = TextEditingController();
  ElrcCourse? _selected;
  final _expanded = <String>{};
  final _data = <String, ElrcCourseLessons>{};
  final _errors = <String, ElrcException>{};
  final _fetching = <String>{};
  final _pending = <String, ElrcCourse>{};
  int _background = 0;
  late final _courses = {for (final c in widget.courses) courseKey(c): c};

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
    while (mounted && _pending.isNotEmpty && _background < 2) {
      final id = _pending.keys.first;
      final c = _pending.remove(id)!;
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
    if (_data.containsKey(key) || !_fetching.add(key)) return;
    _errors.remove(key);
    try {
      final list = await widget.lessons(course);
      if (!mounted) return;
      _data[key] = widget.history.catalogue(course, list);
    } on ElrcException catch (e) {
      if (e.message == '这门课程暂无录播课次') {
        if (mounted) _data[key] = widget.history.catalogue(course, const []);
      } else {
        _errors[key] = e;
      }
    } catch (_) {
      _errors[key] = const ElrcException('课次加载失败');
    } finally {
      _fetching.remove(key);
      if (mounted) setState(() {});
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
          if (!widget.compact && box.maxWidth >= 980) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: box.maxWidth * .34, child: _catalog(context, true)),
                VerticalDivider(width: 1, color: context.tpColors.divider),
                Expanded(child: _details(context)),
              ],
            );
          }
          return TpPageBody(child: _catalog(context, false));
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
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 116),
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
    return const TpSkeletonList(showLeadingAvatar: true, lineCount: 1);
  }

  Widget _catalog(BuildContext context, bool wide) {
    final colors = context.tpColors;
    final query = _query.text.trim().toLowerCase();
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
    return ListView.builder(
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
        widget.compact ? 8 : 16,
        12,
        widget.compact ? 8 : 16,
        widget.compact ? 24 : 116,
      ),
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: rows.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _query,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: widget.compact ? '搜索课程' : '搜索课程名称或编号',
                  prefixIcon: const Icon(TpIcons.search, size: TpTokens.iconS),
                  suffixIcon: _query.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          onPressed: () => setState(_query.clear),
                          icon: const Icon(TpIcons.close, size: TpTokens.iconS),
                        ),
                ),
              ),
              if (!widget.compact && query.isEmpty && resume != null) ...[
                const SizedBox(height: TpTokens.space3),
                _ContinueCard(
                  watch: resume,
                  number: history.numberOf(resume),
                  onTap: () => _resume(resume!),
                ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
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
                            Text('右滑课次收藏 →', style: TpTypography.cardMeta(colors)),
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
                  Divider(height: 1, color: colors.divider),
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
                          _pending[id] = course;
                          _drain();
                        },
                  onHidden: () => _pending.remove(id),
                ),
                if (MediaQuery.disableAnimationsOf(context))
                  body
                else
                  AnimatedSize(
                    alignment: Alignment.topCenter,
                    duration: TpTokens.durationNormal,
                    curve: Curves.easeOutCubic,
                    child: body,
                  ),
              ],
            ),
          ),
        );
      },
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
