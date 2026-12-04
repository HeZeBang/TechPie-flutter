import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/semantics.dart';

import '../utils/haptics.dart';
import '../utils/motion.dart';
import '../utils/platform.dart';
import '../utils/tg_springs.dart';

class SwipeAction {
  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;

  const SwipeAction({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
  });
}

/// MD3-styled swipeable list tile with custom drag tracking, emphasized
/// curves on release, and a fly-off + height-collapse + fade dismiss
/// sequence. Use as a Dismissible alternative when you need finer control
/// over the motion.
///
/// - Right swipe past [threshold] (or with strong velocity) calls
///   [onStartSwipe] and springs back. The child stays mounted.
/// - Left swipe past [threshold] (or with strong velocity) awaits
///   [confirmEndSwipe] (e.g. snackbar undo). On `true`, the card flies
///   off screen, collapses its height, fades out, then [onDismissed]
///   fires — at which point the parent should remove the entry from
///   the underlying list.
class SwipeableCard extends StatefulWidget {
  const SwipeableCard({
    super.key,
    required this.child,
    this.startAction,
    this.endAction,
    this.onStartSwipe,
    this.onDismissed,
    this.enabled = true,
    this.threshold = 0.32,
    this.borderRadius = const BorderRadius.all(Radius.circular(12)),
    this.bottomMargin = 12,
  });

  final Widget child;
  final SwipeAction? startAction;
  final SwipeAction? endAction;

  final VoidCallback? onStartSwipe;
  // Fired once the card has finished its fly-off + collapse on a
  // left-swipe past [threshold]. Caller should remove the underlying
  // entry (and may show an undo affordance separately).
  final VoidCallback? onDismissed;

  final bool enabled;
  final double threshold;
  final BorderRadius borderRadius;
  final double bottomMargin;

  @override
  State<SwipeableCard> createState() => _SwipeableCardState();
}

class _SwipeableCardState extends State<SwipeableCard>
    with TickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  static const _emphasizedAccelerate = Cubic(0.3, 0, 0.8, 0.15);

  AnimationController? _movement;
  AnimationController? _collapse;
  AnimationController? _revealBounce;
  final _contentKey = GlobalKey();
  bool _collapsedWithoutAnimation = false;

  AnimationController get _move =>
      _movement ??= AnimationController.unbounded(vsync: this)..addListener(_onMove);

  double _width = 1;
  bool _crossedThreshold = false;
  bool _dismissing = false;

  // The user's swipe is committed before a lazy parent might recycle this row.
  @override
  bool get wantKeepAlive => _dismissing;

  @override
  void dispose() {
    _movement?.dispose();
    _revealBounce?.dispose();
    _collapse?.dispose();
    super.dispose();
  }

  void _onMove() {
    if (mounted) setState(() {});
  }

  // Drag handlers ----------------------------------------------------

  void _onStart(DragStartDetails _) {
    if (_dismissing) return;
    _movement?.stop();
    _crossedThreshold = false;
  }

  void _onUpdate(DragUpdateDetails details) {
    if (!widget.enabled || _dismissing) return;
    final dx = details.primaryDelta ?? 0;
    final next = _move.value + dx / _width;
    // Preserve direct tracking until the card reaches the resistance region.
    final absNext = next.abs();
    final damped =
        absNext <= 0.85 ? next : next.sign * (0.85 + TgMotion.rubberBand(absNext - 0.85));
    _move.value = damped;

    final hasAction =
        (damped > 0 && widget.startAction != null) || (damped < 0 && widget.endAction != null);
    final crossed = hasAction && damped.abs() >= widget.threshold;
    if (crossed != _crossedThreshold) {
      _crossedThreshold = crossed;
      if (crossed) {
        unawaited(AppHaptics.play(AppHaptics.selection));
        if (!_reduceMotion) {
          final pulse = _revealBounce ??= AnimationController.unbounded(vsync: this, value: 1)
            ..addListener(_onMove);
          pulse.value = 1.18;
          unawaited(
            pulse.animateWith(
              SpringSimulation(TgMotion.tactileSpring, 1.18, 1.0, 0),
            ),
          );
        }
      }
    }
  }

  Future<void> _onEnd(DragEndDetails details) async {
    if (_dismissing) return;
    final value = _move.value;
    final velocity = (details.primaryVelocity ?? 0) / _width;
    final magnitude = value.abs();
    final fast = velocity.abs() > 1.6 && magnitude > widget.threshold * 0.4;
    final shouldCommit = magnitude >= widget.threshold || fast;
    _crossedThreshold = false;

    if (!shouldCommit) {
      await _springBack(velocity: velocity);
      return;
    }
    if (value > 0) {
      // Right swipe: tactile confirm + velocity-coupled spring-back.
      unawaited(AppHaptics.play(AppHaptics.success));
      widget.onStartSwipe?.call();
      await _springBack(velocity: velocity * 0.25);
      return;
    }
    // Left swipe: animate out immediately. Caller may provide undo via
    // a SnackBar after [onDismissed] fires (commonly by un-doing the
    // underlying state mutation).
    if (widget.onDismissed == null) {
      await _springBack(velocity: velocity);
      return;
    }
    unawaited(AppHaptics.play(AppHaptics.lightImpact));
    await _dismissToEnd();
  }

  Future<void> _dismissToEnd() async {
    final onDismissed = widget.onDismissed;
    if (_dismissing || onDismissed == null) return;
    _dismissing = true;
    updateKeepAlive();
    try {
      await _flyOff(-1);
      if (!mounted) return;
      await _collapseDown();
      if (mounted) onDismissed();
    } finally {
      if (mounted) {
        _dismissing = false;
        updateKeepAlive();
      }
    }
  }

  Future<void> _springBack({double velocity = 0}) async {
    final movement = _move;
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
      duration: Duration(milliseconds: isIos() ? 200 : 220),
      curve: isIos() ? Curves.easeIn : _emphasizedAccelerate,
    );
  }

  Future<void> _collapseDown() {
    if (_reduceMotion) {
      setState(() => _collapsedWithoutAnimation = true);
      return Future<void>.value();
    }
    final collapse = _collapse ??= AnimationController(vsync: this, duration: TgMotion.medium)
      ..addListener(_onMove);
    return collapse.forward();
  }

  bool get _reduceMotion => MediaQuery.maybeOf(context)?.disableAnimations ?? false;

  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        _width =
            constraints.maxWidth.isFinite && constraints.maxWidth > 0 ? constraints.maxWidth : 1;
        final value = (_movement?.value ?? 0).clamp(-1.15, 1.15);
        final action = value > 0 ? widget.startAction : widget.endAction;
        final progress = value.abs().clamp(0.0, 1.0);
        final content = KeyedSubtree(key: _contentKey, child: widget.child);
        final positioned = value == 0
            ? content
            : Stack(
                children: [
                  if (action != null)
                    Positioned.fill(
                      child: _SwipeReveal(
                        action: action,
                        progress: progress,
                        iconPulse: _revealBounce?.value ?? 1,
                        alignToEnd: value < 0,
                        borderRadius: widget.borderRadius,
                      ),
                    ),
                  Transform.translate(
                    offset: Offset(value * _width * 0.92, 0),
                    child: Transform.scale(
                      scale: isIos() ? 1 : 1 - progress * 0.04,
                      child: content,
                    ),
                  ),
                ],
              );
        final collapseProgress = _collapsedWithoutAnimation ? 1.0 : (_collapse?.value ?? 0);
        final visible = 1 - TgMotion.easeOutQuint.transform(collapseProgress);
        return Semantics(
          customSemanticsActions: _semanticActions,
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
                ? Padding(
                    padding: EdgeInsets.only(bottom: widget.bottomMargin),
                    child: positioned,
                  )
                : ClipRect(
                    child: Align(
                      heightFactor: visible,
                      alignment: Alignment.topCenter,
                      child: Opacity(
                        opacity: visible,
                        child: Padding(
                          padding: EdgeInsets.only(bottom: widget.bottomMargin),
                          child: positioned,
                        ),
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }

  Map<CustomSemanticsAction, VoidCallback>? get _semanticActions {
    if (!widget.enabled) return null;
    final actions = <CustomSemanticsAction, VoidCallback>{};
    if (widget.startAction != null && widget.onStartSwipe != null) {
      actions[CustomSemanticsAction(label: widget.startAction!.label)] = widget.onStartSwipe!;
    }
    if (widget.endAction != null && widget.onDismissed != null) {
      actions[CustomSemanticsAction(label: widget.endAction!.label)] =
          () => unawaited(_dismissToEnd());
    }
    return actions.isEmpty ? null : actions;
  }
}

/// Animated entry wrapper that runs a height-expand + fade-in + slight
/// translate-in when first mounted. Pair with [SwipeableCard]'s exit
/// collapse so add/remove transitions are symmetric.
///
/// Uses MD3 emphasized-decelerate easing for the appearance, matching
/// the spec for "entering elements".
///
/// The card keeps itself alive inside a lazy list. A [ListView] disposes
/// children that scroll out of its cache extent and mounts them again on the
/// way back; without this the re-mounted card would replay the animation
/// from zero height, and a card growing above the viewport pushes everything
/// below it down — the list visibly jumps (most noticeably during the bounce
/// back from the bottom edge). An entry animation belongs to the item's first
/// appearance, not to every re-mount.
class CardEnterAnimation extends StatefulWidget {
  const CardEnterAnimation({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 320),
  });

  final Widget child;
  final Duration duration;

  @override
  State<CardEnterAnimation> createState() => _CardEnterAnimationState();
}

class _CardEnterAnimationState extends State<CardEnterAnimation>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  static const _emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1);

  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  bool _started = false;
  bool _didAnimate = false;
  bool _finished = false;
  final _contentKey = GlobalKey();

  @override
  bool get wantKeepAlive => true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _finished = true;
    } else {
      _didAnimate = true;
      unawaited(_ctrl.forward().whenComplete(() {
        if (mounted) setState(() => _finished = true);
      }),);
    }
  }

  @override
  void dispose() {
    if (_started && _didAnimate) _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final content = KeyedSubtree(key: _contentKey, child: widget.child);
    if (reduceMotion || _finished) return content;

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        final t = _emphasizedDecelerate.transform(_ctrl.value);
        return ClipRect(
          child: Align(
            heightFactor: t.clamp(0.0, 1.0),
            alignment: Alignment.topCenter,
            child: Opacity(
              opacity: t.clamp(0.0, 1.0),
              child: Transform.translate(
                offset: Offset(0, (1 - t) * -8),
                child: child,
              ),
            ),
          ),
        );
      },
      child: content,
    );
  }
}

class _SwipeReveal extends StatelessWidget {
  const _SwipeReveal({
    required this.action,
    required this.progress,
    required this.iconPulse,
    required this.alignToEnd,
    required this.borderRadius,
  });

  final SwipeAction action;
  final double progress;
  final double iconPulse;
  final bool alignToEnd;
  final BorderRadius borderRadius;

  static const _emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1);

  @override
  Widget build(BuildContext context) {
    final eased = _emphasizedDecelerate.transform(progress.clamp(0.0, 1.0));
    final opacity = (eased * 1.2).clamp(0.0, 1.0);
    final iconScale = (0.7 + eased * 0.4) * iconPulse;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: action.background,
        borderRadius: borderRadius,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Align(
          alignment: alignToEnd ? Alignment.centerRight : Alignment.centerLeft,
          child: Opacity(
            opacity: opacity,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Transform.scale(
                  scale: iconScale,
                  child: Icon(action.icon, color: action.foreground),
                ),
                const SizedBox(width: 8),
                Text(
                  action.label,
                  style: TextStyle(
                    color: action.foreground,
                    fontWeight: FontWeight.w600,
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
