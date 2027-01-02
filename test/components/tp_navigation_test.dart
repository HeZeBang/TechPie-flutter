import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_icons.dart';

import 'support/pump_component.dart';

void main() {
  testWidgets('bottom bar renders Liquid Glass capsule and reports selection', (
    WidgetTester tester,
  ) async {
    int? selected;
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: TpBottomNavBar(
          selectedIndex: 0,
          onSelected: (int index) => selected = index,
          destinations: const <TpNavDestination>[
            TpNavDestination(icon: TpIcons.home, label: '首页'),
            TpNavDestination(icon: TpIcons.schedule, label: '日程', badgeCount: 2),
          ],
        ),
      ),
    );

    expect(find.byType(TpGlassSurface), findsOneWidget);
    expect(find.byKey(TpGlassSurface.backdropKey), findsOneWidget);

    await tester.tap(find.text('日程'));
    await tester.pumpAndSettle();
    expect(selected, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('app bar renders frosted glass and back action fires', (
    WidgetTester tester,
  ) async {
    var backs = 0;
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: TpAppBar(
          title: '设置',
          showBack: true,
          onBack: () => backs++,
        ),
      ),
    );

    expect(find.byType(BackdropFilter), findsWidgets);
    await tester.tap(find.byIcon(TpIcons.chevronLeft));
    await tester.pumpAndSettle();
    expect(backs, 1);
  });

  testWidgets('flat TpAppBar disables frosted backdrop and shadow', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      const SizedBox(
        width: 360,
        child: TpAppBar(
          title: '课表',
          flat: true,
          scrolledUnder: true,
          scrollProgress: 1.0,
        ),
      ),
    );

    expect(find.byType(TpFrostedBarSurface), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets(
    'frosted app bar renders frameless circular icon buttons with 8dp action spacing',
    (WidgetTester tester) async {
      final searchKey = GlobalKey();
      final moreKey = GlobalKey();
      await pumpComponent(
        tester,
        SizedBox(
          width: 380,
          child: TpAppBar(
            title: '设置',
            showBack: true,
            scrolledUnder: false,
            actions: <Widget>[
              TpIconButton(
                key: searchKey,
                icon: TpIcons.search,
                onPressed: () {},
              ),
              TpIconButton(
                key: moreKey,
                icon: TpIcons.more,
                onPressed: () {},
              ),
            ],
          ),
        ),
      );

      // Telegram Settings style: frameless circular buttons (no glass border ring)
      // spaced symmetrically by 8dp.
      expect(find.byType(TpIconButton), findsNWidgets(3));
      expect(find.byType(TpGlassSurface), findsNothing);
      final searchRect = tester.getRect(find.byKey(searchKey));
      final moreRect = tester.getRect(find.byKey(moreKey));
      expect(moreRect.left - searchRect.right, closeTo(8.0, 0.5));
    },
  );

  testWidgets('tabs switch the page', (WidgetTester tester) async {
    await pumpComponent(
      tester,
      const SizedBox(
        width: 360,
        child: TpTabs(
          pageHeight: 120,
          tabs: <TpTabItem>[
            TpTabItem(label: '概览'),
            TpTabItem(label: '详情'),
          ],
          children: <Widget>[
            Center(child: Text('概览页')),
            Center(child: Text('详情页')),
          ],
        ),
      ),
    );

    await tester.tap(find.text('详情'));
    await tester.pumpAndSettle();
    expect(find.text('详情页'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('nav scaffold composes bar, body and floating glass bottom bar', (
    WidgetTester tester,
  ) async {
    int? selected;
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        height: 320,
        child: TpNavScaffold(
          title: '日程',
          subtitle: '本周',
          body: const Center(child: Text('页面内容')),
          destinations: const <TpNavDestination>[
            TpNavDestination(icon: TpIcons.home, label: '首页'),
            TpNavDestination(icon: TpIcons.schedule, label: '日程'),
          ],
          selectedIndex: 0,
          onDestinationSelected: (int index) => selected = index,
        ),
      ),
    );

    expect(find.text('日程'), findsWidgets);
    expect(find.text('页面内容'), findsOneWidget);
    await tester.tap(find.byIcon(TpIcons.schedule));
    await tester.pumpAndSettle();
    expect(selected, 1);
  });

  testWidgets(
    'TpNavScaffold.scrollable auto-pads below frosted bar, collapses large title and activates scroll-under glass',
    (WidgetTester tester) async {
      late TpChromeInsets capturedInsets;
      await pumpComponent(
        tester,
        SizedBox(
          width: 380,
          height: 460,
          child: TpNavScaffold.scrollable(
            title: '超长课程页面标题示例',
            subtitle: '自动留白与滚动磨砂联动',
            destinations: const <TpNavDestination>[
              TpNavDestination(icon: TpIcons.home, label: '首页'),
              TpNavDestination(icon: TpIcons.schedule, label: '日程'),
            ],
            selectedIndex: 0,
            onDestinationSelected: (_) {},
            scrollChildren: <Widget>[
              Builder(
                builder: (BuildContext context) {
                  capturedInsets = TpChromeInsets.of(context);
                  return const TpCell(title: '首项内容');
                },
              ),
              for (var i = 1; i <= 14; i++) TpCell(title: '长列表条目 $i'),
            ],
          ),
        ),
      );

      // 1. Automatic chrome insets cover both top frosted bar and floating bottom bar.
      expect(capturedInsets.top, greaterThanOrEqualTo(TpAppBar.toolbarHeight));
      expect(
        capturedInsets.bottom,
        greaterThanOrEqualTo(TpBottomNavBar.barHeight + TpBottomNavBar.margin * 2),
      );

      // 2. Large title header sits cleanly below the top bar (zero overlap!).
      final Rect barRect = tester.getRect(find.byType(TpAppBar));
      final Rect largeHeaderRect = tester.getRect(
        find.byKey(TpNavScaffold.largeTitleKey),
      );
      expect(largeHeaderRect.top, greaterThanOrEqualTo(barRect.bottom));

      // 3. At scroll offset 0, bar is not yet in scrolled-under glass chrome.
      expect(find.byKey(TpAppBar.scrolledDividerKey), findsNothing);

      // 4. Scrolling down activates scroll-under frosted glass chrome & fades compact title in.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(find.byKey(TpAppBar.scrolledDividerKey), findsOneWidget);
    },
  );

  testWidgets('TpCell.toggle and TpCell.checkbox flip from anywhere on row', (
    WidgetTester tester,
  ) async {
    bool? toggleVal;
    bool? checkVal;
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TpCell.toggle(
              title: '夜间模式',
              value: false,
              onChanged: (bool next) => toggleVal = next,
            ),
            TpCell.checkbox(
              title: '自动同步',
              value: false,
              onChanged: (bool next) => checkVal = next,
            ),
          ],
        ),
      ),
    );

    await tester.tap(find.text('夜间模式'));
    await tester.pumpAndSettle();
    expect(toggleVal, isTrue);

    await tester.tap(find.text('自动同步'));
    await tester.pumpAndSettle();
    expect(checkVal, isTrue);
  });

  testWidgets('TpCell.copyable copies value and reports via toast', (
    WidgetTester tester,
  ) async {
    String? clipboardText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (
          MethodCall call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            clipboardText =
                (call.arguments as Map<Object?, Object?>?)?['text'] as String?;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    var copied = 0;
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: TpCell.copyable(
          title: '学号',
          value: '2026533001',
          onCopied: () => copied++,
        ),
      ),
    );

    await tester.tap(find.text('学号'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(clipboardText, '2026533001');
    expect(copied, 1);
    expect(find.text('已复制学号'), findsOneWidget);
    TpToast.dismiss();
    await tester.pump();
  });

  testWidgets('TpSidebar switches items and animates collapsed rail cleanly', (
    WidgetTester tester,
  ) async {
    String selected = 'home';
    bool collapsed = false;
    await pumpComponent(
      tester,
      StatefulBuilder(
        builder: (BuildContext context, StateSetter setState) => SizedBox(
          width: 360,
          height: 420,
          child: Row(
            children: <Widget>[
              TpSidebar(
                collapsed: collapsed,
                onCollapsedChanged: (bool v) => setState(() => collapsed = v),
                selectedId: selected,
                onSelected: (String id) => setState(() => selected = id),
                logo: const TpBrandMark(size: 24),
                header: const TpBrandWordmark(fontSize: 15),
                account: TpSidebarAccount(
                  name: '张同学',
                  subtitle: '已绑定校园账号',
                  selected: selected == 'profile',
                  onTap: () => setState(() => selected = 'profile'),
                ),
                items: const <TpSidebarItem>[
                  TpSidebarItem(
                    id: 'home',
                    label: '首页',
                    icon: TpIcons.home,
                    section: '导航',
                  ),
                  TpSidebarItem(
                    id: 'schedule',
                    label: '日程',
                    icon: TpIcons.schedule,
                    badgeCount: 3,
                    section: '导航',
                  ),
                ],
              ),
              const Expanded(child: SizedBox()),
            ],
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byType(TpSidebar)).width, closeTo(220, 0.5));
    expect(find.text('导航'), findsOneWidget);
    expect(find.byType(TpAvatar), findsOneWidget);
    final double expandedLogoX = tester.getCenter(find.byType(TpBrandMark)).dx;

    await tester.tap(find.text('日程'));
    await tester.pumpAndSettle();
    expect(selected, 'schedule');

    await tester.tap(find.byKey(TpSidebar.accountKey));
    await tester.pumpAndSettle();
    expect(selected, 'profile');

    // Trigger collapse and verify continuous mid-animation width.
    await tester.tap(find.byKey(TpSidebar.toggleKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final double midWidth = tester.getSize(find.byType(TpSidebar)).width;
    expect(midWidth, greaterThan(68));
    expect(midWidth, lessThan(220));

    await tester.pumpAndSettle();
    expect(collapsed, isTrue);
    expect(tester.getSize(find.byType(TpSidebar)).width, closeTo(68, 0.5));

    // Brand logo & bottom account avatar remain visible on the exact same vertical rail axis.
    expect(find.byType(TpBrandMark), findsOneWidget);
    expect(
      tester.getCenter(find.byType(TpBrandMark)).dx,
      closeTo(expandedLogoX, 0.5),
    );
    expect(
      tester.getCenter(find.byType(TpAvatar)).dx,
      closeTo(expandedLogoX, 0.5),
    );

    // Collapsed account tile & expand button match nav item width and horizontal alignment.
    final Rect homeRect = tester.getRect(find.byKey(TpSidebar.itemKey('home')));
    final Rect accountRect = tester.getRect(find.byKey(TpSidebar.accountKey));
    final Rect toggleRect = tester.getRect(find.byKey(TpSidebar.toggleKey));
    expect(accountRect.width, closeTo(homeRect.width, 0.5));
    expect(accountRect.center.dx, closeTo(homeRect.center.dx, 0.5));
    expect(toggleRect.width, closeTo(homeRect.width, 0.5));
    expect(toggleRect.center.dx, closeTo(homeRect.center.dx, 0.5));
  });

  testWidgets('dismissible supports start swipe spring-back and end dismiss', (
    WidgetTester tester,
  ) async {
    var started = 0;
    var dismissed = false;
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: TpDismissible(
          itemKey: 'row',
          startAction: const TpSwipeAction(
            icon: TpIcons.check,
            label: '完成',
          ),
          onStartSwipe: () => started++,
          onDismissed: () => dismissed = true,
          child: const TpCell(title: '滑动操作'),
        ),
      ),
    );

    await tester.drag(find.text('滑动操作'), const Offset(200, 0));
    await tester.pumpAndSettle();
    expect(started, 1);
    expect(dismissed, isFalse);

    await tester.drag(find.text('滑动操作'), const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(dismissed, isTrue);
  });

  testWidgets('dismissible transitions from light to deep reveal color across threshold', (
    WidgetTester tester,
  ) async {
    await pumpComponent(
      tester,
      SizedBox(
        width: 360,
        child: TpDismissible(
          itemKey: 'two-stage',
          onDismissed: () {},
          child: const TpCell(title: '两段变色测试'),
        ),
      ),
    );

    Color revealBg() {
      final AnimatedContainer container = tester.widget<AnimatedContainer>(
        find.byKey(TpDismissible.revealBackgroundKey),
      );
      return (container.decoration! as BoxDecoration).color!;
    }

    final TestGesture drag = await tester.startGesture(
      tester.getCenter(find.text('两段变色测试')),
    );
    // Stage 1: small drag below 0.32 threshold -> soft translucent tint.
    await drag.moveBy(const Offset(-50, 0));
    await tester.pump();
    final Color softColor = revealBg();
    expect(softColor.a, lessThan(0.5));

    // Stage 2: drag past threshold -> solid deep active color.
    await drag.moveBy(const Offset(-110, 0));
    await tester.pump();
    final Color activeColor = revealBg();
    expect(activeColor.a, closeTo(1.0, 0.01));

    await drag.cancel();
    await tester.pumpAndSettle();
  });

  testWidgets('refresh button triggers callback and blocks while refreshing', (
    WidgetTester tester,
  ) async {
    var refreshes = 0;
    await pumpComponent(
      tester,
      TpRefreshButton(onRefresh: () => refreshes++),
    );

    await tester.tap(find.byType(TpRefreshButton));
    await tester.pumpAndSettle();
    expect(refreshes, 1);

    await pumpComponent(
      tester,
      TpRefreshButton(refreshing: true, onRefresh: () => refreshes++),
    );
    await tester.tap(find.byType(TpRefreshButton));
    await tester.pump(const Duration(milliseconds: 100));
    expect(refreshes, 1);
  });

  testWidgets('expansion tile toggles its body', (WidgetTester tester) async {
    await pumpComponent(
      tester,
      const SizedBox(
        width: 360,
        child: TpExpansionTile(
          title: '高级设置',
          children: <Widget>[TpCell(title: '缓存', value: '12 MB')],
        ),
      ),
    );

    expect(find.text('缓存'), findsNothing);
    await tester.tap(find.text('高级设置'));
    await tester.pumpAndSettle();
    expect(find.text('缓存'), findsOneWidget);
  });
}
