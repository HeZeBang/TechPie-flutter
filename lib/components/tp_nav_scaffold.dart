import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import 'tp_app_bar.dart';
import 'tp_bottom_nav_bar.dart';
import 'tp_refresh_indicator.dart';

/// Chrome insets provided automatically by [TpNavScaffold] so descendant
/// scroll views, cards and pull-to-refresh indicators never overlap the
/// frosted [TpAppBar] or floating glass [TpBottomNavBar].
@immutable
class TpChromeInsets {
  const TpChromeInsets({
    required this.top,
    required this.bottom,
  });

  /// Total top clearance (`MediaQuery.padding.top + appBarHeight`).
  final double top;

  /// Total bottom clearance (`MediaQuery.padding.bottom + bottomBarHeight`).
  final double bottom;

  /// Convenience content padding combining automatic chrome clearance with
  /// standard page margins.
  EdgeInsets contentPadding({
    double horizontal = TpTokens.pageHorizontalPadding,
    double topExtra = TpTokens.space3,
    double bottomExtra = TpTokens.space5,
  }) {
    return EdgeInsets.fromLTRB(
      horizontal,
      top + topExtra,
      horizontal,
      bottom + bottomExtra,
    );
  }

  static TpChromeInsets? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TpChromeInsetsScope>()?.insets;

  static TpChromeInsets of(BuildContext context) {
    final TpChromeInsets? inherited = maybeOf(context);
    if (inherited != null) return inherited;
    final MediaQueryData media = MediaQuery.of(context);
    return TpChromeInsets(
      top: math.max(media.padding.top, media.viewPadding.top),
      bottom: media.padding.bottom,
    );
  }
}

/// Provides [TpChromeInsets] to descendant scroll views, [TpRefreshIndicator],
/// [TpChromeSafeBody], and adaptive pages so every layer shares one single
/// source of truth for top & bottom chrome clearance.
class TpChromeInsetsScope extends InheritedWidget {
  const TpChromeInsetsScope({
    super.key,
    required this.insets,
    required super.child,
  });

  final TpChromeInsets insets;

  @override
  bool updateShouldNotify(covariant TpChromeInsetsScope oldWidget) =>
      oldWidget.insets.top != insets.top ||
      oldWidget.insets.bottom != insets.bottom;
}

/// Pads a static, centered, or non-scrolling body below any ancestor frosted
/// top bar declared by [TpChromeInsetsScope], and resets the descendant top
/// chrome inset to `0` so nested widgets (e.g. [TpRefreshIndicator]) never
/// double-offset.
class TpChromeSafeBody extends StatelessWidget {
  const TpChromeSafeBody({
    super.key,
    required this.child,
    this.extraTop = 0,
  });

  final Widget child;
  final double extraTop;

  @override
  Widget build(BuildContext context) {
    final TpChromeInsets? insets = TpChromeInsets.maybeOf(context);
    final double topOffset = (insets?.top ?? 0) + extraTop;
    if (topOffset <= 0) return child;
    return Padding(
      padding: EdgeInsets.only(top: topOffset),
      child: TpChromeInsetsScope(
        insets: TpChromeInsets(top: 0, bottom: insets?.bottom ?? 0),
        child: child,
      ),
    );
  }
}

/// Unified PieUI page shell that wires together a scroll-aware frosted
/// [TpAppBar], automatic chrome spacing, optional collapsible large title for
/// long content/titles, optional pull-to-refresh, and optional floating glass
/// [TpBottomNavBar].
///
/// Pages using [TpNavScaffold] no longer need to manually calculate top/bottom
/// clearances for frosted chrome:
/// - Standard `ListView` / `CustomScrollView` descendants automatically inherit
///   the top/bottom chrome padding via [MediaQuery.padding].
/// - Explicit padding callers can use [TpNavScaffold.contentPaddingOf].
/// - Or use [TpNavScaffold.scrollable] for a zero-boilerplate long-content page
///   with an optional collapsible large header (`largeTitle: true`) and
///   automatically offset [TpRefreshIndicator].
class TpNavScaffold extends StatefulWidget {
  const TpNavScaffold({
    super.key,
    required this.title,
    required Widget this.body,
    this.subtitle,
    this.showBack = false,
    this.onBack,
    this.actions = const <Widget>[],
    this.bottom,
    this.destinations = const <TpNavDestination>[],
    this.selectedIndex = 0,
    this.onDestinationSelected,
    this.floatingActionButton,
    this.glassAppBar = true,
    this.extendBody = true,
    this.largeTitle = false,
    this.autoTopPadding = false,
  }) : slivers = null,
       scrollChildren = null,
       scrollPadding = null,
       onRefresh = null;

  /// Zero-boilerplate long-content page: automatically pads top/bottom for the
  /// frosted [TpAppBar] and floating [TpBottomNavBar], lets content scroll
  /// cleanly behind both glass bars, optionally collapses a roomy 2-line large
  /// title into the compact top bar (`largeTitle: true`), and auto-offsets
  /// [onRefresh]'s spinner below the bar.
  const TpNavScaffold.scrollable({
    super.key,
    required this.title,
    this.scrollChildren,
    this.slivers,
    this.subtitle,
    this.showBack = false,
    this.onBack,
    this.actions = const <Widget>[],
    this.bottom,
    this.destinations = const <TpNavDestination>[],
    this.selectedIndex = 0,
    this.onDestinationSelected,
    this.floatingActionButton,
    this.glassAppBar = true,
    this.extendBody = true,
    this.largeTitle = true,
    this.scrollPadding,
    this.onRefresh,
  }) : assert(
         scrollChildren != null || slivers != null,
         'Provide either scrollChildren or slivers to TpNavScaffold.scrollable',
       ),
       body = null,
       autoTopPadding = false;

  final String title;
  final String? subtitle;
  final Widget? body;
  final List<Widget>? scrollChildren;
  final List<Widget>? slivers;
  final EdgeInsets? scrollPadding;
  final RefreshCallback? onRefresh;
  final bool showBack;
  final VoidCallback? onBack;
  final List<Widget> actions;
  final PreferredSizeWidget? bottom;
  final List<TpNavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int>? onDestinationSelected;
  final Widget? floatingActionButton;
  final bool glassAppBar;

  /// When true (default), long content scrolls behind the floating glass
  /// bottom bar while automatic chrome insets keep the last item reachable.
  final bool extendBody;

  /// In [TpNavScaffold.scrollable], renders a roomy large title header at the
  /// top of the scroll view that gracefully wraps long titles and crossfades
  /// into the compact frosted [TpAppBar] once scrolled out of view.
  final bool largeTitle;

  /// When true on the default [TpNavScaffold] constructor, automatically pads
  /// [body] below the frosted [TpAppBar] via [TpChromeSafeBody] so static or
  /// centered layouts never sink underneath the bar.
  final bool autoTopPadding;

  /// Key attached to the collapsible large title header in scrollable mode.
  static const Key largeTitleKey = ValueKey<String>(
    'tp-nav-scaffold-large-title',
  );

  /// Returns ready-to-use content padding that already includes the frosted
  /// [TpAppBar] and floating [TpBottomNavBar] clearances.
  static EdgeInsets contentPaddingOf(
    BuildContext context, {
    double horizontal = TpTokens.pageHorizontalPadding,
    double topExtra = TpTokens.space3,
    double bottomExtra = TpTokens.space5,
  }) {
    return TpChromeInsets.of(context).contentPadding(
      horizontal: horizontal,
      topExtra: topExtra,
      bottomExtra: bottomExtra,
    );
  }

  @override
  State<TpNavScaffold> createState() => _TpNavScaffoldState();
}

class _TpNavScaffoldState extends State<TpNavScaffold> {
  double _scrollOffset = 0;

  bool get _isScrollablePreset =>
      widget.scrollChildren != null || widget.slivers != null;

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final double next = notification.metrics.pixels.clamp(0.0, 400.0);
    final bool wasScrolled = _scrollOffset > 2;
    final bool isScrolled = next > 2;
    final bool morphChanged =
        (next - _scrollOffset).abs() >= 1.5 &&
        (next <= 96 || _scrollOffset <= 96);
    if (wasScrolled != isScrolled || morphChanged) {
      setState(() => _scrollOffset = next);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final MediaQueryData media = MediaQuery.of(context);
    final double barHeight =
        TpAppBar.toolbarHeight + (widget.bottom?.preferredSize.height ?? 0);
    final bool hasBottomBar = widget.destinations.isNotEmpty;
    final bool extendBehindTop = widget.glassAppBar;
    final bool extendBehindBottom = widget.extendBody && hasBottomBar;

    final double statusTop = math.max(media.padding.top, media.viewPadding.top);
    final double topClearance = statusTop + barHeight;
    final double bottomClearance = hasBottomBar
        ? media.padding.bottom +
            TpBottomNavBar.barHeight +
            TpBottomNavBar.margin * 2
        : media.padding.bottom;

    final TpChromeInsets chromeInsets = TpChromeInsets(
      top: extendBehindTop ? topClearance : 0,
      bottom: extendBehindBottom ? bottomClearance : media.padding.bottom,
    );

    final bool scrolledUnder = _scrollOffset > 2;
    final double scrollProgress = (_scrollOffset / 56).clamp(0.0, 1.0);
    final double compactTitleOpacity =
        widget.largeTitle && _isScrollablePreset
            ? ((_scrollOffset - 24) / 36).clamp(0.0, 1.0)
            : 1.0;

    final Widget resolvedBody = _isScrollablePreset
        ? _buildScrollableBody(context, colors, chromeInsets)
        : widget.autoTopPadding
            ? TpChromeSafeBody(child: widget.body!)
            : widget.body!;

    // Augment MediaQuery.padding around the body so standard ListView /
    // CustomScrollView / SafeArea widgets automatically clear the frosted
    // top & bottom bars without manual offset math.
    final MediaQueryData bodyMedia = media.copyWith(
      padding: media.padding.copyWith(
        top: extendBehindTop ? topClearance : media.padding.top,
        bottom: extendBehindBottom ? bottomClearance : media.padding.bottom,
      ),
    );

    return Scaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar: extendBehindTop,
      extendBody: extendBehindBottom,
      appBar: TpAppBar(
        title: widget.title,
        subtitle: widget.largeTitle && _isScrollablePreset
            ? null
            : widget.subtitle,
        showBack: widget.showBack,
        onBack: widget.onBack,
        actions: widget.actions,
        bottom: widget.bottom,
        glass: widget.glassAppBar,
        scrolledUnder: scrolledUnder,
        scrollProgress: scrollProgress,
        titleOpacity: compactTitleOpacity,
      ),
      body: NotificationListener<ScrollNotification>(
        onNotification: _onScrollNotification,
        child: TpChromeInsetsScope(
          insets: chromeInsets,
          child: MediaQuery(
            data: bodyMedia,
            child: resolvedBody,
          ),
        ),
      ),
      floatingActionButton: widget.floatingActionButton,
      bottomNavigationBar: !hasBottomBar
          ? null
          : TpBottomNavBar(
              destinations: widget.destinations,
              selectedIndex: widget.selectedIndex,
              onSelected: widget.onDestinationSelected ?? (_) {},
            ),
    );
  }

  Widget _buildScrollableBody(
    BuildContext context,
    TpColors colors,
    TpChromeInsets insets,
  ) {
    final EdgeInsets pad = widget.scrollPadding ??
        const EdgeInsets.symmetric(horizontal: TpTokens.pageHorizontalPadding);
    final double headerFade = (1.0 - _scrollOffset / 52).clamp(0.0, 1.0);

    final List<Widget> allSlivers = <Widget>[
      SliverToBoxAdapter(
        child: SizedBox(height: insets.top + TpTokens.space2),
      ),
      if (widget.largeTitle)
        SliverToBoxAdapter(
          child: Padding(
            key: TpNavScaffold.largeTitleKey,
            padding: EdgeInsets.fromLTRB(
              pad.left,
              TpTokens.space1,
              pad.right,
              TpTokens.space3,
            ),
            child: Opacity(
              opacity: headerFade,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    widget.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                      height: 1.2,
                      color: colors.textPrimary,
                      fontFamilyFallback: TpTypography.fontFamilyFallback,
                    ),
                  ),
                  if (widget.subtitle != null &&
                      widget.subtitle!.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      widget.subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TpTypography.itemMeta(colors).copyWith(
                        fontSize: 13.5,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      if (widget.slivers != null)
        ...widget.slivers!
      else
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad.left, 0, pad.right, 0),
          sliver: SliverList.list(children: widget.scrollChildren!),
        ),
      SliverToBoxAdapter(
        child: SizedBox(height: insets.bottom + TpTokens.space5),
      ),
    ];

    final Widget scrollView = CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: allSlivers,
    );

    if (widget.onRefresh == null) return scrollView;
    return TpRefreshIndicator(
      onRefresh: widget.onRefresh!,
      edgeOffset: insets.top,
      child: scrollView,
    );
  }
}
