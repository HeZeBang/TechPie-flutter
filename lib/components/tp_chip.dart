import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
import 'tp_ripple.dart';

enum TpChipVariant {
  /// Single-choice chip: one of a set is active.
  choice,

  /// Multi-choice filter chip: shows a leading check when active.
  filter,

  /// Low-emphasis action chip.
  action,
}

/// Telegram 12.4+ capsule chip with animated selection transitions, subtle
/// press bounce (`0.96`), and shared ripple/hover feedback.
class TpChip extends StatelessWidget {
  const TpChip({
    super.key,
    required this.label,
    this.variant = TpChipVariant.choice,
    this.selected = false,
    this.onTap,
    this.onDeleted,
    this.icon,
    this.enabled = true,
    this.semanticLabel,
  });

  final String label;
  final TpChipVariant variant;
  final bool selected;
  final VoidCallback? onTap;

  /// Adds a trailing delete affordance (input chips).
  final VoidCallback? onDeleted;

  final IconData? icon;
  final bool enabled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final Duration animDuration = appAnimationDuration(context, TgMotion.fast);
    final Color fg = !enabled
        ? colors.textMuted
        : selected
        ? colors.brandInk
        : variant == TpChipVariant.action
        ? colors.brandInk
        : colors.textSecondary;
    final Color bg = selected
        ? colors.brandSoft
        : variant == TpChipVariant.action
        ? Colors.transparent
        : colors.surface;
    final Color border = selected
        ? colors.brand.withValues(alpha: 0.35)
        : variant == TpChipVariant.action
        ? colors.brand.withValues(alpha: 0.25)
        : colors.textPrimary.withValues(alpha: colors.isDark ? 0.20 : 0.12);

    final bool showCheck = selected && variant == TpChipVariant.filter;

    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: semanticLabel ?? label,
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: TpRipple(
          onTap: enabled ? onTap : null,
          pressedScale: 0.985,
          rippleAlpha: 0.10,
          borderRadius: BorderRadius.circular(TpTokens.radiusPill),
          enabled: enabled,
          child: AnimatedContainer(
            duration: animDuration,
            curve: TgMotion.easeOutQuint,
            height: 32,
            padding: EdgeInsets.only(
              left: showCheck ? TpTokens.space2 : TpTokens.space3,
              right: onDeleted != null ? TpTokens.space1 : TpTokens.space3,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(TpTokens.radiusPill),
              border: Border.all(color: border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                AnimatedSwitcher(
                  duration: animDuration,
                  switchInCurve: TgMotion.easeOutQuint,
                  switchOutCurve: TgMotion.easeOutQuint,
                  child: showCheck
                      ? Padding(
                          key: const ValueKey<String>('tp-chip-check'),
                          padding: const EdgeInsets.only(right: TpTokens.space1),
                          child: Icon(
                            TpIcons.check,
                            size: TpTokens.iconXs,
                            color: fg,
                          ),
                        )
                      : icon != null
                      ? Padding(
                          key: const ValueKey<String>('tp-chip-icon'),
                          padding: const EdgeInsets.only(right: TpTokens.space1),
                          child: Icon(
                            icon,
                            size: TpTokens.iconXs + 2,
                            color: fg,
                          ),
                        )
                      : const SizedBox.shrink(
                          key: ValueKey<String>('tp-chip-none'),
                        ),
                ),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    letterSpacing: -0.1,
                    color: fg,
                    fontFamilyFallback: TpTypography.fontFamilyFallback,
                  ),
                ),
                if (onDeleted != null) ...<Widget>[
                  const SizedBox(width: 2),
                  TpRipple(
                    onTap: enabled ? onDeleted : null,
                    pressedScale: 0.96,
                    rippleAlpha: 0.10,
                    borderRadius: BorderRadius.circular(TpTokens.radiusPill),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        TpIcons.close,
                        size: TpTokens.iconXs,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
