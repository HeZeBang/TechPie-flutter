part of 'elrc_study.dart';

extension _StudyKnowledge on _ElrcStudyPanelState {
  Widget _summary() {
    final colors = context.tpColors;
    final search = _filtering && _keyword == null;
    final open = search ? _searchSummaryOpen : _store.settings.summaryExpanded;
    final summary = _data.summary;
    return _inset(
      TpCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              expanded: summary.isEmpty ? null : open,
              child: InkWell(
                onTap: summary.isEmpty
                    ? null
                    : () {
                        if (search) {
                          _toggleSearchSummary();
                        } else {
                          _store.settings.summaryExpanded = !open;
                        }
                      },
                child: Row(
                  children: [
                    Container(
                      height: 15,
                      width: 4,
                      decoration: BoxDecoration(
                        color: colors.brand,
                        borderRadius: BorderRadius.circular(TpTokens.radiusBar),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      flex: 0,
                      child: Text(
                        '本节概要',
                        style: TpTypography.cardTitle(colors).copyWith(fontSize: 13.5),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: open
                          ? const SizedBox.shrink()
                          : Text(
                              summary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TpTypography.itemMeta(colors).copyWith(fontSize: 11.5),
                            ),
                    ),
                    if (summary.isNotEmpty) _chevron(colors, open),
                  ],
                ),
              ),
            ),
            _fold(
              context,
              child: open && summary.isNotEmpty
                  ? Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: ElrcStudyText(
                        summary,
                        query: _query,
                        style: TpTypography.itemMeta(colors)
                            .copyWith(height: 1.6, color: colors.textSecondary),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            if (_data.keywords.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 6,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        '系统关键词',
                        style: TpTypography.itemMeta(colors).copyWith(fontSize: 11),
                      ),
                    ),
                    if (_keyword != null) _choice(colors, '清除', false, () => _filter('')),
                    for (final word in _data.keywords)
                      _choice(colors, word, _keyword == word, () {
                        if (_searching) _select(_Tab.knowledge);
                        _filter(_keyword == word ? '' : word, keyword: true);
                      }),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _chapter(ElrcStudyMark chapter, int index, bool active, Key? marker) {
    final colors = context.tpColors;
    final searchHit = _filtering && _keyword == null;
    if (searchHit) {
      return TpCard(
        onTap: () => widget.seek(chapter.time),
        padding: const EdgeInsets.all(12),
        child: _timeAndContent(
          time: _timeChip(colors, chapter.time),
          trailing: true,
          child: _pointText(chapter, false, false),
        ),
      );
    }
    final chapters = _data.chapters;
    if (_filtering) index = chapters.indexOf(chapter);
    final end = index + 1 < chapters.length ? chapters[index + 1].time : widget.duration;
    final children = chapter.children;
    final selected = studyIndexAt(children, widget.position);
    final visible = !_filtering ? children : children.where((c) => c.matches(_query)).toList();
    final open = !_session._collapsed.contains(chapter) || _filtering;
    final range = [studyClock(chapter.time), if (end != null && end > chapter.time) studyClock(end)]
        .join(' – ');
    return TpCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => widget.seek(chapter.time),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ElrcStudyText(
                          chapter.title,
                          query: _query,
                          style: TpTypography.cardTitle(colors).copyWith(
                            fontSize: 14.5,
                            color: active && (!open || selected < 0)
                                ? colors.brandInk
                                : colors.textPrimary,
                          ),
                        ),
                        if (chapter.text.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: ElrcStudyText(
                              chapter.text,
                              query: _query,
                              style: TpTypography.itemMeta(colors).copyWith(
                                fontSize: 12,
                                height: 1.55,
                                color: colors.textSecondary,
                              ),
                            ),
                          ),
                        const SizedBox(height: 5),
                        Text.rich(
                          TextSpan(
                            text: range,
                            children: [
                              if (children.isNotEmpty)
                                TextSpan(
                                  text: ' · ${selected + 1}/${children.length} 已看',
                                  style: TpTypography.badge(colors.brandInk),
                                ),
                            ],
                          ),
                          style: TpTypography.cardMeta(colors).copyWith(fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ),
                if (children.isNotEmpty && !_filtering)
                  Semantics(
                    expanded: open,
                    child: IconButton(
                      tooltip: open ? '收起子要点' : '展开子要点',
                      onPressed: () => _toggleChapter(chapter),
                      icon: _chevron(colors, open),
                    ),
                  ),
              ],
            ),
          ),
          if (visible.isNotEmpty)
            _fold(
              context,
              child: !open
                  ? const SizedBox.shrink()
                  : Column(
                      children: [
                        Divider(height: 1, color: colors.divider),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                          child: Column(
                            children: [
                              for (final (i, point) in visible.indexed)
                                _point(
                                  point,
                                  current: active && selected >= 0 && children[selected] == point,
                                  first: i == 0,
                                  next: i + 1 == visible.length ? null : visible[i + 1],
                                  marker: marker,
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  Widget _point(
    ElrcStudyMark point, {
    required bool current,
    required bool first,
    required ElrcStudyMark? next,
    required Key? marker,
  }) {
    final colors = context.tpColors;
    final seen = point.time <= widget.position;
    const center = 19.0;
    final radius = current ? 7.0 : 5.0;
    return Semantics(
      key: current ? marker : null,
      label: current
          ? '当前要点'
          : seen
              ? '已看要点'
              : '未看要点',
      selected: current,
      child: Material(
        color: current ? colors.brandSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(TpTokens.radiusS),
        child: InkWell(
          onTap: () => widget.seek(point.time),
          child: Stack(
            children: [
              if (!first)
                Positioned(
                  left: 11,
                  top: 0,
                  height: center,
                  width: 2,
                  child: ColoredBox(color: seen ? colors.brand : colors.divider),
                ),
              if (next != null)
                Positioned(
                  left: 11,
                  top: center,
                  bottom: 0,
                  width: 2,
                  child: ColoredBox(
                    color: next.time <= widget.position ? colors.brand : colors.divider,
                  ),
                ),
              Positioned(
                left: 12 - radius,
                top: center - radius,
                child: Container(
                  width: radius * 2,
                  height: radius * 2,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: seen ? colors.brand : colors.surface,
                    border: seen ? null : Border.all(width: 1.5, color: colors.textMuted),
                    boxShadow:
                        current ? [BoxShadow(color: colors.brandSoft, spreadRadius: 4)] : null,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 9, 5, 9),
                child: _timeAndContent(
                  time: _timeChip(colors, point.time, active: current),
                  trailing: true,
                  child: _pointText(point, current, seen),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pointText(ElrcStudyMark point, bool current, bool seen) {
    final colors = context.tpColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: ElrcStudyText(
                point.title,
                query: _query,
                style: TpTypography.itemTitle(colors).copyWith(
                  fontSize: 13,
                  fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                  color: current
                      ? colors.brandInk
                      : seen
                          ? colors.textSecondary
                          : colors.textPrimary,
                ),
              ),
            ),
            if (current)
              Padding(
                padding: const EdgeInsets.only(left: 5),
                child: _Equalizer(widget.position),
              ),
          ],
        ),
        if (point.text.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: ElrcStudyText(
              point.text,
              query: _query,
              style: TpTypography.itemMeta(colors).copyWith(fontSize: 11.5, height: 1.5),
            ),
          ),
      ],
    );
  }
}

Widget _chevron(TpColors colors, bool open) => CircleAvatar(
      radius: 13,
      backgroundColor: colors.surfaceSubtle,
      child:
          Icon(open ? TpIcons.expandLess : TpIcons.expandMore, size: 16, color: colors.textMuted),
    );

/// Drive the bars from playback time so pausing video also stops the motion.
class _Equalizer extends StatelessWidget {
  const _Equalizer(this.position);
  final Duration position;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return SizedBox(
      height: 11,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < 3; i++)
            AnimatedContainer(
              duration: reduced ? Duration.zero : const Duration(milliseconds: 150),
              width: 2,
              height: reduced
                  ? (i == 1 ? 10 : 5)
                  : 7 + 3 * math.sin(position.inMilliseconds / 170 + i * 2),
              margin: const EdgeInsets.only(right: 1.5),
              color: context.tpColors.brandInk,
            ),
        ],
      ),
    );
  }
}
