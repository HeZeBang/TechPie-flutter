import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_icons.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('form field validates on submit and honours initialValue', (
    WidgetTester tester,
  ) async {
    final GlobalKey<FormState> formKey = GlobalKey<FormState>();
    String? saved;
    await pumpComponent(
      tester,
      SizedBox(
        width: 320,
        child: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TpTextFormField(
                hintText: '用户名',
                validator: (String? value) =>
                    (value ?? '').isEmpty ? '必填' : null,
              ),
              const SizedBox(height: 8),
              TpTextFormField(
                initialValue: 'TechPie',
                onSaved: (String value) => saved = value,
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('TechPie'), findsOneWidget);
    expect(find.text('必填'), findsNothing);
    formKey.currentState!.validate();
    await tester.pumpAndSettle();
    expect(find.text('必填'), findsOneWidget);

    formKey.currentState!.save();
    expect(saved, 'TechPie');
  });

  testWidgets('password variant flips obscureText and forwards autofillHints', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const SizedBox(width: 320, child: TpTextField.password()),
    );

    TextField field() => tester.widget<TextField>(find.byType(TextField));
    expect(field().obscureText, isTrue);
    expect(field().autofillHints, contains(AutofillHints.password));

    await tester.tap(find.byIcon(TpIcons.eye));
    await tester.pumpAndSettle();
    expect(field().obscureText, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search variant forwards autofocus and clear fires onChanged', (
    WidgetTester tester,
  ) async {
    final List<String> queries = <String>[];
    await pumpComponent(
      tester,
      SizedBox(
        width: 320,
        child: TpTextField.search(
          autofocus: true,
          onChanged: queries.add,
        ),
      ),
    );

    final TextField field = tester.widget<TextField>(find.byType(TextField));
    expect(field.autofocus, isTrue);

    await tester.enterText(find.byType(TextField), '积分');
    await tester.pumpAndSettle();
    expect(queries.last, '积分');

    await tester.tap(find.byKey(TpTextField.clearButtonKey));
    await tester.pumpAndSettle();
    expect(queries.last, '');
  });

  testWidgets('area preset configures multiline and group stacks inputs', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TpTextField.area(hintText: '详细说明'),
            SizedBox(height: 12),
            TpTextFieldGroup(
              label: '登录凭据',
              items: <TpTextFieldGroupItem>[
                TpTextFieldGroupItem(hintText: '学号', prefixIcon: TpIcons.profile),
                TpTextFieldGroupItem(
                  hintText: '密码',
                  prefixIcon: TpIcons.lock,
                  obscureText: true,
                ),
              ],
            ),
          ],
        ),
      ),
    );

    final TextField area = tester.widget<TextField>(find.byType(TextField).first);
    expect(area.minLines, 4);
    expect(area.maxLines, 8);
    expect(find.text('登录凭据'), findsOneWidget);
    expect(find.byType(TpDivider), findsOneWidget);
  });

  testWidgets('date field opens the picker and reports the date', (
    WidgetTester tester,
  ) async {
    DateTime? picked;
    await pumpComponent(
      tester,
      SizedBox(
        width: 320,
        child: TpDatePickerField(
          label: 'Deadline',
          onChanged: (DateTime value) => picked = value,
        ),
      ),
      surface: const Size(500, 900),
    );

    await tester.tap(find.byType(TpDatePickerField));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);

    await tester.ensureVisible(find.text('OK'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(picked, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('date range field renders formatted range', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      SizedBox(
        width: 320,
        child: TpDateRangePickerField(
          label: '出行区间',
          value: DateTimeRange(
            start: DateTime(2026, 5, 1),
            end: DateTime(2026, 5, 5),
          ),
          onChanged: (_) {},
        ),
      ),
    );

    expect(find.text('2026-05-01 ~ 2026-05-05'), findsOneWidget);
  });

  testWidgets('time field opens the picker and reports the time', (
    WidgetTester tester,
  ) async {
    TimeOfDay? picked;
    await pumpComponent(
      tester,
      SizedBox(
        width: 320,
        child: TpTimePickerField(
          label: '提醒时间',
          onChanged: (TimeOfDay value) => picked = value,
        ),
      ),
      surface: const Size(500, 900),
    );

    await tester.tap(find.byType(TpTimePickerField));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('OK'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(picked, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wheel picker and month-year picker commit selected values', (
    WidgetTester tester,
  ) async {
    String? pickedTerm;
    TpYearMonth? pickedMonth;
    await pumpComponent(
      tester,
      SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TpWheelPickerField<String>(
              label: '学期',
              value: '2026 春季',
              items: const <String>['2025 秋季', '2026 春季', '2026 秋季'],
              labelBuilder: (String s) => s,
              onChanged: (String v) => pickedTerm = v,
            ),
            const SizedBox(height: 12),
            TpMonthYearPickerField(
              label: '账单月份',
              value: const TpYearMonth(2026, 9),
              onChanged: (TpYearMonth v) => pickedMonth = v,
            ),
          ],
        ),
      ),
      surface: const Size(420, 760),
    );

    await tester.tap(find.text('2026 春季'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(pickedTerm, '2026 春季');

    await tester.tap(find.text('2026-09'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(pickedMonth, const TpYearMonth(2026, 9));
  });
}
