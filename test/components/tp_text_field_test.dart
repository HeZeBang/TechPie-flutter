import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('typing reports text and reveals the clear affordance', (
    WidgetTester tester,
  ) async {
    final TextEditingController controller = TextEditingController();
    addTearDown(controller.dispose);
    String? changed;

    await pumpComponent(
      tester,
      SizedBox(
        width: 320,
        child: TpTextField(
          controller: controller,
          hintText: '输入昵称',
          onChanged: (String value) => changed = value,
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '李四');
    await tester.pumpAndSettle();

    expect(changed, '李四');
    expect(find.byKey(TpTextField.clearButtonKey), findsOneWidget);

    await tester.tap(find.byKey(TpTextField.clearButtonKey));
    await tester.pumpAndSettle();

    expect(controller.text, isEmpty);
    expect(find.byKey(TpTextField.clearButtonKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('focus swaps the outline animation without shifting layout size', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const SizedBox(
        width: 320,
        child: TpTextField(
          label: '昵称',
          hintText: '聚焦试试',
          helperText: '不会引起尺寸变化',
          maxLength: 20,
        ),
      ),
    );

    final Size before = tester.getSize(find.byType(TpTextField));

    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode?.hasFocus,
      isTrue,
    );
    expect(tester.getSize(find.byType(TpTextField)), before);
    expect(find.text('0/20'), findsOneWidget);
    expect(find.text('不会引起尺寸变化'), findsOneWidget);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(TpTextField)), before);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hover changes the field fill and shows a text cursor', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const SizedBox(width: 320, child: TpTextField(hintText: 'hover')),
    );

    Color fill() {
      final AnimatedContainer container = tester.widget<AnimatedContainer>(
        find
            .descendant(
              of: find.byType(TpTextField),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      return (container.decoration! as BoxDecoration).color!;
    }

    final Color before = fill();
    final TestGesture mouse = await hoverOver(
      tester,
      find.byType(TextField),
    );
    expect(fill(), isNot(before));
    final MouseRegion region = tester.widget<MouseRegion>(
      find
          .descendant(
            of: find.byType(TpTextField),
            matching: find.byType(MouseRegion),
          )
          .first,
    );
    expect(region.cursor, SystemMouseCursors.text);

    await mouse.moveTo(const Offset(1, 1));
    await tester.pumpAndSettle();
    expect(fill(), before);
  });

  testWidgets('disabled field is not editable', (WidgetTester tester) async {
    await pumpComponent(
      tester,
      const SizedBox(
        width: 320,
        child: TpTextField(hintText: '禁用', enabled: false),
      ),
    );

    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    expect(find.byKey(TpTextField.clearButtonKey), findsNothing);
  });

  testWidgets('error text renders below the field', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const SizedBox(
        width: 320,
        child: TpTextField(hintText: '邮箱', errorText: '必填'),
      ),
    );

    expect(find.text('必填'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
