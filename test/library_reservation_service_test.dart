import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage_ohos/flutter_secure_storage_ohos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/pages/library_reservation_page.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/library_reservation_service.dart';
import 'package:techpie/services/library_sign_in_reminder_service.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';
import 'package:techpie/theme/theme.dart';
import 'package:techpie/widgets/adaptive_feedback.dart';

import 'support/fake_ids_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('uses real availability fields and keeps CASTGC off booking requests',
      () async {
    final auth = await _auth();
    final requests = <http.BaseRequest>[];
    final client = _FakeClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('/login') &&
          request.url.host == 'libspace.shanghaitech.edu.cn') {
        expect(request.headers['cookie'], isNull);
        return _response('', 302, {
          'location':
              'https://ids.shanghaitech.edu.cn/authserver/oauth2.0/authorize?state=state-1',
          'set-cookie': 'LIBSESSION=library; Path=/',
        });
      }
      if (request.url.host == 'ids.shanghaitech.edu.cn') {
        expect(request.headers['cookie'], contains('CASTGC=newest'));
        expect(request.headers['cookie'], isNot(contains('older')));
        return _response('', 302, {
          'location':
              'https://libspace.shanghaitech.edu.cn/login?code=code-1&state=state-1',
        });
      }
      if (request.url.path.endsWith('/callBack')) {
        expect(request.headers['cookie'], 'LIBSESSION=library');
        expect(request.headers['cookie'], isNot(contains('CASTGC')));
        return _json({
          'code': 0,
          'data': {'access_token': 'library-token'},
        });
      }
      final policy = _policyResponse(request);
      if (policy != null) return policy;
      if (request.url.path.endsWith('/space-config')) {
        expect(request.headers['token'], 'library-token');
        return _json({
          'code': 0,
          'data': {
            'cycleDays': 7,
            'maxDurationHours': 4,
            'minDurationHours': 0.5,
            'openStartTime': '07:30',
            'openEndTime': '23:00',
          },
        });
      }
      if (request.url.path.endsWith('/spaces')) {
        final date = request.url.queryParameters['date'];
        expect(date, anyOf('2026-11-20', '2026-11-21'));
        final tomorrow = date == '2026-11-21';
        return _json({
          'code': 0,
          'data': {
            'total': 1,
            'list': [
              {
                'id': 6,
                'spaceName': '讨论室101-3',
                'capacity': 8,
                'scheduleDate': date,
                'slots': [
                  {
                    'time': '09:30',
                    'statusCode': tomorrow ? 'OCCUPIED' : 'AVAILABLE',
                  },
                  {'time': '10:00', 'statusCode': 'AVAILABLE'},
                  {'time': '10:30', 'statusCode': 'OCCUPIED'},
                  {'time': '11:00', 'statusCode': 'CLOSED'},
                  {'time': '11:30', 'statusCode': 'AVAILABLE'},
                ],
              },
            ],
          },
        });
      }
      expect(request.method, 'POST');
      expect(request.headers['token'], 'library-token');
      expect(request.headers['cookie'], isNull);
      final body = jsonDecode(await request.finalize().bytesToString());
      expect(body, {
        'spaceId': '6',
        'spaceType': 'DISCUSSION_ROOM',
        'dates': ['2026-11-20'],
        'continuous': false,
        'startTime': '09:30',
        'endTime': '10:30',
        'meetingType': 'SEMINAR',
        'title': 'Project',
        'inviterList': [
          {'inviterName': '同学', 'inviterNo': '20260001'},
        ],
      });
      return _json({'code': 0});
    });
    final service = LibraryReservationService(
      auth,
      client: client,
      now: () => DateTime.utc(2026, 11, 20, 8),
    );
    addTearDown(service.close);
    final date = DateTime.utc(2026, 11, 20);
    final availability = await service.load(LibrarySpaceType.discussion, date);
    final room = availability.rooms.single;
    expect(availability.startTimes(room), [570, 600, 690]);
    expect(availability.statusAt(room, 630), LibrarySlotStatus.occupied);
    expect(availability.statusAt(room, 660), LibrarySlotStatus.closed);
    expect(availability.statusAt(room, 720), LibrarySlotStatus.closed);
    expect(availability.latestEnd(room, 570), 630);
    expect(availability.stepMinutes, 30);

    final nextDay = date.add(const Duration(days: 1));
    final switched = await service.load(LibrarySpaceType.discussion, nextDay);
    expect(switched.startTimes(switched.rooms.single), [600, 690]);
    final range =
        await service.load(LibrarySpaceType.study, date, through: nextDay);
    expect(range.startTimes(range.rooms.single), [600, 690]);
    expect(range.statusAt(range.rooms.single, 570), LibrarySlotStatus.occupied);

    await service.book(
      type: LibrarySpaceType.discussion,
      room: room,
      dates: [date],
      start: 570,
      end: 630,
      continuous: false,
      acknowledgedViolations: 0,
      meetingType: 'SEMINAR',
      topic: 'Project',
      participants: const [
        LibraryParticipant(name: '同学', number: '20260001'),
      ],
    );

    expect(requests.where((r) => r.method == 'POST'), hasLength(1));
  });

  test('does not replay a booking after token expiry', () async {
    final auth = await _auth();
    var posts = 0;
    final client = _FakeClient((request) async {
      if (request.url.path.endsWith('/login') &&
          request.url.host == 'libspace.shanghaitech.edu.cn') {
        return _response('', 302, {
          'location':
              'https://ids.shanghaitech.edu.cn/authserver/oauth2.0/authorize?state=s',
        });
      }
      if (request.url.host == 'ids.shanghaitech.edu.cn') {
        return _response('', 302, {
          'location':
              'https://libspace.shanghaitech.edu.cn/login?code=c&state=s',
        });
      }
      if (request.url.path.endsWith('/callBack')) {
        return _json({
          'code': 0,
          'data': {'access_token': 'expired'},
        });
      }
      final preflight = _bookingPreflightResponse(request);
      if (preflight != null) return preflight;
      posts++;
      return _json({'code': 40101, 'msg': 'expired'}, status: 401);
    });
    final service = LibraryReservationService(
      auth,
      client: client,
      now: () => DateTime.utc(2026, 11, 20, 8),
    );
    addTearDown(service.close);

    await expectLater(
      service.book(
        type: LibrarySpaceType.silent,
        room: const LibraryRoom(
          id: 'booth',
          name: '静音舱',
          capacity: 1,
          disabled: false,
          slots: {600: LibrarySlotStatus.available},
        ),
        dates: [DateTime(2026, 11, 20)],
        start: 600,
        end: 660,
        continuous: false,
        acknowledgedViolations: 0,
      ),
      throwsA(isA<LibraryReservationException>()),
    );
    expect(posts, 1);
  });

  test('lists paged reservations and never replays cancellation', () async {
    final auth = await _auth();
    var cancellations = 0;
    var detailStatus = 'WAIT_SIGN';
    var cancellationStatus = 401;
    final client = _FakeClient((request) async {
      if (request.url.path.endsWith('/login') &&
          request.url.host == 'libspace.shanghaitech.edu.cn') {
        return _response('', 302, {
          'location':
              'https://ids.shanghaitech.edu.cn/authserver/oauth2.0/authorize?state=s',
        });
      }
      if (request.url.host == 'ids.shanghaitech.edu.cn') {
        return _response('', 302, {
          'location':
              'https://libspace.shanghaitech.edu.cn/login?code=c&state=s',
        });
      }
      if (request.url.path.endsWith('/callBack')) {
        return _json({
          'code': 0,
          'data': {'access_token': 'token'},
        });
      }
      if (request.url.path.endsWith('/my/reservations/42')) {
        expect(request.method, 'GET');
        return _json({
          'code': 0,
          'data': {'reservationId': 42, 'reservationStatus': detailStatus},
        });
      }
      expect(request.method, 'POST');
      expect(request.headers['token'], 'token');
      if (request.url.path.endsWith('/my/reservations/list')) {
        expect(jsonDecode(await request.finalize().bytesToString()), {
          'tab': 'current',
          'pageNo': 2,
          'pageSize': 10,
        });
        return _json({
          'code': 0,
          'data': {
            'total': 21,
            'list': [
              {
                'reservationId': 42,
                'spaceName': '讨论室101',
                'typeName': '讨论室',
                'reservationType': 'DISCUSSION_ROOM',
                'reserveDate': '2026-11-20',
                'startTime': '09:30',
                'endTime': '10:30',
                'reservationStatus': 'WAIT_SIGN',
                'reservationStatusStr': '待签到',
                'signInEndTime': '2026-11-20T02:15:00Z',
              },
            ],
          },
        });
      }
      cancellations++;
      expect(request.url.path, endsWith('/my/reservations/42/cancel'));
      expect(await request.finalize().bytesToString(), isEmpty);
      if (cancellationStatus == 200) return _json({'code': 0});
      return _json({'code': 40101, 'msg': 'expired'}, status: cancellationStatus);
    });
    final service = LibraryReservationService(auth, client: client);
    addTearDown(service.close);

    final page = await service.listReservations(history: false, page: 2);
    expect(page.hasMore, isTrue);
    expect(page.records, hasLength(1));
    final record = page.records.single;
    expect(record.id, '42');
    expect(record.name, '讨论室101');
    expect(record.typeLabel, '讨论室');
    expect(record.date, '2026-11-20');
    expect(record.startTime, '09:30');
    expect(record.endTime, '10:30');
    expect(record.statusLabel, '待签到');
    expect(record.canCancel, isTrue);
    expect(record.signInWindow, (start: '08:30', end: '10:15'));
    expect(record.signInLocation, contains('101 阅览室'));

    await expectLater(
      service.cancelReservation(record),
      throwsA(isA<LibraryReservationException>()),
    );
    expect(cancellations, 1);
    expect(service.cancellationAwaitingConfirmation(record), isFalse);

    detailStatus = 'IN_USE';
    await expectLater(
      service.cancelReservation(record),
      throwsA(isA<LibraryReservationException>()),
    );
    expect(cancellations, 1);

    detailStatus = 'WAIT_SIGN';
    cancellationStatus = 502;
    await expectLater(
      service.cancelReservation(record),
      throwsA(isA<LibraryReservationException>()),
    );
    expect(service.cancellationAwaitingConfirmation(record), isTrue);
    await expectLater(
      service.cancelReservation(record),
      throwsA(isA<LibraryReservationException>()),
    );
    expect(cancellations, 2);
    final refreshed = await service.listReservations(history: false, page: 2);
    expect(service.cancellationAwaitingConfirmation(refreshed.records.single), isFalse);
    cancellationStatus = 200;
    await service.cancelReservation(refreshed.records.single);
    expect(cancellations, 3);
  });

  test('preflight rejects barred and newly occupied bookings and guards an uncertain write',
      () async {
    final auth = await _auth();
    final submitted = Completer<void>();
    final response = Completer<http.Response>();
    var blacklisted = true;
    var available = false;
    var matchingReservation = true;
    var scope = 'all';
    var userType = 'student';
    var posts = 0;
    final client = _FakeClient((request) async {
      if (request.url.path.endsWith('/login') &&
          request.url.host == 'libspace.shanghaitech.edu.cn') {
        return _response('', 302, {
          'location':
              'https://ids.shanghaitech.edu.cn/authserver/oauth2.0/authorize?state=s',
        });
      }
      if (request.url.host == 'ids.shanghaitech.edu.cn') {
        return _response('', 302, {
          'location':
              'https://libspace.shanghaitech.edu.cn/login?code=c&state=s',
        });
      }
      if (request.url.path.endsWith('/callBack')) {
        return _json({
          'code': 0,
          'data': {'access_token': 'token'},
        });
      }
      if (request.url.path.endsWith('/my/reservations/list')) {
        return _json({
          'code': 0,
          'data': {
            'total': matchingReservation ? 1 : 0,
            'list': [
              if (matchingReservation)
                {
                  'reservationId': '42',
                  'spaceId': 'booth',
                  'spaceName': '静音舱',
                  'typeName': '静音舱',
                  'reservationType': 'SILENT_BOOTH',
                  'reserveDate': '2026-11-20',
                  'startTime': '10:00',
                  'endTime': '11:00',
                  'reservationStatus': 'WAIT_SIGN',
                  'reservationStatusStr': '待签到',
                },
            ],
          },
        });
      }
      final preflight = _policyResponse(
            request,
            blacklisted: blacklisted,
            scope: scope,
            userType: userType,
          ) ??
          _bookingPreflightResponse(request, available: available);
      if (preflight != null) return preflight;
      expect(request.method, 'POST');
      expect(request.url.path, endsWith('/reservations'));
      posts++;
      if (posts > 1) return _json({'code': 0});
      submitted.complete();
      return response.future;
    });
    final service = LibraryReservationService(
      auth,
      client: client,
      now: () => DateTime.utc(2026, 11, 20, 8),
    );
    addTearDown(service.close);
    Future<void> book() => service.book(
          type: LibrarySpaceType.silent,
          room: const LibraryRoom(
            id: 'booth',
            name: '静音舱',
            capacity: 1,
            disabled: false,
            slots: {},
          ),
          dates: [DateTime.utc(2026, 11, 20)],
          start: 600,
          end: 660,
          continuous: false,
          acknowledgedViolations: 0,
        );
    Matcher rejectedWith(String message) => throwsA(
          isA<LibraryReservationException>()
              .having((error) => error.message, 'message', contains(message)),
        );

    await expectLater(book(), rejectedWith('暂停预约'));
    blacklisted = false;
    scope = ' TEACHER ';
    userType = 'Teacher';
    expect((await service.bookingPolicy(LibrarySpaceType.silent)).violations, 0);
    userType = 'postgraduate';
    expect((await service.bookingPolicy(LibrarySpaceType.silent)).violations, 0);
    userType = 'student';
    await expectLater(book(), rejectedWith('未向此账号开放'));
    scope = 'student,teacher';
    expect((await service.bookingPolicy(LibrarySpaceType.silent)).violations, 0);
    scope = 'all';
    await expectLater(book(), rejectedWith('已不可预约'));
    expect(posts, 0);

    available = true;
    final firstResult = expectLater(book(), rejectedWith('结果未知'));
    await submitted.future;
    await expectLater(book(), rejectedWith('正在提交'));
    response.complete(_json({'code': 500}, status: 502));
    await firstResult;
    await expectLater(book(), rejectedWith('结果待确认'));
    expect(posts, 1);
    await service.listReservations(history: false, page: 1);
    await expectLater(book(), rejectedWith('已有预约'));
    expect(posts, 1);

    matchingReservation = false;
    await service.listReservations(history: false, page: 1);
    await book();
    expect(posts, 2);
  });

  test('reminders reuse current records, throttle resume refresh, and reuse OAuth', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final bindings = await _auth();
    final storage = StorageService(await SharedPreferences.getInstance());
    await storage.setPrivacyAccepted(true);
    await storage.setLibrarySignInRemindersEnabled(true);
    final primary = _SignedInAuth(storage, LoggingHttpClient(DebugLogger()), UniAuthService());
    addTearDown(primary.dispose);
    var logins = 0;
    var reads = 0;
    final school = LibraryReservationService(
      bindings,
      auth: primary,
      client: _FakeClient((request) async {
        if (request.url.path.endsWith('/login') &&
            request.url.host == 'libspace.shanghaitech.edu.cn') {
          logins++;
          return _response('', 302, {
            'location': 'https://ids.shanghaitech.edu.cn/authserver/oauth2.0/authorize?state=s',
          });
        }
        if (request.url.host == 'ids.shanghaitech.edu.cn') {
          return _response('', 302, {
            'location': 'https://libspace.shanghaitech.edu.cn/login?code=c&state=s',
          });
        }
        if (request.url.path.endsWith('/callBack')) {
          return _json({
            'code': 0,
            'data': {'access_token': 'token'},
          });
        }
        expect(request.url.path, endsWith('/my/reservations/list'));
        reads++;
        return _json({
          'code': 0,
          'data': {'total': 0, 'list': <Object>[]},
        });
      }),
    );
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('techpie/library_reminders');
    var schedules = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'schedule') schedules++;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final reminders = LibrarySignInReminderService(
      storage,
      primary,
      bindings,
      reservationService: school,
    );
    addTearDown(reminders.dispose);

    await reminders.synchronize(firstPage: (records: [], hasMore: false));
    await reminders.synchronize();
    expect(schedules, 1);
    expect(reads, 0);
    expect(logins, 0);

    await reminders.synchronize(force: true);
    await reminders.synchronize(force: true);
    expect(schedules, 3);
    expect(reads, 2);
    expect(logins, 1);
  });

  test('study and silent spaces use different published fallback windows', () {
    LibraryReservationRecord record(LibrarySpaceType type, String start) =>
        LibraryReservationRecord(
          id: '42',
          name: type.label,
          typeLabel: type.label,
          date: '2026-11-20',
          startTime: start,
          endTime: '23:00',
          statusLabel: '待签到',
          status: 'WAIT_SIGN',
          spaceType: type,
        );

    final study = record(LibrarySpaceType.study, '09:30');
    expect(study.signInWindow, (start: '09:30', end: '10:30'));
    expect(study.signInLocation, contains('校园一卡通'));
    final silent = record(LibrarySpaceType.silent, '09:30');
    expect(silent.signInWindow, (start: '08:30', end: '10:00'));
    expect(silent.signInLocation, contains('三楼过道'));
  });

  testWidgets('LibraryReservationPage renders without overflow at 320x568@1.5x', (tester) async {
    tester.view.physicalSize = const Size(480, 852);
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final auth = await _auth();
    final client = _FakeClient((request) async {
      if (request.url.path.endsWith('/login') &&
          request.url.host == 'libspace.shanghaitech.edu.cn') {
        return _response('', 302, {
          'location': 'https://ids.shanghaitech.edu.cn/authserver/oauth2.0/authorize?state=s',
        });
      }
      if (request.url.host == 'ids.shanghaitech.edu.cn') {
        return _response('', 302, {
          'location': 'https://libspace.shanghaitech.edu.cn/login?code=c&state=s',
        });
      }
      if (request.url.path.endsWith('/callBack')) {
        return _json({
          'code': 0,
          'data': {'access_token': 'token'},
        });
      }
      if (request.url.path.endsWith('/space-config')) {
        return _json({
          'code': 0,
          'data': {
            'cycleDays': 7,
            'maxDurationHours': 4,
            'minDurationHours': 0.5,
            'openStartTime': '08:00',
            'openEndTime': '22:00',
          },
        });
      }
      return _json({
        'code': 0,
        'data': {
          'total': 1,
          'list': [
            {
              'id': 6,
              'spaceName': '讨论室 101-3（超长房间名称测试窄屏布局）',
              'capacity': 8,
              'scheduleDate': '2026-11-20',
              'slots': [
                {'time': '09:30', 'statusCode': 'AVAILABLE'},
                {'time': '10:00', 'statusCode': 'AVAILABLE'},
                {'time': '10:30', 'statusCode': 'OCCUPIED'},
              ],
            },
          ],
        },
      });
    });
    final service = LibraryReservationService(
      auth,
      client: client,
      now: () => DateTime.utc(2026, 11, 20, 8),
    );
    addTearDown(service.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(useMaterial3: true).copyWith(
          extensions: [TpColors.light()],
        ),
        builder: (_, child) => AdaptiveFeedbackHost(
          key: adaptiveFeedbackHostKey,
          child: child!,
        ),
        home: LibraryReservationPage(service: service),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('讨论室 101-3'), findsOneWidget);
  });

  test('refreshes denied notification permission after returning from system settings', () async {
    final bindings = await _auth();
    final storage = StorageService(await SharedPreferences.getInstance());
    final primary = _SignedInAuth(storage, LoggingHttpClient(DebugLogger()), UniAuthService());
    addTearDown(primary.dispose);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('techpie/library_reminders');
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method != 'requestPermission';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final reminders = LibrarySignInReminderService(storage, primary, bindings);
    addTearDown(reminders.dispose);

    await reminders.setEnabled(true);
    expect(reminders.enabled, isFalse);
    expect(reminders.needsNotificationPermission, isTrue);
    expect(await reminders.openNotificationSettings(), isTrue);
    reminders.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await Future<void>.delayed(Duration.zero);
    expect(reminders.needsNotificationPermission, isFalse);
    expect(calls, [
      'requestPermission',
      'openNotificationSettings',
      'permissionGranted',
    ]);
  });

  test('cancelReservation clears confirmed booking cache without reloading reservations', () async {
    final auth = await _auth();
    var posts = 0;
    var bookStatus = 502;
    var reservationLists = 0;
    final client = _FakeClient((request) async {
      if (request.url.path.endsWith('/login') &&
          request.url.host == 'libspace.shanghaitech.edu.cn') {
        return _response('', 302, {
          'location':
              'https://ids.shanghaitech.edu.cn/authserver/oauth2.0/authorize?state=s',
        });
      }
      if (request.url.host == 'ids.shanghaitech.edu.cn') {
        return _response('', 302, {
          'location':
              'https://libspace.shanghaitech.edu.cn/login?code=c&state=s',
        });
      }
      if (request.url.path.endsWith('/callBack')) {
        return _json({
          'code': 0,
          'data': {'access_token': 'token'},
        });
      }
      if (request.url.path.endsWith('/my/reservations/42')) {
        return _json({
          'code': 0,
          'data': {'reservationId': 42, 'reservationStatus': 'WAIT_SIGN'},
        });
      }
      if (request.url.path.endsWith('/my/reservations/42/cancel')) {
        return _json({'code': 0});
      }
      if (request.url.path.endsWith('/my/reservations/list')) {
        reservationLists++;
        return _json({
          'code': 0,
          'data': {
            'total': 1,
            'list': [
              {
                'reservationId': 42,
                'spaceId': 'booth',
                'spaceName': '静音舱',
                'typeName': '静音舱',
                'reservationType': 'SILENT',
                'reserveDate': '2026-11-20',
                'startTime': '10:00',
                'endTime': '11:00',
                'reservationStatus': 'WAIT_SIGN',
                'reservationStatusStr': '待签到',
              },
            ],
          },
        });
      }
      final preflight = _bookingPreflightResponse(request);
      if (preflight != null) return preflight;
      posts++;
      return bookStatus == 200
          ? _json({'code': 0})
          : _json({'code': 502, 'msg': 'bad gateway'}, status: bookStatus);
    });
    final service = LibraryReservationService(
      auth,
      client: client,
      now: () => DateTime.utc(2026, 11, 20, 8),
    );
    addTearDown(service.close);

    const room = LibraryRoom(
      id: 'booth',
      name: '静音舱',
      capacity: 1,
      disabled: false,
      slots: {
        600: LibrarySlotStatus.available,
        630: LibrarySlotStatus.available,
      },
    );
    Future<void> book() => service.book(
          type: LibrarySpaceType.silent,
          room: room,
          dates: [DateTime(2026, 11, 20)],
          start: 600,
          end: 660,
          continuous: false,
          acknowledgedViolations: 0,
        );

    await expectLater(book(), throwsA(isA<LibraryReservationException>()));
    expect(posts, 1);

    await service.listReservations(history: false, page: 1);

    bookStatus = 200;
    await expectLater(book(), throwsA(isA<LibraryReservationException>()));
    expect(posts, 1);

    final listCountBeforeCancel = reservationLists;
    await service.cancelReservation(
      const LibraryReservationRecord(
        id: '42',
        name: '静音舱',
        typeLabel: '静音舱',
        date: '2026-11-20',
        startTime: '10:00',
        endTime: '11:00',
        statusLabel: '待签到',
        status: 'WAIT_SIGN',
        spaceType: LibrarySpaceType.silent,
        roomId: 'booth',
      ),
    );
    expect(reservationLists, listCountBeforeCancel);

    await book();
    expect(posts, 2);
  });

  for (final (initialStatus, recordAppears) in [
    (200, false),
    (200, true),
    (502, false),
  ]) {
    test('reconciles an overlapping booking (status $initialStatus, record appears $recordAppears)', () async {
      final auth = await _auth();
      var now = DateTime.utc(2026, 11, 20, 8);
      var posts = 0;
      var lists = 0;
      var canReadRecords = true;
      var recordIsVisible = false;
      final client = _FakeClient((request) async {
        if (request.url.path.endsWith('/login') &&
            request.url.host == 'libspace.shanghaitech.edu.cn') {
          return _response('', 302, {
            'location':
                'https://ids.shanghaitech.edu.cn/authserver/oauth2.0/authorize?state=s',
          });
        }
        if (request.url.host == 'ids.shanghaitech.edu.cn') {
          return _response('', 302, {
            'location':
                'https://libspace.shanghaitech.edu.cn/login?code=c&state=s',
          });
        }
        if (request.url.path.endsWith('/callBack')) {
          return _json({
            'code': 0,
            'data': {'access_token': 'token'},
          });
        }
        if (request.url.path.endsWith('/my/reservations/list')) {
          lists++;
          if (!canReadRecords) return _json({'code': 503}, status: 503);
          return _json({
            'code': 0,
            'data': {
              'total': recordIsVisible ? 1 : 0,
              'list': [
                if (recordIsVisible)
                  {
                    'reservationId': 42,
                    'spaceId': 'booth',
                    'spaceName': '静音舱',
                    'reserveDate': '2026-11-20',
                    'startTime': '10:00',
                    'endTime': '10:30',
                    'reservationStatus': 'WAIT_SIGN',
                    'reservationStatusStr': '待签到',
                  },
              ],
            },
          });
        }
        final preflight = _bookingPreflightResponse(request);
        if (preflight != null) return preflight;
        posts++;
        return initialStatus == 200
            ? _json({'code': 0})
            : _json({'code': 502, 'msg': 'bad gateway'}, status: initialStatus);
      });
      final service = LibraryReservationService(
        auth,
        client: client,
        now: () => now,
      );
      addTearDown(service.close);

      const room = LibraryRoom(
        id: 'booth',
        name: '静音舱',
        capacity: 1,
        disabled: false,
        slots: {
          600: LibrarySlotStatus.available,
          630: LibrarySlotStatus.available,
        },
      );

      Future<void> book(int end) => service.book(
            type: LibrarySpaceType.silent,
            room: room,
            dates: [DateTime(2026, 11, 20)],
            start: 600,
            end: end,
            continuous: false,
            acknowledgedViolations: 0,
          );
      final blocked = throwsA(isA<LibraryReservationException>());
      final first = book(630);
      if (initialStatus == 200) {
        await first;
        final lagged = await service.listReservations(history: false, page: 1);
        expect(lagged.records, isEmpty);
      } else {
        await expectLater(first, blocked);
      }
      expect(posts, 1);

      now = now.add(const Duration(seconds: 59));
      await expectLater(book(660), blocked);
      expect(posts, 1);
      if (initialStatus != 200) return;
      expect(lists, 1);

      now = now.add(const Duration(seconds: 1));
      canReadRecords = false;
      await expectLater(book(660), blocked);
      expect(posts, 1);
      expect(lists, 2);

      canReadRecords = true;
      recordIsVisible = recordAppears;
      if (recordAppears) {
        await expectLater(book(660), blocked);
        expect(posts, 1);
      } else {
        await book(660);
        expect(posts, 2);
      }
      expect(lists, 3);
    });
  }

  test('listReservations aborts when account switches during pagination', () async {
    final auth = await _auth();
    var checkingPagination = false;
    final client = _FakeClient((request) async {
      if (request.url.path.endsWith('/login') &&
          request.url.host == 'libspace.shanghaitech.edu.cn') {
        return _response('', 302, {
          'location':
              'https://ids.shanghaitech.edu.cn/authserver/oauth2.0/authorize?state=s',
        });
      }
      if (request.url.host == 'ids.shanghaitech.edu.cn') {
        return _response('', 302, {
          'location':
              'https://libspace.shanghaitech.edu.cn/login?code=c&state=s',
        });
      }
      if (request.url.path.endsWith('/callBack')) {
        return _json({
          'code': 0,
          'data': {'access_token': 'token'},
        });
      }
      if (request.url.path.endsWith('/my/reservations/list')) {
        if (!checkingPagination) {
          return _json({
            'code': 0,
            'data': {'total': 0, 'list': <Object>[]},
          });
        }
        final body = jsonDecode(await request.finalize().bytesToString()) as Map<String, dynamic>;
        final pageNo = body['pageNo'];
        if (pageNo == 2) {
          await auth.replaceAll([FakeIdsClient.account('20269999')]);
          return _json({'code': 500, 'msg': 'boom'}, status: 500);
        }
        return _json({
          'code': 0,
          'data': {
            'total': 15,
            'list': [
              {
                'reservationId': 43,
                'spaceName': '静音舱',
                'typeName': '静音舱',
                'reservationType': 'SILENT',
                'reserveDate': '2026-11-20',
                'startTime': '10:00',
                'endTime': '11:00',
                'reservationStatus': 'WAIT_SIGN',
                'reservationStatusStr': '待签到',
              },
            ],
          },
        });
      }
      final preflight = _bookingPreflightResponse(request);
      if (preflight != null) return preflight;
      return _json({'code': 502, 'msg': 'bad gateway'}, status: 502);
    });
    final service = LibraryReservationService(
      auth,
      client: client,
      now: () => DateTime.utc(2026, 11, 20, 8),
    );
    addTearDown(service.close);

    const room = LibraryRoom(
      id: 'booth',
      name: '静音舱',
      capacity: 1,
      disabled: false,
      slots: {
        600: LibrarySlotStatus.available,
        630: LibrarySlotStatus.available,
      },
    );
    await expectLater(
      service.book(
        type: LibrarySpaceType.silent,
        room: room,
        dates: [DateTime(2026, 11, 20)],
        start: 600,
        end: 660,
        continuous: false,
        acknowledgedViolations: 0,
      ),
      throwsA(isA<LibraryReservationException>()),
    );

    checkingPagination = true;
    await expectLater(
      service.listReservations(history: false, page: 1),
      throwsA(isA<LibraryReservationException>()),
    );
  });

  test('reminder service permission gating, offline cold start, and dispose ownership', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final bindings = await _auth();
    final storage = StorageService(await SharedPreferences.getInstance());
    await storage.setPrivacyAccepted(true);
    final primary = _SignedInAuth(storage, LoggingHttpClient(DebugLogger()), UniAuthService());
    addTearDown(primary.dispose);

    var requestPermissionResult = false;
    var permissionGrantedResult = true;
    var cancelAllCalls = 0;
    const channel = MethodChannel('techpie/library_reminders_test');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'requestPermission':
          return requestPermissionResult;
        case 'permissionGranted':
          return permissionGrantedResult;
        case 'cancelAll':
          cancelAllCalls++;
          return true;
        default:
          return true;
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    var schoolCalls = 0;
    var failOffline = false;
    final school = LibraryReservationService(
      bindings,
      auth: primary,
      client: _FakeClient((request) async {
        if (failOffline) throw Exception('offline');
        if (request.url.path.endsWith('/login') &&
            request.url.host == 'libspace.shanghaitech.edu.cn') {
          return _response('', 302, {
            'location':
                'https://ids.shanghaitech.edu.cn/authserver/oauth2.0/authorize?state=s',
          });
        }
        if (request.url.host == 'ids.shanghaitech.edu.cn') {
          return _response('', 302, {
            'location':
                'https://libspace.shanghaitech.edu.cn/login?code=c&state=s',
          });
        }
        if (request.url.path.endsWith('/callBack')) {
          return _json({
            'code': 0,
            'data': {'access_token': 'token'},
          });
        }
        schoolCalls++;
        return _json({
          'code': 0,
          'data': {'total': 0, 'list': <Object>[]},
        });
      }),
    );
    addTearDown(school.close);

    final reminders = LibrarySignInReminderService(
      storage,
      primary,
      bindings,
      reservationService: school,
      channel: channel,
    );

    // Denied OS permission does not enable or persist.
    await reminders.setEnabled(true);
    expect(reminders.enabled, isFalse);
    expect(storage.librarySignInRemindersEnabled, isFalse);

    // Granting permission enables, sets owner once via cancelAll, and syncs.
    requestPermissionResult = true;
    await reminders.setEnabled(true);
    expect(reminders.enabled, isTrue);
    expect(storage.librarySignInRemindersEnabled, isTrue);
    expect(cancelAllCalls, 1);
    final savedOwner = storage.librarySignInReminderOwner;
    expect(savedOwner, isNotNull);
    reminders.dispose();

    // Caller-owned reservationService stays usable after reminder disposal.
    await school.listReservations(history: false, page: 1);
    expect(schoolCalls, greaterThanOrEqualTo(2));

    // Cold-restarted reminder service stays offline without cancelling stored owner.
    failOffline = true;
    cancelAllCalls = 0;
    final coldRestarted = LibrarySignInReminderService(
      storage,
      primary,
      bindings,
      reservationService: school,
      channel: channel,
    );
    await coldRestarted.synchronize();
    expect(cancelAllCalls, 0);
    expect(storage.librarySignInReminderOwner, savedOwner);

    // Revoked OS permission disables reminders during synchronize and clears owner.
    permissionGrantedResult = false;
    await coldRestarted.synchronize(force: true);
    expect(coldRestarted.enabled, isFalse);
    expect(storage.librarySignInRemindersEnabled, isFalse);
    expect(cancelAllCalls, 1);
    expect(storage.librarySignInReminderOwner, isNull);
    coldRestarted.dispose();

    // Disposing an instance that never touched reservations does not fail.
    LibrarySignInReminderService(storage, primary, bindings, channel: channel).dispose();
  });
}

Future<ThirdPartyAuthService> _auth() async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final storage = StorageService(await SharedPreferences.getInstance());
  final base = FakeIdsClient.account('20260000');
  await storage.saveThirdPartyAccount(
    base.copyWith(
      raw: {
        ...base.raw,
        'tgc': 'newest',
        'cookies': 'CASTGC=older; happyVoyage=x; CASTGC=newest',
      },
    ),
  );
  final auth = ThirdPartyAuthService(
    storage,
    LoggingHttpClient(
      DebugLogger(),
      inner: _FakeClient((_) async => _json({})),
    ),
    idsClient: FakeIdsClient(),
  );
  await auth.initialize();
  return auth;
}

http.Response? _policyResponse(
  http.BaseRequest request, {
  bool blacklisted = false,
  String scope = 'all',
  String userType = 'student',
}) {
  if (request.url.path.endsWith('/me')) {
    return _json({
      'code': 0,
      'data': {
        'userType': userType,
        'violationCountList': [
          if (blacklisted)
            {'reservationType': 'SILENT_BOOTH', 'blacklisted': true, 'blacklistReason': '暂停预约'},
        ],
      },
    });
  }
  if (request.url.path.endsWith('/open-scope')) {
    return _json({
      'code': 0,
      'data': [
        for (final type in LibrarySpaceType.values)
          {'spaceType': type.apiValue, 'openScope': scope},
      ],
    });
  }
  return null;
}

http.Response? _bookingPreflightResponse(http.BaseRequest request, {bool available = true}) {
  final policy = _policyResponse(request);
  if (policy != null) return policy;
  if (request.url.path.endsWith('/space-config')) {
    return _json({
      'code': 0,
      'data': {
        'cycleDays': 7,
        'maxDurationHours': 2,
        'minDurationHours': 0.5,
        'openStartTime': '08:00',
        'openEndTime': '23:00',
      },
    });
  }
  if (request.url.path.endsWith('/spaces')) {
    expect(request.url.queryParameters['spaceId'], isNull);
    return _json({
      'code': 0,
      'data': {
        'total': 1,
        'list': [
          {
            'id': 'booth',
            'spaceName': '静音舱',
            'scheduleDate': request.url.queryParameters['date'],
            'slots': [
              {'time': '10:00', 'statusCode': 'AVAILABLE'},
              {'time': '10:30', 'statusCode': available ? 'AVAILABLE' : 'OCCUPIED'},
            ],
          },
        ],
      },
    });
  }
  return null;
}

http.Response _json(Map<String, dynamic> body, {int status = 200}) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

http.Response _response(
  String body,
  int status,
  Map<String, String> headers,
) =>
    http.Response(body, status, headers: headers);

class _SignedInAuth extends AuthService {
  _SignedInAuth(super.storage, super.http, super.uniAuth);

  @override
  bool get isLoggedIn => true;
}

class _FakeClient extends http.BaseClient {
  _FakeClient(this.handler);
  final Future<http.Response> Function(http.BaseRequest request) handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.followRedirects, isFalse);
    final response = await handler(request);
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
      request: request,
    );
  }
}
