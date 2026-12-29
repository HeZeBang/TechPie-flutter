import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../services/elrc_player_levels.dart';
import '../theme/theme.dart';
import 'elrc_player_timeline.dart';

/// A burst keeps its own target while the native decoder is still seeking.
@immutable
class ElrcSkip {
  const ElrcSkip._(this.direction, this.count, this.start, this.target);
  static const window = Duration(milliseconds: 850);
  final int direction;
  final int count;
  final Duration start;
  final Duration target;

  int get seconds => (target - start).inSeconds.abs();

  static ElrcSkip? next({
    required ElrcSkip? previous,
    required int direction,
    required int step,
    required Duration position,
    required Duration duration,
  }) {
    final base = previous?.target ?? position;
    final target = Duration(
      milliseconds:
          (base.inMilliseconds + direction * step * 1000).clamp(0, duration.inMilliseconds),
    );
    if (base == target) return null;
    final same = previous != null && previous.direction == direction;
    return ElrcSkip._(
      direction,
      same ? previous.count + 1 : 1,
      same ? previous.start : base,
      target,
    );
  }
}

class ElrcSkipOverlay extends StatelessWidget {
  const ElrcSkipOverlay({super.key, required this.skip, required this.duration});

  final ElrcSkip skip;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final forward = skip.direction > 0;
    final side = forward ? Alignment.centerRight : Alignment.centerLeft;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final fraction = duration.inMilliseconds <= 0
        ? 0.0
        : (skip.target.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
    const digits = TextStyle(
      color: Colors.white,
      fontWeight: FontWeight.w700,
      fontSize: 20,
      fontFeatures: TpTypography.tabularFigures,
      shadows: [Shadow(color: Colors.black54, blurRadius: 5)],
    );
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        key: ValueKey((skip.direction, skip.count)),
        tween: Tween(begin: 0.0, end: 1.0),
        duration: reduce ? Duration.zero : ElrcSkip.window,
        builder: (context, progress, child) {
          final opacity = reduce ? 1.0 : ((1 - progress) * 5).clamp(0.0, 1.0);
          return Stack(
            fit: StackFit.expand,
            children: [
              Align(
                alignment: side,
                child: FractionallySizedBox(
                  widthFactor: .44,
                  heightFactor: 1,
                  child: _FeatheredEdge(side: side, opacity: opacity),
                ),
              ),
              Opacity(
                opacity: opacity,
                child: SafeArea(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Align(
                        alignment: side,
                        child: FractionallySizedBox(
                          widthFactor: .34,
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CustomPaint(
                                    key: ValueKey(forward ? 'elrc-forward' : 'elrc-rewind'),
                                    size: const Size(52, 15),
                                    painter: _SkipArrows(forward, reduce ? null : progress),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${forward ? '+' : '−'}${skip.seconds} 秒',
                                    style: digits,
                                  ),
                                  Text(
                                    '→ ${playerTime(skip.target)}',
                                    style:
                                        digits.copyWith(fontSize: 12, fontWeight: FontWeight.w500),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Align(
                        alignment: const Alignment(0, .87),
                        child: FractionallySizedBox(
                          widthFactor: .91,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(TpTokens.radiusBar),
                            child: LinearProgressIndicator(
                              key: const ValueKey('elrc-skip-progress'),
                              minHeight: 4,
                              color: Colors.white,
                              backgroundColor: Colors.white30,
                              value: fraction,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A ShaderMask around a BackdropFilter creates an empty save-layer, which
/// leaves video pixels sharp on Skia. Clip each blur directly to the backdrop.
/// Progressively narrower, lighter strips meet a continuous tint at the tail.
class _FeatheredEdge extends StatelessWidget {
  const _FeatheredEdge({required this.side, required this.opacity});

  final Alignment side;
  final double opacity;
  static const _bands = [
    (0.0, .43, 9.0),
    (.43, .56, 7.0),
    (.56, .66, 5.0),
    (.66, .75, 3.6),
    (.75, .82, 2.4),
    (.82, .89, 1.4),
    (.89, .95, .72),
    (.95, 1.0, .28),
  ];

  @override
  Widget build(BuildContext context) {
    final paintFromLeft = side == Alignment.centerLeft;
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (opacity > 0)
              for (final (start, end, sigma) in _bands)
                Positioned(
                  top: 0,
                  bottom: 0,
                  left: paintFromLeft ? width * start : width * (1 - end),
                  width: width * (end - start),
                  child: ClipRect(
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: sigma * opacity, sigmaY: sigma * opacity),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: side,
                  end: -side,
                  colors: [
                    Colors.black.withValues(alpha: .61 * opacity),
                    Colors.black.withValues(alpha: .53 * opacity),
                    Colors.transparent,
                  ],
                  stops: const [0, .44, 1],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SkipArrows extends CustomPainter {
  const _SkipArrows(this.forward, this.progress);
  final bool forward;
  final double? progress;

  @override
  void paint(Canvas canvas, Size size) {
    // Mirror the entire wave, including its order, when rewinding.
    canvas.save();
    if (!forward) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final phase = progress;
    for (var i = 0; i < 3; i++) {
      final x = i * 19.0;
      final pulse =
          phase == null ? 1.0 : .65 + .35 * math.cos(2 * math.pi * (phase * 1.4 - i * .18));
      canvas.drawPath(
        Path()
          ..moveTo(x, 0)
          ..lineTo(x + 14, size.height / 2)
          ..lineTo(x, size.height)
          ..close(),
        Paint()..color = Colors.white.withValues(alpha: pulse),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SkipArrows oldDelegate) =>
      forward != oldDelegate.forward || progress != oldDelegate.progress;
}

/// Small, bounded blur only behind the capsule. The presentation stays clear.
class ElrcPlayerHud extends StatelessWidget {
  const ElrcPlayerHud({super.key, this.level, this.holdSpeed, this.message});

  final (ElrcLevel, double)? level;
  final double? holdSpeed;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(TpTokens.radiusPill);
    return IgnorePointer(
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: .62),
              borderRadius: radius,
              border: Border.all(color: Colors.white24),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: DefaultTextStyle(
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    fontFeatures: TpTypography.tabularFigures,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (holdSpeed case final rate?) ...[
                        Icon(TpIcons.fastForward, color: context.tpColors.brandInk, size: 20),
                        const SizedBox(width: 5),
                        Text('${rate == rate.round() ? rate.toStringAsFixed(1) : rate}× 临时倍速播放中'),
                      ] else if (level case (final kind, final amount)) ...[
                        Icon(
                          kind == ElrcLevel.brightness
                              ? TpIcons.sun
                              : amount == 0
                                  ? TpIcons.muted
                                  : TpIcons.volume,
                          color: Colors.white,
                          size: 18,
                          semanticLabel: kind == ElrcLevel.brightness ? '亮度' : '系统音量',
                        ),
                        const SizedBox(width: 9),
                        SizedBox(
                          width: 94,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(TpTokens.radiusBar),
                            child: LinearProgressIndicator(
                              color: Colors.white,
                              backgroundColor: Colors.white24,
                              minHeight: 5,
                              value: amount,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 48,
                          child: Text('${(amount * 100).round()}%', textAlign: TextAlign.right),
                        ),
                      ] else
                        Text(message ?? ''),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
