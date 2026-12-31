import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';

import 'support/pump_component.dart';

Future<void> _pumpHost(
  WidgetTester tester, {
  required List<TpDialogAction> actions,
  bool barrierDismissible = true,
}) async {
  await pumpComponent(
    tester,
    Builder(
      builder: (BuildContext context) => TpButton(
        label: '打开',
        onPressed: () => unawaited(
          TpDialog.show<void>(
            context: context,
            title: '删除会话',
            message: '删除后聊天记录将从本设备移除，且无法恢复。',
            actions: actions,
            barrierDismissible: barrierDismissible,
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('dialog shows its title, message and actions', (
    WidgetTester tester,
  ) async {
    await _pumpHost(
      tester,
      actions: <TpDialogAction>[
        const TpDialogAction(label: '取消'),
        TpDialogAction(label: '删除', destructive: true, onPressed: () {}),
      ],
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.byType(TpDialog), findsOneWidget);
    expect(find.text('删除会话'), findsOneWidget);
    expect(find.text('删除后聊天记录将从本设备移除，且无法恢复。'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('action dismisses first, then reports', (
    WidgetTester tester,
  ) async {
    var confirmed = 0;
    await _pumpHost(
      tester,
      actions: <TpDialogAction>[
        const TpDialogAction(label: '取消'),
        TpDialogAction(
          label: '删除',
          destructive: true,
          onPressed: () => confirmed++,
        ),
      ],
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(confirmed, 1);
    expect(find.byType(TpDialog), findsNothing);
  });

  testWidgets('barrier tap dismisses a dismissible dialog', (
    WidgetTester tester,
  ) async {
    await _pumpHost(
      tester,
      actions: <TpDialogAction>[const TpDialogAction(label: '取消')],
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.byType(TpDialog), findsOneWidget);

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();

    expect(find.byType(TpDialog), findsNothing);
  });

  testWidgets('non-dismissible dialog survives a barrier tap', (
    WidgetTester tester,
  ) async {
    await _pumpHost(
      tester,
      barrierDismissible: false,
      actions: <TpDialogAction>[const TpDialogAction(label: '取消')],
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();

    expect(find.byType(TpDialog), findsOneWidget);
  });
}
