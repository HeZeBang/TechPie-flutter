import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
import '../widgets/design_system/tp_skeleton.dart';
import 'tp_ripple.dart';

/// Name-hashed gradient avatar with an optional online presence dot.
///
/// Gradient and initials follow Telegram's letter-avatar model, with
/// reduced-motion-aware presence transitions and clipped ripple feedback.
class TpAvatar extends StatelessWidget {
  const TpAvatar({
    super.key,
    this.name = '',
    this.size = 40,
    this.image,
    this.online = false,
    this.onlineDotProgress,
    this.onTap,
    this.semanticLabel,
  });

  final String name;
  final double size;
  final ImageProvider? image;
  final bool online;

  /// Optional continuous `[0.0, 1.0]` presence-dot visibility factor (e.g.
  /// driven by scroll progress in [TpProfileAbsorptionOverlay]) so the green
  /// online dot smoothly scales and fades 1:1 with user scroll instead of
  /// toggling abruptly. When `null`, uses [online] with `AnimatedSwitcher`.
  final double? onlineDotProgress;
  final VoidCallback? onTap;
  final String? semanticLabel;

  static const Key onlineDotKey = ValueKey<String>('tp-avatar-online-dot');

  static const List<(Color, Color)> _gradients = <(Color, Color)>[
    (Color(0xFFE03140), Color(0xFFA30B19)),
    (Color(0xFF3B82F6), Color(0xFF1D4ED8)),
    (Color(0xFF10B981), Color(0xFF047857)),
    (Color(0xFFF59E0B), Color(0xFFB45309)),
    (Color(0xFF8B5CF6), Color(0xFF6D28D9)),
    (Color(0xFF06B6D4), Color(0xFF0E7490)),
  ];

  /// Gradient pair used for the name-hashed letter avatar.
  static (Color, Color) gradientColorsFor(String name) {
    var hash = 0;
    for (final int unit in name.trim().runes) {
      hash = (hash * 31 + unit) & 0x7FFFFFFF;
    }
    return _gradients[hash % _gradients.length];
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final Duration dotDuration = appAnimationDuration(context, TgMotion.short);
    final (Color start, Color end) = gradientColorsFor(name);
    final String initials = _initials(name);
    final double dotSize = (size * 0.28).clamp(8.0, 18.0);

    Widget avatar = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[start, end],
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: image != null
          ? Image(image: image!, fit: BoxFit.cover, width: size, height: size)
          : Center(
              child: Text(
                initials,
                maxLines: 1,
                style: TextStyle(
                  fontSize: size * 0.36,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                  height: 1,
                  fontFamilyFallback: TpTypography.fontFamilyFallback,
                ),
              ),
            ),
    );

    Widget buildOnlineDot() => Container(
          key: onlineDotKey,
          width: dotSize,
          height: dotSize,
          decoration: BoxDecoration(
            color: colors.successGreen,
            shape: BoxShape.circle,
            border: Border.all(color: colors.surface, width: 2),
          ),
        );

    final Widget onlineDotChild;
    if (onlineDotProgress != null) {
      final double p = online ? onlineDotProgress!.clamp(0.0, 1.0) : 0.0;
      onlineDotChild = p <= 0.005
          ? const SizedBox.shrink()
          : Opacity(
              opacity: p,
              child: Transform.scale(
                scale: 0.25 + 0.75 * p,
                child: buildOnlineDot(),
              ),
            );
    } else {
      onlineDotChild = AnimatedSwitcher(
        duration: dotDuration,
        switchInCurve: TgMotion.easeOutQuint,
        switchOutCurve: TgMotion.easeOutQuint,
        transitionBuilder: (Widget child, Animation<double> animation) =>
            ScaleTransition(
              scale: animation,
              child: FadeTransition(opacity: animation, child: child),
            ),
        child: online ? buildOnlineDot() : const SizedBox.shrink(),
      );
    }

    avatar = Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        avatar,
        PositionedDirectional(
          end: 0,
          bottom: 0,
          child: onlineDotChild,
        ),
      ],
    );

    if (onTap != null) {
      avatar = TpRipple(
        onTap: onTap,
        borderRadius: BorderRadius.circular(size / 2),
        pressedScale: 0.985,
        rippleAlpha: 0.10,
        child: avatar,
      );
    }

    return Semantics(
      image: true,
      button: onTap != null,
      label: semanticLabel ?? name,
      child: avatar,
    );
  }

  String _initials(String value) {
    final String trimmed = value.trim();
    if (trimmed.isEmpty) return '';
    final bool latin = RegExp(r'^[A-Za-z]').hasMatch(trimmed);
    if (latin) {
      final List<String> words = trimmed
          .split(RegExp(r'\s+'))
          .where((String word) => word.isNotEmpty)
          .toList(growable: false);
      final StringBuffer buffer = StringBuffer();
      for (final String word in words.take(2)) {
        buffer.write(word.substring(0, 1).toUpperCase());
      }
      return buffer.toString();
    }
    final List<int> runes = trimmed.runes.toList(growable: false);
    return String.fromCharCodes(<int>[runes.last]);
  }
}

/// Overlapping stack of [TpAvatar]s with an optional `+N` overflow badge.
class TpAvatarGroup extends StatelessWidget {
  const TpAvatarGroup({
    super.key,
    required this.names,
    this.size = 32,
    this.maxVisible = 4,
    this.overlap = 8,
    this.onTap,
    this.semanticLabel,
  });

  final List<String> names;
  final double size;
  final int maxVisible;
  final double overlap;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    if (names.isEmpty || maxVisible <= 0) return const SizedBox.shrink();

    const double ringWidth = 2;
    final double itemSize = size + ringWidth * 2;
    final TpColors colors = context.tpColors;
    final List<String> visible = names.take(maxVisible).toList(growable: false);
    final int overflow = names.length - visible.length;
    final int count = visible.length + (overflow > 0 ? 1 : 0);
    final double step = (size - overlap).clamp(1.0, size);
    final double totalWidth = itemSize + (count - 1) * step;

    final Widget stack = SizedBox(
      width: totalWidth,
      height: itemSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          for (var index = 0; index < visible.length; index++)
            Positioned(
              left: index * step,
              top: 0,
              child: _ring(
                colors,
                ringWidth: ringWidth,
                child: TpAvatar(name: visible[index], size: size),
              ),
            ),
          if (overflow > 0)
            Positioned(
              left: visible.length * step,
              top: 0,
              child: _ring(
                colors,
                ringWidth: ringWidth,
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.surfaceSubtle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '+$overflow',
                    style: TextStyle(
                      fontSize: size * 0.32,
                      fontWeight: FontWeight.w600,
                      color: colors.textSecondary,
                      fontFeatures: TpTypography.tabularFigures,
                      fontFamilyFallback: TpTypography.fontFamilyFallback,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    final Widget body = onTap == null
        ? stack
        : TpRipple(
            onTap: onTap,
            pressedScale: 0.985,
            rippleAlpha: 0.08,
            borderRadius: BorderRadius.circular(itemSize / 2),
            child: stack,
          );

    return Semantics(
      label: semanticLabel ?? '${names.length} 位成员',
      button: onTap != null,
      child: body,
    );
  }

  Widget _ring(
    TpColors colors, {
    required double ringWidth,
    required Widget child,
  }) {
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: colors.surface, width: ringWidth),
      ),
      child: child,
    );
  }
}

/// 1:1 skeleton placeholder matching [TpAvatar]'s exact diameter.
class TpAvatarSkeleton extends StatelessWidget {
  const TpAvatarSkeleton({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    return TpEnsureSkeletonScope(child: TpSkeleton.circle(size: size));
  }
}
