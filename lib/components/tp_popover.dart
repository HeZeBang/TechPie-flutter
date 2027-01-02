import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../theme/tp_tokens.dart';
import '../utils/motion.dart';
import 'tp_glass_surface.dart';

/// Shows an anchored Telegram 12.4+ Liquid Glass popover for arbitrary content
/// (filters, pickers, compact inspectors, color swatches, etc.).
///
/// Auto-flips above [anchor] when there is insufficient room below, clamps to
/// screen bounds, animates with [TgMotion.snappySpring] and dismisses on
/// outside tap or Escape.
Future<T?> showTpPopover<T>({
  required BuildContext context,
  required Rect anchor,
  required Widget Function(BuildContext context, void Function([T? result]) close)
      builder,
  double minWidth = 220,
  double maxWidth = 340,
  double maxHeight = 420,
  EdgeInsetsGeometry padding = const EdgeInsets.all(TpTokens.space3),
  String barrierLabel = '关闭浮层',
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: barrierLabel,
    barrierColor: Colors.transparent,
    transitionDuration: TgMotion.fast,
    pageBuilder: (dialogContext, animation, secondaryAnimation) => _TpPopoverHost<T>(
      anchor: anchor,
      minWidth: minWidth,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      padding: padding,
      builder: builder,
    ),
    transitionBuilder: (context, animation, secondaryAnimation, child) => child,
  );
}

/// Convenience trigger button that opens a [showTpPopover] anchored to itself.
class TpPopoverButton<T> extends StatelessWidget {
  const TpPopoverButton({
    super.key,
    required this.anchorBuilder,
    required this.popoverBuilder,
    this.minWidth = 220,
    this.maxWidth = 340,
    this.maxHeight = 420,
    this.padding = const EdgeInsets.all(TpTokens.space3),
    this.onResult,
  });

  final Widget Function(BuildContext context, VoidCallback open) anchorBuilder;
  final Widget Function(BuildContext context, void Function([T? result]) close)
      popoverBuilder;
  final double minWidth;
  final double maxWidth;
  final double maxHeight;
  final EdgeInsetsGeometry padding;
  final ValueChanged<T?>? onResult;

  /// Key of the open popover container, for tests.
  static const Key popoverKey = ValueKey<String>('tp-popover');

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (BuildContext anchorContext) => anchorBuilder(
        anchorContext,
        () => unawaited(_open(anchorContext)),
      ),
    );
  }

  Future<void> _open(BuildContext anchorContext) async {
    final RenderObject? box = anchorContext.findRenderObject();
    final Rect anchor = box is RenderBox
        ? box.localToGlobal(Offset.zero) & box.size
        : Rect.zero;
    final T? result = await showTpPopover<T>(
      context: anchorContext,
      anchor: anchor,
      minWidth: minWidth,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      padding: padding,
      builder: popoverBuilder,
    );
    onResult?.call(result);
  }
}

class _TpPopoverHost<T> extends StatefulWidget {
  const _TpPopoverHost({
    required this.anchor,
    required this.minWidth,
    required this.maxWidth,
    required this.maxHeight,
    required this.padding,
    required this.builder,
  });

  final Rect anchor;
  final double minWidth;
  final double maxWidth;
  final double maxHeight;
  final EdgeInsetsGeometry padding;
  final Widget Function(BuildContext context, void Function([T? result]) close)
      builder;

  @override
  State<_TpPopoverHost<T>> createState() => _TpPopoverHostState<T>();
}

class _TpPopoverHostState<T> extends State<_TpPopoverHost<T>>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spring = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );
  bool _started = false;
  bool _closing = false;

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (_reduceMotion) {
      _spring.value = 1;
    } else {
      unawaited(
        _spring.animateWith(
          SpringSimulation(TgMotion.snappySpring, 0, 1, 0),
        ),
      );
    }
  }

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }

  void _close([T? result]) {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final Animation<double>? routeAnimation = ModalRoute.of(context)?.animation;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _close,
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final Size screen = constraints.biggest;
            final double width = math.min(
              widget.maxWidth,
              math.max(widget.minWidth, screen.width - 24),
            );
            final double clampedWidth = math.min(
              width,
              math.max(0, screen.width - 16),
            );
            final double spaceBelow = screen.height - widget.anchor.bottom - 12;
            final double spaceAbove = widget.anchor.top - 12;
            final bool openUp = spaceBelow < 180 && spaceAbove > spaceBelow;
            final double availableHeight = math.max(
              80,
              math.min(widget.maxHeight, openUp ? spaceAbove : spaceBelow),
            );
            final double left = (widget.anchor.left).clamp(
              8.0,
              math.max(8.0, screen.width - clampedWidth - 8.0),
            );

            final Widget surface = ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: math.min(widget.minWidth, clampedWidth),
                maxWidth: clampedWidth,
                maxHeight: availableHeight,
              ),
              child: TpGlassSurface(
                key: TpPopoverButton.popoverKey,
                borderRadius: BorderRadius.circular(TpTokens.radiusM),
                padding: widget.padding,
                child: Material(
                  type: MaterialType.transparency,
                  child: SingleChildScrollView(
                    child: widget.builder(context, _close),
                  ),
                ),
              ),
            );

            final Alignment origin = openUp
                ? Alignment.bottomCenter
                : Alignment.topCenter;

            final Widget animated = AnimatedBuilder(
              animation: Listenable.merge(<Listenable>[
                _spring,
                if (routeAnimation != null) routeAnimation,
              ]),
              builder: (BuildContext context, Widget? child) {
                final bool reversing =
                    routeAnimation?.status == AnimationStatus.reverse;
                final double t = reversing
                    ? (routeAnimation?.value ?? 1)
                    : _spring.value;
                final double opacity = t.clamp(0.0, 1.0);
                final double scale = 0.92 + 0.08 * t;
                final double dy = (1 - t) * (openUp ? 6 : -6);
                return Opacity(
                  opacity: opacity,
                  child: Transform.translate(
                    offset: Offset(0, dy),
                    child: Transform.scale(
                      scale: scale,
                      alignment: origin,
                      child: child,
                    ),
                  ),
                );
              },
              child: surface,
            );

            return Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                Positioned(
                  left: left,
                  top: openUp ? null : widget.anchor.bottom + 6,
                  bottom: openUp
                      ? math.max(8.0, screen.height - widget.anchor.top + 6)
                      : null,
                  child: animated,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
