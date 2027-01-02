part of 'elrc_directory.dart';

/// Contiguous pieces of one course card share a surface and side strokes;
/// the scroll view can still dispose individual lessons far off screen.
class _CardSection extends StatelessWidget {
  const _CardSection({
    super.key,
    required this.first,
    required this.last,
    required this.child,
    this.selected = false,
  });
  final bool first, last, selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    // Preserve the same subtree on expand/collapse so AnimatedSize and the
    // chevron can animate even when the card acquires additional lazy rows.
    final whole = first && last;
    const radius = Radius.circular(TpTokens.radiusM);
    final shape = BorderRadius.vertical(
      top: first ? radius : Radius.zero,
      bottom: last ? radius : Radius.zero,
    );
    final side =
        BorderSide(width: selected ? 1.5 : .75, color: selected ? colors.brandInk : colors.border);
    return ClipRRect(
      borderRadius: shape,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: shape,
          border: Border(
            left: side,
            right: side,
            top: first ? side : BorderSide.none,
            bottom: last ? side : BorderSide.none,
          ),
        ),
        child: TpCard(
          borderRadius: whole ? TpTokens.radiusM : 0,
          borderColor: Colors.transparent,
          child: child,
        ),
      ),
    );
  }
}

class _CourseHeading extends StatefulWidget {
  const _CourseHeading({
    required this.course,
    required this.expanded,
    required this.selected,
    required this.wide,
    required this.seen,
    required this.count,
    required this.onTap,
    required this.onVisible,
    required this.onHidden,
  });
  final ElrcCourse course;
  final bool expanded, selected, wide;
  final int seen;
  final int? count;
  final VoidCallback onTap, onHidden;
  final VoidCallback? onVisible;

  @override
  State<_CourseHeading> createState() => _CourseHeadingState();
}

class _CourseHeadingState extends State<_CourseHeading> {
  Timer? _delay;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.onVisible == null) return;
    if (!TickerMode.valuesOf(context).enabled) {
      _delay?.cancel();
      _delay = null;
      widget.onHidden();
      return;
    }
    _delay ??= Timer(const Duration(milliseconds: 850), () => widget.onVisible?.call());
  }

  @override
  void dispose() {
    _delay?.cancel();
    widget.onHidden();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final c = widget.course;
    final count = widget.count;
    final code = c.courseNo?.trim() ?? '';
    final detail = c.description.split(' · ').where((v) => v.isNotEmpty && v != code).join(' · ');
    final term = detail.isNotEmpty
        ? detail
        : [if (c.schoolYear != null) c.schoolYear!, if (c.semester != null) '第${c.semester}学期']
            .join(' · ');
    final progress = count == null || count == 0 ? 0.0 : (widget.seen / count).clamp(0.0, 1.0);
    final viewed = '已看 ${widget.seen} / ${count ?? "–"} 讲';
    return Semantics(
      expanded: widget.wide ? null : widget.expanded,
      selected: widget.wide ? widget.selected : null,
      child: TpTapSurface(
        onTap: widget.onTap,
        child: Padding(
          padding: context.tpDensity.cardPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: TpTokens.space2,
                          runSpacing: TpTokens.space1,
                          children: [
                            Text(
                              c.name,
                              style: TpTypography.cardTitle(colors),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (code.isNotEmpty) TpBadge(label: code, tone: TpBadgeTone.muted),
                          ],
                        ),
                        const SizedBox(height: TpTokens.space1),
                        Text(
                          [if (term.isNotEmpty) term, viewed].join(' · '),
                          style: TpTypography.cardMeta(colors),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: TpTokens.space2),
                  CircleAvatar(
                    radius: 14,
                    backgroundColor: widget.selected ? colors.brandSoft : colors.surfaceSubtle,
                    child: AnimatedRotation(
                      turns: widget.expanded ? .5 : 0,
                      duration: appAnimationDuration(context, TgMotion.fast),
                      child: Icon(
                        widget.wide ? TpIcons.chevronRight : TpIcons.expandMore,
                        size: TpTokens.iconS,
                        color: widget.selected ? colors.brandInk : colors.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: TpTokens.space2),
              Semantics(
                label: '课程观看进度',
                value: viewed,
                child: TpProgressBar(
                  progress: progress,
                  height: TpTokens.progressBarHeight,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LessonsSkeleton extends StatelessWidget {
  const _LessonsSkeleton({required this.compact});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? TpTokens.space2 : TpTokens.space3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: TpTokens.space3),
          TpSkeletonText(style: TpTypography.cardMeta(colors), width: 56),
          for (final width in const [.62, .76, .58])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(1, 5, 9, 0),
                    child: TpSkeleton.circle(size: 22),
                  ),
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.all(TpTokens.space1),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TpSkeletonText(
                              style: TpTypography.itemTitle(colors),
                              widthFactor: width,
                            ),
                            const SizedBox(height: TpTokens.space1),
                            TpSkeletonText(
                              style: TpTypography.itemMeta(colors).copyWith(height: 1.55),
                              widthFactor: .88,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _WatchRing extends StatelessWidget {
  const _WatchRing(this.entry, {this.large = false});
  final ElrcWatch? entry;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final watch = entry;
    final done = watch?.completed == true;
    final ratio = watch?.progress ?? 0;
    final percent = '${(ratio * 100).round()}%';
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: watch == null
          ? '未看'
          : done
              ? '已播完'
              : '已看 $percent',
      child: SizedBox.square(
        dimension: large ? 44 : 22,
        child: done
            ? DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, color: colors.successGreen),
                child: Icon(TpIcons.check, color: colors.onBrand, size: TpTokens.iconS),
              )
            : Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: CircularProgressIndicator(
                      value: ratio,
                      strokeWidth: large ? 3.5 : 2.5,
                      strokeCap: StrokeCap.round,
                      color: colors.brand,
                      backgroundColor: colors.divider,
                    ),
                  ),
                  if (large)
                    Padding(
                      padding: const EdgeInsets.all(TpTokens.space1),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(percent, style: TpTypography.badge(colors.brandInk)),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.watch, required this.number, required this.onTap});
  final ElrcWatch watch;
  final int? number;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final minutes = ((watch.duration - watch.position) / 60000).ceil();
    return TpCard(
      onTap: onTap,
      enablePressScale: !MediaQuery.disableAnimationsOf(context),
      padding: context.tpDensity.cardPadding,
      child: Row(
        children: [
          _WatchRing(watch, large: true),
          const SizedBox(width: TpTokens.space3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '继续观看 · ${watch.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TpTypography.badge(colors.brandInk),
                ),
                const SizedBox(height: 3),
                Text(
                  [if (number != null) '第 $number 讲', watch.title].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TpTypography.itemTitle(colors)
                      .copyWith(fontFeatures: TpTypography.tabularFigures),
                ),
                const SizedBox(height: 3),
                Text(
                  '停在 ${elrcTime(watch.position)} · 还剩 $minutes 分钟',
                  style: TpTypography.cardMeta(colors),
                ),
              ],
            ),
          ),
          const SizedBox(width: TpTokens.space2),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.brand,
              borderRadius: BorderRadius.circular(TpTokens.radiusPill),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: TpTokens.space3,
                vertical: TpTokens.space2,
              ),
              child: Text('续播', style: TpTypography.badge(colors.onBrand)),
            ),
          ),
        ],
      ),
    );
  }
}

class _LessonRow extends StatefulWidget {
  const _LessonRow({
    super.key,
    required this.course,
    required this.lesson,
    required this.id,
    required this.number,
    required this.directory,
    required this.first,
    required this.last,
  });
  final ElrcCourse course;
  final ElrcLesson lesson;
  final String id;
  final int number;
  final ElrcDirectory directory;
  final bool first, last;

  @override
  State<_LessonRow> createState() => _LessonRowState();
}

class _LessonRowState extends State<_LessonRow> {
  Timer? _timer;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    widget.directory.generation?.addListener(_schedule);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (_visible == visible) return;
    _visible = visible;
    _schedule();
  }

  @override
  void didUpdateWidget(_LessonRow old) {
    super.didUpdateWidget(old);
    if (old.directory.generation != widget.directory.generation) {
      old.directory.generation?.removeListener(_schedule);
      widget.directory.generation?.addListener(_schedule);
    }
    if (old.directory.materials != widget.directory.materials ||
        old.directory.preload != widget.directory.preload) {
      _schedule();
    }
  }

  void _schedule() {
    _timer?.cancel();
    final load = widget.directory.preload;
    if (!_visible || load == null) return;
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
    final c = widget.course, l = widget.lesson, d = widget.directory;
    final colors = context.tpColors;
    final entry = d.history.lookup(widget.id);
    final favorite = d.history.isFavorite(widget.id);
    final active = d.active == widget.id;
    Widget summary() {
      final text = d.summary?.call(c, l)?.trim();
      if (text == null || text.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: TpTokens.space1),
        child: Text(
          text,
          style: TpTypography.itemMeta(colors).copyWith(height: 1.55, color: colors.textSecondary),
        ),
      );
    }

    final week = l.week.startsWith('第') ? l.week : '第 ${l.week} 周';
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: d.compact ? TpTokens.space2 : TpTokens.space3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.first && widget.number > 1) Divider(height: 1, color: colors.divider),
          if (widget.first)
            Padding(
              padding: const EdgeInsets.only(top: TpTokens.space3),
              child: Text(
                week,
                style: TpTypography.cardMeta(colors).copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          Stack(
            children: [
              if (!widget.first || !widget.last)
                Positioned(
                  top: widget.first ? 23 : 0,
                  bottom: 0,
                  left: 11,
                  width: 2,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Container(
                      height: widget.last ? 23 : null,
                      color: entry == null ? colors.divider : colors.brand,
                    ),
                  ),
                ),
              Positioned(
                left: 0,
                top: 10,
                child: ColoredBox(
                  color: colors.surface,
                  child: Padding(padding: const EdgeInsets.all(1), child: _WatchRing(entry)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 6, 0, 6),
                child: ElrcLessonSwipe(
                  itemKey: widget.id,
                  favorite: favorite,
                  surfaceColor: active ? colors.opaqueBrandContainer : colors.surface,
                  onToggle: () => d.history.toggleFavorite(c, l, number: widget.number),
                  onOpen: () => d.open(c, l, null),
                  child: Container(
                    padding: const EdgeInsets.all(TpTokens.space1),
                    constraints: const BoxConstraints(minHeight: 48, minWidth: double.infinity),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: TpTokens.space2,
                          runSpacing: TpTokens.space1,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '第 ${widget.number} 讲',
                              style: TpTypography.itemTitle(colors).copyWith(
                                fontFeatures: TpTypography.tabularFigures,
                                color: active ? colors.brandInk : null,
                              ),
                            ),
                            Text(elrcDate(l, compact: true), style: TpTypography.cardMeta(colors)),
                            if (entry != null)
                              Text(
                                entry.completed ? '已播完' : '${(entry.progress * 100).round()}%',
                                style: TpTypography.badge(
                                  entry.completed ? colors.successGreen : colors.brandInk,
                                ),
                              ),
                            if (favorite) const TpBadge(label: '已收藏'),
                            if (active) const TpBadge(label: '正在播放'),
                          ],
                        ),
                        if (d.materials case final source?)
                          ListenableBuilder(listenable: source, builder: (_, __) => summary())
                        else
                          summary(),
                        if (entry != null && !entry.completed && entry.position > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: TpTokens.space2),
                            child: Semantics(
                              label: '从 ${elrcTime(entry.position)} 继续播放',
                              excludeSemantics: true,
                              child: TpBadge(
                                label: '从 ${elrcTime(entry.position)} 继续',
                                icon: TpIcons.play,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
