part of 'elrc_study.dart';

/// The player may temporarily remove the panel for native PiP. Keep a user's
/// reading position separate from the persisted auto-follow preference.
class _ReadingPosition {
  int origin = -1;
  double pixels = 0;
  bool manual = false;
}

class _StudyViewport extends StatefulWidget {
  const _StudyViewport({
    super.key,
    required this.count,
    required this.header,
    required this.row,
    required this.focus,
    required this.subpoint,
    required this.following,
    required this.position,
    required this.memory,
  });

  final int count;
  final Widget header;
  final Widget Function(int index, Key? activeSubpoint) row;
  final int focus;
  final int subpoint;
  final bool following;
  final Duration position;
  final _ReadingPosition? memory;

  @override
  State<_StudyViewport> createState() => _StudyViewportState();
}

class _StudyViewportState extends State<_StudyViewport> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _away = ValueNotifier(false);
  Key _center = UniqueKey();
  GlobalKey _marker = GlobalKey();
  int _origin = -1;
  bool _scheduled = false;
  bool _align = false;
  bool _restoring = false;
  bool _enabled = false;
  double? _height;
  double _revealOffset = 0;
  int get _target => widget.focus < 0 && widget.count > 0 ? 0 : widget.focus;
  bool get _automatic => widget.following && widget.memory?.manual == false;

  @override
  void initState() {
    super.initState();
    final memory = widget.memory;
    if (memory != null && (memory.manual || !widget.following)) {
      _origin = memory.origin.clamp(-1, widget.count - 1);
      _restoring = true;
    }
    _scroll.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (_enabled == enabled) return;
    _enabled = enabled;
    if (enabled) _schedule(align: _target > 0 || widget.subpoint >= 0);
  }

  @override
  void didUpdateWidget(_StudyViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focus != oldWidget.focus ||
        widget.subpoint != oldWidget.subpoint ||
        widget.count != oldWidget.count ||
        widget.following != oldWidget.following) {
      _marker = GlobalKey();
      final atStart = widget.focus <= 0 && widget.subpoint < 0 && oldWidget.focus < 0;
      _schedule(align: !atStart);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _away.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients || _restoring) return;
    final memory = widget.memory;
    if (memory != null) {
      memory.origin = _origin;
      memory.pixels = _scroll.offset;
    }
    // A programmatic animation and its end notification never request a
    // second alignment. Only update visibility while the reader is browsing.
    if (!_automatic) _schedule();
  }

  bool _onNotification(ScrollNotification notice) {
    if (notice.depth == 0 &&
        notice.metrics.axis == Axis.vertical &&
        (notice is UserScrollNotification && notice.direction != ScrollDirection.idle ||
            notice is ScrollStartNotification && notice.dragDetails != null ||
            notice is ScrollUpdateNotification && notice.dragDetails != null)) {
      widget.memory?.manual = true;
      _align = false;
      _schedule();
    }
    return false;
  }

  bool _onMetrics(ScrollMetricsNotification notice) {
    if (notice.depth == 0 && notice.metrics.axis == Axis.vertical) {
      final previous = _height;
      _height = notice.metrics.viewportDimension;
      // Relayout after rotation, but never chase the changing scroll extent
      // of a lazy list, an opening OCR panel or a newly decoded image.
      if (previous != null && previous != _height) {
        _schedule(align: _target > 0 || widget.subpoint >= 0);
      }
    }
    return false;
  }

  void _schedule({bool align = false}) {
    if (!_enabled || widget.memory == null) return;
    _align |= align;
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      final align = _align;
      _align = false;
      if (!mounted || !_enabled || !_scroll.hasClients || widget.memory == null) return;
      final position = _scroll.position;
      if (!position.hasContentDimensions || position.viewportDimension <= 0) return;
      if (_restoring) {
        _restoring = false;
        final offset =
            widget.memory!.pixels.clamp(position.minScrollExtent, position.maxScrollExtent);
        if ((position.pixels - offset).abs() > 1) {
          position.jumpTo(offset);
          return;
        }
      }
      _check(align: align && _automatic);
    });
  }

  void _check({required bool align, bool force = false}) {
    if (_target < 0 || _target >= widget.count) {
      _away.value = false;
      return;
    }
    final pos = _scroll.position;
    final box = _marker.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) {
      if (align && (_origin != _target || pos.pixels.abs() > 1)) {
        _away.value = false;
        // Two lazy slivers meet at the destination. A seek to cue 9,000
        // lays out just the new viewport, without estimating row heights.
        setState(() {
          _revealOffset = force && !MediaQuery.disableAnimationsOf(context)
              ? (_target > _origin || _target == _origin && pos.pixels < 0 ? 28 : -28)
              : 0;
          _origin = _target;
          _center = UniqueKey();
          _marker = GlobalKey();
          widget.memory!
            ..origin = _origin
            ..pixels = 0;
        });
        _schedule(align: true);
      } else {
        _away.value = !_automatic;
      }
      return;
    }

    final viewport = RenderAbstractViewport.of(box);
    final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    final height = pos.viewportDimension;
    final bottom = top + box.size.height;
    final fits = top >= -1 && bottom <= height + 1;
    // Seeing the tail of a long OCR paragraph is not the same as seeing the
    // current slide. Measure the first screenful and ignore edge slivers.
    final anchorHeight = math.min(height, box.size.height);
    final visible = math.min(top + anchorHeight, height) - math.max(0.0, top) >= anchorHeight * .3;
    final tall = box.size.height >= height;
    _away.value = !_automatic && !visible;
    if (!align || !force && fits) return;
    final inset = tall ? 0.0 : math.min(height * .16, height - box.size.height);
    final next = (pos.pixels + top - inset).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    // Clamping is important at both ends, particularly with bouncing physics.
    // Do not animate to a rounded copy of the current offset.
    if ((pos.pixels - next).abs() < 1) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      pos.jumpTo(next);
    } else {
      unawaited(
        pos.animateTo(
          next,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void _locate() {
    widget.memory!.manual = false;
    _away.value = false;
    if (_scroll.hasClients) _check(align: true, force: true);
  }

  Widget _row(int index) {
    if (index == -1) return widget.header;
    final active = index == _target;
    // Keep the actual row keyed by its own identity. Moving a GlobalKey
    // between slide widgets would restart image fetches at each page change.
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.row(index, active && widget.subpoint >= 0 ? _marker : null),
        if (active && widget.subpoint < 0)
          Positioned.fill(child: IgnorePointer(child: SizedBox(key: _marker))),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final split = _origin.clamp(-1, widget.count - 1);
    final colors = context.tpColors;
    final view = CustomScrollView(
      key: ValueKey(_center),
      controller: _scroll,
      center: _center,
      slivers: [
        if (split >= 0)
          SliverList.builder(
            itemCount: split + 1,
            itemBuilder: (_, i) => _row(split - i - 1),
          ),
        SliverList.builder(
          key: _center,
          itemCount: widget.count - split,
          itemBuilder: (_, i) => _row(split + i),
        ),
      ],
    );
    return Stack(
      children: [
        Positioned.fill(
          child: NotificationListener<ScrollNotification>(
            onNotification: _onNotification,
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: _onMetrics,
              child: _revealOffset == 0
                  ? view
                  : ClipRect(
                      child: TweenAnimationBuilder<double>(
                        key: ValueKey(_center),
                        tween: Tween(begin: _revealOffset, end: 0.0),
                        duration: _motion(context),
                        curve: Curves.easeOutCubic,
                        builder: (_, offset, child) =>
                            Transform.translate(offset: Offset(0, offset), child: child),
                        child: view,
                      ),
                    ),
            ),
          ),
        ),
        if (widget.memory != null)
          Positioned(
            right: 12,
            left: 12,
            bottom: 8,
            child: ValueListenableBuilder(
              valueListenable: _away,
              builder: (context, away, _) => !away
                  ? const SizedBox.shrink()
                  : Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: FilledButton.icon(
                          onPressed: _locate,
                          icon: const Icon(TpIcons.refresh, size: 14),
                          label: Text('回到当前 ${studyClock(widget.position)}'),
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.brand,
                            foregroundColor: colors.onBrand,
                            elevation: 3,
                            textStyle: TpTypography.badge(colors.onBrand),
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            minimumSize: const Size(0, 34),
                          ),
                        ),
                      ),
                    ),
            ),
          ),
      ],
    );
  }
}
