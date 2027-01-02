import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_colors.dart';
import 'package:techpie/theme/tp_density.dart';
import 'package:techpie/theme/tp_icons.dart';
import 'package:techpie/widgets/design_system/tp_list_row.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('cell renders leading, title, subtitle and value', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: TpCell(
          title: '账号与安全',
          subtitle: '登录态、密码',
          value: '已开启',
          icon: TpIcons.lock,
          showChevron: true,
          onTap: () {},
        ),
      ),
    );

    expect(find.text('账号与安全'), findsOneWidget);
    expect(find.text('登录态、密码'), findsOneWidget);
    expect(find.text('已开启'), findsOneWidget);
    expect(find.byIcon(TpIcons.lock), findsOneWidget);
    expect(find.byIcon(TpIcons.chevronRight), findsOneWidget);
  });

  testWidgets('keeps the colored brand icon', (WidgetTester tester) async {
    late Color expected;
    await pumpComponent(
      tester,
      Builder(
        builder: (BuildContext context) {
          expected = context.tpColors.brandInk;
          return const SizedBox(
            width: 360,
            child: TpCell(title: '通知', icon: TpIcons.bell),
          );
        },
      ),
    );

    final Icon icon = tester.widget<Icon>(find.byIcon(TpIcons.bell));
    expect(icon.color, expected);
  });

  testWidgets('single-line cells keep a roomy height', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const SizedBox(
        width: 360,
        child: TpCell(title: '通知', icon: TpIcons.bell),
      ),
    );

    expect(tester.getSize(find.byType(TpCell)).height, greaterThanOrEqualTo(48));
  });

  testWidgets('cell uses the shared ripple for hover and taps', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: TpCell(title: '通知', onTap: () => taps++),
      ),
    );

    final Finder tint = find.descendant(
      of: find.byType(TpCell),
      matching: find.byKey(TpRipple.hoverKey),
    );
    expect(tint, findsNothing);

    final TestGesture mouse = await hoverOver(tester, find.byType(TpCell));
    expect(tint, findsOneWidget);

    final MouseRegion region = tester.widget<MouseRegion>(
      find
          .descendant(
            of: find.byType(TpCell),
            matching: find.byType(MouseRegion),
          )
          .first,
    );
    expect(region.cursor, SystemMouseCursors.click);

    await mouse.moveTo(const Offset(1, 1));
    await tester.pumpAndSettle();

    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled cell has no ripple and reports nothing', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: TpCell(
          title: '通知',
          enabled: false,
          onTap: () => taps++,
        ),
      ),
    );

    expect(find.byType(TpRipple), findsNothing);
    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();
    expect(taps, 0);
  });

  group('hover surface and bottom divider alignment', () {
    Future<void> expectFlushDividerAndHover(
      WidgetTester tester,
      Widget cell, {
      required bool hasLeading,
    }) async {
      late TpDensity density;
      await pumpComponent(
        tester,
        Builder(
          builder: (BuildContext context) {
            density = context.tpDensity;
            return SizedBox(width: 360, child: cell);
          },
        ),
      );

      final Finder cellFinder = find.byType(TpCell);
      final Finder rippleFinder = find.descendant(
        of: cellFinder,
        matching: find.byType(TpRipple),
      );
      final Finder dividerFinder = find.descendant(
        of: cellFinder,
        matching: find.byType(TpDivider),
      );

      expect(rippleFinder, findsOneWidget);
      expect(dividerFinder, findsOneWidget);
      expect(
        find.descendant(of: rippleFinder, matching: find.byType(TpDivider)),
        findsNothing,
      );

      await hoverOver(tester, rippleFinder);
      final Finder hoverFinder = find.descendant(
        of: rippleFinder,
        matching: find.byKey(TpRipple.hoverKey),
      );
      expect(hoverFinder, findsOneWidget);

      final Rect cellRect = tester.getRect(cellFinder);
      final Rect rippleRect = tester.getRect(rippleFinder);
      final Rect hoverRect = tester.getRect(hoverFinder);
      final Rect dividerRect = tester.getRect(dividerFinder);

      expect(hoverRect.bottom, moreOrLessEquals(rippleRect.bottom, epsilon: 1e-4));
      expect(dividerRect.top, moreOrLessEquals(rippleRect.bottom, epsilon: 1e-4));
      expect(dividerRect.bottom, moreOrLessEquals(cellRect.bottom, epsilon: 1e-4));

      final TpDivider divider = tester.widget<TpDivider>(dividerFinder);
      expect(
        divider.indent,
        TpListRow.dividerIndentFor(density, hasLeading: hasLeading),
      );
      expect(divider.endIndent, density.cardPaddingHorizontal);
    }

    testWidgets('single-line copyable cell aligns divider flush with hover bottom', (
      WidgetTester tester,
    ) async {
      await expectFlushDividerAndHover(
        tester,
        const TpCell.copyable(
          title: '学号',
          value: '20250001',
          icon: TpIcons.bell,
          showDivider: true,
        ),
        hasLeading: true,
      );
    });

    testWidgets('single-line tap cell aligns divider flush with hover bottom', (
      WidgetTester tester,
    ) async {
      await expectFlushDividerAndHover(
        tester,
        TpCell(
          title: '通用设置',
          showChevron: true,
          showDivider: true,
          onTap: () {},
        ),
        hasLeading: false,
      );
    });

    testWidgets('toggle cell aligns divider flush with hover bottom', (
      WidgetTester tester,
    ) async {
      await expectFlushDividerAndHover(
        tester,
        TpCell.toggle(
          title: '夜间提醒',
          icon: TpIcons.bell,
          value: true,
          onChanged: (_) {},
          showDivider: true,
        ),
        hasLeading: true,
      );
    });

    testWidgets('checkbox cell aligns divider flush with hover bottom', (
      WidgetTester tester,
    ) async {
      await expectFlushDividerAndHover(
        tester,
        TpCell.checkbox(
          title: '记住选择',
          value: false,
          onChanged: (_) {},
          showDivider: true,
        ),
        hasLeading: false,
      );
    });

    testWidgets('two-line interactive cell aligns divider flush with hover bottom', (
      WidgetTester tester,
    ) async {
      await expectFlushDividerAndHover(
        tester,
        TpCell(
          title: '账号与安全',
          subtitle: '登录态、密码与设备管理',
          icon: TpIcons.lock,
          showChevron: true,
          showDivider: true,
          onTap: () {},
        ),
        hasLeading: true,
      );
    });

    testWidgets('disabled cell keeps divider flush at the bottom edge', (
      WidgetTester tester,
    ) async {
      await pumpComponent(
        tester,
        SizedBox(
          width: 360,
          child: TpCell(
            title: '暂不可用',
            enabled: false,
            showDivider: true,
            onTap: () {},
          ),
        ),
      );

      expect(find.byType(TpRipple), findsNothing);
      final Rect cellRect = tester.getRect(find.byType(TpCell));
      final Rect dividerRect = tester.getRect(find.byType(TpDivider));
      expect(dividerRect.bottom, moreOrLessEquals(cellRect.bottom, epsilon: 1e-4));
    });
  });

  testWidgets(
    'TpCellSkeleton matches TpCell height 1:1 and keeps divider flush at bottom',
    (WidgetTester tester) async {
      final GlobalKey singleReal = GlobalKey();
      final GlobalKey singleSkel = GlobalKey();
      final GlobalKey singleDivReal = GlobalKey();
      final GlobalKey singleDivSkel = GlobalKey();
      final GlobalKey twoLineReal = GlobalKey();
      final GlobalKey twoLineSkel = GlobalKey();
      final GlobalKey twoLineDivReal = GlobalKey();
      final GlobalKey twoLineDivSkel = GlobalKey();
      final GlobalKey toggleDivReal = GlobalKey();
      final GlobalKey toggleDivSkel = GlobalKey();
      final GlobalKey copyableDivReal = GlobalKey();
      final GlobalKey copyableDivSkel = GlobalKey();

      await pumpComponent(
        tester,
        SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              children: <Widget>[
                KeyedSubtree(
                  key: singleReal,
                  child: const TpCell(
                    title: '单行条目',
                    icon: TpIcons.bell,
                  ),
                ),
                KeyedSubtree(
                  key: singleSkel,
                  child: const TpCellSkeleton(hasLeading: true),
                ),
                KeyedSubtree(
                  key: singleDivReal,
                  child: const TpCell(
                    title: '单行带分割线',
                    icon: TpIcons.bell,
                    showDivider: true,
                  ),
                ),
                KeyedSubtree(
                  key: singleDivSkel,
                  child: const TpCellSkeleton(
                    hasLeading: true,
                    showDivider: true,
                  ),
                ),
                KeyedSubtree(
                  key: twoLineReal,
                  child: const TpCell(
                    title: '双行条目',
                    subtitle: '辅助说明文字',
                    icon: TpIcons.lock,
                  ),
                ),
                KeyedSubtree(
                  key: twoLineSkel,
                  child: const TpCellSkeleton(
                    hasLeading: true,
                    hasSubtitle: true,
                  ),
                ),
                KeyedSubtree(
                  key: twoLineDivReal,
                  child: const TpCell(
                    title: '双行带分割线',
                    subtitle: '辅助说明文字',
                    icon: TpIcons.lock,
                    showDivider: true,
                  ),
                ),
                KeyedSubtree(
                  key: twoLineDivSkel,
                  child: const TpCellSkeleton(
                    hasLeading: true,
                    hasSubtitle: true,
                    showDivider: true,
                  ),
                ),
                KeyedSubtree(
                  key: toggleDivReal,
                  child: TpCell.toggle(
                    title: '开关条目',
                    value: true,
                    onChanged: (_) {},
                    showDivider: true,
                  ),
                ),
                KeyedSubtree(
                  key: toggleDivSkel,
                  child: const TpCellSkeleton.toggle(showDivider: true),
                ),
                KeyedSubtree(
                  key: copyableDivReal,
                  child: const TpCell.copyable(
                    title: '学号',
                    value: '20250001',
                    showDivider: true,
                  ),
                ),
                KeyedSubtree(
                  key: copyableDivSkel,
                  child: const TpCellSkeleton.copyable(showDivider: true),
                ),
              ],
            ),
          ),
        ),
      );

      void expectMatchedHeight(GlobalKey realKey, GlobalKey skelKey) {
        final double realHeight = tester.getSize(find.byKey(realKey)).height;
        final double skelHeight = tester.getSize(find.byKey(skelKey)).height;
        expect((realHeight - skelHeight).abs(), lessThanOrEqualTo(1.0));
      }

      expectMatchedHeight(singleReal, singleSkel);
      expectMatchedHeight(singleDivReal, singleDivSkel);
      expectMatchedHeight(twoLineReal, twoLineSkel);
      expectMatchedHeight(twoLineDivReal, twoLineDivSkel);
      expectMatchedHeight(toggleDivReal, toggleDivSkel);
      expectMatchedHeight(copyableDivReal, copyableDivSkel);

      for (final GlobalKey skelKey in <GlobalKey>[
        singleDivSkel,
        twoLineDivSkel,
        toggleDivSkel,
        copyableDivSkel,
      ]) {
        final Finder skelFinder = find.byKey(skelKey);
        final Rect skelRect = tester.getRect(skelFinder);
        final Rect dividerRect = tester.getRect(
          find.descendant(of: skelFinder, matching: find.byType(TpDivider)),
        );
        expect(
          dividerRect.bottom,
          moreOrLessEquals(skelRect.bottom, epsilon: 1e-4),
        );
      }
    },
  );
}
