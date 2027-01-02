import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_colors.dart';
import 'package:techpie/theme/tp_icons.dart';
import 'package:techpie/widgets/adaptive_context_menu.dart';
import 'package:techpie/widgets/adaptive_popup_menu_button.dart';
import 'package:techpie/widgets/tg_context_menu.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('menu opens, lists items and reports the selection', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpPopupMenuButton(
        icon: TpIcons.more,
        items: <TpPopupMenuItem>[
          TpPopupMenuItem(label: '设置', onTap: () => taps++),
          const TpPopupMenuItem(label: '退出', destructive: true),
        ],
      ),
    );

    await tester.tap(find.byType(TpPopupMenuButton));
    await tester.pumpAndSettle();

    expect(find.byKey(TpPopupMenuButton.menuKey), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('退出'), findsOneWidget);

    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();

    expect(taps, 1);
    expect(find.byKey(TpPopupMenuButton.menuKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping outside dismisses without a selection', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpPopupMenuButton(
        icon: TpIcons.more,
        items: <TpPopupMenuItem>[
          TpPopupMenuItem(label: '设置', onTap: () => taps++),
        ],
      ),
    );

    await tester.tap(find.byType(TpPopupMenuButton));
    await tester.pumpAndSettle();
    expect(find.byKey(TpPopupMenuButton.menuKey), findsOneWidget);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(taps, 0);
    expect(find.byKey(TpPopupMenuButton.menuKey), findsNothing);
  });

  testWidgets('disabled item neither fires nor closes the menu', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpPopupMenuButton(
        icon: TpIcons.more,
        items: <TpPopupMenuItem>[
          TpPopupMenuItem(
            label: '清除缓存',
            enabled: false,
            onTap: () => taps++,
          ),
        ],
      ),
    );

    await tester.tap(find.byType(TpPopupMenuButton));
    await tester.pumpAndSettle();

    await tester.tap(find.text('清除缓存'));
    await tester.pumpAndSettle();

    expect(taps, 0);
    expect(find.byKey(TpPopupMenuButton.menuKey), findsOneWidget);
  });

  testWidgets('section header and separator band render but do not react', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpPopupMenuButton(
        icon: TpIcons.more,
        items: <TpPopupMenuItem>[
          const TpPopupMenuItem.section(label: '操作'),
          TpPopupMenuItem(label: '新建群组', onTap: () => taps++),
          const TpPopupMenuItem.gap(),
          TpPopupMenuItem(label: '设置', onTap: () => taps++),
        ],
      ),
    );

    await tester.tap(find.byType(TpPopupMenuButton));
    await tester.pumpAndSettle();

    expect(find.text('操作'), findsOneWidget);
    expect(find.byKey(TpPopupMenuItem.sectionKey), findsOneWidget);
    final Finder band = find.byKey(TpPopupMenuItem.gapKey);
    expect(band, findsOneWidget);
    // Both the separator band and the row press surface span the whole panel,
    // with no ring of panel padding around them.
    final Rect panel = tester.getRect(find.byKey(TpPopupMenuButton.menuKey));
    final Rect bandRect = tester.getRect(band);
    expect(bandRect.height, 8);
    expect(bandRect.width, panel.width);
    expect(bandRect.left, panel.left);
    final Finder rowPress = find
        .ancestor(
          of: find.text('新建群组'),
          matching: find.byType(TpRipple),
        )
        .first;
    expect(tester.getSize(rowPress).width, panel.width);

    await tester.tap(find.text('操作'));
    await tester.pumpAndSettle();

    expect(taps, 0);
    expect(find.byKey(TpPopupMenuButton.menuKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rows are square at the top when a section sits above', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const TpPopupMenuButton(
        icon: TpIcons.more,
        items: <TpPopupMenuItem>[
          TpPopupMenuItem.section(label: '操作'),
          TpPopupMenuItem(label: '新建群组'),
          TpPopupMenuItem(label: '设置'),
        ],
      ),
    );

    await tester.tap(find.byType(TpPopupMenuButton));
    await tester.pumpAndSettle();

    TpRipple rowOf(String label) => tester.widget<TpRipple>(
      find
          .ancestor(of: find.text(label), matching: find.byType(TpRipple))
          .first,
    );

    expect(rowOf('新建群组').borderRadius?.topLeft, Radius.zero);
    expect(rowOf('设置').borderRadius?.bottomLeft, const Radius.circular(6));
  });

  testWidgets('dismiss fades out instead of vanishing', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const TpPopupMenuButton(
        icon: TpIcons.more,
        items: <TpPopupMenuItem>[TpPopupMenuItem(label: '设置')],
      ),
    );

    await tester.tap(find.byType(TpPopupMenuButton));
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(2, 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    expect(find.byKey(TpPopupMenuButton.menuKey), findsOneWidget);
    final Iterable<Opacity> fading = tester.widgetList<Opacity>(
      find.ancestor(
        of: find.byKey(TpPopupMenuButton.menuKey),
        matching: find.byType(Opacity),
      ),
    );
    expect(fading.any((Opacity o) => o.opacity < 1), isTrue);

    await tester.pumpAndSettle();
    expect(find.byKey(TpPopupMenuButton.menuKey), findsNothing);
  });

  testWidgets('menu flips above an anchor at the bottom edge', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: TpPopupMenuButton(
              icon: TpIcons.more,
              items: <TpPopupMenuItem>[
                TpPopupMenuItem.section(label: '操作'),
                TpPopupMenuItem(label: '新建群组'),
                TpPopupMenuItem(label: '新建频道'),
                TpPopupMenuItem.gap(),
                TpPopupMenuItem(label: '通讯录'),
              ],
            ),
          ),
        ),
      ),
    );

    final Rect anchor = tester.getRect(find.byType(TpPopupMenuButton));
    await tester.tap(find.byType(TpPopupMenuButton));
    await tester.pumpAndSettle();

    final Rect panel = tester.getRect(find.byKey(TpPopupMenuButton.menuKey));
    expect(panel.bottom, lessThanOrEqualTo(anchor.top));
  });

  testWidgets('selected item shows its check before the label', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const TpPopupMenuButton(
        icon: TpIcons.more,
        items: <TpPopupMenuItem>[
          TpPopupMenuItem(label: '当前选项', selected: true),
          TpPopupMenuItem(label: '其他选项'),
        ],
      ),
    );

    await tester.tap(find.byType(TpPopupMenuButton));
    await tester.pumpAndSettle();

    final Finder check = find.byIcon(TpIcons.check);
    expect(check, findsOneWidget);
    expect(
      tester.getCenter(check).dx,
      lessThan(tester.getCenter(find.text('当前选项')).dx),
    );
    // Unselected sibling reserves the same leading slot so labels stay aligned.
    expect(
      tester.getTopLeft(find.text('其他选项')).dx,
      closeTo(tester.getTopLeft(find.text('当前选项')).dx, 0.01),
    );
  });

  testWidgets(
    'checkable items render ON/OFF icons and keep identical label x-offset',
    (WidgetTester tester) async {
      await pumpComponent(
        tester,
        const TpPopupMenuButton(
          icon: TpIcons.more,
          items: <TpPopupMenuItem>[
            TpPopupMenuItem(label: '显示周六', checked: true),
            TpPopupMenuItem(label: '显示周日', checked: false),
            TpPopupMenuItem(
              label: '显示非本周课程',
              icon: TpIcons.eye,
              checked: true,
            ),
            TpPopupMenuItem(
              label: '隐藏提示',
              icon: TpIcons.eyeOff,
              checked: false,
            ),
            TpPopupMenuItem(label: '普通无图标项'),
          ],
        ),
      );

      await tester.tap(find.byType(TpPopupMenuButton));
      await tester.pumpAndSettle();

      final TpColors colors = tester
          .element(find.byKey(TpPopupMenuButton.menuKey))
          .tpColors;

      // Default ON/OFF icons when no explicit icon is provided.
      final Icon onDefaultIcon = tester.widget<Icon>(
        find.byIcon(TpIcons.checkCircle),
      );
      final Icon offDefaultIcon = tester.widget<Icon>(
        find.byIcon(TpIcons.circle),
      );
      expect(onDefaultIcon.color, colors.brandInk);
      expect(offDefaultIcon.color, colors.textMuted);

      // Explicit ON/OFF icons are preserved (never clobbered by TpIcons.check)
      // and tinted distinctly for active vs inactive state.
      final Icon onCustomIcon = tester.widget<Icon>(find.byIcon(TpIcons.eye));
      final Icon offCustomIcon = tester.widget<Icon>(
        find.byIcon(TpIcons.eyeOff),
      );
      expect(onCustomIcon.color, colors.brandInk);
      expect(offCustomIcon.color, colors.textMuted);

      // Every label in the menu shares the exact same x-offset, including
      // unchecked items and sibling items without icons.
      final double expectedX = tester.getTopLeft(find.text('显示周六')).dx;
      for (final String label in <String>[
        '显示周日',
        '显示非本周课程',
        '隐藏提示',
        '普通无图标项',
      ]) {
        expect(
          tester.getTopLeft(find.text(label)).dx,
          closeTo(expectedX, 0.01),
          reason: '$label label shifted horizontally instead of staying aligned',
        );
      }
    },
  );

  testWidgets(
    'AdaptivePopupMenuButton, AdaptiveContextMenu, and TgContextMenu preserve checkable ON/OFF icons and alignment',
    (WidgetTester tester) async {
      await pumpComponent(
        tester,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            AdaptivePopupMenuButton<String>(
              onSelected: (_) {},
              items: const <AdaptivePopupMenuItem<String>>[
                AdaptivePopupMenuItem<String>(
                  value: 'sat',
                  label: '周六',
                  checked: true,
                ),
                AdaptivePopupMenuItem<String>(
                  value: 'sun',
                  label: '周日',
                  checked: false,
                ),
                AdaptivePopupMenuItem<String>(
                  value: 'refresh',
                  label: '刷新',
                  icon: TpIcons.refresh,
                ),
              ],
            ),
            Builder(
              builder: (BuildContext context) => TpButton(
                label: '打开上下文菜单',
                onPressed: () => unawaited(
                  showAdaptiveContextMenu<String>(
                    context: context,
                    globalPosition: const Offset(100, 120),
                    items: const <AdaptiveContextMenuItem<String>>[
                      AdaptiveContextMenuItem<String>(
                        value: 'a',
                        label: '已开启',
                        checked: true,
                      ),
                      AdaptiveContextMenuItem<String>(
                        value: 'b',
                        label: '未开启',
                        checked: false,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Builder(
              builder: (BuildContext context) => TpButton(
                label: '打开TG菜单',
                onPressed: () => unawaited(
                  showTgContextMenu(
                    context: context,
                    globalPosition: const Offset(100, 120),
                    items: <TgContextMenuItem>[
                      TgContextMenuItem(
                        label: 'TG开',
                        checked: true,
                        onSelected: () {},
                      ),
                      TgContextMenuItem(
                        label: 'TG关',
                        checked: false,
                        onSelected: () {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );

      // 1. AdaptivePopupMenuButton
      await tester.tap(find.byType(TpPopupMenuButton));
      await tester.pumpAndSettle();
      expect(find.byIcon(TpIcons.checkCircle), findsOneWidget);
      expect(find.byIcon(TpIcons.circle), findsOneWidget);
      expect(find.byIcon(TpIcons.refresh), findsOneWidget);
      final double adaptiveX = tester.getTopLeft(find.text('周六')).dx;
      expect(tester.getTopLeft(find.text('周日')).dx, closeTo(adaptiveX, 0.01));
      expect(tester.getTopLeft(find.text('刷新')).dx, closeTo(adaptiveX, 0.01));
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();

      // 2. showAdaptiveContextMenu
      await tester.tap(find.text('打开上下文菜单'));
      await tester.pumpAndSettle();
      expect(find.byIcon(TpIcons.checkCircle), findsOneWidget);
      expect(find.byIcon(TpIcons.circle), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('未开启')).dx,
        closeTo(tester.getTopLeft(find.text('已开启')).dx, 0.01),
      );
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();

      // 3. showTgContextMenu
      await tester.tap(find.text('打开TG菜单'));
      await tester.pumpAndSettle();
      expect(find.byIcon(TpIcons.checkCircle), findsOneWidget);
      expect(find.byIcon(TpIcons.circle), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('TG关')).dx,
        closeTo(tester.getTopLeft(find.text('TG开')).dx, 0.01),
      );
    },
  );

  testWidgets(
    'popup menu drop shadow is never wrapped in an outer clip during open/close animation',
    (WidgetTester tester) async {
      await pumpComponent(
        tester,
        const TpPopupMenuButton(
          icon: TpIcons.more,
          items: <TpPopupMenuItem>[
            TpPopupMenuItem(label: '刷新', icon: TpIcons.refresh),
            TpPopupMenuItem(label: '显示周六', checked: true),
            TpPopupMenuItem(label: '显示周日', checked: false),
            TpPopupMenuItem(label: '导出课表', icon: TpIcons.share),
          ],
        ),
      );

      await tester.tap(find.byType(TpPopupMenuButton));
      // Sample mid-open animation frames before the reveal completes.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 35));

      final Finder menuFinder = find.byKey(TpPopupMenuButton.menuKey);
      expect(menuFinder, findsOneWidget);

      void expectNoOuterClipAroundMenu() {
        for (final Type clipType in <Type>[
          ClipRect,
          ClipRRect,
          ClipPath,
          ClipOval,
        ]) {
          expect(
            find.ancestor(of: menuFinder, matching: find.byType(clipType)),
            findsNothing,
            reason:
                '$clipType must not wrap TpGlassSurface or it clips the drop shadow',
          );
        }
        final Stack menuStack = tester.widget<Stack>(
          find.ancestor(of: menuFinder, matching: find.byType(Stack)).first,
        );
        expect(menuStack.clipBehavior, Clip.none);
      }

      // Mid-open: shadow surface has no clipping ancestors and is actively growing.
      expectNoOuterClipAroundMenu();
      final double midHeight = tester.getSize(menuFinder).height;

      await tester.pumpAndSettle();
      expectNoOuterClipAroundMenu();
      final double fullHeight = tester.getSize(menuFinder).height;
      expect(midHeight, lessThan(fullHeight));
      expect(midHeight, greaterThan(0));

      // Mid-close: still zero clipping ancestors around the glass shadow surface.
      await tester.tapAt(const Offset(4, 4));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(menuFinder, findsOneWidget);
      expectNoOuterClipAroundMenu();

      await tester.pumpAndSettle();
      expect(menuFinder, findsNothing);
    },
  );
}
