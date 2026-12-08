import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/utils/platform.dart';
import 'package:techpie/widgets/adaptive_switch.dart';
import 'package:techpie/widgets/design_system/tp_list_row.dart';

const _platforms = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

void main() {
  testWidgets('switch taps and row taps each change the value only once', variant: _platforms,
      (tester) async {
    var value = false;
    var rowTaps = 0;
    final changes = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              void change(bool next) => setState(() {
                    changes.add(next);
                    value = next;
                  });
              return TpListRow(
                title: '课前与考前提醒',
                trailing: AdaptiveSwitch(value: value, onChanged: change),
                onTap: () {
                  rowTaps++;
                  change(!value);
                },
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.byType(AdaptiveSwitch));
    await tester.pumpAndSettle();
    expect(value, isTrue);
    expect(changes, [true]);
    expect(rowTaps, 0);

    await tester.tap(find.byType(AdaptiveSwitch));
    await tester.pumpAndSettle();
    expect(value, isFalse);
    expect(changes, [true, false]);
    expect(rowTaps, 0);

    await tester.tap(find.text('课前与考前提醒'));
    await tester.pumpAndSettle();
    expect(value, isTrue);
    expect(changes, [true, false, true]);
    expect(rowTaps, 1);
  });

  testWidgets('a disabled switch never falls through to the active row', variant: _platforms,
      (tester) async {
    var rowTaps = 0;
    final changes = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TpListRow(
            title: '提醒设置',
            trailing: AdaptiveSwitch(
              value: false,
              enabled: false,
              onChanged: changes.add,
            ),
            onTap: () => rowTaps++,
          ),
        ),
      ),
    );

    await tester.tap(find.byType(AdaptiveSwitch));
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
    expect(rowTaps, 0);
    await tester.tap(find.text('提醒设置'));
    await tester.pumpAndSettle();
    expect(rowTaps, 1);
  });

  testWidgets('a vertical drag over a switch scrolls without toggling', variant: _platforms,
      (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final changes = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: controller,
            children: [
              AdaptiveSwitchRow(
                title: '课前与考前提醒',
                value: false,
                onChanged: changes.add,
              ),
              const SizedBox(height: 2000),
            ],
          ),
        ),
      ),
    );

    await tester.drag(find.byType(AdaptiveSwitch), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
    expect(changes, isEmpty);
  });

  testWidgets('horizontal switch drags do not also activate the row', variant: _platforms,
      (tester) async {
    var value = false;
    var rowTaps = 0;
    final changes = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return TpListRow(
                title: '提醒设置',
                trailing: AdaptiveSwitch(
                  value: value,
                  onChanged: (next) => setState(() {
                    changes.add(next);
                    value = next;
                  }),
                ),
                onTap: () => rowTaps++,
              );
            },
          ),
        ),
      ),
    );

    await tester.drag(find.byType(AdaptiveSwitch), const Offset(100, 0));
    await tester.pumpAndSettle();
    expect(value, isTrue);
    expect(changes, [true]);
    expect(rowTaps, 0);
  });

  testWidgets('native switch callbacks do not also activate the row',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS), (tester) async {
    debugForceDirectIosUiKitViews = true;
    addTearDown(() => debugForceDirectIosUiKitViews = false);
    final messenger = tester.binding.defaultBinaryMessenger;
    int? viewId;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
      if (call.method == 'create') {
        final arguments = call.arguments as Map<Object?, Object?>;
        viewId = arguments['id'] as int;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform_views, null),
    );
    var value = false;
    var rowTaps = 0;
    final changes = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              void change(bool next) => setState(() {
                    changes.add(next);
                    value = next;
                  });
              return TpListRow(
                title: '课前与考前提醒',
                trailing: AdaptiveSwitch(value: value, onChanged: change),
                onTap: () {
                  rowTaps++;
                  change(!value);
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(viewId, isNotNull);
    final channel = MethodChannel('CupertinoNativeSwitch_$viewId');
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(AdaptiveSwitch)),
    );
    await gesture.up();
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('valueChanged', {'value': true}),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(value, isTrue);
    expect(changes, [true]);
    expect(rowTaps, 0);
  });
}
