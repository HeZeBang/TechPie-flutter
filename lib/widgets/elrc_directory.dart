import 'dart:async';
import 'package:flutter/material.dart';
import '../services/elrc_client.dart';
import '../services/elrc_history.dart';
import '../theme/theme.dart';
import 'design_system/design_system.dart';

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
  @override
  State<ElrcDirectory> createState() => _ElrcDirectoryState();
}

class _ElrcDirectoryState extends State<ElrcDirectory> {
  final _query = TextEditingController();
  final _expanded = <String>{};
  final _data = <String, List<ElrcLesson>>{};
  final _errors = <String, ElrcException>{};
  final _fetching = <String>{};
  @override
  void initState() {
    super.initState();
    if (widget.initial case final c?) {
      _expanded.add(courseKey(c));
      unawaited(_expand(c));
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _expand(ElrcCourse course) async {
    final key = courseKey(course);
    if (_data.containsKey(key) || !_fetching.add(key)) return;
    _errors.remove(key);
    try {
      _data[key] = await widget.lessons(course);
    } on ElrcException catch (e) {
      _errors[key] = e;
    } catch (_) {
      _errors[key] = const ElrcException('课次加载失败');
    } finally {
      _fetching.remove(key);
      if (mounted) setState(() {});
    }
  }

  void _toggle(ElrcCourse course) {
    final key = courseKey(course);
    setState(() {
      if (_expanded.remove(key)) {
        widget.onSelected?.call(null);
      } else {
        _expanded.add(key);
        widget.onSelected?.call(course);
        unawaited(_expand(course));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final text = _query.text.trim().toLowerCase();
    final visible = widget.courses.where(
      (c) => '${c.name} ${c.description} ${c.courseNo ?? ""}'.toLowerCase().contains(text),
    );
    return ListenableBuilder(
      listenable: widget.history,
      builder: (context, child) {
        final stars = widget.history.favorites;
        final courses = [
          ...visible.where((c) => stars.contains(courseKey(c))),
          ...visible.where((c) => !stars.contains(courseKey(c))),
        ];
        final rows = <(ElrcCourse, ElrcLesson?)>[];
        for (final c in courses) {
          final id = courseKey(c);
          rows.add((c, null));
          if (_expanded.contains(id)) {
            for (final l in _data[id] ?? const <ElrcLesson>[]) {
              rows.add((c, l));
            }
          }
        }
        return ListView.builder(
          key: PageStorageKey(widget.compact ? 'elrc.sidebar' : 'elrc.catalog'),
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TpCard(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    child: TextField(
                      controller: _query,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: widget.compact ? '搜索课程' : '搜索课程名称或编号',
                        border: InputBorder.none,
                        prefixIcon: const Icon(TpIcons.search, size: 18),
                        suffixIcon: _query.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: '清除搜索',
                                onPressed: () => setState(_query.clear),
                                icon: const Icon(TpIcons.close, size: 18),
                              ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
                    child: Text(
                      courses.isEmpty ? '没有匹配的课程' : '课程列表 · ${courses.length} 门',
                      style: TpTypography.itemMeta(colors),
                    ),
                  ),
                ],
              );
            }
            final (c, l) = rows[index - 1];
            final id = courseKey(c);
            if (l != null) {
              final key = lessonKey(c, l);
              return _LessonRow(
                key: ValueKey(key),
                course: c,
                lesson: l,
                entry: widget.history.lookup(key),
                directory: widget,
                active: key == widget.active,
              );
            }
            final starred = stars.contains(id), expanded = _expanded.contains(id);
            final error = _errors[id];
            return Padding(
              key: ValueKey(id),
              padding: const EdgeInsets.only(top: 5),
              child: TpCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    TpListRow(
                      title: c.name,
                      subtitle: c.description.isEmpty ? c.courseNo : c.description,
                      onTap: () => _toggle(c),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: starred ? '取消收藏' : '收藏课程',
                            icon: Icon(
                              starred ? Icons.star_rounded : Icons.star_outline_rounded,
                              color: starred ? colors.brandInk : colors.textMuted,
                              size: 20,
                            ),
                            onPressed: () => widget.history.star(id),
                          ),
                          AnimatedRotation(
                            turns: expanded ? 0.5 : 0,
                            duration: const Duration(milliseconds: 180),
                            child: Icon(Icons.expand_more, size: 18, color: colors.textMuted),
                          ),
                        ],
                      ),
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 180),
                      child: !expanded
                          ? const SizedBox.shrink()
                          : error != null
                              ? TextButton(
                                  onPressed: error.needsLogin
                                      ? widget.login
                                      : () {
                                          unawaited(_expand(c));
                                          setState(() {});
                                        },
                                  child: Text(
                                    error.needsLogin ? '登录过期，重新登录' : '${error.message} · 重试',
                                  ),
                                )
                              : _fetching.contains(id)
                                  ? const LinearProgressIndicator(minHeight: 2)
                                  : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _LessonRow extends StatefulWidget {
  const _LessonRow({
    super.key,
    required this.course,
    required this.lesson,
    required this.entry,
    required this.directory,
    required this.active,
  });
  final ElrcCourse course;
  final ElrcLesson lesson;
  final ElrcWatch? entry;
  final ElrcDirectory directory;
  final bool active;
  @override
  State<_LessonRow> createState() => _LessonRowState();
}

class _LessonRowState extends State<_LessonRow> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _schedule();
    widget.directory.generation?.addListener(_schedule);
  }

  @override
  void didUpdateWidget(_LessonRow old) {
    super.didUpdateWidget(old);
    if (old.directory.generation != widget.directory.generation) {
      old.directory.generation?.removeListener(_schedule);
      widget.directory.generation?.addListener(_schedule);
    }
    if (old.directory.materials != widget.directory.materials) _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final load = widget.directory.preload;
    if (load == null) return;
    _timer = Timer(const Duration(milliseconds: 250), () async {
      try {
        await load(widget.course, widget.lesson);
      } catch (_) {/* Optional in the catalogue. */}
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.directory.generation?.removeListener(_schedule);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.course, l = widget.lesson, d = widget.directory, entry = widget.entry;
    final colors = context.tpColors;
    Widget summary() {
      final text = d.summary?.call(c, l)?.trim();
      if (text == null || text.isEmpty) return const SizedBox.shrink();
      return Tooltip(
        message: text,
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TpTypography.itemMeta(colors),
        ),
      );
    }

    return Material(
      color: widget.active ? colors.brandInk.withValues(alpha: .08) : Colors.transparent,
      child: InkWell(
        onTap: () => d.open(c, l, null),
        child: Padding(
          padding: EdgeInsets.fromLTRB(d.compact ? 10 : 24, 12, 12, 10),
          child: Row(
            children: [
              Icon(
                widget.active ? Icons.equalizer_rounded : Icons.play_circle_outline_rounded,
                color: colors.brandInk,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      elrcDate(l),
                      style: TpTypography.itemTitle(colors),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (d.materials case final source?)
                      ListenableBuilder(listenable: source, builder: (_, __) => summary())
                    else
                      summary(),
                    if (entry != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        '${entry.completed ? "已播完" : "上次 ${elrcTime(entry.position)}"} · 已看 ${(entry.progress * 100).round()}%',
                        style: TpTypography.itemMeta(colors),
                      ),
                      const SizedBox(height: 5),
                      LinearProgressIndicator(
                        value: entry.progress,
                        minHeight: 3,
                        borderRadius: BorderRadius.circular(3),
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
