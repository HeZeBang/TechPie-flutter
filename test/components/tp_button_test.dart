import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('primary button fires its action and settles', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpButton(label: '保存', onPressed: () => taps++),
    );

    expect(find.text('保存'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled button ignores taps and dims', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(tester, const TpButton(label: '保存'));

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(taps, 0);
    final AnimatedOpacity opacity = tester.widget<AnimatedOpacity>(
      find.byType(AnimatedOpacity),
    );
    expect(opacity.opacity, lessThan(1));
  });

  testWidgets('loading swaps the label for a spinner and blocks taps', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpButton(label: '保存', loading: true, onPressed: () => taps++),
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('保存'), findsNothing);

    await tester.tap(find.byType(TpButton));
    await tester.pump(const Duration(milliseconds: 300));

    expect(taps, 0);
    expect(tester.takeException(), isNull);
  });
}
