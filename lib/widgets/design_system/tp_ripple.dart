import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../theme/tp_colors.dart';
import '../../utils/motion.dart';

/// Telegram-style press surface.
///
/// Two independent behaviours, matching Telegram Android:
/// - **Ripple** (its `RippleDrawableSafe`): the wave grows from the touch point
///   with `easeOutQuint`, stays at full opacity while the finger is held, and
///   fades out over 200 ms after release. It is clipped to the shape, so a
///   filled button reads as a tinted flood rather than a Material splash.
/// - **Bounce** (its `ButtonBounce`): the content dips to [pressedScale] with
///   the `glassLiftOn` spring and returns with `glassLiftOff`, i.e. a fast
///   press and a long, slightly overshooting release.
class TpRipple extends StatefulWidget {
  const TpRipple({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.color,
    this.rippleAlpha = 0.16,
    this.borderRadius,
    this.pressedScale = 1,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Wave color; defaults to the theme's primary text color.
  final Color? color;

  /// Opacity of the fully-grown wave.
  final double rippleAlpha;

  /// Clips both the child and the wave to this radius.
  final BorderRadius? borderRadius;

  /// Scale held while the pointer is down; `1` disables the bounce.
  final double pressedScale;

  final bool enabled;

  /// Key of the wave layer; attached while the wave is drawn.
  static const Key rippleKey = ValueKey<String>('tp-ripple-wave');

  /// Key of the pointer-hover tint (desktop/鼠标); attached while hovering.
  static const Key hoverKey = ValueKey<String>('tp-ripple-hover');

  @override
  State<TpRipple> createState() => _TpRippleState();
}

class _TpRippleState extends State<TpRipple> with TickerProviderStateMixin {
  /// Conservative critically-damped release curve (no exaggerated jelly bounce).
  static const Duration _pressIn = Duration(milliseconds: 90);
  static const Duration _pressOut = TgMotion.fast;

  late final AnimationController _expand = AnimationController(
    vsync: this,
    duration: TgMotion.medium,
  );
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: TgMotion.short,
  );
  late final AnimationController _scale = AnimationController(
    vsync: this,
    duration: _pressOut,
    lowerBound: 0.85,
    upperBound: 1.0,
    value: 1,
  );
  late final AnimationController _hover = AnimationController(
    vsync: this,
    duration: TgMotion.fast,
  );

  bool _hovered = false;

  int? _pointer;
  Offset? _downPosition;
  Offset? _waveOrigin;
  bool _dragged = false;

  bool get _interactive => widget.enabled && (widget.onTap != null || widget.onLongPress != null);

  bool get _reduceMotion => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void didUpdateWidget(covariant TpRipple oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _pointer != null) {
      _reset();
    }
  }

  @override
  void dispose() {
    _expand.dispose();
    _fade.dispose();
    _scale.dispose();
    _hover.dispose();
    super.dispose();
  }

  void _reset() {
    _pointer = null;
    _downPosition = null;
    _dragged = false;
    _expand.value = 0;
    _fade.value = 0;
    _scale.value = 1;
  }

  void _setHovered(bool hovered) {
    if (_hovered == hovered) return;
    _hovered = hovered;
    if (!_interactive) return;
    if (_reduceMotion) {
      _hover.value = hovered ? 1 : 0;
      return;
    }
    unawaited(
      _hover.animateTo(hovered ? 1 : 0, curve: TgMotion.easeOutQuint),
    );
  }

  void _handleDown(PointerDownEvent event) {
    if (!mounted || !_interactive || _pointer != null) return;
    if (event.kind == PointerDeviceKind.mouse && event.buttons != kPrimaryMouseButton) {
      return;
    }
    _pointer = event.pointer;
    _downPosition = event.position;
    _dragged = false;
    _waveOrigin = event.localPosition;

    if (_reduceMotion) {
      _expand.value = 1;
      _fade.value = 1;
      _scale.value = widget.pressedScale;
      return;
    }
    _expand.value = 0;
    _fade.value = 1;
    unawaited(_expand.forward());
    _pressOn();
  }

  void _pressOn() {
    if (!mounted || widget.pressedScale == 1) return;
    unawaited(
      _scale.animateTo(
        widget.pressedScale.clamp(0.85, 1.0),
        duration: _pressIn,
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _pressOff() {
    if (!mounted || widget.pressedScale == 1) return;
    if (_reduceMotion) {
      _scale.value = 1;
      return;
    }
    unawaited(
      _scale.animateTo(
        1,
        duration: _pressOut,
        curve: TgMotion.easeOutQuint,
      ),
    );
  }

  void _fadeWave({required bool immediate}) {
    if (!mounted) return;
    if (_reduceMotion || immediate) {
      _fade.value = 0;
      return;
    }
    unawaited(_fade.animateTo(0, curve: Curves.easeOut));
  }

  void _handleMove(PointerMoveEvent event) {
    if (!mounted) return;
    if (event.pointer != _pointer || _dragged || _downPosition == null) return;
    if ((event.position - _downPosition!).distance <= kTouchSlop) return;
    _dragged = true;
    // Dragging off the target fades the wave out instead of cutting it.
    _fadeWave(immediate: false);
    _pressOff();
  }

  void _handleUp(PointerUpEvent event) {
    if (!mounted) return;
    if (event.pointer != _pointer) return;
    _pointer = null;
    _downPosition = null;
    _dragged = false;
    _fadeWave(immediate: false);
    _pressOff();
  }

  void _handleCancel(PointerCancelEvent event) {
    if (!mounted) return;
    if (event.pointer != _pointer) return;
    _pointer = null;
    _downPosition = null;
    _dragged = false;
    _fadeWave(immediate: false);
    _pressOff();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final Color waveColor = widget.color ?? colors.textPrimary;
    final BorderRadius? radius = widget.borderRadius;

    Widget body = AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        _expand,
        _fade,
        _scale,
        _hover,
      ]),
      builder: (context, child) {
        final bool waveVisible = _fade.value > 0 && _expand.value > 0;

        Widget layered = Stack(
          fit: StackFit.passthrough,
          children: [
            child ?? const SizedBox.shrink(),
            if (_hover.value > 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    key: TpRipple.hoverKey,
                    color: waveColor.withValues(
                      alpha: widget.rippleAlpha * 0.4 * _hover.value,
                    ),
                  ),
                ),
              ),
            if (waveVisible)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    key: TpRipple.rippleKey,
                    painter: _TpRippleWavePainter(
                      grow: _expand.value,
                      alpha: widget.rippleAlpha * _fade.value,
                      origin: _waveOrigin ?? Offset.zero,
                      color: waveColor,
                      borderRadius: radius,
                    ),
                  ),
                ),
              ),
          ],
        );
        if (radius != null) {
          layered = ClipRRect(borderRadius: radius, child: layered);
        }
        final double scale = _scale.value;
        if ((scale - 1).abs() > 1e-4) {
          layered = Transform.scale(scale: scale, child: layered);
        }
        return layered;
      },
      child: widget.child,
    );

    return MouseRegion(
      cursor: _interactive ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => _setHovered(true),
      onExit: (_) => _setHovered(false),
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _interactive ? _handleDown : null,
        onPointerMove: _interactive ? _handleMove : null,
        onPointerUp: _interactive ? _handleUp : null,
        onPointerCancel: _interactive ? _handleCancel : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled ? widget.onTap : null,
          onLongPress: widget.enabled ? widget.onLongPress : null,
          child: body,
        ),
      ),
    );
  }
}

class _TpRippleWavePainter extends CustomPainter {
  const _TpRippleWavePainter({
    required this.grow,
    required this.alpha,
    required this.origin,
    required this.color,
    required this.borderRadius,
  });

  final double grow;
  final double alpha;
  final Offset origin;
  final Color color;
  final BorderRadius? borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || alpha <= 0) return;
    final double t = TgMotion.easeOutQuint.transform(grow.clamp(0.0, 1.0));
    final double radius = _maxRadius(size) * t;
    if (radius <= 0) return;

    canvas.save();
    canvas.clipRRect(
      borderRadius?.toRRect(Offset.zero & size) ??
          RRect.fromRectAndRadius(Offset.zero & size, Radius.zero),
    );
    canvas.drawCircle(
      origin,
      radius,
      Paint()..color = color.withValues(alpha: alpha),
    );
    canvas.restore();
  }

  double _maxRadius(Size size) {
    final double dx = math.max(origin.dx, size.width - origin.dx);
    final double dy = math.max(origin.dy, size.height - origin.dy);
    return math.sqrt(dx * dx + dy * dy) * 1.02;
  }

  @override
  bool shouldRepaint(covariant _TpRippleWavePainter oldDelegate) =>
      oldDelegate.grow != grow ||
      oldDelegate.alpha != alpha ||
      oldDelegate.origin != origin ||
      oldDelegate.color != color ||
      oldDelegate.borderRadius != borderRadius;
}
