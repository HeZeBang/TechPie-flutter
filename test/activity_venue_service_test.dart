import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/services/activity_venue_service.dart';
import 'package:techpie/services/campus/campus_errors.dart';
import 'package:techpie/services/campus/emap_client.dart';

import 'campus/campus_fixture.dart';

const _egate = 'https://egate.shanghaitech.edu.cn';
const _bootstrap = '/getAppConfig/hdcgapp_shanghaitech-4908513335153842.do';
const _catalog = '/modules/hdcgsq/cxcgxx.do';
const _window = '/commoncall/callQuery/T_XG_HDCG_SZ-DATAMODEL-QUERY.do';
const _slots = '/commoncall/callQuery/arqcxcgkfsdydd-MINE-QUERY.do';

void main() {
  test('continues reading history when Egate returns a short page', () async {
    final fixture = CampusFixture(_egate, (request) {
      if (request.uri.path.endsWith(_bootstrap)) return respond({});
      expect(request.uri.path, endsWith('/modules/hdcgsq/wdyyjl.do'));
      final form = request.data as Map<String, String>;
      expect(form.keys, unorderedEquals(['pageSize', 'pageNumber']));
      expect(form['pageSize'], '20');
      final page = int.parse(form['pageNumber']!);
      return respond({
        'code': '0',
        'datas': {
          'wdyyjl': {
            'totalSize': 3,
            'rows': [
              for (var index = 0; index < (page == 1 ? 2 : 1); index++)
                {
                  'SQBH': 'application-$page-$index',
                  'CGDM': 'venue-1',
                  'CGMC': '三楼琴房',
                  'YYRQ_DISPLAY': '',
                  'YYRQ': '2026-12-30',
                  'SDDM_DISPLAY': '08:00 ~ 09:00',
                  'SHZT_DISPLAY': '<span>待审核</span>',
                },
            ],
          },
        },
      });
    });
    final service = ActivityVenueService(EmapClient(fixture.session));
    final first = await service.loadMyReservations(1);
    expect(first.receivedRows, 2);
    expect(first.reservations, hasLength(2));
    expect(first.hasNext, isTrue);
    final last = await service.loadMyReservations(2, previouslyReceived: first.receivedRows);
    expect(last.receivedRows, 1);
    expect(last.hasNext, isFalse);
    final record = last.reservations.single;
    expect(record.number, 'application-2-0');
    expect(record.venueName, '三楼琴房');
    expect(record.date, '2026-12-30');
    expect(record.time, '08:00 ~ 09:00');
    expect(record.status, '待审核');
  });

  test('keeps readable history rows when Egate omits or malforms other entries', () async {
    final fixture = CampusFixture(_egate, (request) {
      if (request.uri.path.endsWith(_bootstrap)) return respond({});
      expect(request.uri.path, endsWith('/modules/hdcgsq/wdyyjl.do'));
      return respond({
        'code': '0',
        'datas': {
          'wdyyjl': {
            'totalSize': 4,
            'rows': [
              null,
              {'SQBH': '  ', 'CGDM': false},
              {
                'SQBH': 21034,
                'CGDM': 17,
                'CGDM_DISPLAY': '三楼琴房',
                'SDDM_DISPLAY': '08:00 ~ 09:00<br />09:00 ~ 10:00',
              },
              {
                'CGMC': '8号楼研讨室',
                'YYRQ': '2026-12-30',
                'SHZT_DISPLAY': '<span>待审核</span>',
              },
            ],
          },
        },
      });
    });
    final result = await ActivityVenueService(EmapClient(fixture.session)).loadMyReservations(1);
    expect(result.receivedRows, 4);
    expect(result.hasNext, isFalse);
    expect(result.reservations.map((row) => row.number), ['21034', '']);
    final first = result.reservations.first;
    expect(first.venueId, '17');
    expect(first.venueName, '三楼琴房');
    expect(first.time, '08:00 ~ 09:00\n09:00 ~ 10:00');
    final last = result.reservations.last;
    expect(last.venueName, '8号楼研讨室');
    expect(last.date, '2026-12-30');
    expect(last.status, '待审核');
  });

  test('loads every catalog page using Egate venue IDs', () async {
    final pages = <String>[];
    var bootstraps = 0;
    final fixture = CampusFixture(_egate, (request) {
      final path = request.uri.path;
      if (path.endsWith(_bootstrap)) {
        bootstraps++;
        return respond({});
      }
      expect(path, endsWith(_catalog));
      final form = request.data as Map<String, String>;
      expect(form['PATH'], '/xsfw');
      final page = form['pageNumber']!;
      pages.add(page);
      return respond({
        'code': '0',
        'datas': {
          'cxcgxx': {
            'totalSize': 2,
            'rows': [
              {
                'FBWID': 'venue-$page',
                'CGMC': '场馆 $page',
                'CGWZ': '活动中心',
                'CGJS': '<b>申请须知</b>',
              },
            ],
          },
        },
      });
    });
    final service = ActivityVenueService(EmapClient(fixture.session));
    final venues = await service.loadVenues();
    expect(bootstraps, 1);
    expect(pages, ['1', '2']);
    expect(venues.map((venue) => venue.id), ['venue-1', 'venue-2']);
    expect(venues.first.description, '申请须知');
  });

  test('uses the school date window and queries a single venue-day', () async {
    final requests = <String>[];
    final fixture = CampusFixture(_egate, (request) {
      final path = request.uri.path;
      if (path.endsWith(_bootstrap)) return respond({});
      requests.add(path);
      final form = request.data as Map<String, String>;
      if (path.endsWith(_window)) {
        expect(form['actionType'], 'DATAMODEL');
        expect(jsonDecode(form['requestParams']!), isEmpty);
        return respond({
          'resultCode': '00000',
          'data': [
            {'YYYS': 1, 'KYYSC': 30},
          ],
        });
      }
      expect(path, endsWith(_slots));
      expect(form['actionType'], 'MINE');
      expect(form['actionName'], 'arqcxcgkfsdydd');
      expect(form['dataModelAction'], 'QUERY');
      expect(jsonDecode(form['requestParams']!), {
        'RQ': '2026-12-02',
        'YYRQ': '2026-12-02',
        'CGDM': 'venue-1',
        'CGDM_2': 'venue-1',
      });
      return respond(_slotResult());
    });
    final service = ActivityVenueService(
      EmapClient(fixture.session),
      now: () => DateTime.utc(2026, 11, 30, 16, 5),
    );
    final window = await service.loadDateWindow();
    expect(window.first, DateTime(2026, 12, 2));
    expect(window.last, DateTime(2027, 1, 1));
    final slots = await service.loadSlots('venue-1', window.first);
    expect(requests, [
      endsWith(_window),
      endsWith(_slots),
    ]);
    expect(slots.map((slot) => slot.available), [true, false, false]);
  });

  test('a response from an old IDS account cannot populate the new page', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    final fixture = CampusFixture(_egate, (request) async {
      if (request.uri.path.endsWith(_bootstrap)) return respond({});
      expect(request.uri.path, endsWith(_slots));
      started.complete();
      await release.future;
      return respond(_slotResult());
    });
    final service = ActivityVenueService(EmapClient(fixture.session));
    final pending = service.loadSlots('venue-1', DateTime(2026, 12, 2));
    await started.future;
    final failed = expectLater(pending, fails(CampusErrorKind.sessionExpired));
    fixture.identity = (user: 'another-user', ids: 'another-binding');
    release.complete();
    await failed;
  });

  test('counts duplicate slots once and keeps conflicting flags unavailable', () async {
    final fixture = CampusFixture(_egate, (request) {
      if (request.uri.path.endsWith(_bootstrap)) return respond({});
      expect(request.uri.path, endsWith(_slots));
      return respond({
        'resultCode': '00000',
        'data': [
          {'SDDM': 'a', 'SDDM_DISPLAY': '08:00 ~ 09:00', 'SFKYY': '1'},
          {'SDDM': 'a', 'SDDM_DISPLAY': '08:00 ~ 09:00', 'SFKYY': '1'},
          {'SDDM': 'b', 'SDDM_DISPLAY': '09:00 ~ 10:00', 'SFKYY': '0'},
          {'SDDM': 'b', 'SDDM_DISPLAY': '09:00 ~ 10:00', 'SFKYY': '1'},
        ],
      });
    });
    final service = ActivityVenueService(EmapClient(fixture.session));
    final slots = await service.loadSlots('venue-1', DateTime(2026, 12, 4));
    expect(slots.map((slot) => slot.id), ['a', 'b']);
    expect(slots.map((slot) => slot.available), [true, false]);
  });
}

Map<String, dynamic> _slotResult() => {
      'resultCode': '00000',
      'data': [
        {'SDDM': 'a', 'SDDM_DISPLAY': '08:00 ~ 09:00', 'SFKYY': '1'},
        {'SDDM': 'b', 'SDDM_DISPLAY': '09:00 ~ 10:00', 'SFKYY': '0'},
        {'SDDM': 'c', 'SDDM_DISPLAY': '10:00 ~ 11:00', 'SFKYY': 'unknown'},
      ],
    };
