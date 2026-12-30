import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_colors.dart';
import 'package:techpie/theme/tp_icons.dart';
import 'package:techpie/utils/platform.dart';
import 'package:techpie/widgets/adaptive_navigation_scaffold.dart';
import 'package:techpie/widgets/blurred_app_bar.dart';
import 'package:techpie/widgets/campus_prerequisite_view.dart';
import 'package:techpie/widgets/ios/ios_native_navigation_bar.dart';
import 'package:techpie/widgets/page_refresh.dart';

void main() {
  // These cover the iOS 26 chrome; the pre-26 fallback has its own tests.
  setUp(() => debugUsesIosLiquidGlass = true);
  tearDown(() => debugUsesIosLiquidGlass = false);
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  void portrait(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  double headerHeight(WidgetTester tester) => tester
      .renderObject<RenderSliver>(find.byType(CupertinoSliverNavigationBar))
      .geometry!
      .paintExtent;

  testWidgets('selection mode preserves the list position and native actions', (tester) async {
    portrait(tester);
    late StateSetter rebuild;
    var selection = false;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return AdaptiveNavigationScaffold(
              appBar: IosNativeNavigationBar(
                title: selection ? '已选择 1 个' : 'Deadlines',
                largeTitleMode: !selection,
                leadingItems: selection
                    ? const [IosNativeNavigationBarItem(id: 'cancel', title: '取消')]
                    : const [],
                onItemPressed: (_) => rebuild(() => selection = false),
              ),
              body: ListView.builder(
                key: const ValueKey('assignments'),
                itemExtent: 60,
                itemCount: 80,
                itemBuilder: (_, index) => Text('Assignment $index'),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)),
    );
    final offset = scrollable.position.pixels;
    final collapsed = headerHeight(tester);
    rebuild(() => selection = true);
    await tester.pumpAndSettle();
    expect(find.text('已选择 1 个'), findsOneWidget);
    expect(scrollable.position.pixels, closeTo(offset, 0.1));
    tester.widget<CNButton>(find.byType(CNButton)).onPressed!();
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoSliverNavigationBar), findsOneWidget);
    expect(scrollable.position.pixels, closeTo(offset, 0.1));
    expect(headerHeight(tester), closeTo(collapsed, 0.1));
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('timetable swipes, title collapse and pull-to-refresh coexist', (tester) async {
    portrait(tester);
    var refreshes = 0;
    var page = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AdaptiveNavigationScaffold(
          appBar: const IosNativeNavigationBar(title: 'Schedule', largeTitleMode: true),
          body: RefreshIndicator(
            notificationPredicate: (notification) =>
                notification.metrics.axis == Axis.vertical && notification.depth <= 1,
            onRefresh: () async => refreshes++,
            child: PageView.builder(
              itemCount: 2,
              onPageChanged: (value) => page = value,
              itemBuilder: (_, week) => SingleChildScrollView(
                key: ValueKey(week),
                physics: const AlwaysScrollableScrollPhysics(),
                child: const SizedBox(height: 1600, child: Text('Timetable')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    final expanded = headerHeight(tester);
    await tester.drag(find.byType(PageView), const Offset(-800, 0));
    await tester.pumpAndSettle();
    expect(page, 1);
    expect(headerHeight(tester), closeTo(expanded, 0.1));
    await tester.drag(find.byType(PageView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(headerHeight(tester), lessThan(expanded));
    expect(find.text('Schedule').hitTestable(), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(0, 800));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PageView), const Offset(0, 350));
    await tester.pumpAndSettle();
    expect(refreshes, greaterThan(0));
    expect(headerHeight(tester), closeTo(expanded, 0.1));
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    'Android extended bar injects TpChromeInsets (including appBar.bottom) and keeps content & refresh clear of bar',
    (tester) async {
      portrait(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      debugUsesIosLiquidGlass = false;
      try {
        const statusBar = 44.0;
        const bottomBarHeight = 40.0;
        final contentKey = GlobalKey();
        final barKey = GlobalKey();

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 844),
                padding: EdgeInsets.only(top: statusBar),
                viewPadding: EdgeInsets.only(top: statusBar),
              ),
              child: AdaptiveNavigationScaffold(
                extendBodyBehindAppBar: true,
                appBar: BlurredAppBar(
                  key: barKey,
                  title: const Text('测试页面'),
                  bottom: const PreferredSize(
                    preferredSize: Size.fromHeight(bottomBarHeight),
                    child: SizedBox(height: bottomBarHeight),
                  ),
                ),
                body: PageRefreshIndicator(
                  onRefresh: () async {},
                  child: ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      TpChromeSafeBody(
                        child: Container(
                          key: contentKey,
                          height: 80,
                          color: Colors.red,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final barRect = tester.getRect(find.byKey(barKey));
        final contentRect = tester.getRect(find.byKey(contentKey));
        expect(barRect.bottom, closeTo(statusBar + kToolbarHeight + bottomBarHeight, 0.5));
        expect(contentRect.top, greaterThanOrEqualTo(barRect.bottom));

        final refresh = tester.widget<RefreshIndicator>(find.byType(RefreshIndicator));
        expect(refresh.edgeOffset, closeTo(statusBar + kToolbarHeight + bottomBarHeight, 0.5));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'insetBodyTop positions static/column body below bar and resets nested refresh edgeOffset to zero',
    (tester) async {
      portrait(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      debugUsesIosLiquidGlass = false;
      try {
        const statusBar = 44.0;
        final barKey = GlobalKey();
        final topChildKey = GlobalKey();

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 844),
                padding: EdgeInsets.only(top: statusBar),
                viewPadding: EdgeInsets.only(top: statusBar),
              ),
              child: AdaptiveNavigationScaffold(
                extendBodyBehindAppBar: true,
                insetBodyTop: true,
                appBar: BlurredAppBar(
                  key: barKey,
                  title: const Text('固定头页面'),
                ),
                body: Column(
                  children: [
                    SizedBox(key: topChildKey, height: 40),
                    Expanded(
                      child: PageRefreshIndicator(
                        onRefresh: () async {},
                        child: ListView(children: const [SizedBox(height: 200)]),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final barRect = tester.getRect(find.byKey(barKey));
        final topChildRect = tester.getRect(find.byKey(topChildKey));
        expect(topChildRect.top, greaterThanOrEqualTo(barRect.bottom));

        // Nested refresh indicator inside insetBodyTop must NOT double-offset.
        final refresh = tester.widget<RefreshIndicator>(find.byType(RefreshIndicator));
        expect(refresh.edgeOffset, 0.0);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'CampusPrerequisiteView automatically clears frosted top bar inside AdaptiveNavigationScaffold',
    (tester) async {
      portrait(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      debugUsesIosLiquidGlass = false;
      try {
        const statusBar = 44.0;
        final barKey = GlobalKey();

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 420),
                padding: EdgeInsets.only(top: statusBar),
                viewPadding: EdgeInsets.only(top: statusBar),
              ),
              child: AdaptiveNavigationScaffold(
                extendBodyBehindAppBar: true,
                appBar: BlurredAppBar(
                  key: barKey,
                  title: const Text('未绑定页'),
                ),
                body: const CampusPrerequisiteView(
                  icon: TpIcons.document,
                  title: '成绩单与证明',
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final barRect = tester.getRect(find.byKey(barKey));
        final cardRect = tester.getRect(find.byType(TpStateCard));
        expect(cardRect.top, greaterThanOrEqualTo(barRect.bottom));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'BlurredAppBar spaces adjacent action buttons by 8dp on mobile even when PageRefreshButton sits between them',
    (tester) async {
      portrait(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      debugUsesIosLiquidGlass = false;
      try {
        final searchKey = GlobalKey();
        final refreshKey = GlobalKey();

        await tester.pumpWidget(
          MaterialApp(
            home: AdaptiveNavigationScaffold(
              extendBodyBehindAppBar: true,
              appBar: BlurredAppBar(
                title: const Text('成绩与 GPA'),
                actions: [
                  TpIconButton(
                    key: searchKey,
                    icon: TpIcons.search,
                    tooltip: '搜索课程',
                    onPressed: () {},
                  ),
                  PageRefreshButton(onRefresh: () async {}),
                  TpIconButton(
                    key: refreshKey,
                    icon: TpIcons.refresh,
                    tooltip: '刷新',
                    onPressed: () {},
                  ),
                ],
              ),
              body: const SizedBox.expand(),
            ),
          ),
        );
        await tester.pump();

        final searchRect = tester.getRect(find.byKey(searchKey));
        final refreshRect = tester.getRect(find.byKey(refreshKey));
        expect(refreshRect.left - searchRect.right, closeTo(8.0, 0.5));
        expect(390.0 - refreshRect.right, closeTo(12.0, 0.5));
        // Telegram Settings style: top-bar icon buttons have no glass outer frame.
        expect(find.byType(TpGlassSurface), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'BlurredAppBar progressively ramps unified TpFrostedBarSurface blur, fill, and Light-mode shadow as page scrolls',
    (tester) async {
      portrait(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      debugUsesIosLiquidGlass = false;
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(useMaterial3: true),
            home: AdaptiveNavigationScaffold(
              extendBodyBehindAppBar: true,
              appBar: const BlurredAppBar(title: Text('成绩与 GPA')),
              body: ListView.builder(
                itemCount: 40,
                itemExtent: 56,
                itemBuilder: (_, i) => Text('Row $i'),
              ),
            ),
          ),
        );
        await tester.pump();

        // At scroll offset 0: transparent resting state (no blur or shadow),
        // tinted with elevated `colors.surface` (matching Home's TpAppBar),
        // never `colors.canvas`.
        final frosted = tester.widget<TpFrostedBarSurface>(
          find.byType(TpFrostedBarSurface),
        );
        expect(frosted.tintColor, TpColors.light().surface);
        expect(find.byType(BackdropFilter), findsNothing);

        // Scroll down past ramp distance: progressive blur + Light shadow appear.
        await tester.drag(find.byType(ListView), const Offset(0, -120));
        await tester.pumpAndSettle();
        expect(find.byType(BackdropFilter), findsOneWidget);
        final shadowBox = tester.widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(TpFrostedBarSurface),
            matching: find.byType(DecoratedBox),
          ),
        ).firstWhere(
          (b) => b.decoration is BoxDecoration &&
              ((b.decoration as BoxDecoration).boxShadow?.isNotEmpty ?? false),
        );
        expect((shadowBox.decoration as BoxDecoration).boxShadow, isNotEmpty);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
