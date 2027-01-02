import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_icons.dart';

import 'support/pump_component.dart';

void main() {
  const MethodChannel feedbackChannel = MethodChannel('techpie/feedback');
  final List<String> hapticTicks = <String>[];

  setUp(() {
    hapticTicks.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(feedbackChannel, (MethodCall call) async {
          if (call.method == 'play') {
            final Map<Object?, Object?>? args =
                call.arguments as Map<Object?, Object?>?;
            final Object? id = args?['id'];
            if (id is String) hapticTicks.add(id);
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(feedbackChannel, null);
  });

  testWidgets('bottom sheet renders Liquid Glass surface and closes', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      Builder(
        builder: (BuildContext context) => TpButton(
          label: '打开弹层',
          onPressed: () => unawaited(
            TpBottomSheet.show<void>(
              context: context,
              title: '自定义弹层',
              showCloseButton: true,
              builder: (_) => const Text('弹层正文'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开弹层'));
    await tester.pumpAndSettle();
    expect(find.byKey(TpBottomSheet.sheetKey), findsOneWidget);
    expect(find.text('弹层正文'), findsOneWidget);

    await tester.tap(find.byIcon(TpIcons.close));
    await tester.pumpAndSettle();
    expect(find.text('弹层正文'), findsNothing);
  });

  testWidgets(
    'expandable bottom sheet expands to full window and scrolls in one continuous swipe with inertia',
    (WidgetTester tester) async {
      ScrollController? capturedScroll;
      await pumpComponent(
        tester,
        Builder(
          builder: (BuildContext context) => TpButton(
            label: '打开抽屉',
            onPressed: () => unawaited(
              TpBottomSheet.show<void>(
                context: context,
                title: '全部通知',
                expandable: true,
                initialChildSize: 0.48,
                showCloseButton: true,
                scrollBuilder: (
                  BuildContext sheetContext,
                  ScrollController scrollController,
                ) {
                  capturedScroll = scrollController;
                  return ListView.builder(
                    controller: scrollController,
                    itemCount: 30,
                    itemBuilder: (_, int i) => TpCell(title: '通知 $i'),
                  );
                },
              ),
            ),
          ),
        ),
        // Wide desktop window (> 640 dp) to verify full-window coverage with no
        // Material 3 640 dp side gaps.
        surface: const Size(900, 800),
      );

      await tester.tap(find.text('打开抽屉'));
      await tester.pumpAndSettle();
      final Rect before = tester.getRect(find.byKey(TpBottomSheet.sheetKey));
      expect(before.height, lessThan(450));
      expect(before.width, lessThan(900));

      // ONE continuous upward fling on the list: expands to exact 900x800 full
      // window AND carries momentum straight into scrolling the inner list!
      await tester.fling(find.text('通知 1'), const Offset(0, -520), 2200);
      await tester.pumpAndSettle();

      final Rect after = tester.getRect(find.byKey(TpBottomSheet.sheetKey));
      expect(after.left, closeTo(0, 0.5));
      expect(after.top, closeTo(0, 0.5));
      expect(after.width, closeTo(900, 0.5));
      expect(after.height, closeTo(800, 0.5));
      expect(find.byKey(TpBottomSheet.fullscreenBackKey), findsOneWidget);
      expect(capturedScroll?.offset ?? 0, greaterThan(0));
    },
  );

  testWidgets(
    'short upward flick carries inertia to full window and single downward drag scrolls then collapses',
    (WidgetTester tester) async {
      ScrollController? capturedScroll;
      await pumpComponent(
        tester,
        Builder(
          builder: (BuildContext context) => TpButton(
            label: '打开抽屉',
            onPressed: () => unawaited(
              TpBottomSheet.show<void>(
                context: context,
                title: '惯性抽屉',
                expandable: true,
                initialChildSize: 0.45,
                showCloseButton: true,
                scrollBuilder: (_, ScrollController sc) {
                  capturedScroll = sc;
                  return ListView.builder(
                    controller: sc,
                    itemCount: 30,
                    itemBuilder: (_, int i) => TpCell(title: '条目 $i'),
                  );
                },
              ),
            ),
          ),
        ),
        surface: const Size(820, 760),
      );

      await tester.tap(find.text('打开抽屉'));
      await tester.pumpAndSettle();

      // Short 110 px flick at high velocity -> FrictionSimulation coasts all
      // the way to 760 px fullscreen AND spills remaining velocity into list!
      await tester.fling(find.text('条目 1'), const Offset(0, -110), 2600);
      await tester.pumpAndSettle();

      final Rect fullRect = tester.getRect(find.byKey(TpBottomSheet.sheetKey));
      expect(fullRect, const Rect.fromLTWH(0, 0, 820, 760));
      expect(capturedScroll!.offset, greaterThan(0));

      // Single downward drag from scrolled state -> scrolls list back to 0 AND
      // pulls the sheet back down into drawer height in one gesture!
      final double scrolled = capturedScroll!.offset;
      await tester.drag(
        find.byType(ListView),
        Offset(0, scrolled + 260),
      );
      await tester.pumpAndSettle();

      expect(capturedScroll!.offset, closeTo(0, 0.5));
      final Rect collapsed = tester.getRect(find.byKey(TpBottomSheet.sheetKey));
      expect(collapsed.height, lessThan(500));
    },
  );

  testWidgets(
    'expandable sheet caps initial height at 56% and blocks inner scroll until dragged to full-screen',
    (WidgetTester tester) async {
      ScrollController? capturedScroll;
      await pumpComponent(
        tester,
        Builder(
          builder: (BuildContext context) => TpButton(
            label: '打开详情抽屉',
            onPressed: () => unawaited(
              TpBottomSheet.show<void>(
                context: context,
                expandable: true,
                scrollBuilder: (_, ScrollController sc) {
                  capturedScroll = sc;
                  return ListView.builder(
                    controller: sc,
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: 40,
                    itemBuilder: (_, int i) => TpCell(title: '详情项 $i'),
                  );
                },
              ),
            ),
          ),
        ),
        surface: const Size(412, 900),
      );

      await tester.tap(find.text('打开详情抽屉'));
      await tester.pumpAndSettle();

      // Default resting height must not exceed 56% of viewport height (504dp).
      final Rect rest = tester.getRect(find.byKey(TpBottomSheet.sheetKey));
      expect(rest.height, lessThanOrEqualTo(900 * 0.56 + 1));

      // Gentle upward drag that does NOT reach full-screen must keep inner
      // list scroll locked at 0 (user must expand to full-screen to scroll).
      final TestGesture gesture =
          await tester.startGesture(const Offset(206, 680));
      await gesture.moveBy(const Offset(0, -100));
      await tester.pump();
      expect(capturedScroll!.offset, closeTo(0.0, 0.1));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(capturedScroll!.offset, closeTo(0.0, 0.1));

      // Dragging up to full-screen stretches to 100% height and then scrolls.
      await tester.fling(find.text('详情项 1'), const Offset(0, -560), 2200);
      await tester.pumpAndSettle();
      final Rect full = tester.getRect(find.byKey(TpBottomSheet.sheetKey));
      expect(full.height, closeTo(900, 0.5));
      expect(capturedScroll!.offset, greaterThan(0));
    },
  );

  testWidgets(
    'expandable bottom sheet snaps decisively to full-screen on moderate upward flick and drag release',
    (WidgetTester tester) async {
      await pumpComponent(
        tester,
        Builder(
          builder: (BuildContext context) => TpButton(
            label: '打开可全屏抽屉',
            onPressed: () => unawaited(
              TpBottomSheet.show<void>(
                context: context,
                title: '详情',
                expandable: true,
                scrollBuilder: (_, ScrollController sc) => ListView.builder(
                  controller: sc,
                  itemCount: 30,
                  itemBuilder: (_, int i) => TpCell(title: '项目 $i'),
                ),
              ),
            ),
          ),
        ),
        surface: const Size(412, 900),
      );

      // 1. Moderate upward flick (600 px/s) must snap briskly to full-screen
      //    within ~220 ms instead of slowly creeping via friction decay.
      await tester.tap(find.text('打开可全屏抽屉'));
      await tester.pumpAndSettle();
      final Rect rest = tester.getRect(find.byKey(TpBottomSheet.sheetKey));
      expect(rest.height, closeTo(900 * TpBottomSheet.defaultInitialChildSize, 2));

      await tester.fling(find.text('项目 1'), const Offset(0, -100), 600);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      final Rect shortlyAfter =
          tester.getRect(find.byKey(TpBottomSheet.sheetKey));
      expect(
        shortlyAfter.height,
        greaterThanOrEqualTo(890),
        reason: 'Moderate upward flick should snap decisively near 900dp within 220ms',
      );
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        closeTo(900, 0.5),
      );

      // Collapse back to half-screen via fullscreen back button.
      await tester.tap(find.byKey(TpBottomSheet.fullscreenBackKey));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        closeTo(900 * TpBottomSheet.defaultInitialChildSize, 2),
      );

      // 2. Deliberate upward drag (~33% of travel, zero release velocity) snaps
      //    decisively up to full-screen.
      final TestGesture dragUp =
          await tester.startGesture(const Offset(206, 680));
      await dragUp.moveBy(const Offset(0, -135));
      await tester.pump();
      await dragUp.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        greaterThanOrEqualTo(890),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        closeTo(900, 0.5),
      );
    },
  );

  testWidgets(
    'expandable bottom sheet respects Reduce Motion on upward snap',
    (WidgetTester tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      await pumpComponent(
        tester,
        Builder(
          builder: (BuildContext context) => TpButton(
            label: '减弱动效抽屉',
            onPressed: () => unawaited(
              TpBottomSheet.show<void>(
                context: context,
                title: '减弱动效',
                expandable: true,
                scrollBuilder: (_, ScrollController sc) => ListView.builder(
                  controller: sc,
                  itemCount: 20,
                  itemBuilder: (_, int i) => TpCell(title: '条目 $i'),
                ),
              ),
            ),
          ),
        ),
        surface: const Size(412, 900),
      );

      await tester.tap(find.text('减弱动效抽屉'));
      await tester.pumpAndSettle();
      await tester.fling(find.text('条目 1'), const Offset(0, -100), 600);
      await tester.pump();
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        closeTo(900, 0.5),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tapping expandable sheet drag handle snaps magnetically to full-screen with generous touch target',
    (WidgetTester tester) async {
      await pumpComponent(
        tester,
        Builder(
          builder: (BuildContext context) => TpButton(
            label: '打开手柄抽屉',
            onPressed: () => unawaited(
              TpBottomSheet.show<void>(
                context: context,
                title: '手柄吸附',
                expandable: true,
                scrollBuilder: (_, ScrollController sc) => ListView.builder(
                  controller: sc,
                  itemCount: 25,
                  itemBuilder: (_, int i) => TpCell(title: '内容 $i'),
                ),
              ),
            ),
          ),
        ),
        surface: const Size(412, 900),
      );

      await tester.tap(find.text('打开手柄抽屉'));
      await tester.pumpAndSettle();

      final double restHeight = 900 * TpBottomSheet.defaultInitialChildSize;
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        closeTo(restHeight, 2),
      );

      // Drag handle must provide a generous >= 32dp vertical hit zone.
      final Rect handleRect =
          tester.getRect(find.byKey(TpBottomSheet.dragHandleKey));
      expect(handleRect.height, greaterThanOrEqualTo(32.0));

      // Tapping the drag handle must fire selection haptic, launch briskly
      // upward, and latch near full-screen within ~190ms (magnetic spring snap
      // with launch impulse).
      hapticTicks.clear();
      await tester.tap(find.byKey(TpBottomSheet.dragHandleKey));
      await tester.pump();
      expect(hapticTicks, <String>['selection']);
      await tester.pump(const Duration(milliseconds: 50));
      final double earlyHeight =
          tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height;
      expect(
        earlyHeight,
        greaterThan(restHeight + 140),
        reason: 'Handle tap should launch briskly within 50ms',
      );

      await tester.pump(const Duration(milliseconds: 140));
      final double nearSnapHeight =
          tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height;
      expect(
        nearSnapHeight,
        greaterThanOrEqualTo(890),
        reason: 'Handle tap should snap decisively near 900dp within 190ms',
      );

      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        closeTo(900, 0.5),
      );
      expect(find.byKey(TpBottomSheet.fullscreenBackKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dragging vertically on drag handle snaps across threshold and recovers on drag cancel',
    (WidgetTester tester) async {
      await pumpComponent(
        tester,
        Builder(
          builder: (BuildContext context) => TpButton(
            label: '打开拖拽手柄抽屉',
            onPressed: () => unawaited(
              TpBottomSheet.show<void>(
                context: context,
                title: '拖拽吸附',
                expandable: true,
                scrollBuilder: (_, ScrollController sc) => ListView.builder(
                  controller: sc,
                  itemCount: 25,
                  itemBuilder: (_, int i) => TpCell(title: '条目 $i'),
                ),
              ),
            ),
          ),
        ),
        surface: const Size(412, 900),
      );

      await tester.tap(find.text('打开拖拽手柄抽屉'));
      await tester.pumpAndSettle();

      final double restHeight = 900 * TpBottomSheet.defaultInitialChildSize;

      // 1. Small upward drag on handle (< expandThreshold, zero release
      //    velocity) must NOT accidentally trigger tap-to-fullscreen, must not
      //    emit detent haptic, and must snap crisply back to initialHeight.
      hapticTicks.clear();
      Offset handleCenter =
          tester.getCenter(find.byKey(TpBottomSheet.dragHandleKey));
      final TestGesture smallDrag = await tester.startGesture(handleCenter);
      await smallDrag.moveBy(const Offset(0, -55));
      await tester.pump();
      expect(hapticTicks, isEmpty);
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        greaterThan(restHeight + 20),
      );
      await smallDrag.up();
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        closeTo(restHeight, 2),
      );

      // 2. Drag cancel mid-air (below threshold) must recover cleanly back to
      //    initialHeight instead of freezing mid-air.
      handleCenter = tester.getCenter(find.byKey(TpBottomSheet.dragHandleKey));
      final TestGesture cancelBelow = await tester.startGesture(handleCenter);
      await cancelBelow.moveBy(const Offset(0, -60));
      await tester.pump();
      await cancelBelow.cancel();
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        closeTo(restHeight, 2),
      );

      // 3. Dragging handle past expandThreshold (zero release velocity) fires
      //    a single magnetic detent haptic on crossing and snaps decisively to
      //    full-screen.
      hapticTicks.clear();
      handleCenter = tester.getCenter(find.byKey(TpBottomSheet.dragHandleKey));
      final TestGesture expandDrag = await tester.startGesture(handleCenter);
      await expandDrag.moveBy(const Offset(0, -145));
      await tester.pump();
      expect(hapticTicks, <String>['selection']);
      await expandDrag.moveBy(const Offset(0, -40));
      await tester.pump();
      // Continuing past the detent must not spam additional haptics.
      expect(hapticTicks, <String>['selection']);
      await expandDrag.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        greaterThanOrEqualTo(890),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        closeTo(900, 0.5),
      );

      // Collapse back to resting height, then verify drag cancel ABOVE
      // threshold also snaps cleanly to full-screen instead of freezing.
      await tester.tap(find.byKey(TpBottomSheet.fullscreenBackKey));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        closeTo(restHeight, 2),
      );

      handleCenter = tester.getCenter(find.byKey(TpBottomSheet.dragHandleKey));
      final TestGesture cancelAbove = await tester.startGesture(handleCenter);
      await cancelAbove.moveBy(const Offset(0, -160));
      await tester.pump();
      await cancelAbove.cancel();
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        closeTo(900, 0.5),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tapping drag handle snaps instantaneously under Reduce Motion',
    (WidgetTester tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      await pumpComponent(
        tester,
        Builder(
          builder: (BuildContext context) => TpButton(
            label: '减弱动效手柄',
            onPressed: () => unawaited(
              TpBottomSheet.show<void>(
                context: context,
                title: '减弱动效手柄抽屉',
                expandable: true,
                scrollBuilder: (_, ScrollController sc) => ListView.builder(
                  controller: sc,
                  itemCount: 20,
                  itemBuilder: (_, int i) => TpCell(title: '条目 $i'),
                ),
              ),
            ),
          ),
        ),
        surface: const Size(412, 900),
      );

      await tester.tap(find.text('减弱动效手柄'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(TpBottomSheet.dragHandleKey));
      await tester.pump();
      expect(
        tester.getRect(find.byKey(TpBottomSheet.sheetKey)).height,
        closeTo(900, 0.5),
      );
      expect(find.byKey(TpBottomSheet.fullscreenBackKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'compact bottom sheet still respects defaultMaxCompactHeightRatio cap',
    (WidgetTester tester) async {
      await pumpComponent(
        tester,
        Builder(
          builder: (BuildContext context) => TpButton(
            label: '打开紧凑抽屉',
            onPressed: () => unawaited(
              TpBottomSheet.show<void>(
                context: context,
                expandable: false,
                builder: (_) => SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: List<Widget>.generate(
                      30,
                      (int i) => SizedBox(
                        height: 48,
                        child: Text('紧凑行 $i'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        surface: const Size(412, 900),
      );

      await tester.tap(find.text('打开紧凑抽屉'));
      await tester.pumpAndSettle();
      final Rect rect = tester.getRect(find.byKey(TpBottomSheet.sheetKey));
      expect(
        rect.height,
        lessThanOrEqualTo(900 * TpBottomSheet.defaultMaxCompactHeightRatio + 1),
      );
    },
  );

  testWidgets(
    'headerless expandable sheet stretches fullscreen header smoothly without sudden vertical jump',
    (WidgetTester tester) async {
      const Key firstItemKey = ValueKey<String>('sheet-first-item');
      await pumpComponent(
        tester,
        Builder(
          builder: (BuildContext context) => TpButton(
            label: '打开无标题抽屉',
            onPressed: () => unawaited(
              TpBottomSheet.show<void>(
                context: context,
                expandable: true,
                scrollBuilder: (_, ScrollController sc) => ListView.builder(
                  controller: sc,
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: 30,
                  itemBuilder: (_, int i) => TpCell(
                    key: i == 0 ? firstItemKey : null,
                    title: '正文行 $i',
                  ),
                ),
              ),
            ),
          ),
        ),
        surface: const Size(412, 900),
      );

      await tester.tap(find.text('打开无标题抽屉'));
      await tester.pumpAndSettle();

      // Drag upward slowly in small 20dp steps from resting height to full-screen
      // and verify the first body item moves smoothly upward with zero sudden
      // downward displacement from an abrupt header mount.
      final TestGesture gesture =
          await tester.startGesture(const Offset(206, 650));
      double prevTop = tester.getTopLeft(find.byKey(firstItemKey)).dy;
      for (int step = 0; step < 20; step++) {
        await gesture.moveBy(const Offset(0, -20));
        await tester.pump();
        final double nextTop = tester.getTopLeft(find.byKey(firstItemKey)).dy;
        // Body top must never jump downward (> 3dp) during an upward drag.
        expect(
          nextTop - prevTop,
          lessThanOrEqualTo(3.0),
          reason: 'Unexpected downward header jump at step $step '
              '(prevTop=$prevTop, nextTop=$nextTop)',
        );
        prevTop = nextTop;
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(TpBottomSheet.fullscreenBackKey), findsOneWidget);
    },
  );

  testWidgets(
    'both compact and expandable sheets dock flush to bottom edge with unified safeBottom + 16dp scroll padding',
    (WidgetTester tester) async {
      double? reportedBottomPad;
      final double dpr = tester.view.devicePixelRatio;
      tester.view.padding = FakeViewPadding(bottom: 34 * dpr);
      tester.view.viewPadding = FakeViewPadding(bottom: 34 * dpr);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);

      await pumpComponent(
        tester,
        Builder(
          builder: (BuildContext context) => Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TpButton(
                label: '紧凑贴底',
                onPressed: () => unawaited(
                  TpBottomSheet.show<void>(
                    context: context,
                    expandable: false,
                    builder: (BuildContext sheetContext) {
                      reportedBottomPad =
                          TpBottomSheet.contentBottomPaddingOf(sheetContext);
                      return const SizedBox(height: 120, child: Text('紧凑内容'));
                    },
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TpButton(
                label: '拉伸贴底',
                onPressed: () => unawaited(
                  TpBottomSheet.show<void>(
                    context: context,
                    expandable: true,
                    scrollBuilder:
                        (BuildContext sheetContext, ScrollController sc) {
                      reportedBottomPad =
                          TpBottomSheet.contentBottomPaddingOf(sheetContext);
                      return ListView(
                        controller: sc,
                        padding: EdgeInsets.only(
                          bottom: TpBottomSheet.contentBottomPaddingOf(
                            sheetContext,
                          ),
                        ),
                        children: const <Widget>[
                          SizedBox(height: 120, child: Text('拉伸内容')),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        surface: const Size(412, 900),
      );

      // 1. Compact sheet docks flush to bottom (y == 900) and full mobile width.
      await tester.tap(find.text('紧凑贴底'));
      await tester.pumpAndSettle();
      final Rect compactRect =
          tester.getRect(find.byKey(TpBottomSheet.sheetKey));
      expect(compactRect.bottom, closeTo(900.0, 0.5));
      expect(compactRect.width, closeTo(412.0, 0.5));
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      // 2. Expandable sheet docks flush to bottom (y == 900), full mobile width,
      //    extends ListView edge-to-edge to bottom (no dead strip), and reports
      //    contentBottomPaddingOf == 34 + 16 == 50dp.
      await tester.tap(find.text('拉伸贴底'));
      await tester.pumpAndSettle();
      final Rect expandRect =
          tester.getRect(find.byKey(TpBottomSheet.sheetKey));
      final Rect listRect = tester.getRect(find.byType(ListView));
      expect(expandRect.bottom, closeTo(900.0, 0.5));
      expect(expandRect.width, closeTo(412.0, 0.5));
      expect(listRect.bottom, closeTo(900.0, 0.5));
      expect(reportedBottomPad, closeTo(50.0, 0.5));
    },
  );

  testWidgets(
    'TpDialog.showInput lifts smoothly above software keyboard so input and actions are never covered',
    (WidgetTester tester) async {
      final double dpr = tester.view.devicePixelRatio;
      addTearDown(tester.view.resetViewInsets);

      await pumpComponent(
        tester,
        Builder(
          builder: (BuildContext context) => TpButton(
            label: '打开输入弹窗',
            onPressed: () => unawaited(
              TpDialog.showInput(
                context: context,
                title: '修改名称',
                message: '请输入新的显示名称，软键盘弹出时输入框必须保持可见。',
                hintText: '输入名称',
              ),
            ),
          ),
        ),
        surface: const Size(412, 800),
      );

      await tester.tap(find.text('打开输入弹窗'));
      await tester.pumpAndSettle();

      final Rect beforeField = tester.getRect(find.byType(TpTextField));
      final Rect beforeConfirm = tester.getRect(find.text('确定'));

      // Simulate a 360dp IME keyboard popping up from the bottom.
      tester.view.viewInsets = FakeViewPadding(bottom: 360 * dpr);
      await tester.pumpAndSettle();

      final Rect afterField = tester.getRect(find.byType(TpTextField));
      final Rect afterConfirm = tester.getRect(find.text('确定'));
      final double keyboardTop = 800.0 - 360.0;

      // Dialog must shift upward and keep both the input field and primary
      // action completely above the keyboard top edge.
      expect(afterField.bottom, lessThan(beforeField.bottom));
      expect(afterField.bottom, lessThanOrEqualTo(keyboardTop));
      expect(afterConfirm.bottom, lessThan(beforeConfirm.bottom));
      expect(afterConfirm.bottom, lessThanOrEqualTo(keyboardTop));
    },
  );

  testWidgets('context menu opens right by default and flips left near right edge', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      Builder(
        builder: (BuildContext context) => Stack(
          children: <Widget>[
            Positioned(
              left: 40,
              top: 80,
              child: TpButton(
                label: '左侧触发',
                onPressed: () => unawaited(
                  showTpContextMenu(
                    context: context,
                    globalPosition: const Offset(60, 120),
                    items: const <TpPopupMenuItem>[
                      TpPopupMenuItem(label: '复制'),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              right: 12,
              top: 80,
              child: TpButton(
                label: '右侧触发',
                onPressed: () => unawaited(
                  showTpContextMenu(
                    context: context,
                    globalPosition: const Offset(470, 120),
                    items: const <TpPopupMenuItem>[
                      TpPopupMenuItem(label: '粘贴'),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      surface: const Size(500, 700),
    );

    // 1. Plenty of space on the right: menu opens to the RIGHT of x=60.
    await tester.tap(find.text('左侧触发'));
    await tester.pumpAndSettle();
    final Rect rightPanel = tester.getRect(find.byKey(TpPopupMenuButton.menuKey));
    expect(rightPanel.left, closeTo(60, 1.0));
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    // 2. Near the right edge (x=470 on 500px screen): flips to the LEFT.
    await tester.tap(find.text('右侧触发'));
    await tester.pumpAndSettle();
    final Rect flippedPanel = tester.getRect(find.byKey(TpPopupMenuButton.menuKey));
    expect(flippedPanel.right, lessThanOrEqualTo(492));
    expect(flippedPanel.left, lessThan(470));
  });

  testWidgets('action sheet lists items and reports the tap', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpButton(
        label: '打开',
        onPressed: () => unawaited(
          TpActionSheet.show(
            context: tester.element(find.byType(TpButton)),
            title: '对话操作',
            items: <TpActionSheetItem>[
              TpActionSheetItem(label: '置顶', onTap: () => taps++),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('对话操作'), findsOneWidget);

    await tester.tap(find.text('置顶'));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(find.text('对话操作'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('popover opens with glass surface and dismisses on Escape', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      TpPopoverButton<void>(
        anchorBuilder: (BuildContext context, VoidCallback open) =>
            TpButton(label: '浮层', onPressed: open),
        popoverBuilder: (BuildContext context, void Function([void]) close) =>
            const Text('浮层内容'),
      ),
    );

    await tester.tap(find.text('浮层'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final Finder popoverFinder = find.byKey(TpPopoverButton.popoverKey);
    expect(popoverFinder, findsOneWidget);
    for (final Type clipType in <Type>[ClipRect, ClipRRect, ClipPath, ClipOval]) {
      expect(
        find.ancestor(of: popoverFinder, matching: find.byType(clipType)),
        findsNothing,
      );
    }
    final Stack popoverStack = tester.widget<Stack>(
      find.ancestor(of: popoverFinder, matching: find.byType(Stack)).first,
    );
    expect(popoverStack.clipBehavior, Clip.none);

    await tester.pumpAndSettle();
    expect(popoverFinder, findsOneWidget);
    expect(find.text('浮层内容'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('浮层内容'), findsNothing);
  });

  testWidgets('context menu opens on long press and supports keyboard nav', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpContextMenuRegion(
        items: <TpPopupMenuItem>[
          TpPopupMenuItem(
            label: '复制',
            shortcutHint: '⌘C',
            onTap: () => taps++,
          ),
        ],
        child: const SizedBox(
          width: 200,
          height: 80,
          child: Center(child: Text('长按这里')),
        ),
      ),
    );

    await tester.longPress(find.text('长按这里'));
    await tester.pumpAndSettle();
    expect(find.byKey(TpPopupMenuButton.menuKey), findsOneWidget);
    expect(find.text('⌘C'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('toast appears with action button and dismisses', (
    WidgetTester tester,
  ) async {
    var undone = 0;
    await pumpComponent(
      tester,
      Builder(
        builder: (BuildContext context) => TpButton(
          label: '提示',
          onPressed: () => TpToast.show(
            context,
            '保存成功',
            actionLabel: '撤销',
            onAction: () => undone++,
          ),
        ),
      ),
    );

    await tester.tap(find.text('提示'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('保存成功'), findsOneWidget);
    expect(find.byType(TpGlassSurface), findsOneWidget);

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(find.text('保存成功'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dialog returns result without dummy onPressed and showInput validates', (
    WidgetTester tester,
  ) async {
    String? result;
    await pumpComponent(
      tester,
      Builder(
        builder: (BuildContext context) => Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TpButton(
              label: '打开',
              onPressed: () async {
                result = await TpDialog.show<String>(
                  context: context,
                  title: '选择',
                  actions: const <TpDialogAction>[
                    TpDialogAction(label: '取消'),
                    TpDialogAction(
                      label: '删除',
                      destructive: true,
                      result: 'deleted',
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            TpButton(
              label: '输入',
              onPressed: () async {
                result = await TpDialog.showInput(
                  context: context,
                  title: '重命名',
                  hintText: '输入名称',
                  validator: (String value) =>
                      value.trim().isEmpty ? '不能为空' : null,
                );
              },
            ),
          ],
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(result, 'deleted');

    await tester.tap(find.text('输入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('不能为空'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '新分组');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(result, '新分组');
  });

  testWidgets('TpButton.confirm asks via TpDialog before running callback', (
    WidgetTester tester,
  ) async {
    var confirmed = 0;
    await pumpComponent(
      tester,
      TpButton.confirm(
        label: '解绑',
        confirmTitle: '确认解绑？',
        confirmMessage: '操作不可撤销',
        confirmLabel: '确认',
        onConfirmed: () => confirmed++,
      ),
    );

    await tester.tap(find.text('解绑'));
    await tester.pumpAndSettle();
    expect(find.text('确认解绑？'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(confirmed, 0);

    await tester.tap(find.text('解绑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(confirmed, 1);
  });

  testWidgets('command palette filters commands and executes with Enter', (
    WidgetTester tester,
  ) async {
    String? ran;
    await pumpComponent(
      tester,
      Builder(
        builder: (BuildContext context) => TpButton(
          label: '命令面板',
          onPressed: () => unawaited(
            showTpCommandPalette(
              context: context,
              items: <TpCommandItem>[
                TpCommandItem(
                  id: 'schedule',
                  title: '打开课表',
                  section: '导航',
                  shortcutHint: '⌘1',
                  onSelected: () => ran = 'schedule',
                ),
                TpCommandItem(
                  id: 'deadline',
                  title: '添加 Deadline',
                  section: '操作',
                  keywords: const <String>['ddl'],
                  onSelected: () => ran = 'deadline',
                ),
              ],
            ),
          ),
        ),
      ),
      surface: const Size(640, 640),
    );

    await tester.tap(find.text('命令面板'));
    await tester.pumpAndSettle();
    expect(find.text('打开课表'), findsOneWidget);
    expect(find.text('添加 Deadline'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'ddl');
    await tester.pumpAndSettle();
    expect(find.text('打开课表'), findsNothing);
    expect(find.text('添加 Deadline'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ran, 'deadline');
  });

  testWidgets('toast clears floating bottom nav bar via TpChromeInsets', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      SizedBox(
        width: 380,
        height: 520,
        child: TpNavScaffold(
          title: '首页',
          destinations: const <TpNavDestination>[
            TpNavDestination(icon: TpIcons.home, label: '首页'),
            TpNavDestination(icon: TpIcons.schedule, label: '日程'),
          ],
          body: Builder(
            builder: (BuildContext context) => Center(
              child: TpButton(
                label: '发提示',
                onPressed: () => TpToast.show(context, '位于底栏上方'),
              ),
            ),
          ),
        ),
      ),
      surface: const Size(420, 600),
    );

    await tester.tap(find.text('发提示'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final Rect toastRect = tester.getRect(find.text('位于底栏上方'));
    final Rect navRect = tester.getRect(find.byType(TpBottomNavBar));
    expect(toastRect.bottom, lessThanOrEqualTo(navRect.top));
    expect(toastRect.center.dx, closeTo(210, 32));
    TpToast.dismiss();
  });

  testWidgets('TpToast aligns bottom-right when landscape sidebar layout is active', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await pumpComponent(
      tester,
      Builder(
        builder: (BuildContext context) => TpButton(
          label: '宽屏提示',
          onPressed: () => TpToast.show(context, '右下对齐提示'),
        ),
      ),
      surface: const Size(1100, 700),
    );

    await tester.tap(find.text('宽屏提示'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final Rect toastRect = tester.getRect(find.text('右下对齐提示'));
    expect(toastRect.center.dx, greaterThan(800));
    TpToast.dismiss();
  });
}
