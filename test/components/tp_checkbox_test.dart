import 'dart:ui' show CheckedState;

import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('tap reports the flipped value', (WidgetTester tester) async {
    bool? reported;
    await pumpComponent(
      tester,
      TpCheckbox(
        value: false,
        onChanged: (bool value) => reported = value,
      ),
    );

    await tester.tap(find.byType(TpCheckbox));
    await tester.pumpAndSettle();

    expect(reported, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('checked state is exposed and animates to the new value', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await pumpComponent(tester, const TpCheckbox(value: false));
    expect(
      tester.getSemantics(find.byType(TpCheckbox)).flagsCollection.isChecked,
      CheckedState.isFalse,
    );

    await pumpComponent(tester, const TpCheckbox(value: true));
    await tester.pumpAndSettle();

    expect(
      tester.getSemantics(find.byType(TpCheckbox)).flagsCollection.isChecked,
      CheckedState.isTrue,
    );
    expect(tester.takeException(), isNull);
    handle.dispose();
  });

  testWidgets('hover tints the checkbox on desktop', (WidgetTester tester) async {
    await pumpComponent(
      tester,
      TpCheckbox(value: false, onChanged: (bool value) {}),
    );

    final Finder tint = find.descendant(
      of: find.byType(TpCheckbox),
      matching: find.byKey(TpHover.hoverKey),
    );
    expect(tint, findsNothing);

    final TestGesture mouse = await hoverOver(
      tester,
      find.byType(TpCheckbox),
    );
    expect(tint, findsOneWidget);

    await mouse.moveTo(const Offset(1, 1));
    await tester.pumpAndSettle();
    expect(tint, findsNothing);
  });

  testWidgets('disabled checkbox has no hover tint', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      TpCheckbox(
        value: false,
        enabled: false,
        onChanged: (bool value) {},
      ),
    );

    await hoverOver(tester, find.byType(TpCheckbox));

    expect(
      find.descendant(
        of: find.byType(TpCheckbox),
        matching: find.byKey(TpHover.hoverKey),
      ),
      findsNothing,
    );
  });

  testWidgets('disabled checkbox ignores taps', (WidgetTester tester) async {
    bool? reported;
    await pumpComponent(
      tester,
      TpCheckbox(
        value: false,
        enabled: false,
        onChanged: (bool value) => reported = value,
      ),
    );

    await tester.tap(find.byType(TpCheckbox));
    await tester.pumpAndSettle();

    expect(reported, isNull);
  });
}
