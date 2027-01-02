import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/services/elrc_pip.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('techpie/player_pip');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final video = Uri.parse('http://127.0.0.1:8051/session/0');
  final audio = video.resolve('1');
  late ElrcPip pip;
  late List<MethodCall> calls;

  Future<void> event(String name, Object? value) => messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(name, value)),
        null,
      );

  Future<bool> enter({Uri? source, Uri? audioSource}) => pip.enter(
        source: source ?? video,
        audioSource: audioSource,
        sourceRect: const Rect.fromLTWH(0, 0, 320, 180),
        position: const Duration(seconds: 52),
        playing: true,
        speed: 1.5,
        volume: 0.6,
        aspectRatio: 16 / 9,
      );

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    pip = ElrcPip();
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
  });

  tearDown(() {
    pip.dispose();
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('a stale Android snapshot cannot revive an expanded or a replaced PiP session', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await pip.initialize();
    expect(await enter(), isTrue);
    final snapshot = Completer<bool>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'active') return snapshot.future;
      return true;
    });
    final pending = pip.reconcileAndroid();
    await event('changed', false);
    snapshot.complete(true);
    await pending;
    expect(pip.active, isFalse);
    expect(await enter(), isTrue);
    messenger.setMockMethodCallHandler(channel, (call) async => false);
    await pip.reconcileAndroid();
    expect(pip.active, isFalse);
  });

  test('desktop reuses the current player and sends no media location', () async {
    await pip.initialize();
    expect(pip.supported, isTrue);
    expect(await pip.seekNative(const Duration(seconds: 1)), isFalse);
    expect(await enter(audioSource: audio), isTrue);
    expect(pip.active, isTrue);
    expect(calls.last.arguments, {'playing': true, 'aspectRatio': 16 / 9});
    expect(await enter(), isTrue);
    await pip.exit();
    expect(pip.active, isFalse);
    expect(calls.map((e) => e.method), ['supported', 'enter', 'exit']);
  });

  test('old runners and denied PiP leave normal playback available', () async {
    messenger.setMockMethodCallHandler(channel, null);
    await pip.initialize();
    expect(pip.supported, isFalse);
    expect(await enter(), isFalse);
    pip.dispose();
    pip = ElrcPip();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'supported') return true;
      throw PlatformException(code: 'denied');
    });
    await pip.initialize();
    expect(await enter(), isFalse);
    expect(pip.active, isFalse);
  });

  test('Android actions are active only inside PiP and deduplicate play state', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var toggles = 0;
    var dismissals = 0;
    pip.onTogglePlayback = () => toggles++;
    pip.onDismiss = () => dismissals++;
    await pip.initialize();
    await event('toggle', null);
    await enter();
    await event('toggle', null);
    pip.updatePlaying(true);
    pip.updatePlaying(false);
    pip.updatePlaying(false);
    expect(calls.where((c) => c.method == 'playing').length, 1);
    await event('dismissed', null);
    await event('changed', false);
    await event('dismissed', null);
    expect(pip.active, isFalse);
    expect(toggles, 1);
    expect(dismissals, 1);
  });

  test('iOS handoff accepts a single relay and delivers progress before restoration', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final events = <String>[];
    pip.onNativeUpdate = (time, playing) => events.add('${time.inSeconds} $playing');
    await pip.initialize();
    pip.addListener(() => events.add('active ${pip.active}'));
    expect(await enter(source: Uri.parse('https://example.invalid/file')), isFalse);
    expect(await enter(audioSource: video.resolve('/other/2')), isFalse);
    expect(await enter(source: video.replace(query: 'query')), isFalse);
    expect(calls.length, 1);
    expect(await enter(audioSource: audio), isTrue);
    expect(calls.last.arguments, containsPair('source', video.toString()));
    expect(calls.last.arguments, containsPair('audioSource', audio.toString()));
    expect(calls.last.arguments, containsPair('rect', [0, 0, 320, 180]));
    expect(await pip.seekNative(const Duration(milliseconds: 54250)), isTrue);
    expect(calls.last.method, 'seek');
    expect(calls.last.arguments, 54250);
    await event('progress', {'position': 54000, 'playing': false});
    await event('changed', false);
    await event('progress', {'position': 56000, 'playing': true});
    expect(await pip.seekNative(const Duration(seconds: 2)), isFalse);
    expect(events, ['active true', '54 false', 'active false']);
  });

  test('a late reply cannot undo a native close or an explicit exit', () async {
    final start = Completer<bool>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'enter') return start.future;
      return true;
    });
    await pip.initialize();
    final entering = enter();
    expect(await enter(), isFalse);
    await event('changed', true);
    await event('changed', false);
    start.complete(true);
    expect(await entering, isFalse);
    expect(pip.active, isFalse);
  });

  test('disposing an active owner releases the native window', () async {
    await pip.initialize();
    await enter();
    pip.dispose();
    expect(calls.last.method, 'dispose');
    pip = ElrcPip();
  });

  test('iOS prepare handoff is single-use, clamps values and rejects stale or exited sessions',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final start = Completer<bool>();
    late Map<Object?, Object?> args;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'enter') {
        args = call.arguments as Map<Object?, Object?>;
        return start.future;
      }
      return true;
    });
    await pip.initialize();

    Future<Object?> invokePrepare(int id) async {
      final reply = await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('prepare', id)),
        null,
      );
      return reply == null ? null : channel.codec.decodeEnvelope(reply);
    }

    final entering = pip.enter(
      source: video,
      sourceRect: const Rect.fromLTWH(0, 0, 320, 180),
      position: const Duration(seconds: 5),
      playing: true,
      speed: 1,
      volume: 1,
      aspectRatio: 16 / 9,
      prepareNative: () async => (
        position: const Duration(milliseconds: -50),
        playing: false,
        speed: 9.0,
        volume: 2.5,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    final handoff = args['handoff'] as int;
    expect(await invokePrepare(handoff - 1), isNull);
    expect(
      await invokePrepare(handoff),
      {'position': 0, 'playing': false, 'speed': 5.0, 'volume': 1.0},
    );
    expect(await invokePrepare(handoff), isNull);
    start.complete(true);
    expect(await entering, isTrue);

    final secondStart = Completer<bool>();
    final pausedPrepare = Completer<ElrcPipPlayback?>();
    await pip.exit();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'enter') {
        args = call.arguments as Map<Object?, Object?>;
        return secondStart.future;
      }
      return true;
    });
    final secondEnter = pip.enter(
      source: video,
      sourceRect: const Rect.fromLTWH(0, 0, 320, 180),
      position: Duration.zero,
      playing: true,
      speed: 1,
      volume: 1,
      aspectRatio: 16 / 9,
      prepareNative: () => pausedPrepare.future,
    );
    await Future<void>.delayed(Duration.zero);
    final secondHandoff = args['handoff'] as int;
    final pendingPrepare = invokePrepare(secondHandoff);
    await pip.exit();
    pausedPrepare.complete(
      (position: const Duration(seconds: 3), playing: true, speed: 1.0, volume: 1.0),
    );
    expect(await pendingPrepare, isNull);
    secondStart.complete(false);
    expect(await secondEnter, isFalse);
  });
}
