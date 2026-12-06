import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_icons.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('icon button fires its action', (WidgetTester tester) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpIconButton(icon: TpIcons.settings, onPressed: () => taps++),
    );

    await tester.tap(find.byIcon(TpIcons.settings));
    await tester.pumpAndSettle();

    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled icon button ignores taps and dims', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      const TpIconButton(icon: TpIcons.share),
    );

    await tester.tap(find.byIcon(TpIcons.share));
    await tester.pumpAndSettle();

    expect(taps, 0);
    final Opacity opacity = tester.widget<Opacity>(find.byType(Opacity));
    expect(opacity.opacity, lessThan(1));
  });

  testWidgets('selected state keeps the action live', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpIconButton(
        icon: TpIcons.star,
        selected: true,
        onPressed: () => taps++,
      ),
    );

    await tester.tap(find.byIcon(TpIcons.star));
    await tester.pumpAndSettle();

    expect(taps, 1);
  });
}
