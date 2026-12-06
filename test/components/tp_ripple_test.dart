import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('tap fires the callback and the wave enters then leaves', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpRipple(
        onTap: () => taps++,
        borderRadius: BorderRadius.circular(8),
        child: const SizedBox(
          width: 140,
          height: 56,
          child: Center(child: Text('点我')),
        ),
      ),
    );

    final TestGesture gesture = await tester.startGesture(
      tester.getCenter(find.text('点我')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byKey(TpRipple.rippleKey), findsOneWidget);

    await gesture.up();
    await tester.pumpAndSettle();

    expect(taps, 1);
    expect(find.byKey(TpRipple.rippleKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled ripple draws no wave and reports no tap', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpRipple(
        enabled: false,
        onTap: () => taps++,
        child: const SizedBox(
          width: 140,
          height: 56,
          child: Center(child: Text('点我')),
        ),
      ),
    );

    final TestGesture gesture = await tester.startGesture(
      tester.getCenter(find.text('点我')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byKey(TpRipple.rippleKey), findsNothing);
    await gesture.up();
    await tester.pumpAndSettle();

    expect(taps, 0);
  });

  testWidgets('dragging past touch slop fades the wave out', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpRipple(
        onTap: () => taps++,
        child: const SizedBox(
          width: 160,
          height: 56,
          child: Center(child: Text('可拖动')),
        ),
      ),
    );

    final TestGesture gesture = await tester.startGesture(
      tester.getCenter(find.text('可拖动')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    await gesture.moveBy(const Offset(0, 60));
    await tester.pump();
    // Cancelling is a fade, not a hard cut.
    expect(find.byKey(TpRipple.rippleKey), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byKey(TpRipple.rippleKey), findsOneWidget);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(TpRipple.rippleKey), findsNothing);
    expect(taps, 0);
  });

  testWidgets('mouse hover tints the target and shows a click cursor', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      TpRipple(
        onTap: () {},
        child: const SizedBox(
          width: 140,
          height: 56,
          child: Center(child: Text('悬停')),
        ),
      ),
    );

    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    expect(find.byKey(TpRipple.hoverKey), findsNothing);

    await mouse.moveTo(tester.getCenter(find.byType(TpRipple)));
    await tester.pumpAndSettle();

    expect(find.byKey(TpRipple.hoverKey), findsOneWidget);
    final MouseRegion region = tester.widget<MouseRegion>(
      find
          .descendant(
            of: find.byType(TpRipple),
            matching: find.byType(MouseRegion),
          )
          .first,
    );
    expect(region.cursor, SystemMouseCursors.click);

    await mouse.moveTo(const Offset(1, 1));
    await tester.pumpAndSettle();
    expect(find.byKey(TpRipple.hoverKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled ripple has no hover feedback', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const TpRipple(
        enabled: false,
        child: SizedBox(
          width: 140,
          height: 56,
          child: Center(child: Text('禁用')),
        ),
      ),
    );

    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(TpRipple)));
    await tester.pumpAndSettle();

    expect(find.byKey(TpRipple.hoverKey), findsNothing);
  });
}
