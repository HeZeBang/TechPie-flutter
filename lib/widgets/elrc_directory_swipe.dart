import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../theme/theme.dart';
import 'design_system/design_system.dart';

/// A leading action, never a dismissal. The content remains at its natural
/// width throughout the drag so long synopses do not reflow under the finger.
class ElrcLessonSwipe extends StatefulWidget {
  const ElrcLessonSwipe({
    super.key,
    required this.favorite,
    required this.onToggle,
    required this.onOpen,
    required this.child,
  });

  final bool favorite;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  final Widget child;

  @override
  State<ElrcLessonSwipe> createState() => _ElrcLessonSwipeState();
}

class _ElrcLessonSwipeState extends State<ElrcLessonSwipe> with SingleTickerProviderStateMixin {
  static const _reveal = 88.0;
  late final _offset = AnimationController.unbounded(vsync: this);
  bool _armed = false;
  bool _buzzed = false;
  bool _cancelled = false;
  double _origin = 0;

  String get _label => widget.favorite ? '取消收藏' : '收藏课次';

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  void _settle([double target = 0]) {
    _armed = false;
    if (MediaQuery.disableAnimationsOf(context)) {
      _offset.value = target;
    } else {
      unawaited(
        _offset.animateTo(target, duration: TpTokens.durationNormal, curve: Curves.easeOutCubic),
      );
    }
  }

  void _toggle() {
    _settle();
    widget.onToggle();
  }

  Future<void> _showMenu(Offset globalPosition) async {
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final point = overlay.globalToLocal(globalPosition);
    final favorite = widget.favorite;
    final selected = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromRect(point & Size.zero, Offset.zero & overlay.size),
      items: [
        PopupMenuItem(
          value: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(TpIcons.star, size: TpTokens.iconS),
              const SizedBox(width: TpTokens.space2),
              Text(_label),
            ],
          ),
        ),
      ],
    );
    if (mounted && selected == true && favorite == widget.favorite) _toggle();
  }

  void _update(DragUpdateDetails event, double width) {
    final distance = (event.globalPosition.dx - _origin).clamp(0.0, width * .72);
    _armed = distance >= width * .48;
    if (_armed && !_buzzed) {
      _buzzed = true;
      unawaited(HapticFeedback.lightImpact());
    }
    _offset.value = distance;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return LayoutBuilder(
      builder: (context, box) {
        // Keep the open resting position below the full-swipe trigger even
        // in a 240dp player sidebar.
        final reveal = math.min(_reveal, box.maxWidth * .40);
        return TapRegion(
          onTapOutside: (_) {
            if (_offset.value > 0) _settle();
          },
          child: Semantics(
            container: true,
            hint: '向右滑动可$_label',
            customSemanticsActions: {CustomSemanticsAction(label: _label): _toggle},
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onSecondaryTapUp: (event) => unawaited(_showMenu(event.globalPosition)),
              onHorizontalDragStart: (event) {
                _offset.stop();
                _origin = event.globalPosition.dx - math.min(reveal, _offset.value);
                _armed = _buzzed = _cancelled = false;
              },
              onHorizontalDragUpdate: (event) => _update(event, box.maxWidth),
              onHorizontalDragCancel: _settle,
              onHorizontalDragEnd: (_) {
                if (_cancelled) {
                  _settle();
                } else if (_armed) {
                  _toggle();
                } else {
                  _settle(_offset.value > 40 ? reveal : 0);
                }
              },
              // Once the horizontal gesture wins, a system pointer cancel can
              // still arrive as drag end. Only an actual release may commit.
              child: Listener(
                onPointerCancel: (_) => _cancelled = true,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(TpTokens.radiusS),
                  child: AnimatedBuilder(
                    animation: _offset,
                    child: Material(
                      color: colors.surface,
                      child: TpTapSurface(
                        onTap: () => _offset.value > 0 ? _settle() : widget.onOpen(),
                        child: widget.child,
                      ),
                    ),
                    builder: (context, child) {
                      final label = _armed ? (widget.favorite ? '松手取消' : '松手收藏') : _label;
                      return Stack(
                        children: [
                          if (_offset.value > 0)
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              width: math.max(reveal, _offset.value),
                              child: Semantics(
                                button: true,
                                label: label,
                                liveRegion: _armed,
                                excludeSemantics: true,
                                onTap: _toggle,
                                child: Material(
                                  color: colors.brand,
                                  child: TpTapSurface(
                                    onTap: _toggle,
                                    child: Padding(
                                      padding: const EdgeInsets.all(TpTokens.space1),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              TpIcons.star,
                                              size: TpTokens.iconM,
                                              color: colors.onBrand,
                                            ),
                                            const SizedBox(height: 2),
                                            Text(label, style: TpTypography.badge(colors.onBrand)),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          Transform.translate(offset: Offset(_offset.value, 0), child: child),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
