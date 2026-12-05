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
    {'all': '1'},
  );
  static final _statisticsUrl = Uri.https(
    'api.github.com',
    '/repos/${UpdateService.repository}/stats/contributors',
  );
  static final _validLogin = RegExp(r'^[a-zA-Z0-9_-]+$');
  static const _hiddenLogins = {'claude', 'copilot', 'codex'};
  static const _statisticsRetryDelays = [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
  ];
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

  static Future<http.Response> _requestStatistics(http.Client client) async {
    var retry = 0;
    while (true) {
      final response = await client.get(
        _statisticsUrl,
        headers: <String, String>{
          'Accept': 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
          if (!kIsWeb) 'User-Agent': 'TechPie-flutter',
        },
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode != 202 || retry == _statisticsRetryDelays.length) {
        return response;
      }
      await Future<void>.delayed(_statisticsRetryDelays[retry]);
      retry++;
    }
  }

  static List<GitHubContributor> _rankContributors(http.Response response) {
    final items = jsonDecode(utf8.decode(response.bodyBytes));
    if (items is! List) {
      throw const FormatException('Expected GitHub contributor statistics');
    }

    final ranked = <({GitHubContributor contributor, int total, int index})>[];
    for (final (index, item) in items.indexed) {
      if (item is! Map<String, dynamic>) continue;
      final author = item['author'];
      final total = item['total'];
      if (total is! int ||
          total <= 0 ||
          author is! Map<String, dynamic> ||
          author['type'] != 'User') {
        continue;
      }
      final login = author['login'];
      if (login is! String ||
          !_validLogin.hasMatch(login) ||
          _hiddenLogins.contains(login.toLowerCase())) {
        continue;
      }
      final contributor = GitHubContributor._(
        login,
        _normalizeAvatarUrl(author['avatar_url']),
      );
      ranked.add((contributor: contributor, total: total, index: index));
    }

    // The all-time graph reverses the statistics order for tied commit totals.
    ranked.sort((a, b) {
      final byTotal = b.total.compareTo(a.total);
      return byTotal == 0 ? b.index.compareTo(a.index) : byTotal;
    });
    final seenLogins = <String>{};
    return List.unmodifiable(
      ranked
          .map((entry) => entry.contributor)
          .where((contributor) => seenLogins.add(contributor.login.toLowerCase())),
    );
  }

  Future<List<GitHubContributor>> fetch({bool forceRefresh = false}) async {
    final now = DateTime.now();
    if (_useCache && !forceRefresh) {
      final cached = _cachedContributors;
      final cachedAt = _cachedAt;
      if (cached != null && cachedAt != null && now.difference(cachedAt) < _cacheTtl) {
        return cached;
      }
    }

    final client = _client ?? http.Client();
    try {
      final response = await _requestStatistics(client);
      if (response.statusCode != 200 && response.statusCode != 204) {
        throw GitHubContributorsException(
          'Contributor statistics request returned ${response.statusCode}',
          _statisticsUrl,
          statusCode: response.statusCode,
        );
      }
      final result =
          response.statusCode == 204 ? const <GitHubContributor>[] : _rankContributors(response);
      if (_useCache) {
        _cachedContributors = result;
        _cachedAt = DateTime.now();
      }
      return result;
    } on TimeoutException {
      throw GitHubContributorsException(
        'Contributor statistics request timed out',
        _statisticsUrl,
        isTimeout: true,
      );
    } finally {
      if (_client == null) client.close();
    }
  }
}
