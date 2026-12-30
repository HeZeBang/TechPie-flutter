import 'package:flutter/material.dart';

import '../../theme/tp_colors.dart';
import '../../theme/tp_tokens.dart';
import '../../theme/tp_typography.dart';

/// One example inside a component section.
@immutable
class GalleryExample {
  const GalleryExample({required this.title, required this.child, this.note});

  final String title;
  final Widget child;
  final String? note;
}

/// A component section: one atom (or one tight family) with several examples.
@immutable
class GallerySection {
  const GallerySection({
    required this.title,
    required this.examples,
    this.description,
  });

  final String title;
  final String? description;
  final List<GalleryExample> examples;
}

/// Owns one piece of demo state so an example can actually change.
///
/// A `StatefulBuilder` plus a local variable would reset on every rebuild;
/// this keeps the value in the widget's state.
class GalleryValue<T> extends StatefulWidget {
  const GalleryValue({super.key, required this.initial, required this.builder});

  final T initial;
  final Widget Function(BuildContext context, T value, ValueChanged<T> setValue)
  builder;

  @override
  State<GalleryValue<T>> createState() => _GalleryValueState<T>();
}

class _GalleryValueState<T> extends State<GalleryValue<T>> {
  late T _value = widget.initial;

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _value, (T next) => setState(() => _value = next));
}

/// Standard example tile: caption, optional note, framed sample.
class GalleryExampleTile extends StatelessWidget {
  const GalleryExampleTile({super.key, required this.example});

  final GalleryExample example;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          example.title,
          style: TpTypography.itemTitle(colors).copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: colors.textSecondary,
          ),
        ),
        if (example.note != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              example.note!,
              style: TpTypography.itemMeta(colors).copyWith(fontSize: 12),
            ),
          ),
        const SizedBox(height: TpTokens.space2),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(TpTokens.space4),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(TpTokens.radiusS),
            border: Border.all(
              color: colors.textPrimary.withValues(
                alpha: colors.isDark ? 0.10 : 0.06,
              ),
            ),
          ),
          child: Center(child: example.child),
        ),
      ],
    );
  }
}

/// Renders one component section (title, description, examples).
class GallerySectionView extends StatelessWidget {
  const GallerySectionView({super.key, required this.section});

  final GallerySection section;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          section.title,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            color: colors.textPrimary,
            fontFamilyFallback: TpTypography.fontFamilyFallback,
          ),
        ),
        if (section.description != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Text(
              section.description!,
              style: TpTypography.itemMeta(colors).copyWith(fontSize: 13),
            ),
          ),
        const SizedBox(height: TpTokens.space3),
        for (var index = 0; index < section.examples.length; index++) ...[
          GalleryExampleTile(example: section.examples[index]),
          if (index != section.examples.length - 1)
            const SizedBox(height: TpTokens.space4),
        ],
      ],
    );
  }
}
