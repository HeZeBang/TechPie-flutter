import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_colors.dart';
import 'package:techpie/theme/tp_icons.dart';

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
}
