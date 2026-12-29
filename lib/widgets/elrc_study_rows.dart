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
              colors,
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
    return InkWell(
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
          TextButton.icon(
            onPressed: () => _bookmark(widget.position),
            style: TextButton.styleFrom(
              foregroundColor: colors.brandInk,
              backgroundColor: colors.brandSoft,
              textStyle: TpTypography.badge(colors.brandInk),
              shape: const StadiumBorder(),
            ),
            icon: const Icon(TpIcons.add, size: 15),
            label: const Text('添加当前时刻'),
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
        IconButton(
          onPressed: () => _bookmark(note.time),
          tooltip: '编辑书签',
          icon: Icon(TpIcons.edit, size: 16, color: colors.textMuted),
          visualDensity: VisualDensity.compact,
        ),
        IconButton(
          onPressed: () => unawaited(_store.saveBookmark(_course, _lesson, note.time, null)),
          tooltip: '删除书签',
          icon: Icon(TpIcons.delete, size: 16, color: colors.dangerRed),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
    return TpCard(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      child: LayoutBuilder(
        builder: (context, box) {
          final small = box.maxWidth < 120 + MediaQuery.textScalerOf(context).scale(11) * 11;
          final body = InkWell(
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

Widget _choice(TpColors colors, String label, bool selected, VoidCallback onTap) => Semantics(
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.only(right: 5),
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            foregroundColor: selected ? colors.onBrand : colors.brandInk,
            backgroundColor: selected ? colors.brand : colors.brandSoft,
            minimumSize: const Size(0, 30),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: const StadiumBorder(),
            textStyle: TpTypography.badge(colors.brandInk),
          ),
          child: Text(label),
        ),
      ),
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
    return Semantics(
      label: '正在加载学习资料',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tab == _Tab.ppt)
            const TpCard(
              child: AspectRatio(aspectRatio: 16 / 9, child: TpSkeleton()),
            )
          else if (tab == _Tab.knowledge && showSummary)
            const TpCard(
              padding: EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TpSkeleton(width: 100),
                  SizedBox(height: 8),
                  TpSkeleton(height: 12),
                  SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      TpSkeleton(width: 58, height: 22),
                      TpSkeleton(width: 72, height: 22),
                      TpSkeleton(width: 58, height: 22),
                    ],
                  ),
                ],
              ),
            ),
          if (tab == _Tab.knowledge) ...[
            if (showSummary) const SizedBox(height: 10),
            TpCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const TpSkeleton(width: 170),
                  const SizedBox(height: 8),
                  const TpSkeleton(height: 12),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.only(left: 18),
                    margin: const EdgeInsets.only(left: 8),
                    decoration: BoxDecoration(
                      border: Border(left: BorderSide(color: context.tpColors.divider, width: 2)),
                    ),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TpSkeleton(width: 140),
                        SizedBox(height: 8),
                        TpSkeleton(height: 12),
                        SizedBox(height: 16),
                        TpSkeleton(width: 120),
                        SizedBox(height: 8),
                        TpSkeleton(height: 12),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          TpSkeletonList(
            itemCount: tab == _Tab.knowledge ? 2 : 3,
            lineCount: tab == _Tab.knowledge ? 5 : 2,
            showLeadingAvatar: tab == _Tab.speech,
          ),
        ],
      ),
    );
  }
}
