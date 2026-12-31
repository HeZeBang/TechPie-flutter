import 'package:flutter/material.dart';
import 'package:techpie/components/components.dart';

import '../theme/colors.dart';
import '../theme/tokens.dart';

enum GpButtonVariant { primary, secondary, tertiary, destructive }

final class GpButton extends StatelessWidget {
  const GpButton({
    super.key,
    required this.label,
    this.onPressed,
    this.variant = GpButtonVariant.primary,
    this.icon,
    this.loading = false,
    this.reason,
    this.fullWidth = true,
    this.expand,
    this.reasonKey,
    this.labelKey,
  });

  final String label;
  final VoidCallback? onPressed;
  final GpButtonVariant variant;
  final IconData? icon;
  final bool loading;
  final String? reason;
  final bool fullWidth;
  final bool? expand;
  final Key? reasonKey;
  final Key? labelKey;

  TpButtonVariant get _tpVariant => switch (variant) {
        GpButtonVariant.primary => TpButtonVariant.primary,
        GpButtonVariant.secondary => TpButtonVariant.secondary,
        GpButtonVariant.tertiary => TpButtonVariant.text,
        GpButtonVariant.destructive => TpButtonVariant.destructive,
      };

  @override
  Widget build(BuildContext context) {
    Widget button = TpButton(
      key: labelKey,
      label: label,
      icon: icon,
      variant: _tpVariant,
      loading: loading,
      expand: expand ?? fullWidth,
      onPressed: onPressed,
    );

    if (reason != null && onPressed == null) {
      button = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          button,
          const SizedBox(height: GpTokens.space1),
          Text(
            reason!,
            key: reasonKey,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: context.gpColors.textDisabled),
          ),
        ],
      );
    }

    return button;
  }
}
