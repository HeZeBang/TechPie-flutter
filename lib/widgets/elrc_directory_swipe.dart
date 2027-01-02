import 'package:flutter/material.dart';

import '../components/tp_dismissible.dart';
import '../components/tp_popup_menu.dart';
import '../theme/theme.dart';
import 'design_system/tp_tap_surface.dart';

/// Leading-side two-stage swipe-to-favorite + Liquid Glass context menu for an
/// ELRC lesson row, backed directly by PieUI [TpDismissible] and
/// [TpContextMenuRegion].
///
/// Never dismisses the row: crossing the swipe threshold arms the two-stage
/// reveal with [AppHaptics], triggers [onToggle] on release, and springs back
/// cleanly via [TgSprings.revealSnap].
class ElrcLessonSwipe extends StatefulWidget {
  const ElrcLessonSwipe({
    super.key,
    this.itemKey,
    this.surfaceColor,
    required this.favorite,
    required this.onToggle,
    required this.onOpen,
    required this.child,
  });

  final Object? itemKey;
  final Color? surfaceColor;
  final bool favorite;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  final Widget child;

  @override
  State<ElrcLessonSwipe> createState() => _ElrcLessonSwipeState();
}

class _ElrcLessonSwipeState extends State<ElrcLessonSwipe> {
  bool _pointerCancelled = false;

  void _handleStartSwipe() {
    if (_pointerCancelled) {
      _pointerCancelled = false;
      return;
    }
    widget.onToggle();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final favorite = widget.favorite;
    final label = favorite ? '取消收藏' : '收藏课次';
    final accent = favorite ? colors.dangerRed : colors.brand;
    final foreground = favorite ? colors.dangerRed : colors.brandInk;
    final activeForeground = favorite ? Colors.white : colors.onBrand;

    return Semantics(
      container: true,
      hint: '向右滑动可$label',
      child: Listener(
        onPointerDown: (_) => _pointerCancelled = false,
        // Once a horizontal drag wins the arena, a system pointer cancel still
        // dispatches as drag-end. Only an actual release may toggle favorite.
        onPointerCancel: (_) => _pointerCancelled = true,
        child: TpContextMenuRegion(
          items: [
            TpPopupMenuItem(
              icon: TpIcons.star,
              label: label,
              destructive: favorite,
              onTap: widget.onToggle,
            ),
          ],
          child: TpDismissible(
            itemKey: widget.itemKey ?? widget.key ?? Object.hash(favorite, widget.child.key),
            borderRadius: BorderRadius.circular(TpTokens.radiusS),
            surfaceColor: widget.surfaceColor ?? colors.surface,
            startAction: TpSwipeAction(
              icon: TpIcons.star,
              label: label,
              background: accent.withValues(alpha: colors.isDark ? 0.18 : 0.12),
              foreground: foreground,
              activeBackground: accent,
              activeForeground: activeForeground,
            ),
            onStartSwipe: _handleStartSwipe,
            child: TpTapSurface(
              onTap: widget.onOpen,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
