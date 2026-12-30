import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:techpie/components/tp_icon_button.dart';
import 'package:techpie/theme/theme.dart';
import 'package:techpie/utils/glass.dart';
import 'package:techpie/utils/platform.dart';

/// AppBar with a fixed elevation, RepaintBoundary-isolated Gaussian blur
/// backdrop, PieUI circular glass leading/action button chrome, and a subtle
/// optical hairline separator + edge fade inspired by Telegram 12.4+.
class BlurredAppBar extends StatelessWidget implements PreferredSizeWidget {
  const BlurredAppBar({
    super.key,
    this.leading,
    this.automaticallyImplyLeading = true,
    this.title,
    this.actions,
    this.bottom,
    this.centerTitle,
    this.titleSpacing,
    this.leadingWidth,
    this.elevation = 0,
    this.blurSigma = 24,
    this.backgroundOpacity = 0.68,
    this.foregroundColor,
  });

  final Widget? leading;
  final bool automaticallyImplyLeading;
  final Widget? title;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;
  final bool? centerTitle;
  final double? titleSpacing;
  final double? leadingWidth;
  final double elevation;
  final double blurSigma;
  final double backgroundOpacity;
  final Color? foregroundColor;

  @override
  Size get preferredSize => Size.fromHeight(
        adaptiveTopBarHeight() + (bottom?.preferredSize.height ?? 0),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.tpColors;
    final appBarTheme = theme.appBarTheme;
    final baseColor = appBarTheme.backgroundColor ?? colors.surface;

    if (usesLegacyIosChrome()) {
      return AppBar(
        leading: leading,
        automaticallyImplyLeading: automaticallyImplyLeading,
        title: title,
        actions: actions,
        bottom: bottom,
        centerTitle: centerTitle,
        titleSpacing: titleSpacing,
        leadingWidth: leadingWidth,
        toolbarHeight: adaptiveTopBarHeight(),
        backgroundColor: baseColor,
        foregroundColor: foregroundColor,
        surfaceTintColor: Colors.transparent,
        elevation: elevation,
        scrolledUnderElevation: elevation,
        shadowColor: Colors.transparent,
      );
    }

    final bool canPop = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    final Widget? resolvedLeading = leading ??
        (automaticallyImplyLeading && canPop
            ? Center(
                child: TpIconButton(
                  icon: TpIcons.chevronLeft,
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: () => Navigator.maybePop(context),
                ),
              )
            : null);

    return RepaintBoundary(
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: TgGlass.strokeBottom(theme.brightness),
                  width: 0.5,
                ),
              ),
            ),
            child: TpIconButtonTheme(
              defaultVariant: TpIconButtonVariant.glass,
              child: AppBar(
                leading: resolvedLeading,
                automaticallyImplyLeading: false,
                title: title,
                actions: actions == null
                    ? null
                    : <Widget>[
                        ...actions!,
                        const SizedBox(width: TpTokens.space1),
                      ],
                bottom: bottom,
                centerTitle: centerTitle,
                titleSpacing: titleSpacing,
                leadingWidth: leadingWidth,
                toolbarHeight: adaptiveTopBarHeight(),
                backgroundColor: baseColor.withValues(alpha: backgroundOpacity),
                foregroundColor: foregroundColor,
                surfaceTintColor: Colors.transparent,
                elevation: elevation,
                scrolledUnderElevation: elevation,
                shadowColor: theme.colorScheme.shadow,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
