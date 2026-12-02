import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'update_service.dart';

final class GitHubContributor {
  const GitHubContributor._(this.login, this.avatarUrl);

  final String login;
  final Uri? avatarUrl;

  Uri get profileUrl => Uri.https('github.com', '/$login');
}

final class GitHubContributorsException extends http.ClientException {
  GitHubContributorsException(
    super.message,
    super.uri, {
    this.statusCode,
    this.isTimeout = false,
  });

  final int? statusCode;
  final bool isTimeout;
}

final class GitHubContributorsService {
  const GitHubContributorsService({http.Client? client, bool? useCache})
      : _client = client,
        _useCache = useCache ?? (client == null);

  final http.Client? _client;
  final bool _useCache;

  static final webPage = Uri.https(
    'github.com',
    '/${UpdateService.repository}/graphs/contributors',
  );
  static final _validLogin = RegExp(r'^[a-zA-Z0-9_-]+$');
  static const int _maxPages = 5;
  static const Duration _cacheTtl = Duration(minutes: 10);

  static List<GitHubContributor>? _cachedContributors;
  static DateTime? _cachedAt;

  @visibleForTesting
  static void clearCache() {
    _cachedContributors = null;
    _cachedAt = null;
  }

  static Uri? _normalizeAvatarUrl(Object? raw) {
    if (raw is! String) return null;
    final parsed = Uri.tryParse(raw);
    if (parsed == null ||
        parsed.scheme != 'https' ||
        parsed.host != 'avatars.githubusercontent.com' ||
        parsed.hasPort ||
        parsed.userInfo.isNotEmpty) {
      return null;
    }
    return parsed.replace(
      queryParameters: <String, String>{...parsed.queryParameters, 's': '96'},
    );
  }

  Future<List<GitHubContributor>> fetch({bool forceRefresh = false}) async {
    final now = DateTime.now();
    if (_useCache && !forceRefresh) {
      final cached = _cachedContributors;
      final cachedAt = _cachedAt;
      if (cached != null &&
          cachedAt != null &&
          now.difference(cachedAt) < _cacheTtl) {
        return cached;
      }
    }

    final client = _client ?? http.Client();
    final contributors = <GitHubContributor>[];
    final seenLogins = <String>{};
    var page = 1;
    try {
      while (page <= _maxPages) {
        final url = Uri.https(
          'api.github.com',
          '/repos/${UpdateService.repository}/contributors',
          {'per_page': '100', 'page': '$page'},
        );
        final http.Response response;
        try {
          response = await client
              .get(
                url,
                headers: <String, String>{
                  'Accept': 'application/vnd.github+json',
                  'X-GitHub-Api-Version': '2022-11-28',
                  if (!kIsWeb) 'User-Agent': 'TechPie-flutter',
                },
              )
              .timeout(const Duration(seconds: 10));
        } on TimeoutException {
          throw GitHubContributorsException(
            'Contributors request timed out',
            url,
            isTimeout: true,
          );
        }
        if (response.statusCode == 204) break;
        if (response.statusCode != 200) {
          throw GitHubContributorsException(
            'Contributors request returned ${response.statusCode}',
            url,
            statusCode: response.statusCode,
          );
        }

        final items = jsonDecode(utf8.decode(response.bodyBytes));
        if (items is! List) {
          throw const FormatException('Expected a GitHub contributors list');
        }
        if (items.isEmpty) break;

        for (final item in items) {
          if (item is! Map<String, dynamic> || item['type'] != 'User') continue;
          final login = item['login'];
          if (login is! String || !_validLogin.hasMatch(login)) continue;
          if (!seenLogins.add(login.toLowerCase())) continue;
          contributors.add(
            GitHubContributor._(login, _normalizeAvatarUrl(item['avatar_url'])),
          );
        }
        final link = response.headers['link'] ?? '';
        if (!link.contains('rel="next"')) {
          break;
        }
        page++;
      }

      final result = List<GitHubContributor>.unmodifiable(contributors);
      if (_useCache) {
        _cachedContributors = result;
        _cachedAt = DateTime.now();
      }
      return result;
    } finally {
      if (_client == null) client.close();
    }
  }
}
