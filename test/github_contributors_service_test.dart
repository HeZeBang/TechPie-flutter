import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:techpie/services/github_contributors_service.dart';

void main() {
  setUp(GitHubContributorsService.clearCache);

  test('loads the public contributor pages in GitHub order', () async {
    final requestedPages = <String>[];
    final client = MockClient((request) async {
      expect(request.url.host, 'api.github.com');
      expect(request.url.path, '/repos/HeZeBang/TechPie-flutter/contributors');
      expect(request.headers['Accept'], 'application/vnd.github+json');
      expect(request.headers['X-GitHub-Api-Version'], '2022-11-28');
      expect(request.headers['User-Agent'], 'TechPie-flutter');
      final page = request.url.queryParameters['page']!;
      requestedPages.add(page);
      return page == '1'
          ? http.Response(
              jsonEncode([
                {
                  'type': 'User',
                  'login': 'developer-one',
                  'avatar_url': 'https://avatars.githubusercontent.com/u/1?v=4',
                },
                {'type': 'Bot', 'login': 'automation[bot]'},
                {'type': 'User', 'login': '../invalid'},
              ]),
              200,
              headers: {
                'link':
                    '<https://api.github.com/repos/HeZeBang/TechPie-flutter/contributors?per_page=100&page=2>; rel="next"',
              },
            )
          : http.Response(
              jsonEncode([
                {
                  'type': 'User',
                  'login': 'DEVELOPER-ONE',
                  'avatar_url': 'https://avatars.githubusercontent.com/u/1?v=4',
                },
                {
                  'type': 'User',
                  'login': 'developer-two',
                  'avatar_url': 'https://example.com/avatar.png',
                },
                {
                  'type': 'User',
                  'login': 'developer-three',
                  'avatar_url':
                      'https://user@avatars.githubusercontent.com:8443/u/3',
                },
              ]),
              200,
            );
    });

    final contributors = await GitHubContributorsService(client: client).fetch();

    expect(requestedPages, ['1', '2']);
    expect(contributors.map((item) => item.login), [
      'developer-one',
      'developer-two',
      'developer-three',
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

  test('caps pagination and stops on empty pages', () async {
    final requestedPages = <String>[];
    final cappedClient = MockClient((request) async {
      final page = request.url.queryParameters['page']!;
      requestedPages.add(page);
      return http.Response(
        jsonEncode([
          {'type': 'User', 'login': 'user-$page'},
        ]),
        200,
        headers: const {
          'link':
              '<https://api.github.com/repos/HeZeBang/TechPie-flutter/contributors?page=99>; rel="next"',
        },
      );
    });

    final capped = await GitHubContributorsService(client: cappedClient).fetch();
    expect(requestedPages, ['1', '2', '3', '4', '5']);
    expect(capped, hasLength(5));

    final emptyPageRequests = <String>[];
    final emptyFollowupClient = MockClient((request) async {
      final page = request.url.queryParameters['page']!;
      emptyPageRequests.add(page);
      return http.Response(
        page == '1' ? '[{"type":"User","login":"only-one"}]' : '[]',
        200,
        headers: const {
          'link':
              '<https://api.github.com/repos/HeZeBang/TechPie-flutter/contributors?page=2>; rel="next"',
        },
      );
    });

    final single = await GitHubContributorsService(
      client: emptyFollowupClient,
    ).fetch();
    expect(emptyPageRequests, ['1', '2']);
    expect(single.map((item) => item.login), ['only-one']);
  });

  test('distinguishes a failed request from an empty list', () async {
    final limitedClient = MockClient((_) async => http.Response('{}', 403));
    final emptyClient = MockClient((_) async => http.Response('[]', 200));

    await expectLater(
      GitHubContributorsService(client: limitedClient).fetch(),
      throwsA(
        isA<http.ClientException>().having(
          (e) => e is GitHubContributorsException && e.statusCode == 403,
          'statusCode == 403',
          isTrue,
        ),
      ),
    );
    expect(await GitHubContributorsService(client: emptyClient).fetch(), isEmpty);
  });

  test('reuses session cache when useCache is true and bypasses on forceRefresh', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response(
        '[{"type":"User","login":"cached-$calls"}]',
        200,
      );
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
