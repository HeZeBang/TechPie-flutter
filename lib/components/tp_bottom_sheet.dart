import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/haptics.dart';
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

  /// Key of the interactive drag handle hit zone in expandable sheets, for tests.
  static const Key dragHandleKey = ValueKey<String>(
    'tp-bottom-sheet-drag-handle',
  );

  /// Unified bottom scroll inset for sheet content: `extra` (`16 dp` by
  /// default) breathing room above the bottom system gesture bar. Drops
  /// `viewPadding.bottom` automatically while the software keyboard is open so
  /// input bars and scrollable lists sit flush above the keyboard.
  static double contentBottomPaddingOf(
    BuildContext context, {
    double extra = TpTokens.space4,
  }) {
    final MediaQueryData media = MediaQuery.of(context);
    final double safeBottom = media.viewInsets.bottom > 0
        ? 0.0
        : math.max(media.padding.bottom, media.viewPadding.bottom);
    return safeBottom + extra;
  }

  /// Default initial height ratio for expandable drawers (56% of viewport
  /// height). Taller content is strictly capped at this ratio on open and
  /// requires dragging up to full-screen (`1.0`) to scroll.
  static const double defaultInitialChildSize = 0.56;

  /// Safety cap for compact (`expandable: false`) sheets so no drawer can
  /// open oversized and cover the viewport without expanding to full-screen.
  static const double defaultMaxCompactHeightRatio = 0.58;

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
    double initialChildSize = defaultInitialChildSize,
    double minChildSize = 0.25,
    double maxChildSize = 1.0,
    double maxCompactHeightRatio = defaultMaxCompactHeightRatio,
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
        final MediaQueryData media = MediaQuery.of(sheetContext);
        final double keyboardInset = media.viewInsets.bottom;
        final double viewportW = media.size.width;
        final double viewportH = media.size.height;
        final double safeBottom = keyboardInset > 0
            ? 0.0
            : math.max(media.padding.bottom, media.viewPadding.bottom);
        final double maxCompactHeight = math.max(
          160.0,
          math.min(
            viewportH * maxCompactHeightRatio.clamp(0.30, 0.72),
            viewportH - keyboardInset - media.padding.top - TpTokens.space4,
          ),
        );
        final bool hasHeader = title != null ||
            subtitle != null ||
            leadingAction != null ||
            trailingAction != null ||
            showCloseButton;
        final EdgeInsets resolvedPadding = padding.resolve(
          Directionality.of(sheetContext),
        );
        final bool sheetOwnsPadding = resolvedPadding != EdgeInsets.zero;
        final EdgeInsets effectivePadding = sheetOwnsPadding
            ? resolvedPadding.copyWith(
                bottom: resolvedPadding.bottom + safeBottom,
              )
            : EdgeInsets.zero;

        final double targetWidth = math.min(viewportW, 560.0);
        return Padding(
          padding: EdgeInsets.only(bottom: keyboardInset),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: targetWidth,
              maxWidth: targetWidth,
              maxHeight: maxCompactHeight,
            ),
            child: TpGlassSurface(
              key: sheetKey,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(TpTokens.radiusL),
              ),
              alpha: colors.isDark ? 0.86 : 0.90,
              child: MediaQuery.removeViewInsets(
                context: sheetContext,
                removeBottom: true,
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
                        child: sheetOwnsPadding
                            ? MediaQuery.removePadding(
                                context: sheetContext,
                                removeBottom: true,
                                child: Padding(
                                  padding: effectivePadding,
                                  child: builder!(sheetContext),
                                ),
                              )
                            : builder!(sheetContext),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  static Widget _dragHandle(
    TpColors colors, {
    bool pressed = false,
    Duration duration = Duration.zero,
    EdgeInsetsGeometry margin = const EdgeInsets.only(
      top: TpTokens.space2,
      bottom: TpTokens.space1,
    ),
  }) {
    return Center(
      child: AnimatedContainer(
        duration: duration,
        curve: TgMotion.easeOutQuint,
        width: pressed ? 42 : 36,
        height: 4,
        margin: margin,
        decoration: BoxDecoration(
          color: colors.textMuted.withValues(alpha: pressed ? 0.58 : 0.36),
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
    double leadingGap = TpTokens.space2,
    double topPadding = TpTokens.space1,
    double bottomPadding = TpTokens.space2,
    bool? centerTitleOverride,
    Widget? trailingAction,
    bool showCloseButton = false,
  }) {
    final TpColors colors = context.tpColors;
    final bool hasTrailing = trailingAction != null || showCloseButton;
    final bool centerTitle =
        centerTitleOverride ?? (leadingAction != null && hasTrailing);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        centerTitle ? TpTokens.space3 : TpTokens.space4,
        topPadding,
        TpTokens.space3,
        bottomPadding,
      ),
      child: Row(
        children: <Widget>[
          if (leadingAction != null) ...<Widget>[
            leadingAction,
            if (leadingGap > 0) SizedBox(width: leadingGap),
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
    required this.isDismissible,
  }) : extent = AnimationController.unbounded(vsync: vsync, value: 0) {
    extent.addListener(_onExtentTick);
  }

  /// Current sheet height in logical pixels (`0 .. maxHeight`).
  final AnimationController extent;
  final VoidCallback onDismiss;
  bool reduceMotion;
  bool isDismissible;

  double viewportHeight = 0;
  double initialHeight = 0;
  double minHeight = 0;
  double maxHeight = 0;

  bool _initialized = false;
  bool _dismissing = false;
  bool _carryingMomentum = false;
  bool _snappingToMax = false;
  bool _isDragging = false;
  bool _dragStartedExpanded = false;
  bool _crossedExpandDetent = false;
  bool _crossedCollapseDetent = false;
  bool _crossedDismissDetent = false;
  int _animGeneration = 0;
  _TpSheetScrollPosition? _position;

  /// Punchy, slightly underdamped high-stiffness spring for crisp magnetic
  /// snapping into full-screen and back to resting height (`~160–200 ms`,
  /// decisive latch with zero sluggish tail).
  static final SpringDescription _snapSpring =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 1100.0,
        ratio: 0.90,
      );

  static const Tolerance _pixelTolerance = Tolerance(
    distance: 0.5,
    velocity: 5.0,
  );

  static const double _frictionDrag = 0.135;
  static const double _upwardVelocityThreshold = 140.0;
  static const double _downwardVelocityThreshold = 200.0;
  static const double _directionalSnapFraction = 0.28;
  static const double _detentHysteresis = 12.0;

  /// Brisk launch impulse (px/s) applied when tapping the handle to expand so
  /// the sheet pulls upward immediately with unmistakable magnetic snap.
  static const double _tapExpandLaunchVelocity = 700.0;

  /// Brisk downward impulse (px/s) when tapping back to collapse to resting
  /// drawer height.
  static const double _tapCollapseLaunchVelocity = -500.0;

  /// Minimum arrival velocity (px/s) required at [maxHeight] before using pure
  /// [FrictionSimulation] coasting. Below this threshold, friction decays into
  /// a slow crawl near the top; the energetic [_snapSpring] takes over instead
  /// for a crisp, decisive snap.
  static const double _minCarryArrivalVelocity = 480.0;

  double get _travel => math.max(0.0, maxHeight - initialHeight);
  double get _expandThreshold =>
      initialHeight + _travel * _directionalSnapFraction;
  double get _collapseThreshold =>
      maxHeight - _travel * _directionalSnapFraction;
  double get _dismissThreshold => minHeight * 0.88;

  bool get isFullyExpanded => maxHeight > 0 && extent.value >= maxHeight - 0.5;
  bool get isAnimating => extent.isAnimating;

  static void _emitSelectionHaptic() {
    unawaited(
      AppHaptics.play(
        AppHaptics.selection,
        fallback: HapticFeedback.selectionClick,
      ),
    );
  }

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
    if (maxHeight <= 0) return;
    if (_carryingMomentum) {
      if (extent.value >= maxHeight) {
        final double remainingVelocity = extent.velocity;
        _carryingMomentum = false;
        _animGeneration++;
        extent.stop();
        extent.value = maxHeight;
        if (remainingVelocity > 40 && _position != null) {
          _position!.continueBallisticScroll(remainingVelocity);
        }
      }
      return;
    }
    if (_snappingToMax && extent.value >= maxHeight) {
      _snappingToMax = false;
      _animGeneration++;
      extent.stop();
      extent.value = maxHeight;
    }
  }

  void stopAnimation() {
    _animGeneration++;
    _carryingMomentum = false;
    _snappingToMax = false;
    if (extent.isAnimating) extent.stop();
  }

  void beginDrag() {
    stopAnimation();
    _isDragging = true;
    final double midpoint = (initialHeight + maxHeight) * 0.5;
    _dragStartedExpanded = extent.value >= midpoint;
    _crossedExpandDetent = extent.value >= _expandThreshold;
    _crossedCollapseDetent = extent.value <= _collapseThreshold;
    _crossedDismissDetent = extent.value <= _dismissThreshold;
  }

  void _ensureDragging() {
    if (!_isDragging) beginDrag();
  }

  /// Consumes upward finger motion (`upPixels > 0`). Returns how many pixels
  /// were absorbed by growing the sheet toward [maxHeight].
  double consumeUpwardDrag(double upPixels) {
    if (upPixels <= 0 || maxHeight <= 0) return 0;
    _ensureDragging();
    final double room = maxHeight - extent.value;
    if (room <= 0) return 0;
    final double taken = math.min(upPixels, room);
    final double next = (extent.value + taken).clamp(0.0, maxHeight);
    extent.value = next;

    if (!_dragStartedExpanded &&
        !_crossedExpandDetent &&
        next >= _expandThreshold) {
      _crossedExpandDetent = true;
      _emitSelectionHaptic();
    }
    if (_crossedDismissDetent && next > _dismissThreshold + _detentHysteresis) {
      _crossedDismissDetent = false;
    }
    if (_dragStartedExpanded &&
        _crossedCollapseDetent &&
        next > _collapseThreshold + _detentHysteresis) {
      _crossedCollapseDetent = false;
    }
    return taken;
  }

  /// Consumes downward finger motion (`downPixels > 0`) when the inner list is
  /// already at scroll offset `0`.
  void consumeDownwardDrag(double downPixels) {
    if (downPixels <= 0 || maxHeight <= 0) return;
    _ensureDragging();
    final double rawNext = extent.value - downPixels;
    final double next;
    if (rawNext >= minHeight) {
      next = rawNext;
    } else {
      // Gentle rubber-band below minHeight while still allowing dismissal.
      final double over = minHeight - rawNext;
      next = math.max(0.0, minHeight - over * 0.65);
    }
    extent.value = next;

    if (_dragStartedExpanded &&
        !_crossedCollapseDetent &&
        next <= _collapseThreshold) {
      _crossedCollapseDetent = true;
      _emitSelectionHaptic();
    }
    if (isDismissible &&
        !_crossedDismissDetent &&
        next <= _dismissThreshold) {
      _crossedDismissDetent = true;
      _emitSelectionHaptic();
    }
    if (!_dragStartedExpanded &&
        _crossedExpandDetent &&
        next < _expandThreshold - _detentHysteresis) {
      _crossedExpandDetent = false;
    }
  }

  /// Handles finger release / fling with real velocity (`upwardVelocity > 0`
  /// means flicking UP toward full-screen, `< 0` means flicking DOWN).
  void fling(double upwardVelocity, {bool allowDismiss = true}) {
    if (_dismissing || maxHeight <= 0) return;
    final bool startedExpanded = _isDragging
        ? _dragStartedExpanded
        : extent.value >= (initialHeight + maxHeight) * 0.5;
    _isDragging = false;
    stopAnimation();

    final double current = extent.value;
    final double expandThreshold = _expandThreshold;
    final double collapseThreshold = _collapseThreshold;
    final double dismissThreshold = _dismissThreshold;

    // 1. Upward fling / release: snap crisply to full-screen, and only use
    //    pure friction coasting when arrival velocity at maxHeight is fast
    //    enough to feel brisk and carry meaningful momentum into the list.
    if (upwardVelocity > 0) {
      final FrictionSimulation coast = FrictionSimulation(
        _frictionDrag,
        current,
        upwardVelocity,
      );
      final double remaining = math.max(0.0, maxHeight - current);
      final double arrivalVelocity =
          upwardVelocity + remaining * math.log(_frictionDrag);
      final bool shouldExpand =
          upwardVelocity >= _upwardVelocityThreshold ||
          coast.finalX >= expandThreshold ||
          current >= expandThreshold;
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
        if (arrivalVelocity >= _minCarryArrivalVelocity) {
          _carryingMomentum = true;
          unawaited(extent.animateWith(coast));
        } else {
          _snapToFullscreen(velocity: upwardVelocity);
        }
        return;
      }
      _springTo(initialHeight, velocity: upwardVelocity);
      return;
    }

    // 2. Downward fling / release (`upwardVelocity <= 0`).
    final FrictionSimulation downCoast = FrictionSimulation(
      _frictionDrag,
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

    if (upwardVelocity < -_downwardVelocityThreshold) {
      _springTo(initialHeight, velocity: upwardVelocity);
      return;
    }

    final double snapLine =
        startedExpanded ? collapseThreshold : expandThreshold;
    if (current >= snapLine) {
      _snapToFullscreen(velocity: math.max(0.0, upwardVelocity));
    } else {
      _springTo(initialHeight, velocity: upwardVelocity);
    }
  }

  void animateToFullscreen() {
    if (_dismissing || maxHeight <= 0) return;
    _snapToFullscreen(velocity: _tapExpandLaunchVelocity);
  }

  void animateToInitial() {
    if (_dismissing || initialHeight <= 0) return;
    _springTo(initialHeight, velocity: _tapCollapseLaunchVelocity);
  }

  void _snapToFullscreen({required double velocity}) {
    stopAnimation();
    _isDragging = false;
    if (reduceMotion) {
      extent.value = maxHeight;
      return;
    }
    if ((maxHeight - extent.value).abs() < 0.5) {
      extent.value = maxHeight;
      return;
    }
    final int gen = _animGeneration;
    _snappingToMax = true;
    unawaited(
      extent
          .animateWith(
            SpringSimulation(
              _snapSpring,
              extent.value,
              maxHeight,
              velocity.clamp(0.0, 4000.0),
              tolerance: _pixelTolerance,
            ),
          )
          .whenComplete(() {
            if (gen != _animGeneration) return;
            _snappingToMax = false;
            if (!_dismissing && !extent.isAnimating) {
              extent.value = maxHeight;
            }
          }),
    );
  }

  void _springTo(double target, {required double velocity}) {
    stopAnimation();
    _isDragging = false;
    if (reduceMotion) {
      extent.value = target;
      return;
    }
    if ((target - extent.value).abs() < 0.5 && velocity.abs() < 5.0) {
      extent.value = target;
      return;
    }
    final int gen = _animGeneration;
    unawaited(
      extent
          .animateWith(
            SpringSimulation(
              _snapSpring,
              extent.value,
              target,
              velocity.clamp(-4000.0, 4000.0),
              tolerance: _pixelTolerance,
            ),
          )
          .whenComplete(() {
            if (gen != _animGeneration) return;
            if (!_dismissing && !extent.isAnimating) {
              extent.value = target;
            }
          }),
    );
  }

  void dismissWithVelocity(double upwardVelocity) {
    if (_dismissing) return;
    _dismissing = true;
    _isDragging = false;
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
  final ValueNotifier<bool> _hasOverflow = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _handlePressed = ValueNotifier<bool>(false);
  bool _popped = false;

  @override
  void initState() {
    super.initState();
    _coordinator = _TpSheetCoordinator(
      vsync: this,
      onDismiss: _popNow,
      reduceMotion: false,
      isDismissible: widget.isDismissible,
    );
    _scrollController = _TpSheetScrollController(coordinator: _coordinator);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _coordinator.reduceMotion = !appAnimationsEnabled(context);
  }

  @override
  void didUpdateWidget(covariant _TpExpandableSheetView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _coordinator.isDismissible = widget.isDismissible;
  }

  @override
  void dispose() {
    _handlePressed.dispose();
    _hasOverflow.dispose();
    _scrollController.dispose();
    _coordinator.dispose();
    super.dispose();
  }

  void _syncOverflowFlag(ScrollMetrics metrics) {
    final bool next = metrics.maxScrollExtent > 4.0;
    if (_hasOverflow.value != next) {
      _hasOverflow.value = next;
    }
  }

  void _popNow() {
    if (_popped || !mounted) return;
    _popped = true;
    Navigator.of(context).pop();
  }

  void _handleHeaderDragStart(DragStartDetails _) {
    _coordinator.beginDrag();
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

  void _handleHeaderDragCancel() {
    _coordinator.fling(0, allowDismiss: widget.isDismissible);
  }

  void _handleDragHandleTap() {
    if (_coordinator.isFullyExpanded) return;
    unawaited(
      AppHaptics.play(
        AppHaptics.selection,
        fallback: HapticFeedback.selectionClick,
      ),
    );
    _coordinator.animateToFullscreen();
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

        final double safeBottom = keyboardInset > 0
            ? 0.0
            : math.max(media.padding.bottom, media.viewPadding.bottom);
        final EdgeInsets resolvedPadding = widget.padding.resolve(
          Directionality.of(context),
        );
        final EdgeInsets effectiveScrollPadding = resolvedPadding == EdgeInsets.zero
            ? EdgeInsets.zero
            : resolvedPadding.copyWith(
                bottom: resolvedPadding.bottom + safeBottom,
              );

        final Widget body = NotificationListener<ScrollMetricsNotification>(
          onNotification: (ScrollMetricsNotification notification) {
            if (notification.depth == 0 &&
                notification.metrics.axis == Axis.vertical) {
              _syncOverflowFlag(notification.metrics);
            }
            return false;
          },
          child: widget.scrollBuilder != null
              ? widget.scrollBuilder!(context, _scrollController)
              : SingleChildScrollView(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: effectiveScrollPadding,
                  child: widget.builder!(context),
                ),
        );

        return AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[
            widget.routeAnimation,
            _coordinator.extent,
            _hasOverflow,
            _handlePressed,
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

            // Direct 1:1 morph factor `expandT` in [0, 1] across the full drag
            // from resting drawer height up to full-screen: tracks the finger
            // with zero lag during drags and lets the spring physics directly
            // drive a crisp magnetic snap without double-easing.
            final double morphStart = _coordinator.initialHeight;
            final double morphSpan = math.max(
              1.0,
              _coordinator.maxHeight - morphStart,
            );
            final double expandT =
                ((rawExtent - morphStart) / morphSpan).clamp(0.0, 1.0);

            // Bottom-docked, top-rounded sheet at drawer state (full-width on
            // mobile, centered 560 dp panel on wide desktop windows); smoothly
            // widens to 100% window width and flattens top corners (`24 -> 0`)
            // while keeping the bottom edge stationary against screen/keyboard.
            final double drawerWidth = math.min(viewportW, 560.0);
            final double bottomPad = keyboardInset;
            final double sheetWidth =
                lerpDouble(drawerWidth, viewportW, expandT)!;
            final double availableHeight = math.max(
              0.0,
              viewportH - bottomPad,
            );
            final double sheetHeight = math.min(
              math.max(0.0, visibleHeight),
              availableHeight,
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

            final bool hasStaticHeader = widget.title != null ||
                widget.subtitle != null ||
                widget.leadingAction != null ||
                widget.trailingAction != null ||
                widget.showCloseButton;

            // Smoothly reveal the fullscreen back button without ever flipping
            // layout height or padding abruptly across a hard threshold.
            final Widget backButton = TpIconButton(
              key: TpBottomSheet.fullscreenBackKey,
              icon: TpIcons.chevronLeft,
              tooltip: '收起',
              onPressed: _collapseOrClose,
            );

            Widget? headerSection;
            if (hasStaticHeader) {
              // Keep vertical height smooth while sliding the back button in
              // horizontally from 0 -> 40dp width. When the generous 32dp drag
              // handle is present at rest, trim redundant top header whitespace
              // so total header chrome stays compact (~70dp) and body space is
              // preserved.
              final double headerMinHeight = widget.showHandle
                  ? lerpDouble(38.0, 52.0, expandT)!
                  : 52.0;
              final double headerTopPadding = widget.showHandle
                  ? lerpDouble(0.0, TpTokens.space1, expandT)!
                  : TpTokens.space1;
              final double headerBottomPadding = widget.showHandle
                  ? lerpDouble(6.0, TpTokens.space2, expandT)!
                  : TpTokens.space2;
              final Widget? resolvedLeading;
              if (widget.leadingAction != null) {
                resolvedLeading = widget.leadingAction;
              } else if (expandT > 0.001) {
                final double backSlotHeight = widget.showHandle
                    ? lerpDouble(32.0, 40.0, expandT)!
                    : 40.0;
                resolvedLeading = IgnorePointer(
                  ignoring: expandT < 0.25,
                  child: Opacity(
                    opacity: Curves.easeIn.transform(expandT),
                    child: SizedBox(
                      width: lerpDouble(0, 40, expandT),
                      height: backSlotHeight,
                      child: ClipRect(
                        child: OverflowBox(
                          alignment: AlignmentDirectional.centerStart,
                          minWidth: 40,
                          maxWidth: 40,
                          minHeight: 40,
                          maxHeight: 40,
                          child: backButton,
                        ),
                      ),
                    ),
                  ),
                );
              } else {
                resolvedLeading = null;
              }

              headerSection = ConstrainedBox(
                constraints: BoxConstraints(minHeight: headerMinHeight),
                child: TpBottomSheet._sheetHeader(
                  context,
                  title: widget.title,
                  subtitle: widget.subtitle,
                  leadingAction: resolvedLeading,
                  leadingGap: widget.leadingAction != null
                      ? TpTokens.space2
                      : lerpDouble(0, TpTokens.space2, expandT)!,
                  topPadding: headerTopPadding,
                  bottomPadding: headerBottomPadding,
                  centerTitleOverride: widget.leadingAction != null &&
                      (widget.trailingAction != null || widget.showCloseButton),
                  trailingAction: widget.trailingAction,
                  showCloseButton: widget.showCloseButton,
                ),
              );
            } else if (expandT > 0.001) {
              // No static drawer header (e.g. Deadline / Course detail): grow
              // the fullscreen back-button header continuously from 0 -> 100%
              // height so body content stretches smoothly with zero jump.
              headerSection = ClipRect(
                child: Align(
                  alignment: AlignmentDirectional.bottomStart,
                  heightFactor: expandT,
                  child: IgnorePointer(
                    ignoring: expandT < 0.25,
                    child: Opacity(
                      opacity: Curves.easeIn.transform(expandT),
                      child: TpBottomSheet._sheetHeader(
                        context,
                        leadingAction: backButton,
                        leadingGap: 0,
                        centerTitleOverride: false,
                      ),
                    ),
                  ),
                ),
              );
            }

            final double dividerAlpha =
                ((expandT - 0.55) / 0.45).clamp(0.0, 1.0);
            final double handleHeight = widget.showHandle
                ? lerpDouble(32.0, 0.0, expandT)!
                : 0.0;
            final double handleOpacity = (1.0 - expandT * 1.35).clamp(0.0, 1.0);

            final Widget sheetContent = Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    dragStartBehavior: DragStartBehavior.down,
                    onVerticalDragStart: _handleHeaderDragStart,
                    onVerticalDragUpdate: _handleHeaderDragUpdate,
                    onVerticalDragEnd: _handleHeaderDragEnd,
                    onVerticalDragCancel: _handleHeaderDragCancel,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: colors.divider.withValues(
                              alpha: colors.divider.a * dividerAlpha,
                            ),
                            width: 0.75,
                          ),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          SizedBox(height: topInset),
                          if (handleHeight > 0.1)
                            Semantics(
                              button: true,
                              label: '展开全屏',
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: Listener(
                                  behavior: HitTestBehavior.translucent,
                                  onPointerDown: (_) =>
                                      _handlePressed.value = true,
                                  onPointerUp: (_) =>
                                      _handlePressed.value = false,
                                  onPointerCancel: (_) =>
                                      _handlePressed.value = false,
                                  child: GestureDetector(
                                    key: TpBottomSheet.dragHandleKey,
                                    behavior: HitTestBehavior.opaque,
                                    onTap: _handleDragHandleTap,
                                    child: Opacity(
                                      opacity: handleOpacity,
                                      child: SizedBox(
                                        height: handleHeight,
                                        child: ClipRect(
                                          child: OverflowBox(
                                            minHeight: 0,
                                            maxHeight: 32.0,
                                            alignment: Alignment.center,
                                            child: TpBottomSheet._dragHandle(
                                              colors,
                                              pressed: _handlePressed.value,
                                              duration: appAnimationDuration(
                                                context,
                                                TgMotion.fast,
                                              ),
                                              margin: EdgeInsets.zero,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (headerSection != null) headerSection,
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Stack(
                      children: <Widget>[
                        Positioned.fill(child: child!),
                        if (_hasOverflow.value && expandT < 0.85)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: 28,
                            child: IgnorePointer(
                              child: Opacity(
                                opacity: (1.0 - expandT / 0.85).clamp(0.0, 1.0),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: <Color>[
                                        colors.surface.withValues(alpha: 0.0),
                                        colors.surface.withValues(alpha: 0.90),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );

            // Keep `sheetContent` in a stable Stack slot across all expandT
            // values (0.0 -> 1.0) so crossing the fullscreen threshold NEVER
            // unmounts the ListView or interrupts an active single-swipe drag.
            final BorderRadius topRadius = BorderRadius.vertical(
              top: Radius.circular(cornerRadius),
            );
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
                      borderRadius: topRadius,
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
                    borderRadius: topRadius,
                    child: MediaQuery.removeViewInsets(
                      context: context,
                      removeBottom: true,
                      child: sheetContent,
                    ),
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
                        padding: EdgeInsets.only(bottom: bottomPad),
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
                padding: EdgeInsets.fromLTRB(
                  TpTokens.space3,
                  TpTokens.space1,
                  TpTokens.space3,
                  TpBottomSheet.contentBottomPaddingOf(sheetContext),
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
