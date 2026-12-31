import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/semantics.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/haptics.dart';
import '../utils/motion.dart';
import '../utils/tg_springs.dart';

/// Action descriptor revealed behind a [TpDismissible] row.
///
/// Supports Telegram's two-stage swipe reveal:
/// - **Inactive stage** (drag below threshold): soft light tint ([background])
///   with colored [foreground] icon and label.
/// - **Armed stage** (drag past threshold): deep saturated [activeBackground]
///   with high-contrast [activeForeground] (defaults to white), accompanied by
///   haptic selection feedback and an icon pulse.
@immutable
class TpSwipeAction {
  const TpSwipeAction({
    required this.icon,
    required this.label,
    this.background,
    this.foreground,
    this.activeBackground,
    this.activeForeground,
  });

  final IconData icon;
  final String label;

  /// Soft light tint shown before crossing the activation threshold.
  final Color? background;

  /// Icon/text color shown before crossing the activation threshold.
  final Color? foreground;

  /// Deep saturated color shown once the swipe crosses the activation threshold.
  final Color? activeBackground;

  /// High-contrast icon/text color shown once armed (defaults to `Colors.white`).
  final Color? activeForeground;
}

/// Telegram 12.4+ physics-driven swipeable row:
///
/// - Paints an opaque foreground [surfaceColor] (defaults to [TpColors.surface])
///   behind [child] so underlying swipe colors never bleed through transparent
///   rows such as [TpCell].
/// - Two-stage reveal background: soft light tint before [threshold], smoothly
///   transitioning into a deep saturated color + haptic vibration + icon bounce
///   once armed.
/// - Velocity-preserving [TgSprings.revealSnap] snap-back when cancelled or
///   when committing a start-side action.
class TpDismissible extends StatefulWidget {
  const TpDismissible({
    super.key,
    required this.itemKey,
    required this.child,
    this.onDismissed,
    this.label = '删除',
    this.confirmDismiss,
    this.startAction,
    this.onStartSwipe,
    this.endAction,
    this.surfaceColor,
    this.threshold = 0.32,
    this.borderRadius,
    this.enabled = true,
  });

  /// Stable identity of the dismissed item (name/id), used as the row key.
  final Object itemKey;
  final Widget child;
  final VoidCallback? onDismissed;

  /// Fallback label for the default end-to-start delete action.
  final String label;

  /// Optional confirmation gate before end-to-start dismissal completes.
  final Future<bool> Function()? confirmDismiss;

  /// Optional leading-side swipe action (e.g. pin / mark done) that springs back.
  final TpSwipeAction? startAction;
  final VoidCallback? onStartSwipe;

  /// Custom trailing-side dismiss action; defaults to a destructive delete action.
  final TpSwipeAction? endAction;

  /// Opaque surface color behind [child] so the reveal layer cannot bleed
  /// through transparent rows. Defaults to [TpColors.surface].
  final Color? surfaceColor;

  final double threshold;
  final BorderRadius? borderRadius;
  final bool enabled;

  /// Key attached to the reveal background container for testing two-stage
  /// color transitions.
  static const Key revealBackgroundKey = ValueKey<String>(
    'tp-dismissible-reveal-bg',
  );

  @override
  State<TpDismissible> createState() => _TpDismissibleState();
}

class _TpDismissibleState extends State<TpDismissible>
    with TickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  AnimationController? _movement;
  AnimationController? _collapse;
  AnimationController? _revealBounce;
  bool _collapsedWithoutAnimation = false;

  AnimationController get _move =>
      _movement ??= AnimationController.unbounded(vsync: this)
        ..addListener(_onTick);

  double _width = 1;
  bool _crossedThreshold = false;
  bool _dismissing = false;

  @override
  bool get wantKeepAlive => _dismissing;

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void dispose() {
    _movement?.dispose();
    _revealBounce?.dispose();
    _collapse?.dispose();
    super.dispose();
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  void _onStart(DragStartDetails _) {
    if (_dismissing) return;
    _movement?.stop();
    _crossedThreshold = false;
  }

  void _onUpdate(DragUpdateDetails details) {
    if (!widget.enabled || _dismissing) return;
    final double dx = details.primaryDelta ?? 0;
    double next = _move.value + dx / _width;
    if (next > 0 && widget.startAction == null) {
      next = 0;
    }
    if (next < 0 && widget.onDismissed == null) {
      next = 0;
    }
    final double absNext = next.abs();
    final double damped = absNext <= 0.85
        ? next
        : next.sign * (0.85 + TgMotion.rubberBand(absNext - 0.85));
    _move.value = damped;

    final bool hasAction =
        (damped > 0 && widget.startAction != null) ||
        (damped < 0 && widget.onDismissed != null);
    final bool crossed = hasAction && damped.abs() >= widget.threshold;
    if (crossed != _crossedThreshold) {
      _crossedThreshold = crossed;
      unawaited(AppHaptics.play(AppHaptics.selection));
      if (crossed && !_reduceMotion) {
        final AnimationController pulse = _revealBounce ??=
            AnimationController.unbounded(vsync: this, value: 1)
              ..addListener(_onTick);
        pulse.value = 1.18;
        unawaited(
          pulse.animateWith(
            SpringSimulation(TgMotion.tactileSpring, 1.18, 1.0, 0),
          ),
        );
      }
    }
  }

  Future<void> _onEnd(DragEndDetails details) async {
    if (_dismissing) return;
    final double value = _move.value;
    final double velocity = (details.primaryVelocity ?? 0) / _width;
    final double magnitude = value.abs();
    final bool fast = velocity.abs() > 1.6 && magnitude > widget.threshold * 0.4;
    final bool shouldCommit = magnitude >= widget.threshold || fast;
    _crossedThreshold = false;

    if (!shouldCommit) {
      await _springBack(velocity: velocity);
      return;
    }
    if (value > 0 && widget.startAction != null) {
      unawaited(AppHaptics.play(AppHaptics.success));
      widget.onStartSwipe?.call();
      await _springBack(velocity: velocity * 0.25);
      return;
    }
    if (value < 0 && widget.onDismissed != null) {
      if (widget.confirmDismiss != null) {
        final bool confirmed = await widget.confirmDismiss!();
        if (!mounted) return;
        if (!confirmed) {
          await _springBack();
          return;
        }
      }
      unawaited(AppHaptics.play(AppHaptics.lightImpact));
      await _dismissToEnd();
    }
  }

  Future<void> _dismissToEnd() async {
    if (_dismissing) return;
    _dismissing = true;
    updateKeepAlive();
    try {
      await _flyOff(-1);
      if (!mounted) return;
      await _collapseDown();
      if (mounted) widget.onDismissed?.call();
    } finally {
      _dismissing = false;
      if (mounted) updateKeepAlive();
    }
  }

  Future<void> _springBack({double velocity = 0}) async {
    final AnimationController movement = _move;
    if (_reduceMotion) {
      movement.value = 0;
      return;
    }
    try {
      await movement
          .animateWith(
            SpringSimulation(
              TgSprings.revealSnap,
              movement.value,
              0,
              velocity.clamp(-4.0, 4.0),
            ),
          )
          .orCancel;
    } on TickerCanceled {
      return;
    }
    movement.value = 0;
  }

  Future<void> _flyOff(int sign) {
    if (_reduceMotion) {
      _move.value = sign * 1.25;
      return Future<void>.value();
    }
    return _move.animateTo(
      sign * 1.25,
      duration: TgMotion.short,
      curve: Curves.easeIn,
    );
  }

  Future<void> _collapseDown() {
    if (_reduceMotion) {
      setState(() => _collapsedWithoutAnimation = true);
      return Future<void>.value();
    }
    final AnimationController collapse = _collapse ??= AnimationController(
      vsync: this,
      duration: TgMotion.medium,
    )..addListener(_onTick);
    return collapse.forward();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final TpColors colors = context.tpColors;
    final TpSwipeAction resolvedEnd =
        widget.endAction ??
        TpSwipeAction(
          icon: TpIcons.delete,
          label: widget.label,
          background: colors.dangerRed.withValues(
            alpha: colors.isDark ? 0.18 : 0.12,
          ),
          foreground: colors.dangerRed,
          activeBackground: colors.dangerRed,
          activeForeground: Colors.white,
        );

    final Widget foreground = DecoratedBox(
      decoration: BoxDecoration(
        color: widget.surfaceColor ?? colors.surface,
        borderRadius: widget.borderRadius,
      ),
      child: widget.child,
    );

    return KeyedSubtree(
      key: ValueKey<Object>(widget.itemKey),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          _width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
              ? constraints.maxWidth
              : 1;
          final double value = (_movement?.value ?? 0).clamp(-1.15, 1.15);
          final TpSwipeAction? action =
              value > 0 ? widget.startAction : (value < 0 ? resolvedEnd : null);
          final double progress = value.abs().clamp(0.0, 1.0);
          final bool armed = progress >= widget.threshold || _dismissing;

          final Widget positioned = value == 0
              ? foreground
              : ClipRRect(
                  borderRadius: widget.borderRadius ?? BorderRadius.zero,
                  child: Stack(
                    children: <Widget>[
                      if (action != null)
                        Positioned.fill(
                          child: _TpSwipeReveal(
                            action: action,
                            progress: progress,
                            armed: armed,
                            iconPulse: _revealBounce?.value ?? 1,
                            alignToEnd: value < 0,
                            borderRadius: widget.borderRadius,
                          ),
                        ),
                      Transform.translate(
                        offset: Offset(value * _width * 0.92, 0),
                        child: foreground,
                      ),
                    ],
                  ),
                );

          final double collapseProgress = _collapsedWithoutAnimation
              ? 1.0
              : (_collapse?.value ?? 0);
          final double visible =
              1 - TgMotion.easeOutQuint.transform(collapseProgress);

          final Map<CustomSemanticsAction, VoidCallback> actions =
              <CustomSemanticsAction, VoidCallback>{
                if (widget.enabled &&
                    widget.startAction != null &&
                    widget.onStartSwipe != null)
                  CustomSemanticsAction(label: widget.startAction!.label):
                      widget.onStartSwipe!,
                if (widget.enabled)
                  CustomSemanticsAction(label: resolvedEnd.label): () =>
                      unawaited(_dismissToEnd()),
              };

          return Semantics(
            customSemanticsActions: actions.isEmpty ? null : actions,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: widget.enabled ? _onStart : null,
              onHorizontalDragUpdate: widget.enabled ? _onUpdate : null,
              onHorizontalDragEnd: widget.enabled ? _onEnd : null,
              onHorizontalDragCancel: widget.enabled
                  ? () {
                      if (!_dismissing && _movement != null) {
                        unawaited(_springBack());
                      }
                    }
                  : null,
              child: collapseProgress == 0
                  ? positioned
                  : ClipRect(
                      child: Align(
                        heightFactor: visible,
                        alignment: Alignment.topCenter,
                        child: Opacity(opacity: visible, child: positioned),
                      ),
                    ),
            ),
          );
        },
      ),
    );
  }
}

class _TpSwipeReveal extends StatelessWidget {
  const _TpSwipeReveal({
    required this.action,
    required this.progress,
    required this.armed,
    required this.iconPulse,
    required this.alignToEnd,
    required this.borderRadius,
  });

  final TpSwipeAction action;
  final double progress;
  final bool armed;
  final double iconPulse;
  final bool alignToEnd;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final Duration stageDuration = appAnimationDuration(context, TgMotion.fast);
    final double eased = TgMotion.easeOutQuint.transform(progress);
    final double opacity = (eased * 1.4).clamp(0.0, 1.0);
    final double iconScale = (0.80 + eased * 0.20) * iconPulse;

    final Color accent = action.foreground ?? colors.dangerRed;
    final Color softBg = action.background ??
        accent.withValues(alpha: colors.isDark ? 0.18 : 0.12);
    final Color deepBg = action.activeBackground ?? accent;
    final Color activeFg = action.activeForeground ?? Colors.white;

    final Color bg = armed ? deepBg : softBg;
    final Color fg = armed ? activeFg : accent;

    return AnimatedContainer(
      key: TpDismissible.revealBackgroundKey,
      duration: stageDuration,
      curve: TgMotion.easeOutQuint,
      decoration: BoxDecoration(color: bg, borderRadius: borderRadius),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: TpTokens.space5),
        child: Align(
          alignment: alignToEnd ? Alignment.centerRight : Alignment.centerLeft,
          child: Opacity(
            opacity: opacity,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Transform.scale(
                  scale: iconScale,
                  child: Icon(action.icon, size: TpTokens.iconM, color: fg),
                ),
                const SizedBox(width: TpTokens.space2),
                Text(
                  action.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: fg,
                    fontFamilyFallback: TpTypography.fontFamilyFallback,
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
