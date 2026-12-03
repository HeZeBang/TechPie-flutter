import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';

class AnnouncementLink {
  const AnnouncementLink({required this.label, required this.url});
  final String label;
  final String url;
}

class AppAnnouncement {
  const AppAnnouncement({
    required this.id,
    required this.title,
    required this.markdown,
    required this.publishedAt,
    this.minReadSeconds = 0,
    this.buttons = const [],
    this.read = false,
  });
  final int id;
  final String title;
  final String markdown;
  final int publishedAt;
  final int minReadSeconds;
  final List<AnnouncementLink> buttons;
  final bool read;

  factory AppAnnouncement.fromJson(Map<String, dynamic> json, Set<String> guestRead) =>
      AppAnnouncement(
        id: json['id'] as int,
        title: json['title'] as String,
        markdown: json['markdown'] as String,
        publishedAt: json['publishedAt'] as int,
        minReadSeconds: json['minReadSeconds'] as int,
        buttons: [
          for (final link in json['buttons'] as List)
            AnnouncementLink(label: link['label'] as String, url: link['url'] as String),
        ],
        read: json['read'] == true || guestRead.contains(json['id'].toString()),
      );
}

class AnnouncementService extends ChangeNotifier {
  AnnouncementService(this._auth, this._prefs, {http.Client Function()? clientFactory})
      : _clientFactory = clientFactory ?? http.Client.new,
        _generation = _auth.sessionGeneration {
    _auth.addListener(_accountChanged);
  }

  static const _host = 'techpie.services.geekpie.club';
  static const _guestKey = 'announcement_guest_ack_v1';
  final AuthService _auth;
  final SharedPreferences _prefs;
  final http.Client Function() _clientFactory;
  int _generation;
  int get generation => _generation;
  int _sequence = 0;
  Future<bool>? _loading;
  List<AppAnnouncement> _items = const [];
  List<AppAnnouncement> get items => _items;
  bool _hasSnapshot = false;
  bool get hasSnapshot => _hasSnapshot;
  bool _failed = false;
  bool get failed => _failed;

  // Native iOS update alerts live outside Flutter's Navigator. Serialize them
  // with announcement readers so neither can cover a required reading period.
  Future<void>? readerClosed;
  int _updatePrompts = 0;
  bool get updatePromptActive => _updatePrompts > 0;

  Future<void> duringUpdatePrompt(Future<void> Function() show) async {
    _updatePrompts++;
    try {
      if (readerClosed case final reader?) await reader;
      await show();
    } finally {
      _updatePrompts--;
      if (!_disposed) notifyListeners();
    }
  }

  bool _disposed = false;
  void _accountChanged() {
    if (_generation == _auth.sessionGeneration) return;
    _generation = _auth.sessionGeneration;
    _sequence++;
    _loading = null;
    _items = const [];
    _hasSnapshot = false;
    _failed = false;
    notifyListeners();
  }

  Future<http.Response> _send(String method, String path, int generation) async {
    if (generation != _generation) throw const AuthSessionChangedException();
    final signedIn = _auth.isLoggedIn;
    final client = _clientFactory();
    try {
      for (var attempt = 0;; attempt++) {
        if (generation != _generation) throw const AuthSessionChangedException();
        final request = http.Request(method, Uri.https(_host, path))..followRedirects = false;
        if (signedIn) {
          final token = _auth.session?.geekpieToken;
          if (token == null || token.isEmpty) throw StateError('请重新登录后查看公告。');
          request.headers['Authorization'] = 'Bearer $token';
        }
        final response = await client
            .send(request)
            .then(http.Response.fromStream)
            .timeout(const Duration(seconds: 10));
        if (generation != _generation) throw const AuthSessionChangedException();
        if (response.statusCode != 401 || !signedIn || attempt != 0) return response;
        if (!(await _auth.tryRenewSession(force: true)).isUsable) return response;
      }
    } finally {
      client.close();
    }
  }

  Future<bool> refresh() => _loading ??= _load(++_sequence, _generation);

  Future<bool> _load(int sequence, int generation) async {
    try {
      final response = await _send('GET', '/api/announcements', generation);
      if (sequence != _sequence) return false;
      if (response.statusCode != 200) throw StateError('无法获取公告');
      final json = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final guestRead =
          _auth.isLoggedIn ? <String>{} : (_prefs.getStringList(_guestKey) ?? []).toSet();
      _items = [
        for (final item in (json['announcements'] as List).cast<Map<String, dynamic>>())
          AppAnnouncement.fromJson(item, guestRead),
      ]..sort((a, b) => a.id.compareTo(b.id));
      _hasSnapshot = true;
      _failed = false;
      return true;
    } catch (_) {
      if (sequence == _sequence) _failed = true;
      return false;
    } finally {
      if (sequence == _sequence) {
        _loading = null;
        notifyListeners();
      }
    }
  }

  /// The caller captures the generation that opened the reader. A confirmation
  /// must never be retried using a different account's credentials.
  Future<void> confirm(int id, int generation) async {
    if (generation != _generation) throw const AuthSessionChangedException();
    if (_auth.isLoggedIn) {
      final result = await _send('POST', '/api/announcements/$id/read', generation);
      if (result.statusCode != 204 && result.statusCode != 410) throw StateError('公告确认失败，请重试。');
    } else {
      final read = (_prefs.getStringList(_guestKey) ?? []).toSet()..add(id.toString());
      if (!await _prefs.setStringList(_guestKey, read.toList())) throw StateError('无法保存公告阅读记录。');
    }
    if (generation != _generation) throw const AuthSessionChangedException();
    // Discard any GET that began before this write. The next dialog obtains
    // a fresh list, including withdrawals and confirmations on other devices.
    _sequence++;
    _loading = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _auth.removeListener(_accountChanged);
    _generation++;
    _sequence++;
    super.dispose();
  }
}
