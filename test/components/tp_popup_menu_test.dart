import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_icons.dart';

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
  });
}
