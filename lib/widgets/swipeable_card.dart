import 'dart:async';

import 'package:flutter/material.dart';

import '../components/tp_dismissible.dart';
import '../theme/tp_colors.dart';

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

/// Thin adapter delegating directly to PieUI [TpDismissible] with two-stage
/// light-to-saturated reveal feedback and default opaque surface backing.
class SwipeableCard extends StatelessWidget {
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
  final VoidCallback? onDismissed;
  final bool enabled;
  final double threshold;
  final BorderRadius borderRadius;
  final double bottomMargin;

  static TpSwipeAction? _toTpAction(SwipeAction? action, TpColors colors) {
    if (action == null) return null;
    return TpSwipeAction(
      icon: action.icon,
      label: action.label,
      background: action.background.withValues(
        alpha: colors.isDark ? 0.22 : 0.14,
      ),
      foreground: action.background,
      activeBackground: action.background,
      activeForeground: action.foreground,
    );
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final Widget dismissible = TpDismissible(
      itemKey: key ?? Object.hash(startAction?.label, endAction?.label, child.key),
      startAction: _toTpAction(startAction, colors),
      onStartSwipe: onStartSwipe,
      endAction: _toTpAction(endAction, colors),
      onDismissed: onDismissed,
      surfaceColor: colors.surface,
      threshold: threshold,
      borderRadius: borderRadius,
      enabled: enabled,
      child: child,
    );
    if (bottomMargin <= 0) return dismissible;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomMargin),
      child: dismissible,
    );
  }
}

/// Animated entry wrapper that runs a height-expand + fade-in + slight
/// translate-in when first mounted. Pair with [SwipeableCard]'s exit
/// collapse so add/remove transitions are symmetric.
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
