import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../services/elrc_client.dart';
import '../services/elrc_study.dart';
import '../theme/theme.dart';
import 'adaptive_feedback.dart';
import 'adaptive_text_input_dialog.dart';
import 'design_system/design_system.dart';
import 'elrc_study_captions.dart';

export 'elrc_study_captions.dart' show ElrcStudyCaptions;
export 'elrc_study_search.dart' show ElrcStudySearchPage;

part 'elrc_study_follow.dart';
part 'elrc_study_knowledge.dart';
part 'elrc_study_rows.dart';
part 'elrc_study_slides.dart';

Future<void> showElrcBookmarkEditor(
  BuildContext context, {
  required ElrcStudyStore store,
  required ElrcCourse course,
  required ElrcLesson lesson,
  required Duration position,
}) async {
  final prior = store
      .bookmarks(course, lesson)
      .where((b) => b.time.inMilliseconds == position.inMilliseconds)
      .firstOrNull;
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
  String? _keyword;
  String? _source;
  final _expandedSlides = <Duration>{};
  final _collapsed = <ElrcStudyMark>{};
  final _offsets = <_Tab, _ReadingPosition>{};

  void _clearReading() {
    _offsets.clear();
    _collapsed.clear();
    _expandedSlides.clear();
  }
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
    this.duration,
    this.onRelogin,
  });
  final ElrcStudyStore store;
  final ElrcCourse course;
  final ElrcLesson lesson;
  final Duration position;
  final ValueChanged<Duration> seek;
  final bool compact;
  final ElrcStudyPanelSession? session;
  final Duration? duration;
  final VoidCallback? onRelogin;

  @override
  State<ElrcStudyPanel> createState() => _ElrcStudyPanelState();
}

enum _Tab { knowledge, speech, ppt, notes }

class _ElrcStudyPanelState extends State<ElrcStudyPanel> {
  ElrcStudyStore get _store => widget.store;
  ElrcCourse get _course => widget.course;
  ElrcLesson get _lesson => widget.lesson;
  bool get _compact => widget.compact;
  final _search = TextEditingController();
  final _searchCollapsed = <ElrcSlide>{};
  late ElrcStudyPanelSession _session;
  late ElrcStudyData _data;
  late List<ElrcBookmark> _notes;
  late bool _waiting;
  late bool _failed;
  ElrcConnectionIssue? _issue;
  _Tab _tab = _Tab.knowledge;
  String _query = '';
  String? _keyword;
  bool _searching = false;
  bool _searchSummaryOpen = true;
  List<ElrcTimed>? _matches;
  bool _summaryMatch = false;
  int _revision = 0;
  bool get _filtering => _query.isNotEmpty;
  bool get _voiceTab => !_searching && _tab == _Tab.speech;
  bool get _showSummary =>
      (!_compact || _keyword != null) &&
      (_data.summary.isNotEmpty || _data.keywords.isNotEmpty) &&
      (!_filtering ? _tab == _Tab.knowledge : _keyword != null || _summaryMatch);

  @override
  void initState() {
    super.initState();
    _restore();
    _listen(_store);
  }

  void _restore() {
    _session = widget.session ?? ElrcStudyPanelSession();
    if (!_compact || _session._tab == _Tab.ppt || _session._tab == _Tab.knowledge) {
      _tab = _session._tab;
      _keyword = _session._keyword;
      if (_session._search case final value?) {
        _search.value = value;
        _query = value.text.trim().toLowerCase();
        _searching = true;
      } else {
        _query = _keyword?.toLowerCase() ?? '';
      }
    }
  }

  void _listen(ElrcStudyStore store) {
    store.addListener(_updated);
    store.settings.addListener(_updated);
    _read();
    if (_tab == _Tab.ppt) _requestSlides();
  }

  void _unlisten(ElrcStudyStore store) {
    store.removeListener(_updated);
    store.settings.removeListener(_updated);
  }

  void _read() {
    if (_session._source != _store.source) {
      if (_session._source != null && _keyword != null) _resetSearch();
      _session._source = _store.source;
      _session._clearReading();
      _revision++;
    }
    _data = _store.data(_course, _lesson);
    _notes = _store.bookmarks(_course, _lesson);
    _waiting = _store.busy(_course, _lesson);
    _failed = _store.failed(_course, _lesson).isNotEmpty;
    _issue = _store.issue(_course, _lesson);
    _matches = null;
  }

  void _updated() {
    if (!mounted) return;
    setState(_read);
    if (_tab == _Tab.ppt) _requestSlides();
  }

  void _requestSlides() {
    if (_data.slides.isNotEmpty && !_waiting) {
      unawaited(_store.refreshSlides(_course, _lesson));
    }
  }

  @override
  void didUpdateWidget(ElrcStudyPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_lesson != oldWidget.lesson ||
        _course != oldWidget.course ||
        _store != oldWidget.store ||
        widget.session != oldWidget.session) {
      _unlisten(oldWidget.store);
      _resetSearch();
      if (oldWidget.session == widget.session) {
        _session._clearReading();
        _session._search = null;
        _session._keyword = null;
      }
      _restore();
      _listen(_store);
    } else if (oldWidget.compact != _compact) {
      if (_compact && _tab != _Tab.ppt) _tab = _Tab.knowledge;
      _matches = null;
      _revision++;
    }
  }

  @override
  void dispose() {
    _session._tab = _tab;
    _session._search = _searching ? _search.value : null;
    _session._keyword = _keyword;
    _unlisten(_store);
    _search.dispose();
    super.dispose();
  }

  void _resetSearch() {
    _query = '';
    _search.clear();
    _searchCollapsed.clear();
    _searching = false;
    _keyword = null;
    _matches = null;
    _revision++;
  }

  void _select(_Tab tab) {
    setState(() {
      _tab = tab;
      _resetSearch();
    });
    if (tab == _Tab.ppt) _requestSlides();
  }

  void _filter(String text, {bool keyword = false}) {
    setState(() {
      _searchCollapsed.clear();
      _query = text.trim().toLowerCase();
      _keyword = keyword && _query.isNotEmpty ? text : null;
      _matches = null;
      _searchSummaryOpen = true;
      _revision++;
    });
  }

  void _toggleSearchSummary() => setState(() => _searchSummaryOpen = !_searchSummaryOpen);

  void _toggleSlide(ElrcSlide item) {
    setState(() {
      if (_filtering) {
        if (!_searchCollapsed.add(item)) _searchCollapsed.remove(item);
      } else if (!_session._expandedSlides.add(item.time)) {
        _session._expandedSlides.remove(item.time);
      }
    });
  }

  void _toggleChapter(ElrcStudyMark chapter) {
    setState(() {
      if (!_session._collapsed.add(chapter)) _session._collapsed.remove(chapter);
    });
  }

  List<ElrcTimed> _items() {
    if (_filtering) {
      if (_matches != null) return _matches!;
      bool match(String s) => s.toLowerCase().contains(_query);
      _summaryMatch = match(_data.summary) || _data.keywords.any(match);
      if (_keyword != null) {
        return _matches = [
          for (final chapter in _data.chapters)
            if (chapter.matches(_query) || chapter.children.any((p) => p.matches(_query))) chapter,
        ];
      }
      return _matches = <ElrcTimed>[
        for (final mark in _data.marks)
          if (mark.matches(_query)) mark,
        if (!_compact)
          for (final cue in _data.speech)
            if (cue.lines.values.any(match)) cue,
        for (final slide in _data.slides)
          if (match(slide.ocr) || match(slide.description)) slide,
        if (!_compact)
          for (final note in _notes)
            if (match(note.note)) note,
      ]..sort((a, b) => a.time.compareTo(b.time));
    }
    return switch (_tab) {
      _Tab.knowledge => _data.chapters,
      _Tab.speech => _data.speech,
      _Tab.ppt => _data.slides,
      _Tab.notes => _notes,
    };
  }

  void _bookmark(Duration time) => unawaited(
        showElrcBookmarkEditor(
          context,
          store: _store,
          course: _course,
          lesson: _lesson,
          position: time,
        ),
      );

  Widget _tools() {
    final tabs = _compact ? const [_Tab.knowledge, _Tab.ppt] : _Tab.values;
    final colors = context.tpColors;
    final font = MediaQuery.textScalerOf(context).scale(13);
    return Material(
      color: colors.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      // The segmented control owns horizontal drags. Fit all
                      // labels into the row and preserve the tap target height
                      // instead of hiding the last tabs in a competing scroller.
                      final width = math.max(box.maxWidth, tabs.length * (font * 3 + 14));
                      final scale = width / math.max(1.0, box.maxWidth);
                      final height = math.max(38 * scale, 16 + font * 1.55);
                      return FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SizedBox(
                          width: width,
                          child: TpSegmentedControl(
                            height: height,
                            semanticLabel: '学习资料',
                            value: tabs.indexOf(_tab),
                            segments:
                                _compact ? const ['要点', 'PPT'] : const ['要点', '语音', 'PPT', '书签'],
                            onChanged: (i) => _select(tabs[i]),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: _searching ? '关闭搜索' : '搜索学习资料',
                  icon: Icon(_searching ? TpIcons.close : TpIcons.search, size: 18),
                  style: IconButton.styleFrom(
                    backgroundColor: colors.surfaceSubtle,
                    foregroundColor: colors.textSecondary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(TpTokens.radiusS),
                    ),
                    minimumSize: const Size.square(38),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () {
                    if (_searching) {
                      _select(_tab);
                    } else {
                      _search.text = _keyword ?? '';
                      _searching = true;
                      _filter(_search.text);
                    }
                  },
                ),
              ],
            ),
            if (_searching)
              Row(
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
                      onChanged: _filter,
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      _search.clear();
                      _filter('');
                    },
                    child: const Text('清除'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget? _status(bool empty) {
    final notes = _tab == _Tab.notes && !_filtering;
    if (_store.writeError) {
      return const TpStateCard.error(
        title: '资料暂时无法保存到设备',
        compact: true,
        primaryActionLabel: null,
      );
    }
    if (notes) {
      return empty
          ? const TpStateCard.empty(
              title: '在想回看的位置添加时间书签',
              compact: true,
            )
          : null;
    }
    if (_store.needsLogin || _issue != null || _failed && !_waiting) {
      final mustLogin = _store.needsLogin || _issue?.needsPageReload == true;
      return TpStateCard.error(
        title: '学习资料加载失败',
        compact: true,
        message: _store.needsLogin
            ? '登录已过期，请重新登录。已缓存资料仍可查看。'
            : _issue?.guidance ?? '部分资料读取失败，已缓存资料仍可查看。',
        primaryActionLabel: mustLogin ? (widget.onRelogin == null ? null : '重新登录') : '重试加载',
        primaryActionIcon: mustLogin ? TpIcons.login : TpIcons.refresh,
        primaryActionSfSymbol: mustLogin ? 'person.crop.circle' : 'arrow.clockwise',
        onPrimaryAction: mustLogin
            ? widget.onRelogin
            : _waiting
                ? null
                : () => unawaited(_store.load(_course, _lesson)),
        secondaryActionLabel: mustLogin || widget.onRelogin == null ? null : '重新登录',
        secondaryActionIcon: TpIcons.login,
        secondaryActionSfSymbol: 'person.crop.circle',
        onSecondaryAction: widget.onRelogin,
      );
    }
    if (!empty) return null;
    if (_waiting) return _StudySkeleton(tab: _tab, showSummary: !_showSummary && !_compact);
    if (_filtering) {
      return const TpStateCard.empty(title: '没有匹配的条目', compact: true);
    }
    return TpStateCard.empty(
      title: !_data.hasMaterial ? '学校暂未提供本节 AI 资料' : '学校暂未提供这类资料',
      message: '你仍可正常观看录播并添加个人时间书签。',
      compact: true,
      primaryActionLabel: '添加时间书签',
      primaryActionIcon: TpIcons.add,
      primaryActionSfSymbol: 'plus',
      onPrimaryAction: () => _bookmark(widget.position),
      secondaryActionLabel: '刷新检查',
      secondaryActionIcon: TpIcons.refresh,
      secondaryActionSfSymbol: 'arrow.clockwise',
      onSecondaryAction: () => unawaited(_store.load(_course, _lesson, refresh: true)),
    );
  }

  Widget _list(double height) {
    final rows = _items();
    final time = _voiceTab ? widget.position - _captionDelay : widget.position;
    final focus = _filtering ? -1 : studyIndexAt(rows, time);
    final current = focus < 0 ? null : rows[focus];
    final point = current is ElrcStudyMark && !_session._collapsed.contains(current)
        ? studyIndexAt(current.children, time)
        : -1;
    final status = _status(rows.isEmpty && (!_showSummary || _keyword != null || _waiting));
    final grouped = _voiceTab && rows.isNotEmpty && status == null;
    Widget list = _StudyViewport(
      key: ValueKey(_revision),
      count: rows.length,
      position: widget.position,
      following: _store.settings.follow,
      focus: focus,
      subpoint: point,
      memory: _filtering || _searching || _tab == _Tab.notes
          ? null
          : _session._offsets.putIfAbsent(_tab, _ReadingPosition.new),
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_showSummary) _summary(),
          if (status != null) _inset(status),
        ],
      ),
      row: (i, marker) {
        final item = rows[i];
        return switch (item) {
          ElrcStudyMark() => _inset(_chapter(item, i, focus == i, marker)),
          ElrcSpeech() => grouped
              ? _speech(item, focus == i && time < item.end)
              : _inset(TpCard(child: _speech(item, false))),
          ElrcBookmark() => _inset(_note(item)),
          ElrcSlide() => _inset(_slide(item, i, focus == i)),
          _ => const SizedBox.shrink(),
        };
      },
    );
    if (grouped) list = TpCard(child: list);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Column(
        children: [
          if (!_filtering && (_voiceTab || _tab == _Tab.notes))
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: height * .46),
              child: SingleChildScrollView(
                primary: false,
                child: _voiceTab
                    ? Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _languages(),
                      )
                    : _noteHeader(),
              ),
            ),
          Expanded(child: list),
        ],
      ),
    );
  }

  Widget _inset(Widget child) => Padding(
        padding: const EdgeInsets.only(bottom: TpTokens.sectionGap),
        child: child,
      );

  @override
  Widget build(BuildContext context) => Material(
        color: context.tpColors.canvas,
        child: LayoutBuilder(
          builder: (context, size) => Column(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: size.maxHeight * .7),
                child: SingleChildScrollView(primary: false, child: _tools()),
              ),
              Expanded(child: LayoutBuilder(builder: (_, panel) => _list(panel.maxHeight))),
            ],
          ),
        ),
      );
}

Duration _motion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180);

// Bypass the render object entirely when motion is off. A zero-duration
// AnimatedSize can notify its listener synchronously during sliver layout.
Widget _fold(BuildContext context, {required Widget child}) =>
    MediaQuery.disableAnimationsOf(context)
        ? child
        : AnimatedSize(alignment: Alignment.topLeft, duration: _motion(context), child: child);
