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
    this.scrolledUnder = true,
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

  /// Whether scrolled content is currently underneath the bar.
  ///
  /// When `false` (at scroll offset 0 inside [TpNavScaffold]), the bar blends
  /// cleanly into the canvas with no hairline seam; once content scrolls under,
  /// the frosted blur, bottom hairline and optional [edgeFade] animate in.
  final bool scrolledUnder;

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
    final bool showGlassChrome = glass && scrolledUnder;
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
        defaultVariant: glass
            ? TpIconButtonVariant.glass
            : TpIconButtonVariant.standard,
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

    if (!glass) {
      return Material(color: baseColor, child: content);
    }

    final Color glassFill = TgGlass.solveSrcColor(
      colors.canvas,
      backgroundColor ?? colors.surface,
      alpha: colors.isDark ? 0.78 : TgGlass.overlayAlpha,
    );

    final Widget bar = RepaintBoundary(
      child: ClipRect(
        child: BackdropFilter(
          filter: TgGlass.backdrop(sigma: 24),
          child: AnimatedContainer(
            duration: animDuration,
            curve: TgMotion.easeOutQuint,
            color: showGlassChrome
                ? glassFill
                : baseColor.withValues(alpha: 0.94),
            foregroundDecoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: showGlassChrome
                      ? TgGlass.strokeBottom(colors.brightness)
                      : Colors.transparent,
                  width: 0.5,
                ),
              ),
            ),
            child: Material(
              key: showGlassChrome ? scrolledDividerKey : null,
              type: MaterialType.transparency,
              child: content,
            ),
          ),
        ),
      ),
    );

    if (!edgeFade || !showGlassChrome) return bar;

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        bar,
        Positioned(
          left: 0,
          right: 0,
          bottom: -10,
          child: TgEdgeFadeStrip(
            color: colors.canvas,
            height: 10,
            maxAlpha: colors.isDark ? 0.55 : 0.45,
          ),
        ),
      ],
    );
  }
}
