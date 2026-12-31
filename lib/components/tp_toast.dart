import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_layout.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
import 'tp_glass_surface.dart';
import 'tp_nav_scaffold.dart';
import 'tp_ripple.dart';

enum TpToastTone { neutral, success, danger, brand }

/// Route observer that automatically dismisses any active [TpToast] when a
/// route is pushed, popped or replaced. Register on `MaterialApp.navigatorObservers`.
class TpToastRouteObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) TpToast.dismiss();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    TpToast.dismiss();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    TpToast.dismiss();
  }
}

/// Telegram 12.4.0+ floating Liquid Glass toast capsule shown above the bottom
/// safe area / floating bottom nav bar / keyboard.
///
/// Automatically reads [TpChromeInsets.maybeOf] from the caller's [BuildContext]
/// so toasts fired inside [TpNavScaffold] glide cleanly above the floating
/// bottom navigation bar instead of overlapping it.
class TpToast {
  const TpToast._();

  static OverlayEntry? _entry;

  static void show(
    BuildContext context,
    String message, {
    TpToastTone tone = TpToastTone.neutral,
    IconData? icon,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = const Duration(milliseconds: 2400),
  }) {
    _dismiss();
    final double chromeBottom = TpChromeInsets.maybeOf(context)?.bottom ?? 0;
    final OverlayState overlay = Overlay.of(context, rootOverlay: true);
    _entry = OverlayEntry(
      builder: (BuildContext overlayContext) => _TpToastBubble(
        message: message,
        tone: tone,
        icon: icon,
        actionLabel: actionLabel,
        onAction: onAction,
        duration: duration,
        chromeBottomInset: chromeBottom,
        onClosed: _dismiss,
      ),
    );
    overlay.insert(_entry!);
  }

  static void dismiss() => _dismiss();

  static void _dismiss() {
    _entry?.remove();
    _entry = null;
  }
}

class _TpToastBubble extends StatefulWidget {
  const _TpToastBubble({
    required this.message,
    required this.tone,
    required this.icon,
    required this.actionLabel,
    required this.onAction,
    required this.duration,
    required this.chromeBottomInset,
    required this.onClosed,
  });

  final String message;
  final TpToastTone tone;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Duration duration;
  final double chromeBottomInset;
  final VoidCallback onClosed;

  @override
  State<_TpToastBubble> createState() => _TpToastBubbleState();
}

class _TpToastBubbleState extends State<_TpToastBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: TgMotion.short,
  );
  Timer? _timer;
  bool _started = false;
  bool _closing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (appAnimationsEnabled(context)) {
      unawaited(_reveal.forward());
    } else {
      _reveal.value = 1;
    }
    _timer = Timer(widget.duration, () => unawaited(_close()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _reveal.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    _timer?.cancel();
    if (mounted && appAnimationsEnabled(context)) {
      await _reveal.reverse();
    }
    if (mounted) widget.onClosed();
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final bool hasAction =
        widget.actionLabel != null && widget.onAction != null;
    final Color accent = switch (widget.tone) {
      TpToastTone.neutral => colors.textSecondary,
      TpToastTone.success => colors.successGreen,
      TpToastTone.danger => colors.dangerRed,
      TpToastTone.brand => colors.brandInk,
    };
    final IconData icon =
        widget.icon ??
        switch (widget.tone) {
          TpToastTone.neutral => TpIcons.info,
          TpToastTone.success => TpIcons.checkCircle,
          TpToastTone.danger => TpIcons.alertCircle,
          TpToastTone.brand => TpIcons.sparkles,
        };

    final double viewPadBottom = MediaQuery.viewPaddingOf(context).bottom;
    final double baseBottom = widget.chromeBottomInset > viewPadBottom
        ? widget.chromeBottomInset
        : viewPadBottom;
    final double bottomSafe =
        baseBottom + MediaQuery.viewInsetsOf(context).bottom;

    Widget buildBubble({required bool glassEnabled}) => Material(
      type: MaterialType.transparency,
      child: TpGlassSurface(
        borderRadius: BorderRadius.circular(TpTokens.radiusM),
        alpha: colors.isDark ? 0.84 : 0.88,
        enabled: glassEnabled,
        padding: EdgeInsets.fromLTRB(
          TpTokens.space4,
          TpTokens.space3,
          hasAction ? TpTokens.space2 : TpTokens.space4,
          TpTokens.space3,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: TpTokens.iconM, color: accent),
            const SizedBox(width: TpTokens.space2),
            Flexible(
              child: Text(
                widget.message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TpTypography.itemTitle(colors).copyWith(
                  fontWeight: FontWeight.w500,
                  fontSize: 14,
                ),
              ),
            ),
            if (hasAction) ...<Widget>[
              const SizedBox(width: TpTokens.space2),
              TpRipple(
                onTap: () {
                  widget.onAction?.call();
                  unawaited(_close());
                },
                color: colors.brandInk,
                rippleAlpha: 0.14,
                pressedScale: 0.95,
                borderRadius: BorderRadius.circular(TpTokens.radiusPill),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: TpTokens.space2 + 2,
                    vertical: TpTokens.space1,
                  ),
                  child: Text(
                    widget.actionLabel!,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: colors.brandInk,
                      fontFamilyFallback: TpTypography.fontFamilyFallback,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final bool wideLayout = usesDesktopSidebarShell(context);
    final double horizontalInset =
        wideLayout ? TpTokens.space5 : TpTokens.space4;
    return Positioned(
      left: horizontalInset,
      right: horizontalInset,
      bottom: TpTokens.space5 + bottomSafe,
      child: IgnorePointer(
        ignoring: !hasAction,
        child: Align(
          alignment:
              wideLayout ? Alignment.bottomRight : Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: AnimatedBuilder(
              animation: _reveal,
              builder: (BuildContext context, Widget? _) {
                final double t = TgMotion.easeOutQuint.transform(_reveal.value);
                return Opacity(
                  opacity: t,
                  child: Transform.translate(
                    offset: Offset(0, (1 - t) * 10),
                    child: Transform.scale(
                      scale: 0.95 + 0.05 * t,
                      alignment: wideLayout
                          ? Alignment.bottomRight
                          : Alignment.bottomCenter,
                      child: buildBubble(glassEnabled: t >= 0.99),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
