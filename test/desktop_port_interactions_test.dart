import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/widgets/app_shell/app_destination.dart';
import 'package:techpie/widgets/app_shell/desktop/desktop_command_palette.dart';
import 'package:techpie/widgets/app_shell/desktop/desktop_shell.dart';
import 'package:techpie/widgets/desktop_select_popover.dart';
import 'package:techpie/widgets/swipeable_card.dart';

void main() {
  testWidgets('the desktop inspector closes when its course owner changes', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final revision = ValueNotifier(1);
    addTearDown(revision.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: DesktopShell(
          destinations: const [
            AppDestination(
              label: '课表',
              icon: Icons.event,
              selectedIcon: Icons.event,
              sfSymbol: 'calendar',
              selectedSfSymbol: 'calendar',
              page: SizedBox(),
            ),
          ],
          selectedIndex: 0,
          sidebarCollapsed: false,
          onDestinationSelected: (_) {},
          onToggleSidebarCollapsed: () {},
          child: Center(
            child: Builder(
              builder: (context) => TextButton(
                child: const Text('查看详情'),
                onPressed: () {
                  DesktopInspectorScope.maybeOf(context)!.show(
                    title: '第一位用户的课程',
                    owner: revision,
                    isCurrent: () => revision.value == 1,
                    builder: (_) => const Text('课程详情'),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(find.text('第一位用户的课程'), findsOneWidget);
    revision.value++;
    await tester.pumpAndSettle();
    expect(find.text('第一位用户的课程'), findsNothing);
  });

  testWidgets('private palette results require a query and expose keyboard actions', (
    tester,
  ) async {
    var opens = 0;
    var completions = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDesktopCommandPalette(
                context: context,
                items: [
                  DesktopCommandItem(
                    id: 'schedule',
                    title: '课表',
                    group: '导航',
                    icon: Icons.event,
                    onExecute: () {},
                  ),
                  DesktopCommandItem(
                    id: 'deadline.report',
                    title: '实验报告',
                    group: '待办',
                    icon: Icons.event,
                    requiresQuery: true,
                    onExecute: () => opens++,
                    alternatives: [
                      DesktopCommandItem(
                        id: 'deadline.report.complete',
                        title: '标记为完成',
                        group: '待办操作',
                        icon: Icons.check,
                        onExecute: () => completions++,
                      ),
                    ],
                  ),
                ],
              ),
              child: const Text('搜索'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('实验报告'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('desktop.command-palette-input')),
      '报告',
    );
    await tester.pumpAndSettle();
    expect(find.text('实验报告'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(find.text('标记为完成'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('实验报告'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(completions, 1);
    expect(opens, 0);
    expect(find.byKey(const ValueKey('desktop.command-palette')), findsNothing);
  });

  testWidgets('desktop select moves with its anchor and accepts keyboard selection', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var current = '第一项';
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Align(
              alignment: Alignment.center,
              child: DesktopSelectPopover<String>(
                items: const ['第一项', '第二项', '第三项'],
                value: current,
                onChanged: (value) => setState(() => current = value),
                labelBuilder: (item) => item,
                anchorBuilder: (context, open, toggle) =>
                    TextButton(onPressed: toggle, child: const Text('选择')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(find.text('第一项'));
    tester.view.physicalSize = const Size(950, 720);
    await tester.pumpAndSettle();
    final after = tester.getTopLeft(find.text('第一项'));
    expect(after.dx, greaterThan(before.dx));
    expect(after.dy, greaterThan(before.dy));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(current, '第二项');
    expect(find.text('第一项'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a stationary swipe card has no animated paint wrappers', (
    tester,
  ) async {
    var completed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SwipeableCard(
            startAction: const SwipeAction(
              icon: Icons.check,
              label: '完成',
              background: Colors.green,
              foreground: Colors.white,
            ),
            onStartSwipe: () => completed++,
            child: const SizedBox(width: double.infinity, height: 96),
          ),
        ),
      ),
    );
    Finder wraps(Type type) => find.descendant(
          of: find.byType(SwipeableCard),
          matching: find.byType(type),
        );
    expect(wraps(ClipRect), findsNothing);
    expect(wraps(Opacity), findsNothing);
    await tester.drag(find.byType(SwipeableCard), const Offset(390, 0));
    await tester.pumpAndSettle();
    expect(completed, 1);
    expect(wraps(ClipRect), findsNothing);
    expect(wraps(Opacity), findsNothing);
  });
}
