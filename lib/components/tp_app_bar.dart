import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/glass.dart';
import '../utils/motion.dart';
import 'tp_icon_button.dart';
import 'tp_tooltip.dart';

/// Broadcasts continuous vertical scroll progression (`0.0..1.0`) from a page
/// scaffold (such as `AdaptiveNavigationScaffold` or `ApplePinnedHeaderLayout`)
/// to its top bar (`TpAppBar` / `BlurredAppBar`) without rebuilding the page
/// body on every scroll frame.
class TpAppBarScrollProgress extends InheritedWidget {
  const TpAppBarScrollProgress({
    super.key,
    required this.progress,
    required super.child,
  });

  final ValueListenable<double> progress;

  static ValueListenable<double>? maybeOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<TpAppBarScrollProgress>()
          ?.progress;

  @override
  bool updateShouldNotify(covariant TpAppBarScrollProgress oldWidget) =>
      oldWidget.progress != progress;
}

/// Shared Telegram-inspired progressive frosted surface used by both
/// [TpAppBar] and `BlurredAppBar` so every top bar in TechPie has identical
/// optical chrome:
///
/// - **At scroll offset 0 (`progress == 0`)**: completely transparent (no
///   blur, no fill, no border, no shadow).
/// - **While scrolling (`0 -> 1`)**: smoothly ramps restrained blur
///   (`0 -> [maxBlurSigma]`, default `12`) and progressive saturation
///   (`1x -> 3x` via [TgGlass.backdrop]) underneath a calm, readable tinted
///   base fill (`86%` light / `84%` dark), paired with a subtle bottom hairline
///   and a soft downward elevation shadow in Light (bright) mode.
/// - **In pure-black AMOLED mode (`colors.isAmoled`)**: renders a pure `#000000`
///   fill with a crisp `0.5dp` bottom hairline (`colors.border`) and no
///   backdrop blur fog so the bar stays true OLED black.
class TpFrostedBarSurface extends StatelessWidget {
  const TpFrostedBarSurface({
    super.key,
    required this.progress,
    required this.child,
    this.tintColor,
    this.maxBlurSigma = 12.0,
    this.lightFillOpacity = 0.86,
    this.darkFillOpacity = 0.84,
  });

  /// Key attached to the pure-black AMOLED bar surface when active, for tests.
  static const Key amoledSurfaceKey = ValueKey<String>(
    'tp-frosted-bar-amoled-surface',
  );

  final double progress;
  final Widget child;
  final Color? tintColor;
  final double maxBlurSigma;
  final double lightFillOpacity;
  final double darkFillOpacity;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final double clamped = progress.clamp(0.0, 1.0);
    final double eased = Curves.easeOutCubic.transform(clamped);

    if (eased <= 0.001) {
      return child;
    }

    final Color surfaceBase = tintColor ?? colors.surface;

    if (colors.isAmoled) {
      final Color fill = surfaceBase.withValues(alpha: eased);
      final Color borderColor =
          colors.border.withValues(alpha: colors.border.a * eased);
      return RepaintBoundary(
        child: DecoratedBox(
          key: amoledSurfaceKey,
          decoration: BoxDecoration(
            color: fill,
            border: Border(bottom: BorderSide(color: borderColor, width: 0.5)),
          ),
          child: child,
        ),
      );
    }

    final double targetAlpha =
        (colors.isDark ? darkFillOpacity : lightFillOpacity).clamp(0.0, 1.0);
    final Color fill = surfaceBase.withValues(alpha: targetAlpha * eased);
    final Color stroke = TgGlass.strokeBottom(colors.brightness);
    final Color borderColor = stroke.withValues(alpha: stroke.a * eased);
    final double sigma = maxBlurSigma * eased;
    final double saturation = 1.0 + 2.0 * eased;

    final Widget blurred = ClipRect(
      child: BackdropFilter(
        filter: TgGlass.backdrop(sigma: sigma, saturation: saturation),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            border: Border(bottom: BorderSide(color: borderColor, width: 0.5)),
          ),
          child: child,
        ),
      ),
    );

    // Paint the soft downward shadow outside ClipRect in Light (bright) mode
    // so it lifts the frosted bar cleanly over scrolling white/light cards.
    if (!colors.isDark) {
      return RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.075 * eased),
                blurRadius: 14,
                offset: const Offset(0, 3),
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.035 * eased),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          child: blurred,
        ),
      );
    }

    return RepaintBoundary(child: blurred);
  }
}

/// Telegram 12.4.0+ frosted Liquid Glass top bar with back affordance,
/// single-line ellipsis title (with hover tooltip when long), optional
/// subtitle, trailing actions, and scroll-under optical transition.
///
/// Pair with [TpNavScaffold] so long scrollable content automatically starts
/// below the bar, scrolls behind the frosted glass, and activates [scrolledUnder]
/// without manual top-padding boilerplate.
class TpAppBar extends StatelessWidget implements PreferredSizeWidget {
  const TpAppBar({
    super.key,
    required this.title,
    this.subtitle,
    this.unscrolledTitle,
    this.leading,
    this.showBack = false,
    this.onBack,
    this.actions = const <Widget>[],
    this.backgroundColor,
    this.bottom,
    this.glass = true,
    this.flat = false,
    this.scrolledUnder = true,
    this.scrollProgress,
    this.titleOpacity = 1.0,
    this.edgeFade = true,
  });

  final String title;
  final String? subtitle;

  /// Optional widget shown in the title slot while [titleOpacity] is low
  /// (e.g., a compact brand lockup at scroll offset 0 that crossfades out as
  /// the compact scrolled [title] glides in over it).
  final Widget? unscrolledTitle;
  final Widget? leading;
  final bool showBack;
  final VoidCallback? onBack;
  final List<Widget> actions;
  final Color? backgroundColor;
  final PreferredSizeWidget? bottom;

  /// Enables Telegram 12.4 frosted glass backdrop blur + specular bottom line.
  final bool glass;

  /// Renders a flat solid bar (`backgroundColor ?? colors.canvas`) with no
  /// frosted blur, gradient, elevation shadow, or bottom hairline — ideal when
  /// a fixed switcher bar sits directly beneath the app bar.
  final bool flat;

  /// Whether scrolled content is currently underneath the bar.
  ///
  /// When [scrollProgress] is omitted, maps to `1.0` when `true` and `0.0`
  /// when `false`. Prefer passing continuous [scrollProgress] (`0.0..1.0`) for
  /// Telegram Settings-style progressive gradient fade-in while scrolling.
  final bool scrolledUnder;

  /// Optional continuous scroll progression in `[0.0, 1.0]` driving the
  /// progressive frosted blur, vertical canvas gradient veil, and bottom
  /// smootherstep edge fade without any abrupt binary jump.
  final double? scrollProgress;

  /// Opacity of the compact title/subtitle (used by [TpNavScaffold] when
  /// collapsing a large scroll header into the compact bar).
  final double titleOpacity;

  /// Renders a soft [TgEdgeFadeStrip] directly beneath the bar while
  /// [scrolledUnder] is true so scrolling cards dissolve gently under glass.
  final bool edgeFade;

  /// Key attached to the scroll-under hairline divider, for tests.
  static const Key scrolledDividerKey = ValueKey<String>(
    'tp-app-bar-scrolled-divider',
  );

  static const double toolbarHeight = 56;

  @override
  Size get preferredSize =>
      Size.fromHeight(toolbarHeight + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final Duration animDuration = appAnimationDuration(context, TgMotion.fast);
    final Color baseColor = backgroundColor ?? colors.canvas;
    final double rawProgress =
        (scrollProgress ?? (scrolledUnder ? 1.0 : 0.0)).clamp(0.0, 1.0);
    final double glassProgress = (glass && !flat) ? rawProgress : 0.0;
    final bool showGlassChrome = glassProgress > 0.02;
    final double clampedTitleOpacity = titleOpacity.clamp(0.0, 1.0);

    final Widget scrolledTitle = IgnorePointer(
      ignoring: clampedTitleOpacity < 0.05,
      child: Opacity(
        opacity: clampedTitleOpacity,
        child: Transform.translate(
          offset: Offset(
            0,
            unscrolledTitle != null ? (1.0 - clampedTitleOpacity) * 6.0 : 0.0,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              TpTooltip(
                message: title,
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.3,
                    color: colors.textPrimary,
                    fontFamilyFallback: TpTypography.fontFamilyFallback,
                  ),
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty)
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TpTypography.itemMeta(colors),
                ),
            ],
          ),
        ),
      ),
    );

    final Widget titleColumn = unscrolledTitle == null
        ? AnimatedOpacity(
            opacity: clampedTitleOpacity,
            duration: animDuration,
            curve: TgMotion.easeOutQuint,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                TpTooltip(
                  message: title,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.3,
                      color: colors.textPrimary,
                      fontFamilyFallback: TpTypography.fontFamilyFallback,
                    ),
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TpTypography.itemMeta(colors),
                  ),
              ],
            ),
          )
        : Stack(
            alignment: AlignmentDirectional.centerStart,
            children: <Widget>[
              IgnorePointer(
                ignoring: clampedTitleOpacity > 0.95,
                child: Opacity(
                  opacity: (1.0 - clampedTitleOpacity).clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(0, -clampedTitleOpacity * 6.0),
                    child: unscrolledTitle,
                  ),
                ),
              ),
              scrolledTitle,
            ],
          );

    final Widget content = SafeArea(
      bottom: false,
      child: TpIconButtonTheme(
        defaultVariant: TpIconButtonVariant.standard,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: TpTokens.space3,
            vertical: TpTokens.space1,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                height: 48,
                child: Row(
                  children: <Widget>[
                    if (leading != null) ...<Widget>[
                      leading!,
                      const SizedBox(width: TpTokens.space2),
                    ] else if (showBack) ...<Widget>[
                      TpIconButton(
                        icon: TpIcons.chevronLeft,
                        tooltip: '返回',
                        onPressed:
                            onBack ?? () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: TpTokens.space2),
                    ] else
                      const SizedBox(width: TpTokens.space1),
                    Expanded(child: titleColumn),
                    if (actions.isNotEmpty) ...<Widget>[
                      const SizedBox(width: TpTokens.space2),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          for (var i = 0; i < actions.length; i++) ...<Widget>[
                            if (i > 0) const SizedBox(width: TpTokens.space2),
                            actions[i],
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (bottom != null) bottom!,
            ],
          ),
        ),
      ),
    );

    if (!glass || flat) {
      return Material(
        color: baseColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        child: content,
      );
    }

    return TpFrostedBarSurface(
      progress: glassProgress,
      tintColor: backgroundColor ?? colors.surface,
      child: Material(
        key: showGlassChrome ? scrolledDividerKey : null,
        type: MaterialType.transparency,
        child: content,
      ),
    );
  }
}
