import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:techpie/pages/contributors_page.dart';
import 'package:techpie/services/github_contributors_service.dart';
import 'package:techpie/theme/theme.dart';
import 'package:techpie/widgets/adaptive_feedback.dart';
import 'package:techpie/widgets/adaptive_page_navigation.dart';
import 'package:techpie/widgets/design_system/design_system.dart';

void main() {
  setUp(GitHubContributorsService.clearCache);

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
      return calls == 1
          ? initial.future
          : http.Response('[{"type":"User","login":"techpie-dev"}]', 200);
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
      'https://github.com/HeZeBang/TechPie-flutter/graphs/contributors',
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
