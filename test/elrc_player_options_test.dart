import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/services/elrc_client.dart';
import 'package:techpie/services/elrc_settings.dart';
import 'package:techpie/utils/platform.dart';
import 'package:techpie/widgets/adaptive_select.dart';
import 'package:techpie/widgets/elrc_player_menus.dart';
import 'package:techpie/widgets/elrc_settings_sheet.dart';
import 'package:techpie/widgets/ios/ios_native_select.dart';

Future<BuildContext> _host(WidgetTester tester, {double width = 390, double scale = 1}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 844);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: true,
          textScaler: TextScaler.linear(scale),
        ),
        child: child!,
      ),
      home: const Scaffold(),
    ),
  );
  return tester.element(find.byType(Scaffold));
}

void main() {
  test('legacy hints do not enable dividers, rates normalize and preferences stay local', () async {
    SharedPreferences.setMockInitialValues({
      'elrc.v1.a.player': '{"scrubHints":true,"speed":4.25}',
    });
    final storage = await SharedPreferences.getInstance();
    ElrcSettings read(String user) => ElrcSettings(storage: storage, account: user);
    final s = read('a');
    expect(s.speed, 3);
    expect(s.scrubHints, isFalse);
    expect(s.summaryExpanded, isFalse);
    s.speed = .1;
    expect(s.speed, .5);
    s
      ..speed = 1.339
      ..scrubHints = true
      ..haptics = false
      ..followRotation = false;
    final restored = read('a');
    expect(restored.speed, 1.35);
    expect(restored.scrubHints, isTrue);
    expect(restored.haptics, isFalse);
    expect(restored.followRotation, isFalse);
    expect(read('b').scrubHints, isFalse);
    restored.reset();
    expect(restored.haptics, isTrue);
    expect(restored.followRotation, isTrue);
    expect(restored.scrubHints, isFalse);
  });

  testWidgets('mobile lesson persists only after acknowledgement and supports review',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await SharedPreferences.getInstance();
    final context = await _host(tester, width: 300, scale: 1.6);
    final s = ElrcSettings(storage: storage);
    unawaited(showElrcHelp(context, s, mobile: true));
    await tester.pumpAndSettle();
    for (final name in ['上慢下快', '双击连点', '左右上下滑']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(ElrcSettings(storage: storage).phoneHelpSeen, isFalse);
    await tester.ensureVisible(find.text('知道了'));
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(ElrcSettings(storage: storage).phoneHelpSeen, isTrue);
    unawaited(showElrcHelp(context, s, mobile: true));
    await tester.pumpAndSettle();
    expect(find.text('上慢下快'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ruler previews, snaps, ticks once per quarter and respects haptic preferences',
      (tester) async {
    final context = await _host(tester);
    final settings = ElrcSettings();
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('techpie/feedback');
    final ticks = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      ticks.add(call.arguments['id'] as String);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    unawaited(showElrcSpeed(context, settings));
    await tester.pumpAndSettle();
    expect(find.byKey(TpBottomSheet.sheetKey), findsOneWidget);
    expect(find.byType(TpChip), findsWidgets);
    final ruler = find.byKey(const ValueKey('elrc-speed-ruler'));
    final gesture = await tester.startGesture(tester.getCenter(ruler));
    await gesture.moveBy(const Offset(-72, 0));
    await tester.pumpAndSettle();
    expect(find.text('1.30×'), findsOneWidget);
    expect(settings.speed, 1);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(settings.speed, 1.3);
    expect(ticks, ['selection']);
    await tester.tap(find.text('1.5×'));
    await tester.pumpAndSettle();
    expect(settings.speed, 1.5);
    settings.haptics = false;
    await tester.drag(ruler, const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(settings.speed, 3);
    expect(ticks, ['selection']);
    settings
      ..haptics = true
      ..gestures = false;
    await tester.drag(ruler, const Offset(700, 0));
    await tester.pumpAndSettle();
    expect(settings.speed, .5);
    expect(ticks, ['selection']);
  });

  testWidgets('camera layout changes preserve unique camera order and audio', (tester) async {
    final context = await _host(tester, width: 720);
    final sources = [
      for (final name in ['屏幕', '全景', '教师']) ElrcSource(name, Uri.https('example.org', name)),
    ];
    final result = showElrcCameras(context, sources, [2, 0, 1], ElrcSettings());
    await tester.pumpAndSettle();
    expect(find.byKey(TpBottomSheet.sheetKey), findsOneWidget);
    expect(find.byType(TpChip), findsWidgets);
    expect(find.byType(FilledButton), findsNothing);
    for (final name in ['仅主画面', '主画面 + 预览', '双画面', '同步平铺']) {
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('屏幕').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('教师').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('应用'));
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    final selection = (await result)!;
    expect(selection.layout, 'grid');
    expect(selection.indices, [0, 2, 1]);
    expect(selection.audio, '教师');
  });

  testWidgets(
    'gesture switch disables dependent controls without changing their preferences',
    (tester) async {
      final context = await _host(tester);
      final settings = ElrcSettings()..scrubHints = true;
      unawaited(showElrcSettings(context, settings));
      await tester.pumpAndSettle();
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        expect(find.byType(IosNativeSelect), findsWidgets);
      }
      final master = find.text('启用视频手势');
      await tester.scrollUntilVisible(
        master,
        200,
        scrollable:
            find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(master);
      await tester.pumpAndSettle();
      expect(settings.gestures, isFalse);
      expect(find.textContaining('标准档滑动四分之一屏约跳转 20 秒'), findsOneWidget);
      for (final label in ['横滑分区虚线', '播放器触觉反馈']) {
        final tile = find.ancestor(of: find.text(label), matching: find.byType(TpCell));
        expect(tester.widget<TpCell>(tile).enabled, isFalse);
      }
      final step = find.byWidgetPredicate(
        (widget) => widget is AdaptiveSelect && widget.accessibilityLabel == '双击快进 / 后退步长',
      );
      expect(tester.widget<AdaptiveSelect>(step).enabled, isFalse);
      await tester.tap(master);
      await tester.pumpAndSettle();
      expect(tester.widget<AdaptiveSelect>(step).enabled, isTrue);
      expect(settings.scrubHints, isTrue);
      expect(settings.haptics, isTrue);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets(
    'desktop help lists fullscreen wheel volume and settings adapt to touchscreen capability',
    (tester) async {
      addTearDown(() => debugDesktopTouchScreen = null);
      SharedPreferences.setMockInitialValues({});
      final storage = await SharedPreferences.getInstance();
      final context = await _host(tester, width: 720);
      final settings = ElrcSettings(storage: storage);

      debugDesktopTouchScreen = false;
      unawaited(showElrcHelp(context, settings, mobile: false));
      await tester.pumpAndSettle();
      expect(find.text('全屏滚轮'), findsOneWidget);
      expect(find.text('上下滚动调节音量'), findsOneWidget);
      expect(find.text('画面滑动'), findsNothing);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();

      unawaited(showElrcSettings(context, settings));
      await tester.pumpAndSettle();
      final forceToggle = find.text('强制启用触屏手势');
      await tester.scrollUntilVisible(
        forceToggle,
        200,
        scrollable:
            find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('启用触屏手势'), findsNothing);
      expect(find.textContaining('标准档滑动四分之一屏约跳转 20 秒'), findsOneWidget);
      expect(settings.forceTouchGestures, isFalse);
      final dividerTile = find.ancestor(of: find.text('横滑分区虚线'), matching: find.byType(TpCell));
      expect(tester.widget<TpCell>(dividerTile).enabled, isFalse);
      await tester.tap(forceToggle);
      await tester.pumpAndSettle();
      expect(settings.forceTouchGestures, isTrue);
      expect(ElrcSettings(storage: storage).forceTouchGestures, isTrue);
      expect(tester.widget<TpCell>(dividerTile).enabled, isTrue);

      // On a touchscreen desktop, touch gestures are shown and enabled by default.
      settings.forceTouchGestures = false;
      debugDesktopTouchScreen = true;
      await tester.pumpAndSettle();
      expect(find.text('启用触屏手势'), findsOneWidget);
      expect(settings.gestures, isTrue);
      expect(tester.widget<TpCell>(dividerTile).enabled, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'desktop speed, cameras and settings use popovers and right-side drawer instead of bottom sheets',
    (tester) async {
      final context = await _host(tester, width: 1200);
      final settings = ElrcSettings();

      unawaited(showElrcSpeed(context, settings));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byKey(TpPopoverButton.popoverKey), findsOneWidget);
      await tester.tap(find.text('2×'));
      await tester.pumpAndSettle();
      expect(settings.speed, 2.0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('播放倍速'), findsNothing);

      final sources = [
        for (final name in ['屏幕', '全景', '教师']) ElrcSource(name, Uri.https('example.org', name)),
      ];
      CameraSelection? live;
      unawaited(
        showElrcCameras(
          context,
          sources,
          [0, 1],
          settings,
          onChanged: (selection) => live = selection,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      await tester.tap(find.text('同步平铺'));
      await tester.pumpAndSettle();
      expect(live?.layout, 'grid');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('机位与音源'), findsNothing);

      unawaited(showElrcSettings(context, settings));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      final drawer = tester.getRect(find.byKey(const ValueKey('elrc-settings-drawer')));
      expect(drawer.right, closeTo(1200, 1));
      expect(drawer.width, inInclusiveRange(360, 440));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('elrc-settings-drawer')), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('video details dialog uses PieUI TpDialog and TpChip instead of raw AlertDialog',
      (tester) async {
    final context = await _host(tester);
    final sources = [
      for (final name in ['屏幕', '全景']) ElrcSource(name, Uri.https('example.org', name)),
    ];
    unawaited(showElrcDetails(context, sources, 0, 1, (_) => null));
    await tester.pumpAndSettle();
    expect(find.byType(TpDialog), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byType(TpChip), findsNWidgets(2));
    await tester.tap(find.widgetWithText(TpChip, '全景'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(TpDialog), findsNothing);
  });
}
