import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('header is plain text on the background, inset 16 dp', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const SizedBox(width: 360, child: TpSectionHeader(title: '更多操作')),
    );

    expect(find.text('更多操作'), findsOneWidget);
    final Rect header = tester.getRect(find.byType(TpSectionHeader));
    final Rect label = tester.getRect(find.text('更多操作'));
    expect(label.left - header.left, 16);
    // No filled band: the header paints no background behind the label.
    expect(find.byType(Container), findsNothing);
  });

  testWidgets('subtitle sits under the band, not inside it', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const SizedBox(
        width: 360,
        child: TpSectionHeader(
          title: '更多操作',
          subtitle: '这些设置影响账号安全与登录',
        ),
      ),
    );

    final double titleBottom = tester.getRect(find.text('更多操作')).bottom;
    final double subtitleTop = tester.getRect(
      find.text('这些设置影响账号安全与登录'),
    ).top;
    expect(subtitleTop, greaterThanOrEqualTo(titleBottom));
  });

  testWidgets('footer action is centred and tappable', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: TpSectionFooter(label: '全部', onTap: () => taps++),
      ),
    );

    final Rect footer = tester.getRect(find.byType(TpSectionFooter));
    final Rect label = tester.getRect(find.text('全部'));
    expect(label.center.dx, closeTo(footer.center.dx, 1));

    final Finder tint = find.byKey(TpRipple.hoverKey);
    expect(tint, findsNothing);
    await hoverOver(tester, find.byType(TpSectionFooter));
    expect(tint, findsOneWidget);

    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });
}
