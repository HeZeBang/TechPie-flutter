import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('renders CJK initials and fires tap', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    await pumpComponent(
      tester,
      TpAvatar(name: '张三', onTap: () => taps++),
    );

    expect(find.text('三'), findsOneWidget);
    await tester.tap(find.byType(TpAvatar));
    await tester.pumpAndSettle();

    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('latin names keep two initials', (WidgetTester tester) async {
    await pumpComponent(tester, const TpAvatar(name: 'Ada Lovelace'));

    expect(find.text('AL'), findsOneWidget);
  });

  testWidgets('online dot enters and leaves with an animation', (
    WidgetTester tester,
  ) async {
    await pumpComponent(tester, const TpAvatar(name: '李四', online: true));
    expect(find.byKey(TpAvatar.onlineDotKey), findsOneWidget);

    await pumpComponent(tester, const TpAvatar(name: '李四', online: false));
    await tester.pumpAndSettle();

    expect(find.byKey(TpAvatar.onlineDotKey), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
