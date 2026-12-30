import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
import '../utils/tg_springs.dart';
import 'tp_divider.dart';
import 'tp_glass_surface.dart';
import 'tp_icon_button.dart';
import 'tp_ripple.dart';

/// General Telegram 12.4.0+ bottom sheet container with optional physics-driven
/// single-gesture drawer → full-screen subpage morphing.
///
/// - **Compact mode** (`expandable: false`, default): fits content height in a
///   floating 24 dp frosted glass card with drag handle, optional title/header
///   and keyboard inset handling.
/// - **Expandable drawer → full-screen mode** (`expandable: true` or
///   [scrollBuilder] provided): presented in a full-window route (no Material 3
///   `640 dp` width cap) backed by a unified [ScrollPosition] + [FrictionSimulation]
///   physics coordinator:
///   - A **single upward drag or flick** expands the drawer with real physical
///     inertia, morphs margins (`8 → 0`), corners (`24 → 0`), width (drawer →
///     100% window width) and height (`initialChildSize → 100% window height`)
///     to cover the entire window cleanly, and seamlessly hands remaining
///     scroll delta / fling momentum straight into the inner list without
///     requiring a second swipe.
///   - Dragging down from a scrolled full-screen list scrolls back to top and
///     smoothly pulls the page back into a drawer (or dismisses) in one gesture.
class TpBottomSheet {
  const TpBottomSheet._();

  /// Key of the sheet surface, for tests.
  static const Key sheetKey = ValueKey<String>('tp-bottom-sheet');

  /// Key of the back/collapse button shown when expanded to full-screen.
  static const Key fullscreenBackKey = ValueKey<String>(
    'tp-bottom-sheet-fullscreen-back',
  );

  static Future<T?> show<T>({
    required BuildContext context,
    WidgetBuilder? builder,
    Widget Function(BuildContext context, ScrollController scrollController)?
        scrollBuilder,
    String? title,
    String? subtitle,
    bool showHandle = true,
    bool showCloseButton = false,
    Widget? leadingAction,
    Widget? trailingAction,
    EdgeInsetsGeometry padding = const EdgeInsets.fromLTRB(
      TpTokens.space4,
      TpTokens.space2,
      TpTokens.space4,
      TpTokens.space4,
    ),
    bool expandable = false,
    double initialChildSize = 0.52,
    double minChildSize = 0.25,
    double maxChildSize = 1.0,
    bool isScrollControlled = true,
    bool isDismissible = true,
    bool useRootNavigator = false,
  }) {
    assert(
      builder != null || scrollBuilder != null,
      'Provide either builder or scrollBuilder to TpBottomSheet.show',
    );
    final bool useExpandable = expandable || scrollBuilder != null;

    if (useExpandable) {
      return Navigator.of(context, rootNavigator: useRootNavigator).push<T>(
        _TpExpandableSheetRoute<T>(
          title: title,
          subtitle: subtitle,
          showHandle: showHandle,
          showCloseButton: showCloseButton,
          leadingAction: leadingAction,
          trailingAction: trailingAction,
          padding: padding,
          initialChildSize: initialChildSize.clamp(0.25, 0.92),
          minChildSize: minChildSize.clamp(0.15, initialChildSize),
          maxChildSize: maxChildSize.clamp(initialChildSize, 1.0),
          isDismissible: isDismissible,
          builder: builder,
          scrollBuilder: scrollBuilder,
        ),
      );
    }

    return showModalBottomSheet<T>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: isScrollControlled,
      isDismissible: isDismissible,
      useRootNavigator: useRootNavigator,
      useSafeArea: false,
      barrierColor: Colors.black.withValues(alpha: 0.36),
      builder: (BuildContext sheetContext) {
        final TpColors colors = sheetContext.tpColors;
        final double keyboardInset =
            MediaQuery.viewInsetsOf(sheetContext).bottom;
        final bool hasHeader = title != null ||
            subtitle != null ||
            leadingAction != null ||
            trailingAction != null ||
            showCloseButton;

        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              TpTokens.space2,
              TpTokens.space2,
              TpTokens.space2,
              TpTokens.space2 + keyboardInset,
            ),
            child: TpGlassSurface(
              key: sheetKey,
              borderRadius: BorderRadius.circular(TpTokens.radiusL),
              alpha: colors.isDark ? 0.86 : 0.90,
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (showHandle) _dragHandle(colors),
                    if (hasHeader)
                      _sheetHeader(
                        sheetContext,
                        title: title,
                        subtitle: subtitle,
                        leadingAction: leadingAction,
                        trailingAction: trailingAction,
                        showCloseButton: showCloseButton,
                      ),
                    Flexible(
                      child: Padding(
                        padding: padding,
                        child: builder!(sheetContext),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  static Widget _dragHandle(TpColors colors) {
    return Center(
      child: Container(
        width: 36,
        height: 4,
        margin: const EdgeInsets.only(
          top: TpTokens.space2,
          bottom: TpTokens.space1,
        ),
        decoration: BoxDecoration(
          color: colors.textMuted.withValues(alpha: 0.36),
          borderRadius: BorderRadius.circular(TpTokens.radiusPill),
        ),
      ),
    );
  }

  static Widget _sheetHeader(
    BuildContext context, {
    String? title,
    String? subtitle,
    Widget? leadingAction,
    Widget? trailingAction,
    bool showCloseButton = false,
  }) {
    final TpColors colors = context.tpColors;
    final bool hasTrailing = trailingAction != null || showCloseButton;
    final bool centerTitle = leadingAction != null && hasTrailing;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        centerTitle ? TpTokens.space3 : TpTokens.space4,
        TpTokens.space1,
        TpTokens.space3,
        TpTokens.space2,
      ),
      child: Row(
        children: <Widget>[
          if (leadingAction != null) ...<Widget>[
            leadingAction,
            const SizedBox(width: TpTokens.space2),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: centerTitle
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (title != null)
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: centerTitle ? TextAlign.center : TextAlign.start,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                      color: colors.textPrimary,
                      fontFamilyFallback: TpTypography.fontFamilyFallback,
                    ),
                  ),
                if (subtitle != null)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: centerTitle ? TextAlign.center : TextAlign.start,
                    style: TpTypography.itemMeta(colors),
                  ),
              ],
            ),
          ),
          if (trailingAction != null) ...<Widget>[
            if (centerTitle) const SizedBox(width: TpTokens.space2),
            trailingAction,
          ] else if (showCloseButton)
            TpIconButton(
              icon: TpIcons.close,
              size: 32,
              iconSize: TpTokens.iconS,
              tooltip: '关闭',
              onPressed: () => Navigator.of(context).pop(),
            ),
        ],
      ),
    );
  }
}

/// Full-window [PopupRoute] hosting [_TpExpandableSheetView] without Material 3's
/// `640 dp` max-width cap so expanding to `1.0` truly fills 100% of the window.
class _TpExpandableSheetRoute<T> extends PopupRoute<T> {
  _TpExpandableSheetRoute({
    required this.title,
    required this.subtitle,
    required this.showHandle,
    required this.showCloseButton,
    required this.leadingAction,
    required this.trailingAction,
    required this.padding,
    required this.initialChildSize,
    required this.minChildSize,
    required this.maxChildSize,
    required this.isDismissible,
    required this.builder,
    required this.scrollBuilder,
  });

  final String? title;
  final String? subtitle;
  final bool showHandle;
  final bool showCloseButton;
  final Widget? leadingAction;
  final Widget? trailingAction;
  final EdgeInsetsGeometry padding;
  final double initialChildSize;
  final double minChildSize;
  final double maxChildSize;
  final bool isDismissible;
  final WidgetBuilder? builder;
  final Widget Function(BuildContext context, ScrollController scrollController)?
      scrollBuilder;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => '关闭';

  @override
  Duration get transitionDuration => TgMotion.medium;

  @override
  Duration get reverseTransitionDuration => TgMotion.short;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _TpExpandableSheetView(
      routeAnimation: animation,
      title: title,
      subtitle: subtitle,
      showHandle: showHandle,
      showCloseButton: showCloseButton,
      leadingAction: leadingAction,
      trailingAction: trailingAction,
      padding: padding,
      initialChildSize: initialChildSize,
      minChildSize: minChildSize,
      maxChildSize: maxChildSize,
      isDismissible: isDismissible,
      builder: builder,
      scrollBuilder: scrollBuilder,
    );
  }
}

/// Shared physics coordinator between the sheet height and the inner
/// scrollable list so a single drag or flick expands the drawer with real
/// kinetic inertia and carries remaining motion straight into list scrolling.
class _TpSheetCoordinator {
  _TpSheetCoordinator({
    required TickerProvider vsync,
    required this.onDismiss,
    required this.reduceMotion,
  }) : extent = AnimationController.unbounded(vsync: vsync, value: 0) {
    extent.addListener(_onExtentTick);
  }

  /// Current sheet height in logical pixels (`0 .. maxHeight`).
  final AnimationController extent;
  final VoidCallback onDismiss;
  bool reduceMotion;

  double viewportHeight = 0;
  double initialHeight = 0;
  double minHeight = 0;
  double maxHeight = 0;

  bool _initialized = false;
  bool _dismissing = false;
  bool _carryingMomentum = false;
  _TpSheetScrollPosition? _position;

  bool get isFullyExpanded => maxHeight > 0 && extent.value >= maxHeight - 0.5;
  bool get isAnimating => extent.isAnimating;

  void attachPosition(_TpSheetScrollPosition position) {
    _position = position;
  }

  void detachPosition(_TpSheetScrollPosition position) {
    if (_position == position) _position = null;
  }

  void configure({
    required double viewportHeight,
    required double initialFraction,
    required double minFraction,
    required double maxFraction,
  }) {
    if (viewportHeight <= 0) return;
    final double prevMax = maxHeight;
    final double prevRatio =
        prevMax > 0 ? (extent.value / prevMax).clamp(0.0, 1.0) : initialFraction;

    this.viewportHeight = viewportHeight;
    initialHeight = viewportHeight * initialFraction;
    minHeight = viewportHeight * minFraction;
    maxHeight = viewportHeight * maxFraction;

    if (!_initialized) {
      _initialized = true;
      extent.value = initialHeight;
    } else if ((prevMax - maxHeight).abs() > 0.5 && !extent.isAnimating) {
      extent.value = (prevRatio * maxHeight).clamp(minHeight, maxHeight);
    }
  }

  void _onExtentTick() {
    if (!_carryingMomentum || maxHeight <= 0) return;
    if (extent.value >= maxHeight) {
      final double remainingVelocity = extent.velocity;
      _carryingMomentum = false;
      extent.stop();
      extent.value = maxHeight;
      if (remainingVelocity > 40 && _position != null) {
        _position!.continueBallisticScroll(remainingVelocity);
      }
    }
  }

  void stopAnimation() {
    _carryingMomentum = false;
    if (extent.isAnimating) extent.stop();
  }

  /// Consumes upward finger motion (`upPixels > 0`). Returns how many pixels
  /// were absorbed by growing the sheet toward [maxHeight].
  double consumeUpwardDrag(double upPixels) {
    if (upPixels <= 0 || maxHeight <= 0) return 0;
    stopAnimation();
    final double room = maxHeight - extent.value;
    if (room <= 0) return 0;
    final double taken = math.min(upPixels, room);
    extent.value = (extent.value + taken).clamp(0.0, maxHeight);
    return taken;
  }

  /// Consumes downward finger motion (`downPixels > 0`) when the inner list is
  /// already at scroll offset `0`.
  void consumeDownwardDrag(double downPixels) {
    if (downPixels <= 0 || maxHeight <= 0) return;
    stopAnimation();
    final double next = extent.value - downPixels;
    if (next >= minHeight) {
      extent.value = next;
    } else {
      // Gentle rubber-band below minHeight while still allowing dismissal.
      final double over = minHeight - next;
      extent.value = math.max(0.0, minHeight - over * 0.65);
    }
  }

  /// Handles finger release / fling with real velocity (`upwardVelocity > 0`
  /// means flicking UP toward full-screen, `< 0` means flicking DOWN).
  void fling(double upwardVelocity, {bool allowDismiss = true}) {
    if (_dismissing || maxHeight <= 0) return;
    stopAnimation();

    final double current = extent.value;
    final double midpoint = (initialHeight + maxHeight) / 2;
    final double dismissThreshold = minHeight * 0.88;

    // 1. Upward fling / release: carry real kinetic momentum into full-screen
    //    and hand leftover velocity straight into the inner scrollable list.
    if (upwardVelocity > 0) {
      final FrictionSimulation coast = FrictionSimulation(
        0.135,
        current,
        upwardVelocity,
      );
      final bool shouldExpand =
          upwardVelocity >= 220 || coast.finalX >= midpoint || current >= midpoint;
      if (shouldExpand) {
        if (reduceMotion) {
          extent.value = maxHeight;
          return;
        }
        if (current >= maxHeight - 0.5) {
          extent.value = maxHeight;
          if (upwardVelocity > 40) {
            _position?.continueBallisticScroll(upwardVelocity);
          }
          return;
        }
        // If coasting reaches maxHeight with positive momentum, simulate real
        // friction so leftover velocity flows directly into inner scrolling!
        if (coast.finalX > maxHeight + 12) {
          _carryingMomentum = true;
          unawaited(extent.animateWith(coast));
        } else {
          // Moderate upward flick: velocity-preserving spring right to maxHeight.
          unawaited(
            extent
                .animateWith(
                  SpringSimulation(
                    TgSprings.revealSnap,
                    current,
                    maxHeight,
                    upwardVelocity,
                  ),
                )
                .whenComplete(() {
                  if (!_dismissing && !extent.isAnimating) {
                    extent.value = extent.value.clamp(0.0, maxHeight);
                  }
                }),
          );
        }
        return;
      }
      _springTo(initialHeight, velocity: upwardVelocity);
      return;
    }

    // 2. Downward fling / release (`upwardVelocity <= 0`).
    final FrictionSimulation downCoast = FrictionSimulation(
      0.135,
      current,
      upwardVelocity,
    );
    final bool shouldDismiss = allowDismiss &&
        (current <= dismissThreshold ||
            (upwardVelocity < -1200 && current <= initialHeight + 90) ||
            (upwardVelocity < -360 && downCoast.finalX < dismissThreshold));
    if (shouldDismiss) {
      dismissWithVelocity(upwardVelocity);
      return;
    }

    if (upwardVelocity < -240) {
      _springTo(initialHeight, velocity: upwardVelocity);
      return;
    }

    final double target = current >= midpoint ? maxHeight : initialHeight;
    _springTo(target, velocity: upwardVelocity);
  }

  void animateToFullscreen() {
    if (_dismissing || maxHeight <= 0) return;
    _springTo(maxHeight, velocity: 0);
  }

  void animateToInitial() {
    if (_dismissing || initialHeight <= 0) return;
    _springTo(initialHeight, velocity: 0);
  }

  void _springTo(double target, {required double velocity}) {
    stopAnimation();
    if (reduceMotion) {
      extent.value = target;
      return;
    }
    unawaited(
      extent
          .animateWith(
            SpringSimulation(
              TgSprings.revealSnap,
              extent.value,
              target,
              velocity.clamp(-4000.0, 4000.0),
            ),
          )
          .whenComplete(() {
            if (!_dismissing && !extent.isAnimating) {
              extent.value = target;
            }
          }),
    );
  }

  void dismissWithVelocity(double upwardVelocity) {
    if (_dismissing) return;
    _dismissing = true;
    stopAnimation();
    if (reduceMotion) {
      onDismiss();
      return;
    }
    unawaited(
      extent
          .animateWith(
            SpringSimulation(
              TgSprings.modalClose,
              extent.value,
              0,
              math.min(upwardVelocity, -800.0),
            ),
          )
          .whenComplete(onDismiss),
    );
  }

  void dispose() {
    extent.removeListener(_onExtentTick);
    extent.dispose();
  }
}

class _TpSheetScrollController extends ScrollController {
  _TpSheetScrollController({required this.coordinator});

  final _TpSheetCoordinator coordinator;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return _TpSheetScrollPosition(
      physics: const AlwaysScrollableScrollPhysics().applyTo(physics),
      context: context,
      oldPosition: oldPosition,
      coordinator: coordinator,
    );
  }
}

class _TpSheetScrollPosition extends ScrollPositionWithSingleContext {
  _TpSheetScrollPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
    required this.coordinator,
  }) {
    coordinator.attachPosition(this);
  }

  final _TpSheetCoordinator coordinator;

  @override
  void dispose() {
    coordinator.detachPosition(this);
    super.dispose();
  }

  /// Directly forwards leftover kinetic momentum from the sheet's upward
  /// expansion into native ballistic list scrolling.
  void continueBallisticScroll(double velocity) {
    if (!hasPixels || maxScrollExtent <= minScrollExtent) return;
    super.goBallistic(velocity);
  }

  /// Allows dragging upward on the sheet header past full-screen to continue
  /// scrolling the inner list in the exact same gesture.
  void applyHeaderOverflowUpward(double pixelsDelta) {
    if (!hasPixels || pixelsDelta <= 0) return;
    super.applyUserOffset(-pixelsDelta);
  }

  @override
  void applyUserOffset(double delta) {
    if (delta == 0) return;

    // Finger dragging UP (delta < 0): expand sheet first, then scroll list.
    if (delta < 0) {
      final double consumed = coordinator.consumeUpwardDrag(-delta);
      final double remaining = delta + consumed; // still <= 0
      if (remaining < -1e-4) {
        super.applyUserOffset(remaining);
      }
      return;
    }

    // Finger dragging DOWN (delta > 0): scroll list to top first, then pull sheet down.
    if (pixels > minScrollExtent) {
      final double scrollable = pixels - minScrollExtent;
      if (delta <= scrollable) {
        super.applyUserOffset(delta);
        return;
      }
      super.applyUserOffset(scrollable);
      final double remaining = delta - scrollable;
      if (remaining > 1e-4) {
        coordinator.consumeDownwardDrag(remaining);
      }
      return;
    }

    coordinator.consumeDownwardDrag(delta);
  }

  @override
  void goBallistic(double velocity) {
    // Resizing the sheet changes the ListView's viewport height every frame,
    // which causes RenderViewport to call `goBallistic(0.0)` on idle positions.
    // Never let those layout callbacks interrupt an active sheet physics glide.
    if (velocity == 0 &&
        (coordinator.isAnimating || activity is! DragScrollActivity)) {
      if (!coordinator.isFullyExpanded) {
        goIdle();
        return;
      }
      super.goBallistic(velocity);
      return;
    }

    // Upward/downward release while sheet is not yet fullscreen -> coordinator
    // drives sheet momentum and hands leftover velocity back via
    // `continueBallisticScroll`.
    if (!coordinator.isFullyExpanded) {
      goIdle();
      coordinator.fling(velocity);
      return;
    }

    // At top of fullscreen list flicking down -> pull sheet down with inertia.
    if (pixels <= minScrollExtent + 0.5 && velocity < 0) {
      goIdle();
      coordinator.fling(velocity);
      return;
    }

    super.goBallistic(velocity);
  }

  @override
  void pointerScroll(double delta) {
    if (delta == 0) {
      goBallistic(0);
      return;
    }
    // Mouse wheel / trackpad scrolling down (`delta > 0`): expand sheet first.
    if (delta > 0 && !coordinator.isFullyExpanded) {
      final double consumed = coordinator.consumeUpwardDrag(delta);
      final double remaining = delta - consumed;
      if (remaining > 1e-4) {
        super.pointerScroll(remaining);
      }
      return;
    }
    // Scrolling up (`delta < 0`) at top of list: collapse sheet smoothly.
    if (delta < 0 && pixels <= minScrollExtent + 0.5) {
      coordinator.consumeDownwardDrag(-delta);
      return;
    }
    super.pointerScroll(delta);
  }
}

class _TpExpandableSheetView extends StatefulWidget {
  const _TpExpandableSheetView({
    required this.routeAnimation,
    required this.title,
    required this.subtitle,
    required this.showHandle,
    required this.showCloseButton,
    required this.leadingAction,
    required this.trailingAction,
    required this.padding,
    required this.initialChildSize,
    required this.minChildSize,
    required this.maxChildSize,
    required this.isDismissible,
    required this.builder,
    required this.scrollBuilder,
  });

  final Animation<double> routeAnimation;
  final String? title;
  final String? subtitle;
  final bool showHandle;
  final bool showCloseButton;
  final Widget? leadingAction;
  final Widget? trailingAction;
  final EdgeInsetsGeometry padding;
  final double initialChildSize;
  final double minChildSize;
  final double maxChildSize;
  final bool isDismissible;
  final WidgetBuilder? builder;
  final Widget Function(BuildContext context, ScrollController scrollController)?
      scrollBuilder;

  @override
  State<_TpExpandableSheetView> createState() => _TpExpandableSheetViewState();
}

class _TpExpandableSheetViewState extends State<_TpExpandableSheetView>
    with SingleTickerProviderStateMixin {
  late final _TpSheetCoordinator _coordinator;
  late final _TpSheetScrollController _scrollController;
  bool _popped = false;

  @override
  void initState() {
    super.initState();
    _coordinator = _TpSheetCoordinator(
      vsync: this,
      onDismiss: _popNow,
      reduceMotion: false,
    );
    _scrollController = _TpSheetScrollController(coordinator: _coordinator);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _coordinator.reduceMotion = !appAnimationsEnabled(context);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _coordinator.dispose();
    super.dispose();
  }

  void _popNow() {
    if (_popped || !mounted) return;
    _popped = true;
    Navigator.of(context).pop();
  }

  void _handleHeaderDragStart(DragStartDetails _) {
    _coordinator.stopAnimation();
  }

  void _handleHeaderDragUpdate(DragUpdateDetails details) {
    final double dy = details.primaryDelta ?? 0;
    if (dy < 0) {
      final double consumed = _coordinator.consumeUpwardDrag(-dy);
      final double overflow = (-dy) - consumed;
      if (overflow > 1e-4) {
        _coordinator._position?.applyHeaderOverflowUpward(overflow);
      }
    } else if (dy > 0) {
      _coordinator.consumeDownwardDrag(dy);
    }
  }

  void _handleHeaderDragEnd(DragEndDetails details) {
    // primaryVelocity < 0 means finger flicked UP; coordinator uses upward > 0.
    final double upwardVelocity = -(details.primaryVelocity ?? 0);
    _coordinator.fling(upwardVelocity, allowDismiss: widget.isDismissible);
  }

  void _collapseOrClose() {
    if (_coordinator.extent.value > _coordinator.initialHeight + 24) {
      if (_scrollController.hasClients && _scrollController.offset > 0) {
        _scrollController.jumpTo(0);
      }
      _coordinator.animateToInitial();
    } else {
      _popNow();
    }
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final MediaQueryData media = MediaQuery.of(context);
    final EdgeInsets mediaPadding = media.padding;
    final double keyboardInset = media.viewInsets.bottom;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double viewportW = constraints.maxWidth;
        final double viewportH = constraints.maxHeight;
        _coordinator.configure(
          viewportHeight: viewportH,
          initialFraction: widget.initialChildSize,
          minFraction: widget.minChildSize,
          maxFraction: widget.maxChildSize,
        );

        final Widget body = widget.scrollBuilder != null
            ? widget.scrollBuilder!(context, _scrollController)
            : SingleChildScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: widget.padding,
                child: widget.builder!(context),
              );

        return AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[
            widget.routeAnimation,
            _coordinator.extent,
          ]),
          builder: (BuildContext context, Widget? child) {
            final bool reduce = !appAnimationsEnabled(context);
            final double routeT = reduce
                ? 1.0
                : TgMotion.easeOutQuint.transform(
                    widget.routeAnimation.value.clamp(0.0, 1.0),
                  );
            final double rawExtent = _coordinator.extent.value.clamp(
              0.0,
              _coordinator.maxHeight,
            );
            final double visibleHeight = rawExtent * routeT;

            // Continuous morph factor `expandT` in [0, 1] as the sheet moves
            // from ~75% height up to full-screen (`maxHeight`).
            final double morphStart = math.max(
              _coordinator.initialHeight,
              _coordinator.maxHeight * 0.74,
            );
            final double morphSpan = math.max(
              1.0,
              _coordinator.maxHeight - morphStart,
            );
            final double rawExpand =
                ((rawExtent - morphStart) / morphSpan).clamp(0.0, 1.0);
            final double expandT = Curves.easeOutCubic.transform(rawExpand);

            // At drawer state: floating rounded card (capped nicely on wide
            // desktop windows). At full-screen (`expandT == 1`): spreads cleanly
            // across 100% of the window width & height with zero uncovered edges.
            final double drawerMargin = TpTokens.space2;
            final double outerMargin = lerpDouble(drawerMargin, 0, expandT)!;
            final double drawerWidth = math.min(
              math.max(0.0, viewportW - drawerMargin * 2),
              560.0,
            );
            final double sheetWidth =
                lerpDouble(drawerWidth, viewportW, expandT)!;
            final double sheetHeight = math.max(
              0.0,
              visibleHeight - outerMargin * 2,
            );
            final double cornerRadius =
                lerpDouble(TpTokens.radiusL, 0, expandT)!;
            final double topInset = lerpDouble(
              0,
              mediaPadding.top + TpTokens.space2,
              expandT,
            )!;
            final double scrimFactor =
                (rawExtent / math.max(1.0, _coordinator.initialHeight))
                    .clamp(0.0, 1.0) *
                routeT;
            final bool isFullscreenSolid = expandT >= 0.96;

            final Widget headerLeading = expandT > 0.05
                ? Opacity(
                    opacity: expandT,
                    child: SizedBox(
                      width: lerpDouble(0, 40, expandT),
                      child: ClipRect(
                        child: TpIconButton(
                          key: TpBottomSheet.fullscreenBackKey,
                          icon: TpIcons.chevronLeft,
                          tooltip: '收起',
                          onPressed: _collapseOrClose,
                        ),
                      ),
                    ),
                  )
                : (widget.leadingAction ?? const SizedBox.shrink());

            final bool hasLeading =
                expandT > 0.05 || widget.leadingAction != null;

            final Widget sheetContent = Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragStart: _handleHeaderDragStart,
                    onVerticalDragUpdate: _handleHeaderDragUpdate,
                    onVerticalDragEnd: _handleHeaderDragEnd,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        SizedBox(height: topInset),
                        if (widget.showHandle && expandT < 0.96)
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _coordinator.animateToFullscreen,
                            child: Opacity(
                              opacity: (1 - expandT).clamp(0.0, 1.0),
                              child: SizedBox(
                                height: lerpDouble(18, 0, expandT),
                                child: ClipRect(
                                  child: TpBottomSheet._dragHandle(colors),
                                ),
                              ),
                            ),
                          ),
                        if (widget.title != null ||
                            widget.subtitle != null ||
                            hasLeading ||
                            widget.trailingAction != null ||
                            widget.showCloseButton)
                          TpBottomSheet._sheetHeader(
                            context,
                            title: widget.title,
                            subtitle: widget.subtitle,
                            leadingAction: hasLeading ? headerLeading : null,
                            trailingAction: widget.trailingAction,
                            showCloseButton: widget.showCloseButton,
                          ),
                      ],
                    ),
                  ),
                  if (expandT > 0.55)
                    Opacity(
                      opacity: ((expandT - 0.55) / 0.45).clamp(0.0, 1.0),
                      child: const TpDivider(),
                    ),
                  Expanded(child: child!),
                  SizedBox(
                    height: mediaPadding.bottom * (1 - expandT * 0.5),
                  ),
                ],
              ),
            );

            // Keep `sheetContent` in a stable Stack slot across all expandT
            // values (0.0 -> 1.0) so crossing the fullscreen threshold NEVER
            // unmounts the ListView or interrupts an active single-swipe drag.
            final Widget surface = SizedBox(
              key: TpBottomSheet.sheetKey,
              width: sheetWidth,
              height: sheetHeight,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  if (isFullscreenSolid)
                    ColoredBox(color: colors.surface)
                  else
                    TpGlassSurface(
                      borderRadius: BorderRadius.circular(cornerRadius),
                      alpha: lerpDouble(
                        colors.isDark ? 0.88 : 0.92,
                        1.0,
                        expandT,
                      ),
                      elevated: true,
                      showStroke: true,
                      child: const SizedBox.expand(),
                    ),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(cornerRadius),
                    child: sheetContent,
                  ),
                ],
              ),
            );

            return CallbackShortcuts(
              bindings: <ShortcutActivator, VoidCallback>{
                const SingleActivator(LogicalKeyboardKey.escape): () {
                  if (widget.isDismissible) _popNow();
                },
              },
              child: Focus(
                autofocus: true,
                child: Stack(
                  children: <Widget>[
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.isDismissible ? _popNow : null,
                        child: ColoredBox(
                          color: Colors.black.withValues(
                            alpha: 0.36 * scrimFactor,
                          ),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: EdgeInsets.only(
                          bottom: outerMargin + keyboardInset * (1 - expandT),
                        ),
                        child: surface,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
          child: body,
        );
      },
    );
  }
}

/// One row of a [TpActionSheet].
@immutable
class TpActionSheetItem {
  const TpActionSheetItem({
    required this.label,
    this.icon,
    this.subtitle,
    this.onTap,
    this.destructive = false,
    this.enabled = true,
    this.showChevron = false,
  });

  final String label;
  final IconData? icon;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool destructive;
  final bool enabled;
  final bool showChevron;
}

/// Telegram 12.4.0+ bottom action sheet: opens as a compact floating drawer and
/// automatically enables smooth drag-to-fullscreen scrolling when [expandable]
/// is true or when the action list is long (`> 6` items).
class TpActionSheet {
  const TpActionSheet._();

  static Future<void> show({
    required BuildContext context,
    String? title,
    String? message,
    required List<TpActionSheetItem> items,
    String cancelLabel = '取消',
    bool showCancel = true,
    bool? expandable,
  }) {
    final bool shouldExpand = expandable ?? items.length > 6;

    if (shouldExpand) {
      return TpBottomSheet.show<void>(
        context: context,
        title: title,
        subtitle: message,
        expandable: true,
        initialChildSize: 0.48,
        showCloseButton: true,
        scrollBuilder:
            (BuildContext sheetContext, ScrollController scrollController) {
              return ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(
                  TpTokens.space3,
                  TpTokens.space1,
                  TpTokens.space3,
                  TpTokens.space3,
                ),
                children: <Widget>[
                  for (final TpActionSheetItem item in items)
                    _row(sheetContext, item),
                  if (showCancel) ...<Widget>[
                    const SizedBox(height: TpTokens.space1),
                    const TpDivider(),
                    const SizedBox(height: TpTokens.space1),
                    _cancelRow(sheetContext, cancelLabel),
                  ],
                ],
              );
            },
      );
    }

    return TpBottomSheet.show<void>(
      context: context,
      padding: const EdgeInsets.fromLTRB(
        TpTokens.space3,
        TpTokens.space1,
        TpTokens.space3,
        TpTokens.space2,
      ),
      builder: (BuildContext sheetContext) {
        final TpColors colors = sheetContext.tpColors;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (title != null)
              Padding(
                padding: const EdgeInsets.only(bottom: TpTokens.space1),
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                    fontFamilyFallback: TpTypography.fontFamilyFallback,
                  ),
                ),
              ),
            if (message != null)
              Padding(
                padding: const EdgeInsets.only(bottom: TpTokens.space2),
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TpTypography.itemMeta(colors),
                ),
              ),
            for (final TpActionSheetItem item in items)
              _row(sheetContext, item),
            if (showCancel) ...<Widget>[
              const SizedBox(height: TpTokens.space1),
              const TpDivider(),
              const SizedBox(height: TpTokens.space1),
              _cancelRow(sheetContext, cancelLabel),
            ],
          ],
        );
      },
    );
  }

  static Widget _cancelRow(BuildContext sheetContext, String cancelLabel) {
    final TpColors colors = sheetContext.tpColors;
    return TpRipple(
      onTap: () => Navigator.of(sheetContext).pop(),
      pressedScale: 1,
      rippleAlpha: 0.08,
      borderRadius: BorderRadius.circular(TpTokens.radiusM),
      child: SizedBox(
        height: 50,
        child: Center(
          child: Text(
            cancelLabel,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w600,
              color: colors.brandInk,
              fontFamilyFallback: TpTypography.fontFamilyFallback,
            ),
          ),
        ),
      ),
    );
  }

  static Widget _row(BuildContext context, TpActionSheetItem item) {
    final TpColors colors = context.tpColors;
    final Color color = !item.enabled
        ? colors.textMuted
        : item.destructive
        ? colors.dangerRed
        : colors.textPrimary;

    return Opacity(
      opacity: item.enabled ? 1 : 0.45,
      child: TpRipple(
        onTap: item.enabled
            ? () {
                Navigator.of(context).pop();
                item.onTap?.call();
              }
            : null,
        pressedScale: 1,
        rippleAlpha: 0.08,
        borderRadius: BorderRadius.circular(TpTokens.radiusS),
        child: SizedBox(
          height: 52,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: TpTokens.space2),
            child: Row(
              children: <Widget>[
                if (item.icon != null) ...<Widget>[
                  Icon(item.icon, size: TpTokens.iconL, color: color),
                  const SizedBox(width: TpTokens.space3),
                ],
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w500,
                          color: color,
                          fontFamilyFallback: TpTypography.fontFamilyFallback,
                        ),
                      ),
                      if (item.subtitle != null)
                        Text(
                          item.subtitle!,
                          style: TpTypography.itemMeta(colors),
                        ),
                    ],
                  ),
                ),
                if (item.showChevron)
                  Icon(
                    TpIcons.chevronRight,
                    size: TpTokens.iconS,
                    color: colors.textMuted,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
