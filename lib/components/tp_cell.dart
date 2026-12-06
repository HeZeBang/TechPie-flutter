import 'package:flutter/material.dart';

import '../theme/tp_tokens.dart';
import '../widgets/design_system/tp_list_row.dart';
import 'tp_ripple.dart';

/// Settings row: keeps the TechPie design-system row (colored brand icons,
/// our title/meta scale) and replaces its press surface with the shared
/// [TpRipple], so cells ripple, hover and show a click cursor exactly like the
/// buttons, menu rows and tabs.
///
/// Rows without a subtitle get a little extra vertical room so a single-line
/// row does not look cramped next to two-line rows.
class TpCell extends StatelessWidget {
  const TpCell({
    super.key,
    required this.title,
    this.subtitle,
    this.value,
    this.icon,
    this.iconColor,
    this.leading,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.showChevron = false,
    this.showDivider = false,
    this.destructive = false,
    this.enabled = true,
    this.subtitleMaxLines = 2,
  });

  final String title;
  final String? subtitle;
  final String? value;
  final IconData? icon;
  final Color? iconColor;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool showChevron;
  final bool showDivider;
  final bool destructive;
  final bool enabled;
  final int? subtitleMaxLines;

  bool get _interactive => enabled && (onTap != null || onLongPress != null);

  @override
  Widget build(BuildContext context) {
    final Widget row = TpListRow(
      title: title,
      subtitle: subtitle,
      value: value,
      icon: icon,
      iconColor: iconColor,
      leading: leading,
      trailing: trailing,
      showChevron: showChevron,
      showDivider: showDivider,
      destructive: destructive,
      subtitleMaxLines: subtitleMaxLines,
    );

    // Single-line cells need a bit more air than the two-line ones.
    final Widget content = subtitle == null
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: TpTokens.space1),
            child: row,
          )
        : row;

    if (!_interactive) {
      return Opacity(opacity: enabled ? 1 : 0.45, child: content);
    }

    return Semantics(
      button: true,
      enabled: enabled,
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: TpRipple(
          onTap: enabled ? onTap : null,
          onLongPress: enabled ? onLongPress : null,
          rippleAlpha: 0.10,
          pressedScale: 1,
          child: content,
        ),
      ),
    );
  }
}
