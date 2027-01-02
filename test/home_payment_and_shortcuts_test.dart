import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/models/feature.dart';
import 'package:techpie/theme/theme.dart';
import 'package:techpie/widgets/app_card.dart';
import 'package:techpie/widgets/design_system/design_system.dart';

Widget _host(Widget child, {bool dark = false}) {
  final colors = dark ? TpColors.dark() : TpColors.light();
  return MaterialApp(
    theme: ThemeData(
      colorScheme: colors.toColorScheme(),
      extensions: <ThemeExtension<dynamic>>[colors],
    ),
    home: Scaffold(
      body: MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 640),
          textScaler: TextScaler.linear(2),
        ),
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(width: 288, child: child),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('both card styles identify the binding action at large text size', (tester) async {
    var taps = 0;
    for (final expanded in [false, true]) {
      await tester.pumpWidget(
        _host(
          TpCampusCardStrip(
            configured: false,
            balanceText: null,
            expandedCard: expanded,
            onOpenPayCode: () => taps++,
          ),
          dark: expanded,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('未绑定'), findsOneWidget);
      await tester.tap(find.text('绑定校园卡'));
      expect(tester.takeException(), isNull);
    }
    expect(taps, 2);
  });

  testWidgets('retains the available balance when a refresh fails', (tester) async {
    var paymentTaps = 0;
    var retries = 0;
    for (final expanded in [false, true]) {
      await tester.pumpWidget(
        _host(
          TpCampusCardStrip(
            configured: true,
            balanceText: '¥ 128.50',
            balanceStatus: '余额暂不可用',
            onRetryBalance: () => retries++,
            onToggleHideBalance: () {},
            expandedCard: expanded,
            onOpenPayCode: () => paymentTaps++,
          ),
          dark: expanded,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('¥ 128.50'), findsOneWidget);
      expect(find.text('余额暂不可用'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('home.campus-card-balance-retry')));
      await tester.tap(find.text('付款码'));
      expect(tester.takeException(), isNull);
    }
    expect(retries, 2);
    expect(paymentTaps, 2);
  });

  testWidgets('shortcuts preserve pinned order at large text size', (tester) async {
    final tapped = <String>[];
    final features = homeQuickFeatures(['holiday_travel', 'student_allowance', 'oa_gym']);
    await tester.pumpWidget(
      _host(AppCard(
        features: features,
        onFeatureTap: (feature) => tapped.add(feature.id),
      ),),
    );
    await tester.pumpAndSettle();
    final travel = find.text(features[0].description);
    final allowance = find.text(features[1].description);
    expect(tester.getTopLeft(travel).dy, lessThan(tester.getTopLeft(allowance).dy));
    await tester.tap(travel);
    await tester.tap(allowance);
    expect(tapped, ['holiday_travel', 'student_allowance']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'campus card loading state uses 1:1 skeleton without loading text and never jumps height on load',
    (tester) async {
      for (final expanded in [false, true]) {
        for (final scale in [1.0, 2.0]) {
          final colors = expanded ? TpColors.dark() : TpColors.light();
          Widget buildStrip({required bool loading, required String? balance}) {
            return MaterialApp(
              theme: ThemeData(
                colorScheme: colors.toColorScheme(),
                extensions: <ThemeExtension<dynamic>>[colors],
              ),
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(390, 844),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: 358,
                      child: TpCampusCardStrip(
                        configured: true,
                        loading: loading,
                        balanceText: balance,
                        onToggleHideBalance: () {},
                        expandedCard: expanded,
                        onOpenPayCode: () {},
                      ),
                    ),
                  ),
                ),
              ),
            );
          }

          // Initial loading without cached data: renders skeleton, zero
          // "加载中"/"获取中"/"余额查询中"/"余额待查询" placeholder strings.
          await tester.pumpWidget(buildStrip(loading: true, balance: null));
          await tester.pump(const Duration(milliseconds: 100));

          expect(
            find.byKey(const ValueKey('home.campus-card-balance-skeleton')),
            findsOneWidget,
          );
          expect(find.textContaining('加载中'), findsNothing);
          expect(find.textContaining('获取中'), findsNothing);
          expect(find.textContaining('查询中'), findsNothing);
          expect(find.text('余额待查询'), findsNothing);
          final loadingHeight = tester
              .getSize(find.byKey(const ValueKey('home.campus-card-strip')))
              .height;

          // Loaded state: smooth transition with identical outer height.
          await tester.pumpWidget(
            buildStrip(loading: false, balance: '¥ 128.50'),
          );
          await tester.pump(const Duration(milliseconds: 250));
          expect(find.textContaining('¥ 128.50'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('home.campus-card-balance-skeleton')),
            findsNothing,
          );
          final loadedHeight = tester
              .getSize(find.byKey(const ValueKey('home.campus-card-strip')))
              .height;
          expect(
            (loadingHeight - loadedHeight).abs(),
            lessThanOrEqualTo(1.0),
            reason: 'expanded=$expanded scale=$scale '
                'loading=$loadingHeight loaded=$loadedHeight',
          );

          // Background refresh while cached balance exists keeps data visible
          // instead of replacing with skeleton or text (DESIGN.md §4.2).
          await tester.pumpWidget(
            buildStrip(loading: true, balance: '¥ 128.50'),
          );
          await tester.pump();
          expect(find.textContaining('¥ 128.50'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('home.campus-card-balance-skeleton')),
            findsNothing,
          );
          expect(
            (tester
                        .getSize(
                          find.byKey(const ValueKey('home.campus-card-strip')),
                        )
                        .height -
                    loadedHeight)
                .abs(),
            lessThanOrEqualTo(1.0),
          );
          expect(tester.takeException(), isNull);
        }
      }
    },
  );
}
