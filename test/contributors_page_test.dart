import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:techpie/components/tp_text_field.dart';
import 'package:techpie/pages/contributors_page.dart';
import 'package:techpie/services/github_contributors_service.dart';
import 'package:techpie/theme/theme.dart';
import 'package:techpie/widgets/adaptive_feedback.dart';
import 'package:techpie/widgets/adaptive_page_navigation.dart';
import 'package:techpie/widgets/design_system/design_system.dart';

void main() {
  setUp(GitHubContributorsService.clearCache);

  testWidgets('filters GitHub usernames without changing their rank order', (
    tester,
  ) async {
    var requests = 0;
    final client = MockClient((_) async {
      requests++;
      return _statistics({'techpie-alpha': 1, 'campus-editor': 2, 'TechPie-Dev': 3});
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ContributorsPage(
          service: GitHubContributorsService(client: client),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final search = find.byType(TextField);
    expect(search, findsOneWidget);
    expect(find.text('共 3 位贡献者'), findsOneWidget);
    final higherRank = find.text('TechPie-Dev');
    final lowerRank = find.text('techpie-alpha');
    expect(tester.getTopLeft(higherRank).dy, lessThan(tester.getTopLeft(lowerRank).dy));

    await tester.enterText(search, '  @TECHPIE  ');
    await tester.pumpAndSettle();
    expect(find.text('campus-editor'), findsNothing);
    expect(find.text('找到 2 位贡献者'), findsOneWidget);
    expect(tester.getTopLeft(higherRank).dy, lessThan(tester.getTopLeft(lowerRank).dy));

    await tester.enterText(search, 'missing-name');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的贡献者'), findsOneWidget);
    expect(find.text('在 GitHub 查看'), findsOneWidget);

    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(find.text('campus-editor'), findsOneWidget);
    expect(find.text('共 3 位贡献者'), findsOneWidget);
    expect(requests, 1);
  });

  testWidgets('search and contributor rows fit at large text sizes', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    const login = 'a-contributor-with-a-long-github-login';
    final client = MockClient((_) async => _statistics({login: 1}));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(2),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: ContributorsPage(
          service: GitHubContributorsService(client: client),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text(login).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(812, 375);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(TpTextField)).width, 680);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the GitHub link available and retries a failed load', (
    tester,
  ) async {
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    final openedUrls = <String>[];
    messenger.setMockMethodCallHandler(launcher, (call) async {
      openedUrls.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));

    final initial = Completer<http.Response>();
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return calls == 1 ? initial.future : _statistics({'techpie-dev': 1});
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ContributorsPage(
          service: GitHubContributorsService(client: client),
        ),
      ),
    );

    expect(find.byType(TpSkeletonList), findsOneWidget);
    expect(find.text('在 GitHub 查看'), findsOneWidget);

    initial.complete(http.Response('{}', 503));
    await tester.pumpAndSettle();
    expect(find.text('暂时无法加载贡献者'), findsOneWidget);
    expect(find.text('在 GitHub 查看'), findsOneWidget);
    await tester.tap(find.text('在 GitHub 查看'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('techpie-dev'), findsOneWidget);
    expect(find.byIcon(TpIcons.profile), findsOneWidget);
    expect(find.text('暂时无法加载贡献者'), findsNothing);

    await tester.tap(find.text('techpie-dev'));
    await tester.pumpAndSettle();
    expect(openedUrls, [
      'https://github.com/HeZeBang/TechPie-flutter/graphs/contributors?all=1',
      'https://github.com/techpie-dev',
    ]);
  });

  testWidgets(
    'shows an iOS back button that pops, plus empty state and launch failure feedback',
    (tester) async {
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(launcher, (_) async => false);
      addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));

      final emptyClient = MockClient((_) async => http.Response('[]', 200));
      await tester.pumpWidget(
        MaterialApp(
          home: AdaptiveFeedbackHost(
            child: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => pushAdaptivePage<void>(
                      context,
                      builder: (_) => ContributorsPage(
                        service: GitHubContributorsService(client: emptyClient),
                      ),
                    ),
                    child: const Text('打开贡献者'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开贡献者'));
      await tester.pumpAndSettle();

      expect(find.text('暂无贡献者'), findsOneWidget);
      await tester.tap(find.text('在 GitHub 查看'));
      await tester.pumpAndSettle();
      expect(find.text('无法打开 GitHub 链接'), findsOneWidget);
      adaptiveFeedbackHostKey.currentState?.dismiss();
      await tester.pumpAndSettle();

      await tester.tap(find.bySemanticsLabel('返回我的'));
      await tester.pumpAndSettle();
      expect(find.text('打开贡献者'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}

http.Response _statistics(Map<String, int> totals) => http.Response(
      jsonEncode([
        for (final entry in totals.entries)
          {
            'total': entry.value,
            'author': {'type': 'User', 'login': entry.key},
          },
      ]),
      200,
    );
