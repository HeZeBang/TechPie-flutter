import 'dart:ui' as ui;

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/utils/platform.dart';
import 'package:techpie/widgets/elrc_player_timeline.dart';
import 'package:video_player/video_player.dart' show DurationRange;

void main() {
  final seeks = <double>[];
  final changes = <double>[];
  var cancelled = 0;

  Future<Rect> mount(WidgetTester tester) async {
    seeks.clear();
    changes.clear();
    cancelled = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Center(
            child: MediaQuery(
              data: const MediaQueryData(systemGestureInsets: EdgeInsets.symmetric(horizontal: 24)),
              child: SizedBox(
                width: 480,
                height: 48,
                child: ElrcTimeline(
                  duration: 100000,
                  position: 20000,
                  marks: const [
                    (time: Duration(seconds: 1), title: '开头', text: '', subpoint: false),
                    (time: Duration(seconds: 2), title: '子要点', text: '说明', subpoint: true),
                    (time: Duration(seconds: 99), title: '结尾', text: '', subpoint: true),
                  ],
                  ranges: const [],
                  onChanged: changes.add,
                  onSeek: seeks.add,
                  onCancel: () => cancelled++,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return tester.getRect(find.byType(Slider));
  }

  testWidgets(
    'iOS keeps chapter taps on the same rail with either system material',
    (tester) async {
      debugForceDirectIosUiKitViews = true;
      addTearDown(() {
        debugForceDirectIosUiKitViews = false;
        debugUsesIosLiquidGlass = false;
      });
      for (final glass in [false, true]) {
        debugUsesIosLiquidGlass = glass;
        final rect = await mount(tester);
        // Let the plugin's first-frame platform view guard finish.
        if (glass) await tester.pump(const Duration(milliseconds: 600));
        final material = glass ? find.byType(LiquidGlassContainer) : find.byType(UiKitView);
        if (!glass) {
          expect(tester.widget<UiKitView>(material).viewType, 'techpie/elrc_timeline_blur');
        }
        expect(tester.getRect(material).center, rect.center);
        await tester.tapAt(rect.centerLeft + const Offset(49, 0));
        expect(seeks, [2000]);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('hover follows dense subpoints, stays inside and leaves taps alone', (tester) async {
    final rect = await mount(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    final card = find.byKey(const ValueKey('elrc-mark-card'));
    final point = rect.centerLeft + const Offset(49, 0);
    await mouse.moveTo(point);
    await tester.pump();
    expect(find.text('子要点'), findsOneWidget);
    expect(find.text('说明'), findsOneWidget);
    expect(find.textContaining('00:02  ·  附近 2'), findsOneWidget);
    expect(tester.getRect(card).left, rect.left);
    // Moving 1px while staying on the same hovered mark must not rebuild Slider.
    final sliderOnMark = tester.widget<Slider>(find.byType(Slider));
    await mouse.moveTo(point + const Offset(1, 0));
    await tester.pump();
    expect(tester.widget<Slider>(find.byType(Slider)), same(sliderOnMark));
    // Moving across empty space must not rebuild Slider on each pixel.
    await mouse.moveTo(rect.center);
    await tester.pump();
    expect(card, findsNothing);
    final sliderEmpty = tester.widget<Slider>(find.byType(Slider));
    await mouse.moveTo(rect.center + const Offset(1, 0));
    await tester.pump();
    expect(tester.widget<Slider>(find.byType(Slider)), same(sliderEmpty));
    await mouse.moveTo(rect.center + const Offset(12, 0));
    await tester.pump();
    expect(tester.widget<Slider>(find.byType(Slider)), same(sliderEmpty));
    await mouse.moveTo(rect.centerRight - const Offset(44, 0));
    await tester.pump();
    expect(find.text('结尾'), findsOneWidget);
    expect(tester.getRect(card).right, rect.right);
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(card, findsNothing);
    expect(seeks, isEmpty);
    await tester.tapAt(point);
    await tester.pump();
    expect(seeks, [2000]);
  });

  testWidgets('edge hit targets clamp, slider callbacks still work', (tester) async {
    final rect = await mount(tester);
    expect(rect.height, 48);
    await tester.tapAt(rect.centerLeft + const Offset(32, 16));
    await tester.tapAt(rect.centerRight - const Offset(32, 16));
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(35000);
    slider.onChangeEnd!(35000);
    expect(seeks, [0, 100000, 35000]);
    expect(changes.last, 35000);
  });

  testWidgets('system cancel and background never commit a seek', (tester) async {
    final rect = await mount(tester);
    for (var i = 0; i < 2; i++) {
      final drag = await tester.startGesture(rect.center);
      await drag.moveBy(const Offset(50, 0));
      await tester.pump();
      expect(changes, isNotEmpty);
      if (i == 0) {
        await drag.cancel();
      } else {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await drag.up();
      }
      await tester.pump();
      expect(cancelled, i + 1);
      expect(seeks, isEmpty);
    }
    await tester.tapAt(rect.center);
    await tester.pump();
    expect(seeks, [50000]);
  });

  testWidgets('leaving either vertical edge and inset-only metrics keep the slider active',
      (tester) async {
    final rect = await mount(tester);
    for (final dy in [-225.0, 225.0]) {
      final drag = await tester.startGesture(rect.center);
      await drag.moveBy(const Offset(40, 0));
      await tester.pump();
      final before = changes.last;
      await drag.moveBy(Offset(0, dy));
      tester.binding.handleMetricsChanged();
      await tester.pump();
      await drag.moveBy(const Offset(80, 0));
      await drag.up();
      await tester.pump();
      expect(seeks.last, closeTo(before + 20000, 1));
    }
    expect(cancelled, 0);
    expect(seeks, hasLength(2));
  });

  testWidgets('the cancel pill completely removes time, offset, chapter and speed', (tester) async {
    Future<void> hint(bool cancelled) => tester.pumpWidget(
          MaterialApp(
            home: Material(
              child: Center(
                child: SizedBox(
                  width: 330,
                  child: ElrcSeekHint(
                    time: const Duration(minutes: 3),
                    duration: const Duration(minutes: 12),
                    marks: const [
                      (time: Duration.zero, title: '第一章', text: '', subpoint: false),
                      (time: Duration(minutes: 2), title: '小节', text: '', subpoint: true),
                    ],
                    delta: const Duration(seconds: 7),
                    cancelled: cancelled,
                    slow: true,
                  ),
                ),
              ),
            ),
          ),
        );
    await hint(false);
    final labels = ['03:00', '12:00', '+7 秒', '第一章  ›  小节', '慢速调整'];
    for (final label in labels) {
      expect(find.textContaining(label), findsOneWidget);
    }
    await hint(true);
    for (final label in labels) {
      expect(find.textContaining(label), findsNothing);
    }
    expect(find.text('松开取消跳转'), findsOneWidget);
    expect(find.byType(Text), findsOneWidget);
  });

  testWidgets('chapter gaps are transparent and both tick types are flush in 9 and 5 dp segments',
      (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 432,
                height: 48,
                child: ElrcTimeline(
                  duration: 100000,
                  position: 10000,
                  emphasized: true,
                  marks: const [
                    (time: Duration.zero, title: '第一章', text: '', subpoint: false),
                    (time: Duration(seconds: 25), title: '第一点', text: '', subpoint: true),
                    (time: Duration(seconds: 50), title: '第二章', text: '', subpoint: false),
                    (time: Duration(seconds: 75), title: '第二点', text: '', subpoint: true),
                  ],
                  bookmarks: const [Duration(seconds: 35), Duration(seconds: 85)],
                  buffered: [DurationRange(const Duration(seconds: 20), const Duration(seconds: 62))],
                  ranges: const [(64000, 70000)],
                  onChanged: changes.add,
                  onSeek: seeks.add,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final data = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 4);
      try {
        return await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      } finally {
        image.dispose();
      }
    });
    int pixel(int x, int y) => data!.getUint32((y * 432 * 4 + x) * 4);
    int alpha(int x, int y) => pixel(x, y) & 255;
    // Four device pixels per logical unit make 1.5, 2.5 and 3.5 dp exact.
    const row = 24 * 4;
    // Played segment uses dark TechRed brand color; unplayed buffered region
    // is brighter than unbuffered; watched history sits cleanly below the rail.
    final played = pixel(30 * 4, row);
    expect((played >> 24) & 255, greaterThan((played >> 16) & 255));
    expect((played >> 24) & 255, greaterThan((played >> 8) & 255));
    expect(alpha(240 * 4, row), greaterThan(alpha(300 * 4, row)));
    expect(pixel(276 * 4, row), pixel(300 * 4, row));
    final trace = [
      for (var y = 27 * 4; y < 34 * 4; y++)
        if (alpha(276 * 4, y) > 0) y,
    ];
    expect(trace, hasLength(6));
    expect(alpha(300 * 4, trace.first), 0);
    expect(
      [
        for (var x = 210 * 4; x < 222 * 4; x++)
          if (alpha(x, row) == 0) x,
      ],
      hasLength(14),
    );
    for (final (x, height) in [(116, 36), (156, 36), (316, 20), (356, 20)]) {
      final filled = [
        for (var y = 0; y < 48 * 4; y++)
          if (alpha(x * 4, y) > 0) y,
      ];
      expect(filled, hasLength(height), reason: 'x = $x');
      expect(filled.first, row - height ~/ 2);
      expect(filled.last, row + height ~/ 2 - 1);
    }
    expect(alpha(116 * 4, row), greaterThan(alpha(316 * 4, row)));
    for (final center in [116, 316]) {
      final base = alpha((center - 3) * 4, row);
      expect(
        [
          for (var x = center * 4 - 8; x < center * 4 + 8; x++)
            if (alpha(x, row) > base) x,
        ],
        hasLength(6),
      );
    }
    for (final center in [156, 356]) {
      expect(
        [
          for (var x = center * 4 - 8; x < center * 4 + 8; x++)
            if (pixel(x, row) == 0xfbbf24ff) x,
        ],
        hasLength(10),
      );
    }
  });
}
