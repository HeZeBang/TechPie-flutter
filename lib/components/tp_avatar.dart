import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_typography.dart';
import '../utils/motion.dart';

/// Name-hashed gradient avatar with an optional online presence dot.
///
/// Gradient and initials follow Telegram's letter-avatar model, recolored to
/// the TechPie neutral brand palette so it reads as a status surface rather
/// than a decorative one.
class TpAvatar extends StatelessWidget {
  const TpAvatar({
    super.key,
    this.name = '',
    this.size = 40,
    this.image,
    this.online = false,
    this.onTap,
    this.semanticLabel,
  });

  final String name;
  final double size;
  final ImageProvider? image;
  final bool online;
  final VoidCallback? onTap;
  final String? semanticLabel;

  static const Key onlineDotKey = ValueKey<String>('tp-avatar-online-dot');

  static const List<(Color, Color)> _gradients = [
    (Color(0xFFE03140), Color(0xFFA30B19)),
    (Color(0xFF3B82F6), Color(0xFF1D4ED8)),
    (Color(0xFF10B981), Color(0xFF047857)),
    (Color(0xFFF59E0B), Color(0xFFB45309)),
    (Color(0xFF8B5CF6), Color(0xFF6D28D9)),
    (Color(0xFF06B6D4), Color(0xFF0E7490)),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final (Color start, Color end) = _gradientFor(name);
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

    avatar = Stack(
      clipBehavior: Clip.none,
      children: [
        avatar,
        PositionedDirectional(
          end: 0,
          bottom: 0,
          child: AnimatedSwitcher(
            duration: TgMotion.short,
            switchInCurve: TgMotion.easeOutQuint,
            switchOutCurve: TgMotion.easeOutQuint,
            transitionBuilder: (child, animation) => ScaleTransition(
              scale: animation,
              child: FadeTransition(opacity: animation, child: child),
            ),
            child: online
                ? Container(
                    key: onlineDotKey,
                    width: dotSize,
                    height: dotSize,
                    decoration: BoxDecoration(
                      color: colors.successGreen,
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.surface, width: 2),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ],
    );

    if (onTap != null) {
      avatar = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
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

  (Color, Color) _gradientFor(String seed) {
    var hash = 0;
    for (final int unit in seed.trim().runes) {
      hash = (hash * 31 + unit) & 0x7FFFFFFF;
    }
    return _gradients[hash % _gradients.length];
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
