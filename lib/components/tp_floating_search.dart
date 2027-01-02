import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../utils/motion.dart';
import 'tp_icon_button.dart';
import 'tp_nav_scaffold.dart';
import 'tp_text_field.dart';

/// Display mode for [TpFloatingSearchController] and [TpFloatingSearchHost].
enum TpFloatingSearchMode {
  /// Single-layer Telegram-style floating search: ONE floating elevated search
  /// capsule rests right below the AppBar while at the top of the scroll view
  /// (whose content reserves [TpFloatingSearchHost.floatingClearance] in its
  /// top padding so item #0 sits cleanly underneath with zero overlap).
  ///
  /// Scrolling down past [TpFloatingSearchController.collapseOffset] slides
  /// that same capsule up and out while smoothly animating
  /// [TpFloatingSearchAction] into the AppBar. Pulling down or tapping the
  /// AppBar action slides the exact same capsule right back over the list, and
  /// scrolling back to the top leaves it seamlessly in place with zero
  /// two-stage handoff or duplicate field.
  inlineCollapsible,

  /// Collapsed-by-default pattern (e.g. Deadlines, Grades): the AppBar search
  /// action stays visible while enabled, and tapping it slides down the single
  /// floating shadowed capsule over the scrolling list without pushing layout.
  overlayOnly,
}

/// Coordinates a page's single floating search capsule ([TpFloatingSearchHost])
/// and animated AppBar search button ([TpFloatingSearchAction]).
///
/// Owns strictly ONE [TextEditingController] and ONE [FocusNode], and only
/// notifies listeners on discrete visibility/state transitions — never on every
/// scroll frame.
class TpFloatingSearchController extends ChangeNotifier {
  TpFloatingSearchController({
    TextEditingController? textController,
    FocusNode? focusNode,
    this.mode = TpFloatingSearchMode.inlineCollapsible,
    bool enabled = true,
    this.collapseOffset = 48.0,
    this.pullDownRevealDelta = 28.0,
    this.scrollDownDismissDelta = 24.0,
    this.onFloatingOpened,
    this.onFloatingClosed,
  }) : _ownedTextController = textController == null
           ? TextEditingController()
           : null,
       _externalTextController = textController,
       _ownedFocusNode = focusNode == null ? FocusNode() : null,
       _externalFocusNode = focusNode,
       _enabled = enabled;

  final TextEditingController? _ownedTextController;
  final TextEditingController? _externalTextController;
  final FocusNode? _ownedFocusNode;
  final FocusNode? _externalFocusNode;

  final TpFloatingSearchMode mode;
  final double collapseOffset;
  final double pullDownRevealDelta;
  final double scrollDownDismissDelta;
  final VoidCallback? onFloatingOpened;
  final VoidCallback? onFloatingClosed;

  bool _enabled;
  bool _isScrolledPast = false;
  bool _isOverlayRevealed = false;
  bool _pendingFloatingFocus = false;
  bool _disposed = false;

  double? _lastPixels;
  double _pullUpAccum = 0.0;
  double _scrollDownAccum = 0.0;

  /// The single text controller bound to the floating search capsule.
  TextEditingController get textController =>
      _externalTextController ?? _ownedTextController!;

  /// The single focus node bound to the floating search capsule.
  FocusNode get focusNode => _externalFocusNode ?? _ownedFocusNode!;

  /// Whether search is currently available (set `false` on tabs without search,
  /// during selection mode, or while a prerequisite screen is shown).
  bool get enabled => _enabled;

  set enabled(bool value) {
    if (_enabled == value) return;
    final bool wasVisible = isFloatingOpen;
    _enabled = value;
    if (!_enabled) {
      _isScrolledPast = false;
      _isOverlayRevealed = false;
      _pendingFloatingFocus = false;
      _resetScrollTracking();
      _unfocus();
    }
    _notify();
    if (wasVisible && !isFloatingOpen) {
      onFloatingClosed?.call();
    }
  }

  /// Current search query text.
  String get text => textController.text;

  /// Whether the query has any non-whitespace characters.
  bool get hasQuery => textController.text.trim().isNotEmpty;

  /// Whether the search field currently holds focus.
  bool get hasFocus => focusNode.hasFocus;

  /// Whether the scroll view has moved past [collapseOffset] and not yet
  /// returned to the top resting zone.
  bool get isScrolledPast => _isScrolledPast;

  /// Whether the single floating search capsule is currently visible.
  ///
  /// - In [TpFloatingSearchMode.inlineCollapsible]: visible while [enabled] and
  ///   either resting at the top (`!isScrolledPast`) or revealed over scrolled
  ///   content (via pull-down or tapping [TpFloatingSearchAction]).
  /// - In [TpFloatingSearchMode.overlayOnly]: visible while [enabled] and
  ///   explicitly opened via [openFloating] / [toggleFloating].
  bool get isFloatingOpen {
    if (!_enabled) return false;
    return switch (mode) {
      TpFloatingSearchMode.overlayOnly => _isOverlayRevealed,
      TpFloatingSearchMode.inlineCollapsible =>
        !_isScrolledPast || _isOverlayRevealed,
    };
  }

  /// Whether the floating capsule is currently summoned over scrolled content
  /// (as opposed to resting in the reserved top padding area).
  bool get isRevealedOverContent =>
      _enabled &&
      mode == TpFloatingSearchMode.inlineCollapsible &&
      _isScrolledPast &&
      _isOverlayRevealed;

  /// Whether the compact retract chevron inside the capsule should show by
  /// default (only while hovering over scrolled content in
  /// [TpFloatingSearchMode.inlineCollapsible]).
  bool get showRetractButton => isRevealedOverContent;

  /// Whether the AppBar search icon should currently be visible.
  ///
  /// - In [TpFloatingSearchMode.overlayOnly]: visible whenever [enabled].
  /// - In [TpFloatingSearchMode.inlineCollapsible]: visible whenever [enabled]
  ///   and the floating capsule is currently hidden (`isScrolledPast` and not
  ///   revealed).
  bool get showAppBarAction {
    if (!_enabled) return false;
    return switch (mode) {
      TpFloatingSearchMode.overlayOnly => true,
      TpFloatingSearchMode.inlineCollapsible =>
        _isScrolledPast && !_isOverlayRevealed,
    };
  }

  /// True when an AppBar icon (e.g. [TpFloatingSearchAction] or iOS native bar
  /// item) should render a close/dismiss icon instead of the magnifying glass.
  bool get isOverlayCloseIcon =>
      mode == TpFloatingSearchMode.overlayOnly && _isOverlayRevealed;

  double get _expandThreshold => (collapseOffset * 0.25).clamp(4.0, 16.0);

  /// Reveals (or focuses) the floating search capsule.
  void openFloating({bool requestFocus = true}) {
    if (!_enabled || _disposed) return;
    final bool wasVisible = isFloatingOpen;
    if (mode == TpFloatingSearchMode.overlayOnly) {
      if (_isOverlayRevealed) {
        if (requestFocus) _requestFloatingFocusSoon();
        return;
      }
      _isOverlayRevealed = true;
    } else {
      if (!_isScrolledPast) {
        // Already visible in its resting position at the top.
        if (requestFocus) _requestFloatingFocusSoon();
        return;
      }
      if (_isOverlayRevealed) {
        if (requestFocus) _requestFloatingFocusSoon();
        return;
      }
      _isOverlayRevealed = true;
    }
    _pendingFloatingFocus = requestFocus;
    _pullUpAccum = 0.0;
    _scrollDownAccum = 0.0;
    _notify();
    if (!wasVisible && isFloatingOpen) {
      onFloatingOpened?.call();
    }
    if (requestFocus) {
      _requestFloatingFocusSoon();
    }
  }

  /// Retracts the floating search capsule (or clears/unfocuses if at rest).
  void closeFloating({bool clearQuery = false, bool unfocus = true}) {
    if (_disposed) return;
    final bool wasVisible = isFloatingOpen;
    final bool wasRevealed = _isOverlayRevealed;
    if (clearQuery && textController.text.isNotEmpty) {
      textController.clear();
    }
    if (unfocus) {
      _unfocus();
    }
    _pendingFloatingFocus = false;
    _pullUpAccum = 0.0;
    _scrollDownAccum = 0.0;
    if (!wasRevealed) return;
    _isOverlayRevealed = false;
    _notify();
    if (wasVisible && !isFloatingOpen) {
      onFloatingClosed?.call();
    }
  }

  /// Toggles the floating search capsule (used by AppBar actions).
  void toggleFloating({
    bool clearOnClose = false,
    bool requestFocusOnOpen = true,
  }) {
    if (mode == TpFloatingSearchMode.overlayOnly) {
      if (_isOverlayRevealed) {
        closeFloating(clearQuery: clearOnClose);
      } else {
        openFloating(requestFocus: requestFocusOnOpen);
      }
    } else {
      if (isFloatingOpen) {
        closeFloating(clearQuery: clearOnClose);
      } else {
        openFloating(requestFocus: requestFocusOnOpen);
      }
    }
  }

  /// Clears the search text without altering floating visibility.
  void clear() {
    if (_disposed || textController.text.isEmpty) return;
    textController.clear();
    _notify();
  }

  /// Resets scroll collapse tracking (for example, when switching tabs or
  /// segments).
  void resetScroll({bool closeOverlay = true}) {
    if (_disposed) return;
    final bool wasVisible = isFloatingOpen;
    final bool changed =
        _isScrolledPast || (closeOverlay && _isOverlayRevealed);
    _isScrolledPast = false;
    if (closeOverlay) {
      _isOverlayRevealed = false;
      _pendingFloatingFocus = false;
    }
    _resetScrollTracking();
    if (changed) {
      _notify();
      if (wasVisible && !isFloatingOpen) {
        onFloatingClosed?.call();
      } else if (!wasVisible && isFloatingOpen) {
        onFloatingOpened?.call();
      }
    }
  }

  /// Feeds vertical [ScrollNotification]s from the page into the collapse /
  /// pull-down-reveal / scroll-down-dismiss state machine.
  ///
  /// Called automatically by [TpFloatingSearchHost].
  bool handleScrollNotification(ScrollNotification notification) {
    if (_disposed ||
        !_enabled ||
        mode != TpFloatingSearchMode.inlineCollapsible ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }

    final ScrollMetrics metrics = notification.metrics;
    final double pixels = metrics.pixels;

    if (notification is ScrollStartNotification) {
      _lastPixels = pixels;
      _pullUpAccum = 0.0;
      _scrollDownAccum = 0.0;
      return false;
    }

    if (notification is ScrollEndNotification) {
      _lastPixels = pixels;
      _pullUpAccum = 0.0;
      _scrollDownAccum = 0.0;
    }

    final bool wasVisible = isFloatingOpen;
    final bool nextScrolledPast = _computeScrolledPast(metrics);
    bool changed = false;

    if (nextScrolledPast != _isScrolledPast) {
      _isScrolledPast = nextScrolledPast;
      changed = true;
      if (_isScrolledPast) {
        // Crossed past collapseOffset while scrolling down: keep open only if
        // the user is actively focused inside the search field; otherwise hide
        // cleanly and animate TpFloatingSearchAction into the AppBar (selected
        // if a query is active).
        _isOverlayRevealed = focusNode.hasFocus;
      } else {
        // Returned to top resting zone: the single floating capsule stays (or
        // slides right back) in place with zero handoff or duplicate field.
        _isOverlayRevealed = false;
      }
      _pendingFloatingFocus = false;
      _pullUpAccum = 0.0;
      _scrollDownAccum = 0.0;
    }

    if (notification is ScrollUpdateNotification && _isScrolledPast) {
      final double prev = _lastPixels ?? pixels;
      final double delta = pixels - prev;
      _lastPixels = pixels;

      final bool inBounds =
          pixels >= metrics.minScrollExtent &&
          pixels <= metrics.maxScrollExtent;
      if (inBounds) {
        if (delta < 0) {
          // User is pulling down / scrolling up toward top.
          _pullUpAccum += -delta;
          _scrollDownAccum = 0.0;
          if (!_isOverlayRevealed &&
              _pullUpAccum >= pullDownRevealDelta &&
              pixels > collapseOffset) {
            _pullUpAccum = 0.0;
            _isOverlayRevealed = true;
            _pendingFloatingFocus = false;
            changed = true;
          }
        } else if (delta > 0) {
          // User is scrolling down through content.
          _scrollDownAccum += delta;
          _pullUpAccum = 0.0;
          if (_isOverlayRevealed &&
              !focusNode.hasFocus &&
              _scrollDownAccum >= scrollDownDismissDelta) {
            _scrollDownAccum = 0.0;
            _isOverlayRevealed = false;
            _pendingFloatingFocus = false;
            changed = true;
          }
        }
      }
    } else {
      _lastPixels = pixels;
    }

    if (changed) {
      final bool isVisible = isFloatingOpen;
      _notify();
      if (!wasVisible && isVisible) {
        onFloatingOpened?.call();
      } else if (wasVisible && !isVisible) {
        onFloatingClosed?.call();
      }
    }
    return false;
  }

  /// Restores the resting capsule when content shrinks back to the top without
  /// a user scroll gesture (e.g. after filtering or data reload).
  bool handleScrollMetricsNotification(ScrollMetricsNotification notification) {
    if (_disposed ||
        !_enabled ||
        mode != TpFloatingSearchMode.inlineCollapsible ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (_isScrolledPast && notification.metrics.pixels <= _expandThreshold) {
      final bool wasVisible = isFloatingOpen;
      _isScrolledPast = false;
      _isOverlayRevealed = false;
      _pendingFloatingFocus = false;
      _resetScrollTracking();
      _notify();
      if (!wasVisible && isFloatingOpen) {
        onFloatingOpened?.call();
      }
    }
    return false;
  }

  bool _computeScrolledPast(ScrollMetrics metrics) {
    final double pixels = metrics.pixels;
    if (!_isScrolledPast) {
      if (metrics.maxScrollExtent <= collapseOffset + 8.0) {
        return false;
      }
      return pixels >= collapseOffset;
    }
    return pixels > _expandThreshold;
  }

  bool _consumePendingFocus() {
    if (!_pendingFloatingFocus) return false;
    _pendingFloatingFocus = false;
    return true;
  }

  void _requestFloatingFocusSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || !isFloatingOpen) return;
      if (focusNode.canRequestFocus) {
        focusNode.requestFocus();
      }
    });
  }

  void _unfocus() {
    if (focusNode.hasFocus) focusNode.unfocus();
  }

  void _resetScrollTracking() {
    _lastPixels = null;
    _pullUpAccum = 0.0;
    _scrollDownAccum = 0.0;
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _ownedTextController?.dispose();
    _ownedFocusNode?.dispose();
    super.dispose();
  }
}

/// Animated AppBar search icon button driven by [TpFloatingSearchController].
///
/// Smoothly animates width, scale, and opacity using [TgMotion.short] and
/// [TgMotion.easeOutQuint], respects Reduce Motion without `AnimatedSize`, and
/// occupies strictly `0 × 0` px when hidden so sibling AppBar actions stay
/// cleanly aligned with zero empty gap.
class TpFloatingSearchAction extends StatefulWidget {
  const TpFloatingSearchAction({
    super.key,
    required this.controller,
    this.tooltip = '搜索',
    this.closeTooltip = '关闭搜索',
    this.clearOnClose = false,
    this.onPressed,
  });

  final TpFloatingSearchController controller;
  final String tooltip;
  final String closeTooltip;
  final bool clearOnClose;

  /// Optional custom tap callback overriding the default toggle/open behavior.
  final VoidCallback? onPressed;

  static const Key buttonKey = ValueKey<String>('tp-floating-search-action');

  @override
  State<TpFloatingSearchAction> createState() => _TpFloatingSearchActionState();
}

class _TpFloatingSearchActionState extends State<TpFloatingSearchAction>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  bool _lastVisible = false;
  bool _lastHasQuery = false;

  @override
  void initState() {
    super.initState();
    _lastVisible = widget.controller.showAppBarAction;
    _lastHasQuery = widget.controller.hasQuery;
    _anim = AnimationController(
      vsync: this,
      duration: TgMotion.short,
      value: _lastVisible ? 1.0 : 0.0,
    );
    widget.controller.addListener(_onControllerChanged);
    widget.controller.textController.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant TpFloatingSearchAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      oldWidget.controller.textController.removeListener(_onTextChanged);
      widget.controller.addListener(_onControllerChanged);
      widget.controller.textController.addListener(_onTextChanged);
      _lastHasQuery = widget.controller.hasQuery;
      _syncVisibility(snapIfReduced: true);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.controller.textController.removeListener(_onTextChanged);
    _anim.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _lastHasQuery = widget.controller.hasQuery;
    _syncVisibility(snapIfReduced: true);
    setState(() {});
  }

  void _onTextChanged() {
    if (!mounted) return;
    final bool hasQuery = widget.controller.hasQuery;
    if (hasQuery == _lastHasQuery) return;
    _lastHasQuery = hasQuery;
    setState(() {});
  }

  void _syncVisibility({required bool snapIfReduced}) {
    final bool visible = widget.controller.showAppBarAction;
    _lastVisible = visible;
    final bool instant =
        snapIfReduced &&
        ((MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
            !TickerMode.valuesOf(context).enabled);
    if (instant) {
      _anim.value = visible ? 1.0 : 0.0;
    } else if (visible) {
      unawaited(_anim.forward());
    } else {
      unawaited(_anim.reverse());
    }
  }

  void _handleTap() {
    if (widget.onPressed != null) {
      widget.onPressed!();
      return;
    }
    if (widget.controller.mode == TpFloatingSearchMode.overlayOnly) {
      widget.controller.toggleFloating(clearOnClose: widget.clearOnClose);
    } else {
      widget.controller.openFloating(requestFocus: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool visible = widget.controller.showAppBarAction;
    if (visible != _lastVisible) {
      _syncVisibility(snapIfReduced: true);
    }
    final bool showClose = widget.controller.isOverlayCloseIcon;
    final String label = showClose ? widget.closeTooltip : widget.tooltip;

    return AnimatedBuilder(
      animation: _anim,
      builder: (BuildContext context, Widget? child) {
        final double raw = _anim.value.clamp(0.0, 1.0);
        if (raw <= 0.001) {
          return const SizedBox.shrink();
        }
        final double t = TgMotion.easeOutQuint.transform(raw);
        return ClipRect(
          child: Align(
            alignment: Alignment.center,
            widthFactor: t,
            child: Opacity(
              opacity: t,
              child: Transform.scale(
                scale: lerpDouble(0.72, 1.0, t)!,
                child: IgnorePointer(
                  ignoring: !visible,
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
      child: TpIconButton(
        key: TpFloatingSearchAction.buttonKey,
        icon: showClose ? TpIcons.close : TpIcons.search,
        selected: widget.controller.hasQuery && !showClose,
        tooltip: label,
        semanticLabel: label,
        onPressed: _handleTap,
      ),
    );
  }
}

/// Hosts a page body alongside ONE single Telegram-style floating shadowed
/// capsule search bar that rests cleanly below the AppBar (with
/// [floatingClearance] top padding in the scrollable body) and slides smoothly
/// out/in on scroll without blocking or covering the scroll region with an
/// opaque background slab.
///
/// Automatically respects [TpChromeInsets] (including `AdaptiveNavigationScaffold`
/// and `TpNavScaffold`, both with `insetBodyTop: true` and `false`, and iOS
/// native navigation bars).
class TpFloatingSearchHost extends StatefulWidget {
  const TpFloatingSearchHost({
    super.key,
    required this.controller,
    required this.child,
    this.fieldKey,
    this.hintText = '搜索',
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.onClose,
    this.suffix,
    this.autocorrect,
    this.enableSuggestions,
    this.showClearButton = true,
    this.showCloseButton,
    this.suppressOverlay = false,
    this.clearOnClose = false,
    this.maxWidth = TpTokens.singleColumnMaxWidth,
    this.horizontalPadding = TpTokens.pageHorizontalPadding,
    this.topOffset,
    this.semanticLabel,
    this.closeTooltip = '收起搜索',
  });

  final TpFloatingSearchController controller;
  final Widget child;

  /// Optional key placed on the single [TpTextField.search] widget.
  /// Defaults to [floatingFieldKey].
  final Key? fieldKey;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final VoidCallback? onClose;
  final Widget? suffix;
  final bool? autocorrect;
  final bool? enableSuggestions;
  final bool showClearButton;

  /// Whether to render a compact retract chevron inside the floating capsule.
  /// Defaults to [TpFloatingSearchController.showRetractButton] (shown only
  /// when summoned over scrolled content in
  /// [TpFloatingSearchMode.inlineCollapsible], never when resting at top or in
  /// [TpFloatingSearchMode.overlayOnly]).
  final bool? showCloseButton;

  /// Temporarily hides the floating capsule without altering controller state
  /// or remounting [child] (e.g. while a page enters multi-select mode or has
  /// no searchable content yet).
  final bool suppressOverlay;

  final bool clearOnClose;
  final double maxWidth;
  final double horizontalPadding;

  /// Optional explicit top chrome inset overriding [TpChromeInsets.top].
  /// The floating capsule is positioned at `resolvedTopInset + TpTokens.space2`.
  final double? topOffset;

  final String? semanticLabel;
  final String closeTooltip;

  static const Key overlayKey = ValueKey<String>('tp-floating-search-overlay');
  static const Key floatingFieldKey = ValueKey<String>(
    'tp-floating-search-field',
  );
  static const Key closeButtonKey = ValueKey<String>(
    'tp-floating-search-close',
  );

  /// Recommended scroll-top content clearance (`44dp` capsule + `12dp` gap)
  /// added to the scrollable body's `padding.top` so content starts cleanly
  /// underneath the floating search pill at offset 0 with zero overlap while
  /// scrolling smoothly behind it.
  static const double floatingClearance = 56.0;

  @override
  State<TpFloatingSearchHost> createState() => _TpFloatingSearchHostState();
}

class _TpFloatingSearchHostState extends State<TpFloatingSearchHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slideController;

  bool get _shouldShowCapsule =>
      widget.controller.isFloatingOpen && !widget.suppressOverlay;

  @override
  void initState() {
    super.initState();
    _slideController = AnimationController(
      vsync: this,
      duration: TgMotion.base,
      reverseDuration: TgMotion.short,
      value: _shouldShowCapsule ? 1.0 : 0.0,
    )..addStatusListener(_onSlideStatusChanged);
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant TpFloatingSearchHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _syncOverlay();
    } else if (oldWidget.suppressOverlay != widget.suppressOverlay) {
      _syncOverlay();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _slideController
      ..removeStatusListener(_onSlideStatusChanged)
      ..dispose();
    super.dispose();
  }

  void _onSlideStatusChanged(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.dismissed) {
      setState(() {});
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _syncOverlay();
    setState(() {});
  }

  void _syncOverlay() {
    final bool open = _shouldShowCapsule;
    final bool instant =
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        !TickerMode.valuesOf(context).enabled;
    if (instant) {
      _slideController.value = open ? 1.0 : 0.0;
    } else if (open) {
      unawaited(_slideController.forward());
    } else {
      unawaited(_slideController.reverse());
    }
    if (open && widget.controller._consumePendingFocus()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _shouldShowCapsule &&
            widget.controller.focusNode.canRequestFocus) {
          widget.controller.focusNode.requestFocus();
        }
      });
    }
  }

  double _resolvedTopInset(BuildContext context) =>
      widget.topOffset ?? (TpChromeInsets.maybeOf(context)?.top ?? 0.0);

  void _handleClose() {
    final bool hadText = widget.controller.text.isNotEmpty;
    widget.controller.closeFloating(clearQuery: widget.clearOnClose);
    if (widget.clearOnClose && hadText) {
      widget.onChanged?.call('');
      widget.onClear?.call();
    }
    widget.onClose?.call();
  }

  Widget? _buildFloatingSuffix() {
    final bool showClose =
        widget.showCloseButton ?? widget.controller.showRetractButton;
    final Widget? userSuffix = widget.suffix;
    if (!showClose && userSuffix == null) return null;

    final Widget? closeBtn = showClose
        ? TpIconButton(
            key: TpFloatingSearchHost.closeButtonKey,
            icon: TpIcons.expandLess,
            size: 28,
            iconSize: TpTokens.iconS,
            tooltip: widget.closeTooltip,
            semanticLabel: widget.closeTooltip,
            onPressed: _handleClose,
          )
        : null;

    if (userSuffix != null && closeBtn != null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: TpTokens.space1,
        children: <Widget>[userSuffix, closeBtn],
      );
    }
    return userSuffix ?? closeBtn;
  }

  @override
  Widget build(BuildContext context) {
    final double topInset = _resolvedTopInset(context);
    final bool open = _shouldShowCapsule;
    final bool shouldMountOverlay =
        !widget.suppressOverlay && (open || _slideController.value > 0.001);

    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        NotificationListener<ScrollMetricsNotification>(
          onNotification: widget.controller.handleScrollMetricsNotification,
          child: NotificationListener<ScrollNotification>(
            onNotification: widget.controller.handleScrollNotification,
            child: widget.child,
          ),
        ),
        if (shouldMountOverlay)
          Positioned(
            key: TpFloatingSearchHost.overlayKey,
            top: topInset + TpTokens.space2,
            left: 0,
            right: 0,
            child: AnimatedBuilder(
              animation: _slideController,
              builder: (BuildContext context, Widget? child) {
                final double raw = _slideController.value.clamp(0.0, 1.0);
                final double t = TgMotion.easeOutQuint.transform(raw);
                return IgnorePointer(
                  ignoring: !open,
                  child: Opacity(
                    opacity: t,
                    child: Transform.translate(
                      offset: Offset(0, lerpDouble(-20.0, 0.0, t)!),
                      child: Transform.scale(
                        scale: lerpDouble(0.96, 1.0, t)!,
                        alignment: Alignment.topCenter,
                        child: child,
                      ),
                    ),
                  ),
                );
              },
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: 1.0,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: widget.maxWidth + widget.horizontalPadding * 2,
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.horizontalPadding,
                    ),
                    child: TpTextField.search(
                      key: widget.fieldKey ?? TpFloatingSearchHost.floatingFieldKey,
                      controller: widget.controller.textController,
                      focusNode: widget.controller.focusNode,
                      elevated: true,
                      hintText: widget.hintText,
                      onChanged: widget.onChanged,
                      onSubmitted: widget.onSubmitted,
                      onClear: widget.onClear,
                      suffix: _buildFloatingSuffix(),
                      autocorrect: widget.autocorrect,
                      enableSuggestions: widget.enableSuggestions,
                      showClearButton: widget.showClearButton,
                      semanticLabel: widget.semanticLabel,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
