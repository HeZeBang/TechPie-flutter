import 'package:flutter/material.dart';
import 'package:techpie/components/tp_app_bar.dart';
import 'package:techpie/components/tp_icon_button.dart';
import 'package:techpie/theme/theme.dart';
import 'package:techpie/utils/platform.dart';
import 'package:techpie/widgets/page_refresh.dart';

/// Unified translucent top bar backed by [TpFrostedBarSurface] — matches
/// [TpAppBar] identically with frameless circular PieUI action buttons,
/// transparent resting state at scroll offset 0, progressive blur + saturation
/// + readable frosted base fill on scroll, and soft Light-mode elevation shadow.
///
/// Set [flat] to `true` when a non-scrolling switcher strip sits directly
/// beneath the app bar (e.g. `SchedulePage`) to disable frosted blur, gradient,
/// elevation shadow, and bottom hairline, rendering a clean flat
/// `backgroundColor ?? colors.canvas` surface instead.
class BlurredAppBar extends StatelessWidget implements PreferredSizeWidget {
  const BlurredAppBar({
    super.key,
    this.leading,
    this.automaticallyImplyLeading = true,
    this.title,
    this.actions,
    this.bottom,
    this.centerTitle,
    this.titleSpacing,
    this.leadingWidth,
    this.elevation = 0,
    this.blurSigma = 12,
    this.backgroundOpacity = 0.86,
    this.backgroundColor,
    this.foregroundColor,
    this.scrollProgress,
    this.flat = false,
  });

  /// Key attached to the flat non-frosted surface when [flat] is `true`.
  static const Key flatSurfaceKey = ValueKey<String>(
    'blurred-app-bar-flat-surface',
  );

  final Widget? leading;
  final bool automaticallyImplyLeading;
  final Widget? title;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;
  final bool? centerTitle;
  final double? titleSpacing;
  final double? leadingWidth;
  final double elevation;
  final double blurSigma;
  final double backgroundOpacity;
  final Color? backgroundColor;
  final Color? foregroundColor;

  /// Optional explicit scroll progression in `[0.0, 1.0]`. When omitted,
  /// automatically listens to an ancestor [TpAppBarScrollProgress] (provided
  /// by `AdaptiveNavigationScaffold` / `ApplePinnedHeaderLayout`), or defaults
  /// to `1.0` when mounted standalone.
  final double? scrollProgress;

  /// Disables frosted blur, scroll-elevation shadow, and bottom hairline,
  /// painting a clean flat [backgroundColor] (defaulting to `colors.canvas`).
  final bool flat;

  @override
  Size get preferredSize => Size.fromHeight(
        adaptiveTopBarHeight() + (bottom?.preferredSize.height ?? 0),
      );

  List<Widget>? _resolveActions() {
    final raw = actions;
    if (raw == null || raw.isEmpty) return null;
    final visible = <Widget>[
      for (final item in raw)
        if (!(item is SizedBox && item.child == null) &&
            !(item is PageRefreshButton && !isDesktop()))
          item,
    ];
    if (visible.isEmpty) return null;
    return <Widget>[
      for (var i = 0; i < visible.length; i++) ...<Widget>[
        if (i > 0) const SizedBox(width: TpTokens.space2),
        visible[i],
      ],
      const SizedBox(width: TpTokens.space3),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.tpColors;
    final appBarTheme = theme.appBarTheme;
    final baseColor =
        backgroundColor ?? (flat ? colors.canvas : (appBarTheme.backgroundColor ?? colors.surface));
    final resolvedActions = _resolveActions();

    if (usesLegacyIosChrome()) {
      return AppBar(
        leading: leading,
        automaticallyImplyLeading: automaticallyImplyLeading,
        title: title,
        actions: resolvedActions,
        bottom: bottom,
        centerTitle: centerTitle,
        titleSpacing: titleSpacing,
        leadingWidth: leadingWidth,
        toolbarHeight: adaptiveTopBarHeight(),
        backgroundColor: baseColor,
        foregroundColor: foregroundColor,
        surfaceTintColor: Colors.transparent,
        elevation: flat ? 0 : elevation,
        scrolledUnderElevation: flat ? 0 : elevation,
        shadowColor: Colors.transparent,
      );
    }

    final bool canPop = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    final Widget? resolvedLeading = leading ??
        (automaticallyImplyLeading && canPop
            ? Center(
                child: TpIconButton(
                  icon: TpIcons.chevronLeft,
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: () => Navigator.maybePop(context),
                ),
              )
            : null);

    final Widget appBarContent = TpIconButtonTheme(
      defaultVariant: TpIconButtonVariant.standard,
      child: AppBar(
        leading: resolvedLeading,
        automaticallyImplyLeading: false,
        title: title,
        actions: resolvedActions,
        bottom: bottom,
        centerTitle: centerTitle,
        titleSpacing: titleSpacing,
        leadingWidth: leadingWidth,
        toolbarHeight: adaptiveTopBarHeight(),
        backgroundColor: Colors.transparent,
        foregroundColor: foregroundColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        shadowColor: Colors.transparent,
      ),
    );

    if (flat) {
      return Material(
        key: flatSurfaceKey,
        color: backgroundColor ?? colors.canvas,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        child: appBarContent,
      );
    }

    Widget wrapSurface(double progress) => TpFrostedBarSurface(
          progress: progress,
          tintColor: backgroundColor ?? colors.surface,
          maxBlurSigma: blurSigma,
          lightFillOpacity: backgroundOpacity,
          child: appBarContent,
        );

    if (scrollProgress != null) {
      return wrapSurface(scrollProgress!);
    }

    final listenable = TpAppBarScrollProgress.maybeOf(context);
    if (listenable == null) {
      return wrapSurface(1.0);
    }

    return ValueListenableBuilder<double>(
      valueListenable: listenable,
      builder: (context, value, _) => wrapSurface(value),
    );
  }
}
