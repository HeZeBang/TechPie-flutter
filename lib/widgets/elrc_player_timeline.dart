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
    required this.onHover,
    this.enabled = true,
  });

  final double duration;
  final double position;
  final List<PlayerMark> marks;
  final List<(int, int)> ranges;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onSeek;
  final ValueChanged<double?> onHover;
  final bool enabled;

  @override
  State<ElrcTimeline> createState() => _ElrcTimelineState();
}

class _ElrcTimelineState extends State<ElrcTimeline> {
  double? _start;
  bool _drag = false;

  double _snap(double position, double width) {
    if (widget.duration <= 0 || width <= 0) return position;
    var result = position;
    var threshold = widget.duration * 6 / width;
    for (final mark in widget.marks) {
      if (mark.subpoint) continue;
      final ms = mark.time.inMilliseconds.toDouble();
      if (ms < 0 || ms > widget.duration) continue;
      if ((ms - position).abs() < threshold) {
        threshold = (ms - position).abs();
        result = ms;
      }
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && widget.duration > 0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: LayoutBuilder(
        builder: (context, box) {
          final width = math.max(1.0, box.maxWidth);
          return MouseRegion(
            onHover: (event) {
              final ms = (event.localPosition.dx / width).clamp(0.0, 1.0) * widget.duration;
              widget.onHover(_snap(ms, width));
            },
            onExit: (_) => widget.onHover(null),
            child: Listener(
              onPointerDown: (event) {
                _start = event.position.dx;
                _drag = false;
              },
              onPointerMove: (event) {
                if (_start != null && (event.position.dx - _start!).abs() > 2) _drag = true;
              },
              onPointerCancel: (_) => _start = null,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackShape: _WatchTrack(widget.duration, widget.ranges, widget.marks),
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
                  semanticFormatterCallback: (ms) => playerTime(Duration(milliseconds: ms.round())),
                  onChanged: enabled ? widget.onChanged : null,
                  onChangeEnd: enabled
                      ? (ms) {
                          widget.onSeek(_start == null || _drag ? ms : _snap(ms, width));
                          _start = null;
                        }
                      : null,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _WatchTrack extends SliderTrackShape with BaseSliderTrackShape {
  const _WatchTrack(this.duration, this.ranges, this.marks);
  final double duration;
  final List<(int, int)> ranges;
  final List<PlayerMark> marks;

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
    double last = -100;
    for (final mark in marks) {
      if (mark.subpoint || mark.time.inMilliseconds > duration || mark.time.isNegative) continue;
      final dx = x(mark.time.inMilliseconds);
      if (dx - last < 6) continue;
      last = dx;
      paint.color = Colors.black54;
      canvas.drawCircle(Offset(dx, y), 4.5, paint);
      paint.color = const Color(0xffffd443);
      canvas.drawCircle(Offset(dx, y), 3.5, paint);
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
