import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('selecting a segment reports its index and settles', (
    WidgetTester tester,
  ) async {
    int? reported;
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: TpSegmentedControl(
          value: 0,
          segments: const <String>['全部', '进行中', '已结束'],
          onChanged: (int index) => reported = index,
        ),
      ),
    );

    await tester.tap(find.text('已结束'));
    // Drain AppHaptics.play's 300ms platform channel timeout timer.
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    expect(reported, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled control ignores taps', (WidgetTester tester) async {
    int? reported;
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: TpSegmentedControl(
          value: 0,
          enabled: false,
          segments: const <String>['全部', '进行中'],
          onChanged: (int index) => reported = index,
        ),
      ),
    );

    await tester.tap(find.text('进行中'));
    await tester.pumpAndSettle();

    expect(reported, isNull);
  });

  testWidgets('value changes animate the thumb to the new segment', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const SizedBox(
        width: 360,
        child: TpSegmentedControl(
          value: 0,
          segments: <String>['全部', '进行中', '已结束'],
          onChanged: _ignore,
        ),
      ),
    );

    await pumpComponent(
      tester,
      const SizedBox(
        width: 360,
        child: TpSegmentedControl(
          value: 2,
          segments: <String>['全部', '进行中', '已结束'],
          onChanged: _ignore,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}

void _ignore(int _) {}
