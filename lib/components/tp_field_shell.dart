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
    this.width,
    this.height,
    this.shrinkWrap = false,
    this.semanticLabel,
  });

  final String? label;
  final String text;
  final IconData? leadingIcon;
  final IconData trailingIcon;
  final String? trailingMeta;
  final bool muted;
  final bool enabled;
  final double? width;
  final double? height;
  final bool shrinkWrap;
  final void Function(BuildContext fieldContext)? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final double resolvedHeight = height ?? 46;
    final bool compact = height != null && height! <= 40;

    final Widget textWidget = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TpTypography.itemTitle(colors).copyWith(
        fontSize: compact ? 13.5 : 14.5,
        fontWeight: FontWeight.w500,
        color: muted ? colors.textMuted : colors.textPrimary,
      ),
    );

    final Widget field = Builder(
      builder: (BuildContext fieldContext) {
        Widget inner = Container(
          width: width,
          height: height,
          constraints: height == null
              ? BoxConstraints(minHeight: resolvedHeight)
              : null,
          padding: EdgeInsets.symmetric(
            horizontal: compact ? TpTokens.space2 + 2 : TpTokens.space3,
          ),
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
            mainAxisSize: shrinkWrap ? MainAxisSize.min : MainAxisSize.max,
            children: <Widget>[
              if (leadingIcon != null) ...<Widget>[
                Icon(leadingIcon, size: TpTokens.iconS, color: colors.textMuted),
                const SizedBox(width: TpTokens.space2),
              ],
              if (shrinkWrap)
                Flexible(child: textWidget)
              else
                Expanded(child: textWidget),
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
        );

        return TpRipple(
          onTap: enabled && onTap != null ? () => onTap!(fieldContext) : null,
          borderRadius: BorderRadius.circular(TpTokens.radiusS),
          rippleAlpha: 0.08,
          pressedScale: 1,
          enabled: enabled,
          child: inner,
        );
      },
    );

    return Semantics(
      label: semanticLabel ?? label,
      button: true,
      enabled: enabled,
      child: Builder(
        builder: (BuildContext outerContext) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (label != null) ...<Widget>[
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: enabled && onTap != null
                    ? () => onTap!(outerContext)
                    : null,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: TpTokens.space1),
                  child: Text(label!, style: TpTypography.itemMeta(colors)),
                ),
              ),
            ],
            Opacity(opacity: enabled ? 1 : 0.45, child: field),
          ],
        ),
      ),
    );
  }
}
