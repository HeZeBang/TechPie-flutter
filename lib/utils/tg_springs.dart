import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// Physics spring presets ported from `telegram-macos` (`Loom` & `TGUIKit`):
/// - `LiquidGlassControlLift.swift`: asymmetric press-on / release-off springs
/// - `ModalMorph.swift`: gentle-overshoot open / critically-damped close
/// - `RevealMotion.swift`: velocity-preserving swipe reveal snap
abstract final class TgSprings {
  /// Lift-on spring adapted to match TechPie's existing press response time.
  static const SpringDescription glassLiftOn = SpringDescription(
    mass: 1.36,
    stiffness: 680.0,
    damping: 43.4,
  );

  /// Tactile lift-off spring (`LiquidGlassControlLift.swift` `offSpring`).
  static const SpringDescription glassLiftOff = SpringDescription(
    mass: 2.0,
    stiffness: 460.0,
    damping: 21.8,
  );

  /// Underdamped modal morph entrance (`ModalMorph.swift` open).
  static const SpringDescription modalOpen = SpringDescription(
    mass: 1.0,
    stiffness: 380.0,
    damping: 30.0,
  );

  /// Critically-damped modal morph dismissal (`ModalMorph.swift` close).
  static const SpringDescription modalClose = SpringDescription(
    mass: 1.0,
    stiffness: 540.0,
    damping: 46.5,
  );

  /// Velocity-preserving swipe snap-back (`RevealMotion.swift`).
  static final SpringDescription revealSnap = SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 680.0,
    ratio: 0.88,
  );
}

/// Presents a dialog using Telegram-macOS `ModalMorph.swift` spring physics:
/// subtle underdamped spring on entrance (optionally morphing from [sourceRect])
/// and crisp critically-damped decay on dismissal.
Future<T?> showTgMorphDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Rect? sourceRect,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
  String barrierLabel = '关闭',
  Color? barrierColor,
}) {
  return Navigator.of(context, rootNavigator: useRootNavigator).push<T>(
    TgModalMorphRoute<T>(
      builder: builder,
      reduceMotion: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
      sourceRect: sourceRect,
      barrierDismissible: barrierDismissible,
      barrierLabel: barrierLabel,
      barrierColor: barrierColor ?? Colors.black.withValues(alpha: 0.32),
    ),
  );
}

class TgModalMorphRoute<T> extends PopupRoute<T> {
  TgModalMorphRoute({
    required this.builder,
    required this.reduceMotion,
    this.sourceRect,
    this.barrierDismissible = true,
    this.barrierLabel = '关闭',
    this.barrierColor = const Color(0x52000000),
    super.settings,
  });

  final WidgetBuilder builder;
  final bool reduceMotion;
  final Rect? sourceRect;

  static final _open = SpringSimulation(TgSprings.modalOpen, 0, 1, 0);
  static final _close = SpringSimulation(TgSprings.modalClose, 1, 0, 0);

  @override
  final bool barrierDismissible;

  @override
  final String barrierLabel;

  @override
  final Color barrierColor;

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 300);

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 220);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return builder(context);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduceMotion) {
      return child;
    }
    final screen = MediaQuery.sizeOf(context);
    final screenCenter = Offset(screen.width / 2, screen.height / 2);
    final originDelta =
        sourceRect == null ? const Offset(0, 12) : sourceRect!.center - screenCenter;

    return AnimatedBuilder(
      animation: animation,
      builder: (context, builtChild) {
        final progress = animation.value;
        final t = progress <= 0 || progress >= 1
            ? progress
            : animation.status == AnimationStatus.reverse
                ? _close.x((1 - progress) * 0.22)
                : _open.x(progress * 0.30);
        final opacity = t.clamp(0.0, 1.0);
        final scale = 0.92 + 0.08 * t;
        final offset = originDelta * (1.0 - t) * 0.25;
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: offset,
            child: Transform.scale(
              scale: scale,
              child: builtChild,
            ),
          ),
        );
      },
      child: child,
    );
  }
}
