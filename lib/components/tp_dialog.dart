import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/motion.dart';
import 'tp_ripple.dart';

/// One footer action of a [TpDialog].
@immutable
class TpDialogAction {
  const TpDialogAction({
    required this.label,
    this.onPressed,
    this.destructive = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool destructive;

  bool get enabled => onPressed != null;
}

/// Telegram-style alert dialog: 12 dp corners, 20 dp content padding,
/// left-aligned 19 sp title, 14.5 sp body, right-aligned text actions.
///
/// Opens with a 200 ms fade + 0.92→1 scale (`easeOutQuint`), matching the
/// alert-dialog entrance of the Android client, and closes with the same route
/// reversed. Tapping an action dismisses first, then runs its callback.
class TpDialog extends StatelessWidget {
  const TpDialog({
    super.key,
    this.title,
    this.message,
    this.content,
    required this.actions,
    this.semanticLabel,
  });

  final String? title;
  final String? message;
  final Widget? content;
  final List<TpDialogAction> actions;
  final String? semanticLabel;

  static Future<T?> show<T>({
    required BuildContext context,
    String? title,
    String? message,
    Widget? content,
    required List<TpDialogAction> actions,
    bool barrierDismissible = true,
    String? semanticLabel,
  }) {
    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      barrierLabel: '关闭',
      barrierColor: Colors.black.withValues(alpha: 0.45),
      transitionDuration: TgMotion.short,
      pageBuilder: (dialogContext, animation, secondaryAnimation) => TpDialog(
        title: title,
        message: message,
        content: content,
        actions: actions,
        semanticLabel: semanticLabel,
      ),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final Animation<double> curved = CurvedAnimation(
          parent: animation,
          curve: TgMotion.easeOutQuint,
          reverseCurve: Curves.easeIn,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  void _handle(BuildContext context, TpDialogAction action) {
    if (!action.enabled) return;
    Navigator.of(context).pop();
    action.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;

    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      label: semanticLabel ?? title,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: TpTokens.space5),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: _dialogSurface(
              colors,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title != null)
                      Text(
                        title!,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w600,
                          height: 1.25,
                          letterSpacing: -0.3,
                          color: colors.textPrimary,
                          fontFamilyFallback:
                              TpTypography.fontFamilyFallback,
                        ),
                      ),
                    if (title != null && (message != null || content != null))
                      const SizedBox(height: TpTokens.space3),
                    if (message != null)
                      Text(
                        message!,
                        style: TpTypography.itemTitle(colors).copyWith(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w400,
                          height: 1.45,
                          letterSpacing: 0,
                          color: colors.textSecondary,
                        ),
                      ),
                    if (content != null) ...[
                      const SizedBox(height: TpTokens.space3),
                      content!,
                    ],
                    const SizedBox(height: TpTokens.space2),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        spacing: TpTokens.space1,
                        runSpacing: TpTokens.space1,
                        alignment: WrapAlignment.end,
                        children: [
                          for (final TpDialogAction action in actions)
                            _TpDialogActionButton(
                              action: action,
                              onPressed: () => _handle(context, action),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Telegram's `AlertDialog` blurs its backdrop in dark theme
  /// (`blurOpacity 0.80`) and stays effectively opaque in light (`0.985`).
  Widget _dialogSurface(TpColors colors, {required Widget child}) {
    final BorderRadius radius = BorderRadius.circular(12);
    final Widget surface = Material(
      color: colors.surface.withValues(alpha: colors.isDark ? 0.80 : 0.985),
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: child,
    );
    if (!colors.isDark) return surface;
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: surface,
      ),
    );
  }
}

class _TpDialogActionButton extends StatelessWidget {
  const _TpDialogActionButton({required this.action, required this.onPressed});

  final TpDialogAction action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final Color color = !action.enabled
        ? colors.textMuted
        : action.destructive
        ? colors.dangerRed
        : colors.brandInk;

    return TpRipple(
      onTap: action.enabled ? onPressed : null,
      color: color,
      rippleAlpha: 0.12,
      borderRadius: BorderRadius.circular(TpTokens.radiusXs),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 64, minHeight: 40),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: TpTokens.space3),
            child: Text(
              action.label,
              maxLines: 1,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.1,
                color: color,
                fontFamilyFallback: TpTypography.fontFamilyFallback,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
