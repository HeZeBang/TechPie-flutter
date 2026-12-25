import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/pages/elrc_player_page.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/elrc_client.dart';
import 'package:techpie/services/elrc_settings.dart';
import 'package:techpie/widgets/elrc_player_study.dart';
import 'package:techpie/widgets/elrc_player_timeline.dart';
import 'package:video_player/video_player.dart' show VideoPlayer;
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _Video extends VideoPlayerPlatform {
  final events = <StreamController<VideoEvent>>[];
  final positions = <int, Duration>{};
  final playing = <int>{};
  final volumes = <int, double>{};
  final speeds = <int, double>{};

  @override
  Future<void> init() async {}

  @override
  Future<int> createWithOptions(VideoCreationOptions options) async {
    events.add(StreamController<VideoEvent>(onCancel: () async {}));
    return events.length - 1;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    events[playerId].add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(minutes: 2),
        size: const Size(640, 360),
      ),
    );
    return events[playerId].stream;
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox.expand();

  @override
  Future<void> dispose(int playerId) async {
    playing.remove(playerId);
    unawaited(events[playerId].close());
  }

  @override
  Future<void> play(int playerId) async {
    playing.add(playerId);
  }

  @override
  Future<void> pause(int playerId) async {
    playing.remove(playerId);
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    positions[playerId] = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async => positions[playerId] ?? Duration.zero;

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {
    volumes[playerId] = volume;
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    speeds[playerId] = speed;
  }
}

Future<_Video> _open(WidgetTester tester, ElrcSettings settings) async {
  final original = VideoPlayerPlatform.instance;
  final video = _Video();
  VideoPlayerPlatform.instance = video;
  addTearDown(() => VideoPlayerPlatform.instance = original);
  settings.desktopHelpSeen = settings.phoneHelpSeen = true;
  await tester.pumpWidget(
    MaterialApp(
      home: ElrcPlayerPage(
        logger: DebugLogger(),
        courseName: '课程',
        lessonTitle: '课次',
        settings: settings,
        sources: [
          for (final label in ['屏幕画面', '全景画面', '教师画面'])
            ElrcSource(label, Uri.https('example.org', '/$label')),
        ],
      ),
    ),
  );
  await tester.pumpAndSettle();
  return video;
}

void main() {
  test('time hints include a subpoint and use the last preceding timestamp', () {
    const marks = <PlayerMark>[
      (time: Duration(seconds: 5), title: '章节', text: '', subpoint: false),
      (time: Duration(seconds: 9), title: '证明', text: '', subpoint: true),
    ];
    expect(markAt(marks, Duration.zero), isNull);
    expect(markAt(marks, const Duration(seconds: 8))?.title, '章节');
    expect(markAt(marks, const Duration(seconds: 9))?.title, '证明');
    expect(prettyRate(1.5), '1.5×');
    expect(playerTime(const Duration(seconds: 3601)), '1:00:01');
  });

  testWidgets(
    'synchronizes three views with a single audible track and a recoverable preview',
    (tester) async {
      final settings = ElrcSettings();
      final video = await _open(tester, settings);
      expect(find.byType(VideoPlayer), findsNWidgets(3));
      expect(video.playing, {0, 1, 2});
      expect(video.volumes, {0: 0.0, 1: 1.0, 2: 0.0});
      tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(25000);
      await tester.pumpAndSettle();
      for (final id in [0, 1, 2]) {
        expect(video.positions[id], const Duration(seconds: 25));
      }
      await tester.tap(find.byTooltip('暂停'));
      await tester.pumpAndSettle();
      expect(video.playing, isEmpty);
      video.events[1].addError(PlatformException(code: 'error', message: 'preview unavailable'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('重新加载全景画面'), findsOneWidget);
      expect(video.volumes[0], 1);
      expect(find.byType(VideoPlayer), findsNWidgets(2));
      await tester.tap(find.byTooltip('重新加载全景画面'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byType(VideoPlayer), findsNWidgets(3));
      expect(video.positions[3], const Duration(seconds: 25));
      settings.layout = 'single';
      await tester.pumpAndSettle();
      expect(find.byType(VideoPlayer), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'holding right restores the selected speed without additionally seeking',
    (tester) async {
      final settings = ElrcSettings()
        ..speed = 1.5
        ..layout = 'single'
        ..step = 15;
      final video = await _open(tester, settings);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 450));
      expect(video.speeds[0], 3);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(video.speeds[0], 1.5);
      expect(video.positions[0], isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(video.positions[0], const Duration(seconds: 15));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.pumpAndSettle();
      expect(video.volumes[0], 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'portrait uses one feed and the center double tap toggles pause',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.display.size = const Size(390, 844);
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.display.resetSize);
      addTearDown(tester.view.reset);
      final settings = ElrcSettings()..layout = 'focus';
      final video = await _open(tester, settings);
      expect(video.playing, {0});
      expect(find.byTooltip('后退 10 秒'), findsNothing);
      final point = tester.getCenter(find.byType(VideoPlayer));
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 90));
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      expect(video.playing, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );
}
