import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/services/elrc_settings.dart';
import 'package:techpie/widgets/elrc_player_gestures.dart';

void main() {
  late ElrcSettings settings;
  final changes = <(int, bool)>[];
  final finishes = <bool>[];

  Future<TestGesture> start(WidgetTester tester, {double width = 400}) async {
    changes.clear();
    finishes.clear();
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              height: 120,
              child: ElrcVideoGestures(
                mobile: true,
                locked: false,
                settings: settings,
                volume: .5,
                tap: () => fail('unexpected tap'),
                doubleTap: (_) => fail('unexpected double tap'),
                menu: (_) {},
                hold: (_) {},
                setVolume: (_) => fail('unexpected volume change'),
                info: (_) {},
                scrub: (d, c) => changes.add((d.inMilliseconds, c)),
                finish: finishes.add,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
    final drag = await tester.startGesture(const Offset(60, 30), pointer: 1);
    await drag.moveBy(const Offset(30, 0));
    await drag.moveBy(const Offset(40, 0));
    await tester.pump();
    return drag;
  }

  testWidgets('changing bands integrates only new travel and edges can be left', (tester) async {
    settings = ElrcSettings()..sensitivity = .5;
    final drag = await start(tester);
    expect(changes.last, (2250, false));
    await drag.moveBy(const Offset(0, 65));
    expect(changes.last, (2250, false));
    await drag.moveBy(const Offset(40, 0));
    expect(changes.last, (9000, false));
    for (final x in [2.0, 398.0, 410.0]) {
      await drag.moveTo(Offset(x, 95));
      expect(changes.last.$2, isTrue);
      await drag.moveTo(const Offset(170, 95));
      expect(changes.last, (9000, false));
    }
    await drag.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(finishes, [false]);
  });

  testWidgets('second finger confirms without changing the seek, scoped to account',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    settings = ElrcSettings(storage: prefs, account: 'a');
    final drag = await start(tester, width: 208);
    final before = changes.length;
    await tester.tap(find.text('隐藏提示'), pointer: 2);
    await tester.pump();
    expect(settings.scrubHints, isTrue);
    await tester.tap(find.textContaining('确认隐藏'), pointer: 3);
    await tester.pump();
    expect(find.text('慢速'), findsNothing);
    expect(changes, hasLength(before));
    expect(finishes, isEmpty);
    expect(ElrcSettings(storage: prefs, account: 'a').scrubHints, isFalse);
    expect(ElrcSettings(storage: prefs, account: 'b').scrubHints, isTrue);
    await drag.moveTo(const Offset(205, 30));
    await drag.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(finishes, [true]);
    settings.scrubHints = true;
    final next = await start(tester);
    expect(find.text('隐藏提示'), findsOneWidget);
    await next.cancel();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(finishes, [true]);
    expect(find.text('隐藏提示'), findsNothing);
  });

  testWidgets('spurious metrics callbacks without resize do not cancel an active scrub',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    settings = ElrcSettings()..sensitivity = 1;
    final drag = await start(tester, width: 400);
    expect(find.text('慢速'), findsOneWidget);
    expect(find.text('隐藏提示'), findsOneWidget);

    // Simulate iOS firing didChangeMetrics with identical logical dimensions.
    tester.binding.handleMetricsChanged();
    await tester.pump();
    expect(finishes, isEmpty);
    expect(find.text('慢速'), findsOneWidget);

    final before = changes.last.$1;
    await drag.moveBy(const Offset(40, 0));
    await tester.pump();
    expect(changes.last.$1, greaterThan(before));
    expect(finishes, isEmpty);

    // An actual viewport resize (e.g. rotation) must still cancel cleanly.
    tester.view.physicalSize = const Size(800, 400);
    await tester.pump();
    expect(finishes, [true]);
    expect(find.text('慢速'), findsNothing);
    await drag.up();
    await tester.pump(const Duration(milliseconds: 100));
  });
}
