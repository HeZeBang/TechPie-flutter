import 'package:flutter/material.dart';

import '../../theme/tp_colors.dart';
import 'components_gallery_page.dart';

/// Debug-only preview entry for the components atoms.
///
/// `flutter run -t lib/components/gallery/gallery_main.dart`
///
/// Deliberately isolated from `lib/main.dart`: no router, no service bootstrap,
/// no shared preferences, so the gallery never ships with the app shell.
void main() {
  runApp(const _GalleryApp());
}

class _GalleryApp extends StatelessWidget {
  const _GalleryApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TechPie Components',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: _theme(TpColors.light()),
      darkTheme: _theme(TpColors.dark()),
      home: const ComponentsGalleryPage(),
    );
  }

  ThemeData _theme(TpColors colors) => ThemeData(
    brightness: colors.brightness,
    colorScheme: colors.toColorScheme(),
    useMaterial3: true,
    scaffoldBackgroundColor: colors.canvas,
    extensions: <ThemeExtension<dynamic>>[colors],
  );
}
