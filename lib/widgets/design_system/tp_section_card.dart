import 'package:flutter/material.dart';

import '../../components/tp_section_header.dart';
import '../../theme/tp_tokens.dart';
import 'tp_card.dart';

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
