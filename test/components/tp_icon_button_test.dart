import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_icons.dart';
import 'package:techpie/theme/tp_tokens.dart';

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

  testWidgets('all icon button variants use circular pill radius', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TpIconButton(
            icon: TpIcons.bell,
            variant: TpIconButtonVariant.standard,
            onPressed: () {},
          ),
          TpIconButton(
            icon: TpIcons.star,
            variant: TpIconButtonVariant.tinted,
            onPressed: () {},
          ),
          TpIconButton(
            icon: TpIcons.sparkles,
            variant: TpIconButtonVariant.glass,
            onPressed: () {},
          ),
        ],
      ),
    );

    final Iterable<TpRipple> ripples = tester.widgetList<TpRipple>(
      find.byType(TpRipple),
    );
    expect(ripples, hasLength(3));
    for (final TpRipple ripple in ripples) {
      expect(ripple.borderRadius, BorderRadius.circular(TpTokens.radiusPill));
    }
  });
}
