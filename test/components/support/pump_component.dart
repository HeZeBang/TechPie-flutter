import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pumps a single components atom inside the minimum Material scaffolding the
/// atoms expect, on a fixed surface so overflow and press geometry are stable.
Future<void> pumpComponent(
  WidgetTester tester,
  Widget child, {
  Size surface = const Size(420, 700),
}) async {
  await tester.binding.setSurfaceSize(surface);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: child,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// Moves a synthetic mouse pointer onto [finder] and settles the hover
/// animation. The pointer is removed automatically at test teardown.
Future<TestGesture> hoverOver(WidgetTester tester, Finder finder) async {
  final TestGesture mouse = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
  );
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  await mouse.moveTo(tester.getCenter(finder));
  await tester.pumpAndSettle();
  return mouse;
}
