import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../theme/tp_colors.dart';
import '../utils/motion.dart';

/// Telegram 12.4.0+ Liquid Glass capsule switch:
///
/// - Smooth contained stadium track (`44 × 26`) with a pill thumb that glides
///   on [TgMotion.snappySpring] and subtly elongates while pressed (matching
///   Telegram 12.4 / iOS 26 liquid switch physics).
/// - Reserves a clean [haloBox] around the track so the thumb-centered hover /
///   press halo (`haloKey`) is never clipped and never shifts adjacent layout.
class TpSwitch extends StatefulWidget {
  const TpSwitch({
    super.key,
    required this.value,
    this.onChanged,
    this.enabled = true,
    this.showHover = true,
    this.scale = 1,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;

  /// Set false when embedded inside a row that already paints its own hover
  /// feedback (e.g. [TpCell.toggle]).
  final bool showHover;

  final double scale;
  final String? semanticLabel;

  /// Box reserved around the track for the 18 dp thumb halo.
  static const Size haloBox = Size(61, 36);

  /// Key of the circular halo, attached while hover/press feedback is shown.
  static const Key haloKey = ValueKey<String>('tp-switch-halo');

  @override
  State<TpSwitch> createState() => _TpSwitchState();
}

class _TpSwitchState extends State<TpSwitch> with TickerProviderStateMixin {
  static const double _trackWidth = 44;
  static const double _trackHeight = 26;
  static const double _trackLeft = (61 - _trackWidth) / 2;
  static const double _thumbInset = 3;
  static const double _thumbDiameter = _trackHeight - _thumbInset * 2; // 20
  static const double _haloRadius = 18;

  late final AnimationController _progress = AnimationController.unbounded(
    vsync: this,
    value: widget.value ? 1 : 0,
  );
  late final AnimationController _stretch = AnimationController(
    vsync: this,
    duration: TgMotion.fast,
  );
  late final AnimationController _hover = AnimationController(
    vsync: this,
    duration: TgMotion.fast,
  );
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: TgMotion.short,
  );

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  bool get _interactive => widget.enabled && widget.onChanged != null;

  @override
  void didUpdateWidget(covariant TpSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      final double target = widget.value ? 1 : 0;
      if (_reduceMotion) {
        _progress.value = target;
      } else {
        unawaited(
          _progress
              .animateWith(
                SpringSimulation(
                  TgMotion.snappySpring,
                  _progress.value,
                  target,
                  0,
                ),
              )
              .whenComplete(() {
                if (mounted) _progress.value = target;
              }),
        );
      }
    }
    if (!widget.enabled) {
      _hover.value = 0;
      _press.value = 0;
      _stretch.value = 0;
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    _stretch.dispose();
    _hover.dispose();
    _press.dispose();
    super.dispose();
  }

  void _setHovered(bool hovered) {
    if (!_interactive || !widget.showHover) return;
    if (_reduceMotion) {
      _hover.value = hovered ? 1 : 0;
      return;
    }
    unawaited(_hover.animateTo(hovered ? 1 : 0, curve: TgMotion.easeOutQuint));
  }

  void _pressDown(PointerDownEvent event) {
    if (!_interactive) return;
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons != kPrimaryMouseButton) {
      return;
    }
    _press.value = 1;
    if (!_reduceMotion) {
      unawaited(_stretch.animateTo(1, curve: TgMotion.easeOutQuint));
    }
  }

  void _pressUp([PointerEvent? event]) {
    if (!_interactive) return;
    if (_reduceMotion) {
      _press.value = 0;
      _stretch.value = 0;
      return;
    }
    if (_press.value > 0) {
      unawaited(_press.animateTo(0, curve: Curves.easeOut));
    }
    if (_stretch.value > 0) {
      unawaited(_stretch.animateTo(0, curve: TgMotion.easeOutQuint));
    }
  }

  /// Thumb horizontal center inside [TpSwitch.haloBox].
  double _thumbCenterX(double progress) {
    final double p = progress.clamp(0.0, 1.0);
    final double minX = _trackLeft + _thumbInset + _thumbDiameter / 2;
    final double maxX =
        _trackLeft + _trackWidth - _thumbInset - _thumbDiameter / 2;
    return minX + (maxX - minX) * p;
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;

    return Semantics(
      container: true,
      toggled: widget.value,
      enabled: widget.enabled,
      label: widget.semanticLabel,
      child: MouseRegion(
        cursor: _interactive ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => _setHovered(true),
        onExit: (_) => _setHovered(false),
        child: Listener(
          onPointerDown: _pressDown,
          onPointerUp: _pressUp,
          onPointerCancel: _pressUp,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: _interactive ? () => widget.onChanged!(!widget.value) : null,
            child: Opacity(
              opacity: widget.enabled ? 1 : 0.45,
              child: Transform.scale(
                scale: widget.scale,
                alignment: Alignment.center,
                child: AnimatedBuilder(
                  animation: Listenable.merge(<Listenable>[
                    _progress,
                    _stretch,
                    _hover,
                    _press,
                  ]),
                  builder: (BuildContext context, Widget? _) {
                    final double thumbX = _thumbCenterX(_progress.value);
                    final double haloAlpha = math.max(
                      _hover.value * (colors.isDark ? 0.10 : 0.08),
                      _press.value * (colors.isDark ? 0.12 : 0.10),
                    );

                    return SizedBox(
                      width: TpSwitch.haloBox.width,
                      height: TpSwitch.haloBox.height,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: <Widget>[
                          if (haloAlpha > 0)
                            Positioned(
                              left: thumbX - _haloRadius,
                              top: TpSwitch.haloBox.height / 2 - _haloRadius,
                              width: _haloRadius * 2,
                              height: _haloRadius * 2,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  key: TpSwitch.haloKey,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: colors.textPrimary.withValues(
                                      alpha: haloAlpha,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          CustomPaint(
                            size: TpSwitch.haloBox,
                            painter: _TpSwitchPainter(
                              progress: _progress.value,
                              stretch: _stretch.value,
                              trackLeft: _trackLeft,
                              trackWidth: _trackWidth,
                              trackHeight: _trackHeight,
                              thumbInset: _thumbInset,
                              checkedColor: colors.brand,
                              trackColor: colors.textPrimary.withValues(
                                alpha: colors.isDark ? 0.24 : 0.16,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TpSwitchPainter extends CustomPainter {
  const _TpSwitchPainter({
    required this.progress,
    required this.stretch,
    required this.trackLeft,
    required this.trackWidth,
    required this.trackHeight,
    required this.thumbInset,
    required this.checkedColor,
    required this.trackColor,
  });

  final double progress;
  final double stretch;
  final double trackLeft;
  final double trackWidth;
  final double trackHeight;
  final double thumbInset;
  final Color checkedColor;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final double p = progress.clamp(0.0, 1.0);
    final double top = (size.height - trackHeight) / 2;
    final RRect track = RRect.fromRectAndRadius(
      Rect.fromLTWH(trackLeft, top, trackWidth, trackHeight),
      Radius.circular(trackHeight / 2),
    );
    canvas.drawRRect(
      track,
      Paint()..color = Color.lerp(trackColor, checkedColor, p)!,
    );

    // Liquid pill thumb: base circle (20×20) stretches up to +4.5 dp wide while
    // pressed or mid-flight, anchored inward so it stays cleanly inside track.
    final double baseHeight = trackHeight - thumbInset * 2;
    final double motionStretch = math.sin(p * math.pi) * 2.5;
    final double extraWidth = math.max(stretch * 4.5, motionStretch);
    final double thumbWidth = baseHeight + extraWidth;
    final double minLeft = trackLeft + thumbInset;
    final double maxLeft = trackLeft + trackWidth - thumbInset - thumbWidth;
    final double left = minLeft + (maxLeft - minLeft) * p;
    final double thumbTop = top + thumbInset;
    final RRect thumb = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, thumbTop, thumbWidth, baseHeight),
      Radius.circular(baseHeight / 2),
    );

    canvas.drawRRect(
      thumb.shift(const Offset(0, 1)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.16)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawRRect(thumb, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _TpSwitchPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.stretch != stretch ||
      oldDelegate.trackLeft != trackLeft ||
      oldDelegate.trackWidth != trackWidth ||
      oldDelegate.trackHeight != trackHeight ||
      oldDelegate.thumbInset != thumbInset ||
      oldDelegate.checkedColor != checkedColor ||
      oldDelegate.trackColor != trackColor;
}
