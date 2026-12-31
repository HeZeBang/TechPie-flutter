import 'dart:async';

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/material.dart';

import '../components/tp_popup_menu.dart';
import '../components/tp_ripple.dart';
import '../components/tp_tooltip.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import 'macos/macos_native_controls.dart';

/// Menu entry for [AdaptivePopupMenuButton].
@immutable
class AdaptivePopupMenuItem<T> {
  const AdaptivePopupMenuItem({
    this.key,
    required this.value,
    required this.label,
    this.icon,
    this.sfSymbol,
    this.checked,
    this.enabled = true,
    this.destructive = false,
  }) : isDivider = false;

  const AdaptivePopupMenuItem.divider({this.key})
      : value = null,
        label = '',
        icon = null,
        sfSymbol = null,
        checked = null,
        enabled = false,
        destructive = false,
        isDivider = true;

  final Key? key;
  final T? value;
  final String label;
  final IconData? icon;
  final String? sfSymbol;
  final bool? checked;
  final bool enabled;
  final bool destructive;
  final bool isDivider;
}

/// Platform-adaptive toolbar/action menu button:
/// - macOS: native `NSPopUpButton(pullsDown: true)` (`MacosNativePopUpButton.menu`)
/// - iOS: native `UIMenu` (`CNPopupMenuButton.icon` / `CNPopupMenuButton`)
/// - Other platforms: Material `PopupMenuButton`
class AdaptivePopupMenuButton<T> extends StatelessWidget {
  const AdaptivePopupMenuButton({
    super.key,
    required this.items,
    required this.onSelected,
    this.initialValue,
    this.icon = TpIcons.more,
    this.sfSymbol = 'ellipsis',
    this.label,
    this.tooltip,
    this.enabled = true,
    this.padding = const EdgeInsets.all(8.0),
    this.child,
  });

  final List<AdaptivePopupMenuItem<T>> items;
  final ValueChanged<T> onSelected;
  final T? initialValue;
  final IconData icon;
  final String sfSymbol;
  final String? label;
  final String? tooltip;
  final bool enabled;
  final EdgeInsetsGeometry padding;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    if (usesMacOsNativeControls()) {
      return MacosNativePopUpButton.menu(
        buttonTitle: label,
        buttonIconName: (label == null || label!.isEmpty) ? sfSymbol : null,
        semanticLabel: tooltip ?? label,
        enabled: enabled,
        borderless: label == null || label!.isEmpty,
        items: [
          for (final item in items)
            item.isDivider
                ? const MacosPopUpItem.divider()
                : MacosPopUpItem(
                    label: item.label,
                    sfSymbol: item.sfSymbol,
                    checked: item.checked ?? false,
                    enabled: item.enabled,
                    isDestructive: item.destructive,
                  ),
        ],
        onSelected: (index) {
          if (index >= 0 && index < items.length) {
            final value = items[index].value;
            if (value != null) onSelected(value);
          }
        },
      );
    }

    if (isIos()) {
      final tint = Theme.of(context).colorScheme.primary;
      final cnItems = <CNPopupMenuEntry>[
        for (final item in items)
          item.isDivider
              ? const CNPopupMenuDivider()
              : CNPopupMenuItem(
                  label: item.label,
                  icon: item.sfSymbol == null
                      ? null
                      : CNSymbol(item.sfSymbol!, size: 0),
                  checked: item.checked ?? false,
                  enabled: item.enabled,
                  isDestructive: item.destructive,
                ),
      ];
      void select(int index) {
        if (index >= 0 && index < items.length) {
          final value = items[index].value;
          if (value != null) onSelected(value);
        }
      }

      final button = (label != null && label!.isNotEmpty)
          ? CNPopupMenuButton(
              buttonLabel: label!,
              semanticLabel: tooltip ?? label,
              items: cnItems,
              onSelected: select,
              height: iosMinimumInteractiveDimension,
              shrinkWrap: true,
              buttonStyle: CNButtonStyle.glass,
              tint: tint,
            )
          : CNPopupMenuButton.icon(
              buttonIcon: CNSymbol(sfSymbol, size: 20, color: tint),
              semanticLabel: tooltip,
              items: cnItems,
              onSelected: select,
              tint: tint,
            );

      return IgnorePointer(
        ignoring: !enabled,
        child: Opacity(opacity: enabled ? 1.0 : 0.45, child: button),
      );
    }

    final List<TpPopupMenuItem> pieItems = <TpPopupMenuItem>[
      for (final AdaptivePopupMenuItem<T> item in items)
        if (item.isDivider)
          TpPopupMenuItem.gap(key: item.key)
        else
          TpPopupMenuItem(
            key: item.key,
            label: item.label,
            icon: item.icon,
            selected: item.checked ?? false,
            destructive: item.destructive,
            enabled: item.enabled,
            onTap: () {
              final T? value = item.value;
              if (value != null) onSelected(value);
            },
          ),
    ];

    final hasCustomTrigger =
        child != null || (label != null && label!.isNotEmpty);
    if (!hasCustomTrigger) {
      return TpPopupMenuButton(
        icon: icon,
        tooltip: tooltip,
        items: enabled ? pieItems : const <TpPopupMenuItem>[],
      );
    }

    final colors = context.tpColors;
    final Widget triggerContent = child ??
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: TpTokens.iconS, color: colors.textSecondary),
              const SizedBox(width: 6),
              Text(
                label!,
                style: TpTypography.itemTitle(colors).copyWith(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        );

    Widget trigger = Builder(
      builder: (BuildContext triggerContext) {
        return TpRipple(
          onTap: enabled && pieItems.isNotEmpty
              ? () {
                  final RenderObject? box = triggerContext.findRenderObject();
                  final Rect anchor = box is RenderBox
                      ? box.localToGlobal(Offset.zero) & box.size
                      : Rect.zero;
                  unawaited(
                    showTpPopupMenu(
                      context: triggerContext,
                      anchor: anchor,
                      items: pieItems,
                    ),
                  );
                }
              : null,
          borderRadius: BorderRadius.circular(TpTokens.radiusS),
          rippleAlpha: 0.08,
          enabled: enabled,
          child: triggerContent,
        );
      },
    );

    if (tooltip != null && tooltip!.isNotEmpty) {
      trigger = TpTooltip(message: tooltip!, child: trigger);
    }
    return Opacity(opacity: enabled ? 1.0 : 0.45, child: trigger);
  }
}
