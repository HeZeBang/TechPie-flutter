import 'dart:convert';

import 'package:http/http.dart' as http;

import 'update_service.dart';

final class GitHubContributor {
  const GitHubContributor._(this.login, this.avatarUrl);

  final String login;
  final Uri? avatarUrl;

  Uri get profileUrl => Uri.https('github.com', '/$login');
}

final class GitHubContributorsService {
  const GitHubContributorsService({http.Client? client}) : _client = client;

  final http.Client? _client;

  static final webPage = Uri.https(
    'github.com',
    '/${UpdateService.repository}/graphs/contributors',
  );
  static final _validLogin = RegExp(r'^[a-zA-Z0-9_-]+$');

  Future<List<GitHubContributor>> fetch() async {
    final client = _client ?? http.Client();
    final contributors = <GitHubContributor>[];
    var page = 1;
    try {
      while (true) {
        final url = Uri.https(
          'api.github.com',
          '/repos/${UpdateService.repository}/contributors',
          {'per_page': '100', 'page': '$page'},
        );
        final response = await client.get(
          url,
          headers: const {'Accept': 'application/vnd.github+json'},
        ).timeout(const Duration(seconds: 10));
        if (response.statusCode == 204) return contributors;
        if (response.statusCode != 200) {
          throw http.ClientException(
            'Contributors request returned ${response.statusCode}',
            url,
          );
        }

        final items = jsonDecode(response.body);
        if (items is! List) {
          throw const FormatException('Expected a GitHub contributors list');
        }
        for (final item in items) {
          if (item is! Map<String, dynamic> || item['type'] != 'User') continue;
          final login = item['login'];
          if (login is! String || !_validLogin.hasMatch(login)) continue;
          final avatar = item['avatar_url'];
          final avatarUrl = avatar is String ? Uri.tryParse(avatar) : null;
          contributors.add(
            GitHubContributor._(
              login,
              avatarUrl?.scheme == 'https' && avatarUrl?.host == 'avatars.githubusercontent.com'
                  ? avatarUrl
                  : null,
            ),
          );
        }
        if (response.headers['link']?.contains('rel="next"') != true) {
          return contributors;
        }
        page++;
      }
    } finally {
      if (_client == null) client.close();
    }
  }
}
