import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:html/dom.dart' as html_dom;
import 'package:html/parser.dart' as html;

import 'campus/campus_errors.dart';
import 'campus/campus_session.dart';
import 'campus/emap_client.dart';
import 'storage_service.dart';

part 'activity_venue_booking.dart';

class ActivityVenue {
  const ActivityVenue(this.id, this.name, this.location, this.description);

  final String id;
  final String name;
  final String location;
  final String description;
}

class ActivityVenueSlot {
  const ActivityVenueSlot(this.id, this.time, this.available);

  final String id;
  final String time;
  final bool available;
}

typedef ActivityVenueDateWindow = ({DateTime first, DateTime last});

class ActivityVenueReservation {
  const ActivityVenueReservation({
    required this.number,
    required this.venueId,
    required this.venueName,
    required this.date,
    required this.time,
    required this.status,
  });

  final String number;
  final String venueId;
  final String venueName;
  final String date;
  final String time;
  final String status;
}

typedef ActivityVenueReservationPage = ({
  List<ActivityVenueReservation> reservations,
  int receivedRows,
  bool hasNext,
});

/// Account-scoped access to the Egate activities venue application.
class ActivityVenueService {
  ActivityVenueService(this.client, {DateTime Function()? now})
      : _owner = client.session.identity(),
        _now = now ?? DateTime.now;

  static const _app = 'hdcgapp_shanghaitech';
  static const _appId = '4908513335153842';
  static const _reservationPageSize = 20;
  static const _maxPages = 50;
  final EmapClient client;
  final CampusIdentity _owner;
  final DateTime Function() _now;

  void _checkOwner() {
    if (_owner.user == null || _owner.ids == null) {
      throw CampusRequestException.expired;
    }
    if (client.session.identity() != _owner) {
      throw CampusRequestException.expired;
    }
  }

  Future<EmapPageResult> _reservationRows(
    String model, {
    String? number,
    int page = 1,
    bool skipMalformedRows = false,
  }) async {
    _checkOwner();
    final result = await client.queryModel(
      app: _app,
      appId: _appId,
      module: 'hdcgsq',
      model: model,
      pageSize: _reservationPageSize,
      pageNumber: page,
      extraForm: {if (number != null) 'SQBH': number},
      skipMalformedRows: skipMalformedRows,
    );
    _checkOwner();
    return result;
  }

  Future<ActivityVenueReservationPage> loadMyReservations(
    int page, {
    int previouslyReceived = 0,
  }) async {
    final result = await _reservationRows('wdyyjl', page: page, skipMalformedRows: true);
    if (result.totalSize < 0) throw CampusRequestException.invalid;
    final reservations = <ActivityVenueReservation>[];
    for (final row in result.rows) {
      final number = _recordIdentifier(row['SQBH']);
      final venueId = _recordIdentifier(row['CGDM']);
      final venueName = _firstDisplay(row, const ['CGDM_DISPLAY', 'CGMC']);
      final date = _firstDisplay(row, const ['YYRQ_DISPLAY', 'YYRQ']);
      final time = _plainText(row['SDDM_DISPLAY'], preserveLineBreaks: true);
      final status = _plainText(row['SHZT_DISPLAY']);
      if ([number, venueId, venueName, date, time, status].every((text) => text.isEmpty)) {
        continue;
      }
      reservations.add(
        ActivityVenueReservation(
          number: number,
          venueId: venueId,
          venueName: venueName,
          date: date,
          time: time,
          status: status,
        ),
      );
    }
    return (
      reservations: List<ActivityVenueReservation>.unmodifiable(reservations),
      receivedRows: result.receivedRows,
      hasNext:
          result.receivedRows > 0 && previouslyReceived + result.receivedRows < result.totalSize,
    );
  }

  Future<List<ActivityVenue>> loadVenues() async {
    final venues = <String, ActivityVenue>{};
    var received = 0;
    for (var page = 1; page <= _maxPages; page++) {
      _checkOwner();
      final result = await client.queryModel(
        app: _app,
        appId: _appId,
        module: 'hdcgsq',
        model: 'cxcgxx',
        pageNumber: page,
        extraForm: const {'PATH': '/xsfw'},
      );
      _checkOwner();
      if (result.totalSize < 0) throw CampusRequestException.invalid;
      received += result.rows.length;
      for (final row in result.rows) {
        final id = _requiredText(row, 'FBWID');
        venues[id] = ActivityVenue(
          id,
          _plainText(_requiredText(row, 'CGMC')),
          _plainText(row['CGWZ']),
          _plainText(row['CGJS']),
        );
      }
      if (received >= result.totalSize) {
        return List.unmodifiable(venues.values);
      }
      if (result.rows.isEmpty) throw CampusRequestException.invalid;
    }
    throw CampusRequestException.invalid;
  }

  Future<ActivityVenueDateWindow> loadDateWindow() async {
    final rows = await _query('T_XG_HDCG_SZ', 'DATAMODEL', const {});
    if (rows.isEmpty) throw CampusRequestException.invalid;
    final delay = int.tryParse('${rows.first['YYYS']}');
    final duration = int.tryParse('${rows.first['KYYSC']}');
    if (delay == null || duration == null || delay < 0 || duration < 0) {
      throw CampusRequestException.invalid;
    }
    final now = _now().toUtc().add(const Duration(hours: 8));
    final first = DateTime(now.year, now.month, now.day + delay);
    final last = DateTime(first.year, first.month, first.day + duration);
    return (first: first, last: last);
  }

  Future<List<ActivityVenueSlot>> loadSlots(String venueId, DateTime date) async {
    final day = date.toIso8601String().split('T').first;
    final rows = await _query('arqcxcgkfsdydd', 'MINE', {
      'RQ': day,
      'YYRQ': day,
      'CGDM': venueId,
      'CGDM_2': venueId,
    });
    final slots = <String, ActivityVenueSlot>{};
    for (final row in rows) {
      final id = _requiredText(row, 'SDDM');
      final time = _requiredText(row, 'SDDM_DISPLAY');
      final previous = slots[id];
      if (previous != null && previous.time != time) {
        throw CampusRequestException.invalid;
      }
      // Egate occasionally sends the same slot twice. A conflicting flag must
      // not turn an unavailable slot into an available one.
      final available = '${row['SFKYY']}' == '1' && (previous?.available ?? true);
      slots[id] = ActivityVenueSlot(id, time, available);
    }
    return List.unmodifiable(slots.values);
  }

  Future<List<Map<String, dynamic>>> _query(
    String name,
    String type,
    Map<String, String> params,
  ) async {
    _checkOwner();
    final reply = await client.postAction(
      app: _app,
      appId: _appId,
      path: 'commoncall/callQuery/$name-$type-QUERY.do',
      form: {
        'requestParams': jsonEncode(params),
        'actionType': type,
        'actionName': name,
        'dataModelAction': 'QUERY',
      },
    );
    _checkOwner();
    if (reply['resultCode'] != '00000') {
      throw const CampusRequestException(
        CampusErrorKind.rejected,
        '学校暂未返回场馆查询结果',
      );
    }
    final rows = reply['data'];
    if (rows is! List || !rows.every((row) => row is Map<String, dynamic>)) {
      throw CampusRequestException.invalid;
    }
    return rows.cast<Map<String, dynamic>>();
  }

  static String _requiredText(Map<String, dynamic> row, String field) {
    final value = row[field];
    if (value is! String || value.trim().isEmpty) {
      throw CampusRequestException.invalid;
    }
    return value.trim();
  }

  static String _recordIdentifier(Object? value) => switch (value) {
        String text => text.trim(),
        int id => id.toString(),
        _ => '',
      };

  static String _plainText(Object? value, {bool preserveLineBreaks = false}) {
    if (value is! String) return '';
    final fragment = html.parseFragment(value);
    if (preserveLineBreaks) {
      for (final lineBreak in fragment.querySelectorAll('br')) {
        lineBreak.replaceWith(html_dom.Text('\n'));
      }
    }
    return (fragment.text ?? '').trim();
  }

  static String _firstDisplay(Map<String, dynamic> row, List<String> fields) {
    for (final field in fields) {
      final value = _plainText(row[field]);
      if (value.isNotEmpty) return value;
    }
    return '';
  }
}
