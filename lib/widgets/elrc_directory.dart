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
  ElrcCourse? _selected;
  final _full = <String>{};
  final _expanded = <String>{};
  final _data = <String, List<ElrcLesson>>{};
  final _errors = <String, ElrcException>{};
  final _fetching = <String>{};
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

  void _toggle(ElrcCourse course, bool wide) {
    final key = courseKey(course);
    setState(() {
      if (!wide && _expanded.remove(key)) {
        _selected = null;
        widget.onSelected?.call(null);
      } else {
        _selected = course;
        _expanded.add(key);
        widget.onSelected?.call(course);
        unawaited(_expand(course));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        if (!widget.compact && box.maxWidth >= 980) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: box.maxWidth * .34, child: _catalog(context, true)),
              const VerticalDivider(width: 1),
              Expanded(child: _details(context)),
            ],
          );
        }
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: TpTokens.singleColumnMaxWidth),
            child: _catalog(context, false),
          ),
        );
      },
    );
  }

  Widget _lesson(ElrcCourse c, ElrcLesson l) {
    final key = lessonKey(c, l);
    return _LessonRow(
      key: ValueKey(key),
      course: c,
      lesson: l,
      entry: widget.history.lookup(key),
      directory: widget,
      active: key == widget.active,
      full: _full.contains(key),
      toggle: () => setState(() {
        if (!_full.remove(key)) _full.add(key);
      }),
    );
  }

  Widget _details(BuildContext context) {
    final c = _selected;
    final colors = context.tpColors;
    if (c == null) {
      return Center(child: Text('选择左侧课程查看课次和简介', style: TpTypography.itemMeta(colors)));
    }
    final id = courseKey(c);
    final lessons = _data[id];
    return ListenableBuilder(
      listenable: widget.history,
      builder: (context, _) => ListView.builder(
        key: PageStorageKey('elrc.details.$id'),
        primary: false,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 116),
        itemCount: (lessons?.length ?? 0) + 1,
        itemBuilder: (context, i) {
          if (i > 0) {
            return Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TpCard(padding: EdgeInsets.zero, child: _lesson(c, lessons![i - 1])),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(c.name, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              if (lessons == null)
                _status(c)
              else
                Text(
                  lessons.isEmpty ? '暂无课次' : '共 ${lessons.length} 个课次',
                  style: TpTypography.itemMeta(colors),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _status(ElrcCourse c) {
    final id = courseKey(c);
    final error = _errors[id];
    return error != null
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
            : const SizedBox.shrink();
  }

  Widget _catalog(BuildContext context, bool wide) {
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
          if (!wide && _expanded.contains(id)) {
            for (final l in _data[id] ?? const <ElrcLesson>[]) {
              rows.add((c, l));
            }
          }
        }
        return ListView.builder(
          primary: wide ? false : null,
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
              return _lesson(c, l);
            }
            final starred = stars.contains(id), expanded = _expanded.contains(id);
            final selected = wide && _selected != null && courseKey(_selected!) == id;
            return Padding(
              key: ValueKey(id),
              padding: const EdgeInsets.only(top: 5),
              child: TpCard(
                borderColor: selected ? colors.brandInk : null,
                borderWidth: selected ? 1.5 : .75,
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    TpListRow(
                      title: c.name,
                      subtitle: c.description.isEmpty ? c.courseNo : c.description,
                      onTap: () => _toggle(c, wide),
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
                          if (wide)
                            Icon(
                              Icons.chevron_right,
                              size: 18,
                              color: selected ? colors.brandInk : colors.textMuted,
                            )
                          else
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
                      child: wide || !expanded ? const SizedBox.shrink() : _status(c),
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
    required this.full,
    required this.toggle,
  });
  final ElrcCourse course;
  final ElrcLesson lesson;
  final ElrcWatch? entry;
  final ElrcDirectory directory;
  final bool active;
  final bool full;
  final VoidCallback toggle;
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
      return LayoutBuilder(
        builder: (context, box) {
          final style = TpTypography.itemMeta(colors).copyWith(height: 1.55);
          final painter = TextPainter(
            text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            locale: Localizations.maybeLocaleOf(context),
            maxLines: 3,
            ellipsis: '…',
          )..layout(maxWidth: box.maxWidth);
          final long = painter.didExceedMaxLines;
          painter.dispose();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              Text(
                text,
                maxLines: widget.full ? null : 3,
                overflow: widget.full ? TextOverflow.visible : TextOverflow.ellipsis,
                style: style,
              ),
              if (long)
                TextButton(onPressed: widget.toggle, child: Text(widget.full ? '收起' : '展开全文')),
            ],
          );
        },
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
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(elrcDate(l), style: TpTypography.itemTitle(colors)),
                        if (entry != null)
                          Text(
                            '${entry.completed ? "已播完" : "上次 ${elrcTime(entry.position)}"} · 已看 ${(entry.progress * 100).round()}%',
                            style: TpTypography.itemMeta(colors),
                          ),
                      ],
                    ),
                    if (entry != null) ...[
                      const SizedBox(height: 5),
                      LinearProgressIndicator(
                        value: entry.progress,
                        minHeight: 3,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ],
                    if (d.materials case final source?)
                      ListenableBuilder(listenable: source, builder: (_, __) => summary())
                    else
                      summary(),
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
