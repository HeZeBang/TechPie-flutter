import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/widgets/elrc_player_timeline.dart';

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

  testWidgets('cancel, outside release and background never commit a seek', (tester) async {
    final rect = await mount(tester);
    for (var i = 0; i < 3; i++) {
      final drag = await tester.startGesture(rect.center);
      await drag.moveBy(const Offset(50, 0));
      await tester.pump();
      expect(changes, isNotEmpty);
      if (i == 0) {
        await drag.cancel();
      } else {
        if (i == 1) {
          await drag.moveBy(const Offset(0, -80));
        } else {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        }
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
}
