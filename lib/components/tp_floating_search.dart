import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
import 'tp_icon_button.dart';
import 'tp_nav_scaffold.dart';
import 'tp_text_field.dart';

/// Display mode for [TpFloatingSearchController] and [TpFloatingSearchHost].
enum TpFloatingSearchMode {
  /// Telegram Home pattern: an inline capsule search box
  /// ([TpFloatingSearchInline]) rests at the top of the page. Scrolling past it
  /// hides the inline field and smoothly animates [TpFloatingSearchAction] into
  /// the AppBar. Pulling down or tapping the AppBar button slides down a
  /// floating shadowed capsule directly over the scrolling list.
  inlineCollapsible,

  /// Collapsed-by-default pattern (e.g. Deadlines, Grades): the AppBar search
  /// action stays visible while enabled, and tapping it slides down the
  /// floating shadowed capsule over the scrolling list without pushing layout.
  overlayOnly,
}

/// Coordinates a page's inline search bar ([TpFloatingSearchInline]), animated
/// AppBar search button ([TpFloatingSearchAction]), and floating shadowed
/// search overlay ([TpFloatingSearchHost]).
///
/// Only notifies listeners on discrete state transitions (scrolled-past,
/// floating open/closed, enabled), never on every scroll frame.
class TpFloatingSearchController extends ChangeNotifier {
  TpFloatingSearchController({
    TextEditingController? textController,
    FocusNode? focusNode,
    this.mode = TpFloatingSearchMode.inlineCollapsible,
    bool enabled = true,
    this.collapseOffset = 48.0,
    this.pullDownRevealDelta = 32.0,
    this.scrollDownDismissDelta = 24.0,
    this.onFloatingOpened,
    this.onFloatingClosed,
  }) : _ownedTextController = textController == null
           ? TextEditingController()
           : null,
       _externalTextController = textController,
       _ownedFocusNode = focusNode == null ? FocusNode() : null,
       _externalFocusNode = focusNode,
       _inlineFocusNode = FocusNode(),
       _enabled = enabled;

  final TextEditingController? _ownedTextController;
  final TextEditingController? _externalTextController;
  final FocusNode? _ownedFocusNode;
  final FocusNode? _externalFocusNode;
  final FocusNode _inlineFocusNode;

  final TpFloatingSearchMode mode;
  final double collapseOffset;
  final double pullDownRevealDelta;
  final double scrollDownDismissDelta;
  final VoidCallback? onFloatingOpened;
  final VoidCallback? onFloatingClosed;

  bool _enabled;
  bool _isScrolledPastInline = false;
  bool _isFloatingOpen = false;
  bool _pendingFloatingFocus = false;
  bool _disposed = false;

  GlobalKey? _hostKey;
  GlobalKey? _inlineKey;
  bool _inlineIsCollapsibleHeader = false;
  double _hostTopInset = 0.0;
  double? _measuredCollapseExtent;

  double? _lastPixels;
  double _pullUpAccum = 0.0;
  double _scrollDownAccum = 0.0;

  /// Shared text controller bound to both inline and floating search fields.
  TextEditingController get textController =>
      _externalTextController ?? _ownedTextController!;

  /// Focus node for the floating overlay search field.
  FocusNode get focusNode => _externalFocusNode ?? _ownedFocusNode!;

  /// Dedicated focus node for [TpFloatingSearchInline] so inline and floating
  /// fields never attach the same [FocusNode] simultaneously.
  FocusNode get inlineFocusNode => _inlineFocusNode;

  /// Whether search is currently available (set `false` on tabs without search,
  /// during selection mode, or while a prerequisite screen is shown).
  bool get enabled => _enabled;

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    if (!_enabled) {
      final bool wasOpen = _isFloatingOpen;
      _isScrolledPastInline = false;
      _isFloatingOpen = false;
      _pendingFloatingFocus = false;
      _resetScrollTracking();
      if (wasOpen) {
        _unfocusAll();
        onFloatingClosed?.call();
      }
    }
    _notify();
  }

  /// Current search query text.
  String get text => textController.text;

  /// Whether the query has any non-whitespace characters.
  bool get hasQuery => textController.text.trim().isNotEmpty;

  /// Whether either the floating or inline search field currently holds focus.
  bool get hasFocus => focusNode.hasFocus || inlineFocusNode.hasFocus;

  /// Whether the scroll view has moved past the inline resting search box.
  bool get isScrolledPastInline => _isScrolledPastInline;

  /// Whether the floating shadowed capsule search bar is currently open.
  bool get isFloatingOpen => _isFloatingOpen;

  /// Whether the AppBar search icon should currently be visible.
  ///
  /// - In [TpFloatingSearchMode.overlayOnly]: visible whenever [enabled].
  /// - In [TpFloatingSearchMode.inlineCollapsible]: visible whenever [enabled],
  ///   [isScrolledPastInline] is `true`, and [isFloatingOpen] is `false`.
  bool get showAppBarAction {
    if (!_enabled) return false;
    return switch (mode) {
      TpFloatingSearchMode.overlayOnly => true,
      TpFloatingSearchMode.inlineCollapsible =>
        _isScrolledPastInline && !_isFloatingOpen,
    };
  }

  /// True when an AppBar icon (e.g. [TpFloatingSearchAction] or iOS native bar
  /// item) should render a close/dismiss icon instead of the magnifying glass.
  bool get isOverlayCloseIcon =>
      mode == TpFloatingSearchMode.overlayOnly && _isFloatingOpen;

  /// Opens the floating shadowed search capsule.
  void openFloating({bool requestFocus = true}) {
    if (!_enabled || _disposed) return;
    if (_isFloatingOpen) {
      if (requestFocus) _requestFloatingFocusSoon();
      return;
    }
    _isFloatingOpen = true;
    _pendingFloatingFocus = requestFocus;
    _pullUpAccum = 0.0;
    _scrollDownAccum = 0.0;
    _notify();
    onFloatingOpened?.call();
    if (requestFocus) {
      _requestFloatingFocusSoon();
    }
  }

  /// Closes the floating shadowed search capsule.
  void closeFloating({bool clearQuery = false, bool unfocus = true}) {
    if (_disposed) return;
    final bool wasOpen = _isFloatingOpen;
    if (clearQuery && textController.text.isNotEmpty) {
      textController.clear();
    }
    if (unfocus) {
      _unfocusAll();
    }
    _pendingFloatingFocus = false;
    _pullUpAccum = 0.0;
    _scrollDownAccum = 0.0;
    if (!wasOpen) return;
    _isFloatingOpen = false;
    _notify();
    onFloatingClosed?.call();
  }

  /// Toggles the floating shadowed search capsule (used by AppBar actions).
  void toggleFloating({
    bool clearOnClose = false,
    bool requestFocusOnOpen = true,
  }) {
    if (_isFloatingOpen) {
      closeFloating(clearQuery: clearOnClose);
    } else {
      openFloating(requestFocus: requestFocusOnOpen);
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
    final bool wasOpen = _isFloatingOpen;
    final bool changed = _isScrolledPastInline || (closeOverlay && wasOpen);
    _isScrolledPastInline = false;
    if (closeOverlay) {
      _isFloatingOpen = false;
      _pendingFloatingFocus = false;
    }
    _resetScrollTracking();
    if (changed) {
      _notify();
      if (closeOverlay && wasOpen) {
        onFloatingClosed?.call();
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

    final bool nextScrolledPast = _computeScrolledPast(metrics);
    bool changed = false;
    bool closedOverlay = false;
    bool transferFocusToInline = false;

    if (nextScrolledPast != _isScrolledPastInline) {
      _isScrolledPastInline = nextScrolledPast;
      changed = true;
      if (!_isScrolledPastInline && _isFloatingOpen) {
        // Seamlessly hand back to the resting inline search bar with no double
        // search box.
        transferFocusToInline = focusNode.hasFocus;
        _isFloatingOpen = false;
        _pendingFloatingFocus = false;
        _pullUpAccum = 0.0;
        _scrollDownAccum = 0.0;
        closedOverlay = true;
      }
    }

    if (notification is ScrollUpdateNotification && _isScrolledPastInline) {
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
          if (!_isFloatingOpen &&
              _pullUpAccum >= pullDownRevealDelta &&
              pixels > collapseOffset) {
            _pullUpAccum = 0.0;
            _isFloatingOpen = true;
            _pendingFloatingFocus = false;
            changed = true;
            onFloatingOpened?.call();
          }
        } else if (delta > 0) {
          // User is scrolling down through content.
          _scrollDownAccum += delta;
          _pullUpAccum = 0.0;
          if (_isFloatingOpen &&
              !hasQuery &&
              !focusNode.hasFocus &&
              _scrollDownAccum >= scrollDownDismissDelta) {
            _scrollDownAccum = 0.0;
            _isFloatingOpen = false;
            _pendingFloatingFocus = false;
            changed = true;
            closedOverlay = true;
          }
        }
      }
    } else {
      _lastPixels = pixels;
    }

    if (changed) {
      _notify();
      if (closedOverlay) {
        onFloatingClosed?.call();
      }
      if (transferFocusToInline) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_disposed && inlineFocusNode.canRequestFocus) {
            inlineFocusNode.requestFocus();
          }
        });
      }
    }
    return false;
  }

  bool _computeScrolledPast(ScrollMetrics metrics) {
    final double pixels = metrics.pixels;
    if (!_inlineIsCollapsibleHeader && pixels <= 4.0) {
      _measureInlineCollapseExtent(pixels: pixels);
    }

    final double effectiveCollapse = _inlineIsCollapsibleHeader
        ? collapseOffset
        : (_measuredCollapseExtent ?? collapseOffset);

    if (!_isScrolledPastInline) {
      if (_inlineIsCollapsibleHeader &&
          metrics.maxScrollExtent <= effectiveCollapse + 16.0) {
        return false;
      }
      return pixels >= (effectiveCollapse - 8.0).clamp(16.0, 480.0);
    }
    final double expandThreshold =
        (effectiveCollapse - 28.0).clamp(4.0, effectiveCollapse * 0.75);
    return pixels > expandThreshold;
  }

  void _measureInlineCollapseExtent({double pixels = 0.0}) {
    if (_inlineIsCollapsibleHeader || _inlineKey == null || _hostKey == null) {
      return;
    }
    final RenderObject? inlineObj =
        _inlineKey!.currentContext?.findRenderObject();
    final RenderObject? hostObj = _hostKey!.currentContext?.findRenderObject();
    if (inlineObj is RenderBox &&
        inlineObj.attached &&
        inlineObj.hasSize &&
        hostObj is RenderBox &&
        hostObj.attached &&
        hostObj.hasSize) {
      final double inlineBottom = inlineObj
          .localToGlobal(
            Offset(0, inlineObj.size.height),
            ancestor: hostObj,
          )
          .dy;
      final double measured = inlineBottom + pixels - _hostTopInset;
      if (measured > 16.0) {
        _measuredCollapseExtent = measured.clamp(collapseOffset, 480.0);
      }
    }
  }

  void _registerHost(GlobalKey key, double topInset) {
    _hostKey = key;
    _hostTopInset = topInset;
  }

  void _updateHostTopInset(double topInset) {
    if ((_hostTopInset - topInset).abs() > 0.5) {
      _hostTopInset = topInset;
      _measuredCollapseExtent = null;
    }
  }

  void _unregisterHost(GlobalKey key) {
    if (identical(_hostKey, key)) {
      _hostKey = null;
    }
  }

  void _registerInline(GlobalKey key, {required bool collapsible}) {
    _inlineKey = key;
    _inlineIsCollapsibleHeader = collapsible;
    _measuredCollapseExtent = null;
  }

  void _unregisterInline(GlobalKey key) {
    if (identical(_inlineKey, key)) {
      _inlineKey = null;
      _inlineIsCollapsibleHeader = false;
      _measuredCollapseExtent = null;
    }
  }

  bool _consumePendingFocus() {
    if (!_pendingFloatingFocus) return false;
    _pendingFloatingFocus = false;
    return true;
  }

  void _requestFloatingFocusSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || !_isFloatingOpen) return;
      if (focusNode.canRequestFocus) {
        focusNode.requestFocus();
      }
    });
  }

  void _unfocusAll() {
    if (focusNode.hasFocus) focusNode.unfocus();
    if (inlineFocusNode.hasFocus) inlineFocusNode.unfocus();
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
    _inlineFocusNode.dispose();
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

  @override
  void initState() {
    super.initState();
    _lastVisible = widget.controller.showAppBarAction;
    _anim = AnimationController(
      vsync: this,
      duration: TgMotion.short,
      value: _lastVisible ? 1.0 : 0.0,
    );
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant TpFloatingSearchAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _syncVisibility(snapIfReduced: true);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _anim.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _syncVisibility(snapIfReduced: true);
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

/// Inline resting capsule search box paired with [TpFloatingSearchHost] in
/// [TpFloatingSearchMode.inlineCollapsible].
///
/// Place directly inside a `ListView` / `CustomScrollView` (default
/// `collapsible: false`) so it scrolls naturally upward and hands off cleanly
/// to the AppBar action, or set `collapsible: true` when mounted in a fixed
/// header above an `Expanded` scrollable list so it smoothly slides up and
/// collapses out of the header on scroll.
class TpFloatingSearchInline extends StatefulWidget {
  const TpFloatingSearchInline({
    super.key,
    required this.controller,
    this.fieldKey,
    this.hintText = '搜索',
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.suffix,
    this.autocorrect,
    this.enableSuggestions,
    this.showClearButton = true,
    this.collapsible = false,
    this.padding = EdgeInsets.zero,
    this.semanticLabel,
  });

  final TpFloatingSearchController controller;
  final Key? fieldKey;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final Widget? suffix;
  final bool? autocorrect;
  final bool? enableSuggestions;
  final bool showClearButton;

  /// When `true`, smoothly collapses vertical height to `0` while scrolled past
  /// (for fixed headers above an `Expanded` list).
  final bool collapsible;
  final EdgeInsetsGeometry padding;
  final String? semanticLabel;

  @override
  State<TpFloatingSearchInline> createState() => _TpFloatingSearchInlineState();
}

class _TpFloatingSearchInlineState extends State<TpFloatingSearchInline>
    with SingleTickerProviderStateMixin {
  final GlobalKey _inlineKey = GlobalKey();
  late final AnimationController _collapseAnim;

  @override
  void initState() {
    super.initState();
    _collapseAnim = AnimationController(
      vsync: this,
      duration: TgMotion.base,
      value: widget.collapsible && widget.controller.isScrolledPastInline
          ? 0.0
          : 1.0,
    );
    widget.controller._registerInline(
      _inlineKey,
      collapsible: widget.collapsible,
    );
    widget.controller.addListener(_onControllerChanged);
    _scheduleMeasure();
  }

  void _scheduleMeasure() {
    if (widget.collapsible) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.controller._measureInlineCollapseExtent();
    });
  }

  @override
  void didUpdateWidget(covariant TpFloatingSearchInline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.collapsible != widget.collapsible) {
      oldWidget.controller.removeListener(_onControllerChanged);
      oldWidget.controller._unregisterInline(_inlineKey);
      widget.controller._registerInline(
        _inlineKey,
        collapsible: widget.collapsible,
      );
      widget.controller.addListener(_onControllerChanged);
      _syncCollapse();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.controller._unregisterInline(_inlineKey);
    _collapseAnim.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _syncCollapse();
    setState(() {});
  }

  void _syncCollapse() {
    if (!widget.collapsible) {
      _collapseAnim.value = 1.0;
      return;
    }
    final bool expanded = !widget.controller.isScrolledPastInline;
    final bool instant =
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        !TickerMode.valuesOf(context).enabled;
    if (instant) {
      _collapseAnim.value = expanded ? 1.0 : 0.0;
    } else if (expanded) {
      unawaited(_collapseAnim.forward());
    } else {
      unawaited(_collapseAnim.reverse());
    }
  }

  @override
  Widget build(BuildContext context) {
    final Duration fadeDuration = appAnimationDuration(context, TgMotion.fast);
    final bool hideForFloating = widget.controller.isFloatingOpen;

    Widget field = Padding(
      key: _inlineKey,
      padding: widget.padding,
      child: AnimatedOpacity(
        duration: fadeDuration,
        curve: TgMotion.easeOutQuint,
        opacity: hideForFloating ? 0.0 : 1.0,
        child: IgnorePointer(
          ignoring: hideForFloating,
          child: TpTextField.search(
            key: widget.fieldKey,
            controller: widget.controller.textController,
            focusNode: widget.controller.inlineFocusNode,
            hintText: widget.hintText,
            onChanged: widget.onChanged,
            onSubmitted: widget.onSubmitted,
            onClear: widget.onClear,
            suffix: widget.suffix,
            autocorrect: widget.autocorrect,
            enableSuggestions: widget.enableSuggestions,
            showClearButton: widget.showClearButton,
            semanticLabel: widget.semanticLabel,
          ),
        ),
      ),
    );

    if (!widget.collapsible) return field;

    return AnimatedBuilder(
      animation: _collapseAnim,
      builder: (BuildContext context, Widget? child) {
        final double t = _collapseAnim.value.clamp(0.0, 1.0);
        if (t <= 0.001) return const SizedBox.shrink();
        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: t,
            child: Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(0, lerpDouble(-12.0, 0.0, t)!),
                child: child,
              ),
            ),
          ),
        );
      },
      child: field,
    );
  }
}

/// Hosts a page body alongside a Telegram-style floating shadowed capsule
/// search bar that slides down smoothly right below the AppBar without blocking
/// or covering the scroll region with an opaque background slab.
///
/// Automatically respects [TpChromeInsets] (including `AdaptiveNavigationScaffold`
/// and `TpNavScaffold`, both with `insetBodyTop: true` and `false`, and iOS
/// native navigation bars).
class TpFloatingSearchHost extends StatefulWidget {
  const TpFloatingSearchHost({
    super.key,
    required this.controller,
    required this.child,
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
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final VoidCallback? onClose;
  final Widget? suffix;
  final bool? autocorrect;
  final bool? enableSuggestions;
  final bool showClearButton;

  /// Whether to render a compact dismiss/retract icon inside the floating pill.
  /// Defaults to `true` in [TpFloatingSearchMode.inlineCollapsible] (where the
  /// AppBar search icon hides while floating is open) and `false` in
  /// [TpFloatingSearchMode.overlayOnly] (where the AppBar icon itself toggles
  /// to a close button).
  final bool? showCloseButton;

  /// Temporarily hides the floating overlay without altering controller state
  /// or remounting [child] (e.g. while a page enters multi-select mode).
  final bool suppressOverlay;

  final bool clearOnClose;
  final double maxWidth;
  final double horizontalPadding;

  /// Optional explicit top offset overriding [TpChromeInsets.top].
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
  /// that [TpFloatingSearchMode.overlayOnly] pages may add to their scroll
  /// view's `padding.top` while floating search is open so item #0 remains
  /// readable and tappable at scroll offset 0 while items still scroll cleanly
  /// behind the shadowed pill.
  static const double floatingClearance = 56.0;

  @override
  State<TpFloatingSearchHost> createState() => _TpFloatingSearchHostState();
}

class _TpFloatingSearchHostState extends State<TpFloatingSearchHost>
    with SingleTickerProviderStateMixin {
  final GlobalKey _hostKey = GlobalKey();
  late final AnimationController _slideController;

  @override
  void initState() {
    super.initState();
    _slideController = AnimationController(
      vsync: this,
      duration: TgMotion.base,
      reverseDuration: TgMotion.short,
      value: widget.controller.isFloatingOpen ? 1.0 : 0.0,
    )..addStatusListener(_onSlideStatusChanged);
    widget.controller._registerHost(_hostKey, 0.0);
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant TpFloatingSearchHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      oldWidget.controller._unregisterHost(_hostKey);
      widget.controller._registerHost(_hostKey, _resolvedTopInset(context));
      widget.controller.addListener(_onControllerChanged);
      _syncOverlay();
    } else if (oldWidget.suppressOverlay != widget.suppressOverlay) {
      _syncOverlay();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.controller._unregisterHost(_hostKey);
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
    final bool open = widget.controller.isFloatingOpen && !widget.suppressOverlay;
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
            widget.controller.isFloatingOpen &&
            !widget.suppressOverlay &&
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
        widget.showCloseButton ??
        (widget.controller.mode == TpFloatingSearchMode.inlineCollapsible);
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
    widget.controller._updateHostTopInset(topInset);

    final bool open = widget.controller.isFloatingOpen && !widget.suppressOverlay;
    final bool shouldMountOverlay =
        !widget.suppressOverlay && (open || _slideController.value > 0.001);

    return Stack(
      key: _hostKey,
      fit: StackFit.passthrough,
      children: <Widget>[
        NotificationListener<ScrollNotification>(
          onNotification: widget.controller.handleScrollNotification,
          child: widget.child,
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
                      key: TpFloatingSearchHost.floatingFieldKey,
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
