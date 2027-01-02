import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_icons.dart';
import 'package:techpie/theme/tp_tokens.dart';
import 'package:techpie/utils/platform.dart';
import 'package:techpie/widgets/elrc_recordings_toolbar.dart';

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final width in [320.0, 900.0]) {
      testWidgets(
        'recordings show favorites to the left of history and more on $platform ($width)',
        (tester) async {
          debugUsesIosLiquidGlass = false;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 640);
          final calls = <String>[];
          await tester.pumpWidget(
            MaterialApp(
              home: const Scaffold(body: Text('home')),
              initialRoute: '/recordings',
              routes: {
                '/recordings': (context) => Scaffold(
                      appBar: elrcRecordingsToolbar(
                        context,
                        title: '课程录播',
                        ready: true,
                        busy: false,
                        onFavorites: () => calls.add('favorites'),
                        onStudy: () => calls.add('study'),
                        onHistory: () => calls.add('history'),
                        onSettings: () => calls.add('settings'),
                        onRefresh: () => calls.add('refresh'),
                      ),
                    ),
              },
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('课程录播'), findsOneWidget);
          for (final scroll in tester.stateList<ScrollableState>(find.byType(Scrollable))) {
            expect(scroll.position.maxScrollExtent, 0);
          }
          final ios = platform == TargetPlatform.iOS;
          final star = ios ? find.byIcon(CupertinoIcons.star) : find.byTooltip('收藏课次');
          final history = ios ? find.byIcon(CupertinoIcons.clock) : find.byTooltip('观看历史');
          final more = ios ? find.byIcon(CupertinoIcons.ellipsis) : find.byTooltip('更多操作');
          expect(tester.getCenter(star).dx, lessThan(tester.getCenter(history).dx));
          expect(tester.getCenter(history).dx, lessThan(tester.getCenter(more).dx));
          if (ios) {
            expect(find.byIcon(CupertinoIcons.circle), findsNothing);
            expect(find.byIcon(CupertinoIcons.search), findsNothing);
            expect(find.byIcon(CupertinoIcons.clock), findsOneWidget);
          } else {
            expect(find.byTooltip('检索学习资料'), findsNothing);
            expect(find.byTooltip('录播设置'), findsNothing);
            expect(find.byTooltip('刷新'), findsNothing);
            expect(find.byTooltip('观看历史'), findsOneWidget);
          }
          await tester.tap(star);
          await tester.tap(history);
          for (final label in ['检索学习资料', '录播设置', '刷新']) {
            await tester.tap(ios ? find.byIcon(CupertinoIcons.ellipsis) : find.byTooltip('更多操作'));
            await tester.pumpAndSettle();
            await tester.tap(find.text(label));
            await tester.pumpAndSettle();
          }
          expect(calls, ['favorites', 'history', 'study', 'settings', 'refresh']);
          await tester
              .tap(ios ? find.byIcon(CupertinoIcons.back) : find.byIcon(TpIcons.chevronLeft));
          await tester.pumpAndSettle();
          expect(find.text('home'), findsOneWidget);
        },
        variant: TargetPlatformVariant.only(platform),
      );
    }

    testWidgets(
      'recordings toolbar shows floating search action on $platform when scrolled past inline',
      (tester) async {
        debugUsesIosLiquidGlass = false;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(420, 640);
        final search = TpFloatingSearchController();
        addTearDown(search.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: ListenableBuilder(
              listenable: search,
              builder: (context, _) => Scaffold(
                appBar: elrcRecordingsToolbar(
                  context,
                  title: '课程录播',
                  ready: true,
                  busy: false,
                  search: search,
                  onFavorites: () {},
                  onStudy: () {},
                  onHistory: () {},
                  onSettings: () {},
                  onRefresh: () {},
                ),
                body: TpFloatingSearchHost(
                  controller: search,
                  child: ListView.builder(
                    padding: const EdgeInsets.only(
                      top: TpTokens.space3 + TpFloatingSearchHost.floatingClearance,
                    ),
                    itemCount: 30,
                    itemBuilder: (_, index) =>
                        SizedBox(height: 56, child: Text('Item $index')),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final ios = platform == TargetPlatform.iOS;
        if (!ios) {
          expect(find.byKey(TpFloatingSearchAction.buttonKey), findsNothing);
        }

        await tester.drag(find.byType(ListView), const Offset(0, -300));
        await tester.pumpAndSettle();
        expect(search.showAppBarAction, isTrue);

        final searchTrigger = ios
            ? find.byIcon(CupertinoIcons.search)
            : find.byKey(TpFloatingSearchAction.buttonKey);
        expect(searchTrigger, findsOneWidget);
        await tester.tap(searchTrigger);
        await tester.pumpAndSettle();
        expect(search.isFloatingOpen, isTrue);
        expect(find.byKey(TpFloatingSearchHost.overlayKey), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }
}
