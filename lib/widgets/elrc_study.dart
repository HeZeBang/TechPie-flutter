import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/elrc_client.dart';
import '../services/elrc_study.dart';
import '../theme/theme.dart';
import 'adaptive_feedback.dart';
import 'adaptive_text_input_dialog.dart';
import 'design_system/tp_card.dart';
import 'design_system/tp_segmented_control.dart';
import 'elrc_study_captions.dart';

export 'elrc_study_captions.dart' show ElrcStudyCaptions;
export 'elrc_study_search.dart' show ElrcStudySearchPage;

Future<void> showElrcBookmarkEditor(
  BuildContext context, {
  required ElrcStudyStore store,
  required ElrcCourse course,
  required ElrcLesson lesson,
  required Duration position,
}) async {
  final prior = store.bookmarks(course, lesson).where((b) => b.time == position).firstOrNull;
  final text = await showAdaptiveTextInputDialog(
    context: context,
    title: '${prior == null ? '添加' : '编辑'}书签 · ${studyClock(position)}',
    fieldLabel: '备注',
    confirmLabel: '保存',
    initialValue: prior?.note ?? '',
    hintText: '例如「复习这个证明」',
    trimResult: true,
    allowEmpty: true,
  );
  if (text == null || store.closed) return;
  await store.saveBookmark(course, lesson, position, text.trim().isEmpty ? '时间书签' : text.trim());
  if (context.mounted) {
    showAdaptiveFeedback(context: context, message: store.writeError ? '书签暂时无法保存到设备' : '书签已保存');
  }
}

/// Retained only by this lesson's player while PiP removes the panel.
class ElrcStudyPanelSession {
  _Tab _tab = _Tab.knowledge;
  TextEditingValue? _search;
  final _expandedSlides = <Duration>{};
}

class ElrcStudyPanel extends StatefulWidget {
  const ElrcStudyPanel({
    super.key,
    required this.store,
    required this.course,
    required this.lesson,
    required this.position,
    required this.seek,
    this.compact = false,
    this.session,
  });
  final ElrcStudyStore store;
  final ElrcCourse course;
  final ElrcLesson lesson;
  final Duration position;
  final ValueChanged<Duration> seek;
  final bool compact;
  final ElrcStudyPanelSession? session;

  @override
  State<ElrcStudyPanel> createState() => _ElrcStudyPanelState();
}

enum _Tab { knowledge, speech, ppt, notes }

class _ElrcStudyPanelState extends State<ElrcStudyPanel> {
  ElrcStudyStore get _store => widget.store;
  ElrcCourse get _course => widget.course;
  ElrcLesson get _lesson => widget.lesson;
  ElrcStudyData get _data => _store.data(_course, _lesson);
  List<ElrcBookmark> get _notes => _store.bookmarks(_course, _lesson);
  bool get _following => _store.settings.follow;
  bool get _compact => widget.compact;

  final _search = TextEditingController();
  final _collapsed = <ElrcStudyMark>{};
  final _scroll = ScrollController(keepScrollOffset: false);
  final _center = GlobalKey();
  final _activeKey = GlobalKey();
  String _query = '';
  bool _searching = false;
  _Tab _tab = _Tab.knowledge;
  List<ElrcTimed>? _rows;
  ElrcStudyData? _previous;
  List<ElrcBookmark>? _previousNotes;
  late String _source;
  int _anchor = -1;
  int _revision = 0;
  int _focus = -1;
  bool _manual = false;
  Timer? _resume;
  bool _summaryMatch = false;
  bool _searchSummaryOpen = true;

  @override
  void initState() {
    super.initState();
    final session = widget.session;
    if (session != null &&
        (!_compact || session._tab == _Tab.ppt || session._tab == _Tab.knowledge)) {
      _tab = session._tab;
      if (session._search case final value?) {
        _search.value = value;
        _query = value.text.trim().toLowerCase();
        _searching = true;
      }
    }
    _listen(_store);
  }

  void _listen(ElrcStudyStore store) {
    _source = store.source;
    store.addListener(_updated);
    store.settings.addListener(_updated);
  }

  void _unlisten(ElrcStudyStore store) {
    store.removeListener(_updated);
    store.settings.removeListener(_updated);
  }

  void _updated() {
    if (!mounted) return;
    if (_source != _store.source) {
      _source = _store.source;
      _resetRows();
    }
    if (_tab == _Tab.ppt) _requestSlides();
    setState(() {});
  }

  void _requestSlides() {
    if (_data.slides.isNotEmpty &&
        !_store.busy(_course, _lesson) &&
        !_store.failed(_course, _lesson).contains(ElrcStudyKind.ppt)) {
      unawaited(_store.refreshSlides(_course, _lesson));
    }
  }

  @override
  void didUpdateWidget(ElrcStudyPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_store != oldWidget.store) {
      _unlisten(oldWidget.store);
      _listen(_store);
    }
    if (_lesson != oldWidget.lesson || _store != oldWidget.store) {
      _search.clear();
      _query = '';
      _searching = false;
      _collapsed.clear();
      _resetRows();
    } else if (oldWidget.compact != _compact) {
      if (_compact && _tab != _Tab.ppt) _tab = _Tab.knowledge;
      _resetRows();
    }
  }

  @override
  void dispose() {
    final session = widget.session;
    if (session != null) {
      session._tab = _tab;
      session._search = _searching ? _search.value : null;
    }
    _unlisten(_store);
    _resume?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _resetRows() {
    _searchSummaryOpen = true;
    _rows = null;
    _anchor = -1;
    _focus = -1;
    _revision++;
  }

  List<ElrcTimed> _items() {
    final data = _data;
    final notes = _notes;
    if (_previous == data && _previousNotes == notes && _rows != null) return _rows!;
    _previous = data;
    _previousNotes = notes;
    _summaryMatch = false;
    if (_query.isNotEmpty) {
      bool match(String s) => s.toLowerCase().contains(_query);
      _summaryMatch = !_compact && (match(data.summary) || data.keywords.any(match));
      return _rows = <ElrcTimed>[
        for (final mark in data.marks)
          if (mark.matches(_query)) mark,
        if (!_compact)
          for (final cue in data.speech)
            if (cue.lines.values.any(match)) cue,
        for (final slide in data.slides)
          if (match(slide.ocr) || match(slide.description)) slide,
        if (!_compact)
          for (final note in notes)
            if (match(note.note)) note,
      ]..sort((a, b) => a.time.compareTo(b.time));
    }
    return _rows = switch (_tab) {
      _Tab.knowledge => <ElrcTimed>[
          for (final chapter in data.chapters) ...[
            chapter,
            if (!_collapsed.contains(chapter)) ...chapter.children,
          ],
        ],
      _Tab.speech => data.speech,
      _Tab.ppt => data.slides,
      _Tab.notes => notes,
    };
  }

  void _select(_Tab tab) {
    setState(() {
      _tab = tab;
      _query = '';
      _search.clear();
      _searching = false;
      _resetRows();
    });
    if (tab == _Tab.ppt) _requestSlides();
  }

  void _locate() {
    _manual = false;
    _resume?.cancel();
    setState(() {
      if (_searching) {
        _query = '';
        _search.clear();
        _searching = false;
        _rows = null;
      }
      final item = studyIndexAt(_items(), widget.position);
      _jump(item);
    });
  }

  // Anchor the two lazy slivers on the requested item. Unlike approximate
  // pixel offsets this works for distant cues and variable-height PPT cards.
  void _jump(int index) {
    _focus = index;
    _anchor = index;
    _revision++;
  }

  void _pauseFollow() {
    _manual = true;
    _resume?.cancel();
    _resume = Timer(const Duration(seconds: 5), () {
      if (mounted) _manual = false;
    });
  }

  void _follow(int index) {
    if (_focus == index) return;
    final first = _focus < 0;
    _focus = index;
    if (!_following || _manual || _searching || index < 0) return;
    if (first && index == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _focus != index || _manual || !_following || _searching) return;
      final ctx = _activeKey.currentContext;
      if (ctx != null) {
        unawaited(
          Scrollable.ensureVisible(
            ctx,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 230),
            curve: Curves.easeOut,
            alignment: 0.16,
          ),
        );
      } else {
        setState(() => _jump(index));
      }
    });
  }

  Widget _summary() {
    final colors = context.tpColors;
    final data = _data;
    final open = _summaryMatch ? _searchSummaryOpen : _store.settings.summaryExpanded;
    if (_compact ||
        (data.summary.isEmpty && data.keywords.isEmpty) ||
        (_query.isNotEmpty && !_summaryMatch)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      child: TpCard(
        borderColor: colors.divider,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              expanded: open,
              button: true,
              child: InkWell(
                onTap: () {
                  if (_summaryMatch) {
                    setState(() => _searchSummaryOpen = !open);
                  } else {
                    _store.settings.summaryExpanded = !open;
                  }
                },
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.only(left: 14, right: 6),
                  child: Row(
                    children: [
                      Expanded(child: Text('本节概要', style: TpTypography.cardTitle(colors))),
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Icon(open ? Icons.expand_less : Icons.expand_more, size: 20),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            AnimatedSize(
              alignment: Alignment.topLeft,
              duration: const Duration(milliseconds: 180),
              child: !open
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (data.summary.isNotEmpty)
                            ElrcStudyText(
                              data.summary,
                              style: TpTypography.itemMeta(colors).copyWith(
                                fontSize: 14,
                                height: 1.6,
                                color: colors.textSecondary,
                              ),
                            ),
                          if (data.keywords.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final word in data.keywords)
                                    InkWell(
                                      onTap: () {
                                        _search.text = word;
                                        setState(() {
                                          _searching = true;
                                          _query = word.toLowerCase();
                                          _resetRows();
                                        });
                                      },
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: colors.brandSoft,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 9,
                                            vertical: 6,
                                          ),
                                          child: Text(
                                            word,
                                            style: TpTypography.badge(colors.brandInk),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(ElrcTimed item, bool active) {
    final colors = context.tpColors;
    final nested = item is ElrcStudyMark && item.subpoint;
    final style = TpTypography.itemTitle(colors).copyWith(
      fontSize: nested ? 13 : 14,
      color: active ? colors.brandInk : colors.textPrimary,
    );
    final detail = TpTypography.itemMeta(colors).copyWith(color: colors.textSecondary);
    final text = switch (item) {
      ElrcStudyMark() => item.title,
      ElrcSpeech() => item.lines['source'] ?? item.lines.values.first,
      ElrcSlide() => 'PPT · ${_data.slides.indexOf(item) + 1}',
      ElrcBookmark() => item.note,
      _ => '',
    };
    return Material(
      color: active ? colors.brandSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => widget.seek(item.time),
        child: Padding(
          padding: EdgeInsets.fromLTRB(nested ? 22 : 10, 10, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    studyClock(item.time),
                    style: TpTypography.cardMeta(colors).copyWith(color: colors.brandInk),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: ElrcStudyText(text, style: style)),
                  if (item is ElrcStudyMark && item.children.isNotEmpty && _query.isEmpty)
                    _button(_collapsed.contains(item) ? '展开子要点' : '收起子要点',
                        _collapsed.contains(item) ? Icons.expand_more : Icons.expand_less, () {
                      _pauseFollow();
                      setState(() {
                        if (!_collapsed.add(item)) _collapsed.remove(item);
                        _rows = null;
                      });
                    }),
                  if (item is ElrcBookmark)
                    PopupMenuButton<String>(
                      tooltip: '管理书签',
                      onSelected: (action) {
                        if (action == 'edit') {
                          unawaited(
                            showElrcBookmarkEditor(
                              context,
                              store: _store,
                              course: _course,
                              lesson: _lesson,
                              position: item.time,
                            ),
                          );
                        } else {
                          unawaited(_store.saveBookmark(_course, _lesson, item.time, null));
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'edit', child: Text('编辑书签')),
                        PopupMenuItem(value: 'delete', child: Text('删除书签')),
                      ],
                    ),
                ],
              ),
              if (item is ElrcStudyMark && item.text.isNotEmpty)
                ElrcStudyText(item.text, style: detail),
              if (item is ElrcSpeech)
                for (final line in item.lines.values.toSet())
                  if (line != text) ElrcStudyText(line, style: detail),
              if (item is ElrcSlide) ...[
                if (item.image != null)
                  _SlideImage(
                    key: ObjectKey(item),
                    image: () => _store.slideImage(item.image!),
                    retry: () => unawaited(_store.refreshSlides(_course, _lesson, force: true)),
                  ),
                if (item.description.isNotEmpty) ElrcStudyText(item.description, style: detail),
                if (item.ocr.isNotEmpty)
                  ExpansionTile(
                    title: Text('识别文字', style: detail),
                    tilePadding: EdgeInsets.zero,
                    initiallyExpanded: _query.isNotEmpty ||
                        widget.session?._expandedSlides.contains(item.time) == true,
                    onExpansionChanged: (expanded) {
                      // A search opens matching text without changing the user's choice.
                      if (_query.isNotEmpty) return;
                      if (expanded) {
                        widget.session?._expandedSlides.add(item.time);
                      } else {
                        widget.session?._expandedSlides.remove(item.time);
                      }
                    },
                    children: [ElrcStudyText(item.ocr, style: detail)],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _button(String tooltip, IconData icon, VoidCallback action) {
    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon, size: 19),
      color: context.tpColors.textSecondary,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      onPressed: action,
    );
  }

  Widget _playbackAction(
    String label,
    String tooltip,
    IconData icon,
    VoidCallback action, {
    bool? selected,
  }) {
    final colors = context.tpColors;
    return Semantics(
      toggled: selected,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: TextButton.icon(
          onPressed: action,
          style: TextButton.styleFrom(
            backgroundColor: selected == true ? colors.brandSoft : null,
            foregroundColor: selected == true ? colors.brandInk : colors.textSecondary,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 36),
          ),
          icon: Icon(icon, size: 18),
          label: Text(label, semanticsLabel: tooltip),
        ),
      ),
    );
  }

  Widget _tools(double width) {
    final tabs = _compact ? const [_Tab.knowledge, _Tab.ppt] : _Tab.values;
    final colors = context.tpColors;
    final font = MediaQuery.textScalerOf(context).scale(14);
    final notes = _tab == _Tab.notes;
    final short = width < 200 + 10 * font + (notes ? 40 : 0);
    final searchButton = _button(
      _searching ? '关闭搜索' : '搜索学习资料',
      _searching ? Icons.close : Icons.search,
      () {
        if (_searching) {
          _select(_tab);
        } else {
          setState(() => _searching = true);
        }
      },
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(7, 6, 7, 3),
      child: _searching
          ? Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    autofocus: true,
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: '搜索学习资料',
                      border: InputBorder.none,
                    ),
                    onChanged: (value) => setState(() {
                      _query = value.trim().toLowerCase();
                      _resetRows();
                    }),
                  ),
                ),
                searchButton,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: (width - 14).clamp(tabs.length * (4 * font + 12), double.infinity),
                    child: TpSegmentedControl(
                      height: font * 1.5 + 17,
                      value: tabs.indexOf(_tab),
                      segments:
                          _compact ? const ['知识要点', 'PPT'] : const ['知识要点', '语音文本', 'PPT', '书签'],
                      onChanged: (i) => _select(tabs[i]),
                    ),
                  ),
                ),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (width >= 150 + 8 * font + (notes ? 40 : 0))
                      Text('  ${_items().length} 条', style: TpTypography.cardMeta(colors)),
                    if (!_compact && _tab == _Tab.notes)
                      _button(
                        '添加时间书签',
                        Icons.bookmark_add_outlined,
                        () => unawaited(
                          showElrcBookmarkEditor(
                            context,
                            store: _store,
                            course: _course,
                            lesson: _lesson,
                            position: widget.position,
                          ),
                        ),
                      ),
                    _playbackAction(
                      short ? '跟随' : '跟随播放',
                      _following ? '暂停跟随播放' : '跟随播放',
                      _following ? Icons.play_circle : Icons.play_circle_outline,
                      () {
                        _store.settings.follow = !_following;
                        if (_following) _locate();
                      },
                      selected: _following,
                    ),
                    _playbackAction(short ? '当前' : '定位当前', '定位当前时间', Icons.gps_fixed, _locate),
                    searchButton,
                  ],
                ),
              ],
            ),
    );
  }

  Widget _status(bool noRows) {
    final waiting = _store.busy(_course, _lesson);
    final failed = _store.failed(_course, _lesson);
    final issue = _store.issue(_course, _lesson);
    final String message;
    if (_store.needsLogin && !_data.complete) {
      message = '登录已过期，请返回课程目录刷新。已缓存资料仍可查看。';
    } else if (issue != null) {
      message = issue.guidance;
    } else if (_store.writeError) {
      message = '资料暂时无法保存到设备';
    } else if (_tab == _Tab.notes && _query.isEmpty) {
      message = noRows ? '在想回看的位置添加时间书签' : '';
    } else if (failed.isNotEmpty) {
      message = '部分资料读取失败';
    } else if (_store.unavailable(_course, _lesson) && !waiting) {
      message = _store.missingAll(_course, _lesson)
          ? ElrcStudyStore.missingConfig
          : ElrcStudyStore.partialConfig;
    } else if (waiting) {
      message = noRows ? '正在读取学习资料…' : '';
    } else if (noRows) {
      message = _query.isNotEmpty
          ? '没有匹配的条目'
          : !_data.hasMaterial
              ? '学校暂未提供本节课的 AI 相关资料。'
              : '学校暂未提供这类资料';
    } else {
      message = '';
    }
    if (message.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(message, style: TpTypography.itemMeta(context.tpColors)),
          if (!waiting && !_store.needsLogin && failed.isNotEmpty && issue?.needsPageReload != true)
            TextButton(
              onPressed: () => unawaited(_store.load(_course, _lesson)),
              child: const Text('重试'),
            ),
        ],
      ),
    );
  }

  Widget _list() {
    final rows = _items();
    final focus = studyIndexAt(rows, widget.position);
    _follow(focus);
    // The summary and status precede row 0. The upward delegate addresses
    // them after all the rows above a distant seek target.
    Widget row(int i) {
      if (i < 0) return Column(children: [_summary(), _status(rows.isEmpty)]);
      return KeyedSubtree(
        key: i == focus ? _activeKey : ObjectKey(rows[i]),
        child: _row(rows[i], i == focus),
      );
    }

    final split = _anchor.clamp(-1, rows.length - 1);
    return NotificationListener<ScrollNotification>(
      onNotification: (notice) {
        if (notice is UserScrollNotification ||
            notice is ScrollStartNotification && notice.dragDetails != null) {
          _pauseFollow();
        }
        return false;
      },
      child: CustomScrollView(
        key: ValueKey(_revision),
        controller: _scroll,
        center: _center,
        slivers: [
          if (split >= 0)
            SliverList.builder(itemCount: split + 1, itemBuilder: (_, i) => row(split - i - 1)),
          SliverList.builder(
            key: _center,
            itemCount: rows.length - split,
            itemBuilder: (_, i) => row(split + i),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: LayoutBuilder(
        builder: (context, size) {
          return Column(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: size.maxHeight * .75),
                child: SingleChildScrollView(primary: false, child: _tools(size.maxWidth)),
              ),
              if (size.maxHeight >= 8 && _store.busy(_course, _lesson))
                const LinearProgressIndicator(minHeight: 1),
              Expanded(child: _list()),
            ],
          );
        },
      ),
    );
  }
}

class _SlideImage extends StatefulWidget {
  const _SlideImage({super.key, required this.image, required this.retry});
  final Future<Uint8List?> Function() image;
  final VoidCallback retry;

  @override
  State<_SlideImage> createState() => _SlideImageState();
}

class _SlideImageState extends State<_SlideImage> {
  late final _image = widget.image();
  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _image,
      builder: (context, result) {
        if (result.connectionState != ConnectionState.done) {
          return const AspectRatio(
            aspectRatio: 16 / 9,
            child: Center(child: CircularProgressIndicator.adaptive()),
          );
        }
        Widget retry() => TextButton(onPressed: widget.retry, child: const Text('重新加载图片'));
        final bytes = result.data;
        if (bytes == null) return retry();
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Tooltip(
            message: '放大查看',
            child: InkWell(
              onTap: () => unawaited(
                showDialog<void>(
                  context: context,
                  builder: (context) => Dialog.fullscreen(
                    backgroundColor: Colors.black,
                    child: SafeArea(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          InteractiveViewer(
                            maxScale: 8,
                            child: Image.memory(
                              bytes,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => retry(),
                            ),
                          ),
                          Positioned(
                            right: 8,
                            top: 8,
                            child: IconButton(
                              tooltip: '关闭预览',
                              color: Colors.white,
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.close),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(
                  bytes,
                  fit: BoxFit.contain,
                  cacheWidth: 720,
                  errorBuilder: (_, __, ___) => retry(),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
