import 'package:flutter/cupertino.dart';

import '../utils/platform.dart';
import 'adaptive_page_navigation.dart';

PageRoute<T> elrcPlayerRoute<T>({required WidgetBuilder builder}) =>
    isIos() ? _PlayerRoute<T>(builder: builder) : adaptivePageRoute<T>(builder: builder);

/// Reuse the player's PiP source bounds. No stale coordinates after layout,
/// rotation or opening the material panel.
void registerElrcVideoBounds(BuildContext context, GlobalKey key) {
  final route = ModalRoute.of(context);
  if (route is _PlayerRoute) route.video = key;
}

class _PlayerRoute<T> extends CupertinoPageRoute<T> {
  _PlayerRoute({required super.builder});

  GlobalKey? video;
  final _videoPointers = <int>{};

  @override
  bool get popGestureEnabled => _videoPointers.isEmpty && super.popGestureEnabled;

  void _down(PointerDownEvent event) {
    final box = video?.currentContext?.findRenderObject();
    if (box is RenderBox &&
        box.attached &&
        box.hasSize &&
        box.size.contains(box.globalToLocal(event.position))) {
      _videoPointers.add(event.pointer);
    }
  }

  // This translucent listener is hit before Cupertino's edge detector, without
  // claiming the gesture arena. Only the pointer's starting location matters.
  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      Stack(
        fit: StackFit.passthrough,
        children: [
          super.buildTransitions(context, animation, secondaryAnimation, child),
          Positioned.fill(
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _down,
              onPointerUp: (event) => _videoPointers.remove(event.pointer),
              onPointerCancel: (event) => _videoPointers.remove(event.pointer),
            ),
          ),
        ],
      );
}
