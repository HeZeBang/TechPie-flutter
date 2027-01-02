import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../utils/glass.dart';

export '../utils/glass.dart' show TgEdgeFadeStrip;

/// Telegram 12.4.0+ Liquid Glass surface primitive (`BlurredBackgroundDrawable`
/// + `TgGlass` blur3 recipe).
///
/// Renders a RepaintBoundary-isolated backdrop blur with 3× luminance-weighted
/// saturation boost (so underlying colors stay vivid through the frost), an
/// inverse src-over tinted glass fill, a directional 0.4 dp top-to-bottom
/// specular bevel stroke, and an optional soft elevation shadow.
///
/// When [enabled] is false (or animations/transparency are disabled by caller),
/// falls back cleanly to a solid [TpColors.surface] with the same radius and
/// border geometry.
class TpGlassSurface extends StatelessWidget {
  const TpGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(
      Radius.circular(TpTokens.radiusM),
    ),
    this.blurSigma = 24,
    this.alpha,
    this.tintColor,
    this.behindColor,
    this.elevated = true,
    this.showStroke = true,
    this.enabled = true,
    this.padding,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double blurSigma;

  /// Translucent fill opacity. Defaults to [TgGlass.overlayAlpha] (0.76) in
  /// light mode and 0.80 in dark mode for crisp legibility.
  final double? alpha;

  /// Target perceived glass color. Defaults to [TpColors.surface].
  final Color? tintColor;

  /// Expected backdrop color for inverse src-over solving. Defaults to
  /// [TpColors.canvas].
  final Color? behindColor;

  /// Whether to paint the subtle Liquid Glass elevation shadow.
  final bool elevated;

  /// Whether to paint the 0.4 dp directional top-to-bottom glass bevel.
  final bool showStroke;

  /// Disables the backdrop blur filter when false (falls back to solid fill).
  final bool enabled;

  final EdgeInsetsGeometry? padding;

  /// Key attached to the backdrop blur layer when glass rendering is active.
  static const Key backdropKey = ValueKey<String>('tp-glass-backdrop');

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final Brightness brightness = colors.brightness;
    final Color target = tintColor ?? colors.surface;
    final Color behind = behindColor ?? colors.canvas;
    final double resolvedAlpha = alpha ?? (colors.isDark ? 0.80 : TgGlass.overlayAlpha);

    final Widget inner = padding == null
        ? child
        : Padding(padding: padding!, child: child);

    if (!enabled) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: target,
          borderRadius: borderRadius,
          border: showStroke && colors.isDark
              ? Border.all(color: colors.divider, width: 0.5)
              : null,
          boxShadow: elevated ? _shadows(brightness) : null,
        ),
        child: ClipRRect(borderRadius: borderRadius, child: inner),
      );
    }

    final Color fill = TgGlass.solveSrcColor(
      behind,
      target,
      alpha: resolvedAlpha,
    );

    final Widget surface = Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: borderRadius,
      ),
      clipBehavior: Clip.antiAlias,
      child: inner,
    );

    // Clip the blurred backdrop independently from the fill so antialiased
    // corners blend smoothly instead of showing a 1 px bright halo seam.
    Widget glass = RepaintBoundary(
      child: Stack(
        fit: StackFit.passthrough,
        children: <Widget>[
          Positioned.fill(
            child: ClipRRect(
              borderRadius: borderRadius,
              child: BackdropFilter(
                key: backdropKey,
                filter: TgGlass.backdrop(sigma: blurSigma),
                child: const SizedBox.expand(),
              ),
            ),
          ),
          surface,
          if (showStroke)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _TpGlassBevelPainter(
                    top: TgGlass.strokeTop(brightness),
                    bottom: TgGlass.strokeBottom(brightness),
                    borderRadius: borderRadius,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (elevated) {
      glass = CustomPaint(
        painter: _TpGlassShadowPainter(
          shadows: _shadows(brightness),
          borderRadius: borderRadius,
        ),
        child: glass,
      );
    }

    return glass;
  }

  static List<BoxShadow> _shadows(Brightness brightness) {
    final bool isDark = brightness == Brightness.dark;
    return <BoxShadow>[
      BoxShadow(
        color: TgGlass.shadowColor(brightness),
        blurRadius: TgGlass.shadowBlur,
        offset: const Offset(0, TgGlass.shadowDy),
      ),
      BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.08),
        blurRadius: isDark ? 20 : 14,
        offset: const Offset(0, 4),
      ),
    ];
  }
}

/// Paints elevation shadows strictly *outside* the glass silhouette so no dark
/// shadow fill is ever rasterized behind a translucent [BackdropFilter].
class _TpGlassShadowPainter extends CustomPainter {
  const _TpGlassShadowPainter({
    required this.shadows,
    required this.borderRadius,
  });

  final List<BoxShadow> shadows;
  final BorderRadius borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || shadows.isEmpty) return;
    final Rect rect = Offset.zero & size;
    final RRect rrect = borderRadius.toRRect(rect);
    double maxExtent = 0;
    for (final BoxShadow shadow in shadows) {
      final double extent =
          shadow.blurRadius * 2 +
          shadow.spreadRadius.abs() +
          shadow.offset.distance +
          8;
      if (extent > maxExtent) maxExtent = extent;
    }
    final Path outsideClip = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect.inflate(maxExtent))
      ..addRRect(rrect);
    canvas.save();
    canvas.clipPath(outsideClip);
    for (final BoxShadow shadow in shadows) {
      final RRect shadowRRect = rrect
          .shift(shadow.offset)
          .inflate(shadow.spreadRadius);
      canvas.drawRRect(shadowRRect, shadow.toPaint());
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TpGlassShadowPainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius ||
      !listEquals(oldDelegate.shadows, shadows);
}

class _TpGlassBevelPainter extends CustomPainter {
  const _TpGlassBevelPainter({
    required this.top,
    required this.bottom,
    required this.borderRadius,
  });

  final Color top;
  final Color bottom;
  final BorderRadius borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Rect rect = (Offset.zero & size).deflate(TgGlass.strokeWidth / 2);
    final RRect rrect = borderRadius.toRRect(rect);
    final Paint paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = TgGlass.strokeWidth
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[top, bottom],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _TpGlassBevelPainter oldDelegate) =>
      oldDelegate.top != top ||
      oldDelegate.bottom != bottom ||
      oldDelegate.borderRadius != borderRadius;
}
