import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:techpie/services/github_contributors_service.dart';

void main() {
  setUp(GitHubContributorsService.clearCache);

  test('ranks contributors like the GitHub all-time graph', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'api.github.com');
      expect(
        request.url.path,
        '/repos/HeZeBang/TechPie-flutter/stats/contributors',
      );
      expect(request.headers['Accept'], 'application/vnd.github+json');
      expect(request.headers['X-GitHub-Api-Version'], '2022-11-28');
      expect(request.headers['User-Agent'], 'TechPie-flutter');
      return http.Response(
        jsonEncode([
          _activity('DEVELOPER-ONE', 1),
          _activity(
            'developer-two',
            2,
            avatarUrl: 'https://example.com/avatar.png',
          ),
          _activity(
            'developer-three',
            2,
            avatarUrl: 'https://user@avatars.githubusercontent.com:8443/u/3',
          ),
          {'total': 4, 'author': null},
          _activity('../invalid', 5),
          _activity('automation[bot]', 6, type: 'Bot'),
          _activity(
            'developer-one',
            8,
            avatarUrl: 'https://avatars.githubusercontent.com/u/1?v=4',
          ),
        ]),
        200,
      );
    });

    final contributors = await GitHubContributorsService(client: client).fetch();

    expect(contributors.map((item) => item.login), [
      'developer-one',
      'developer-three',
      'developer-two',
    ]);
    expect(
      contributors.first.avatarUrl,
      Uri.parse('https://avatars.githubusercontent.com/u/1?v=4&s=96'),
    );
    expect(
      contributors.first.profileUrl,
      Uri.parse('https://github.com/developer-one'),
    );
    expect(contributors[1].avatarUrl, isNull);
    expect(contributors[2].avatarUrl, isNull);
  });

  test('hides named automation accounts and preserves other contributors', () async {
    final client = MockClient((_) async {
      return http.Response(
        jsonEncode([
          _activity('claude-wang', 2),
          _activity('CoDeX', 3),
          _activity('Copilot', 4),
          _activity('developer', 5),
          _activity('Claude', 6),
        ]),
        200,
      );
    });

    final contributors = await GitHubContributorsService(client: client).fetch();
    expect(contributors.map((item) => item.login), ['developer', 'claude-wang']);
  });

  testWidgets('waits for GitHub to calculate the contributor statistics', (
    tester,
  ) async {
    var requests = 0;
    final client = MockClient((_) async {
      requests++;
      return requests == 1
          ? http.Response('{}', 202)
          : http.Response(jsonEncode([_activity('only-one', 1)]), 200);
    });
    final result = GitHubContributorsService(client: client).fetch();
    final verification = expectLater(
      result.then((items) => items.single.login),
      completion('only-one'),
    );
    await tester.pump();
    expect(requests, 1);
    await tester.pump(const Duration(seconds: 1));
    await verification;
    expect(requests, 2);
  });

  testWidgets('stops waiting when GitHub statistics remain pending', (
    tester,
  ) async {
    var requests = 0;
    final client = MockClient((_) async {
      requests++;
      return http.Response('{}', 202);
    });
    final verification = expectLater(
      GitHubContributorsService(client: client).fetch(),
      throwsA(
        isA<GitHubContributorsException>().having(
          (error) => error.statusCode,
          'statusCode',
          202,
        ),
      ),
    );
    await tester.pump();
    for (final seconds in [1, 2, 4, 8]) {
      await tester.pump(Duration(seconds: seconds));
    }
    await verification;
    expect(requests, 5);
  });

  test('distinguishes a failed request from an empty list', () async {
    final limitedClient = MockClient((_) async => http.Response('{}', 403));
    final emptyClient = MockClient((_) async => http.Response('', 204));

    await expectLater(
      GitHubContributorsService(client: limitedClient).fetch(),
      throwsA(
        isA<GitHubContributorsException>().having(
          (error) => error.statusCode,
          'statusCode',
          403,
        ),
      ),
    );
    expect(await GitHubContributorsService(client: emptyClient).fetch(), isEmpty);
  });

  test('reuses session cache when useCache is true and bypasses on forceRefresh', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response(jsonEncode([_activity('cached-$calls', 1)]), 200);
    });
    final service = GitHubContributorsService(client: client, useCache: true);

    final first = await service.fetch();
    final second = await service.fetch();
    expect(calls, 1);
    expect(first.single.login, 'cached-1');
    expect(second.single.login, 'cached-1');

    final refreshed = await service.fetch(forceRefresh: true);
    expect(calls, 2);
    expect(refreshed.single.login, 'cached-2');
  });
}

Map<String, Object?> _activity(
  String login,
  int total, {
  String type = 'User',
  String? avatarUrl,
}) =>
    {
      'total': total,
      'author': {'type': type, 'login': login, 'avatar_url': avatarUrl},
    };
