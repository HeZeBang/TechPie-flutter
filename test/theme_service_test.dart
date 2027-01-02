import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/theme/tp_colors.dart';
import 'package:techpie/theme/tp_tokens.dart';

void main() {
  test('all platforms default to TechRed with grouped neutral surfaces',
      () async {
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();

      debugDefaultTargetPlatformOverride = platform;
      try {
        final themeService = ThemeService(StorageService(preferences));
        expect(themeService.colorScheme, AppColorScheme.techRed);
        expect(themeService.supportsColorSchemeSelection, isTrue);

        final light = themeService.lightTheme;
        final lightTp = light.extension<TpColors>()!;
        expect(light.colorScheme.primary, TpTokens.techRedLight);
        expect(light.scaffoldBackgroundColor, TpTokens.lightCanvas);
        expect(lightTp.canvas, TpTokens.lightCanvas);
        expect(lightTp.surface, TpTokens.lightSurface);
        expect(lightTp.border, Colors.transparent);
        expect(lightTp.brand, TpTokens.techRedLight);

        final dark = themeService.darkTheme;
        final darkTp = dark.extension<TpColors>()!;
        expect(dark.colorScheme.primary, TpTokens.techRedDark);
        expect(dark.scaffoldBackgroundColor, TpTokens.darkCanvas);
        expect(darkTp.canvas, TpTokens.darkCanvas);
        expect(darkTp.surface, TpTokens.darkSurface);
        expect(darkTp.border, Colors.transparent);
        expect(darkTp.divider, TpTokens.darkBorder);
        expect(darkTp.brand, TpTokens.techRedDark);
        final darkCardShape = dark.cardTheme.shape! as RoundedRectangleBorder;
        expect(darkCardShape.side, BorderSide.none);
        // Non-cell chrome surfaces keep crisp hairline borders in Dark mode.
        final darkPopupShape =
            dark.popupMenuTheme.shape! as RoundedRectangleBorder;
        expect(darkPopupShape.side.color, TpTokens.darkBorder);
        final darkSnackShape =
            dark.snackBarTheme.shape! as RoundedRectangleBorder;
        expect(darkSnackShape.side.color, TpTokens.darkBorder);
        final darkDialogShape =
            dark.dialogTheme.shape! as RoundedRectangleBorder;
        expect(darkDialogShape.side.color, TpTokens.darkBorder);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }
  });

  test('iOS can opt into System Blue without altering neutral surfaces',
      () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final themeService = ThemeService(StorageService(preferences));
      expect(themeService.usesIosSystemAccent, isTrue);
      expect(themeService.systemDynamicColorAvailable, isTrue);

      await themeService.setColorScheme(AppColorScheme.system);

      final light = themeService.lightTheme;
      final lightTp = light.extension<TpColors>()!;
      expect(light.colorScheme.primary, TpTokens.iosBlueLight);
      expect(lightTp.brand, TpTokens.iosBlueLight);
      expect(lightTp.canvas, TpTokens.lightCanvas);
      expect(lightTp.surface, TpTokens.lightSurface);

      final dark = themeService.darkTheme;
      final darkTp = dark.extension<TpColors>()!;
      expect(dark.colorScheme.primary, TpTokens.iosBlueDark);
      expect(darkTp.brand, TpTokens.iosBlueDark);
      expect(darkTp.canvas, TpTokens.darkCanvas);
      expect(darkTp.surface, TpTokens.darkSurface);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test(
      'Android dynamic accent only changes brand roles and keeps neutral surfaces',
      () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final themeService = ThemeService(StorageService(preferences));
      final dynamicLight = ColorScheme.fromSeed(
        seedColor: const Color(0xFF2E7D32),
        brightness: Brightness.light,
      );
      final dynamicDark = ColorScheme.fromSeed(
        seedColor: const Color(0xFF2E7D32),
        brightness: Brightness.dark,
      );
      themeService.updateSystemSchemes(dynamicLight, dynamicDark);
      await themeService.setColorScheme(AppColorScheme.system);

      final light = themeService.lightTheme;
      final lightTp = light.extension<TpColors>()!;
      expect(light.colorScheme.primary, dynamicLight.primary);
      expect(lightTp.brand, dynamicLight.primary);
      expect(lightTp.canvas, TpTokens.lightCanvas);
      expect(lightTp.surface, TpTokens.lightSurface);

      final dark = themeService.darkTheme;
      final darkTp = dark.extension<TpColors>()!;
      expect(dark.colorScheme.primary, dynamicDark.primary);
      expect(darkTp.brand, dynamicDark.primary);
      expect(darkTp.canvas, TpTokens.darkCanvas);
      expect(darkTp.surface, TpTokens.darkSurface);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('AMOLED dark mode uses pure black canvas and pure black cards with border',
      () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    final themeService = ThemeService(StorageService(preferences));
    await themeService.setMode(AppThemeMode.amoled);

    final amoled = themeService.darkTheme;
    final tp = amoled.extension<TpColors>()!;
    expect(tp.isAmoled, isTrue);
    expect(TpTokens.amoledCanvas, Colors.black);
    expect(TpTokens.amoledSurface, Colors.black);
    expect(amoled.scaffoldBackgroundColor, Colors.black);
    expect(amoled.appBarTheme.backgroundColor, Colors.black);
    expect(tp.canvas, Colors.black);
    expect(tp.surface, Colors.black);
    expect(tp.surfaceSubtle, TpTokens.amoledSurfaceSubtle);
    expect(tp.border, TpTokens.amoledBorder);
    expect(tp.border, isNot(Colors.transparent));
    final amoledCardShape = amoled.cardTheme.shape! as RoundedRectangleBorder;
    expect(amoledCardShape.side.color, TpTokens.amoledBorder);
  });

  test('TpColors copyWith and lerp behave consistently', () {
    final light = TpColors.light();
    final dark = TpColors.dark();

    final custom = light.copyWith(brand: TpTokens.iosBlueLight);
    expect(custom.brand, TpTokens.iosBlueLight);
    expect(custom.canvas, light.canvas);
    expect(custom, isNot(equals(light)));

    expect(light.lerp(dark, 0), light);
    expect(light.lerp(dark, 1), dark);
    final mid = light.lerp(dark, 0.5);
    expect(mid.canvas, Color.lerp(light.canvas, dark.canvas, 0.5));
    expect(mid.brand, Color.lerp(light.brand, dark.brand, 0.5));
  });

  test('ColorScheme has zero M2 purple/teal leaks, opaque containers & full TechRed wiring',
      () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService(await SharedPreferences.getInstance());
    final themeService = ThemeService(storage);

    double contrastRatio(Color fg, Color bg) {
      final l1 = fg.computeLuminance();
      final l2 = bg.computeLuminance();
      final hi = l1 > l2 ? l1 : l2;
      final lo = l1 > l2 ? l2 : l1;
      return (hi + 0.05) / (lo + 0.05);
    }

    for (final mode in [
      AppThemeMode.light,
      AppThemeMode.dark,
      AppThemeMode.amoled,
    ]) {
      await themeService.setMode(mode);
      final theme =
          mode == AppThemeMode.light ? themeService.lightTheme : themeService.darkTheme;
      final tp = theme.extension<TpColors>()!;
      final cs = theme.colorScheme;

      // No M2 purple/teal leaks.
      for (final role in [
        cs.primaryFixed,
        cs.primaryFixedDim,
        cs.secondaryFixed,
        cs.secondaryFixedDim,
        cs.tertiaryFixed,
        cs.tertiaryFixedDim,
      ]) {
        expect(role, isNot(const Color(0xFF6200EE)));
        expect(role, isNot(const Color(0xFFBB86FC)));
        expect(role, isNot(const Color(0xFF03DAC6)));
      }

      // Container roles must be fully opaque and distinct from light canvas.
      expect(cs.primaryContainer.a, 1.0);
      expect(cs.secondaryContainer.a, 1.0);
      expect(cs.tertiaryContainer.a, 1.0);
      expect(cs.errorContainer.a, 1.0);
      expect(cs.secondaryContainer, isNot(tp.canvas));

      // Legacy & Cupertino wiring.
      expect(theme.primaryColor, tp.brand);
      expect(theme.canvasColor, tp.surface);
      expect(theme.cupertinoOverrideTheme?.applyThemeToAll, isTrue);
      expect(theme.cupertinoOverrideTheme?.primaryColor, tp.brand);

      // Light bottom glass relies on surfaceContainerLowest == white surface.
      if (!tp.isDark) {
        expect(cs.surfaceContainerLowest, TpTokens.lightSurface);
      }

      // WCAG AA legibility for brandInk, semantic text, muted text, and inversePrimary.
      expect(contrastRatio(tp.brandInk, tp.surface), greaterThanOrEqualTo(4.5));
      expect(
        contrastRatio(tp.brandInk, tp.opaqueBrandContainer),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrastRatio(tp.successGreen, tp.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrastRatio(tp.warningAmber, tp.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrastRatio(tp.textMuted, tp.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrastRatio(cs.inversePrimary, cs.inverseSurface),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  test(
      'migrateLegacyDefaultColorScheme upgrades legacy system default once while preserving subsequent choices',
      () async {
    SharedPreferences.setMockInitialValues({'color_scheme': 'system'});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);

    await storage.migrateLegacyDefaultColorScheme();
    expect(storage.colorScheme, 'techRed');
    expect(ThemeService(storage).colorScheme, AppColorScheme.techRed);

    await storage.setColorScheme(AppColorScheme.system.name);
    await storage.migrateLegacyDefaultColorScheme();
    expect(storage.colorScheme, 'system');
    expect(ThemeService(storage).colorScheme, AppColorScheme.system);
  });

  test('colorSchemeLabel and previewColorForScheme match platform accents',
      () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService(await SharedPreferences.getInstance());

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final iosTheme = ThemeService(storage);
      expect(iosTheme.colorSchemeLabel(AppColorScheme.techRed), '科技红 · TechRed');
      expect(iosTheme.colorSchemeLabel(AppColorScheme.system), '系统蓝');
      expect(
        iosTheme.previewColorForScheme(AppColorScheme.techRed, Brightness.light),
        TpTokens.techRedLight,
      );
      expect(
        iosTheme.previewColorForScheme(AppColorScheme.system, Brightness.light),
        TpTokens.iosBlueLight,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final androidTheme = ThemeService(storage);
      expect(androidTheme.colorSchemeLabel(AppColorScheme.system), '跟随系统');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test(
      'ShanghaiTech institute presets preserve neutral surfaces, persist cleanly, and meet WCAG AA contrast',
      () async {
    double contrastRatio(Color a, Color b) {
      final l1 = a.computeLuminance();
      final l2 = b.computeLuminance();
      return l1 > l2 ? (l1 + 0.05) / (l2 + 0.05) : (l2 + 0.05) / (l1 + 0.05);
    }

    SharedPreferences.setMockInitialValues({});
    final storage = StorageService(await SharedPreferences.getInstance());
    final themeService = ThemeService(storage);

    final expectedPresets = <(AppColorScheme, String, Color, Color)>[
      (AppColorScheme.sistBlue, '信息蓝 · SIST', TpTokens.sistBlueLight, TpTokens.sistBlueDark),
      (AppColorScheme.spstGreen, '物质绿 · SPST', TpTokens.spstGreenLight, TpTokens.spstGreenDark),
      (AppColorScheme.slstOrange, '生命橙 · SLST', TpTokens.slstOrangeLight, TpTokens.slstOrangeDark),
      (AppColorScheme.semPurple, '创管紫 · SEM', TpTokens.semPurpleLight, TpTokens.semPurpleDark),
      (AppColorScheme.scaMono, '创艺素 · SCA', TpTokens.scaMonoLight, TpTokens.scaMonoDark),
      (AppColorScheme.bmeIndigo, '医工靛 · BME', TpTokens.bmeIndigoLight, TpTokens.bmeIndigoDark),
      (AppColorScheme.ihMagenta, '人文梅 · IH', TpTokens.ihMagentaLight, TpTokens.ihMagentaDark),
      (AppColorScheme.imsViolet, '数所紫 · IMS', TpTokens.imsVioletLight, TpTokens.imsVioletDark),
    ];

    for (final (scheme, label, lightBrand, darkBrand) in expectedPresets) {
      expect(themeService.colorSchemeLabel(scheme), label);
      expect(
        themeService.previewColorForScheme(scheme, Brightness.light),
        lightBrand,
      );
      expect(
        themeService.previewColorForScheme(scheme, Brightness.dark),
        darkBrand,
      );

      await themeService.setColorScheme(scheme);
      expect(storage.colorScheme, scheme.name);
      expect(ThemeService(storage).colorScheme, scheme);

      await themeService.setMode(AppThemeMode.light);
      final lightTp = themeService.lightTheme.extension<TpColors>()!;
      expect(lightTp.brand, lightBrand);
      expect(lightTp.canvas, TpTokens.lightCanvas);
      expect(lightTp.surface, TpTokens.lightSurface);
      expect(
        contrastRatio(lightTp.brandInk, lightTp.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrastRatio(lightTp.brandInk, lightTp.opaqueBrandContainer),
        greaterThanOrEqualTo(4.5),
      );

      await themeService.setMode(AppThemeMode.dark);
      final darkTp = themeService.darkTheme.extension<TpColors>()!;
      expect(darkTp.brand, darkBrand);
      expect(darkTp.canvas, TpTokens.darkCanvas);
      expect(darkTp.surface, TpTokens.darkSurface);
      expect(
        contrastRatio(darkTp.brandInk, darkTp.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrastRatio(darkTp.brandInk, darkTp.opaqueBrandContainer),
        greaterThanOrEqualTo(4.5),
      );

      await themeService.setMode(AppThemeMode.amoled);
      final amoledTp = themeService.darkTheme.extension<TpColors>()!;
      expect(amoledTp.brand, darkBrand);
      expect(amoledTp.canvas, TpTokens.amoledCanvas);
      expect(amoledTp.surface, TpTokens.amoledSurface);
      expect(
        contrastRatio(amoledTp.brandInk, amoledTp.surface),
        greaterThanOrEqualTo(4.5),
      );
    }
  });
}
