import 'package:flutter/material.dart';

import '../../components/tp_section_header.dart';
import '../../theme/tp_tokens.dart';
import 'tp_card.dart';
import 'tp_skeleton.dart';

/// Inset grouped section wrapper with a [TpSectionHeader] above a
/// [TpCard] containing list rows or controls.
class TpSectionCard extends StatelessWidget {
  const TpSectionCard({
    super.key,
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TpSectionHeader(
          title: title,
          padding: const EdgeInsets.fromLTRB(
            TpTokens.space2,
            0,
            TpTokens.space2,
            TpTokens.space2,
          ),
        ),
        TpCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ],
    );
  }
}

/// 1:1 skeleton placeholder matching [TpSectionCard]'s header and [TpCard]
/// container. Pass component-specific row skeletons as [children].
class TpSectionCardSkeleton extends StatelessWidget {
  const TpSectionCardSkeleton({
    super.key,
    required this.children,
    this.headerWidth = 84,
  });

  final List<Widget> children;
  final double headerWidth;

  @override
  Widget build(BuildContext context) {
    return TpEnsureSkeletonScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpSectionHeaderSkeleton(
            width: headerWidth,
            padding: const EdgeInsets.fromLTRB(
              TpTokens.space2,
              0,
              TpTokens.space2,
              TpTokens.space2,
            ),
          ),
          TpCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ],
      ),
    );
  }
}
