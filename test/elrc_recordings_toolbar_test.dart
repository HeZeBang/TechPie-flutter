import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/utils/platform.dart';
import 'package:techpie/widgets/elrc_recordings_toolbar.dart';

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      'recording actions fit and dispatch on narrow $platform',
      (tester) async {
        debugUsesIosLiquidGlass = false;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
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
        if (ios) expect(find.byIcon(CupertinoIcons.circle), findsNothing);
        await tester.tap(ios ? find.byIcon(CupertinoIcons.search) : find.byTooltip('检索学习资料'));
        for (final label in ['观看历史', '录播设置', '刷新']) {
          await tester.tap(ios ? find.byIcon(CupertinoIcons.ellipsis) : find.byTooltip('更多操作'));
          await tester.pumpAndSettle();
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
        }
        expect(calls, ['study', 'history', 'settings', 'refresh']);
        await tester.tap(ios ? find.byIcon(CupertinoIcons.back) : find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.text('home'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }
}
