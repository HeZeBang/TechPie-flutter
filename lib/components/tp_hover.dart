import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../utils/motion.dart';

/// Shared pointer-hover affordance for interactive atoms.
///
/// Wraps [child] in a [MouseRegion] with a click cursor and fades a subtle tint
/// over it (150 ms `easeOutQuint`), so every tappable control advertises itself
/// on desktop before it is clicked. No-ops when [enabled] is false.
class TpHover extends StatefulWidget {
  const TpHover({
    super.key,
    required this.child,
    this.enabled = true,
    this.color,
    this.alpha = 0.06,
    this.borderRadius,
    this.cursor = SystemMouseCursors.click,
    this.overlayBehind = false,
  });

  final Widget child;
  final bool enabled;

  /// Tint color; defaults to the theme's primary text color.
  final Color? color;

  /// Peak tint opacity while hovered.
  final double alpha;

  final BorderRadius? borderRadius;
  final MouseCursor cursor;

  /// Paints the tint under the child, so an opaque control keeps its own color
  /// and the feedback reads as a halo around it.
  final bool overlayBehind;

  /// Key of the hover tint layer; attached only while it is visible.
  static const Key hoverKey = ValueKey<String>('tp-hover');

  @override
  State<TpHover> createState() => _TpHoverState();
}

class _TpHoverState extends State<TpHover>
    with SingleTickerProviderStateMixin {
  late final AnimationController _tint = AnimationController(
    vsync: this,
    duration: TgMotion.fast,
  );

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void dispose() {
    _tint.dispose();
    super.dispose();
  }

  void _setHovered(bool hovered) {
    if (!mounted || !widget.enabled) return;
    if (_reduceMotion) {
      _tint.value = hovered ? 1 : 0;
      return;
    }
    unawaited(_tint.animateTo(hovered ? 1 : 0, curve: TgMotion.easeOutQuint));
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;

    return MouseRegion(
      cursor: widget.enabled ? widget.cursor : MouseCursor.defer,
      onEnter: (_) => _setHovered(true),
      onExit: (_) => _setHovered(false),
      child: AnimatedBuilder(
        animation: _tint,
        builder: (context, child) {
          if (_tint.value <= 0) return child!;
          final Widget tint = Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                key: TpHover.hoverKey,
                color: (widget.color ?? colors.textPrimary).withValues(
                  alpha: widget.alpha * _tint.value,
                ),
              ),
            ),
          );
          final Widget layered = Stack(
            children: <Widget>[
              if (widget.overlayBehind) tint,
              child!,
              if (!widget.overlayBehind) tint,
            ],
          );
          final BorderRadius? radius = widget.borderRadius;
          return radius == null
              ? layered
              : ClipRRect(borderRadius: radius, child: layered);
        },
        child: widget.child,
      ),
    );
  }
}
