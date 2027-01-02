import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_colors.dart';
import 'package:techpie/theme/tp_tokens.dart';

ThemeData _theme(TpColors colors) => ThemeData(
  brightness: colors.brightness,
  colorScheme: colors.toColorScheme(),
  useMaterial3: true,
  scaffoldBackgroundColor: colors.canvas,
  extensions: <ThemeExtension<dynamic>>[colors],
);

Widget _buildInlineSearchHarness({
  required TpFloatingSearchController controller,
  required VoidCallback onItemTapped,
  TpColors? colors,
  bool disableAnimations = false,
  bool extendBehindBar = false,
  double chromeTopInset = 0.0,
  ValueChanged<String>? onChanged,
}) {
  final TpColors resolved = colors ?? TpColors.light();
  Widget body = TpFloatingSearchHost(
    controller: controller,
    hintText: '搜索示例',
    onChanged: onChanged,
    child: ListView.builder(
      padding: EdgeInsets.fromLTRB(
        TpTokens.space4,
        chromeTopInset + TpTokens.space3,
        TpTokens.space4,
        TpTokens.space6,
      ),
      itemCount: 31,
      itemBuilder: (BuildContext context, int index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: TpTokens.space3),
            child: TpFloatingSearchInline(
              controller: controller,
              hintText: '搜索示例',
              onChanged: onChanged,
            ),
          );
        }
        return SizedBox(
          height: 56,
          child: TpCell(
            key: ValueKey<String>('item-$index'),
            title: '列表项 $index',
            onTap: onItemTapped,
          ),
        );
      },
    ),
  );

  if (chromeTopInset > 0) {
    body = TpChromeInsetsScope(
      insets: TpChromeInsets(top: chromeTopInset, bottom: 0),
      child: body,
    );
  }

  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: _theme(resolved),
    builder: (BuildContext context, Widget? child) {
      if (!disableAnimations) return child!;
      return MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      );
    },
    home: Scaffold(
      extendBodyBehindAppBar: extendBehindBar,
      appBar: TpAppBar(
        title: '测试页',
        glass: false,
        actions: <Widget>[
          TpFloatingSearchAction(
            controller: controller,
            tooltip: '搜索列表',
          ),
        ],
      ),
      body: body,
    ),
  );
}

void main() {
  testWidgets(
    'inline search hides on scroll down, animates AppBar action in, and floats shadowed pill over list without blocking taps',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final TpFloatingSearchController controller = TpFloatingSearchController();
      addTearDown(controller.dispose);
      int tappedCount = 0;
      String? lastQuery;

      await tester.pumpWidget(
        _buildInlineSearchHarness(
          controller: controller,
          onItemTapped: () => tappedCount++,
          onChanged: (String v) => lastQuery = v,
        ),
      );
      await tester.pumpAndSettle();

      // At scroll offset 0: inline search visible, AppBar action hidden, no overlay.
      expect(find.byType(TpFloatingSearchInline), findsOneWidget);
      expect(find.byKey(TpFloatingSearchAction.buttonKey), findsNothing);
      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsNothing);

      // Scroll down past the inline search bar.
      await tester.drag(find.byType(ListView), const Offset(0, -260));
      await tester.pumpAndSettle();

      expect(controller.isScrolledPastInline, isTrue);
      expect(controller.showAppBarAction, isTrue);
      expect(find.byKey(TpFloatingSearchAction.buttonKey), findsOneWidget);
      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsNothing);

      // Tap AppBar search icon -> floating shadowed capsule slides down.
      await tester.tap(find.byKey(TpFloatingSearchAction.buttonKey));
      await tester.pumpAndSettle();

      expect(controller.isFloatingOpen, isTrue);
      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsOneWidget);
      expect(find.byKey(TpFloatingSearchHost.floatingFieldKey), findsOneWidget);
      // AppBar search icon hides while floating pill is open.
      expect(find.byKey(TpFloatingSearchAction.buttonKey), findsNothing);

      // Verify floating pill has elevated drop shadow and NO full-screen backdrop.
      final AnimatedContainer pillBox = tester.widget<AnimatedContainer>(
        find
            .descendant(
              of: find.byKey(TpFloatingSearchHost.floatingFieldKey),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      final BoxDecoration pillDecoration = pillBox.decoration! as BoxDecoration;
      expect(pillDecoration.boxShadow, isNotNull);
      expect(pillDecoration.boxShadow, isNotEmpty);
      // Overlay itself has NO modal barrier or opaque full-width backdrop slab.
      expect(
        find.descendant(
          of: find.byKey(TpFloatingSearchHost.overlayKey),
          matching: find.byType(ModalBarrier),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(TpFloatingSearchHost.overlayKey),
          matching: find.byType(ColoredBox),
        ),
        findsNothing,
      );

      // Tapping a list item below the floating pill still passes through!
      final Finder visibleRow = find.byKey(const ValueKey<String>('item-9'));
      expect(visibleRow, findsOneWidget);
      await tester.tap(visibleRow);
      await tester.pumpAndSettle();
      expect(tappedCount, 1);

      // Typing in floating pill updates query.
      await tester.enterText(
        find.descendant(
          of: find.byKey(TpFloatingSearchHost.floatingFieldKey),
          matching: find.byType(TextField),
        ),
        '算法',
      );
      await tester.pumpAndSettle();
      expect(lastQuery, '算法');
      expect(controller.text, '算法');

      // Tap close button on floating pill -> retracts and brings AppBar icon back.
      await tester.tap(find.byKey(TpFloatingSearchHost.closeButtonKey));
      await tester.pumpAndSettle();
      expect(controller.isFloatingOpen, isFalse);
      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsNothing);
      expect(find.byKey(TpFloatingSearchAction.buttonKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pulling down reveals floating pill, scrolling down while empty retracts it, and returning to offset 0 hands back to inline without double bar',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final TpFloatingSearchController controller = TpFloatingSearchController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildInlineSearchHarness(
          controller: controller,
          onItemTapped: () {},
        ),
      );
      await tester.pumpAndSettle();

      // Scroll far down.
      await tester.drag(find.byType(ListView), const Offset(0, -420));
      await tester.pumpAndSettle();
      expect(controller.isScrolledPastInline, isTrue);
      expect(controller.isFloatingOpen, isFalse);

      // Pull down slightly (scroll up by ~80px while still scrolled down).
      await tester.drag(find.byType(ListView), const Offset(0, 80));
      await tester.pumpAndSettle();
      expect(controller.isFloatingOpen, isTrue);
      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsOneWidget);

      // Scroll down again while empty & unfocused -> retracts floating pill.
      await tester.drag(find.byType(ListView), const Offset(0, -90));
      await tester.pumpAndSettle();
      expect(controller.isFloatingOpen, isFalse);
      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsNothing);
      expect(find.byKey(TpFloatingSearchAction.buttonKey), findsOneWidget);

      // Pull down again to summon floating, then scroll all the way back to 0.
      await tester.drag(find.byType(ListView), const Offset(0, 80));
      await tester.pumpAndSettle();
      expect(controller.isFloatingOpen, isTrue);

      await tester.drag(find.byType(ListView), const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(controller.isScrolledPastInline, isFalse);
      expect(controller.isFloatingOpen, isFalse);
      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsNothing);
      expect(find.byType(TpFloatingSearchInline), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'overlayOnly mode floats shadowed search over list without shifting list layout and respects TpChromeInsets',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final TpFloatingSearchController controller = TpFloatingSearchController(
        mode: TpFloatingSearchMode.overlayOnly,
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _theme(TpColors.light()),
          home: Scaffold(
            extendBodyBehindAppBar: true,
            appBar: TpAppBar(
              title: 'Deadlines',
              glass: false,
              actions: <Widget>[
                TpFloatingSearchAction(
                  controller: controller,
                  tooltip: '搜索截止事项',
                  closeTooltip: '关闭搜索',
                  clearOnClose: true,
                ),
              ],
            ),
            body: TpChromeInsetsScope(
              insets: const TpChromeInsets(top: 72, bottom: 0),
              child: TpFloatingSearchHost(
                controller: controller,
                hintText: '搜索课程名或标题',
                child: ListView(
                  padding: const EdgeInsets.only(top: 84),
                  children: const <Widget>[
                    TpCell(key: ValueKey<String>('first-row'), title: '作业 1'),
                    TpCell(title: '作业 2'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final double rowTopBefore =
          tester.getTopLeft(find.byKey(const ValueKey<String>('first-row'))).dy;
      expect(find.byTooltip('搜索截止事项'), findsOneWidget);
      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsNothing);

      // Tap search action -> floating pill slides down right below chromeTopInset.
      await tester.tap(find.byTooltip('搜索截止事项'));
      await tester.pumpAndSettle();

      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsOneWidget);
      expect(find.byTooltip('关闭搜索'), findsOneWidget);
      final double overlayTop =
          tester.getTopLeft(find.byKey(TpFloatingSearchHost.overlayKey)).dy;
      expect(overlayTop, closeTo(72 + TpTokens.space2, 0.5));

      // List did NOT get pushed down!
      final double rowTopAfter =
          tester.getTopLeft(find.byKey(const ValueKey<String>('first-row'))).dy;
      expect(rowTopAfter, rowTopBefore);

      // Enter text then close via AppBar close button -> clears query.
      await tester.enterText(find.byType(TextField), 'CS110');
      await tester.pumpAndSettle();
      expect(controller.text, 'CS110');

      await tester.tap(find.byTooltip('关闭搜索'));
      await tester.pumpAndSettle();
      expect(controller.isFloatingOpen, isFalse);
      expect(controller.text, isEmpty);
      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Reduce Motion snaps all transitions with zero crashes', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final TpFloatingSearchController controller = TpFloatingSearchController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _buildInlineSearchHarness(
        controller: controller,
        onItemTapped: () {},
        disableAnimations: true,
      ),
    );
    await tester.pump();

    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pump();
    expect(find.byKey(TpFloatingSearchAction.buttonKey), findsOneWidget);

    await tester.tap(find.byKey(TpFloatingSearchAction.buttonKey));
    await tester.pump();
    expect(find.byKey(TpFloatingSearchHost.overlayKey), findsOneWidget);

    await tester.tap(find.byKey(TpFloatingSearchHost.closeButtonKey));
    await tester.pump();
    expect(find.byKey(TpFloatingSearchHost.overlayKey), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
