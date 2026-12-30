import 'dart:async';
import 'dart:ui' show PathMetric;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../utils/motion.dart';
import 'tp_hover.dart';

/// Telegram 12.4+ rounded square checkbox: fill and check path share one
/// [TgMotion.short] `easeOutQuint` curve, paired with a tactile spring press
/// bounce (`TgSprings.glassLiftOn` / `glassLiftOff`).
class TpCheckbox extends StatefulWidget {
  const TpCheckbox({
    super.key,
    required this.value,
    this.onChanged,
    this.enabled = true,
    this.showHover = true,
    this.size = 20,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;

  /// Set false when embedded inside a row that already paints its own hover
  /// surface (e.g. [TpCell.checkbox], [TpMultiSelect]).
  final bool showHover;

  final double size;
  final String? semanticLabel;

  @override
  State<TpCheckbox> createState() => _TpCheckboxState();
}

class _TpCheckboxState extends State<TpCheckbox> with TickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: TgMotion.short,
    value: widget.value ? 1 : 0,
  );
  late final AnimationController _scale = AnimationController(
    vsync: this,
    duration: TgMotion.fast,
    lowerBound: 0.90,
    upperBound: 1.0,
    value: 1,
  );

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  bool get _interactive => widget.enabled && widget.onChanged != null;

  @override
  void didUpdateWidget(covariant TpCheckbox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      final double target = widget.value ? 1 : 0;
      if (_reduceMotion) {
        _progress.value = target;
      } else {
        unawaited(_progress.animateTo(target, curve: TgMotion.easeOutQuint));
      }
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    _scale.dispose();
    super.dispose();
  }

  void _pressDown(PointerDownEvent event) {
    if (!_interactive || _reduceMotion) return;
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons != kPrimaryMouseButton) {
      return;
    }
    unawaited(
      _scale.animateTo(
        0.95,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _pressUp([PointerEvent? _]) {
    if (_reduceMotion) {
      _scale.value = 1;
      return;
    }
    unawaited(
      _scale.animateTo(1, duration: TgMotion.fast, curve: TgMotion.easeOutQuint),
    );
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;

    final Widget indicator = Padding(
      padding: const EdgeInsets.all(6),
      child: Opacity(
        opacity: widget.enabled ? 1 : 0.45,
        child: AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[_progress, _scale]),
          builder: (BuildContext context, Widget? _) {
            final Widget painted = CustomPaint(
              size: Size.square(widget.size),
              painter: _TpCheckboxPainter(
                progress: _progress.value,
                fillColor: colors.brand,
                borderColor: colors.textMuted,
                checkColor: colors.onBrand,
              ),
            );
            final double s = _scale.value;
            return (s - 1).abs() > 1e-4
                ? Transform.scale(scale: s, child: painted)
                : painted;
          },
        ),
      ),
    );

    final Widget body = widget.showHover
        ? TpHover(
            enabled: widget.enabled,
            overlayBehind: true,
            color: colors.textPrimary,
            alpha: 0.08,
            borderRadius: BorderRadius.circular(widget.size * 0.5 + 6),
            child: indicator,
          )
        : indicator;

    return Semantics(
      container: true,
      checked: widget.value,
      enabled: widget.enabled,
      label: widget.semanticLabel,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _interactive ? _pressDown : null,
        onPointerUp: _interactive ? _pressUp : null,
        onPointerCancel: _interactive ? _pressUp : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: _interactive ? () => widget.onChanged!(!widget.value) : null,
          child: body,
        ),
      ),
    );
  }
}

class _TpCheckboxPainter extends CustomPainter {
  const _TpCheckboxPainter({
    required this.progress,
    required this.fillColor,
    required this.borderColor,
    required this.checkColor,
  });

  final double progress;
  final Color fillColor;
  final Color borderColor;
  final Color checkColor;

  @override
  void paint(Canvas canvas, Size size) {
    final double t = progress.clamp(0.0, 1.0);
    final Rect box = Offset.zero & size;
    final RRect rounded = RRect.fromRectAndRadius(
      box,
      Radius.circular(size.width * 0.25),
    );

    if (t > 0) {
      canvas.drawRRect(
        rounded,
        Paint()..color = fillColor.withValues(alpha: t),
      );
    }
    if (t < 1) {
      canvas.drawRRect(
        rounded.deflate(0.75),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = borderColor.withValues(alpha: 1 - t),
      );
    }

    final double check = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
    if (check <= 0) return;

    final Path path = Path()
      ..moveTo(size.width * 0.26, size.height * 0.53)
      ..lineTo(size.width * 0.43, size.height * 0.70)
      ..lineTo(size.width * 0.76, size.height * 0.33);
    final Paint checkPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.11
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = checkColor;

    for (final PathMetric metric in path.computeMetrics()) {
      canvas.drawPath(metric.extractPath(0, metric.length * check), checkPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _TpCheckboxPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.fillColor != fillColor ||
      oldDelegate.borderColor != borderColor ||
      oldDelegate.checkColor != checkColor;
}
