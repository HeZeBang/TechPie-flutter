import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_icons.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('avatar group shows overflow counter and handles empty list', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TpAvatarGroup(names: <String>[]),
          TpAvatarGroup(
            names: <String>['张三', '李四', '王五', '赵六', '孙七'],
            maxVisible: 4,
          ),
        ],
      ),
    );

    expect(find.text('+1'), findsOneWidget);
    expect(find.byType(TpAvatar), findsNWidgets(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('count badge clamps at 99+ and exposes semanticLabel', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const TpCountBadge(
        count: 150,
        semanticLabel: '未读消息',
        child: TpAvatar(name: '李四'),
      ),
    );

    expect(find.text('99+'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('未读消息')), findsOneWidget);
  });

  testWidgets('circular progress and indeterminate progress bar render', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const SizedBox(
        width: 240,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TpCircularProgress(label: '同步中…'),
            SizedBox(height: 12),
            TpProgressBar(progress: null),
          ],
        ),
      ),
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('同步中…'), findsOneWidget);
    expect(find.byType(TpProgressBar), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
  });

  testWidgets('glass surface, divider, banner and fab render and respond', (
    WidgetTester tester,
  ) async {
    var actionTaps = 0;
    var dismissed = 0;
    var fabTaps = 0;
    await pumpComponent(
      tester,
      SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const TpGlassSurface(
              padding: EdgeInsets.all(12),
              child: Text('液态玻璃'),
            ),
            const TpDivider(),
            TpBanner(
              title: '注意',
              message: '测试横幅',
              tone: TpBannerTone.warning,
              actionLabel: '处理',
              onAction: () => actionTaps++,
              onDismiss: () => dismissed++,
            ),
            const SizedBox(height: 8),
            TpFab(
              icon: TpIcons.add,
              label: '添加',
              variant: TpFabVariant.glass,
              onPressed: () => fabTaps++,
            ),
          ],
        ),
      ),
    );

    expect(find.byKey(TpGlassSurface.backdropKey), findsNWidgets(2));
    await tester.tap(find.text('处理'));
    await tester.tap(find.byIcon(TpIcons.close));
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();

    expect(actionTaps, 1);
    expect(dismissed, 1);
    expect(fabTaps, 1);
  });

  testWidgets('state card action fires', (WidgetTester tester) async {
    var taps = 0;
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: TpStateCard.empty(
          title: '还没有内容',
          message: '发布后会显示在这里',
          primaryActionLabel: '刷新',
          onPrimaryAction: () => taps++,
        ),
      ),
    );

    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('feature grid centers icon tile and label inside each column', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: TpFeatureGrid(
          items: <TpFeatureGridItem>[
            TpFeatureGridItem(
              id: 'card',
              label: '校园卡',
              icon: TpIcons.campusCard,
              onTap: () {},
            ),
            TpFeatureGridItem(
              id: 'qr',
              label: '二维码',
              icon: TpIcons.qrCode,
              onTap: () {},
            ),
          ],
        ),
      ),
    );

    final Rect firstTile = tester.getRect(find.byType(TpRipple).first);
    final Rect firstIcon = tester.getRect(find.byIcon(TpIcons.campusCard));
    final Rect firstLabel = tester.getRect(find.text('校园卡'));
    expect(firstIcon.center.dx, closeTo(firstTile.center.dx, 0.5));
    expect(firstLabel.center.dx, closeTo(firstTile.center.dx, 0.5));
  });

  testWidgets('avatar group reserves ring border so hover ripple never clips', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      TpAvatarGroup(
        names: const <String>['张三', '李四', '王五'],
        size: 36,
        onTap: () {},
      ),
    );

    final Rect groupRect = tester.getRect(find.byType(TpAvatarGroup));
    // 36 dp avatar + 2 dp ring on top & bottom = 40 dp total height.
    expect(groupRect.height, closeTo(40, 0.5));
    for (final Element el in find.byType(TpAvatar).evaluate()) {
      final Rect r = tester.getRect(find.byWidget(el.widget));
      expect(r.top, greaterThanOrEqualTo(groupRect.top));
      expect(r.bottom, lessThanOrEqualTo(groupRect.bottom));
      expect(r.left, greaterThanOrEqualTo(groupRect.left));
      expect(r.right, lessThanOrEqualTo(groupRect.right));
    }
  });

  testWidgets('single-line banner vertically centers icon, text and close button', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      SizedBox(
        width: 340,
        child: TpBanner(
          message: '已开启离线校园卡凭据保护。',
          tone: TpBannerTone.success,
          onDismiss: () {},
        ),
      ),
    );

    final double iconY = tester.getCenter(find.byIcon(TpIcons.checkCircle)).dy;
    final double textY = tester.getCenter(find.text('已开启离线校园卡凭据保护。')).dy;
    final double closeY = tester.getCenter(find.byIcon(TpIcons.close)).dy;
    expect((iconY - textY).abs(), lessThanOrEqualTo(1.5));
    expect((closeY - textY).abs(), lessThanOrEqualTo(1.5));
  });
}
