import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../utils/motion.dart';
import 'tp_hover.dart';

/// Telegram-style radio button: a 2 dp ring that swaps into a filled brand ring
/// plus an expanding center dot over [TgMotion.short].
class TpRadio extends StatefulWidget {
  const TpRadio({
    super.key,
    required this.value,
    this.onChanged,
    this.enabled = true,
    this.size = 20,
    this.semanticLabel,
  });

  final bool value;

  /// Called with `true` when the user selects this radio. The group owns the
  /// exclusive selection state.
  final ValueChanged<bool>? onChanged;

  final bool enabled;
  final double size;
  final String? semanticLabel;

  @override
  State<TpRadio> createState() => _TpRadioState();
}

class _TpRadioState extends State<TpRadio> with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: TgMotion.short,
    value: widget.value ? 1 : 0,
  );

  bool get _reduceMotion => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void didUpdateWidget(covariant TpRadio oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      final double target = widget.value ? 1 : 0;
      if (_reduceMotion) {
        _progress.value = target;
      } else {
        unawaited(
          _progress.animateTo(target, curve: TgMotion.easeOutQuint),
        );
      }
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final bool interactive = widget.enabled && widget.onChanged != null;

    return Semantics(
      container: true,
      inMutuallyExclusiveGroup: true,
      checked: widget.value,
      enabled: widget.enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: interactive && !widget.value ? () => widget.onChanged!(true) : null,
        child: TpHover(
          enabled: widget.enabled,
          overlayBehind: true,
          color: colors.textPrimary,
          alpha: 0.08,
          borderRadius: BorderRadius.circular(widget.size * 0.5 + 6),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Opacity(
              opacity: widget.enabled ? 1 : 0.45,
              child: AnimatedBuilder(
                animation: _progress,
                builder: (context, _) {
                  return CustomPaint(
                    size: Size.square(widget.size),
                    painter: _TpRadioPainter(
                      progress: _progress.value,
                      activeColor: colors.brand,
                      restColor: colors.textMuted,
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TpRadioPainter extends CustomPainter {
  const _TpRadioPainter({
    required this.progress,
    required this.activeColor,
    required this.restColor,
  });

  final double progress;
  final Color activeColor;
  final Color restColor;

  @override
  void paint(Canvas canvas, Size size) {
    final double t = progress.clamp(0.0, 1.0);
    final Offset center = size.center(Offset.zero);
    final double ringRadius = size.width / 2 - 1;

    canvas.drawCircle(
      center,
      ringRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Color.lerp(restColor, activeColor, t)!,
    );

    final double dotRadius = (ringRadius - 3) * t;
    if (dotRadius > 0) {
      canvas.drawCircle(center, dotRadius, Paint()..color = activeColor);
    }
  }

  @override
  bool shouldRepaint(covariant _TpRadioPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.restColor != restColor;
}
