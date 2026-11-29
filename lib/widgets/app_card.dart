import 'package:flutter/material.dart';

import '../models/feature.dart';
import '../theme/theme.dart';
import 'design_system/tp_feature_grid.dart';

/// Renders pinned shortcuts in their saved order, adapting the number of
/// columns to the space needed for their labels.
class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.features,
    this.maxItems,
    this.onFeatureTap,
  });

  final List<Feature> features;
  final int? maxItems;
  final ValueChanged<Feature>? onFeatureTap;

  @override
  Widget build(BuildContext context) {
    if (features.isEmpty) return const SizedBox.shrink();

    final labelSize = TpTypography.featureLabel(context.tpColors).fontSize!;
    // A shortcut title can contain six Chinese characters.
    final minimumWidth = MediaQuery.textScalerOf(context).scale(labelSize) * 6 + 4;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.hasBoundedWidth
            ? ((constraints.maxWidth - 2 * TpTokens.space3) / minimumWidth).floor().clamp(1, 3)
            : 3;

        return TpFeatureGrid(
          columns: columns,
          items: [
            for (final feature in features.take(maxItems ?? features.length))
              TpFeatureGridItem(
                id: feature.id,
                label: feature.description,
                icon: feature.icon.icon ?? TpIcons.activities,
                onTap: () => onFeatureTap?.call(feature),
              ),
          ],
        );
      },
    );
  }
}
