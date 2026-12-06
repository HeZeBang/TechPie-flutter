import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('switch reports the inverted value and settles', (
    WidgetTester tester,
  ) async {
    bool? reported;
    await pumpComponent(
      tester,
      TpSwitch(value: false, onChanged: (bool value) => reported = value),
    );

    await tester.tap(find.byType(TpSwitch));
    await tester.pumpAndSettle();

    expect(reported, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hover halo is a circle centred on the thumb', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      TpSwitch(value: true, onChanged: (bool value) {}),
    );

    final Finder halo = find.descendant(
      of: find.byType(TpSwitch),
      matching: find.byKey(TpSwitch.haloKey),
    );
    expect(halo, findsNothing);

    final TestGesture mouse = await hoverOver(tester, find.byType(TpSwitch));
    expect(halo, findsOneWidget);

    final Rect control = tester.getRect(find.byType(TpSwitch));
    final Rect haloRect = tester.getRect(halo);
    // Thumb at the "on" end: 12 dp pad + 24 dp travel.
    expect(haloRect.center.dx, closeTo(control.left + 36, 0.5));
    expect(haloRect.center.dy, closeTo(control.center.dy, 0.5));
    expect(haloRect.width, closeTo(36, 0.5));
    // The halo stays inside the reserved box instead of being clipped.
    expect(haloRect.left, greaterThanOrEqualTo(control.left));
    expect(haloRect.right, lessThanOrEqualTo(control.right));

    await mouse.moveTo(const Offset(1, 1));
    await tester.pumpAndSettle();
    expect(halo, findsNothing);
  });

  testWidgets('pressing shows the same thumb halo without hovering', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      TpSwitch(value: false, onChanged: (bool value) {}),
    );

    final TestGesture press = await tester.startGesture(
      tester.getCenter(find.byType(TpSwitch)),
    );
    await tester.pump();
    expect(find.byKey(TpSwitch.haloKey), findsOneWidget);

    await press.up();
    await tester.pumpAndSettle();
    expect(find.byKey(TpSwitch.haloKey), findsNothing);
  });

  testWidgets('disabled switch has no hover tint', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      TpSwitch(value: true, enabled: false, onChanged: (bool value) {}),
    );

    await hoverOver(tester, find.byType(TpSwitch));

    expect(find.byKey(TpSwitch.haloKey), findsNothing);
  });

  testWidgets('disabled switch ignores taps', (WidgetTester tester) async {
    bool? reported;
    await pumpComponent(
      tester,
      TpSwitch(
        value: false,
        enabled: false,
        onChanged: (bool value) => reported = value,
      ),
    );

    await tester.tap(find.byType(TpSwitch));
    await tester.pumpAndSettle();

    expect(reported, isNull);
  });

  testWidgets('value changes animate to the new state', (
    WidgetTester tester,
  ) async {
    await pumpComponent(tester, const TpSwitch(value: false));
    expect(
      tester.getSemantics(find.byType(TpSwitch)).flagsCollection.isToggled,
      Tristate.isFalse,
    );

    await pumpComponent(tester, const TpSwitch(value: true));
    await tester.pumpAndSettle();

    expect(
      tester.getSemantics(find.byType(TpSwitch)).flagsCollection.isToggled,
      Tristate.isTrue,
    );
    expect(tester.takeException(), isNull);
  });
}
