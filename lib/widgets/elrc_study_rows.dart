part of 'elrc_study.dart';

extension _StudyRows on _ElrcStudyPanelState {
  Duration get _captionDelay =>
      Duration(milliseconds: (_store.settings.subtitleOffset * 1000).round());

  Widget _languages() {
    final colors = context.tpColors;
    final labels = _data.languages;
    final choices = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final key in {'both', 'source', 'en', ...labels.keys.where((k) => k != 'off')})
            _choice(
              labels[key] ?? key,
              key == _store.settings.captions,
              () => _store.settings.captions = key,
            ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, size) => Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (size.maxWidth >= MediaQuery.textScalerOf(context).scale(11) * 31)
            Expanded(
              child: Text(
                '点击字幕跳转到对应时刻',
                style: TpTypography.itemMeta(colors).copyWith(fontSize: 11),
              ),
            ),
          Flexible(flex: 2, child: Align(alignment: Alignment.centerRight, child: choices)),
        ],
      ),
    );
  }

  Widget _speech(ElrcSpeech item, bool active) {
    final colors = context.tpColors;
    final language = _store.settings.captions;
    final primary = item.line(language == 'off' ? 'both' : language);
    final lines = _filtering
        ? item.lines.values.toSet().toList()
        : (primary.isEmpty ? item.lines.values.first : primary).split('\n');
    final shifted = item.time + _captionDelay;
    final time = shifted.isNegative ? Duration.zero : shifted;
    return TpTapSurface(
      onTap: () => widget.seek(time),
      child: Container(
        decoration: BoxDecoration(
          color: active ? colors.brandSoft : null,
          border: Border(
            left: BorderSide(color: active ? colors.brand : Colors.transparent, width: 3),
            bottom: BorderSide(color: colors.divider, width: .5),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: _timeAndContent(
          time: _timeChip(colors, time, active: active),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (index, line) in lines.indexed)
                ElrcStudyText(
                  line,
                  query: _query,
                  style: index == 0
                      ? TpTypography.itemTitle(colors).copyWith(
                          fontSize: 13.5,
                          height: 1.45,
                          fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                          color: active ? colors.brandInk : colors.textPrimary,
                        )
                      : TpTypography.itemMeta(colors).copyWith(fontSize: 12, height: 1.55),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _noteHeader() {
    final colors = context.tpColors;
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text('共 ${_notes.length} 条时间书签', style: TpTypography.cardMeta(colors)),
          TpButton(
            onPressed: () => _bookmark(widget.position),
            variant: TpButtonVariant.secondary,
            size: TpButtonSize.small,
            icon: TpIcons.add,
            label: '添加当前时刻',
          ),
        ],
      ),
    );
  }

  Widget _note(ElrcBookmark note) {
    final colors = context.tpColors;
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TpIconButton(
          onPressed: () => _bookmark(note.time),
          tooltip: '编辑书签',
          icon: TpIcons.edit,
          iconSize: 16,
          color: colors.textMuted,
        ),
        const SizedBox(width: 8),
        TpIconButton(
          onPressed: () => unawaited(_store.saveBookmark(_course, _lesson, note.time, null)),
          tooltip: '删除书签',
          icon: TpIcons.delete,
          iconSize: 16,
          color: colors.dangerRed,
        ),
      ],
    );
    return TpCard(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      child: LayoutBuilder(
        builder: (context, box) {
          final small = box.maxWidth < 120 + MediaQuery.textScalerOf(context).scale(11) * 11;
          final body = TpTapSurface(
            onTap: () => widget.seek(note.time),
            child: _timeAndContent(
              time: _timeChip(colors, note.time, bookmark: true),
              child: ElrcStudyText(note.note, style: TpTypography.itemTitle(colors), query: _query),
            ),
          );
          return small
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [body, Align(alignment: Alignment.centerRight, child: actions)],
                )
              : Row(children: [Expanded(child: body), actions]);
        },
      ),
    );
  }
}

Widget _choice(String label, bool selected, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.only(right: 5),
      child: TpChip(label: label, selected: selected, onTap: onTap),
    );

Widget _timeChip(TpColors colors, Duration time, {bool active = false, bool bookmark = false}) {
  final stamp = studyClock(time);
  return Container(
    decoration: BoxDecoration(
      color: bookmark
          ? colors.warningAmber.withValues(alpha: .12)
          : active
              ? colors.brandSoft
              : colors.surfaceSubtle,
      borderRadius: BorderRadius.circular(TpTokens.radiusXs),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
    child: Text(
      stamp,
      semanticsLabel: '${bookmark ? '时间书签，' : ''}跳转到 $stamp',
      style: TpTypography.badge(
        bookmark
            ? colors.warningAmber
            : active
                ? colors.brandInk
                : colors.textMuted,
      ).copyWith(fontSize: 11),
    ),
  );
}

Widget _timeAndContent({required Widget time, required Widget child, bool trailing = false}) =>
    LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < MediaQuery.textScalerOf(context).scale(11) * 14) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [time, const SizedBox(height: 5), child],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!trailing) ...[time, const SizedBox(width: 10)],
            Expanded(child: child),
            if (trailing) ...[const SizedBox(width: 8), time],
          ],
        );
      },
    );

class _StudySkeleton extends StatelessWidget {
  const _StudySkeleton({required this.tab, required this.showSummary});
  final _Tab tab;
  final bool showSummary;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final title = TpTypography.itemTitle(colors);
    final meta = TpTypography.itemMeta(colors);
    return Semantics(
      label: '正在加载学习资料',
      child: TpEnsureSkeletonScope(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (tab == _Tab.knowledge && showSummary)
              Padding(
                padding: const EdgeInsets.only(bottom: TpTokens.sectionGap),
                child: TpCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TpSkeletonText(style: TpTypography.cardTitle(colors), widthFactor: .4),
                      const SizedBox(height: 8),
                      TpSkeletonText(style: meta, lines: 2),
                      const SizedBox(height: 10),
                      const Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          TpSkeleton(width: 58, height: 30),
                          TpSkeleton(width: 72, height: 30),
                          TpSkeleton(width: 58, height: 30),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            if (tab == _Tab.speech)
              TpCard(
                child: Column(
                  children: [
                    for (var i = 0; i < 5; i++)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(13, 10, 10, 10.5),
                        child: _timeAndContent(
                          time: const TpSkeleton(width: 48, height: 20),
                          child: Column(
                            children: [
                              TpSkeletonText(style: title.copyWith(fontSize: 13.5, height: 1.45)),
                              TpSkeletonText(
                                style: meta.copyWith(fontSize: 12, height: 1.55),
                                widthFactor: .7,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              )
            else
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(height: TpTokens.sectionGap),
                if (tab == _Tab.ppt)
                  const TpCard(child: AspectRatio(aspectRatio: 16 / 9, child: TpSkeleton()))
                else
                  TpCard(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  children: [
                                    TpSkeletonText(style: title, widthFactor: .8),
                                    const SizedBox(height: 4),
                                    TpSkeletonText(
                                      style: meta.copyWith(fontSize: 12, height: 1.55),
                                    ),
                                    const SizedBox(height: 5),
                                    TpSkeletonText(
                                      style: TpTypography.cardMeta(colors),
                                      widthFactor: .6,
                                    ),
                                  ],
                                ),
                              ),
                              const TpSkeleton(width: 40, height: 40),
                            ],
                          ),
                        ),
                        for (var j = 0; j < 2; j++)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(38, 9, 15, 9),
                            child: _timeAndContent(
                              trailing: true,
                              time: const TpSkeleton(width: 48, height: 20),
                              child: Column(
                                children: [
                                  TpSkeletonText(style: title, widthFactor: .6),
                                  const SizedBox(height: 3),
                                  TpSkeletonText(style: meta),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
          ],
        ),
      ),
    );
  }
}
