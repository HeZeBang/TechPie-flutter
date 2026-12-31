import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/haptics.dart';
import '../utils/motion.dart';
import '../widgets/app_shell/adaptive_destination_label.dart';
import 'tp_badge.dart';
import 'tp_glass_surface.dart';

@immutable
class TpNavDestination {
  const TpNavDestination({
    required this.icon,
    required this.label,
    this.shortLabel,
    this.activeIcon,
    this.badgeCount,
  });

  final IconData icon;
  final IconData? activeIcon;
  final String label;
  final String? shortLabel;
  final int? badgeCount;
}

/// Telegram 12.4.0+ Liquid Glass bottom navigation bar (`MainTabsLayout` +
/// `GlassTabView`):
///
/// - Floating 56 dp stadium glass capsule (`margin: 8`, `maxWidth: 344`) built
///   on [TpGlassSurface] (blur3 + 3× saturation + 0.4 dp top-to-bottom bevel).
/// - Each tab owns a soft accent-tinted stadium pill (9% alpha) that scales in
///   from `0.6 → 1.0` over [TgMotion.medium] (320 ms decelerate) while the
///   icon crossfades and tints toward [TpColors.brandInk].
/// - Long-pressing detaches the pill into a spring-driven scrubbing lens
///   (`k=1500, ζ=0.75`) that follows the finger across tabs while the capsule
///   subtly swells `1.019×` pivoted toward the touch point.
class TpBottomNavBar extends StatefulWidget {
  const TpBottomNavBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    this.floating = true,
    this.respectSafeArea = true,
  });

  final List<TpNavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// Renders as Telegram 12.4's floating glass capsule (default). Set false
  /// only for compact embedded previews that should span full width flush.
  final bool floating;

  /// Adds `MediaQuery.paddingOf(context).bottom` below the floating bar.
  final bool respectSafeArea;

  static const double barHeight = 56;
  static const double margin = 8;
  static const double maxWidth = 344;

  @override
  State<TpBottomNavBar> createState() => _TpBottomNavBarState();
}

class _TpBottomNavBarState extends State<TpBottomNavBar>
    with TickerProviderStateMixin {
  late final List<AnimatedFloat> _selectedT = <AnimatedFloat>[
    for (final TpNavDestination _ in widget.destinations)
      AnimatedFloat(
        _invalidate,
        duration: TgMotion.medium,
        curve: Curves.decelerate,
      ),
  ];

  late final AnimatedFloat _barScaleT = AnimatedFloat(
    _invalidate,
    duration: const Duration(milliseconds: 380),
    curve: TgMotion.easeOutQuint,
  );

  static final SpringDescription _dragSpring =
      SpringDescription.withDampingRatio(mass: 1, stiffness: 1500, ratio: 0.75);

  late final AnimationController _glideX;
  late final AnimationController _settleX;

  bool _dragging = false;
  bool _settling = false;
  int? _dragIndex;
  double _dragX = 0;
  Offset _scalePivot = Offset.zero;
  int _restoreToken = 0;
  double _contentWidth = 0;
  double _contentHeight = 0;
  bool _framePending = false;
  bool _animationsEnabled = true;

  @override
  void initState() {
    super.initState();
    _glideX = AnimationController.unbounded(vsync: this)
      ..addListener(_onSpringTick);
    _settleX = AnimationController.unbounded(vsync: this)
      ..addListener(_onSpringTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool enabled = appAnimationsEnabled(context);
    if (_animationsEnabled && !enabled) {
      _restoreToken++;
      _settling = false;
      _glideX.stop();
      _glideX.value = 0;
      _settleX.stop();
      if (!_dragging) _dragIndex = null;
    }
    _animationsEnabled = enabled;
  }

  @override
  void didUpdateWidget(covariant TpBottomNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.destinations.length != widget.destinations.length) {
      while (_selectedT.length < widget.destinations.length) {
        _selectedT.add(
          AnimatedFloat(
            _invalidate,
            duration: TgMotion.medium,
            curve: Curves.decelerate,
          ),
        );
      }
      if (_selectedT.length > widget.destinations.length) {
        _selectedT.length = widget.destinations.length;
      }
    }
    if (oldWidget.selectedIndex != widget.selectedIndex &&
        _capsuleDetached &&
        widget.selectedIndex != _dragIndex) {
      _restoreToken++;
      _dragging = false;
      _settling = false;
      _dragIndex = null;
    }
  }

  @override
  void dispose() {
    _glideX.dispose();
    _settleX.dispose();
    super.dispose();
  }

  void _onSpringTick() {
    if (mounted) setState(() {});
  }

  void _invalidate() {
    if (_framePending) return;
    _framePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _framePending = false;
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  double get _cellWidth => widget.destinations.isEmpty
      ? 0
      : _contentWidth / widget.destinations.length;

  double _centerOf(int index) => _cellWidth * (index + 0.5);

  int _nearestIndex(double x) {
    if (widget.destinations.isEmpty || _cellWidth <= 0) return 0;
    return (x / _cellWidth).floor().clamp(0, widget.destinations.length - 1);
  }

  double get _freeCapsuleX =>
      _settling ? _settleX.value : _dragX + _glideX.value;

  bool get _capsuleDetached => _dragging || _settling;

  double _clampToCenters(double x) {
    if (widget.destinations.isEmpty) return 0;
    return x.clamp(_centerOf(0), _centerOf(widget.destinations.length - 1));
  }

  void _onLongPressStart(LongPressStartDetails details) {
    if (_contentWidth <= 0 || widget.destinations.isEmpty) return;
    _restoreToken++;
    unawaited(AppHaptics.play(AppHaptics.tabHold));
    _settleX.stop();
    _dragging = true;
    _settling = false;
    _dragX = _clampToCenters(details.localPosition.dx);
    final double glideFrom = _centerOf(widget.selectedIndex) - _dragX;
    _glideX.value = _animationsEnabled ? glideFrom : 0;
    if (_animationsEnabled) {
      unawaited(
        _glideX.animateWith(SpringSimulation(_dragSpring, glideFrom, 0, 0)),
      );
    }
    final int nearest = _nearestIndex(details.localPosition.dx);
    _dragIndex = nearest;
    if (nearest != widget.selectedIndex) {
      widget.onSelected(nearest);
    }
    _updatePivot(details.localPosition);
    setState(() {});
  }

  void _onLongPressMove(LongPressMoveUpdateDetails details) {
    if (!_dragging) return;
    _dragX = _clampToCenters(details.localPosition.dx);
    _dragIndex = _nearestIndex(details.localPosition.dx);
    _updatePivot(details.localPosition);
    setState(() {});
  }

  void _onLongPressEnd(LongPressEndDetails details) {
    if (!_dragging) return;
    final int target = _dragIndex ?? widget.selectedIndex;
    if (target != widget.selectedIndex) {
      widget.onSelected(target);
    }
    _dragging = false;
    _glideX.stop();
    if (!_animationsEnabled) {
      setState(() => _dragIndex = null);
      return;
    }
    _settling = true;
    final double from = _dragX + _glideX.value;
    _settleX.value = from;
    unawaited(
      _settleX.animateWith(
        SpringSimulation(
          _dragSpring,
          from,
          _centerOf(target),
          details.velocity.pixelsPerSecond.dx,
        ),
      ),
    );
    final int token = ++_restoreToken;
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 450), () {
        if (mounted && token == _restoreToken) {
          setState(() {
            _settling = false;
            _dragIndex = null;
          });
        }
      }),
    );
    setState(() {});
  }

  void _updatePivot(Offset local) {
    final double w = _contentWidth;
    final double h = _contentHeight;
    if (w <= 0 || h <= 0) return;
    final double cx = w / 2;
    final double cy = h / 2;
    final double dx = local.dx - cx;
    final double dy = local.dy - cy;
    final double nx = dx / (w / 2);
    final double ny = dy / (h / 2);
    final double r = math.sqrt(nx * nx + ny * ny);
    double px = cx;
    double py = cy;
    if (r > 1e-4) {
      final double mapped = 1.5 * r / (r + 0.5);
      final double scale = mapped / r;
      px = cx + dx * scale;
      py = cy + dy * scale;
    }
    _scalePivot = Offset(px + 4, cy + 3 * (py - cy) + 4);
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final double bottomInset =
        widget.respectSafeArea ? MediaQuery.viewPaddingOf(context).bottom : 0;
    const BorderRadius capsule = BorderRadius.all(
      Radius.circular(TpBottomNavBar.barHeight / 2),
    );
    final double barScale = 1 +
        0.019 *
            _barScaleT.setBool(
              _dragging && _animationsEnabled,
              force: !_animationsEnabled,
            );

    final Widget barBody = TpGlassSurface(
      borderRadius: capsule,
      elevated: widget.floating,
      child: SizedBox(
        height: TpBottomNavBar.barHeight,
        child: Padding(
          padding: const EdgeInsets.all(TpTokens.space1),
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              _contentWidth = constraints.maxWidth;
              _contentHeight = constraints.maxHeight;
              return RawGestureDetector(
                gestures: <Type, GestureRecognizerFactory>{
                  LongPressGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                        LongPressGestureRecognizer
                      >(
                        () => LongPressGestureRecognizer(
                          duration: const Duration(milliseconds: 375),
                          debugOwner: this,
                        ),
                        (LongPressGestureRecognizer recognizer) => recognizer
                          ..onLongPressStart = _onLongPressStart
                          ..onLongPressMoveUpdate = _onLongPressMove
                          ..onLongPressEnd = _onLongPressEnd,
                      ),
                },
                child: CustomPaint(
                  painter: _TpFreeCapsulePainter(
                    visible: _capsuleDetached,
                    centerX: _capsuleDetached ? _freeCapsuleX : 0,
                    cellWidth: _cellWidth,
                    color: colors.brand,
                  ),
                  child: Row(
                    children: <Widget>[
                      for (var i = 0; i < widget.destinations.length; i++)
                        Expanded(child: _buildTab(context, i)),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );

    final Widget scaled = Transform.scale(
      scale: barScale,
      origin: _scalePivot,
      child: barBody,
    );

    final Widget framed = widget.floating
        ? Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: TpBottomNavBar.maxWidth,
              ),
              child: scaled,
            ),
          )
        : scaled;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.floating ? TpBottomNavBar.margin : 0,
        0,
        widget.floating ? TpBottomNavBar.margin : 0,
        bottomInset + (widget.floating ? TpBottomNavBar.margin : 0),
      ),
      child: SizedBox(height: TpBottomNavBar.barHeight, child: framed),
    );
  }

  Widget _buildTab(BuildContext context, int index) {
    final TpColors colors = context.tpColors;
    final TpNavDestination destination = widget.destinations[index];
    final int effectiveSelected =
        _capsuleDetached && _dragIndex != null ? _dragIndex! : widget.selectedIndex;
    final double t = _selectedT[index].setBool(
      index == effectiveSelected,
      force: !_animationsEnabled,
    );
    final Color tint = Color.lerp(colors.textPrimary, colors.brandInk, t)!;
    final IconData activeIcon = destination.activeIcon ?? destination.icon;
    final bool sameIcon = destination.icon == activeIcon;

    Widget icon = sameIcon
        ? Icon(destination.icon, size: 22, color: tint)
        : Stack(
            alignment: Alignment.center,
            children: <Widget>[
              if (t < 1)
                Icon(
                  destination.icon,
                  size: 22,
                  color: tint.withValues(alpha: tint.a * (1 - t)),
                ),
              if (t > 0)
                Icon(
                  activeIcon,
                  size: 22,
                  color: tint.withValues(alpha: tint.a * t),
                ),
            ],
          );

    if (destination.badgeCount != null && destination.badgeCount! > 0) {
      icon = TpCountBadge(count: destination.badgeCount!, child: icon);
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onSelected(index),
        child: Semantics(
          selected: index == widget.selectedIndex,
          button: true,
          label: destination.label,
          child: CustomPaint(
            painter: _TpTabSelectorPainter(
              selectedT: _capsuleDetached ? 0 : t,
              color: colors.brand,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                icon,
                const SizedBox(height: 2),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: ExcludeSemantics(
                    child: destination.shortLabel != null
                        ? AdaptiveDestinationLabel(
                            label: destination.label,
                            shortLabel: destination.shortLabel,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: t > 0.5
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: tint,
                              height: 1.1,
                              fontFamilyFallback:
                                  TpTypography.fontFamilyFallback,
                            ),
                          )
                        : Text(
                            destination.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: t > 0.5
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: tint,
                              height: 1.1,
                              fontFamilyFallback:
                                  TpTypography.fontFamilyFallback,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TpTabSelectorPainter extends CustomPainter {
  const _TpTabSelectorPainter({required this.selectedT, required this.color});

  final double selectedT;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (selectedT <= 0) return;
    final double alpha = Curves.decelerate.transform(selectedT);
    final double scale = 0.6 + 0.4 * selectedT;
    final Rect rect = Offset.zero & size;
    final double radius = math.min(size.width, size.height) / 2;

    canvas
      ..save()
      ..translate(rect.center.dx, rect.center.dy)
      ..scale(scale)
      ..translate(-rect.center.dx, -rect.center.dy)
      ..drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(radius)),
        Paint()..color = color.withValues(alpha: 0.09 * alpha),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(covariant _TpTabSelectorPainter old) =>
      old.selectedT != selectedT || old.color != color;
}

class _TpFreeCapsulePainter extends CustomPainter {
  const _TpFreeCapsulePainter({
    required this.visible,
    required this.centerX,
    required this.cellWidth,
    required this.color,
  });

  final bool visible;
  final double centerX;
  final double cellWidth;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (!visible || cellWidth <= 0) return;
    final Rect rect = Rect.fromCenter(
      center: Offset(centerX, size.height / 2),
      width: cellWidth,
      height: size.height,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(size.height / 2)),
      Paint()..color = color.withValues(alpha: 0.09),
    );
  }

  @override
  bool shouldRepaint(covariant _TpFreeCapsulePainter old) =>
      old.visible != visible ||
      old.centerX != centerX ||
      old.cellWidth != cellWidth ||
      old.color != color;
}
