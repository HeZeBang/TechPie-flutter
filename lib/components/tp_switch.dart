import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../utils/motion.dart';

/// Telegram-shaped switch: a short 31×14 track with an overhanging 20 dp
/// thumb, animated over [TgMotion.short] with the default (linear) Android
/// switch interpolator.
///
/// The press/hover feedback follows Telegram's `Switch.setDrawRipple(true)`:
/// a **circle centered on the thumb**, radius 18 dp, not a track-shaped pill.
/// The control reserves that halo inside its own box (61×36) so the circle is
/// never clipped and adding it does not shift neighbouring layout.
class TpSwitch extends StatefulWidget {
  const TpSwitch({
    super.key,
    required this.value,
    this.onChanged,
    this.enabled = true,
    this.scale = 1,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;
  final double scale;
  final String? semanticLabel;

  /// Box reserved around the track for the 18 dp halo.
  static const Size haloBox = Size(61, 36);

  /// Key of the circular halo, attached while hover/press feedback is shown.
  static const Key haloKey = ValueKey<String>('tp-switch-halo');

  @override
  State<TpSwitch> createState() => _TpSwitchState();
}

class _TpSwitchState extends State<TpSwitch>
    with TickerProviderStateMixin {
  static const double _padX = 12;
  static const double _trackWidth = 31;
  static const double _trackHeight = 14;
  static const double _thumbRadius = 10;
  static const double _haloRadius = 18;

  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: TgMotion.short,
    value: widget.value ? 1 : 0,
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
        unawaited(_progress.animateTo(target, curve: Curves.linear));
      }
    }
    if (!widget.enabled) {
      _hover.value = 0;
      _press.value = 0;
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    _hover.dispose();
    _press.dispose();
    super.dispose();
  }

  void _setHovered(bool hovered) {
    if (!_interactive) return;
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
  }

  void _pressUp([PointerEvent? event]) {
    if (!_interactive || _press.value == 0) return;
    if (_reduceMotion) {
      _press.value = 0;
      return;
    }
    unawaited(_press.animateTo(0, curve: Curves.easeOut));
  }

  /// Thumb center in the reserved box, following the same 7 → 24 dp travel as
  /// the track.
  double _thumbX(double progress) =>
      _padX + 7 + 17 * progress.clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;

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
                    _hover,
                    _press,
                  ]),
                  builder: (context, _) {
                    final double thumbX = _thumbX(_progress.value);
                    final double haloAlpha = math.max(
                      _hover.value * (colors.isDark ? 0.10 : 0.08),
                      _press.value * (colors.isDark ? 0.12 : 0.10),
                    );
                    // Telegram's switch ripple radius is a fixed 18 dp.
                    const double haloRadius = _haloRadius;

                    return SizedBox(
                      width: TpSwitch.haloBox.width,
                      height: TpSwitch.haloBox.height,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: <Widget>[
                          if (haloAlpha > 0)
                            Positioned(
                              left: thumbX - haloRadius,
                              top: TpSwitch.haloBox.height / 2 - haloRadius,
                              width: haloRadius * 2,
                              height: haloRadius * 2,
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
                              trackLeft: _padX,
                              trackWidth: _trackWidth,
                              trackHeight: _trackHeight,
                              thumbRadius: _thumbRadius,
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
    required this.trackLeft,
    required this.trackWidth,
    required this.trackHeight,
    required this.thumbRadius,
    required this.checkedColor,
    required this.trackColor,
  });

  final double progress;
  final double trackLeft;
  final double trackWidth;
  final double trackHeight;
  final double thumbRadius;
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

    final Offset thumbCenter = Offset(
      trackLeft + 7 + 17 * p,
      size.height / 2,
    );

    canvas.drawCircle(
      thumbCenter + const Offset(0, 1),
      thumbRadius,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.16)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawCircle(thumbCenter, thumbRadius, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _TpSwitchPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.trackLeft != trackLeft ||
      oldDelegate.trackWidth != trackWidth ||
      oldDelegate.trackHeight != trackHeight ||
      oldDelegate.thumbRadius != thumbRadius ||
      oldDelegate.checkedColor != checkedColor ||
      oldDelegate.trackColor != trackColor;
}
