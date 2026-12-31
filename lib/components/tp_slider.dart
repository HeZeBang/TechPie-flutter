import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';

SliderThemeData _tpSliderTheme(TpColors colors) {
  return SliderThemeData(
    trackHeight: 4,
    activeTrackColor: colors.brand,
    inactiveTrackColor: colors.textPrimary.withValues(
      alpha: colors.isDark ? 0.18 : 0.10,
    ),
    thumbColor: Colors.white,
    overlayColor: colors.brand.withValues(alpha: 0.12),
    thumbShape: _TpSliderThumbShape(
      radius: 10,
      borderColor: colors.isDark
          ? Colors.white.withValues(alpha: 0.16)
          : Colors.black.withValues(alpha: 0.12),
    ),
    rangeThumbShape: _TpRangeSliderThumbShape(
      radius: 10,
      borderColor: colors.isDark
          ? Colors.white.withValues(alpha: 0.16)
          : Colors.black.withValues(alpha: 0.12),
    ),
    overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
    showValueIndicator: ShowValueIndicator.onDrag,
    valueIndicatorColor: colors.brand,
    valueIndicatorTextStyle: TextStyle(
      color: colors.onBrand,
      fontSize: 12,
      fontWeight: FontWeight.w600,
    ),
  );
}

/// Single-value slider themed with the PieUI palette and a crisp elevated
/// white thumb that stays legible on light surfaces.
class TpSlider extends StatelessWidget {
  const TpSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.enabled = true,
    this.semanticLabel,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final double min;
  final double max;
  final int? divisions;
  final bool enabled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    return Semantics(
      label: semanticLabel,
      slider: true,
      child: SliderTheme(
        data: _tpSliderTheme(colors),
        child: Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          activeColor: colors.brand,
          onChanged: enabled ? onChanged : null,
          semanticFormatterCallback: semanticLabel == null
              ? null
              : (double value) => '$semanticLabel: ${value.toStringAsFixed(2)}',
        ),
      ),
    );
  }
}

/// Two-handle range slider themed with the PieUI palette.
class TpRangeSlider extends StatelessWidget {
  const TpRangeSlider({
    super.key,
    required this.values,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.enabled = true,
    this.semanticLabel,
  });

  final RangeValues values;
  final ValueChanged<RangeValues>? onChanged;
  final double min;
  final double max;
  final int? divisions;
  final bool enabled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    return Semantics(
      label: semanticLabel,
      child: SliderTheme(
        data: _tpSliderTheme(colors),
        child: RangeSlider(
          values: RangeValues(
            values.start.clamp(min, max),
            values.end.clamp(min, max),
          ),
          min: min,
          max: max,
          divisions: divisions,
          activeColor: colors.brand,
          onChanged: enabled ? onChanged : null,
        ),
      ),
    );
  }
}

class _TpSliderThumbShape extends SliderComponentShape {
  const _TpSliderThumbShape({
    required this.radius,
    required this.borderColor,
  });

  final double radius;
  final Color borderColor;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size.fromRadius(radius);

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
    _paintThumb(context.canvas, center, radius, borderColor);
  }
}

class _TpRangeSliderThumbShape extends RangeSliderThumbShape {
  const _TpRangeSliderThumbShape({
    required this.radius,
    required this.borderColor,
  });

  final double radius;
  final Color borderColor;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size.fromRadius(radius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    bool isDiscrete = false,
    bool isEnabled = false,
    bool? isOnTop,
    TextDirection? textDirection,
    required SliderThemeData sliderTheme,
    Thumb? thumb,
    bool? isPressed,
  }) {
    _paintThumb(context.canvas, center, radius, borderColor);
  }
}

void _paintThumb(
  Canvas canvas,
  Offset center,
  double radius,
  Color borderColor,
) {
  canvas.drawCircle(
    center + const Offset(0, 1.5),
    radius,
    Paint()
      ..color = Colors.black.withValues(alpha: 0.16)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
  );
  canvas.drawCircle(center, radius, Paint()..color = Colors.white);
  canvas.drawCircle(
    center,
    radius - 0.5,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..color = borderColor,
  );
}
