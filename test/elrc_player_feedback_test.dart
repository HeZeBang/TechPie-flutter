import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/services/elrc_player_levels.dart';
import 'package:techpie/utils/haptics.dart';
import 'package:techpie/widgets/elrc_player_feedback.dart';

void main() {
  test('a burst clamps to the actual end and resets count on direction change', () {
    ElrcSkip? next(ElrcSkip? previous, int direction) => ElrcSkip.next(
          previous: previous,
          direction: direction,
          step: 10,
          position: const Duration(seconds: 25),
          duration: const Duration(seconds: 42),
        );
    final first = next(null, 1)!;
    final edge = next(first, 1)!;
    expect(edge.target.inSeconds, 42);
    expect(edge.count, 2);
    expect(edge.seconds, 17);
    expect(next(edge, 1), isNull);
    final reverse = next(edge, -1)!;
    expect(reverse.count, 1);
    expect(reverse.target.inSeconds, 32);
    expect(reverse.seconds, 10);
  });

  testWidgets(
    'skip pulses use four progressive levels and never exceed the medium cap',
    (tester) async {
      const channel = MethodChannel('techpie/feedback');
      final amplitudes = <double>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map<Object?, Object?>;
        expect(args['id'], 'recordingSkip');
        expect(args['sound'], false);
        final pulse = (args['pulses'] as List<Object?>).single as Map<Object?, Object?>;
        amplitudes.add(pulse['intensity']! as double);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      for (var count = 1; count <= 6; count++) {
        await AppHaptics.recordingSkip(count);
      }
      expect(amplitudes, [.30, .50, .65, .78, .78, .78]);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets('missing native bridge uses bounded platform feedback', (tester) async {
    final calls = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    const feedback = MethodChannel('techpie/feedback');
    messenger.setMockMethodCallHandler(feedback, (_) async => throw MissingPluginException());
    addTearDown(() => messenger.setMockMethodCallHandler(feedback, null));
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await AppHaptics.recordingSkip(1);
    await AppHaptics.recordingSkip(2);
    await AppHaptics.recordingSkip(12);
    expect(calls, [
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.mediumImpact',
    ]);
  });

  testWidgets('reduced motion keeps directional feedback, feather and progress without a ticker',
      (tester) async {
    final key = GlobalKey();
    final skip = ElrcSkip.next(
      previous: null,
      direction: -1,
      step: 10,
      position: const Duration(seconds: 30),
      duration: const Duration(seconds: 100),
    )!;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 400,
                height: 200,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: Colors.white),
                    const Positioned(
                      left: 0,
                      right: 0,
                      top: 36,
                      height: 4,
                      child: ColoredBox(color: Colors.black),
                    ),
                    for (final x in [13.0, 213.0])
                      Positioned(
                        left: x,
                        width: 4,
                        top: 0,
                        bottom: 0,
                        child: const ColoredBox(color: Colors.black),
                      ),
                    ElrcSkipOverlay(skip: skip, duration: const Duration(seconds: 100)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.text('−10 秒'), findsOneWidget);
    expect(find.text('→ 00:20'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, .2);
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final bytes = await tester.runAsync(() async {
      final image = await boundary.toImage();
      try {
        return await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      } finally {
        image.dispose();
      }
    });
    int red(int x, int y) => bytes!.getUint8((400 * y + x) * 4);
    // The edge stripe is blurred. A stripe beyond the 44% band stays crisp.
    expect(red(15, 10), greaterThan(35));
    expect(red(15, 10), lessThan(170));
    expect(red(130, 10), greaterThan(red(45, 10)));
    expect(red(170, 10), greaterThan(red(130, 10)));
    expect(red(215, 10), 0);
    expect(red(220, 10), 255);
    // Normalize the line against the white field to measure blur independently
    // of the dark tint. Disjoint filters leave jumps at their shared edges.
    double softness(int x) => red(x, 38) / red(x, 10);
    expect(softness(45), greaterThan(softness(100)));
    expect(softness(100), greaterThan(softness(140)));
    expect(softness(175), lessThan(.02));
    for (var x = 45; x < 176; x++) {
      expect((softness(x) - softness(x + 1)).abs(), lessThan(.04), reason: 'x = $x');
    }
    final origin = tester.getTopLeft(find.byKey(const ValueKey('elrc-rewind'))) -
        tester.getTopLeft(find.byKey(key));
    // At the top of a left-facing triangle the wide end is on the right.
    expect(
      red(origin.dx.round() + 12, origin.dy.round() + 2),
      greaterThan(red(origin.dx.round() + 2, origin.dy.round() + 2)),
    );
  });

  testWidgets('frosted HUD distinguishes system volume, brightness and temporary speed',
      (tester) async {
    Future<void> show(ElrcPlayerHud hud) =>
        tester.pumpWidget(MaterialApp(home: Center(child: hud)));
    await show(const ElrcPlayerHud(level: (ElrcLevel.volume, .82)));
    expect(find.text('82%'), findsOneWidget);
    expect(find.bySemanticsLabel('系统音量'), findsOneWidget);
    await show(const ElrcPlayerHud(level: (ElrcLevel.brightness, .13)));
    expect(find.text('13%'), findsOneWidget);
    expect(find.bySemanticsLabel('亮度'), findsOneWidget);
    await show(const ElrcPlayerHud(holdSpeed: 2));
    expect(find.text('2.0× 临时倍速播放中'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);
  });
}
