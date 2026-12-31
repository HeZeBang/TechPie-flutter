import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:techpie/components/tp_button.dart';
import 'package:techpie/components/tp_circular_progress.dart';
import 'package:techpie/components/tp_icon_button.dart';
import 'package:techpie/components/tp_ripple.dart';
import 'package:techpie/components/tp_tooltip.dart';
import 'package:techpie/theme/theme.dart';
import 'package:techpie/utils/platform.dart';

import 'cupertino_symbol_icons.dart';
import 'design_system/tp_press_scale.dart';

enum AdaptiveButtonRole { prominent, standard, plain, destructive }

class AdaptiveButton extends StatelessWidget {
  const AdaptiveButton({
    super.key,
    required this.onPressed,
    required this.icon,
    required this.sfSymbol,
    this.label,
    this.subtitle,
    this.role = AdaptiveButtonRole.standard,
    this.loading = false,
    this.width,
    this.height,
    this.accessibilityLabel,
    this.showIosIcon = false,
  });

  final VoidCallback? onPressed;
  final IconData icon;
  final String sfSymbol;
  final String? label;
  final String? subtitle;
  final AdaptiveButtonRole role;
  final bool loading;
  final double? width;
  final double? height;
  final String? accessibilityLabel;
  final bool showIosIcon;

  @override
  Widget build(BuildContext context) {
    if (!isIos()) return _buildMaterialButton(context);

    final colors = context.tpColors;
    final hasLabel = label != null && label!.isNotEmpty;
    final buttonHeight = (height ?? iosMinimumInteractiveDimension).clamp(
      iosMinimumInteractiveDimension,
      double.infinity,
    );
    final buttonWidth = width ?? (hasLabel ? double.infinity : buttonHeight);
    final primaryColor = CupertinoTheme.of(context).primaryColor;
    final foreground = switch (role) {
      AdaptiveButtonRole.prominent => colors.onBrand,
      AdaptiveButtonRole.destructive => colors.dangerRed,
      _ => colors.brandInk,
    };
    final background = switch (role) {
      AdaptiveButtonRole.prominent => primaryColor,
      AdaptiveButtonRole.standard => colors.opaqueBrandContainer,
      AdaptiveButtonRole.plain || AdaptiveButtonRole.destructive => null,
    };
    final enabled = onPressed != null && !loading;

    return Semantics(
      button: true,
      label: accessibilityLabel ?? label,
      enabled: enabled,
      child: Opacity(
        opacity: enabled || loading ? 1.0 : 0.45,
        child: TpPressScale(
          enabled: enabled,
          pressedScale: 0.97,
          child: SizedBox(
            width: buttonWidth,
            height: buttonHeight,
            child: CupertinoButton(
              color: background,
              disabledColor: background ?? Colors.transparent,
              pressedOpacity: background != null ? 0.62 : 0.40,
              minimumSize: const Size.square(iosMinimumInteractiveDimension),
              padding: EdgeInsets.symmetric(horizontal: hasLabel ? 16 : 0),
              borderRadius: BorderRadius.circular(TpTokens.radiusS),
              onPressed: enabled ? onPressed : null,
              child: _buildIosContent(context, foreground, hasLabel),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIosContent(
    BuildContext context,
    Color foreground,
    bool hasLabel,
  ) {
    if (loading) {
      return CupertinoActivityIndicator(color: foreground);
    }

    final symbol = Icon(
      cupertinoIconForSfSymbol(sfSymbol, fallback: icon),
      size: 20,
      color: foreground,
    );
    if (!hasLabel) return symbol;

    final text = Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          label!,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: CupertinoTheme.of(context).textTheme.actionTextStyle.copyWith(
                color: foreground,
                fontWeight: role == AdaptiveButtonRole.prominent
                    ? FontWeight.w600
                    : FontWeight.w400,
              ),
        ),
        if (subtitle case final subtitle? when subtitle.isNotEmpty)
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: CupertinoTheme.of(context).textTheme.textStyle.copyWith(
                  color: foreground.withValues(alpha: 0.72),
                  fontSize: 12,
                ),
          ),
      ],
    );

    if (!showIosIcon) return text;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [symbol, const SizedBox(width: 8), Flexible(child: text)],
    );
  }

  Widget _buildMaterialButton(BuildContext context) {
    final colors = context.tpColors;
    final buttonLabel = label;
    final callback = loading ? null : onPressed;
    final enabled = onPressed != null && !loading;

    if (buttonLabel == null || buttonLabel.isEmpty) {
      final double boxSize = height ?? width ?? 40;
      if (loading) {
        final Color fg = switch (role) {
          AdaptiveButtonRole.prominent => colors.onBrand,
          AdaptiveButtonRole.destructive => colors.dangerRed,
          _ => colors.brandInk,
        };
        final Color bg = switch (role) {
          AdaptiveButtonRole.prominent => colors.brand,
          AdaptiveButtonRole.standard => colors.brandSoft,
          _ => Colors.transparent,
        };
        return SizedBox(
          width: width ?? boxSize,
          height: height ?? boxSize,
          child: DecoratedBox(
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            child: Center(
              child: TpCircularProgress(size: 18, strokeWidth: 2, color: fg),
            ),
          ),
        );
      }
      if (role == AdaptiveButtonRole.prominent) {
        final Color bg = colors.brand;
        final Color fg = colors.onBrand;
        final BorderRadius radius = BorderRadius.circular(TpTokens.radiusPill);
        Widget btn = TpRipple(
          onTap: callback,
          color: fg,
          borderRadius: radius,
          pressedScale: 0.97,
          enabled: enabled,
          child: DecoratedBox(
            decoration: BoxDecoration(color: bg, borderRadius: radius),
            child: SizedBox(
              width: width ?? boxSize,
              height: height ?? boxSize,
              child: Center(child: Icon(icon, size: TpTokens.iconM, color: fg)),
            ),
          ),
        );
        if (accessibilityLabel != null && accessibilityLabel!.isNotEmpty) {
          btn = Semantics(
            button: true,
            enabled: enabled,
            label: accessibilityLabel,
            child: TpTooltip(message: accessibilityLabel!, child: btn),
          );
        }
        return Opacity(opacity: enabled ? 1 : 0.45, child: btn);
      }

      final Widget iconButton = TpIconButton(
        icon: icon,
        size: boxSize,
        variant: role == AdaptiveButtonRole.standard
            ? TpIconButtonVariant.tinted
            : TpIconButtonVariant.standard,
        color: role == AdaptiveButtonRole.destructive ? colors.dangerRed : null,
        tooltip: accessibilityLabel,
        semanticLabel: accessibilityLabel,
        onPressed: callback,
      );
      return width == null && height == null
          ? iconButton
          : SizedBox(width: width, height: height, child: iconButton);
    }

    final TpButtonVariant variant = switch (role) {
      AdaptiveButtonRole.prominent => TpButtonVariant.primary,
      AdaptiveButtonRole.standard => TpButtonVariant.secondary,
      AdaptiveButtonRole.plain ||
      AdaptiveButtonRole.destructive => TpButtonVariant.text,
    };
    final TpButtonSize size = height != null && height! <= 40
        ? TpButtonSize.small
        : height != null && height! <= 46
        ? TpButtonSize.medium
        : TpButtonSize.large;

    final Widget button = TpButton(
      label: buttonLabel,
      subtitle: subtitle,
      icon: icon,
      variant: variant,
      size: size,
      loading: loading,
      expand: width == null,
      foregroundColor: role == AdaptiveButtonRole.destructive
          ? colors.dangerRed
          : null,
      semanticLabel: accessibilityLabel ?? buttonLabel,
      onPressed: callback,
    );

    return width == null ? button : SizedBox(width: width, child: button);
  }
}
