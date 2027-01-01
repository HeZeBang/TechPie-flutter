import 'dart:math' as math;

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart' show DurationRange;

import '../theme/theme.dart';
import '../utils/platform.dart';
import 'elrc_player_study.dart';

String playerTime(Duration time) {
  final minutes = time.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = time.inSeconds.remainder(60).toString().padLeft(2, '0');
  return time.inHours > 0 ? '${time.inHours}:$minutes:$seconds' : '$minutes:$seconds';
}

String prettyRate(double rate) => '${rate.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}×';

int _firstMarkAfter(List<PlayerMark> marks, Duration position) {
  var low = 0;
  var high = marks.length;
  while (low < high) {
    final middle = (low + high) ~/ 2;
    if (marks[middle].time <= position) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low;
}

PlayerMark? markAt(List<PlayerMark> marks, Duration position) {
  final end = _firstMarkAfter(marks, position);
  return end == 0 ? null : marks[end - 1];
}

/// A single drag sample may cross several points, including a chapter and
/// its first subpoint at the same time. Give the chapter priority either way.
PlayerMark? crossedMark(List<PlayerMark> marks, Duration from, Duration to) {
  final start = _firstMarkAfter(marks, from < to ? from : to);
  final end = _firstMarkAfter(marks, from < to ? to : from);
  if (start == end) return null;
  for (var i = start; i < end; i++) {
    if (!marks[i].subpoint) return marks[i];
  }
  return marks[start];
}

/// Shared by the slider and the fast half of the video surface.
class ElrcTrackGeometry {
  ElrcTrackGeometry(double width, EdgeInsets insets)
      : left = math.min(width / 3, insets.left + 16),
        right = math.min(width / 3, insets.right + 16),
        _width = width;

  final double left;
  final double right;
  final double _width;
  double get length => math.max(1, _width - left - right);
}

/// A tap near a chapter selects it. A drag always keeps its exact value.
class ElrcTimeline extends StatefulWidget {
  const ElrcTimeline({
    super.key,
    required this.duration,
    required this.position,
    required this.marks,
    required this.ranges,
    required this.onChanged,
    required this.onSeek,
    this.onCancel,
    this.enabled = true,
    this.emphasized = false,
    this.bookmarks = const [],
    this.buffered = const [],
  });

  final double duration;
  final double position;
  final List<PlayerMark> marks;
  final List<(int, int)> ranges;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onSeek;
  final VoidCallback? onCancel;
  final bool enabled;
  final bool emphasized;
  final List<Duration> bookmarks;
  final List<DurationRange> buffered;

  @override
  State<ElrcTimeline> createState() => _ElrcTimelineState();
}

class _ElrcTimelineState extends State<ElrcTimeline> with WidgetsBindingObserver {
  int? _pointer;
  Size? _viewSize;
  double? _start;
  PlayerMark? _hoverMark;
  bool _drag = false;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    final view = View.of(context);
    if (_viewSize != view.physicalSize / view.devicePixelRatio) _reset();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _reset();
  }

  void _reset() {
    if (_hoverMark != null) setState(() => _hoverMark = null);
    if (_pointer == null || _cancelled) return;
    _cancelled = true;
    widget.onCancel?.call();
  }

  @override
  void didUpdateWidget(ElrcTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled ||
        oldWidget.duration != widget.duration ||
        oldWidget.marks != widget.marks) {
      _hoverMark = null;
    }
    if (!widget.enabled || oldWidget.duration != widget.duration) {
      if (_pointer != null && !_cancelled) {
        _cancelled = true;
        final pointer = _pointer;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _cancelled && pointer == _pointer) widget.onCancel?.call();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && widget.duration > 0;
    final insets = MediaQuery.systemGestureInsetsOf(context);
    final currentColors = context.tpColors;
    final standard = currentColors.brand == TpTokens.techRedLight ||
        currentColors.brand == TpTokens.techRedDark;
    final videoColors = currentColors.isDark
        ? currentColors
        : TpColors.dark(accent: standard ? null : currentColors.brand);
    final activeColor = videoColors.brand;
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final geometry = ElrcTrackGeometry(width, insets);
        final length = geometry.length;
        final track = _WatchTrack(
          widget.duration,
          widget.ranges,
          widget.buffered,
          widget.marks,
          geometry.left,
          geometry.right,
          widget.bookmarks,
          widget.emphasized,
        );
        final hover = enabled ? _hoverMark : null;
        final cardWidth = math.min(276.0, width);
        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            if (usesIosLiquidGlass() || usesDirectIosUiKitViews())
              Positioned(
                left: math.max(0, geometry.left - TpTokens.space2),
                right: math.max(0, geometry.right - TpTokens.space2),
                height: TpTokens.space5,
                child: IgnorePointer(
                  child: usesIosLiquidGlass()
                      ? const LiquidGlassContainer(
                          config: LiquidGlassConfig(effect: CNGlassEffect.clear),
                          child: SizedBox.expand(),
                        )
                      : const UiKitView(viewType: 'techpie/elrc_timeline_blur'),
                ),
              ),
            MouseRegion(
              onHover: enabled
                  ? (event) {
                      final offset = event.localPosition;
                      final next = (offset.dy - box.maxHeight / 2).abs() <= 12
                          ? track.nearest(offset.dx, length)
                          : null;
                      if (_hoverMark != next) setState(() => _hoverMark = next);
                    }
                  : null,
              onExit: (_) {
                if (_hoverMark != null) setState(() => _hoverMark = null);
              },
              child: Listener(
                onPointerDown: enabled
                    ? (event) {
                        if (_pointer != null) return;
                        if (_hoverMark != null) setState(() => _hoverMark = null);
                        _pointer = event.pointer;
                        final view = View.of(context);
                        _viewSize = view.physicalSize / view.devicePixelRatio;
                        _start = event.localPosition.dx;
                        _drag = false;
                        _cancelled = false;
                      }
                    : null,
                onPointerMove: (event) {
                  final start = _start;
                  if (_pointer != event.pointer || start == null) return;
                  if ((event.localPosition.dx - start).abs() > 2) _drag = true;
                  // Once the slider owns a drag, vertical travel anywhere on
                  // screen is harmless. OS cancellation is still respected.
                },
                onPointerCancel: (event) {
                  if (_pointer != event.pointer) return;
                  _reset();
                  _pointer = null;
                  _start = null;
                },
                onPointerUp: (event) {
                  if (_pointer == event.pointer) _pointer = null;
                },
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackShape: track,
                      thumbShape: _HaloThumbShape(
                        enabledThumbRadius: widget.emphasized ? 6.5 : 5.5,
                      ),
                      thumbColor: Colors.white,
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 13),
                      overlayColor: Colors.white24,
                      trackHeight: 5,
                      activeTrackColor: activeColor,
                      inactiveTrackColor: Colors.white.withValues(alpha: .20),
                      padding: EdgeInsets.zero,
                    ),
                    child: Slider(
                      max: widget.duration,
                      value: widget.position.clamp(0.0, widget.duration),
                      semanticFormatterCallback: (ms) =>
                          playerTime(Duration(milliseconds: ms.round())),
                      onChangeStart: (_) {
                        if (_pointer == null && _start == null) _cancelled = false;
                      },
                      onChanged: enabled
                          ? (ms) {
                              if (!_cancelled) widget.onChanged(ms);
                            }
                          : null,
                      onChangeEnd: enabled
                          ? (ms) {
                              final start = _start;
                              _start = null;
                              // Slider also reports onChangeEnd for a cancelled drag.
                              if (_cancelled) return;
                              final mark =
                                  start == null || _drag || ms == 0 || ms == widget.duration
                                      ? null
                                      : track.nearest(start, length);
                              widget.onSeek(mark?.time.inMilliseconds.toDouble() ?? ms);
                            }
                          : null,
                    ),
                  ),
                ),
              ),
            ),
            if (hover != null)
              Positioned(
                bottom: box.maxHeight / 2 + 14,
                left: (track.x(hover, length) - cardWidth / 2).clamp(0.0, width - cardWidth),
                width: cardWidth,
                child: IgnorePointer(
                  child: _MarkCard(hover, track.neighbours(hover, length)),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _MarkCard extends StatelessWidget {
  const _MarkCard(this.mark, this.count);
  final PlayerMark mark;
  final int count;

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('elrc-mark-card'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: Colors.black87,
          borderRadius: BorderRadius.circular(TpTokens.radiusS),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${playerTime(mark.time)}${count > 1 ? '  ·  附近 $count 个要点' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: TpTokens.bookmarkGold,
                fontSize: 12,
                fontFeatures: TpTypography.tabularFigures,
              ),
            ),
            Text(
              mark.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style:
                  const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14),
            ),
            if (mark.text.isNotEmpty)
              Text(
                mark.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
          ],
        ),
      );
}

class _HaloThumbShape extends SliderComponentShape {
  const _HaloThumbShape({required this.enabledThumbRadius});

  final double enabledThumbRadius;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size.fromRadius(enabledThumbRadius + 3);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final haloRadius = enabledThumbRadius + 2.5 + activationAnimation.value * 1.5;
    canvas.drawCircle(
      center,
      haloRadius,
      Paint()..color = Colors.white.withValues(alpha: .22),
    );
    canvas.drawCircle(
      center.translate(0, 1),
      enabledThumbRadius,
      Paint()..color = Colors.black.withValues(alpha: .35),
    );
    canvas.drawCircle(
      center,
      enabledThumbRadius,
      Paint()..color = sliderTheme.thumbColor ?? Colors.white,
    );
  }
}

class _WatchTrack extends SliderTrackShape with BaseSliderTrackShape {
  const _WatchTrack(
    this.duration,
    this.ranges,
    this.buffered,
    this.marks,
    this.left,
    this.right,
    this.bookmarks,
    this.emphasized,
  );
  final List<Duration> bookmarks;
  final bool emphasized;
  final double duration;
  final List<(int, int)> ranges;
  final List<DurationRange> buffered;
  final List<PlayerMark> marks;

  final double left;
  final double right;

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final rect =
        super.getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme);
    return Rect.fromLTRB(rect.left + left, rect.top, rect.right - right, rect.bottom);
  }

  Iterable<PlayerMark> get visible =>
      marks.where((m) => !m.time.isNegative && m.time.inMilliseconds <= duration);

  double x(PlayerMark mark, double width) => left + width * mark.time.inMilliseconds / duration;

  PlayerMark? nearest(double dx, double width) {
    PlayerMark? result;
    var distance = 7.0;
    for (final mark in visible) {
      final delta = (x(mark, width) - dx).abs();
      if (delta < distance) {
        result = mark;
        distance = delta;
      }
    }
    return result;
  }

  int neighbours(PlayerMark mark, double width) =>
      visible.where((m) => (x(mark, width) - x(m, width)).abs() < 8).length;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    final rect = getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme);
    if (duration <= 0 || rect.isEmpty) return;
    final canvas = context.canvas;
    final paint = Paint();
    final y = rect.center.dy;
    double x(num ms) => rect.left + rect.width * (ms / duration).clamp(0, 1);
    final boundaries = <double>{
      0,
      for (final mark in visible)
        if (!mark.subpoint) mark.time.inMilliseconds.toDouble(),
      duration,
    }.toList()
      ..sort();
    // A shared clipping path keeps buffered fills and both kinds of ticks
    // exactly flush with the segment, including when the track expands.
    final outline = Path();
    final segments = <RRect>[];
    double activeStart = 0, activeEnd = duration;
    for (var i = 1; i < boundaries.length; i++) {
      final start = boundaries[i - 1], end = boundaries[i];
      final active = thumbCenter.dx >= x(start) && (thumbCenter.dx < x(end) || end == duration);
      final height = active && emphasized ? 9.0 : 5.0;
      final segment = Rect.fromLTRB(
        x(start) + (start == 0 ? 0 : 1.75),
        y - height / 2,
        x(end) - (end == duration ? 0 : 1.75),
        y + height / 2,
      );
      if (active) {
        activeStart = start;
        activeEnd = end;
      }
      if (segment.isEmpty) continue;
      final round = Radius.circular(height / 2);
      const inner = Radius.circular(1);
      final rrect = RRect.fromRectAndCorners(
        segment,
        topLeft: start == 0 ? round : inner,
        bottomLeft: start == 0 ? round : inner,
        topRight: end == duration ? round : inner,
        bottomRight: end == duration ? round : inner,
      );
      segments.add(rrect);
      outline.addRRect(rrect);
    }
    canvas.save();
    canvas.clipPath(outline);
    final track = Rect.fromLTRB(rect.left, y - 4.5, rect.right, y + 4.5);
    canvas.drawRect(track, paint..color = sliderTheme.inactiveTrackColor!);
    paint.color = Colors.white.withValues(alpha: .36);
    for (final range in buffered) {
      final startMs = range.start.inMilliseconds;
      final endMs = range.end.inMilliseconds;
      if (endMs <= startMs) continue;
      canvas.drawRect(Rect.fromLTRB(x(startMs), track.top, x(endMs), track.bottom), paint);
    }
    canvas.drawRect(
      Rect.fromLTRB(track.left, track.top, thumbCenter.dx, track.bottom),
      paint..color = sliderTheme.activeTrackColor!,
    );

    void tick(Duration time, double width, Color color) {
      final ms = time.inMilliseconds;
      if (ms < 0 || ms > duration) return;
      // A point at an exact chapter boundary belongs just inside that chapter.
      final boundary = boundaries.contains(ms.toDouble());
      final center = boundary
          ? (ms == duration ? x(ms) - width / 2 : x(ms) + width / 2 + (ms == 0 ? 0 : 1.75))
          : x(ms);
      canvas.drawRect(
        Rect.fromCenter(center: Offset(center, y), width: width, height: track.height),
        paint..color = color,
      );
    }

    for (final point in visible) {
      if (!point.subpoint) continue;
      final ms = point.time.inMilliseconds;
      final highlighted = ms >= activeStart && (ms < activeEnd || activeEnd == duration);
      final color = x(ms) < thumbCenter.dx
          ? Colors.white.withValues(alpha: highlighted ? .40 : .22)
          : Colors.white.withValues(alpha: highlighted ? .58 : .24);
      tick(point.time, 1.5, color);
    }
    for (final time in bookmarks) {
      tick(time, 2.5, TpTokens.bookmarkGold);
    }
    canvas.restore();

    // Draw watch history beneath each segment as a subtle 1.5dp trace so it
    // never muddies the main rail or fills the transparent chapter gaps.
    if (ranges.isNotEmpty) {
      paint.color = Colors.white.withValues(alpha: .32);
      for (final (start, end) in ranges) {
        final leftX = x(start);
        final rightX = x(end);
        if (rightX <= leftX) continue;
        for (final segment in segments) {
          final clampedLeft = math.max(leftX, segment.left);
          final clampedRight = math.min(rightX, segment.right);
          if (clampedRight <= clampedLeft) continue;
          final top = segment.bottom + 1.5;
          canvas.drawRect(Rect.fromLTRB(clampedLeft, top, clampedRight, top + 1.5), paint);
        }
      }
    }
  }
}

class ElrcSeekHint extends StatelessWidget {
  const ElrcSeekHint({
    super.key,
    required this.time,
    required this.duration,
    required this.marks,
    this.delta,
    this.slow,
    this.cancelled = false,
  });

  final Duration time;
  final Duration duration;
  final Duration? delta;
  final bool? slow;
  final bool cancelled;
  final List<PlayerMark> marks;

  @override
  Widget build(BuildContext context) {
    if (cancelled) {
      return Center(
        heightFactor: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: context.tpColors.dangerRed,
            borderRadius: BorderRadius.circular(TpTokens.radiusPill),
          ),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(TpIcons.undo, size: 17, color: Colors.white),
                SizedBox(width: 6),
                Text('松开取消跳转', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
      );
    }
    final current = markAt(marks, time);
    PlayerMark? chapter;
    for (final mark in marks) {
      if (mark.time > time) break;
      if (!mark.subpoint) chapter = mark;
    }
    final trail = [
      if (chapter != null) chapter.title,
      if (current != null && current.subpoint) current.title,
    ].join('  ›  ');
    final change = delta;
    const number = TextStyle(
      color: Colors.white,
      fontFeatures: TpTypography.tabularFigures,
      fontWeight: FontWeight.w600,
      fontSize: 16,
    );
    final card = BoxDecoration(
      color: Colors.black.withValues(alpha: .72),
      border: Border.all(color: Colors.white24),
      borderRadius: BorderRadius.circular(TpTokens.radiusS),
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 360),
            decoration: card,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(playerTime(time), style: number),
                      if (change != null)
                        Text(
                          '  ${change.isNegative ? '−' : '+'}${change.inSeconds.abs()} 秒',
                          style: number.copyWith(color: TpTokens.bookmarkGold, fontSize: 13),
                        ),
                      Text(
                        '  /  ${playerTime(duration)}',
                        style: number.copyWith(color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                if (trail.isNotEmpty)
                  Text(
                    trail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
              ],
            ),
          ),
        ),
        if (slow != null)
          Container(
            margin: const EdgeInsets.only(left: 8),
            decoration: card.copyWith(borderRadius: BorderRadius.circular(TpTokens.radiusPill)),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Text(
              slow! ? '慢速调整' : '快速调整',
              style:
                  const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
      ],
    );
  }
}
