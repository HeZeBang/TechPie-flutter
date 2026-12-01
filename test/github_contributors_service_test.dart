import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:techpie/services/github_contributors_service.dart';

void main() {
  test('loads the public contributor pages in GitHub order', () async {
    final requestedPages = <String>[];
    final client = MockClient((request) async {
      expect(request.url.host, 'api.github.com');
      expect(request.url.path, '/repos/HeZeBang/TechPie-flutter/contributors');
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
                  'login': 'developer-two',
                  'avatar_url': 'https://example.com/avatar.png',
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
    ]);
    expect(
      contributors.first.avatarUrl,
      Uri.parse('https://avatars.githubusercontent.com/u/1?v=4'),
    );
    expect(
      contributors.first.profileUrl,
      Uri.parse('https://github.com/developer-one'),
    );
    expect(contributors.last.avatarUrl, isNull);
  });

  test('distinguishes a failed request from an empty list', () async {
    final limitedClient = MockClient((_) async => http.Response('{}', 403));
    final emptyClient = MockClient((_) async => http.Response('[]', 200));

    await expectLater(
      GitHubContributorsService(client: limitedClient).fetch(),
      throwsA(isA<http.ClientException>()),
    );
    expect(await GitHubContributorsService(client: emptyClient).fetch(), isEmpty);
  });
}
