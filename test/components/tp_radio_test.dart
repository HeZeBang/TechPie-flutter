import 'dart:ui' show CheckedState;

import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('selecting an unselected radio reports true', (
    WidgetTester tester,
  ) async {
    bool? reported;
    await pumpComponent(
      tester,
      TpRadio(value: false, onChanged: (bool value) => reported = value),
    );

    await tester.tap(find.byType(TpRadio));
    await tester.pumpAndSettle();

    expect(reported, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('already selected radio reports nothing', (
    WidgetTester tester,
  ) async {
    bool? reported;
    await pumpComponent(
      tester,
      TpRadio(value: true, onChanged: (bool value) => reported = value),
    );

    await tester.tap(find.byType(TpRadio));
    await tester.pumpAndSettle();

    expect(reported, isNull);
  });

  testWidgets('selection is exposed to semantics and animates', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await pumpComponent(tester, const TpRadio(value: false));
    expect(
      tester.getSemantics(find.byType(TpRadio)).flagsCollection.isChecked,
      CheckedState.isFalse,
    );

    await pumpComponent(tester, const TpRadio(value: true));
    await tester.pumpAndSettle();

    expect(
      tester.getSemantics(find.byType(TpRadio)).flagsCollection.isChecked,
      CheckedState.isTrue,
    );
    expect(tester.takeException(), isNull);
    handle.dispose();
  });

  testWidgets('hover tints the radio on desktop', (WidgetTester tester) async {
    await pumpComponent(
      tester,
      TpRadio(value: false, onChanged: (bool value) {}),
    );

    final Finder tint = find.descendant(
      of: find.byType(TpRadio),
      matching: find.byKey(TpHover.hoverKey),
    );
    expect(tint, findsNothing);

    final TestGesture mouse = await hoverOver(tester, find.byType(TpRadio));
    expect(tint, findsOneWidget);

    await mouse.moveTo(const Offset(1, 1));
    await tester.pumpAndSettle();
    expect(tint, findsNothing);
  });

  testWidgets('disabled radio ignores taps', (WidgetTester tester) async {
    bool? reported;
    await pumpComponent(
      tester,
      TpRadio(
        value: false,
        enabled: false,
        onChanged: (bool value) => reported = value,
      ),
    );

    await tester.tap(find.byType(TpRadio));
    await tester.pumpAndSettle();

    expect(reported, isNull);
  });
}
