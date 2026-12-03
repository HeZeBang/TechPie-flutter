import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/services/announcement_service.dart';
import 'package:techpie/services/auth_service.dart';

class FakeAccount extends ChangeNotifier implements AuthService {
  @override
  UserSession? session;
  @override
  int sessionGeneration = 0;
  @override
  bool get isLoggedIn => session != null;

  void login(String user) {
    session = UserSession(
      userId: user,
      userName: user,
      schoolName: '',
      geekpieToken: 'token-$user',
      createdAt: DateTime.utc(2026),
    );
    sessionGeneration++;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> announcementJson(int id, {bool read = false}) => {
      'id': id,
      'title': '公告 $id',
      'markdown': '正文 $id',
      'publishedAt': 1700000000000 + id,
      'minReadSeconds': 0,
      'buttons': [
        {'label': '官网', 'url': 'https://example.com/'},
      ],
      'read': read,
    };

http.Response feed(List<Map<String, dynamic>> items) =>
    http.Response.bytes(utf8.encode(jsonEncode({'announcements': items})), 200);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late FakeAccount account;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    account = FakeAccount();
  });

  test('guest reads stay on device and never become signed-in receipts', () async {
    final requests = <http.Request>[];
    final service = AnnouncementService(
      account,
      prefs,
      clientFactory: () => MockClient((r) async {
        requests.add(r);
        return r.method == 'GET'
            ? feed([announcementJson(2), announcementJson(1)])
            : http.Response('', 204);
      }),
    );
    addTearDown(service.dispose);
    expect(await service.refresh(), isTrue);
    expect(service.items.map((n) => n.id), [1, 2]);
    expect(service.items.first.buttons.single.label, '官网');
    await service.confirm(1, service.generation);
    await service.refresh();
    expect(service.items.first.read, isTrue);
    expect(requests.length, 2);
    expect(requests.every((r) => !r.headers.containsKey('Authorization')), isTrue);

    final oldGeneration = service.generation;
    account.login('one');
    expect(service.items, isEmpty);
    await service.refresh();
    expect(service.items.first.read, isFalse);
    await expectLater(
      service.confirm(1, oldGeneration),
      throwsA(isA<AuthSessionChangedException>()),
    );
    await service.confirm(1, service.generation);
    expect(requests.last.method, 'POST');
    expect(
      requests.last.url.toString(),
      'https://techpie.services.geekpie.club/api/announcements/1/read',
    );
    expect(requests.last.headers['authorization'], 'Bearer token-one');
    expect(requests.every((r) => !r.followRedirects), isTrue);
  });

  test('out-of-order GET after account switch cannot replace the current account list', () async {
    account.login('old');
    final slow = Completer<http.Response>();
    final service = AnnouncementService(
      account,
      prefs,
      clientFactory: () => MockClient((r) async {
        if (r.headers['authorization'] == 'Bearer token-old') return slow.future;
        return feed([announcementJson(8, read: true)]);
      }),
    );
    addTearDown(service.dispose);
    final pending = service.refresh();
    account.login('new');
    expect(await service.refresh(), isTrue);
    slow.complete(feed([announcementJson(5)]));
    expect(await pending, isFalse);
    expect(service.items.single.id, 8);
    expect(service.items.single.read, isTrue);
  });

  test(
      'retry failed confirmation, tolerate withdrawal, discard a GET started before acknowledgment',
      () async {
    account.login('one');
    final slow = Completer<http.Response>();
    var code = 503;
    var delayed = false;
    final service = AnnouncementService(
      account,
      prefs,
      clientFactory: () => MockClient((r) async {
        if (r.method == 'POST') return http.Response('', code);
        return delayed ? slow.future : feed([]);
      }),
    );
    addTearDown(service.dispose);
    await expectLater(service.confirm(1, service.generation), throwsA(isA<StateError>()));
    delayed = true;
    final stale = service.refresh();
    code = 410;
    await service.confirm(1, service.generation);
    delayed = false;
    expect(await service.refresh(), isTrue);
    slow.complete(feed([announcementJson(1)]));
    expect(await stale, isFalse);
    expect(service.items, isEmpty);
  });
}
