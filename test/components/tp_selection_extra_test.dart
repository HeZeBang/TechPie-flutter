import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_icons.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('select opens the menu and reports the chosen value', (
    WidgetTester tester,
  ) async {
    String? picked;
    await pumpComponent(
      tester,
      SizedBox(
        width: 320,
        child: TpSelect<String>(
          label: '等级',
          value: 'A',
          onChanged: (String value) => picked = value,
          options: const <TpSelectOption<String>>[
            TpSelectOption(value: 'A', label: 'A 级'),
            TpSelectOption(value: 'B', label: 'B 级'),
          ],
        ),
      ),
    );

    await tester.tap(find.text('A 级'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('B 级').last);
    await tester.pumpAndSettle();

    expect(picked, 'B');
    expect(tester.takeException(), isNull);
  });

  testWidgets('multi select commits the checkbox draft', (
    WidgetTester tester,
  ) async {
    Set<String>? picked;
    await pumpComponent(
      tester,
      SizedBox(
        width: 320,
        child: TpMultiSelect<String>(
          label: '模块',
          values: const <String>{'A'},
          onChanged: (Set<String> value) => picked = value,
          options: const <TpMultiSelectOption<String>>[
            TpMultiSelectOption(value: 'A', label: '课程'),
            TpMultiSelectOption(value: 'B', label: '校园卡'),
          ],
        ),
      ),
    );

    await tester.tap(find.text('课程').first);
    await tester.pumpAndSettle();
    expect(find.byType(TpDialog), findsOneWidget);

    await tester.tap(find.text('校园卡').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    expect(picked, <String>{'A', 'B'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('radio group changes the selection', (WidgetTester tester) async {
    String? picked;
    await pumpComponent(
      tester,
      SizedBox(
        width: 320,
        child: TpRadioGroup<String>(
          value: 'A',
          onChanged: (String value) => picked = value,
          options: const <TpRadioOption<String>>[
            TpRadioOption(value: 'A', label: '选项 A'),
            TpRadioOption(value: 'B', label: '选项 B'),
          ],
        ),
      ),
    );

    await tester.tap(find.text('选项 B'));
    await tester.pumpAndSettle();
    expect(picked, 'B');
  });

  testWidgets('chip reports taps and deletion', (WidgetTester tester) async {
    var taps = 0;
    var deleted = 0;
    await pumpComponent(
      tester,
      Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TpChip(label: '标签', onTap: () => taps++),
          TpChip(label: '可删', onDeleted: () => deleted++),
        ],
      ),
    );

    await tester.tap(find.text('标签'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(TpIcons.close).first);
    await tester.pumpAndSettle();

    expect(taps, 1);
    expect(deleted, 1);
  });

  testWidgets('slider reports new values', (WidgetTester tester) async {
    double? value;
    await pumpComponent(
      tester,
      SizedBox(
        width: 320,
        child: TpSlider(value: 0.2, onChanged: (double next) => value = next),
      ),
    );

    await tester.tapAt(tester.getCenter(find.byType(Slider)));
    await tester.pumpAndSettle();
    expect(value, isNotNull);
  });
}
