import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../components/tp_glass_surface.dart';
import '../components/tp_popover.dart';
import '../theme/tp_tokens.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';

/// Shows a PieUI Liquid Glass popover ([TpGlassSurface]) anchored tightly
/// above (or below when space is tight above) a player control bar trigger.
///
/// Uses a transparent dialog route so modal playback shortcuts automatically
/// yield `Esc` and arrow keys while the popover is open.
Future<T?> showElrcAnchoredPopover<T>({
  required BuildContext context,
  BuildContext? anchorContext,
  required Widget Function(BuildContext context, void Function([T? result]) close) builder,
  double width = 280,
  double maxHeight = 460,
  bool preferAbove = true,
  String barrierLabel = '关闭浮层',
}) {
  final target = anchorContext ?? context;
  final box = target.findRenderObject() as RenderBox?;
  final anchor = box != null && box.attached && box.hasSize
      ? (box.localToGlobal(Offset.zero) & box.size)
      : null;
  final duration = appAnimationDuration(context, TgMotion.fast);
  final reduced = duration == Duration.zero;
  final theme = Theme.of(context);

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: barrierLabel,
    barrierColor: Colors.transparent,
    transitionDuration: duration,
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      void close([T? result]) {
        if (dialogContext.mounted) Navigator.of(dialogContext).pop(result);
      }

      return CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): close,
        },
        child: Focus(
          autofocus: true,
          child: LayoutBuilder(
            builder: (layoutContext, constraints) {
              const margin = 12.0;
              const gap = 8.0;
              final screen = constraints.biggest;
              final menuWidth = math.min(width, math.max(0.0, screen.width - margin * 2));
              final hasCompactAnchor = anchor != null &&
                  (anchor.width < screen.width * 0.9 || anchor.height < screen.height * 0.9);

              final Widget panel = Theme(
                data: theme,
                child: Material(
                  type: MaterialType.transparency,
                  child: TpGlassSurface(
                    key: TpPopoverButton.popoverKey,
                    borderRadius: BorderRadius.circular(TpTokens.radiusM),
                    padding: const EdgeInsets.all(TpTokens.space3),
                    child: SingleChildScrollView(
                      child: Builder(
                        builder: (inner) => builder(inner, close),
                      ),
                    ),
                  ),
                ),
              );

              if (!hasCompactAnchor) {
                return Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: menuWidth,
                      maxHeight: math.max(80.0, math.min(maxHeight, screen.height - margin * 2)),
                    ),
                    child: panel,
                  ),
                );
              }

              final spaceAbove = anchor.top - margin - gap;
              final spaceBelow = screen.height - anchor.bottom - margin - gap;
              final openUp = preferAbove
                  ? (spaceAbove >= 160 || spaceAbove >= spaceBelow)
                  : (spaceBelow < 220 && spaceAbove > spaceBelow);
              final availableHeight = math.max(
                80.0,
                math.min(maxHeight, openUp ? spaceAbove : spaceBelow),
              );
              final left = (anchor.right - menuWidth)
                  .clamp(margin, math.max(margin, screen.width - menuWidth - margin))
                  .toDouble();
              final alignment = openUp ? Alignment.bottomRight : Alignment.topRight;

              return Stack(
                children: [
                  Positioned(
                    left: left,
                    top: openUp ? null : (anchor.bottom + gap),
                    bottom: openUp ? (screen.height - anchor.top + gap) : null,
                    width: menuWidth,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: availableHeight),
                      child: AnimatedBuilder(
                        animation: animation,
                        builder: (_, child) {
                          if (reduced) return child!;
                          final curved = CurvedAnimation(
                            parent: animation,
                            curve: TgMotion.easeOutQuint,
                          ).value;
                          final dy = (1 - curved) * (openUp ? 8 : -8);
                          return Opacity(
                            opacity: curved.clamp(0.0, 1.0),
                            child: Transform.translate(
                              offset: Offset(0, dy),
                              child: Transform.scale(
                                scale: 0.96 + 0.04 * curved,
                                alignment: alignment,
                                child: child,
                              ),
                            ),
                          );
                        },
                        child: panel,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    },
    transitionBuilder: (_, __, ___, child) => child,
  );
}
