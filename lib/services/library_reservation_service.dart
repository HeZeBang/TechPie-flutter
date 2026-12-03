import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'session/cookie_provider.dart';
import 'session/session_tree.dart';
import 'third_party_auth_service.dart';

const _libraryHost = 'libspace.shanghaitech.edu.cn';
const _idsHost = 'ids.shanghaitech.edu.cn';
const _basePath = '/spaceReservationApp/api';
const _bookingVisibilityGrace = Duration(seconds: 60);

enum LibrarySpaceType {
  discussion('讨论室', 'DISCUSSION_ROOM'),
  study('个人研习室', 'STUDY_ROOM'),
  silent('静音舱', 'SILENT_BOOTH');

  const LibrarySpaceType(this.label, this.apiValue);
  final String label;
  final String apiValue;
}

enum LibrarySlotStatus { available, occupied, closed }

@immutable
class LibraryAvailability {
  const LibraryAvailability({
    required this.rooms,
    required this.cycleDays,
    required this.openStart,
    required this.openEnd,
    required this.stepMinutes,
    required this.minMinutes,
    required this.maxMinutes,
  });

  final List<LibraryRoom> rooms;
  final int cycleDays;
  final int openStart;
  final int openEnd;
  final int stepMinutes;
  final int minMinutes;
  final int maxMinutes;

  LibrarySlotStatus statusAt(LibraryRoom room, int start) {
    if (room.disabled || start < openStart || start + stepMinutes > openEnd) {
      return LibrarySlotStatus.closed;
    }
    return room.slots[start] ?? LibrarySlotStatus.closed;
  }

  int latestEnd(LibraryRoom room, int start) {
    final limit = start + maxMinutes;
    var end = start;
    while (end + stepMinutes <= limit &&
        statusAt(room, end) == LibrarySlotStatus.available) {
      end += stepMinutes;
    }
    return end;
  }

  Iterable<int> startTimes(LibraryRoom room) sync* {
    if (room.disabled) return;
    for (var start = openStart;
        start + minMinutes <= openEnd;
        start += stepMinutes) {
      final requiredEnd = start + minMinutes;
      var end = start;
      while (end < requiredEnd &&
          end + stepMinutes <= start + maxMinutes &&
          statusAt(room, end) == LibrarySlotStatus.available) {
        end += stepMinutes;
      }
      if (end >= requiredEnd) yield start;
    }
  }
}

@immutable
class LibraryRoom {
  const LibraryRoom({
    required this.id,
    required this.name,
    required this.capacity,
    required this.disabled,
    required this.slots,
  });

  final String id;
  final String name;
  final int? capacity;
  final bool disabled;
  final Map<int, LibrarySlotStatus> slots;
}

@immutable
class LibraryParticipant {
  const LibraryParticipant({required this.name, required this.number});
  final String name;
  final String number;
}

@immutable
class LibraryReservationRecord {
  const LibraryReservationRecord({
    required this.id,
    required this.name,
    required this.typeLabel,
    required this.date,
    required this.startTime,
    required this.endTime,
    required this.statusLabel,
    required String status,
    this.spaceType,
    this.signInStart,
    this.signInEnd,
    this.cancellationAllowed = true,
    this.roomId,
    this.dates = const [],
  }) : _status = status;

  final String id;
  final String name;
  final String typeLabel;
  final String date;
  final String startTime;
  final String endTime;
  final String statusLabel;
  final String _status;
  final LibrarySpaceType? spaceType;
  final String? signInStart;
  final String? signInEnd;
  final bool cancellationAllowed;
  final String? roomId;
  final List<String> dates;

  Iterable<String> get reservationDates => dates.isEmpty ? [date] : dates;
  bool get awaitsSignIn => _status == 'WAIT_SIGN' || _status == 'INIT';
  bool get canExportCalendar => awaitsSignIn || _status == 'IN_USE';
  bool get canCancel => awaitsSignIn && cancellationAllowed;
  bool get canRemindOnLaterDays =>
      spaceType == LibrarySpaceType.study && (awaitsSignIn || _status == 'IN_USE');

  ({String? start, String? end}) get signInWindow {
    final type = spaceType;
    if (type == null || (signInStart != null && signInEnd != null)) {
      return (start: signInStart, end: signInEnd);
    }
    final startOffset = type == LibrarySpaceType.study ? 0 : -60;
    final endOffset = type == LibrarySpaceType.study ? 60 : 30;
    return (
      start: signInStart ?? _offsetTime(startTime, startOffset),
      end: signInEnd ?? _offsetTime(startTime, endOffset),
    );
  }

  String? get dailySignInDeadline =>
      spaceType == LibrarySpaceType.study ? _offsetTime(startTime, 60) : null;

  String? get signInLocation => switch (spaceType) {
        LibrarySpaceType.study => '请到预约研习室门口刷本人校园一卡通。连续预约期间，每天按当天预约开始时间签到。',
        LibrarySpaceType.discussion => '可在 101 阅览室门外或一楼大厅中部电梯口刷卡，也可到讨论室门口扫码签到。',
        LibrarySpaceType.silent => '可到一楼大厅或三楼过道的集中签到机签到，也可现场签到。',
        null => null,
      };

  static String? _offsetTime(String value, int offset) {
    final clock = RegExp(r'^(\d{1,2}):(\d{2})(?::\d{2})?$').firstMatch(value);
    if (clock == null) return null;
    final hour = int.parse(clock[1]!);
    final minute = int.parse(clock[2]!);
    if (hour >= 24 || minute >= 60) return null;
    final shifted = hour * 60 + minute + offset;
    final label = LibraryReservationService._formatTime(shifted % (24 * 60));
    if (shifted < 0) return '前一日 $label';
    if (shifted >= 24 * 60) return '次日 $label';
    return label;
  }
}

typedef LibraryBookingPolicy = ({int violations, int? remainingViolations});
typedef LibraryReservationPageData = ({
  List<LibraryReservationRecord> records,
  bool hasMore,
});
// An unobserved confirmation protects against a delayed records update.
typedef _ConfirmedBooking = ({_BookingAttempt attempt, DateTime? visibilityDeadline});
typedef _BookingAttempt = ({
  LibrarySpaceType type,
  String roomId,
  String roomName,
  List<String> dates,
  int start,
  int end,
});

class LibraryReservationException implements Exception {
  const LibraryReservationException(this.message);
  final String message;
  @override
  String toString() => message;
}

class _UnconfirmedLibraryWrite extends LibraryReservationException {
  const _UnconfirmedLibraryWrite(super.message);
}

class LibraryReservationService {
  LibraryReservationService(
    this._tpAuth, {
    AuthService? auth,
    http.Client? client,
    DateTime Function()? now,
  })  : _auth = auth,
        _client = client ?? http.Client(),
        _ownsClient = client == null,
        _now = now ?? (() => campusNow) {
    _activeIdentity = _computeIdentity();
    _auth?.addListener(_onIdentityChanged);
    _tpAuth.addListener(_onIdentityChanged);
    _tpAuth.idsNode.addListener(_onIdentityChanged);
  }

  final AuthService? _auth;
  final ThirdPartyAuthService _tpAuth;
  final http.Client _client;
  final bool _ownsClient;
  final DateTime Function() _now;

  String _activeIdentity = '';
  int _generation = 0;
  bool _closed = false;
  String? _token;
  Future<String>? _handshake;
  final _writesInFlight = <String, _BookingAttempt?>{};
  final _unconfirmedWrites = <String, int>{};
  final _unconfirmedBookings = <String, _BookingAttempt>{};
  final _confirmedBookings = <String, _ConfirmedBooking>{};
  int _writeRevision = 0;
  int _currentRefreshRevision = 0;

  static DateTime get campusNow => DateTime.now().toUtc().add(const Duration(hours: 8));

  DateTime get currentCampusTime => _now();

  /// Monotonic counter incremented whenever the primary SSO account or IDS
  /// binding changes, invalidating cached tokens and in-flight requests.
  int get generation => _generation;

  String _computeIdentity() {
    if (_auth != null && !_auth.isLoggedIn) return '';
    if (!_tpAuth.hasIdsBinding) return '';
    final ids = _tpAuth.idsAccount;
    if (ids == null) return '';
    final userId = _auth?.session?.userId ?? '';
    final credentialId = ids.raw['idsCredentialId']?.toString() ?? '';
    return '$userId|${ids.account}|${ids.boundAt.toIso8601String()}|'
        '$credentialId|${_tpAuth.campusWebSession.owner}';
  }

  void _onIdentityChanged() {
    if (_closed) return;
    final next = _computeIdentity();
    if (next == _activeIdentity) return;
    _activeIdentity = next;
    _generation++;
    _token = null;
    _handshake = null;
    _writesInFlight.clear();
    _unconfirmedWrites.clear();
    _unconfirmedBookings.clear();
    _confirmedBookings.clear();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _generation++;
    _token = null;
    _handshake = null;
    _writesInFlight.clear();
    _unconfirmedWrites.clear();
    _unconfirmedBookings.clear();
    _confirmedBookings.clear();
    _auth?.removeListener(_onIdentityChanged);
    _tpAuth.removeListener(_onIdentityChanged);
    _tpAuth.idsNode.removeListener(_onIdentityChanged);
    if (_ownsClient) _client.close();
  }

  int _beginOperation() {
    if (_closed) {
      throw const LibraryReservationException('预约服务已关闭');
    }
    _onIdentityChanged();
    if (_auth != null && !_auth.isLoggedIn) {
      throw const LibraryReservationException('请先登录 TechPie');
    }
    if (!_tpAuth.hasIdsBinding) {
      throw const LibraryReservationException('请先在「关联账号」中绑定校园 IDS 账号');
    }
    return _generation;
  }

  void _checkGeneration(int expectedGeneration) {
    if (_closed) {
      throw const LibraryReservationException('预约服务已关闭');
    }
    _onIdentityChanged();
    if (expectedGeneration != _generation) {
      throw const LibraryReservationException('账号已切换，请重新操作');
    }
    if (_auth != null && !_auth.isLoggedIn) {
      _token = null;
      throw const LibraryReservationException('请先登录 TechPie');
    }
    if (!_tpAuth.hasIdsBinding) {
      _token = null;
      throw const LibraryReservationException('请先在「关联账号」中绑定校园 IDS 账号');
    }
  }

  Future<LibraryAvailability> load(
    LibrarySpaceType type,
    DateTime date, {
    DateTime? through,
  }) =>
      _load(type, date, through: through, expectedGeneration: _beginOperation());

  Future<LibraryAvailability> _load(
    LibrarySpaceType type,
    DateTime date, {
    DateTime? through,
    required int expectedGeneration,
  }) async {
    final opGen = expectedGeneration;
    final config = _mapData(
      await _safeGet(
        '/spaces/space-config',
        {'spaceType': type.apiValue},
        expectedGeneration: opGen,
      ),
    );
    _checkGeneration(opGen);
    final openStart = _timeField(config['openStartTime']);
    final openEnd = _timeField(config['openEndTime']);
    final minMinutes = _hours(config['minDurationHours'], '最短预约时长');
    final maxMinutes = _hours(config['maxDurationHours'], '最长预约时长');
    final step = config['stepMinutes'] == null
        ? minMinutes
        : _integer(config['stepMinutes'], '预约步长');
    final cycleDays = _integer(config['cycleDays'], '可预约天数');
    if (cycleDays < 1 ||
        step < 1 ||
        openEnd - openStart < step ||
        maxMinutes < minMinutes) {
      throw const LibraryReservationException('图书馆返回了无效的预约规则');
    }
    if (through != null &&
        (through.isBefore(date) ||
            through.difference(date).inDays >= cycleDays)) {
      throw const LibraryReservationException('结束日期超出可预约范围');
    }
    final dates = await Future.wait([
      _roomsFor(type, date, expectedGeneration: opGen),
      if (through != null)
        for (var day = date.add(const Duration(days: 1));
            !day.isAfter(through);
            day = day.add(const Duration(days: 1)))
          _roomsFor(type, day, expectedGeneration: opGen),
    ]);
    _checkGeneration(opGen);
    final later = [
      for (final rooms in dates.skip(1))
        {for (final room in rooms) room.id: room},
    ];
    return LibraryAvailability(
      rooms: List.unmodifiable(
        later.isEmpty
            ? dates.first
            : dates.first.map((room) {
                final matches = [for (final rooms in later) rooms[room.id]];
                return LibraryRoom(
                  id: room.id,
                  name: room.name,
                  capacity: room.capacity,
                  disabled: room.disabled ||
                      matches.any((match) => match?.disabled ?? true),
                  slots: Map.unmodifiable({
                    for (final slot in room.slots.entries)
                      slot.key: matches.fold(
                        slot.value,
                        (status, match) =>
                            _combinedStatus(status, match?.slots[slot.key]),
                      ),
                  }),
                );
              }),
      ),
      cycleDays: cycleDays,
      openStart: openStart,
      openEnd: openEnd,
      stepMinutes: step,
      minMinutes: minMinutes,
      maxMinutes: maxMinutes,
    );
  }

  static LibrarySlotStatus _combinedStatus(
    LibrarySlotStatus a,
    LibrarySlotStatus? b,
  ) {
    if (a == LibrarySlotStatus.closed ||
        b == null ||
        b == LibrarySlotStatus.closed) {
      return LibrarySlotStatus.closed;
    }
    return a == LibrarySlotStatus.occupied || b == LibrarySlotStatus.occupied
        ? LibrarySlotStatus.occupied
        : LibrarySlotStatus.available;
  }

  Future<List<LibraryRoom>> _roomsFor(
    LibrarySpaceType type,
    DateTime date, {
    required int expectedGeneration,
  }) async {
    final dateText = _date(date);
    final rooms = <LibraryRoom>[];
    var page = 1;
    var total = 0;
    do {
      final data = _mapData(
        await _safeGet(
          '/spaces',
          {
            'date': dateText,
            'type': type.apiValue,
            'pageNo': '$page',
            'pageSize': '100',
          },
          expectedGeneration: expectedGeneration,
        ),
      );
      final list = data['list'];
      total = _integer(data['total'], '房间总数');
      if (list is! List) {
        throw const LibraryReservationException('图书馆返回了无效的房间列表');
      }
      if (list.isEmpty && rooms.length < total) {
        throw const LibraryReservationException('图书馆返回的房间列表不完整');
      }
      for (final room in list) {
        if (room is! Map<String, dynamic>) {
          throw const LibraryReservationException('图书馆返回了无效的房间信息');
        }
        if (room['scheduleDate'] != dateText) {
          throw const LibraryReservationException('图书馆返回了错误日期的房间信息');
        }
        final id = room['id']?.toString() ?? '';
        final name = room['spaceName'];
        final slots = room['slots'];
        if (id.isEmpty || name is! String || slots is! List) {
          throw const LibraryReservationException('图书馆返回了无效的房间信息');
        }
        final statusByTime = <int, LibrarySlotStatus>{};
        for (final slot in slots) {
          if (slot is! Map<String, dynamic>) {
            throw const LibraryReservationException('图书馆返回了无效的时段信息');
          }
          final status = slot['statusCode'];
          final time = slot['time'];
          if (status is! String || time is! String) {
            throw const LibraryReservationException('图书馆返回了无效的时段信息');
          }
          statusByTime[_time(time)] = switch (status) {
            'AVAILABLE' => LibrarySlotStatus.available,
            'OCCUPIED' => LibrarySlotStatus.occupied,
            _ => LibrarySlotStatus.closed,
          };
        }
        rooms.add(
          LibraryRoom(
            id: id,
            name: name,
            capacity: room['capacity'] is int ? room['capacity'] as int : null,
            disabled: room['disabled'] == true,
            slots: Map.unmodifiable(statusByTime),
          ),
        );
      }
      page++;
    } while (rooms.length < total);

    return rooms;
  }

  Future<({Map<String, String> types, Map<String, String> topics})>
      discussionOptions() async {
    final opGen = _beginOperation();
    final results = await Future.wait([
      _safeGet('/dicts/meeting_type', null, expectedGeneration: opGen),
      _safeGet('/dicts/meeting_topic', null, expectedGeneration: opGen),
    ]);
    _checkGeneration(opGen);
    return (types: _options(results[0]), topics: _options(results[1]));
  }

  Future<List<LibraryParticipant>> findParticipants(String query) async {
    final opGen = _beginOperation();
    final data = _data(
      await _safeGet(
        '/reservations/queryUsers',
        {'nameKeyWords': query},
        expectedGeneration: opGen,
      ),
    );
    _checkGeneration(opGen);
    if (data is! List) {
      throw const LibraryReservationException('图书馆返回了无效的用户列表');
    }
    return List.unmodifiable(
      data.map((value) {
        if (value
            case {'userName': final String name, 'userNo': final String number}) {
          return LibraryParticipant(name: name, number: number);
        }
        throw const LibraryReservationException('图书馆返回了无效的用户信息');
      }),
    );
  }

  Future<LibraryReservationPageData> listReservations({
    required bool history,
    required int page,
  }) async {
    final generation = _beginOperation();
    final writeRevision = _writeRevision;
    final refresh = !history && page == 1 ? ++_currentRefreshRevision : null;
    final result = await _readReservations(history, page, generation);
    if (history) return result;
    for (final record in result.records) {
      _clearUnconfirmed('cancel:${record.id}', writeRevision);
    }
    if (refresh != null && (_unconfirmedWrites.isNotEmpty || _confirmedBookings.isNotEmpty)) {
      try {
        final current = await _readCurrentReservations(generation, firstPage: result);
        if (refresh != _currentRefreshRevision ||
            writeRevision != _writeRevision) {
          return result;
        }
        final cancellations =
            _unconfirmedWrites.keys.where((key) => key.startsWith('cancel:')).toList();
        for (final key in cancellations) {
          _clearUnconfirmed(key, writeRevision);
        }
        for (final entry in _confirmedBookings.entries.toList()) {
          final booking = entry.value;
          final visible = current.any((record) => _matchesBooking(record, booking.attempt));
          final deadline = booking.visibilityDeadline;
          if (visible && deadline != null) {
            _confirmedBookings[entry.key] = (attempt: booking.attempt, visibilityDeadline: null);
          } else if (!visible && (deadline == null || !_now().isBefore(deadline))) {
            _confirmedBookings.remove(entry.key);
          }
        }
        for (final entry in _unconfirmedBookings.entries.toList()) {
          if (_clearUnconfirmed(entry.key, writeRevision) &&
              current.any((record) => _matchesBooking(record, entry.value))) {
            _confirmedBookings[entry.key] = (attempt: entry.value, visibilityDeadline: null);
          }
        }
      } on Exception {
        // An incomplete refresh cannot confirm that an attempted booking is absent.
      }
      _checkGeneration(generation);
    }
    return result;
  }

  Future<List<LibraryReservationRecord>> currentReservations({
    LibraryReservationPageData? firstPage,
  }) =>
      _readCurrentReservations(_beginOperation(), firstPage: firstPage);

  Future<List<LibraryReservationRecord>> _readCurrentReservations(
    int generation, {
    LibraryReservationPageData? firstPage,
  }) async {
    final records = <LibraryReservationRecord>[];
    for (var page = 1; page <= 20; page++) {
      final result =
          (page == 1 ? firstPage : null) ?? await _readReservations(false, page, generation);
      _checkGeneration(generation);
      records.addAll(result.records);
      if (!result.hasMore) return records;
      if (result.records.isEmpty) break;
    }
    throw const LibraryReservationException('预约记录未完整加载，请刷新后重试');
  }

  bool _clearUnconfirmed(String key, int writeRevision) {
    final pending = _unconfirmedWrites[key];
    if (pending != null && pending > writeRevision) return false;
    _unconfirmedWrites.remove(key);
    _unconfirmedBookings.remove(key);
    return true;
  }

  static bool _matchesBooking(LibraryReservationRecord record, _BookingAttempt attempt) {
    if (const {'CANCELED', 'CANCELLED', 'DONE', 'COMPLETED', 'VIOLATED', 'VIOLATION'}
        .contains(record._status)) {
      return false;
    }
    final sameRoom = record.roomId == null
        ? record.name.trim() == attempt.roomName.trim() &&
            (record.spaceType == null || record.spaceType == attempt.type)
        : record.roomId == attempt.roomId;
    if (!sameRoom || !record.reservationDates.any(attempt.dates.contains)) return false;
    try {
      final start = _time(record.startTime.split(':').take(2).join(':'));
      final end = _time(record.endTime.split(':').take(2).join(':'));
      return start < attempt.end && end > attempt.start;
    } on LibraryReservationException {
      return true;
    }
  }

  Future<LibraryReservationPageData> _readReservations(
    bool history,
    int page,
    int opGen,
  ) async {
    if (page < 1) throw const LibraryReservationException('预约页码无效');
    const pageSize = 10;
    final data = _mapData(
      await _safeRead(
        'POST',
        '/my/reservations/list',
        expectedGeneration: opGen,
        body: {
          'tab': history ? 'history' : 'current',
          'pageNo': page,
          'pageSize': pageSize,
        },
      ),
    );
    _checkGeneration(opGen);
    final list = data['list'];
    final total = _integer(data['total'], '预约总数');
    if (list is! List || total < 0) {
      throw const LibraryReservationException('图书馆返回了无效的预约列表');
    }
    final records = list.map((value) {
      if (value is! Map) {
        throw const LibraryReservationException('图书馆返回了无效的预约信息');
      }
      final id = value['reservationId']?.toString();
      final name = value['spaceName'];
      final type = value['typeName'];
      final date = value['reserveDate'];
      final start = value['startTime'];
      final end = value['endTime'];
      final status = value['reservationStatus'];
      final statusLabel = value['reservationStatusStr'];
      if (id == null ||
          !RegExp(r'^\d+$').hasMatch(id) ||
          name is! String ||
          type is! String ||
          date is! String ||
          start is! String ||
          end is! String ||
          status is! String ||
          statusLabel is! String) {
        throw const LibraryReservationException('图书馆返回了无效的预约信息');
      }
      final reservationDates = _reservationDates(date, value);
      final firstDate = reservationDates.firstOrNull ?? date;
      return LibraryReservationRecord(
        id: id,
        name: name,
        typeLabel: type,
        date: date,
        startTime: start,
        endTime: end,
        statusLabel: statusLabel,
        status: status,
        spaceType: LibrarySpaceType.values
            .where((space) => space.apiValue == value['reservationType'] || space.label == type)
            .firstOrNull,
        signInStart: _signInTime(value['signInStartTime'], firstDate),
        signInEnd: _signInTime(value['signInEndTime'], firstDate),
        cancellationAllowed: _cancellationAllowed(value['canCancel']),
        roomId: value['spaceId']?.toString(),
        dates: reservationDates,
      );
    });
    return (
      records: List<LibraryReservationRecord>.unmodifiable(records),
      hasMore: page * pageSize < total,
    );
  }

  Future<void> cancelReservation(LibraryReservationRecord record) async {
    if (!record.canCancel || !RegExp(r'^\d+$').hasMatch(record.id)) {
      throw const LibraryReservationException('该预约无法取消');
    }
    final opGen = _beginOperation();
    final path = '/my/reservations/${record.id}';
    await _guardWrite('cancel:${record.id}', opGen, () async {
      final detail = _mapData(await _safeGet(path, null, expectedGeneration: opGen));
      final status = detail['reservationStatus'];
      if (detail['reservationId']?.toString() != record.id ||
          (status != 'WAIT_SIGN' && status != 'INIT') ||
          !_cancellationAllowed(detail['canCancel'])) {
        throw const LibraryReservationException('该预约当前无法取消，请刷新记录');
      }
      await _write(
        http.Request('POST', _uri('$path/cancel')),
        expectedGeneration: opGen,
        unknownMessage: '取消结果未知，请到“我的预约”核对记录',
        expiredMessage: '登录已过期，请刷新预约记录后重试',
      );
      if (opGen == _generation) {
        _writeRevision++;
        _confirmedBookings.removeWhere(
          (_, booking) => _matchesBooking(record, booking.attempt),
        );
      }
    });
  }

  bool cancellationAwaitingConfirmation(LibraryReservationRecord record) =>
      record.canCancel && _unconfirmedWrites.containsKey('cancel:${record.id}');

  Future<LibraryBookingPolicy> bookingPolicy(LibrarySpaceType type) =>
      _bookingPolicy(type, _beginOperation());

  Future<LibraryBookingPolicy> _bookingPolicy(
    LibrarySpaceType type,
    int expectedGeneration,
  ) async {
    final results = await Future.wait([
      _safeGet('/me', null, expectedGeneration: expectedGeneration),
      _safeGet('/spaces/open-scope', null, expectedGeneration: expectedGeneration),
    ]);
    _checkGeneration(expectedGeneration);
    final profile = _mapData(results[0]);
    final scopes = _data(results[1]);
    final rules = profile['violationCountList'];
    if (scopes is! List || (rules != null && rules is! List)) {
      throw const LibraryReservationException('暂时无法核对学校预约资格，请重试');
    }
    final scope = scopes
        .whereType<Map<String, dynamic>>()
        .where((entry) => entry['spaceType'] == type.apiValue)
        .firstOrNull?['openScope'];
    final requiredRole = _campusRole(scope);
    final accountRole = _campusRole(profile['userType']);
    if (requiredRole != null && accountRole != null && requiredRole != accountRole) {
      throw const LibraryReservationException('学校当前未向此账号开放该类空间');
    }
    final restriction = (rules as List?)
        ?.whereType<Map<String, dynamic>>()
        .where((entry) => entry['reservationType'] == type.apiValue)
        .firstOrNull;
    if (const [true, 1, '1', 'true'].contains(restriction?['blacklisted'])) {
      final reason = restriction?['blacklistReason'];
      throw LibraryReservationException(
        reason is String && reason.trim().isNotEmpty ? reason : '当前账号没有此类空间的预约权限',
      );
    }
    final count = restriction?['violationCount'];
    final remaining = restriction?['remainViolation'];
    return (
      violations: count is int && count > 0 ? count : 0,
      remainingViolations: remaining is int && remaining >= 0 ? remaining : null,
    );
  }

  Future<void> book({
    required LibrarySpaceType type,
    required LibraryRoom room,
    required List<DateTime> dates,
    required int start,
    required int end,
    required bool continuous,
    required int acknowledgedViolations,
    String meetingType = '',
    String topic = '',
    List<LibraryParticipant> participants = const [],
  }) async {
    final opGen = _beginOperation();
    final dateLabels = dates.map(_date).toList();
    final key = jsonEncode([type.apiValue, room.id, dateLabels, start, end]);
    final attempt = (
      type: type,
      roomId: room.id,
      roomName: room.name,
      dates: dateLabels,
      start: start,
      end: end,
    );
    await _guardWrite(
      key,
      opGen,
      () async {
        final policy = await _bookingPolicy(type, opGen);
        if (policy.violations != acknowledgedViolations) {
          throw const LibraryReservationException('违约记录已变化，请重新确认后提交');
        }
        final now = _now();
        final today = DateTime.utc(now.year, now.month, now.day);
        final days = dates.map((day) => DateTime.utc(day.year, day.month, day.day)).toList();
        final todayMinutes = now.hour * 60 + now.minute;
        if (days.isEmpty ||
            days.first.isBefore(today) ||
            (days.first == today && start <= todayMinutes) ||
            (!continuous && days.length != 1) ||
            days.last.difference(days.first).inDays != days.length - 1 ||
            days.indexed.any((entry) => entry.$2.difference(days.first).inDays != entry.$1)) {
          throw const LibraryReservationException('预约日期或时段已失效，请重新选择');
        }
        final availability = await _load(
          type,
          days.first,
          through: continuous ? days.last : null,
          expectedGeneration: opGen,
        );
        _checkGeneration(opGen);
        final currentRoom = availability.rooms.where((value) => value.id == room.id).firstOrNull;
        final validDuration = continuous
            ? start == availability.openStart && end == availability.openEnd
            : end - start >= availability.minMinutes && end - start <= availability.maxMinutes;
        if (currentRoom == null ||
            !validDuration ||
            days.last.difference(today).inDays >= availability.cycleDays ||
            start < availability.openStart ||
            end > availability.openEnd ||
            (start - availability.openStart) % availability.stepMinutes != 0 ||
            (end - start) % availability.stepMinutes != 0 ||
            !Iterable<int>.generate((end - start) ~/ availability.stepMinutes).every(
              (step) =>
                  availability.statusAt(currentRoom, start + step * availability.stepMinutes) ==
                  LibrarySlotStatus.available,
            )) {
          throw const LibraryReservationException('所选时段已不可预约，请刷新后重新选择');
        }
        final capacity = currentRoom.capacity;
        if (type == LibrarySpaceType.discussion &&
            capacity != null &&
            capacity > 0 &&
            participants.length + 1 > capacity) {
          throw const LibraryReservationException('参加人数超过房间容量');
        }
        await _write(
          http.Request('POST', _uri('/reservations'))
            ..headers['Content-Type'] = 'application/json'
            ..body = jsonEncode({
              'spaceId': room.id,
              'spaceType': type.apiValue,
              'dates': dateLabels,
              'continuous': continuous,
              'startTime': _formatTime(start),
              'endTime': _formatTime(end),
              'meetingType': meetingType,
              'title': topic,
              'inviterList':
                  participants.map((p) => {'inviterName': p.name, 'inviterNo': p.number}).toList(),
            }),
          expectedGeneration: opGen,
          unknownMessage: '预约结果未知，请在“我的预约”核对后再操作',
          expiredMessage: '登录已过期，请重试预约',
        );
      },
      booking: attempt,
    );
  }

  static bool _attemptsOverlap(_BookingAttempt a, _BookingAttempt b) =>
      a.type == b.type &&
      a.roomId == b.roomId &&
      a.dates.any(b.dates.contains) &&
      a.start < b.end &&
      a.end > b.start;

  Future<void> _guardWrite(
    String key,
    int expectedGeneration,
    Future<void> Function() write, {
    _BookingAttempt? booking,
  }) async {
    if (booking != null) {
      final now = _now();
      final today = _date(now);
      final minute = now.hour * 60 + now.minute;
      _confirmedBookings.removeWhere((_, confirmed) {
        final attempt = confirmed.attempt;
        final finalDate = attempt.dates.last;
        return finalDate.compareTo(today) < 0 ||
            (finalDate == today && attempt.end <= minute);
      });
      final needsConfirmation = _confirmedBookings.values.any((confirmed) {
        final deadline = confirmed.visibilityDeadline;
        return deadline != null &&
            !now.isBefore(deadline) &&
            _attemptsOverlap(confirmed.attempt, booking);
      });
      if (needsConfirmation) {
        await listReservations(history: false, page: 1);
        _checkGeneration(expectedGeneration);
      }
    }
    if (_confirmedBookings.containsKey(key) ||
        (booking != null &&
            _confirmedBookings.values.any((confirmed) => _attemptsOverlap(confirmed.attempt, booking)))) {
      throw const LibraryReservationException('同一时段已有预约，请到“我的预约”查看');
    }
    if (_unconfirmedWrites.containsKey(key) ||
        (booking != null &&
            _unconfirmedBookings.values.any((attempt) => _attemptsOverlap(attempt, booking)))) {
      throw const LibraryReservationException('上次提交结果待确认，请先到“我的预约”核对');
    }
    if (_writesInFlight.containsKey(key) ||
        (booking != null &&
            _writesInFlight.values.nonNulls.any((attempt) => _attemptsOverlap(attempt, booking)))) {
      throw const LibraryReservationException('该请求正在提交');
    }
    _writesInFlight[key] = booking;
    try {
      await write();
      if (booking != null && expectedGeneration == _generation) {
        _writeRevision++;
        // Availability and the records list can lag behind a successful write.
        _confirmedBookings[key] = (
          attempt: booking,
          visibilityDeadline: _now().add(_bookingVisibilityGrace),
        );
      }
    } on _UnconfirmedLibraryWrite {
      if (expectedGeneration == _generation) {
        _unconfirmedWrites[key] = ++_writeRevision;
        if (booking != null) _unconfirmedBookings[key] = booking;
      }
      rethrow;
    } finally {
      if (expectedGeneration == _generation) _writesInFlight.remove(key);
    }
  }

  Future<void> _write(
    http.Request request, {
    required int expectedGeneration,
    required String unknownMessage,
    required String expiredMessage,
  }) async {
    _checkGeneration(expectedGeneration);
    final token = await _accessToken(expectedGeneration);
    _checkGeneration(expectedGeneration);
    request.headers['token'] = token;
    http.Response response;
    try {
      response = await _send(request);
    } catch (_) {
      throw _UnconfirmedLibraryWrite(unknownMessage);
    }
    _checkGeneration(expectedGeneration);
    if (response.statusCode >= 500 || (response.statusCode >= 300 && response.statusCode < 400)) {
      throw _UnconfirmedLibraryWrite(unknownMessage);
    }
    if (response.statusCode == 401) {
      if (_token == token) _token = null;
      throw LibraryReservationException(expiredMessage);
    }
    final Map<String, dynamic> json;
    try {
      json = _json(response);
    } on LibraryReservationException {
      throw _UnconfirmedLibraryWrite(unknownMessage);
    }
    if (json['code'] == 40101) {
      if (_token == token) _token = null;
      throw LibraryReservationException(expiredMessage);
    }
    if (response.statusCode >= 400 || json['code'] != 0) {
      throw LibraryReservationException(_message(json));
    }
  }

  Future<Map<String, dynamic>> _safeGet(
    String path,
    Map<String, String>? query, {
    int? expectedGeneration,
  }) =>
      _safeRead(
        'GET',
        path,
        query: query,
        expectedGeneration: expectedGeneration ?? _beginOperation(),
      );

  Future<Map<String, dynamic>> _safeRead(
    String method,
    String path, {
    required int expectedGeneration,
    Map<String, String>? query,
    Map<String, dynamic>? body,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      _checkGeneration(expectedGeneration);
      final token = await _accessToken(expectedGeneration);
      _checkGeneration(expectedGeneration);
      final request = http.Request(method, _uri(path, query))
        ..headers['token'] = token;
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final response = await _send(request);
      _checkGeneration(expectedGeneration);
      if (response.statusCode == 401) {
        if (_token == token) _token = null;
        continue;
      }
      final json = _json(response);
      if (json['code'] == 40101) {
        if (_token == token) _token = null;
        continue;
      }
      if (response.statusCode != 200 || json['code'] != 0) {
        throw LibraryReservationException(_message(json));
      }
      return json;
    }
    throw const LibraryReservationException('图书馆登录已过期，请稍后重试');
  }

  Future<String> _accessToken(int expectedGeneration) async {
    _checkGeneration(expectedGeneration);
    if (_token case final token?) return token;
    final pending = _handshake ??= _login(expectedGeneration);
    try {
      final token = await pending;
      _checkGeneration(expectedGeneration);
      return _token = token;
    } finally {
      if (identical(_handshake, pending)) _handshake = null;
    }
  }

  Future<String> _login(int expectedGeneration) async {
    final result = await _tpAuth.sessionTree.withCookie<String>(
      _tpAuth.idsNode,
      (provider) async {
        _checkGeneration(expectedGeneration);
        final token = await _loginWith(provider, expectedGeneration);
        return CookieAction(token ?? '', expired: token == null);
      },
    );
    _checkGeneration(expectedGeneration);
    if (result == null || result.isEmpty) {
      throw const LibraryReservationException('统一身份认证失败，请重新绑定校园 IDS 账号');
    }
    return result;
  }

  Future<String?> _loginWith(
    CookieProvider provider,
    int expectedGeneration,
  ) async {
    final castgc = _lastCookie(provider.cookies, 'CASTGC');
    if (castgc == null) return null;
    final cookies = <String, Map<String, String>>{};
    Uri next = _uri('/login');
    String? state;
    for (var redirects = 0; redirects < 8; redirects++) {
      _checkGeneration(expectedGeneration);
      final request = http.Request('GET', next);
      final scoped = cookies[next.host];
      if (scoped != null && scoped.isNotEmpty) {
        request.headers['Cookie'] =
            scoped.entries.map((e) => '${e.key}=${e.value}').join('; ');
      }
      if (next.host == _idsHost) {
        request.headers['Cookie'] = [
          if (request.headers['Cookie'] case final existing?) existing,
          'CASTGC=$castgc',
        ].join('; ');
      }
      final response = await _send(request);
      _checkGeneration(expectedGeneration);
      _storeCookies(cookies, next.host, response.headers['set-cookie']);
      if (response.statusCode < 300 || response.statusCode >= 400) return null;
      final location = response.headers['location'];
      if (location == null) return null;
      final target = next.resolve(location);
      if (target.scheme != 'https' ||
          target.port != 443 ||
          target.userInfo.isNotEmpty ||
          !_allowedRedirect(target)) {
        return null;
      }
      if (state == null && target.host == _idsHost) {
        state = target.queryParameters['state'];
      }
      if (target.host == _libraryHost) {
        if (state == null ||
            state.isEmpty ||
            target.queryParameters['state'] != state) {
          return null;
        }
        final code = target.queryParameters['code'];
        if (code == null || code.isEmpty) return null;
        final callbackRequest = http.Request(
          'GET',
          _uri('/callBack', {'code': code, 'state': state}),
        );
        final libraryCookies = cookies[_libraryHost];
        if (libraryCookies != null && libraryCookies.isNotEmpty) {
          callbackRequest.headers['Cookie'] = libraryCookies.entries
              .map((entry) => '${entry.key}=${entry.value}')
              .join('; ');
        }
        final callback = await _send(callbackRequest);
        _checkGeneration(expectedGeneration);
        final json = _json(callback);
        if (callback.statusCode != 200 || json['code'] != 0) return null;
        final data = json['data'];
        final token =
            (data is Map ? data['access_token'] : null) ?? json['token'];
        return token is String && token.isNotEmpty ? token : null;
      }
      next = target;
    }
    return null;
  }

  bool _allowedRedirect(Uri uri) => switch (uri.host) {
        _idsHost => const {
            '/authserver/oauth2.0/authorize',
            '/authserver/oauth2.0/callbackAuthorize',
            '/authserver/login',
          }.contains(uri.path),
        _libraryHost => uri.path == '/login',
        _ => false,
      };

  Future<http.Response> _send(http.Request request) async {
    request.followRedirects = false;
    try {
      return await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const LibraryReservationException('图书馆请求超时，请稍后重试');
    } on http.ClientException {
      throw const LibraryReservationException('无法连接图书馆，请检查网络后重试');
    }
  }

  static Uri _uri(String path, [Map<String, String>? query]) => Uri.https(
        _libraryHost,
        '$_basePath$path',
        query,
      );

  static Map<String, dynamic> _json(http.Response response) {
    try {
      final value = jsonDecode(utf8.decode(response.bodyBytes));
      if (value is Map<String, dynamic>) return value;
    } catch (_) {}
    throw const LibraryReservationException('图书馆返回了无法识别的响应');
  }

  static dynamic _data(Map<String, dynamic> json) => json['data'];
  static Map<String, dynamic> _mapData(Map<String, dynamic> json) {
    final data = _data(json);
    if (data is! Map) throw const LibraryReservationException('图书馆返回了无效的数据');
    return Map<String, dynamic>.from(data);
  }

  static Map<String, String> _options(Map<String, dynamic> json) {
    final data = _data(json);
    if (data is! List) throw const LibraryReservationException('图书馆返回了无效的选项');
    final result = <String, String>{};
    for (final value in data) {
      if (value case {'code': final String code, 'name': final String name}) {
        if (value['enabled'] != false) result[code] = name;
      } else {
        throw const LibraryReservationException('图书馆返回了无效的选项');
      }
    }
    return Map.unmodifiable(result);
  }

  static int _integer(dynamic value, String name) {
    if (value is int) return value;
    if (value is num && value == value.roundToDouble()) return value.toInt();
    throw LibraryReservationException('图书馆返回了无效的$name');
  }

  static int _hours(dynamic value, String name) {
    if (value is! num || value <= 0) {
      throw LibraryReservationException('图书馆返回了无效的$name');
    }
    return (value * 60).round();
  }

  static int _timeField(dynamic value) {
    if (value is! String) {
      throw const LibraryReservationException('图书馆返回了无效的开放时间');
    }
    return _time(value);
  }

  static int _time(String value) {
    final match = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(value);
    if (match == null) throw const LibraryReservationException('图书馆返回了无效的时段');
    final hour = int.parse(match.group(1)!);
    final minute = int.parse(match.group(2)!);
    if (hour > 24 || minute > 59 || (hour == 24 && minute != 0)) {
      throw const LibraryReservationException('图书馆返回了无效的时段');
    }
    return hour * 60 + minute;
  }

  static String _date(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  static String _formatTime(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

  static String? _signInTime(Object? value, String reservationDate) {
    if (value is! String) return null;
    final text = value.trim();
    final time = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$').firstMatch(text);
    if (time != null) {
      final hour = int.parse(time[1]!);
      final minute = int.parse(time[2]!);
      final second = int.parse(time[3] ?? '0');
      if (hour >= 24 || minute >= 60 || second >= 60) return null;
      return '${_formatTime(hour * 60 + minute)}${second == 0 ? '' : ':${time[3]}'}';
    }
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}').hasMatch(text)) return null;
    final parsed = DateTime.tryParse(text);
    if (parsed == null) return null;
    final campus = parsed.isUtc ? parsed.add(const Duration(hours: 8)) : parsed;
    final date = _date(campus);
    final clock = _formatTime(campus.hour * 60 + campus.minute);
    final seconds = campus.second == 0 ? '' : ':${campus.second.toString().padLeft(2, '0')}';
    return '${date == reservationDate ? '' : '$date '}$clock$seconds';
  }

  static List<String> _reservationDates(String date, Map<dynamic, dynamic> row) {
    final shownDates =
        RegExp(r'\d{4}-\d{2}-\d{2}').allMatches(date).map((match) => match[0]!).toList();
    final supplied = row['dates'] ?? row['reserveDates'];
    final explicit = supplied is List
        ? supplied.whereType<String>().where(_validDate).toSet().toList()
        : <String>[];
    if (explicit.isNotEmpty) return List.unmodifiable(explicit..sort());

    final first = row['reserveStartDate'] ?? row['startDate'] ?? shownDates.firstOrNull;
    if (first is! String || !_validDate(first)) return const [];
    final last = row['reserveEndDate'] ??
        row['endDate'] ??
        (shownDates.length == 2 ? shownDates.last : null);
    if (last is String && _validDate(last)) {
      final start = DateTime.parse('${first}T00:00:00Z');
      final end = DateTime.parse('${last}T00:00:00Z');
      final days = end.difference(start).inDays;
      if (days >= 0 && days <= 30) {
        return List.unmodifiable([
          for (var offset = 0; offset <= days; offset++) _date(start.add(Duration(days: offset))),
        ]);
      }
    }
    return [first];
  }

  static bool _validDate(String value) {
    final parsed = DateTime.tryParse('${value}T00:00:00Z');
    return parsed != null && _date(parsed) == value;
  }

  static String? _campusRole(Object? value) => switch (value) {
        String role => switch (role.trim().toLowerCase()) {
            'student' => 'student',
            'teacher' => 'teacher',
            _ => null,
          },
        _ => null,
      };

  static bool _cancellationAllowed(Object? value) =>
      !const [false, 0, '0', 'false'].contains(value);

  static String _message(Map<String, dynamic> json) {
    final message = json['msg'] ?? json['message'];
    return message is String && message.isNotEmpty ? message : '图书馆请求失败，请稍后重试';
  }

  static String? _lastCookie(String header, String name) {
    String? result;
    for (final part in header.split(';')) {
      final separator = part.indexOf('=');
      if (separator > 0 && part.substring(0, separator).trim() == name) {
        final value = part.substring(separator + 1).trim();
        if (value.isNotEmpty) result = value;
      }
    }
    return result;
  }

  static void _storeCookies(
    Map<String, Map<String, String>> jar,
    String host,
    String? header,
  ) {
    if (header == null) return;
    for (final cookie in header.split(RegExp(r',(?=\s*[^;,=\s]+=)'))) {
      final first = cookie.split(';').first;
      final separator = first.indexOf('=');
      if (separator <= 0) continue;
      jar.putIfAbsent(host, () => {})[first.substring(0, separator).trim()] =
          first.substring(separator + 1).trim();
    }
  }
}
