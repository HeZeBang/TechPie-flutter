import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:techpie/components/tp_button.dart';
import 'package:techpie/components/tp_icon_button.dart';
import 'package:techpie/theme/theme.dart';
import 'package:techpie/utils/platform.dart';

import 'adaptive_alert_dialog.dart';
import 'cupertino_symbol_icons.dart';
import 'design_system/tp_press_scale.dart';

class AdaptiveConfirmationButton extends StatelessWidget {
  const AdaptiveConfirmationButton({
    super.key,
    this.label,
    required this.confirmTitle,
    required this.confirmLabel,
    required this.onConfirmed,
    this.icon = Icons.link_off,
    this.sfSymbol = 'link.badge.minus',
    this.destructive = false,
    this.width,
    this.height = iosMinimumInteractiveDimension,
  });

  final String? label;
  final String confirmTitle;
  final String confirmLabel;
  final VoidCallback onConfirmed;
  final IconData icon;
  final String sfSymbol;
  final bool destructive;
  final double? width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final hasLabel = label != null && label!.isNotEmpty;
    final buttonWidth =
        width ?? (hasLabel ? 92 : iosMinimumInteractiveDimension);
    final constrainedWidth = buttonWidth < iosMinimumInteractiveDimension
        ? iosMinimumInteractiveDimension
        : buttonWidth;
    final constrainedHeight = height < iosMinimumInteractiveDimension
        ? iosMinimumInteractiveDimension
        : height;
    void callback() => unawaited(_confirm(context));

    final colors = context.tpColors;
    if (!isIos()) {
      final fg = destructive ? colors.dangerRed : colors.brandInk;
      if (hasLabel) {
        final button = TpButton(
          label: label!,
          icon: icon,
          variant: TpButtonVariant.text,
          size: TpButtonSize.small,
          pill: true,
          foregroundColor: fg,
          onPressed: callback,
        );
        return width == null ? button : SizedBox(width: width, child: button);
      }
      return TpIconButton(
        icon: icon,
        size: constrainedHeight,
        iconSize: 18,
        color: fg,
        tooltip: confirmTitle,
        onPressed: callback,
      );
    }

    final color = destructive
        ? colors.dangerRed
        : CupertinoTheme.of(context).primaryColor;
    return TpPressScale(
      pressedScale: 0.96,
      child: SizedBox(
        width: constrainedWidth,
        height: constrainedHeight,
        child: CupertinoButton(
          minimumSize: const Size.square(iosMinimumInteractiveDimension),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          onPressed: callback,
          child: hasLabel
              ? Text(
                  label!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontSize: 17),
                )
              : Icon(
                  cupertinoIconForSfSymbol(sfSymbol, fallback: icon),
                  color: color,
                  size: 20,
                ),
        ),
      ),
    );
  }

  Future<void> _confirm(BuildContext context) async {
    final confirmed = await showAdaptiveAlertDialog<bool>(
      context: context,
      title: confirmTitle,
      message: '',
      actions: [
        const AdaptiveAlertAction<bool>(label: '取消', value: false),
        AdaptiveAlertAction<bool>(
          label: confirmLabel,
          value: true,
          isDestructive: destructive,
          isDefault: !destructive,
        ),
      ],
    );
    if (confirmed == true) onConfirmed();
  }
}
