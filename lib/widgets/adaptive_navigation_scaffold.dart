import 'dart:math' as math;

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../components/tp_app_bar.dart';
import '../components/tp_bottom_sheet.dart';
import '../components/tp_nav_scaffold.dart';
import '../utils/platform.dart';
import 'ios/ios_native_navigation_bar.dart';

/// Unified adaptive page scaffold for TechPie:
///
/// - On iOS with [IosNativeNavigationBar], coordinates native large-title
///   transitions via [NestedScrollView] and injects `TpChromeInsets(top: 0)` so
///   descendants never double-pad below the pinned native bar.
/// - On Android, OHOS, and Desktop (and non-native bars), computes the exact
///   top bar clearance (`statusTop + appBar.preferredSize.height`, including
///   any `appBar.bottom`) and injects [TpChromeInsetsScope] so:
///   - [PageRefreshIndicator] / [TpRefreshIndicator] automatically clear the
///     frosted bar without per-page `edgeOffset` boilerplate;
///   - [CampusPrerequisiteView] and [TpChromeSafeBody] never sink underneath
///     the top bar;
///   - setting [insetBodyTop] = `true` keeps non-scrolling or `Column` bodies
///     cleanly below the bar in one parameter.
class AdaptiveNavigationScaffold extends StatefulWidget {
  const AdaptiveNavigationScaffold({
    super.key,
    this.appBar,
    required this.body,
    this.backgroundColor,
    this.bottomNavigationBar,
    this.floatingActionButton,
    this.resizeToAvoidBottomInset,
    this.extendBodyBehindAppBar = false,
    this.clipBodyBelowAppBar = false,
    this.insetBodyTop = false,
    this.appBarScrollStartOffset = 0.0,
    this.appBarScrollFadeDistance = 56.0,
  });

  final PreferredSizeWidget? appBar;
  final Widget body;
  final Color? backgroundColor;
  final Widget? bottomNavigationBar;
  final Widget? floatingActionButton;
  final bool? resizeToAvoidBottomInset;
  final bool extendBodyBehindAppBar;

  /// Clip iOS platform views in the body before the pinned bar is painted.
  final bool clipBodyBelowAppBar;

  /// Automatically pads [body] below the extended translucent app bar on
  /// non-iOS platforms (using [TpChromeSafeBody]) so fixed / centered / column
  /// layouts can never sink beneath the bar.
  final bool insetBodyTop;

  /// Vertical scroll offset (in logical pixels) where the non-iOS
  /// [BlurredAppBar] begins transitioning from transparent to frosted.
  /// Defaults to `0` so standard pages frost immediately; hero/profile pages
  /// set this near where the first content panel approaches the top bar so the
  /// frosted backdrop never interrupts top-hero absorption animations.
  final double appBarScrollStartOffset;

  /// Scroll distance (in logical pixels) over which the non-iOS [BlurredAppBar]
  /// fades from transparent (`0.0`) to full frosted opacity (`1.0`).
  final double appBarScrollFadeDistance;

  /// Whether non-iOS app bars blur behind scrolling body content.
  static bool extendsBodyBehindAppBar() => !isIos() && !usesLegacyIosChrome();

  /// Whether the page's primary vertical scroll view should attach to this
  /// scaffold's outer [PrimaryScrollController] for large-title coordination.
  static bool coordinatesPrimaryScroll() => isIos();

  /// Top content inset reserved below a blurred app bar on non-iOS platforms.
  ///
  /// When called inside an [AdaptiveNavigationScaffold] or [TpNavScaffold]
  /// body, reads the exact [TpChromeInsets] (including any `appBar.bottom`
  /// height, and `0` on iOS or inside embedded split panes). When called above
  /// the scaffold in `build()`, falls back to the platform top bar height plus
  /// the status-bar inset (`max(padding.top, viewPadding.top)`).
  static double contentTopInsetOf(
    BuildContext context, {
    double extra = 0,
  }) {
    final inherited = TpChromeInsets.maybeOf(context);
    if (inherited != null) return inherited.top + extra;
    if (isIos() || usesLegacyIosChrome()) return extra;
    final media = MediaQuery.of(context);
    final statusTop = math.max(media.padding.top, media.viewPadding.top);
    return extra + adaptiveTopBarHeight() + statusTop;
  }

  /// Selects the platform-appropriate top navigation bar without leaking
  /// platform branches into page files.
  static PreferredSizeWidget adaptiveBar({
    required PreferredSizeWidget Function() ios,
    required PreferredSizeWidget Function() material,
  }) =>
      isIos() ? ios() : material();

  /// Chooses between iOS and non-iOS platform chrome widgets (e.g. sheet
  /// action buttons or inline selectors) while keeping page code platform-clean.
  static Widget adaptiveChrome({
    required Widget Function() ios,
    required Widget Function() material,
  }) =>
      isIos() ? ios() : material();

  /// Chooses between Apple (iOS + macOS) and Material chrome widgets while
  /// keeping page code free of direct platform branches.
  static Widget adaptiveAppleChrome({
    required Widget Function() apple,
    required Widget Function() material,
  }) =>
      isApplePlatform() ? apple() : material();

  /// Shows a platform-appropriate modal bottom sheet with matching grabber and
  /// top padding conventions.
  ///
  /// Defaults to [expandable] = `true` so content drawers (e.g. schedule
  /// details, deadline details, catalog details, pickers) open capped at
  /// [initialChildSize] (`56%` of viewport height) and stretch smoothly to
  /// 100% full-screen for scrolling overflow in a single drag gesture.
  ///
  /// Pass [scrollBuilder] when the body contains its own scrollable widget
  /// (`SingleChildScrollView`, `ListView`, or a `Column` with an `Expanded`
  /// list) so the sheet's scroll-to-expand physics attach directly to it.
  static Future<T?> showSheet<T>({
    required BuildContext context,
    Widget Function(BuildContext context, EdgeInsets contentPadding)? builder,
    Widget Function(
      BuildContext context,
      ScrollController scrollController,
      EdgeInsets contentPadding,
    )? scrollBuilder,
    String? title,
    String? subtitle,
    bool expandable = true,
    double initialChildSize = TpBottomSheet.defaultInitialChildSize,
    bool showCloseButton = false,
    bool useRootNavigator = true,
  }) {
    assert(
      builder != null || scrollBuilder != null,
      'Provide either builder or scrollBuilder to AdaptiveNavigationScaffold.showSheet',
    );
    if (isIos()) {
      const EdgeInsets iosPadding = EdgeInsets.fromLTRB(24, 28, 24, 32);
      return CNBottomSheet.show<T>(
        context: context,
        useRootNavigator: useRootNavigator,
        showDragHandle: false,
        builder: (sheetContext) {
          if (scrollBuilder != null) {
            return _IosDetachedScrollSheetHost(
              padding: iosPadding,
              scrollBuilder: scrollBuilder,
            );
          }
          return builder!(sheetContext, iosPadding);
        },
      );
    }
    EdgeInsets materialPaddingFor(BuildContext sheetContext) =>
        EdgeInsets.fromLTRB(
          20,
          8,
          20,
          TpBottomSheet.contentBottomPaddingOf(sheetContext),
        );
    return TpBottomSheet.show<T>(
      context: context,
      useRootNavigator: useRootNavigator,
      title: title,
      subtitle: subtitle,
      showCloseButton: showCloseButton,
      expandable: expandable,
      initialChildSize: initialChildSize,
      padding: EdgeInsets.zero,
      scrollBuilder: scrollBuilder != null
          ? (sheetContext, scrollController) => scrollBuilder(
                sheetContext,
                scrollController,
                materialPaddingFor(sheetContext),
              )
          : null,
      builder: scrollBuilder == null
          ? (sheetContext) => builder!(
                sheetContext,
                materialPaddingFor(sheetContext),
              )
          : null,
    );
  }

  @override
  State<AdaptiveNavigationScaffold> createState() => _AdaptiveNavigationScaffoldState();
}

class _AdaptiveNavigationScaffoldState extends State<AdaptiveNavigationScaffold> {
  final _scrollKey = GlobalKey<NestedScrollViewState>();
  final _headerKey = GlobalKey();
  final _bodyClipKey = GlobalKey();
  final _scrollProgress = ValueNotifier<double>(0.0);
  double _largeTitleOffset = 0;
  bool _usesNestedScroll = false;

  bool get _hasLargeTitle {
    final header = widget.appBar;
    return isIos() && header is IosNativeNavigationBar && header.largeTitleMode;
  }

  @override
  void initState() {
    super.initState();
    _usesNestedScroll = _hasLargeTitle;
  }

  @override
  void dispose() {
    _scrollProgress.dispose();
    super.dispose();
  }

  bool _onBodyScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    final double fadeDistance = math.max(1.0, widget.appBarScrollFadeDistance);
    final double next =
        ((notification.metrics.pixels - widget.appBarScrollStartOffset) /
                fadeDistance)
            .clamp(0.0, 1.0);
    if ((next - _scrollProgress.value).abs() >= 0.01 ||
        (next == 0.0 && _scrollProgress.value != 0.0) ||
        (next == 1.0 && _scrollProgress.value != 1.0)) {
      _scrollProgress.value = next;
    }
    return false;
  }

  @override
  void didUpdateWidget(AdaptiveNavigationScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_hasLargeTitle) _usesNestedScroll = true;
    final before = oldWidget.appBar;
    final after = widget.appBar;
    if (before is! IosNativeNavigationBar ||
        after is! IosNativeNavigationBar ||
        before.largeTitleMode == after.largeTitleMode) {
      return;
    }
    final scroll = _scrollKey.currentState;
    if (scroll == null) return;
    if (before.largeTitleMode) {
      _largeTitleOffset = scroll.outerController.offset;
    } else {
      // A compact header has a different scroll extent. After layout, restore
      // the coordinated position so exiting selection does not reopen a title
      // above a list that is still scrolled down.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final state = _scrollKey.currentState;
        if (state == null || !state.innerController.hasClients) return;
        final inner = state.innerController.positions.first;
        if (inner.pixels > inner.minScrollExtent) {
          state.innerController.jumpTo(inner.pixels);
        } else {
          state.outerController.jumpTo(_largeTitleOffset);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final header = widget.appBar;
    final media = MediaQuery.of(context);
    final statusTop = math.max(media.padding.top, media.viewPadding.top);

    if (!isIos() || header is! IosNativeNavigationBar) {
      final double topClearance = (widget.extendBodyBehindAppBar && header != null)
          ? statusTop + header.preferredSize.height
          : 0.0;
      final Widget scopedBody = NotificationListener<ScrollNotification>(
        onNotification: _onBodyScroll,
        child: TpChromeInsetsScope(
          insets: TpChromeInsets(
            top: topClearance,
            bottom: media.padding.bottom,
          ),
          child: widget.insetBodyTop
              ? TpChromeSafeBody(child: widget.body)
              : widget.body,
        ),
      );
      return TpAppBarScrollProgress(
        progress: _scrollProgress,
        child: Scaffold(
          backgroundColor: widget.backgroundColor,
          appBar: header,
          extendBodyBehindAppBar: widget.extendBodyBehindAppBar,
          bottomNavigationBar: widget.bottomNavigationBar,
          floatingActionButton: widget.floatingActionButton,
          resizeToAvoidBottomInset: widget.resizeToAvoidBottomInset,
          body: scopedBody,
        ),
      );
    }

    // Keep the same coordinator when entering/exiting selection mode so the
    // list's state and scroll position survive the switch to a compact bar.
    // Compact-only iOS pages (never in largeTitleMode) keep a standard Scaffold
    // appBar without wrapping their body in a NestedScrollView.
    final Widget iosScopedBody = TpChromeInsetsScope(
      insets: TpChromeInsets(top: 0, bottom: media.padding.bottom),
      child: widget.body,
    );
    if (!_usesNestedScroll && !header.largeTitleMode) {
      return Scaffold(
        backgroundColor: widget.backgroundColor,
        appBar: header,
        bottomNavigationBar: widget.bottomNavigationBar,
        floatingActionButton: widget.floatingActionButton,
        resizeToAvoidBottomInset: widget.resizeToAvoidBottomInset,
        body: iosScopedBody,
      );
    }
    return Scaffold(
      backgroundColor: widget.backgroundColor,
      bottomNavigationBar: widget.bottomNavigationBar,
      floatingActionButton: widget.floatingActionButton,
      resizeToAvoidBottomInset: widget.resizeToAvoidBottomInset,
      body: NestedScrollView(
        key: _scrollKey,
        headerSliverBuilder: (context, _) => [
          KeyedSubtree(
            key: _headerKey,
            child: header.largeTitleMode
                ? header.buildSliver(context)
                : SliverPersistentHeader(
                    pinned: true,
                    delegate: _CompactHeaderDelegate(
                      header: header,
                      height: header.preferredSize.height + statusTop,
                    ),
                  ),
          ),
        ],
        body: widget.clipBodyBelowAppBar
            ? Builder(
                builder: (context) => ClipRect(
                  key: _bodyClipKey,
                  clipper: _PinnedHeaderClipper(
                    headerKey: _headerKey,
                    bodyKey: _bodyClipKey,
                    scrollPosition: Scrollable.of(context).position,
                  ),
                  child: iosScopedBody,
                ),
              )
            : iosScopedBody,
      ),
    );
  }
}

class _PinnedHeaderClipper extends CustomClipper<Rect> {
  _PinnedHeaderClipper({
    required this.headerKey,
    required this.bodyKey,
    required ScrollPosition scrollPosition,
  }) : super(reclip: scrollPosition);

  final GlobalKey headerKey;
  final GlobalKey bodyKey;

  @override
  Rect getClip(Size size) {
    final header = headerKey.currentContext!.findRenderObject()! as RenderSliver;
    final body = bodyKey.currentContext!.findRenderObject()!;
    final bottom = MatrixUtils.transformPoint(
      header.getTransformTo(body),
      Offset(0, header.geometry!.paintExtent),
    ).dy;
    // UIKit paints the glass even where the Flutter bar covers the scrolling
    // body. Clip the body in its own coordinates as the two begin overlapping.
    return Rect.fromLTRB(
      0,
      bottom.clamp(0.0, size.height),
      size.width,
      size.height,
    );
  }

  @override
  Rect getApproximateClipRect(Size size) => getClip(size);

  @override
  bool shouldReclip(_PinnedHeaderClipper oldClipper) => true;
}

class _CompactHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _CompactHeaderDelegate({required this.header, required this.height});

  final IosNativeNavigationBar header;
  final double height;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) =>
      ColoredBox(color: Theme.of(context).scaffoldBackgroundColor, child: header);

  @override
  bool shouldRebuild(_CompactHeaderDelegate oldDelegate) =>
      header != oldDelegate.header || height != oldDelegate.height;
}

class _IosDetachedScrollSheetHost extends StatefulWidget {
  const _IosDetachedScrollSheetHost({
    required this.padding,
    required this.scrollBuilder,
  });

  final EdgeInsets padding;
  final Widget Function(
    BuildContext context,
    ScrollController scrollController,
    EdgeInsets contentPadding,
  ) scrollBuilder;

  @override
  State<_IosDetachedScrollSheetHost> createState() =>
      _IosDetachedScrollSheetHostState();
}

class _IosDetachedScrollSheetHostState
    extends State<_IosDetachedScrollSheetHost> {
  late final ScrollController _controller;

  @override
  void initState() {
    super.initState();
    _controller = ScrollController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.78;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: widget.scrollBuilder(context, _controller, widget.padding),
    );
  }
}
