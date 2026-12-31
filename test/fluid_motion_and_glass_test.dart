import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/theme/theme.dart';
import 'package:techpie/utils/motion.dart';
import 'package:techpie/widgets/app_shell/app_destination.dart';
import 'package:techpie/widgets/app_shell/tg_bottom_nav_bar.dart';
import 'package:techpie/widgets/design_system/design_system.dart';
import 'package:techpie/widgets/desktop_popup.dart';
import 'package:techpie/widgets/desktop_select_popover.dart';
import 'package:techpie/widgets/swipeable_card.dart';

void main() {
  test('TgMotion.rubberBand is strictly monotonic and asymptotically bounded',
      () {
    expect(TgMotion.rubberBand(0), 0);
    expect(TgMotion.rubberBand(-0.5), 0);
    final a = TgMotion.rubberBand(0.1, limit: 0.26);
    final b = TgMotion.rubberBand(0.5, limit: 0.26);
    final c = TgMotion.rubberBand(10.0, limit: 0.26);
    expect(a, greaterThan(0));
    expect(b, greaterThan(a));
    expect(c, greaterThan(b));
    expect(c, lessThan(0.26));
  });

  testWidgets('bottom tabs select immediately with reduced motion', (tester) async {
    var selected = 0;
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Scaffold(
          bottomNavigationBar: StatefulBuilder(
            builder: (context, setState) => TgBottomNavBar(
              destinations: const [
                AppDestination(icon: Icons.home_outlined, selectedIcon: Icons.home, sfSymbol: 'house', selectedSfSymbol: 'house.fill', label: 'Home', page: SizedBox()),
                AppDestination(icon: Icons.event_outlined, selectedIcon: Icons.event, sfSymbol: 'calendar', selectedSfSymbol: 'calendar', label: 'Schedule', page: SizedBox()),
              ],
              selectedIndex: selected,
              onDestinationSelected: (index) => setState(() => selected = index),
            ),
          ),
        ),
      ),
    ),);
    await tester.tap(find.text('Schedule'));
    await tester.pump();
    final selectedIcon = find.byIcon(Icons.event);
    expect(tester.widget<Icon>(selectedIcon).color?.a, 1);
    expect(find.byIcon(Icons.event_outlined), findsNothing);
    expect(
      find.ancestor(of: selectedIcon, matching: find.byType(Opacity)),
      findsNothing,
    );
    final drag = await tester.startGesture(tester.getCenter(find.text('Schedule')));
    await tester.pump(const Duration(milliseconds: 500));
    await drag.moveTo(tester.getCenter(find.text('Home')));
    await drag.up();
    await tester.pump();
    expect(selected, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(milliseconds: 300)); // Finish the held-tab haptic.
  });

  testWidgets(
      'TpPressScale shrinks on press, preserves inner InkWell onTap across human-speed holds, cancels on drag, and respects disableAnimations',
      (tester) async {
    var tapCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: TpPressScale(
              pressedScale: 0.94,
              child: Material(
                child: InkWell(
                  key: const ValueKey('press-target'),
                  onTap: () => tapCount++,
                  child: const SizedBox(
                    width: 120,
                    height: 48,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    double currentScale() {
      final transforms = find.descendant(
        of: find.byType(TpPressScale),
        matching: find.byType(Transform),
      );
      if (transforms.evaluate().isEmpty) return 1.0;
      return tester.widget<Transform>(transforms).transform.storage[0];
    }

    expect(currentScale(), closeTo(1.0, 0.001));

    final center = tester.getCenter(find.byKey(const ValueKey('press-target')));
    final gesture = await tester.startGesture(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(currentScale(), lessThan(0.96));

    // Dragging beyond kTouchSlop cancels press scale immediately (scroll safe).
    await gesture.moveBy(const Offset(0, 40));
    await tester.pumpAndSettle();
    expect(currentScale(), closeTo(1.0, 0.01));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tapCount, 0);

    // Human-speed press (held 90ms while scale animates) MUST keep inner
    // InkWell mounted and fire onTap cleanly on release!
    final tap = await tester.startGesture(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(currentScale(), lessThan(0.96));
    await tap.up();
    await tester.pumpAndSettle();
    expect(currentScale(), closeTo(1.0, 0.01));
    expect(tapCount, 1);

    // Reduced-motion mode bypasses Transform entirely.
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: Center(
              child: TpPressScale(
                pressedScale: 0.94,
                child: SizedBox(
                  key: ValueKey('press-target'),
                  width: 120,
                  height: 48,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      find.descendant(
        of: find.byType(TpPressScale),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
  });

  testWidgets(
    'SwipeableCard triggers selection haptic on threshold crossing and success haptic on right-swipe commit',
    (tester) async {
      const channel = MethodChannel('techpie/feedback');
      final played = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async {
          if (call.method == 'play') {
            final args = (call.arguments as Map).cast<String, Object?>();
            played.add(args['id']! as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      var completedCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: SwipeableCard(
                  startAction: const SwipeAction(
                    icon: Icons.check,
                    label: '标记完成',
                    background: Colors.green,
                    foreground: Colors.white,
                  ),
                  endAction: const SwipeAction(
                    icon: Icons.delete,
                    label: '删除',
                    background: Colors.red,
                    foreground: Colors.white,
                  ),
                  onStartSwipe: () => completedCount++,
                  child: const SizedBox(
                    key: ValueKey('swipe-row'),
                    height: 64,
                    child: Center(child: Text('HW 1')),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      // Drag past 0.32 threshold (320 * 0.45 = 144px) and release.
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('swipe-row'))),
      );
      await gesture.moveBy(const Offset(150, 0));
      await tester.pump();
      expect(played, contains('selection'));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(completedCount, 1);
      expect(played, contains('success'));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
      'showDesktopPopover and DesktopSelectPopover render TgGlass BackdropFilter with spring motion and dismiss cleanly on Escape',
      (tester) async {
    String selected = 'A';
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light().copyWith(extensions: [TpColors.light()]),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Builder(
                    builder: (anchorContext) => ElevatedButton(
                      onPressed: () => showDesktopPopover(
                        anchorContext: anchorContext,
                        builder: (context, close) => DesktopPopoverSurface(
                          child: DesktopMenuRow(
                            leading: const Icon(TpIcons.check),
                            title: const Text('浮层选项'),
                            selected: true,
                            onTap: close,
                          ),
                        ),
                      ),
                      child: const Text('打开浮层'),
                    ),
                  ),
                  const SizedBox(width: 16),
                  DesktopSelectPopover<String>(
                    items: const ['A', 'B', 'C'],
                    value: selected,
                    onChanged: (v) => setState(() => selected = v),
                    labelBuilder: (v) => '项 $v',
                    anchorBuilder: (_, __, toggle) => ElevatedButton(
                      onPressed: toggle,
                      child: Text('当前 $selected'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    // 1. showDesktopPopover uses DesktopPopoverMotion + BackdropFilter + Esc.
    await tester.tap(find.text('打开浮层'));
    await tester.pumpAndSettle();
    expect(find.byType(DesktopPopoverMotion), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.text('浮层选项'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('浮层选项'), findsNothing);

    // 2. DesktopSelectPopover uses DesktopPopoverMotion + BackdropFilter + Esc.
    await tester.tap(find.text('当前 A'));
    await tester.pumpAndSettle();
    expect(find.byType(DesktopPopoverMotion), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.text('项 B'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('项 B'), findsNothing);
  });

  testWidgets(
    'TpTapSurface row on iOS suppresses ripples, highlights on hold & quick tap, cancels on drag, and has no pending timers',
    (tester) async {
      final tp = TpColors.light();
      var taps = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light().copyWith(extensions: [tp]),
          home: Scaffold(
            body: Center(
              child: TpCard(
                child: TpTapSurface(
                  key: const ValueKey('tap-row'),
                  style: TpTapFeedbackStyle.row,
                  onTap: () => taps++,
                  child: const SizedBox(
                    height: 48,
                    width: double.infinity,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text('账户绑定'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      final rowFinder = find.byKey(const ValueKey('tap-row'));
      final inkWell = tester.widget<InkWell>(
        find.descendant(of: rowFinder, matching: find.byType(InkWell)),
      );
      expect(inkWell.splashFactory, NoSplash.splashFactory);

      Color? currentOverlayColor() {
        final boxes = tester.widgetList<DecoratedBox>(
          find.descendant(of: rowFinder, matching: find.byType(DecoratedBox)),
        );
        for (final box in boxes) {
          if (box.decoration case final BoxDecoration d when d.color != null) {
            return d.color;
          }
        }
        return null;
      }

      expect(currentOverlayColor(), isNull);

      // Hold past 42ms -> crisp row highlight renders without scaling the row.
      final center = tester.getCenter(rowFinder);
      final hold = await tester.startGesture(center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      final heldColor = currentOverlayColor();
      expect(heldColor, isNotNull);
      expect(heldColor!.a, greaterThan(0.2));
      expect(
        find.descendant(of: rowFinder, matching: find.byType(TpPressScale)),
        findsNothing,
      );

      // Drag past kTouchSlop -> cancels highlight immediately.
      await hold.moveBy(const Offset(0, kTouchSlop + 8));
      await tester.pump();
      expect(currentOverlayColor(), isNull);
      await hold.up();
      await tester.pumpAndSettle();
      expect(taps, 0);

      // Quick <40ms tap -> flashes full highlight on release then settles smoothly.
      final quick = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 20));
      await quick.up();
      await tester.pump();
      final flashColor = currentOverlayColor();
      expect(flashColor, isNotNull);
      expect(flashColor!.a, closeTo(0.90, 0.05));
      await tester.pumpAndSettle();
      expect(currentOverlayColor(), isNull);
      expect(taps, 1);

      // Bare tester.tap leaves zero pending dart:async Timers even without pumpAndSettle.
      await tester.tap(rowFinder);
      await tester.pump();
      expect(taps, 2);

      // Reduced motion disables animated fadeout delay cleanly.
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light().copyWith(extensions: [tp]),
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: TpTapSurface(
                key: const ValueKey('tap-row'),
                style: TpTapFeedbackStyle.row,
                onTap: () => taps++,
                child: const SizedBox(height: 48, width: 200),
              ),
            ),
          ),
        ),
      );
      final rm = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('tap-row'))),
      );
      await tester.pump();
      expect(currentOverlayColor(), isNotNull);
      await rm.up();
      await tester.pump();
      expect(currentOverlayColor(), isNull);
      expect(taps, 3);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'TpCard shrinks on press and fires onTap on iOS, and ThemeService disables splashes while exposing pressed overlays',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService(await SharedPreferences.getInstance());
      final themeService = ThemeService(storage);
      final theme = themeService.lightTheme;

      expect(theme.splashFactory, NoSplash.splashFactory);
      expect(
        theme.filledButtonTheme.style?.overlayColor
            ?.resolve({WidgetState.pressed}),
        isNotNull,
      );
      expect(
        theme.textButtonTheme.style?.overlayColor
            ?.resolve({WidgetState.pressed}),
        isNotNull,
      );
      expect(
        theme.iconButtonTheme.style?.overlayColor
            ?.resolve({WidgetState.pressed}),
        isNotNull,
      );

      var cardTaps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Center(
              child: TpCard(
                key: const ValueKey('interactive-card'),
                onTap: () => cardTaps++,
                child: const SizedBox(width: 240, height: 80),
              ),
            ),
          ),
        ),
      );

      final cardFinder = find.byKey(const ValueKey('interactive-card'));
      // The card press surface is the shared TpRipple: it owns the bounce.
      expect(
        find.descendant(of: cardFinder, matching: find.byType(TpRipple)),
        findsOneWidget,
      );

      final gesture = await tester.startGesture(tester.getCenter(cardFinder));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      final Iterable<Transform> transforms = tester.widgetList<Transform>(
        find.descendant(of: cardFinder, matching: find.byType(Transform)),
      );
      expect(
        transforms.any((Transform t) => t.transform.storage[0] < 0.99),
        isTrue,
      );

      await gesture.up();
      await tester.pumpAndSettle();
      expect(cardTaps, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
