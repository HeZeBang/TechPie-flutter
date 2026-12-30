import 'package:flutter/material.dart';

import '../../theme/tp_colors.dart';
import '../../theme/tp_tokens.dart';
import '../../theme/tp_typography.dart';
import 'tp_ripple.dart';
import 'tp_skeleton.dart';

class TpFeatureGridItem {
  const TpFeatureGridItem({
    required this.id,
    required this.label,
    required this.icon,
    required this.onTap,
    this.key,
  });

  final String id;
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final Key? key;
}

/// Uniform quick-action tile grid matching the TechPie showcase style:
/// rounded neutral icon tiles (`surfaceSubtle`) with brand-colored stroke icons.
class TpFeatureGrid extends StatelessWidget {
  const TpFeatureGrid({
    super.key,
    required this.items,
    this.columns = 4,
    this.padding = const EdgeInsets.fromLTRB(
      TpTokens.space3,
      TpTokens.space1,
      TpTokens.space3,
      TpTokens.space3,
    ),
  });

  final List<TpFeatureGridItem> items;
  final int columns;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final safeColumns = columns < 1 ? 1 : columns;
    final rows = <List<TpFeatureGridItem?>>[];
    for (var i = 0; i < items.length; i += safeColumns) {
      final row = <TpFeatureGridItem?>[];
      for (var c = 0; c < safeColumns; c++) {
        final idx = i + c;
        row.add(idx < items.length ? items[idx] : null);
      }
      rows.add(row);
    }

    return Padding(
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var r = 0; r < rows.length; r++) ...[
            if (r > 0) const SizedBox(height: TpTokens.space2),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final item in rows[r])
                  Expanded(
                    child: item == null
                        ? const SizedBox.shrink()
                        : _FeatureTile(item: item),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _FeatureTile extends StatelessWidget {
  const _FeatureTile({required this.item});

  final TpFeatureGridItem item;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final radius = BorderRadius.circular(TpTokens.radiusS);
    return TpRipple(
      key: item.key,
      onTap: item.onTap,
      borderRadius: radius,
      pressedScale: 0.985,
      rippleAlpha: 0.10,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          vertical: TpTokens.space1 + 2,
          horizontal: 2,
        ),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Ink(
                width: TpTokens.featureTileSize,
                height: TpTokens.featureTileSize,
                decoration: BoxDecoration(
                  color: colors.surfaceSubtle,
                  borderRadius: radius,
                ),
                child: Center(
                  child: Icon(
                    item.icon,
                    size: TpTokens.iconM,
                    color: colors.brandInk,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                item.label,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TpTypography.featureLabel(colors),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 1:1 skeleton placeholder matching [TpFeatureGrid]'s exact grid columns,
/// tile icon size, spacing, and label height.
class TpFeatureGridSkeleton extends StatelessWidget {
  const TpFeatureGridSkeleton({
    super.key,
    this.itemCount = 4,
    this.columns = 4,
    this.padding = const EdgeInsets.fromLTRB(
      TpTokens.space3,
      TpTokens.space1,
      TpTokens.space3,
      TpTokens.space3,
    ),
  });

  final int itemCount;
  final int columns;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (itemCount <= 0) return const SizedBox.shrink();
    final colors = context.tpColors;
    final safeColumns = columns < 1 ? 1 : columns;
    final rowCount = (itemCount + safeColumns - 1) ~/ safeColumns;

    return TpEnsureSkeletonScope(
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var r = 0; r < rowCount; r++) ...[
              if (r > 0) const SizedBox(height: TpTokens.space2),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var c = 0; c < safeColumns; c++)
                    Expanded(
                      child: (r * safeColumns + c) < itemCount
                          ? Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: TpTokens.space1 + 2,
                                horizontal: 2,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  const TpSkeleton(
                                    width: TpTokens.featureTileSize,
                                    height: TpTokens.featureTileSize,
                                    borderRadius: TpTokens.radiusS,
                                  ),
                                  const SizedBox(height: 6),
                                  TpSkeletonText(
                                    style: TpTypography.featureLabel(colors),
                                    width: 36,
                                    alignment: Alignment.center,
                                  ),
                                ],
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
