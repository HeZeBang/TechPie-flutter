import 'dart:ui' show Brightness, ImageFilter;

import 'package:flutter/widgets.dart';

/// Telegram's blur3 glass recipe (`BlurredBackgroundProviderImpl.mainTabs()`)
/// combined with `telegram-macos`'s 32-stop quintic smootherstep edge fade
/// (`EdgeEffectView.swift`: `1 - (6t^5 - 15t^4 + 10t^3)`).
abstract final class TgGlass {
  /// Overlay alpha: liquid-glass mode uses 0.85, plain frosted mode 0.76.
  static const double overlayAlpha = 0.76;

  /// The blurred backdrop gets its saturation tripled so content color
  /// survives the heavy blur.
  static const double saturationBoost = 3.0;

  /// Hairline stroke: 0.4dp, top and bottom colors differ (a soft "light
  /// from above" bevel). Light themes use black micro-strokes, dark themes
  /// white micro-highlights.
  static const double strokeWidth = 0.4;
  static const double shadowBlur = 2.667;
  static const double shadowDy = 0.85;

  static Color strokeTop(Brightness brightness) =>
      brightness == Brightness.light ? const Color(0x11000000) : const Color(0x06FFFFFF);

  static Color strokeBottom(Brightness brightness) =>
      brightness == Brightness.light ? const Color(0x20000000) : const Color(0x11FFFFFF);

  static Color shadowColor(Brightness brightness) =>
      brightness == Brightness.light ? const Color(0x20000000) : const Color(0x04FFFFFF);

  /// Inverse src-over solve (`solveSrcColor`, the heart of the recipe):
  /// given the color [behind] the glass and the [target] color the glass
  /// should *end up looking like*, return the translucent overlay to draw —
  /// `src = (target - behind*(1-alpha)) / alpha` per channel.
  static Color solveSrcColor(
    Color behind,
    Color target, {
    double alpha = overlayAlpha,
  }) {
    int solve(double t, double b) => ((t - b * (1 - alpha)) / alpha * 255).round().clamp(0, 255);
    return Color.fromARGB(
      (alpha * 255).round(),
      solve(target.r, behind.r),
      solve(target.g, behind.g),
      solve(target.b, behind.b),
    );
  }

  /// Backdrop filter: gaussian blur then saturation boost (default ×3),
  /// matching Telegram's RenderEffect chain. Pass [saturation] interpolated
  /// from `1.0` to `3.0` for progressive scroll-linked glass transitions.
  static ImageFilter backdrop({
    double sigma = 24,
    double saturation = saturationBoost,
  }) {
    final ImageFilter blur = ImageFilter.blur(sigmaX: sigma, sigmaY: sigma);
    if ((saturation - 1.0).abs() < 0.001) return blur;
    final List<double> matrix = (saturation - saturationBoost).abs() < 0.001
        ? _saturation3
        : _saturationMatrix(saturation);
    return ImageFilter.compose(
      outer: ColorFilter.matrix(matrix),
      inner: blur,
    );
  }

  static List<double> _saturationMatrix(double s) {
    final double sr = (1.0 - s) * 0.213;
    final double sg = (1.0 - s) * 0.715;
    final double sb = (1.0 - s) * 0.072;
    return <double>[
      sr + s, sg, sb, 0, 0,
      sr, sg + s, sb, 0, 0,
      sr, sg, sb + s, 0, 0,
      0, 0, 0, 1, 0,
    ];
  }

  /// Precomputed 32-stop quintic smootherstep positions `[0.0 .. 1.0]`.
  static final List<double> smootherstepStops32 = List<double>.unmodifiable([
    for (var i = 0; i < 32; i++) i / 31.0,
  ]);

  /// Precomputed 32-stop quintic smootherstep weights `1 - (6t^5 - 15t^4 + 10t^3)`
  /// ported directly from `EdgeEffectView.swift` to eliminate Mach-band seams
  /// at scroll-under header and footer boundaries.
  static final List<double> smootherstepWeights32 = List<double>.unmodifiable([
    for (var i = 0; i < 32; i++) _quinticFadeOut(i / 31.0),
  ]);

  static double _quinticFadeOut(double t) {
    final t3 = t * t * t;
    final smooth = t3 * (t * (t * 6.0 - 15.0) + 10.0);
    return (1.0 - smooth).clamp(0.0, 1.0);
  }

  /// Builds a 32-stop quintic smootherstep gradient fading [baseColor] from
  /// [maxAlpha] down to 0 without linear gradient banding.
  static LinearGradient edgeFadeGradient(
    Color baseColor, {
    double maxAlpha = 0.92,
    AlignmentGeometry begin = Alignment.topCenter,
    AlignmentGeometry end = Alignment.bottomCenter,
  }) {
    return LinearGradient(
      begin: begin,
      end: end,
      stops: smootherstepStops32,
      colors: [
        for (final w in smootherstepWeights32)
          baseColor.withValues(alpha: (maxAlpha * w).clamp(0.0, 1.0)),
      ],
    );
  }

  // Luminance-weighted saturation matrix for s = 3:
  // sr = (1-s)*0.213, sg = (1-s)*0.715, sb = (1-s)*0.072.
  static const List<double> _saturation3 = [
    2.574, -1.430, -0.144, 0, 0, //
    -0.426, 1.570, -0.144, 0, 0, //
    -0.426, -1.430, 2.856, 0, 0, //
    0, 0, 0, 1, 0,
  ];
}

/// Optical edge-fade strip (`EdgeEffectView.swift`) that softly feathers
/// scrolling content into a translucent top or bottom chrome bar.
class TgEdgeFadeStrip extends StatelessWidget {
  const TgEdgeFadeStrip({
    super.key,
    required this.color,
    this.height = 18,
    this.maxAlpha = 0.85,
    this.topToBottom = true,
  });

  final Color color;
  final double height;
  final double maxAlpha;
  final bool topToBottom;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: TgGlass.edgeFadeGradient(
              color,
              maxAlpha: maxAlpha,
              begin: topToBottom ? Alignment.topCenter : Alignment.bottomCenter,
              end: topToBottom ? Alignment.bottomCenter : Alignment.topCenter,
            ),
          ),
        ),
      ),
    );
  }
}
