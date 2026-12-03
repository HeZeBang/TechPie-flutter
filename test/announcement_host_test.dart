import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/pages/announcement_history_page.dart';
import 'package:techpie/services/announcement_service.dart';
import 'package:techpie/widgets/announcement_host.dart';
import 'package:techpie/widgets/announcement_reader.dart';

import 'announcement_service_test.dart' show FakeAccount, announcementJson, feed;

void main() {
  testWidgets(
      'queue confirms one at a time, skips a withdrawn entry and reconciles another device on resume',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final account = FakeAccount()..login('one');
    final active = [1, 2, 3, 4];
    final read = <int>{};
    final service = AnnouncementService(
      account,
      prefs,
      clientFactory: () => MockClient((req) async {
        if (req.method == 'POST') {
          read.add(int.parse(req.url.pathSegments[2]));
          active.remove(2);
          return http.Response('', 204);
        }
        return feed([for (final id in active) announcementJson(id, read: read.contains(id))]);
      }),
    );
    addTearDown(service.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AnnouncementHost(service: service, child: const Scaffold(body: Text('首页'))),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<AnnouncementReader>(find.byType(AnnouncementReader)).announcement.id, 1);
    await tester.tap(find.text('确认已读'));
    await tester.pumpAndSettle();
    expect(read, {1});
    expect(tester.widget<AnnouncementReader>(find.byType(AnnouncementReader)).announcement.id, 3);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    active.remove(3);
    read.add(4);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(AnnouncementReader), findsNothing);
    expect(find.text('首页'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('updates wait for the reader and withdrawn announcements advance immediately',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final active = [1, 2, 3];
    final service = AnnouncementService(
      FakeAccount(),
      await SharedPreferences.getInstance(),
      clientFactory: () =>
          MockClient((_) async => feed([for (final id in active) announcementJson(id)])),
    );
    addTearDown(service.dispose);
    final update = Completer<void>();
    final inProgress = service.duringUpdatePrompt(() => update.future);
    await tester.pumpWidget(
      MaterialApp(
        home: AnnouncementHost(
          service: service,
          child: const Scaffold(body: Text('首页')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AnnouncementReader), findsNothing);
    update.complete();
    await inProgress;
    await tester.pumpAndSettle();
    expect(tester.widget<AnnouncementReader>(find.byType(AnnouncementReader)).announcement.id, 1);

    active.remove(1);
    await service.refresh();
    await tester.pumpAndSettle();
    expect(tester.widget<AnnouncementReader>(find.byType(AnnouncementReader)).announcement.id, 2);
    var updateOpened = false;
    final other = service.duringUpdatePrompt(() async {
      updateOpened = true;
    });
    await tester.pump();
    expect(updateOpened, isFalse);
    await tester.tap(find.text('确认已读'));
    await tester.pumpAndSettle();
    await other;
    expect(updateOpened, isTrue);
    expect(tester.widget<AnnouncementReader>(find.byType(AnnouncementReader)).announcement.id, 3);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('history lists latest first, does not acknowledge, and drops withdrawn details',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final active = [1, 3];
    final service = AnnouncementService(
      FakeAccount(),
      prefs,
      clientFactory: () => MockClient((req) async {
        expect(req.method, 'GET');
        return feed([for (final id in active) announcementJson(id)]);
      }),
    );
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: AnnouncementHistoryPage(service: service)));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('公告 3')).dy,
      lessThan(tester.getTopLeft(find.text('公告 1')).dy),
    );
    await tester.tap(find.text('公告 3'));
    await tester.pumpAndSettle();
    expect(tester.widget<AnnouncementReader>(find.byType(AnnouncementReader)).history, isTrue);
    active.remove(3);
    await service.refresh();
    await tester.pumpAndSettle();
    expect(find.byType(AnnouncementReader), findsNothing);
    expect(find.text('公告 3'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
