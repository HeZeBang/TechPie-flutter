import 'dart:async';

import 'package:flutter/material.dart';

import '../services/elrc_client.dart';
import '../services/elrc_study.dart';
import '../theme/theme.dart';
import 'design_system/tp_card.dart';

class ElrcStudySearchPage extends StatefulWidget {
  const ElrcStudySearchPage({
    super.key,
    required this.store,
    required this.courses,
    required this.selected,
    required this.lessons,
  });
  final ElrcStudyStore store;
  final List<ElrcCourse> courses;
  final ElrcCourse? selected;
  final Future<List<ElrcLesson>> Function(ElrcCourse) lessons;
  @override
  State<ElrcStudySearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<ElrcStudySearchPage> {
  late ElrcCourse? _selected = widget.courses.contains(widget.selected) ? widget.selected : null;
  final _search = TextEditingController();
  final _matches = <ElrcStudyHit>[];
  List<ElrcLesson> _lessons = const [];
  ElrcStudyIndex? _index;
  Timer? _delay;
  ElrcBatchProgress? _progress;
  String? _info;
  int _generation = 0;
  int _query = 0;
  bool _running = false;
  bool _cancelled = false;
  bool _opening = false;
  bool _searching = false;
  bool _retry = false;

  @override
  void initState() {
    super.initState();
    unawaited(_select(_selected));
  }

  @override
  void dispose() {
    _cancelled = true;
    _generation++;
    _query++;
    _delay?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _select(ElrcCourse? course) async {
    final token = ++_generation;
    _query++;
    _delay?.cancel();
    setState(() {
      _selected = course;
      _lessons = const [];
      _progress = null;
      _info = null;
      _retry = false;
      _index = null;
      _matches.clear();
    });
    try {
      final lessons = course == null ? null : await widget.lessons(course);
      if (token != _generation) return;
      final index =
          await widget.store.index(course == null ? widget.courses : [course], lessons: lessons);
      if (!mounted || token != _generation) return;
      setState(() {
        _lessons = lessons ?? const [];
        _index = index;
      });
      _queueSearch();
    } on Object catch (error) {
      if (!mounted || token != _generation) return;
      setState(() {
        _info = error is ElrcException
            ? error.issue?.guidance ?? (error.needsLogin ? '登录已过期，请返回课程目录刷新。' : '课次读取失败')
            : '读取课次或本地缓存失败';
        _retry = true;
      });
    }
  }

  void _queueSearch() {
    final q = ++_query;
    _delay?.cancel();
    final query = _search.text.trim();
    final index = _index;
    setState(() {
      _matches.clear();
      _searching = query.isNotEmpty && index != null;
    });
    if (!_searching || index == null) return;
    _delay = Timer(const Duration(milliseconds: 190), () => unawaited(_find(query, index, q)));
  }

  Future<void> _find(String query, ElrcStudyIndex index, int q) async {
    bool stale() => q != _query || !mounted;
    try {
      await for (final hit in widget.store.search(index, query, cancelled: stale)) {
        if (stale()) return;
        _matches.add(hit);
        if (_matches.length == 1 || _matches.length % 50 == 0) setState(() {});
      }
    } on Object {
      if (!stale()) setState(() => _info = '本地检索失败，请重新选择课程');
    } finally {
      if (!stale()) setState(() => _searching = false);
    }
  }

  Future<void> _cache() async {
    final course = _selected;
    if (course == null || _running || _lessons.isEmpty) return;
    setState(() {
      _running = true;
      _cancelled = false;
      _info = null;
      _progress = ElrcBatchProgress(0, _lessons.length, 0);
    });
    try {
      await for (final state
          in widget.store.cacheCourse(course, _lessons, cancelled: () => _cancelled)) {
        if (!mounted) return;
        setState(() => _progress = state);
      }
      if (!mounted) return;
      final index = await widget.store.index([course], lessons: _lessons);
      if (!mounted) return;
      final progress = _progress!;
      setState(() {
        _index = index;
        if (_cancelled) {
          _info = '已取消，可继续缓存剩余课次';
        } else if (widget.store.needsLogin) {
          _info = '登录已过期，请返回课程目录刷新。已缓存资料仍可检索。';
        } else if ((widget.store.pageIssue ?? progress.issue) case final failure?) {
          _info = failure.guidance;
        } else if (progress.unavailable) {
          _info = ElrcStudyStore.missingConfig;
        } else if (progress.partialConfig) {
          _info = ElrcStudyStore.partialConfig;
        } else if (progress.errors > 0) {
          _info = '${progress.errors} 节未缓存完整，请重试';
        } else if (index.completeCount < _lessons.length) {
          _info = '缓存中断，可继续缓存剩余课次';
        } else {
          _info = '本课程资料已缓存';
        }
      });
      _queueSearch();
    } on Object {
      if (mounted) setState(() => _info = '缓存中断，可继续缓存剩余课次');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _open(ElrcStudyHit hit) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final lessons = _selected == hit.course ? _lessons : await widget.lessons(hit.course);
      final lesson = hit.resolve(lessons);
      if (!mounted || widget.store.closed) return;
      if (lesson == null) {
        setState(() => _info = '该课次当前不可用');
      } else {
        Navigator.of(context).pop((hit.course, lesson, hit.time));
      }
    } on Object {
      if (mounted) setState(() => _info = '暂时无法打开课次，请稍后重试');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Widget _scope() {
    final colors = context.tpColors;
    final index = _index;
    final ready = index != null &&
        _selected != null &&
        _lessons.isNotEmpty &&
        index.completeCount < _lessons.length;
    return TpCard(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonHideUnderline(
            child: DropdownButton<ElrcCourse>(
              value: _selected,
              isExpanded: true,
              hint: Text('全部课程', style: TpTypography.cardTitle(colors)),
              items: [
                const DropdownMenuItem(child: Text('全部课程')),
                for (final course in widget.courses)
                  DropdownMenuItem(
                    value: course,
                    child: Text(
                      [course.name, course.description].where((s) => s.isNotEmpty).join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _running || _opening ? null : (c) => unawaited(_select(c)),
            ),
          ),
          if (index == null && !_retry) const LinearProgressIndicator(minHeight: 2),
          if (index != null)
            Text(
              _selected == null
                  ? '仅检索本机资料和书签。${index.courseCount} 门课已缓存，${index.completeCount} 节完整，${index.partialCount} 节部分。选择课程可补全资料。'
                  : '已缓存 ${index.completeCount} / ${_lessons.length} 节，另有 ${index.partialCount} 节部分资料。仅检索已缓存内容和书签。',
              style: TpTypography.itemMeta(colors),
            ),
          if (_running)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: LinearProgressIndicator(value: _progress!.done / _progress!.total),
            ),
          if (_running || ready || _retry)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: Icon(
                  _running ? Icons.stop_circle_outlined : Icons.cloud_download_outlined,
                  size: 18,
                ),
                onPressed: _running
                    ? (_cancelled ? null : () => setState(() => _cancelled = true))
                    : _retry
                        ? () => unawaited(_select(_selected))
                        : () => unawaited(_cache()),
                label: Text(
                  _running
                      ? '${_progress!.done} / ${_progress!.total} · ${_cancelled ? '正在取消' : '取消缓存'}'
                      : _retry
                          ? '重试'
                          : (_progress?.errors ?? 0) > 0
                              ? '重试未完成的课次'
                              : '缓存本课程全部 AI 资料',
                ),
              ),
            ),
          if (_info != null) Text(_info!, style: TpTypography.itemMeta(colors)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: AppBar(title: const Text('检索学习资料')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 850),
            child: CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _search,
                          onChanged: (_) => _queueSearch(),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: colors.surface,
                            prefixIcon: const Icon(Icons.search),
                            hintText: '搜索概要、要点、语音、PPT 和书签',
                            border: OutlineInputBorder(
                              borderSide: BorderSide.none,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            suffixIcon: _search.text.isEmpty
                                ? null
                                : IconButton(
                                    icon: const Icon(Icons.close),
                                    tooltip: '清空搜索',
                                    onPressed: () {
                                      _search.clear();
                                      _queueSearch();
                                    },
                                  ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        _scope(),
                        const SizedBox(height: 14),
                        if (_searching || _opening) const LinearProgressIndicator(minHeight: 2),
                        if (_search.text.trim().isNotEmpty && !_searching && _index != null)
                          Text(
                            _matches.isEmpty ? '已缓存的资料中没有匹配结果' : '找到 ${_matches.length} 条结果',
                            style: TpTypography.cardMeta(colors),
                          ),
                      ],
                    ),
                  ),
                ),
                SliverList.builder(
                  itemCount: _matches.length,
                  itemBuilder: (_, i) {
                    final item = _matches[i];
                    final start =
                        item.text.toLowerCase().indexOf(_search.text.trim().toLowerCase());
                    final body = start > 32 ? '…${item.text.substring(start - 24)}' : item.text;
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                      child: TpCard(
                        onTap: () => unawaited(_open(item)),
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${item.course.name} · ${item.lessonTitle}',
                              style: TpTypography.cardMeta(colors),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${studyClock(item.time)} · ${item.kind}',
                              style: TpTypography.badge(colors.brandInk),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              body,
                              style: TpTypography.itemTitle(colors),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
