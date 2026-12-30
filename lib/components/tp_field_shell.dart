import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import 'tp_ripple.dart';

/// Shared interactive field shell used by [TpSelect], [TpMultiSelect],
/// [TpDatePickerField], [TpDateRangePickerField] and [TpTimePickerField].
///
/// Centralises field height, corner radius, hairline border, muted placeholder
/// styling, label spacing, disabled opacity and ripple feedback so all picker
/// fields match [TpTextField] seamlessly.
class TpFieldShell extends StatelessWidget {
  const TpFieldShell({
    super.key,
    required this.text,
    required this.trailingIcon,
    required this.onTap,
    this.label,
    this.leadingIcon,
    this.trailingMeta,
    this.muted = false,
    this.enabled = true,
    this.semanticLabel,
  });

  final String? label;
  final String text;
  final IconData? leadingIcon;
  final IconData trailingIcon;
  final String? trailingMeta;
  final bool muted;
  final bool enabled;
  final void Function(BuildContext fieldContext)? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;

    final Widget field = Builder(
      builder: (BuildContext fieldContext) {
        return TpRipple(
          onTap: enabled && onTap != null ? () => onTap!(fieldContext) : null,
          borderRadius: BorderRadius.circular(TpTokens.radiusS),
          rippleAlpha: 0.08,
          pressedScale: 1,
          enabled: enabled,
          child: Container(
            constraints: const BoxConstraints(minHeight: 46),
            padding: const EdgeInsets.symmetric(horizontal: TpTokens.space3),
            decoration: BoxDecoration(
              color: colors.surfaceSubtle,
              borderRadius: BorderRadius.circular(TpTokens.radiusS),
              border: Border.all(
                color: colors.textPrimary.withValues(
                  alpha: colors.isDark ? 0.20 : 0.12,
                ),
              ),
            ),
            child: Row(
              children: <Widget>[
                if (leadingIcon != null) ...<Widget>[
                  Icon(leadingIcon, size: TpTokens.iconS, color: colors.textMuted),
                  const SizedBox(width: TpTokens.space2),
                ],
                Expanded(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TpTypography.itemTitle(colors).copyWith(
                      fontWeight: FontWeight.w500,
                      color: muted ? colors.textMuted : colors.textPrimary,
                    ),
                  ),
                ),
                if (trailingMeta != null && trailingMeta!.isNotEmpty) ...<Widget>[
                  const SizedBox(width: TpTokens.space2),
                  Text(trailingMeta!, style: TpTypography.itemMeta(colors)),
                ],
                const SizedBox(width: TpTokens.space1),
                Icon(
                  trailingIcon,
                  size: TpTokens.iconS,
                  color: colors.textMuted,
                ),
              ],
            ),
          ),
        );
      },
    );

    return Semantics(
      label: semanticLabel ?? label,
      button: true,
      enabled: enabled,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (label != null) ...<Widget>[
            Text(label!, style: TpTypography.itemMeta(colors)),
            const SizedBox(height: TpTokens.space1),
          ],
          Opacity(opacity: enabled ? 1 : 0.45, child: field),
        ],
      ),
    );
  }
}
