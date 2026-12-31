import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_colors.dart';

import 'support/pump_component.dart';

Widget _host({
  required List<int> initial,
  required ValueChanged<Set<int>> onChanged,
  List<TpTabItem> tabs = const <TpTabItem>[],
  bool allowMultiple = false,
}) {
  return SizedBox(
    width: 360,
    child: StatefulBuilder(
      builder: (BuildContext context, StateSetter setState) {
        final Set<int> selected = initial.toSet();
        return TpTabStrip(
          tabs: tabs.isEmpty
              ? const <TpTabItem>[
                  TpTabItem(label: '全部'),
                  TpTabItem(label: '未读', count: 3),
                  TpTabItem(label: '群组'),
                ]
              : tabs,
          selected: selected,
          allowMultiple: allowMultiple,
          onChanged: onChanged,
        );
      },
    ),
  );
}

void main() {
  const List<TpTabItem> tabs = <TpTabItem>[
    TpTabItem(label: '全部'),
    TpTabItem(label: '未读', count: 3),
    TpTabItem(label: '群组'),
  ];

  testWidgets('single select slides the pill onto the tapped tab', (
    WidgetTester tester,
  ) async {
    Set<int> selected = <int>{0};

    await pumpComponent(
      tester,
      StatefulBuilder(
        builder: (BuildContext context, StateSetter setState) {
          return SizedBox(
            width: 360,
            child: TpTabStrip(
              tabs: tabs,
              selected: selected,
              onChanged: (Set<int> next) => setState(() => selected = next),
            ),
          );
        },
      ),
    );

    final Rect before = tester.getRect(find.byKey(TpTabStrip.indicatorKey));
    await tester.tap(find.text('群组'));
    await tester.pumpAndSettle();

    expect(selected, <int>{2});
    final Rect after = tester.getRect(find.byKey(TpTabStrip.indicatorKey));
    expect(after.left, greaterThan(before.left));
    expect(after.center.dx, closeTo(tester.getCenter(find.text('群组')).dx, 1.0));
    expect(after.height, closeTo(28, 0.5));
    final DecoratedBox indicator = tester.widget<DecoratedBox>(
      find.byKey(TpTabStrip.indicatorKey),
    );
    expect(
      (indicator.decoration as BoxDecoration).color,
      TpColors.light().brandSoft,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('counter badge stays vertically centered when activated', (
    WidgetTester tester,
  ) async {
    Set<int> selected = <int>{0};
    await pumpComponent(
      tester,
      StatefulBuilder(
        builder: (BuildContext context, StateSetter setState) => SizedBox(
          width: 360,
          child: TpTabStrip(
            tabs: tabs,
            selected: selected,
            onChanged: (Set<int> next) => setState(() => selected = next),
          ),
        ),
      ),
    );

    final double beforeLabelY = tester.getCenter(find.text('未读')).dy;
    final double beforeBadgeY = tester.getCenter(find.text('3')).dy;
    expect(beforeBadgeY, closeTo(beforeLabelY, 0.5));

    await tester.tap(find.text('未读'));
    await tester.pumpAndSettle();

    final double afterLabelY = tester.getCenter(find.text('未读')).dy;
    final double afterBadgeY = tester.getCenter(find.text('3')).dy;
    expect(afterLabelY, closeTo(beforeLabelY, 0.5));
    expect(afterBadgeY, closeTo(afterLabelY, 0.5));
  });

  testWidgets('tapping the selected tab is a no-op', (
    WidgetTester tester,
  ) async {
    var calls = 0;
    await pumpComponent(
      tester,
      _host(initial: const <int>[0], onChanged: (_) => calls++),
    );

    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();

    expect(calls, 0);
  });

  testWidgets('multi select toggles without the sliding pill', (
    WidgetTester tester,
  ) async {
    Set<int> selected = <int>{0};

    await pumpComponent(
      tester,
      StatefulBuilder(
        builder: (BuildContext context, StateSetter setState) {
          return SizedBox(
            width: 360,
            child: TpTabStrip(
              allowMultiple: true,
              tabs: tabs,
              selected: selected,
              onChanged: (Set<int> next) => setState(() => selected = next),
            ),
          );
        },
      ),
    );

    expect(find.byKey(TpTabStrip.indicatorKey), findsNothing);
    expect(
      tester.widget<AnimatedOpacity>(
        find.byKey(TpTabStrip.pillKey(0)),
      ).opacity,
      1,
    );
    expect(
      tester.widget<AnimatedOpacity>(
        find.byKey(TpTabStrip.pillKey(1)),
      ).opacity,
      0,
    );

    await tester.tap(find.text('未读'));
    await tester.pumpAndSettle();
    expect(selected, <int>{0, 1});

    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(selected, <int>{1});
    expect(
      tester.widget<AnimatedOpacity>(
        find.byKey(TpTabStrip.pillKey(0)),
      ).opacity,
      0,
    );
  });

  testWidgets('counter renders inline and clamps at 99+', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      _host(
        initial: const <int>[1],
        onChanged: (_) {},
        tabs: const <TpTabItem>[
          TpTabItem(label: '全部'),
          TpTabItem(label: '未读', count: 120),
        ],
      ),
    );

    expect(find.text('99+'), findsOneWidget);
  });

  testWidgets('many tabs scroll instead of overflowing', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      _host(
        initial: const <int>[0],
        onChanged: (_) {},
        tabs: List<TpTabItem>.generate(
          10,
          (int index) => TpTabItem(label: '标签$index'),
        ),
      ),
      surface: const Size(260, 300),
    );

    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
