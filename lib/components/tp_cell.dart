import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../utils/haptics.dart';
import '../widgets/design_system/tp_list_row.dart';
import 'tp_checkbox.dart';
import 'tp_ripple.dart';
import 'tp_switch.dart';
import 'tp_toast.dart';

/// Unified PieUI list/settings row.
///
/// Wraps TechPie's [TpListRow] with the shared [TpRipple] feedback and provides
/// built-in row presets so pages don't duplicate row typography or layout:
/// - [TpCell.toggle]: trailing [TpSwitch] toggled from anywhere on the row.
/// - [TpCell.checkbox]: trailing [TpCheckbox] flipped from anywhere on the row.
/// - [TpCell.copyable]: key-value detail row that copies [copyValue] (or
///   [value]) to the clipboard with haptic + [TpToast] confirmation.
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
    this.titleMaxLines = 1,
    this.subtitleMaxLines = 2,
  }) : _toggleValue = null,
       _onToggleChanged = null,
       _checkboxValue = null,
       _onCheckboxChanged = null,
       _copyable = false,
       _copyValue = null,
       _copiedMessage = null,
       _onCopied = null;

  /// Settings row with a trailing [TpSwitch]; tapping anywhere on the row
  /// toggles it without stacking duplicate hover halos.
  const TpCell.toggle({
    super.key,
    required this.title,
    required bool value,
    required ValueChanged<bool> onChanged,
    this.subtitle,
    this.icon,
    this.iconColor,
    this.leading,
    this.showDivider = false,
    this.enabled = true,
    this.titleMaxLines = 1,
    this.subtitleMaxLines = 2,
  }) : value = null,
       trailing = null,
       onTap = null,
       onLongPress = null,
       showChevron = false,
       destructive = false,
       _toggleValue = value,
       _onToggleChanged = onChanged,
       _checkboxValue = null,
       _onCheckboxChanged = null,
       _copyable = false,
       _copyValue = null,
       _copiedMessage = null,
       _onCopied = null;

  /// Settings/selection row with a trailing [TpCheckbox]; tapping anywhere on
  /// the row flips the checkbox without stacking duplicate hover tints.
  const TpCell.checkbox({
    super.key,
    required this.title,
    required bool value,
    required ValueChanged<bool> onChanged,
    this.subtitle,
    this.icon,
    this.iconColor,
    this.leading,
    this.showDivider = false,
    this.enabled = true,
    this.titleMaxLines = 1,
    this.subtitleMaxLines = 2,
  }) : value = null,
       trailing = null,
       onTap = null,
       onLongPress = null,
       showChevron = false,
       destructive = false,
       _toggleValue = null,
       _onToggleChanged = null,
       _checkboxValue = value,
       _onCheckboxChanged = onChanged,
       _copyable = false,
       _copyValue = null,
       _copiedMessage = null,
       _onCopied = null;

  /// Key-value detail row (e.g. student ID, card number, diagnostic ID) that
  /// copies [copyValue] (defaulting to [value]) to clipboard on tap with
  /// haptic + [TpToast] confirmation.
  const TpCell.copyable({
    super.key,
    required this.title,
    required String this.value,
    String? copyValue,
    String? copiedMessage,
    VoidCallback? onCopied,
    this.subtitle,
    this.icon,
    this.iconColor,
    this.leading,
    this.showDivider = false,
    this.enabled = true,
    this.titleMaxLines = 1,
    this.subtitleMaxLines = 2,
  }) : trailing = null,
       onTap = null,
       onLongPress = null,
       showChevron = false,
       destructive = false,
       _toggleValue = null,
       _onToggleChanged = null,
       _checkboxValue = null,
       _onCheckboxChanged = null,
       _copyable = true,
       _copyValue = copyValue,
       _copiedMessage = copiedMessage,
       _onCopied = onCopied;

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
  final int? titleMaxLines;
  final int? subtitleMaxLines;

  final bool? _toggleValue;
  final ValueChanged<bool>? _onToggleChanged;
  final bool? _checkboxValue;
  final ValueChanged<bool>? _onCheckboxChanged;
  final bool _copyable;
  final String? _copyValue;
  final String? _copiedMessage;
  final VoidCallback? _onCopied;

  VoidCallback? _effectiveOnTap(BuildContext context) {
    if (!enabled) return null;
    if (_toggleValue != null && _onToggleChanged != null) {
      return () => _onToggleChanged(!_toggleValue);
    }
    if (_checkboxValue != null && _onCheckboxChanged != null) {
      return () => _onCheckboxChanged(!_checkboxValue);
    }
    if (_copyable) {
      return () => unawaited(_handleCopy(context));
    }
    return onTap;
  }

  Future<void> _handleCopy(BuildContext context) async {
    final String text = _copyValue ?? value ?? '';
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    unawaited(AppHaptics.play(AppHaptics.selection));
    _onCopied?.call();
    if (context.mounted) {
      TpToast.show(
        context,
        _copiedMessage ?? '已复制$title',
        tone: TpToastTone.success,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final VoidCallback? tapHandler = _effectiveOnTap(context);
    final bool interactive = enabled && (tapHandler != null || onLongPress != null);

    final Widget? resolvedTrailing = _toggleValue != null
        ? TpSwitch(
            value: _toggleValue,
            enabled: enabled,
            showHover: false,
            onChanged: _onToggleChanged,
          )
        : _checkboxValue != null
        ? TpCheckbox(
            value: _checkboxValue,
            enabled: enabled,
            showHover: false,
            onChanged: _onCheckboxChanged,
          )
        : _copyable
        ? Icon(TpIcons.copy, size: TpTokens.iconS, color: colors.textMuted)
        : trailing;

    final Widget row = TpListRow(
      title: title,
      subtitle: subtitle,
      value: value,
      icon: icon,
      iconColor: iconColor,
      leading: leading,
      trailing: resolvedTrailing,
      showChevron: showChevron,
      showDivider: false,
      destructive: destructive,
      titleMaxLines: titleMaxLines,
      subtitleMaxLines: subtitleMaxLines,
    );

    // Single-line cells need a bit more air than the two-line ones. Keep this
    // padding strictly inside the interactive ripple surface so the bottom
    // divider sits flush against the hover/ripple bottom edge instead of
    // floating 4dp above it.
    final Widget body = subtitle == null && _toggleValue == null
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: TpTokens.space1),
            child: row,
          )
        : row;

    final Widget surface = interactive
        ? Semantics(
            button: _toggleValue == null && _checkboxValue == null,
            toggled: _toggleValue,
            checked: _checkboxValue,
            enabled: enabled,
            child: TpRipple(
              onTap: tapHandler,
              onLongPress: enabled ? onLongPress : null,
              rippleAlpha: 0.08,
              pressedScale: 1,
              child: body,
            ),
          )
        : Opacity(opacity: enabled ? 1 : 0.45, child: body);

    if (!showDivider) {
      return surface;
    }

    final bool hasLeading = leading != null || icon != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        surface,
        TpListRow.buildDivider(context, hasLeading: hasLeading),
      ],
    );
  }
}

/// 1:1 skeleton placeholder matching [TpCell] (including its extra vertical air
/// on single-line non-toggle rows and switch/copyable trailing shapes).
class TpCellSkeleton extends StatelessWidget {
  const TpCellSkeleton({
    super.key,
    this.hasLeading = false,
    this.leadingIsCircle = false,
    this.hasSubtitle = false,
    this.subtitleLines = 1,
    this.hasValue = false,
    this.valueWidth = 52,
    this.hasTrailing = false,
    this.trailingWidth = 48,
    this.trailingHeight = 20,
    this.trailingIsPill = true,
    this.showChevron = false,
    this.showDivider = false,
    this.titleWidthFactor = 0.54,
    this.subtitleWidthFactor = 0.76,
  }) : _isToggle = false;

  /// Matches [TpCell.toggle]'s exact row height and trailing switch pill.
  const TpCellSkeleton.toggle({
    super.key,
    this.hasLeading = false,
    this.hasSubtitle = false,
    this.showDivider = false,
    this.titleWidthFactor = 0.48,
    this.subtitleWidthFactor = 0.72,
  }) : leadingIsCircle = false,
       subtitleLines = 1,
       hasValue = false,
       valueWidth = 0,
       hasTrailing = true,
       trailingWidth = 44,
       trailingHeight = 26,
       trailingIsPill = true,
       showChevron = false,
       _isToggle = true;

  /// Matches [TpCell.copyable]'s exact key-value layout.
  const TpCellSkeleton.copyable({
    super.key,
    this.hasLeading = false,
    this.hasSubtitle = false,
    this.valueWidth = 76,
    this.showDivider = false,
    this.titleWidthFactor = 0.40,
    this.subtitleWidthFactor = 0.64,
  }) : leadingIsCircle = false,
       subtitleLines = 1,
       hasValue = true,
       hasTrailing = false,
       trailingWidth = 0,
       trailingHeight = 0,
       trailingIsPill = true,
       showChevron = false,
       _isToggle = false;

  final bool hasLeading;
  final bool leadingIsCircle;
  final bool hasSubtitle;
  final int subtitleLines;
  final bool hasValue;
  final double valueWidth;
  final bool hasTrailing;
  final double trailingWidth;
  final double trailingHeight;
  final bool trailingIsPill;
  final bool showChevron;
  final bool showDivider;
  final double titleWidthFactor;
  final double subtitleWidthFactor;
  final bool _isToggle;

  @override
  Widget build(BuildContext context) {
    final Widget row = TpListRowSkeleton(
      hasLeading: hasLeading,
      leadingIsCircle: leadingIsCircle,
      hasSubtitle: hasSubtitle,
      subtitleLines: subtitleLines,
      hasValue: hasValue,
      valueWidth: valueWidth,
      hasTrailing: hasTrailing,
      trailingWidth: trailingWidth,
      trailingHeight: trailingHeight,
      trailingSlotSize: _isToggle ? TpSwitch.haloBox : null,
      trailingIsPill: trailingIsPill,
      showChevron: showChevron,
      showDivider: false,
      titleWidthFactor: titleWidthFactor,
      subtitleWidthFactor: subtitleWidthFactor,
    );

    final Widget body = !hasSubtitle && !_isToggle
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: TpTokens.space1),
            child: row,
          )
        : row;

    if (!showDivider) {
      return body;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        body,
        TpListRow.buildDivider(context, hasLeading: hasLeading),
      ],
    );
  }
}
