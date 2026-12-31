import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('label pill renders its label', (WidgetTester tester) async {
    await pumpComponent(
      tester,
      const TpBadge(label: '进行中', tone: TpBadgeTone.success),
    );

    expect(find.text('进行中'), findsOneWidget);
  });

  testWidgets('count badge shows the count and clamps at maxCount', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const TpCountBadge(
        count: 12,
        child: TpAvatar(name: '李四'),
      ),
    );
    expect(find.byKey(TpCountBadge.badgeKey), findsOneWidget);
    expect(find.text('12'), findsOneWidget);

    await pumpComponent(
      tester,
      const TpCountBadge(
        count: 150,
        maxCount: 99,
        child: TpAvatar(name: '李四'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('99+'), findsOneWidget);
  });

  testWidgets('zero count hides the badge with an exit animation', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const TpCountBadge(
        count: 3,
        child: TpAvatar(name: '李四'),
      ),
    );
    expect(find.byKey(TpCountBadge.badgeKey), findsOneWidget);

    await pumpComponent(
      tester,
      const TpCountBadge(
        count: 0,
        child: TpAvatar(name: '李四'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(TpCountBadge.badgeKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dot badge renders inside its child stack', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const TpCountBadge(dot: true, child: TpAvatar(name: '王五')),
    );

    expect(find.byKey(TpCountBadge.badgeKey), findsOneWidget);
  });
}
