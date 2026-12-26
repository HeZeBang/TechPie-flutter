import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'elrc_player_study.dart';

String playerTime(Duration time) {
  final minutes = time.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = time.inSeconds.remainder(60).toString().padLeft(2, '0');
  return time.inHours > 0 ? '${time.inHours}:$minutes:$seconds' : '$minutes:$seconds';
}

String prettyRate(double rate) => '${rate.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}×';

PlayerMark? markAt(List<PlayerMark> marks, Duration position) {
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
  return low == 0 ? null : marks[low - 1];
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
  });

  final double duration;
  final double position;
  final List<PlayerMark> marks;
  final List<(int, int)> ranges;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onSeek;
  final VoidCallback? onCancel;
  final bool enabled;

  @override
  State<ElrcTimeline> createState() => _ElrcTimelineState();
}

class _ElrcTimelineState extends State<ElrcTimeline> with WidgetsBindingObserver {
  int? _pointer;
  double? _start;
  double? _hoverX;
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
  void didChangeMetrics() => _reset();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _reset();
  }

  void _reset() {
    if (_hoverX != null) setState(() => _hoverX = null);
    if (_pointer == null || _cancelled) return;
    _cancelled = true;
    widget.onCancel?.call();
  }

  @override
  void didUpdateWidget(ElrcTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled || oldWidget.duration != widget.duration) {
      _hoverX = null;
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
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final left = math.min(width / 3, insets.left + 16);
        final right = math.min(width / 3, insets.right + 16);
        final length = math.max(1.0, width - left - right);
        final track = _WatchTrack(widget.duration, widget.ranges, widget.marks, left, right);
        final hover = _hoverX == null ? null : track.nearest(_hoverX!, length);
        final cardWidth = math.min(276.0, width);
        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            MouseRegion(
              onHover: enabled
                  ? (event) {
                      final offset = event.localPosition;
                      final dx = (offset.dy - box.maxHeight / 2).abs() <= 12 ? offset.dx : null;
                      if (_hoverX != dx) setState(() => _hoverX = dx);
                    }
                  : null,
              onExit: (_) {
                if (_hoverX != null) setState(() => _hoverX = null);
              },
              child: Listener(
                onPointerDown: enabled
                    ? (event) {
                        if (_pointer != null) return;
                        if (_hoverX != null) setState(() => _hoverX = null);
                        _pointer = event.pointer;
                        _start = event.localPosition.dx;
                        _drag = false;
                        _cancelled = false;
                      }
                    : null,
                onPointerMove: (event) {
                  final start = _start;
                  if (_pointer != event.pointer || start == null) return;
                  if ((event.localPosition.dx - start).abs() > 2) _drag = true;
                  if (event.localPosition.dy < -24 || event.localPosition.dy > box.maxHeight + 24) {
                    _reset();
                  }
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
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                      thumbColor: Colors.white,
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 13),
                      overlayColor: Colors.white24,
                      trackHeight: 4,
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
        decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(10)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${playerTime(mark.time)}${count > 1 ? '  ·  附近 $count 个要点' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xffffd443), fontSize: 12),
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

class _WatchTrack extends SliderTrackShape with BaseSliderTrackShape {
  const _WatchTrack(this.duration, this.ranges, this.marks, this.left, this.right);
  final double duration;
  final List<(int, int)> ranges;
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
    final canvas = context.canvas;
    final paint = Paint()..color = Colors.white38;
    final y = rect.center.dy;
    canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(3)), paint);
    if (duration <= 0) return;
    double x(int ms) => rect.left + rect.width * (ms / duration).clamp(0, 1);
    paint.color = const Color(0xff48dbb9);
    for (final (start, end) in ranges) {
      canvas.drawRect(Rect.fromLTRB(x(start), rect.top, x(end), rect.bottom), paint);
    }
    if (ranges.isEmpty) {
      // Use a subdued progress indicator until the first watched range is available.
      paint.color = Colors.white60;
      canvas.drawRect(Rect.fromLTRB(rect.left, rect.top, thumbCenter.dx, rect.bottom), paint);
    }
    // Paint outlines first so overlapping markers form a continuous gold
    // group. Each time remains independently addressable by proximity.
    for (final outline in [true, false]) {
      paint.color = outline ? Colors.black54 : const Color(0xffffd443);
      for (final mark in visible) {
        final radius = mark.subpoint ? 2.25 : 3.5;
        canvas.drawCircle(
          Offset(x(mark.time.inMilliseconds), y),
          radius + (outline ? 1 : 0),
          paint,
        );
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
    this.cancelled = false,
  });

  final Duration time;
  final Duration duration;
  final Duration? delta;
  final bool cancelled;
  final List<PlayerMark> marks;

  @override
  Widget build(BuildContext context) {
    final mark = markAt(marks, time);
    final change = delta;
    return IgnorePointer(
      child: Center(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          constraints: const BoxConstraints(maxWidth: 380),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(12)),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: 260,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (cancelled)
                    const Text('松开取消跳转', style: TextStyle(color: Colors.amber, fontSize: 15))
                  else ...[
                    Text(
                      '${change == null ? '' : '${change.isNegative ? '−' : '+'}${change.inSeconds.abs()} 秒  ·  '}${playerTime(time)} / ${playerTime(duration)}',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                    if (mark != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        '●  ${mark.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Color(0xffffd443), fontSize: 14),
                      ),
                      if (mark.text.isNotEmpty)
                        Text(
                          mark.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
