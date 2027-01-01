import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/services/elrc_player_levels.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const screen = MethodChannel('github.com/aaassseee/screen_brightness');
  const media = MethodChannel('techpie/player_fullscreen');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];
  var brightness = .72;
  var volume = .4;
  var priorOverride = false;

  setUp(() {
    brightness = .72;
    volume = .4;
    priorOverride = false;
    calls.clear();
    messenger.setMockMethodCallHandler(screen, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getApplicationScreenBrightness':
          return brightness;
        case 'hasApplicationScreenBrightnessChanged':
          return priorOverride;
        case 'isAnimate':
          return true;
        case 'setAnimate':
          calls.add('${(call.arguments as Map<Object?, Object?>)['isAnimate']}');
        case 'setApplicationScreenBrightness':
          brightness = (call.arguments as Map<Object?, Object?>)['brightness'] as double;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(media, (call) async {
      calls.add(call.method);
      if (call.method == 'setMediaVolume') {
        volume = ((call.arguments as double) * 10).round() / 10;
      }
      return volume;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(screen, null);
    messenger.setMockMethodCallHandler(media, null);
  });

  testWidgets(
    'entry and resume do not write levels, dragging re-reads hardware and reports native steps',
    (tester) async {
      final levels = ElrcPlayerLevels();
      await levels.refresh();
      expect(levels.brightness, .72);
      expect(levels.volume, .4);
      await levels.refresh();
      expect(calls.where((m) => m.startsWith('set')), isEmpty);

      volume = .6;
      final actual = <double?>[];
      levels.begin(ElrcLevel.volume, (_, value) => actual.add(value));
      levels.update(.19);
      await levels.finish();
      expect(actual, [.8]);
      expect(volume, .8);
      await levels.close();
      expect(calls.where((m) => m == 'setMediaVolume'), hasLength(1));
      expect(calls, isNot(contains('resetApplicationScreenBrightness')));
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android}),
  );

  testWidgets(
    'the first iOS drag waits for real brightness, skips animation and restores on close',
    (tester) async {
      final levels = ElrcPlayerLevels();
      final actual = <double?>[];
      levels.begin(ElrcLevel.brightness, (_, value) => actual.add(value));
      levels.update(-.05);
      levels.update(-.12);
      expect(calls, isEmpty);
      await levels.finish();
      expect(actual.single, closeTo(.6, .001));
      expect(calls, [
        'getApplicationScreenBrightness',
        'hasApplicationScreenBrightnessChanged',
        'isAnimate',
        'setAnimate',
        'false',
        'setApplicationScreenBrightness',
      ]);
      await levels.close();
      expect(
        calls.skip(6),
        ['endMediaVolume', 'resetApplicationScreenBrightness', 'setAnimate', 'true'],
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('preserves a pre-existing brightness override across multiple gestures',
      (tester) async {
    priorOverride = true;
    final levels = ElrcPlayerLevels();
    for (final offset in [.4, -.1]) {
      levels.begin(ElrcLevel.brightness, (_, __) {});
      levels.update(offset);
      await levels.finish();
    }
    expect(brightness, .9);
    await levels.close();
    expect(brightness, .72);
    expect(calls, isNot(contains('resetApplicationScreenBrightness')));
  });

  testWidgets('no fallback write when the read fails or a gesture is cancelled', (tester) async {
    final levels = ElrcPlayerLevels();
    final actual = <double?>[];
    messenger.setMockMethodCallHandler(media, (call) async {
      calls.add(call.method);
      throw PlatformException(code: 'fixed');
    });
    levels.begin(ElrcLevel.volume, (_, value) => actual.add(value));
    levels.update(.2);
    await levels.finish();
    expect(actual, [null]);
    levels.begin(ElrcLevel.brightness, (_, value) => actual.add(value));
    levels.update(.5);
    levels.cancel();
    await levels.close();
    expect(calls.where((m) => m.startsWith('set')), isEmpty);
    expect(actual, [null]);
  });

  testWidgets('coalesces slow native writes and applies the last offset before release',
      (tester) async {
    final levels = ElrcPlayerLevels();
    final pending = Completer<void>();
    final writes = <double>[];
    messenger.setMockMethodCallHandler(media, (call) async {
      if (call.method == 'mediaVolume') return .5;
      final target = call.arguments as double;
      writes.add(target);
      await pending.future;
      return target;
    });
    final actual = <double?>[];
    levels.begin(ElrcLevel.volume, (_, value) => actual.add(value));
    levels.update(.1);
    await tester.pump();
    levels.update(.2);
    levels.update(.3);
    levels.update(.7);
    pending.complete();
    await levels.finish();
    expect(writes, [.6, 1.0]);
    expect(actual, [1.0]);
    await levels.close();
  });

  testWidgets('stepVolume coalesces wheel ticks, clamps without overshoot and falls back cleanly',
      (tester) async {
    final levels = ElrcPlayerLevels();
    volume = .05;
    final reported = <double?>[];
    levels.stepVolume(-.05, onLevel: (_, value) => reported.add(value));
    levels.stepVolume(-.05, onLevel: (_, value) => reported.add(value));
    levels.stepVolume(-.05, onLevel: (_, value) => reported.add(value));
    await tester.pump();
    expect(volume, closeTo(0.0, .001));
    // First upward tick after hitting 0% must lift immediately without overshoot dead-zone.
    levels.stepVolume(.1, onLevel: (_, value) => reported.add(value));
    await tester.pump();
    expect(volume, closeTo(.1, .001));
    expect(reported.last, closeTo(.1, .001));
    await tester.pump(const Duration(milliseconds: 400));

    // When native mediaVolume is unavailable, onFallback receives exact unapplied steps.
    messenger.setMockMethodCallHandler(media, (call) => throw MissingPluginException());
    final fallbackSteps = <double>[];
    levels.stepVolume(-.05, onLevel: (_, __) {}, onFallback: fallbackSteps.add);
    levels.stepVolume(-.05, onLevel: (_, __) {}, onFallback: fallbackSteps.add);
    await tester.pump();
    levels.stepVolume(.05, onLevel: (_, __) {}, onFallback: fallbackSteps.add);
    await tester.pump(const Duration(milliseconds: 400));
    expect(fallbackSteps, [closeTo(-.1, .001), closeTo(.05, .001)]);
    await levels.close();
  });

  testWidgets('falls back to platform channel brightness when screen_brightness is unimplemented',
      (tester) async {
    messenger.setMockMethodCallHandler(screen, (call) => throw MissingPluginException());
    var channelBrightness = .6;
    var resetCalled = false;
    messenger.setMockMethodCallHandler(media, (call) async {
      switch (call.method) {
        case 'screenBrightness':
          return channelBrightness;
        case 'setScreenBrightness':
          channelBrightness = (call.arguments as double).clamp(0.0, 1.0);
          return channelBrightness;
        case 'resetScreenBrightness':
          resetCalled = true;
          return null;
      }
      return volume;
    });
    final levels = ElrcPlayerLevels();
    final reported = <double?>[];
    levels.begin(ElrcLevel.brightness, (_, value) => reported.add(value));
    levels.update(.2);
    await levels.finish();
    expect(reported.single, closeTo(.8, .001));
    expect(channelBrightness, closeTo(.8, .001));
    await levels.close();
    expect(resetCalled, isTrue);
  });
}
