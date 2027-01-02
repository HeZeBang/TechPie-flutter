import 'dart:async';
import 'dart:io';

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/cupertino.dart' show CupertinoActionSheet, CupertinoIcons;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/components/tp_popup_menu.dart';
import 'package:techpie/pages/elrc_player_page.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/elrc_client.dart';
import 'package:techpie/services/elrc_settings.dart';
import 'package:techpie/services/elrc_study.dart' show ElrcStudyKind;
import 'package:techpie/utils/platform.dart';
import 'package:techpie/widgets/elrc_player_cameras.dart';
import 'package:techpie/widgets/elrc_player_gestures.dart';
import 'package:techpie/widgets/elrc_player_study.dart';
import 'package:techpie/widgets/elrc_player_timeline.dart';
import 'package:techpie/widgets/elrc_settings_sheet.dart';
import 'package:techpie/widgets/elrc_study.dart' show ElrcStudyPanel;
import 'package:techpie/widgets/ios/ios_native_navigation_bar.dart';
import 'package:video_player/video_player.dart' show VideoPlayer, VideoPlayerController;
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _Video extends VideoPlayerPlatform {
  final events = <StreamController<VideoEvent>>[];
  final positions = <int, Duration>{};
  final playing = <int>{};
  final volumes = <int, double>{};
  final speeds = <int, double>{};
  bool failPause = false;
  Completer<void>? pendingSeek;
  final seeks = <Duration>[];
  Completer<void>? previewPending;
  final previewSeeks = <(int, int)>[];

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
    if (failPause && playerId == 0) throw StateError('pause failed');
    playing.remove(playerId);
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    if (playerId == 0) {
      seeks.add(position);
      await pendingSeek?.future;
    } else {
      previewSeeks.add((playerId, position.inSeconds));
      await previewPending?.future;
    }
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

Future<_Video> _open(
  WidgetTester tester,
  ElrcSettings settings, {
  bool relay = false,
  PlayerStudy? study,
}) async {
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
        study: study?.store,
        course: study?.course,
        lesson: study?.lesson,
        settings: settings,
        sources: [
          for (final (i, label) in ['屏幕画面', '全景画面', '教师画面'].indexed)
            ElrcSource(
              label,
              relay
                  ? Uri.parse('http://127.0.0.1:8051/demo/$i')
                  : Uri.https('example.org', '/$label'),
            ),
        ],
      ),
    ),
  );
  await tester.pumpAndSettle();
  return video;
}

void main() {
  group('multi-camera playback', () {
    late _Video video;
    late ElrcPreviewBank previews;
    late VideoPlayerController main;
    final silent = <int>{};
    final sources = [
      for (var i = 0; i < 3; i++) ElrcSource('view $i', Uri.https('example.org', '/$i')),
    ];
    Future<void> prepare() async {
      silent.clear();
      final original = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = video = _Video();
      main = ElrcPreviewBank.create(sources.first.uri);
      previews = ElrcPreviewBank(
        sources,
        () {},
        hasAudio: (controller) =>
            !silent.contains(int.parse(Uri.parse(controller.dataSource).pathSegments.last)),
      );
      addTearDown(() async {
        previews.dispose();
        await main.dispose();
        VideoPlayerPlatform.instance = original;
      });
      await main.initialize();
    }

    void route({
      int audio = 1,
      double volume = .6,
      List<int> views = const [0, 1, 2],
      bool restore = false,
      bool running = true,
    }) =>
        previews.configure(
          primary: main,
          index: 0,
          visible: views,
          audioIndex: audio,
          fallback: const [0, 1, 2],
          volume: volume,
          running: running,
          restoreAudio: restore,
        );

    test('no audio on main or preferred preview opens a working hidden track once', () async {
      await prepare();
      silent.addAll([0, 1]);
      route(views: const [0]);
      await Future<void>.delayed(Duration.zero);
      expect(previews.audio, 2);
      expect(video.volumes, {0: 0, 1: 0, 2: .6});
      expect(previews[1], isNull);
      route(views: const [0], running: false);
      await Future<void>.delayed(Duration.zero);
      expect(video.volumes.values, everyElement(0));
      route(views: const [0], volume: 0);
      await Future<void>.delayed(Duration.zero);
      expect(video.volumes.values, everyElement(0));
      route(views: const [0]);
      await Future<void>.delayed(Duration.zero);
      expect(video.volumes[2], .6);
      video.volumes[2] = 0;
      route(views: const [0], restore: true);
      await Future<void>.delayed(Duration.zero);
      expect(video.volumes[2], .6);
      expect(video.events, hasLength(3));
    });

    test('a trackless or failed preview cannot silence a working route', () async {
      await prepare();
      silent.add(1);
      route();
      await Future<void>.delayed(Duration.zero);
      expect(previews.audio, 0);
      expect(video.volumes, {0: .6, 1: 0, 2: 0});
      route(audio: 2);
      await Future<void>.delayed(Duration.zero);
      expect(video.volumes, {0: 0, 1: 0, 2: .6});
      video.events[2].addError(PlatformException(code: 'decoder', message: 'test decoder failure'));
      await Future<void>.delayed(Duration.zero);
      expect(previews.failed(2), isTrue);
      expect(previews.audio, 0);
      expect(video.volumes[0], .6);
    });

    test('one preview seeks at a time and a new jump supersedes queued work', () async {
      await prepare();
      route();
      await Future<void>.delayed(Duration.zero);
      final pending = video.previewPending = Completer<void>();
      for (final seconds in [7, 14, 39, 78]) {
        await main.seekTo(Duration(seconds: seconds));
        previews.sync(force: true);
      }
      await Future<void>.delayed(Duration.zero);
      expect(video.previewSeeks, [(1, 7)]);
      route(audio: 2, volume: .35);
      await Future<void>.delayed(Duration.zero);
      expect(video.volumes, {0: 0, 1: 0, 2: .35});
      pending.complete();
      await Future<void>.delayed(Duration.zero);
      expect(video.previewSeeks, [(1, 7), (1, 78), (2, 78)]);
      previews.sync(force: true);
      await Future<void>.delayed(Duration.zero);
      expect(video.previewSeeks, hasLength(3));
    });
  });

  testWidgets(
    'fullscreen swipe keeps the bottom hint clear and hides all targets when cancelled',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.display.size = tester.view.physicalSize = const Size(390, 844);
      tester.view.viewPadding = tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
      addTearDown(tester.view.display.resetSize);
      addTearDown(tester.view.reset);
      final settings = ElrcSettings()..layout = 'grid';
      final video = await _open(tester, settings);
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('放大屏幕画面'), findsOneWidget);
      final before = video.seeks.length;
      final drag = await tester.startGesture(const Offset(84, 200), pointer: 10);
      await drag.moveBy(const Offset(30, 0));
      await drag.moveBy(const Offset(34, 0));
      await tester.pump();
      expect(find.byTooltip('退出全屏'), findsNothing);
      expect(find.byTooltip('放大屏幕画面'), findsNothing);
      expect(find.byType(VideoPlayer), findsNWidgets(3));
      expect(find.byType(ElrcTimeline), findsOneWidget);
      expect(find.byType(ElrcSeekHint), findsOneWidget);
      expect(find.text('隐藏提示'), findsNothing);
      expect(find.text('慢速调整'), findsOneWidget);
      expect(tester.getTopLeft(find.byType(ElrcSeekHint)).dy, greaterThan(600));
      await tester.tapAt(const Offset(200, 100), pointer: 11);
      await tester.pump();
      expect(settings.scrubHints, isFalse);
      await drag.moveTo(const Offset(386, 240));
      await tester.pump();
      expect(find.text('松开取消跳转'), findsOneWidget);
      expect(find.text('慢速调整'), findsNothing);
      expect(find.byType(ElrcTimeline), findsNothing);
      expect(find.byKey(const ValueKey('elrc-cancel-right')), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();
      expect(video.seeks, hasLength(before));
      expect(find.byTooltip('放大屏幕画面'), findsOneWidget);
      expect(video.events, hasLength(3));
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets(
    'fast scrubbing follows the same visible rail inline and in fullscreen with side insets',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(440, 844);
      view.padding = view.viewPadding = const FakeViewPadding(left: 20, right: 20);
      view.systemGestureInsets = const FakeViewPadding(left: 8, right: 10);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);
      final video = await _open(tester, ElrcSettings()..fullscreenLandscape = false);
      for (final fullscreen in [false, true]) {
        if (fullscreen) {
          await tester.tap(find.byTooltip('全屏'));
          await tester.pumpAndSettle();
        }
        final surface = tester.getRect(find.byType(ElrcVideoGestures));
        expect(surface.width, fullscreen ? 440 : 400);
        expect(tester.getSize(find.byType(ElrcTimeline)).width, 400);
        final drag = await tester.startGesture(surface.centerLeft + const Offset(80, 12));
        await drag.moveBy(const Offset(30, 0));
        // 400 minus 32 of rail padding and 18 of gesture insets leaves 350.
        // One fifth of that length must move a 120 second video by 24 seconds.
        await drag.moveBy(const Offset(70, 0));
        await tester.pump();
        final hint = tester.widget<ElrcSeekHint>(find.byType(ElrcSeekHint));
        expect(hint.slow, isFalse);
        expect(hint.delta, const Duration(seconds: 24));
        await drag.cancel();
        await tester.pumpAndSettle();
        expect(video.seeks, isEmpty);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets(
    'portrait fullscreen stacks feeds and fills the inset, inline stays horizontal',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.display.size = tester.view.physicalSize = const Size(390, 844);
      tester.view.viewPadding = tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
      addTearDown(tester.view.display.resetSize);
      addTearDown(tester.view.reset);
      final settings = ElrcSettings()..layout = 'dual';
      final video = await _open(tester, settings);

      void checkFeeds(int count, Axis axis) {
        final frames = tester.widgetList<VideoPlayer>(find.byType(VideoPlayer));
        final centers = frames.map((f) => tester.getCenter(find.byWidget(f))).toList();
        expect(centers, hasLength(count));
        for (var i = 1; i < count; i++) {
          final step = centers[i] - centers[i - 1];
          expect(axis == Axis.horizontal ? step.dx : step.dy, greaterThan(0));
          expect(axis == Axis.horizontal ? step.dy : step.dx, closeTo(0, 1));
        }
      }

      void checkFocus({required bool stacked}) {
        final feeds = find.byType(VideoPlayer);
        expect(feeds, findsNWidgets(3));
        final main = tester.getCenter(feeds.at(0));
        final first = tester.getCenter(feeds.at(1));
        final second = tester.getCenter(feeds.at(2));
        if (stacked) {
          expect(main.dy, lessThan(first.dy));
          expect(first.dy, closeTo(second.dy, 1));
          expect(main.dx, inExclusiveRange(first.dx, second.dx));
          final previewTop = tester.getTopLeft(feeds.at(1)).dy;
          expect(previewTop - tester.getBottomLeft(feeds.first).dy, inInclusiveRange(1, 4));
        } else {
          expect(main.dx, lessThan(first.dx));
          expect(first.dx, closeTo(second.dx, 1));
          expect(main.dy, inExclusiveRange(first.dy, second.dy));
        }
      }

      checkFeeds(2, Axis.horizontal);
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      checkFeeds(2, Axis.vertical);
      expect(tester.getRect(find.byType(ElrcVideoGestures)), const Rect.fromLTWH(0, 0, 390, 844));
      final rail = tester.getRect(find.byType(ElrcTimeline));
      final exitButton = tester.getRect(find.byTooltip('退出全屏'));
      expect(rail.height, greaterThanOrEqualTo(44));
      // Progress bar sits above the time/actions row with a clear visual gap.
      expect(exitButton.top - (rail.center.dy + 2.5), inInclusiveRange(8, 10));
      expect(810 - exitButton.bottom, inInclusiveRange(4, 7));
      settings.layout = 'grid';
      await tester.pumpAndSettle();
      checkFeeds(3, Axis.vertical);
      settings.layout = 'focus';
      await tester.pumpAndSettle();
      checkFocus(stacked: true);
      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pumpAndSettle();
      checkFocus(stacked: false);
      settings.layout = 'grid';
      await tester.pumpAndSettle();
      checkFeeds(3, Axis.horizontal);
      tester.view.display.size = tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      checkFeeds(3, Axis.horizontal);
      expect(video.events, hasLength(3));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets(
    'explicit dual and triple portrait choices survive zoom and rotation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.display.size = tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.display.resetSize);
      addTearDown(tester.view.reset);
      final settings = ElrcSettings();
      final video = await _open(tester, settings);
      expect(video.playing, {0});
      settings.layout = 'dual';
      await tester.pumpAndSettle();
      expect(find.byType(VideoPlayer), findsNWidgets(2));
      settings.layout = 'grid';
      await tester.pumpAndSettle();
      expect(find.byType(VideoPlayer), findsNWidgets(3));
      final frames = tester.widgetList<VideoPlayer>(find.byType(VideoPlayer)).toList();
      final centers = frames.map((f) => tester.getCenter(find.byWidget(f))).toList();
      expect(centers[0].dx, lessThan(centers[1].dx));
      expect(centers[1].dx, lessThan(centers[2].dx));
      expect(centers[1].dy, closeTo(centers[0].dy, 1));
      await tester.tap(find.byTooltip('放大全景画面'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byType(VideoPlayer), findsOneWidget);
      expect(video.playing.length, 3);
      await tester.tap(find.byTooltip('恢复多画面'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      for (final size in [const Size(844, 390), const Size(390, 844)]) {
        tester.view.display.size = tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.byType(VideoPlayer), findsNWidgets(3));
        expect(video.volumes.values.where((v) => v > 0), hasLength(1));
        expect(video.events, hasLength(3));
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  for (final scenario in [
    'playing',
    'paused',
    'camera',
    'audio',
    'cancel',
    'background',
    'pause failure',
  ]) {
    final paused = scenario == 'paused';
    testWidgets(
      'iOS PiP handles $scenario during handoff',
      (tester) async {
        final view = tester.view;
        view.devicePixelRatio = 1;
        view.display.size = view.physicalSize = const Size(390, 844);
        addTearDown(view.display.resetSize);
        addTearDown(view.reset);
        const channel = MethodChannel('techpie/player_pip');
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final entered = Completer<bool>();
        late Map<Object?, Object?> start;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'enter') {
            start = call.arguments as Map<Object?, Object?>;
            return entered.future;
          }
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final settings = ElrcSettings()..layout = 'dual';
        final video = await _open(tester, settings, relay: true);
        await tester.tap(find.byIcon(CupertinoIcons.ellipsis));
        await tester.pumpAndSettle();
        await tester.tap(find.text('画中画'));
        await tester.pumpAndSettle();
        expect(start['playing'], isTrue);
        expect(video.playing, contains(0));
        tester.widget<ElrcTimeline>(find.byType(ElrcTimeline).first).onSeek(37000);
        await tester.pumpAndSettle();
        if (paused) {
          await tester.tap(find.byTooltip('暂停'));
          await tester.pumpAndSettle();
        }

        Future<Object?> prepare(int id) async {
          final response = await messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(MethodCall('prepare', id)),
            null,
          );
          return response == null ? null : channel.codec.decodeEnvelope(response);
        }

        final id = start['handoff'] as int;
        expect(await prepare(id - 1), isNull);
        if (scenario == 'camera') settings.camera = '教师画面';
        if (scenario == 'audio') settings.audio = '屏幕画面';
        if (scenario == 'background') {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          entered.complete(false);
          await tester.pumpAndSettle();
          expect(video.playing, isEmpty);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        }
        if (scenario == 'cancel') entered.complete(false);
        video.failPause = scenario == 'pause failure';
        await tester.pumpAndSettle();
        final actual = await prepare(id);
        expect(await prepare(id), isNull);
        if (!paused && scenario != 'playing') {
          expect(actual, isNull);
          if (!entered.isCompleted) entered.complete(false);
          await tester.pumpAndSettle();
          expect(video.playing, isNotEmpty);
          if (scenario == 'camera') expect(video.playing, isNot(contains(0)));
          expect(find.byTooltip('暂停'), findsOneWidget);
          video.failPause = false;
          await tester.pumpWidget(const SizedBox.shrink());
          return;
        }
        expect(actual, containsPair('position', 37000));
        expect(actual, containsPair('playing', !paused));
        expect(video.playing, isEmpty);
        // AVKit can decline after the handoff. Restore the latest intent.
        entered.complete(false);
        await tester.pumpAndSettle();
        expect(video.playing.contains(0), !paused);
        expect(video.positions[0], const Duration(seconds: 37));
        expect(find.byType(ElrcVideoGestures), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  testWidgets(
    'iOS PiP only replaces the video, follows native time and routes material seeks to AVKit',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(390, 844);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);
      const channel = MethodChannel('techpie/player_pip');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> progress(int ms, bool playing) => messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(
              MethodCall('progress', {'position': ms, 'playing': playing}),
            ),
            null,
          );
      final original = VideoPlayerPlatform.instance;
      final video = _Video();
      VideoPlayerPlatform.instance = video;
      addTearDown(() => VideoPlayerPlatform.instance = original);
      const course = ElrcCourse('示例课堂', 'test');
      final lesson = ElrcLesson(
        courseId: course.courseId,
        courseNo: 'A',
        week: '1',
        weekDay: '2',
        weekDate: '',
        section: '1',
        scheduleIds: ['test'],
      );
      final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('elrc-pip-')))!;
      addTearDown(() => folder.delete(recursive: true));
      late ElrcStudyStore store;
      await tester.runAsync(() async {
        store = ElrcStudyStore(
          account: 'test',
          root: folder,
          image: (_) async => null,
          fetch: (_, __, kind, ___) async => kind == ElrcStudyKind.knowledge
              ? [
                  {'chapterTitle': '示例章节', 'inPoint': 240000000},
                ]
              : null,
        );
        store.settings.phoneHelpSeen = true;
        await store.load(course, lesson);
      });
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ElrcPlayerPage(
            logger: DebugLogger(),
            courseName: course.name,
            lessonTitle: lesson.title,
            course: course,
            lesson: lesson,
            study: store,
            settings: store.settings,
            sources: [ElrcSource('屏幕画面', Uri.parse('http://127.0.0.1:8051/session/0'))],
          ),
        ),
      );
      // Playback, search focus and the follow indicator keep scheduling frames.
      Future<void> frame() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
      }

      await frame();
      final panel = find.byType(ElrcStudyPanel);
      final state = tester.state(panel);
      expect(video.playing, {0});
      await tester.tap(find.byIcon(CupertinoIcons.ellipsis));
      await frame();
      await tester.tap(find.text('画中画'));
      await frame();
      expect(find.text('正在以画中画播放'), findsOneWidget);
      expect(find.byType(ElrcVideoGestures), findsNothing);
      expect(find.text(course.name), findsOneWidget);
      expect(tester.state(panel), same(state));
      expect(video.playing, isEmpty);
      await progress(16000, true);
      await tester.pump();
      expect(tester.widget<ElrcStudyPanel>(panel).position, const Duration(seconds: 16));
      await tester.tap(find.text('示例章节'));
      await frame();
      expect(calls.last.method, 'seek');
      expect(calls.last.arguments, 24000);
      expect(video.seeks, isEmpty);
      await progress(25000, true);
      await tester.pump();
      await tester.tap(find.byTooltip('搜索学习资料'));
      await frame();
      await tester.enterText(find.byType(TextField), '示例');
      await tester.pump();
      expect(find.text('示例章节'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭搜索'));
      await frame();
      await tester.tap(find.text('返回播放器'));
      await frame();
      expect(video.positions[0], const Duration(seconds: 25));
      expect(video.playing, {0});
      expect(tester.state(panel), same(state));
      expect(find.byType(ElrcVideoGestures), findsOneWidget);

      // Start in landscape fullscreen. The normal page and the materials
      // must still be usable while the separate native window is active.
      view.display.size = view.physicalSize = const Size(568, 320);
      await frame();
      await tester.tap(find.byTooltip('更多'));
      await frame();
      await tester.tap(find.text('画中画'));
      await frame();
      expect(find.text('正在以画中画播放'), findsOneWidget);
      expect(panel, findsOneWidget);
      await progress(41000, false);
      await tester.tap(find.text('返回播放器'));
      await frame();
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      expect(video.positions[0], const Duration(seconds: 41));
      expect(video.playing, isEmpty);
      expect(video.events, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'landscape gradients reach the glass and each feed label tracks its own visible video',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(844, 390);
      view.viewPadding = view.padding = const FakeViewPadding(left: 54, right: 54, bottom: 21);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);
      final settings = ElrcSettings()..layout = 'grid';
      final video = await _open(tester, settings);
      Rect box(String key) => tester.getRect(find.byKey(ValueKey(key)));
      final upper = box('elrc-top-gradient');
      final lower = box('elrc-bottom-gradient');
      expect(upper.topLeft, Offset.zero);
      expect(upper.right, 844);
      expect(lower.bottomLeft, const Offset(0, 390));
      expect(lower.bottomRight, const Offset(844, 390));
      expect(box('elrc-center-play').center, const Offset(422, 195));
      expect(tester.getTopLeft(find.byTooltip('返回')).dx, greaterThanOrEqualTo(54));
      expect(tester.getTopLeft(find.byTooltip('锁定屏幕')).dx, greaterThanOrEqualTo(54));
      final rail = tester.getRect(find.byType(ElrcTimeline));
      final exitButton = tester.getRect(find.byTooltip('退出全屏'));
      expect(rail.height, greaterThanOrEqualTo(44));
      expect(exitButton.top - (rail.center.dy + 2.5), inInclusiveRange(8, 10));
      expect(369 - exitButton.bottom, inInclusiveRange(4, 7));
      expect(exitButton.right, closeTo(779, 1));
      final gradient = tester
          .widget<DecoratedBox>(find.byKey(const ValueKey('elrc-bottom-gradient')))
          .decoration as BoxDecoration;
      expect((gradient.gradient! as LinearGradient).stops, [0.0, 0.22, 0.48, 0.75, 1.0]);
      for (var i = 0; i < 3; i++) {
        final surface = tester.getRect(find.byType(VideoPlayer).at(i));
        final tag = box('elrc-feed-label-$i');
        expect(tag.top, closeTo(surface.top + 6, 1));
        expect(tag.left, closeTo(i == 0 ? 60 : surface.left + 6, 1));
      }
      await tester.tap(find.byKey(const ValueKey('elrc-center-play')));
      await tester.pumpAndSettle();
      expect(video.playing, isEmpty);
      await tester.tap(find.byTooltip('锁定屏幕'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('elrc-top-gradient')), findsNothing);
      expect(find.byKey(const ValueKey('elrc-center-play')), findsNothing);
      await tester.tap(find.byTooltip('解锁屏幕'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('elrc-center-play')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets(
    'iOS shows a single two-line navigation title directly above the video',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(320, 568);
      view.padding = view.viewPadding = const FakeViewPadding(top: 47, bottom: 32);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2.2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _open(tester, ElrcSettings());
      final bar = find.byType(IosNativeNavigationBar);
      expect(tester.widget<IosNativeNavigationBar>(bar).title, '课程');
      expect(tester.widget<IosNativeNavigationBar>(bar).subtitle, '课次');
      expect(find.text('课次'), findsOneWidget);
      expect(find.descendant(of: bar, matching: find.text('课次')), findsOneWidget);
      final video = tester.getRect(find.byType(ElrcVideoGestures));
      expect(video.top, closeTo(tester.getBottomLeft(bar).dy, 1));
      expect(video.left, 0);
      expect(video.right, 320);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'manual rotation lock applies to fullscreen only, responds to settings and releases on exit',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(390, 844);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);
      final messenger = tester.binding.defaultBinaryMessenger;
      const window = MethodChannel('techpie/player_fullscreen');
      final requests = <(String, Object?)>[];
      final masks = <List<Object?>>[];
      messenger.setMockMethodCallHandler(window, (call) async {
        if (call.method.contains('Orientation') || call.method == 'stopRotation') {
          requests.add((call.method, call.arguments));
        }
        return null;
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          masks.add(call.arguments as List<Object?>);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(window, null));
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

      final settings = ElrcSettings()..followRotation = false;
      await _open(tester, settings);
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      if (isIos()) {
        expect(requests, contains(('stopRotation', null)));
        expect(masks.last, ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight']);
      } else {
        expect(requests, contains(('setOrientationLock', 'landscape')));
      }

      // Even a late, out-of-order viewport update must not exit manual mode.
      view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      settings.followRotation = true;
      await tester.pumpAndSettle();
      if (isIos()) {
        expect(masks.last, hasLength(3));
      } else {
        expect(requests.last, ('setOrientationLock', null));
      }
      view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(find.byTooltip('全屏'), findsOneWidget);

      settings.followRotation = false;
      settings.fullscreenLandscape = false;
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      if (isIos()) {
        expect(masks.last, ['DeviceOrientation.portraitUp']);
      } else {
        expect(requests.last, ('setOrientationLock', 'portrait'));
      }
      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pumpAndSettle();
      if (isIos()) {
        expect(masks.last, hasLength(3));
      } else {
        expect(requests.last, ('setOrientationLock', null));
      }
      view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets(
    'PiP restore reattaches real controls after rotation, missing callbacks and resume',
    (tester) async {
      const channel = MethodChannel('techpie/player_pip');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var native = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'active') return native;
        if (call.method == 'enter') native = true;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(840, 390);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);
      final video = await _open(tester, ElrcSettings());
      for (var round = 0; round < 3; round++) {
        view.display.size = view.physicalSize = const Size(840, 390);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('更多'));
        await tester.pumpAndSettle();
        expect(find.byKey(TpPopupMenuButton.menuKey), findsOneWidget);
        expect(find.byType(PopupMenuItem<String>), findsNothing);
        await tester.tap(
          find.descendant(
            of: find.byKey(TpPopupMenuButton.menuKey),
            matching: find.text('画中画'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ElrcVideoGestures), findsNothing);
        view.physicalSize = const Size(256, 144);
        await tester.pumpAndSettle();
        expect(find.byType(ElrcTimeline), findsNothing);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        native = false;
        if (round != 1) {
          await messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(const MethodCall('changed', false)),
            null,
          );
        }
        view.display.size =
            view.physicalSize = round == 2 ? const Size(390, 840) : const Size(840, 390);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(find.byType(ElrcVideoGestures), findsOneWidget);
        expect(find.byType(ElrcTimeline), findsOneWidget);
        expect(find.byTooltip(round == 2 ? '全屏' : '退出全屏'), findsOneWidget);
        // The center button now takes single taps. Exercise bare video within
        // the middle third so this still tests the restored gesture detector.
        final surface = tester.getRect(find.byType(ElrcVideoGestures));
        final center = surface.center + Offset(surface.width * .1, 0);
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(ElrcTimeline), findsNothing);
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(ElrcTimeline), findsOneWidget);
        if (round == 0) {
          await tester.tap(find.byTooltip('锁定屏幕'));
          await tester.pumpAndSettle();
          expect(find.byTooltip('解锁屏幕'), findsOneWidget);
          await tester.tap(find.byTooltip('解锁屏幕'));
          await tester.pumpAndSettle();
        }
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tapAt(center);
        await tester.pumpAndSettle();
        expect(video.playing.isEmpty, round.isEven);
        expect(video.events, hasLength(1));
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'seek preview is cleared before native completion and requests collapse to last',
    (tester) async {
      final video = await _open(tester, ElrcSettings()..layout = 'single');
      final pending = video.pendingSeek = Completer<void>();
      ElrcTimeline slider() => tester.widget<ElrcTimeline>(find.byType(ElrcTimeline).first);
      await tester.dragFrom(tester.getCenter(find.byType(ElrcVideoGestures)), const Offset(100, 0));
      await tester.pump();
      expect(find.byType(ElrcSeekHint), findsNothing);
      slider().onSeek(27000);
      slider().onSeek(38000);
      await tester.pump();
      expect(video.seeks, hasLength(1));
      pending.complete();
      await tester.pumpAndSettle();
      expect(video.seeks, hasLength(2));
      expect(video.positions[0], const Duration(seconds: 38));
      final p = await tester.startGesture(tester.getCenter(find.byType(ElrcVideoGestures)));
      await p.moveBy(const Offset(50, 0));
      await p.moveBy(const Offset(50, 0));
      await tester.pump();
      expect(find.byType(ElrcSeekHint), findsOneWidget);
      await p.cancel();
      await tester.pumpAndSettle();
      expect(find.byType(ElrcSeekHint), findsNothing);
      expect(video.seeks, hasLength(2));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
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
    'timeline pulses on point crossings, coalesces fast sweeps and respects the haptic setting',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(844, 390);
      view.padding = view.viewPadding = const FakeViewPadding(left: 54, right: 54, bottom: 21);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);
      const course = ElrcCourse('课程', 'demo');
      final lesson = ElrcLesson(
        courseId: course.courseId,
        courseNo: 'A',
        week: '1',
        weekDay: '1',
        weekDate: '',
        section: '1',
        scheduleIds: ['points'],
      );
      final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('elrc-ticks-')))!;
      addTearDown(() => folder.delete(recursive: true));
      late ElrcStudyStore store;
      await tester.runAsync(() async {
        store = ElrcStudyStore(
          account: 'test',
          root: folder,
          image: (_) async => null,
          fetch: (_, __, kind, ___) async => kind == ElrcStudyKind.knowledge
              ? [
                  {
                    'chapterTitle': '概览',
                    'inPoint': 0,
                    'knowledgePoints': [
                      for (final second in [10, 20, 30])
                        {'title': '要点 ${second}s', 'inPoint': second * 10000000},
                    ],
                  },
                  {
                    'chapterTitle': '第二章',
                    'inPoint': 400000000,
                    'knowledgePoints': [
                      {'title': '章首要点', 'inPoint': 400000000},
                      {'title': '下一要点', 'inPoint': 500000000},
                    ],
                  },
                ]
              : null,
        );
        await store.load(course, lesson);
        await store.saveBookmark(course, lesson, const Duration(seconds: 15), '复习');
      });
      addTearDown(store.dispose);
      const channel = MethodChannel('techpie/feedback');
      final messenger = tester.binding.defaultBinaryMessenger;
      final pulses = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        pulses.add((call.arguments as Map<Object?, Object?>)['id']! as String);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final video = await _open(
        tester,
        store.settings,
        study: PlayerStudy(store, course, lesson, store.settings),
      );
      expect(tester.getBottomRight(find.byTooltip('退出全屏')).dx, closeTo(779, 1));
      final timeline = find.byType(ElrcTimeline);
      expect(tester.widget<ElrcTimeline>(timeline).bookmarks, [const Duration(seconds: 15)]);
      final rect = tester.getRect(timeline);
      Offset at(int second) => rect.centerLeft + Offset(16 + (rect.width - 32) * second / 120, 0);
      final active = tester.state(timeline);
      final drag = await tester.startGesture(at(2));
      await tester.pump();
      await drag.moveTo(at(8));
      await tester.pump();
      expect(tester.state(timeline), same(active));
      expect(tester.widget<ElrcTimeline>(timeline).position, closeTo(8000, 1));
      expect(pulses, isEmpty);
      await drag.moveTo(at(12));
      await tester.pump();
      expect(pulses, ['selection']);
      await drag.moveTo(at(33));
      await tester.pump(const Duration(milliseconds: 50));
      expect(pulses, hasLength(1));
      await drag.moveTo(at(17));
      await tester.pump(const Duration(milliseconds: 50));
      expect(pulses, ['selection', 'selection']);
      // A chapter beats a co-located subpoint and other points crossed in
      // the same sample, including when dragging backwards.
      await drag.moveTo(at(55));
      await tester.pump(const Duration(milliseconds: 50));
      await drag.moveTo(at(17));
      await tester.pump(const Duration(milliseconds: 50));
      expect(pulses, ['selection', 'selection', 'lightImpact', 'lightImpact']);
      store.settings.haptics = false;
      await tester.pump();
      await drag.moveTo(at(37));
      await tester.pump();
      expect(tester.widget<ElrcTimeline>(timeline).position, closeTo(37000, 1));
      expect(pulses, hasLength(4));
      await drag.cancel();
      await tester.pump();
      expect(video.seeks, isEmpty);
      final next = await tester.startGesture(at(2));
      await tester.pump();
      await next.moveTo(at(24) - const Offset(0, 180));
      await tester.pump();
      await next.moveTo(at(40) - const Offset(0, 205));
      await tester.pump();
      await next.up();
      await tester.pumpAndSettle();
      expect(video.seeks.single.inMilliseconds, closeTo(40000, 1));
      expect(pulses, hasLength(4));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets(
    'side double tap enters a timed burst, coalesces native seeks and honors the haptic switch',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(390, 844);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);
      const channel = MethodChannel('techpie/feedback');
      final pulses = <double>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map<Object?, Object?>;
        final pulse = (args['pulses'] as List<Object?>).single as Map<Object?, Object?>;
        pulses.add(pulse['intensity']! as double);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final settings = ElrcSettings();
      final video = await _open(tester, settings);
      final pending = video.pendingSeek = Completer<void>();
      final area = tester.getRect(find.byType(ElrcVideoGestures));
      final right = area.centerRight - const Offset(42, 0);
      final left = area.centerLeft + const Offset(42, 0);
      Future<void> tap(Offset point) async {
        await tester.tapAt(point);
        await tester.pump(const Duration(milliseconds: 90));
      }

      await tap(right);
      await tap(right);
      expect(find.text('+10 秒'), findsOneWidget);
      expect(find.text('→ 00:10'), findsOneWidget);
      expect(find.byKey(const ValueKey('elrc-skip-progress')), findsOneWidget);
      for (var i = 2; i <= 5; i++) {
        await tap(right);
        expect(find.text('+${i * 10} 秒'), findsOneWidget);
      }
      expect(video.seeks, [const Duration(seconds: 10)]);
      expect(pulses, [.3, .5, .65, .78, .78]);
      await tap(left);
      expect(find.text('−10 秒'), findsOneWidget);
      expect(find.text('→ 00:40'), findsOneWidget);
      expect(pulses.last, .30);
      pending.complete();
      await tester.pump(const Duration(milliseconds: 950));
      await tester.pump();
      expect(find.byKey(const ValueKey('elrc-skip-progress')), findsNothing);
      expect(video.seeks, [const Duration(seconds: 10), const Duration(seconds: 40)]);

      settings.haptics = false;
      await tester.pump();
      await tap(right);
      await tap(right);
      expect(find.text('+10 秒'), findsOneWidget);
      expect(pulses, hasLength(6));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets(
    'right pan reports system media volume and never changes decoder gain',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(390, 844);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);
      const channel = MethodChannel('techpie/player_fullscreen');
      final messenger = tester.binding.defaultBinaryMessenger;
      final writes = <double>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'mediaVolume') return .32;
        if (call.method == 'setMediaVolume') {
          writes.add(call.arguments as double);
          return .52;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final video = await _open(tester, ElrcSettings());
      final volumes = Map.of(video.volumes);
      expect(writes, isEmpty);
      final area = tester.getRect(find.byType(ElrcVideoGestures));
      final finger = await tester.startGesture(area.centerRight - const Offset(42, 0));
      await finger.moveBy(const Offset(0, -28));
      await finger.moveBy(Offset(0, -area.height * .2));
      await finger.up();
      await tester.pump(const Duration(milliseconds: 60));
      expect(writes.last, closeTo(.52, .01));
      expect(find.text('52%'), findsOneWidget);
      expect(video.volumes, volumes);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets(
    'portrait uses one feed and the center double tap toggles pause',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.display.size = const Size(390, 844);
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.display.resetSize);
      addTearDown(tester.view.reset);
      final settings = ElrcSettings();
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

  testWidgets(
    'iOS player top-right more button uses native navigation bar menuItems instead of Material showMenu',
    (tester) async {
      debugUsesIosLiquidGlass = false;
      addTearDown(() => debugUsesIosLiquidGlass = false);
      tester.view.devicePixelRatio = 1;
      tester.view.display.size = tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.display.resetSize);
      addTearDown(tester.view.reset);

      final settings = ElrcSettings();
      await _open(tester, settings);
      final bar = tester.widget<IosNativeNavigationBar>(find.byType(IosNativeNavigationBar));
      final more = bar.trailingItems.firstWhere((item) => item.id == 'more');
      expect(
        more.menuItems.map((e) => e.value),
        containsAll(['cameras', 'details', 'help', 'settings']),
      );
      expect(find.byIcon(CupertinoIcons.circle), findsNothing);

      await tester.tap(find.byIcon(CupertinoIcons.ellipsis));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoActionSheet), findsOneWidget);
      expect(find.byType(PopupMenuItem<String>), findsNothing);
      await tester.tap(find.text('录播设置'));
      await tester.pumpAndSettle();
      expect(find.text('课程录播设置'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      debugUsesIosLiquidGlass = true;
      settings.fitCover = !settings.fitCover;
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(CNPopupMenuButton), findsOneWidget);
      debugUsesIosLiquidGlass = false;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 600));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'mobile fullscreen orientation settings control rotation without locking subsequent physical rotation',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(390, 844);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);

      const fullscreenChannel = MethodChannel('techpie/player_fullscreen');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final orientationRequests = <String>[];
      messenger.setMockMethodCallHandler(fullscreenChannel, (call) async {
        if (call.method == 'setOrientation') {
          orientationRequests.add(call.arguments as String);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(fullscreenChannel, null));

      final settings = ElrcSettings(storage: prefs);
      expect(settings.fullscreenLandscape, isTrue);
      expect(settings.exitFullscreenPortrait, isTrue);
      await _open(tester, settings);

      // Default portrait -> tap fullscreen requests landscape.
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      expect(orientationRequests, ['landscape']);
      view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();

      // Default landscape fullscreen -> tap exit fullscreen requests portrait.
      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pumpAndSettle();
      expect(orientationRequests, ['landscape', 'portrait']);
      view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(find.byTooltip('全屏'), findsOneWidget);

      // Subsequent physical rotation must still enter and exit fullscreen freely.
      view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(find.byTooltip('全屏'), findsOneWidget);

      // Disable both auto-rotation preferences and verify persistence + no rotation calls.
      settings.fullscreenLandscape = false;
      settings.exitFullscreenPortrait = false;
      expect(ElrcSettings(storage: prefs).fullscreenLandscape, isFalse);
      expect(ElrcSettings(storage: prefs).exitFullscreenPortrait, isFalse);
      orientationRequests.clear();

      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      expect(orientationRequests, isEmpty);
      expect(find.byTooltip('退出全屏'), findsOneWidget);

      view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pumpAndSettle();
      expect(orientationRequests, isEmpty);
      expect(find.byTooltip('全屏'), findsOneWidget);

      // Verify settings sheet exposes both options on mobile.
      unawaited(showElrcSettings(tester.element(find.byType(ElrcPlayerPage)), settings));
      await tester.pumpAndSettle();
      expect(find.text('竖屏点击全屏后'), findsOneWidget);
      expect(find.text('保持竖屏'), findsOneWidget);
      expect(find.text('退出横屏全屏后自动回归竖屏'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets(
    'spurious didChangeMetrics during horizontal drag keeps ElrcPlayerPage scrub preview alive',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(390, 844);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);

      final settings = ElrcSettings();
      final video = await _open(tester, settings);
      final before = video.seeks.length;
      final area = tester.getRect(find.byType(ElrcVideoGestures));
      final drag = await tester.startGesture(area.topLeft + const Offset(100, 70), pointer: 21);
      await drag.moveBy(const Offset(30, 0));
      await drag.moveBy(const Offset(30, 0));
      await tester.pump();
      expect(find.byType(ElrcSeekHint), findsOneWidget);
      expect(find.text('慢速调整'), findsOneWidget);

      tester.binding.handleMetricsChanged();
      await tester.pump();
      expect(find.byType(ElrcSeekHint), findsOneWidget);
      expect(find.text('慢速调整'), findsOneWidget);

      await drag.moveBy(const Offset(60, 0));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(video.seeks, hasLength(before + 1));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'desktop mouse wheel adjusts volume only in fullscreen and supports player-volume fallback',
    (tester) async {
      addTearDown(() => debugDesktopTouchScreen = null);
      debugDesktopTouchScreen = false;
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(1280, 720);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);

      const channel = MethodChannel('techpie/player_fullscreen');
      final messenger = tester.binding.defaultBinaryMessenger;
      var nativeVolume = .4;
      final writes = <double>[];
      var nativeAvailable = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'hasTouchScreen':
            return false;
          case 'mediaVolume':
            if (!nativeAvailable) throw MissingPluginException();
            return nativeVolume;
          case 'setMediaVolume':
            if (!nativeAvailable) throw MissingPluginException();
            nativeVolume = (call.arguments as double).clamp(0.0, 1.0);
            writes.add(nativeVolume);
            return nativeVolume;
          case 'enter':
          case 'exit':
            return null;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final video = await _open(tester, ElrcSettings()..layout = 'single');
      final inlineArea = tester.getRect(find.byType(ElrcVideoGestures));
      final wheel = TestPointer(7, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(wheel.hover(inlineArea.center, view: tester.view));
      await tester.sendEventToBinding(wheel.scroll(const Offset(0, -120), view: tester.view));
      await tester.pump(const Duration(milliseconds: 50));
      expect(writes, isEmpty);

      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      final fullArea = tester.getRect(find.byType(ElrcVideoGestures));
      await tester.sendEventToBinding(wheel.hover(fullArea.center, view: tester.view));
      await tester.sendEventToBinding(wheel.scroll(const Offset(0, -120), view: tester.view));
      await tester.pump(const Duration(milliseconds: 50));
      expect(writes, [closeTo(.45, .001)]);
      expect(find.text('45%'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));

      // When native system volume is unavailable on desktop, wheel falls back to decoder gain.
      nativeAvailable = false;
      await tester.sendEventToBinding(wheel.scroll(const Offset(0, 120), view: tester.view));
      await tester.pump(const Duration(milliseconds: 50));
      expect(video.volumes[0], closeTo(.95, .001));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'desktop enables touch gestures automatically for touch input and allows mouse only when forced',
    (tester) async {
      addTearDown(() {
        debugDesktopTouchScreen = null;
        desktopTouchAvailable.value = false;
      });
      debugDesktopTouchScreen = null;
      desktopTouchAvailable.value = false;
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(1280, 720);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);

      const channel = MethodChannel('techpie/player_fullscreen');
      final messenger = tester.binding.defaultBinaryMessenger;
      var nativeVolume = .32;
      final writes = <double>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'hasTouchScreen':
            return false;
          case 'mediaVolume':
            return nativeVolume;
          case 'setMediaVolume':
            nativeVolume = (call.arguments as double).clamp(0.0, 1.0);
            writes.add(nativeVolume);
            return nativeVolume;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final settings = ElrcSettings()..layout = 'single';
      final video = await _open(tester, settings);
      final area = tester.getRect(find.byType(ElrcVideoGestures));

      // Mouse vertical drag is ignored by default on desktop.
      final mouseDrag = await tester.startGesture(
        area.centerRight - const Offset(48, 0),
        kind: PointerDeviceKind.mouse,
      );
      await mouseDrag.moveBy(const Offset(0, -30));
      await mouseDrag.moveBy(Offset(0, -area.height * .2));
      await mouseDrag.up();
      await tester.pump(const Duration(milliseconds: 60));
      expect(writes, isEmpty);
      expect(desktopTouchAvailable.value, isFalse);

      // Touch vertical drag works immediately without enabling extra settings.
      final touchDrag = await tester.startGesture(
        area.centerRight - const Offset(48, 0),
        kind: PointerDeviceKind.touch,
      );
      await touchDrag.moveBy(const Offset(0, -30));
      await touchDrag.moveBy(Offset(0, -area.height * .2));
      await touchDrag.up();
      await tester.pump(const Duration(milliseconds: 60));
      expect(writes.last, closeTo(.52, .01));
      expect(desktopTouchAvailable.value, isTrue);

      // Enabling forceTouchGestures allows mouse dragging to adjust volume and scrub.
      settings.forceTouchGestures = true;
      await tester.pump();
      final beforeCount = writes.length;
      final forcedMouseDrag = await tester.startGesture(
        area.centerRight - const Offset(48, 0),
        kind: PointerDeviceKind.mouse,
      );
      await forcedMouseDrag.moveBy(const Offset(0, -30));
      await forcedMouseDrag.moveBy(Offset(0, -area.height * .15));
      await forcedMouseDrag.up();
      await tester.pump(const Duration(milliseconds: 60));
      expect(writes.length, greaterThan(beforeCount));
      expect(writes.last, closeTo(.67, .02));
      expect(video.volumes[0], isNot(0));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'long press triggers temporary hold speed at 360ms with tabHold haptic feedback',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.display.size = tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.display.resetSize);
      addTearDown(tester.view.reset);

      const feedback = MethodChannel('techpie/feedback');
      final messenger = tester.binding.defaultBinaryMessenger;
      final haptics = <String>[];
      messenger.setMockMethodCallHandler(feedback, (call) async {
        if (call.method == 'play') {
          haptics.add((call.arguments as Map<Object?, Object?>)['id'] as String);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(feedback, null));

      final settings = ElrcSettings()..holdSpeed = 3;
      final video = await _open(tester, settings);
      final center = tester.getCenter(find.byType(ElrcVideoGestures));

      final hold = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 300));
      expect(video.speeds[0], isNot(3));
      expect(haptics, isEmpty);

      await tester.pump(const Duration(milliseconds: 70));
      await tester.pump();
      expect(video.speeds[0], 3);
      expect(haptics, ['tabHold']);

      await hold.up();
      await tester.pump();
      expect(video.speeds[0], 1);
      expect(haptics, ['tabHold']);

      settings.haptics = false;
      final quietHold = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 370));
      await tester.pump();
      expect(video.speeds[0], 3);
      expect(haptics, ['tabHold']);
      await quietHold.up();
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets(
    'desktop player avoids double top inset and persists draggable video/study height split',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = await SharedPreferences.getInstance();
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(1280, 800);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);

      final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('elrc-split-')))!;
      addTearDown(() => folder.delete(recursive: true));
      const course = ElrcCourse('课程', 'split');
      final lesson = ElrcLesson(
        courseId: course.courseId,
        courseNo: 'A',
        week: '1',
        weekDay: '1',
        weekDate: '',
        section: '1',
        scheduleIds: ['split'],
      );
      final settings = ElrcSettings(storage: storage)..desktopHelpSeen = true;
      late ElrcStudyStore store;
      await tester.runAsync(() async {
        store = ElrcStudyStore(
          account: 'split',
          root: folder,
          image: (_) async => null,
          fetch: (_, __, kind, ___) async => kind == ElrcStudyKind.knowledge
              ? [
                  {'chapterTitle': '示例章节', 'inPoint': 0},
                ]
              : null,
        )..settings = settings;
        await store.load(course, lesson);
      });
      addTearDown(store.dispose);

      await _open(
        tester,
        settings,
        study: PlayerStudy(store, course, lesson, settings),
      );
      final backBottom = tester.getBottomLeft(find.byTooltip('返回')).dy;
      final gestureRect = tester.getRect(find.byType(ElrcVideoGestures));
      // Verify the video starts directly beneath the top bar without a second ~56dp gap.
      expect(gestureRect.top, lessThanOrEqualTo(backBottom + 16));

      final splitter = find.byKey(const ValueKey('elrc-player-height-splitter'));
      expect(splitter, findsOneWidget);
      final initialHeight = gestureRect.height;
      await tester.drag(splitter, const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(ElrcVideoGestures)).height, lessThan(initialHeight - 80));
      final persisted = ElrcSettings(storage: storage).playerHeightRatio;
      expect(persisted, isNotNull);

      await tester.tap(splitter);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(splitter);
      await tester.pumpAndSettle();
      expect(ElrcSettings(storage: storage).playerHeightRatio, isNull);

      await tester.tap(find.byTooltip('字幕'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('字幕语言'), findsOneWidget);
      await tester.tap(find.text('英文'));
      await tester.pumpAndSettle();
      expect(settings.captions, 'en');
      final beforeSize = settings.subtitleSize;
      await tester.tap(find.byTooltip('增大字号'));
      await tester.pumpAndSettle();
      expect(settings.subtitleSize, beforeSize + 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('字幕语言'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows fullscreen enter, study panel toggle, resize exit and pop cause no framework errors',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(1280, 800);
      addTearDown(view.display.resetSize);
      addTearDown(view.reset);

      final folder =
          (await tester.runAsync(() => Directory.systemTemp.createTemp('elrc-full-exit-')))!;
      addTearDown(() => folder.delete(recursive: true));
      const course = ElrcCourse('课程', 'exit');
      final lesson = ElrcLesson(
        courseId: course.courseId,
        courseNo: 'A',
        week: '1',
        weekDay: '1',
        weekDate: '',
        section: '1',
        scheduleIds: ['exit'],
      );
      final settings = ElrcSettings()..desktopHelpSeen = true;
      late ElrcStudyStore store;
      await tester.runAsync(() async {
        store = ElrcStudyStore(
          account: 'exit',
          root: folder,
          image: (_) async => null,
          fetch: (_, __, kind, ___) async => switch (kind) {
            ElrcStudyKind.knowledge => [
                {'chapterTitle': '第一章', 'inPoint': 0},
              ],
            ElrcStudyKind.ppt => [
                {'keyFrameNo': 25, 'ocr': '幻灯片内容', 'description': '第一页'},
              ],
            _ => null,
          },
        )..settings = settings;
        await store.load(course, lesson);
      });
      addTearDown(store.dispose);

      final original = VideoPlayerPlatform.instance;
      final video = _Video();
      VideoPlayerPlatform.instance = video;
      addTearDown(() => VideoPlayerPlatform.instance = original);

      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          home: const Scaffold(body: Center(child: Text('主菜单'))),
        ),
      );
      unawaited(
        nav.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => ElrcPlayerPage(
              logger: DebugLogger(),
              courseName: course.name,
              lessonTitle: lesson.title,
              study: store,
              course: course,
              lesson: lesson,
              settings: settings,
              directory: const ColoredBox(color: Colors.transparent, child: Text('课程目录')),
              sources: [
                for (final label in ['屏幕画面', '全景画面', '教师画面'])
                  ElrcSource(label, Uri.https('example.org', '/$label')),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('课程目录'), findsOneWidget);
      expect(find.byType(VideoPlayer), findsNWidgets(3));
      // Desktop inline places the timeline above actions, aligns edges to 16dp,
      // and shows the current mark title next to the timestamp.
      final inlineTimeline = tester.getRect(find.byType(ElrcTimeline));
      final inlinePlay = tester.getRect(find.byTooltip('暂停'));
      final inlineFull = tester.getRect(find.byTooltip('全屏'));
      expect(inlinePlay.height, 32);
      expect(inlineFull.height, 32);
      expect(inlinePlay.top - (inlineTimeline.center.dy + 2.5), inInclusiveRange(8, 10));
      expect(inlinePlay.left + 5, closeTo(inlineTimeline.left + 16, 0.5));
      expect(inlineFull.right - 5, closeTo(inlineTimeline.right - 16, 0.5));
      expect(find.text('·  第一章'), findsOneWidget);

      // Sub-second playback ticks should not rebuild ElrcStudyPanel until a new second begins.
      final panelFinder = find.byType(ElrcStudyPanel);
      final initialPanel = tester.widget<ElrcStudyPanel>(panelFinder);
      final primaryController = tester.widget<VideoPlayer>(find.byType(VideoPlayer).first).controller;
      primaryController.value =
          primaryController.value.copyWith(position: const Duration(milliseconds: 200));
      await tester.pump();
      expect(tester.widget<ElrcStudyPanel>(panelFinder), same(initialPanel));
      primaryController.value =
          primaryController.value.copyWith(position: const Duration(milliseconds: 850));
      await tester.pump();
      expect(tester.widget<ElrcStudyPanel>(panelFinder), same(initialPanel));
      primaryController.value =
          primaryController.value.copyWith(position: const Duration(milliseconds: 1100));
      await tester.pump();
      expect(tester.widget<ElrcStudyPanel>(panelFinder).position.inSeconds, 1);

      // Enter fullscreen, open materials, switch tab, resize window, exit fullscreen, then pop.
      await tester.tap(find.byTooltip('全屏'));
      view.display.size = view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(VideoPlayer), findsNWidgets(3));
      expect(video.events, hasLength(3));
      final fullTimeline = tester.getRect(find.byType(ElrcTimeline));
      final fullSkip = tester.getRect(find.byTooltip('后退 10 秒'));
      final fullExit = tester.getRect(find.text('退出全屏'));
      expect(fullSkip.top - (fullTimeline.center.dy + 2.5), inInclusiveRange(8, 10));
      expect(fullSkip.left + 4, closeTo(fullTimeline.left + 16, 0.5));
      expect(fullExit.right, closeTo(fullTimeline.right - 16, 0.5));

      await tester.tap(find.text('资料'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('PPT'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text('第一页'), findsOneWidget);

      await tester.tap(find.text('退出全屏'));
      view.display.size = view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('课程目录'), findsOneWidget);
      expect(find.text('第一页'), findsOneWidget);
      expect(video.events, hasLength(3));

      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('主菜单'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
