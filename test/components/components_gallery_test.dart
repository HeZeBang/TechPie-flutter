import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/components/gallery/components_gallery_page.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('gallery renders every atom without overflow', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const ComponentsGalleryPage(),
      surface: const Size(600, 2600),
    );

    expect(find.text('组件库'), findsOneWidget);
    expect(find.byType(TpButton), findsWidgets);
    expect(find.byType(TpIconButton), findsWidgets);
    expect(find.byType(TpCell), findsWidgets);
    expect(find.byType(TpSectionHeader), findsWidgets);
    expect(find.byType(TpSwitch), findsOneWidget);
    expect(find.byType(TpCheckbox), findsOneWidget);
    expect(find.byType(TpRadio), findsOneWidget);
    expect(find.byType(TpTextField), findsWidgets);
    expect(find.byType(TpAvatar), findsWidgets);
    expect(find.byType(TpBadge), findsWidgets);
    expect(find.byType(TpCountBadge), findsWidgets);
    expect(find.byType(TpRipple), findsWidgets);
    expect(find.byType(TpSegmentedControl), findsOneWidget);
    expect(find.byType(TpPopupMenuButton), findsOneWidget);
    expect(find.byType(TpTabStrip), findsNWidgets(2));

    await tester.tap(find.text('打开对话框'));
    await tester.pumpAndSettle();
    expect(find.byType(TpDialog), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(TpDialog), findsNothing);

    expect(tester.takeException(), isNull);
  });
}
