part of 'activity_venue_service.dart';

typedef ActivityVenueDepartment = ({String id, String name});
typedef ActivityVenueReceipt = ({String number, bool existing});
typedef ActivityVenueApplication = ({
  String number,
  String day,
  String venueId,
  String? venueName,
});

enum ActivityVenueApplicationStatus { submitted, detailSaved, awaitingConfirmation, notFound }

class ActivityVenuePendingApplication extends CampusRequestException {
  const ActivityVenuePendingApplication(this.number)
      : super(CampusErrorKind.rejected, '申请结果待确认。请查询学校记录，或在 Egate「我的借用」核对。');

  final String number;
}

class ActivityVenueBookingInput {
  ActivityVenueBookingInput({
    required this.date,
    required Iterable<String> slots,
    required this.department,
    required this.people,
    required this.reason,
    this.otherDepartment = '',
  }) : slots = Set.unmodifiable(slots);

  final DateTime date;
  final Set<String> slots;
  final String department;
  final int people;
  final String reason;
  final String otherDepartment;
}

enum _ApplicationPhase { detail, finalSubmission, submitted }

typedef _VenueAttempt = ({
  String number,
  String venue,
  String? venueName,
  String day,
  Set<String> slots,
  _ApplicationPhase phase,
});

/// The school's student application saves its detail and then submits the form.
/// A draft can only be resumed by its original number after checking its detail.
class ActivityVenueBookingService {
  ActivityVenueBookingService(this._venues, this._storage);

  final ActivityVenueService _venues;
  final StorageService _storage;
  static const _success = '#E000000000000';
  static const _historyDays = Duration(days: 7);
  static const _maxPages = 50;
  static final _inactiveStatus = RegExp(r'不通过|驳回|拒绝|退回|取消|撤销|撤回|作废');
  static final _inFlight = <String>{};

  bool get isCurrentOwner =>
      _venues._owner.user != null &&
      _venues._owner.ids != null &&
      _venues.client.session.identity() == _venues._owner;

  String get _scope =>
      sha256.convert(utf8.encode(jsonEncode([_venues._owner.user, _venues._owner.ids]))).toString();

  static String _day(DateTime date) => date.toIso8601String().split('T').first;
  static String _text(Object? value) => value?.toString().trim() ?? '';

  static Never _reject(String message) =>
      throw CampusRequestException(CampusErrorKind.rejected, message);

  static Never _pending(String number) => throw ActivityVenuePendingApplication(number);

  Future<Map<String, dynamic>> _action(
    String path,
    Map<String, String> form, {
    Future<void> Function()? beforeSubmission,
  }) async {
    _venues._checkOwner();
    final reply = await _venues.client.postAction(
      app: ActivityVenueService._app,
      appId: ActivityVenueService._appId,
      path: path,
      form: form,
      beforeSubmission: beforeSubmission,
    );
    _venues._checkOwner();
    return reply;
  }

  Future<Map<String, dynamic>> _row(
    String name,
    String type, [
    Map<String, String> params = const {},
  ]) async {
    final rows = await _venues._query(name, type, params);
    if (rows.length != 1) throw CampusRequestException.invalid;
    return rows.single;
  }

  Future<Map<String, String>> _formHeader(ActivityVenue venue) async {
    final role = await _action('studentApply/getCurSjjs.do', const {
      'requestParamStr': '{}',
    });
    if (role['returnCode'] != _success || role['data'] is! Map) {
      _reject('学校暂时无法确认申请人身份，请在校园网页中办理。');
    }
    if ((role['data'] as Map)['ISSTU'] != true) {
      _reject('此原生表单支持学生申请，请在校园网页中办理其他身份的申请。');
    }
    final place = await _row('T_XG_HDCGB', 'DATAMODEL', {'FBWID': venue.id});
    if (_text(place['FBWID']) != venue.id) throw CampusRequestException.invalid;
    final type = ActivityVenueService._requiredText(place, 'CGSX');
    final rules = await _row('cxhdcgsx', 'MINE', {'SXDM': type});
    final approval = await _row('cxsfyzdlsshjd', 'MINE', {'SLDM': type});
    if (_text(rules['SFTXHDLX']) != '0' || _text(approval['ZS']) != '0') {
      _reject('该场馆需要填写活动类型或指导教师等信息，请在校园网页中办理。');
    }
    final applicant = await _row('cxxssjhhgrxx', 'MINE');
    for (final field in ['XH', 'XM', 'DWDM', 'SJH']) {
      if (_text(applicant[field]).isEmpty) {
        _reject('学校预填的申请人资料不完整，请在校园网页中核对。');
      }
    }
    return {
      'WID': '',
      'CGDM': venue.id,
      'XSBH': '',
      for (final field in ['XH', 'XM', 'DWDM', 'DWDM_DISPLAY', 'SJH'])
        field: _text(applicant[field]),
      for (final field in [
        'CGMC',
        'CGWZ',
        'CGJS',
        'CGSX',
        'CGSX_DISPLAY',
        'CGLXRGH',
        'CGLXR',
        'CGLXFS',
      ])
        field: _text(place[field]),
      for (final field in ['HDLXDM', 'HDLXDM_DISPLAY', 'ZDLSGH', 'ZDLSGH_DISPLAY', 'ZDLSXM'])
        field: '',
    };
  }

  Future<List<ActivityVenueDepartment>> prepareBooking(ActivityVenue venue) async {
    await _formHeader(venue);
    return _departments();
  }

  Future<List<ActivityVenueDepartment>> _departments() async {
    _venues._checkOwner();
    final reply = await _venues.client.getRootAction(
      app: ActivityVenueService._app,
      appId: ActivityVenueService._appId,
      path: 'xsfw/code/0699c422-3c76-4092-8448-93e2fc8240af/SQBM.do',
    );
    _venues._checkOwner();
    final datas = reply['datas'];
    final code = datas is Map ? datas['code'] : null;
    final rows = code is Map ? code['rows'] : null;
    if (_text(reply['code']) != '0' ||
        rows is! List ||
        rows.isEmpty ||
        !rows.every((row) => row is Map<String, dynamic>)) {
      throw CampusRequestException.invalid;
    }
    final departments = <String, ActivityVenueDepartment>{};
    for (final row in rows.cast<Map<String, dynamic>>()) {
      final id = ActivityVenueService._requiredText(row, 'id');
      final name = ActivityVenueService._requiredText(row, 'name');
      final previous = departments[id];
      if (previous != null && previous.name != name) throw CampusRequestException.invalid;
      departments[id] = (id: id, name: name);
    }
    return List.unmodifiable(departments.values);
  }

  List<_VenueAttempt> _readAttempts() {
    try {
      final raw = _storage.readActivityVenueAttempts(_scope);
      if (raw == null) return [];
      final rows = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      return [
        for (final row in rows)
          (
            number: row['number'] as String,
            venue: row['venue'] as String,
            venueName: row['venueName'] as String?,
            day: row['day'] as String,
            slots: (row['slots'] as List).cast<String>().toSet(),
            phase: _ApplicationPhase.values.byName(row['phase'] as String),
          ),
      ];
    } catch (_) {
      _reject('本机暂时无法核对上次申请，请在校园网页中办理。');
    }
  }

  Map<String, Object?> _encodeAttempt(_VenueAttempt row) => {
        'number': row.number,
        'venue': row.venue,
        if (row.venueName != null) 'venueName': row.venueName,
        'day': row.day,
        'slots': row.slots.toList(),
        'phase': row.phase.name,
      };

  Future<void> _writeAttempts(List<_VenueAttempt> entries, {required String failureMessage}) async {
    _venues._checkOwner();
    final saved = entries.isEmpty
        ? await _storage.removeActivityVenueAttempts(_scope)
        : await _storage.writeActivityVenueAttempts(
            _scope,
            jsonEncode([for (final row in entries) _encodeAttempt(row)]),
          );
    _venues._checkOwner();
    if (!saved) _reject(failureMessage);
  }

  Future<void> _recordAttempt(_VenueAttempt attempt) async {
    _venues._checkOwner();
    final entries = [
      ..._recentAttempts().where((row) => row.number != attempt.number),
      attempt,
    ];
    await _writeAttempts(entries, failureMessage: '无法记录申请状态，请在校园网页中办理。');
  }

  Future<void> _removeAttempt(String number) async {
    _venues._checkOwner();
    final remaining = _recentAttempts().where((row) => row.number != number).toList();
    await _writeAttempts(remaining, failureMessage: '无法更新申请记录，请在校园网页中办理。');
  }

  Future<void> _markSubmitted(_VenueAttempt attempt) async {
    if (attempt.phase == _ApplicationPhase.submitted) return;
    final submitted = (
      number: attempt.number,
      venue: attempt.venue,
      venueName: attempt.venueName,
      day: attempt.day,
      slots: attempt.slots,
      phase: _ApplicationPhase.submitted,
    );
    try {
      await _recordAttempt(submitted);
    } catch (_) {
      // The school already confirmed the submission. An optional local update
      // must not turn that receipt into an ambiguous result.
      _venues._checkOwner();
    }
  }

  Future<EmapPageResult> _records(
    String model,
    String number, {
    int page = 1,
    bool skipMalformedRows = false,
  }) =>
      _venues._reservationRows(
        model,
        number: number,
        page: page,
        skipMalformedRows: skipMalformedRows,
      );

  Future<bool> _wasSubmitted(
    String number, {
    bool ignoreInactive = false,
  }) async {
    var scanned = 0;
    for (var page = 1; page <= _maxPages; page++) {
      final result = await _records(
        'wdyyjl',
        number,
        page: page,
        skipMalformedRows: true,
      );
      final matched = result.rows.any((row) {
        if (_text(row['SQBH']) != number) return false;
        if (!ignoreInactive) return true;
        final status = ActivityVenueService._plainText(row['SHZT_DISPLAY']);
        return !_inactiveStatus.hasMatch(status);
      });
      if (matched) return true;
      scanned += result.receivedRows;
      if (result.totalSize < 0) throw CampusRequestException.invalid;
      if (scanned >= result.totalSize) return false;
      if (result.receivedRows == 0) throw CampusRequestException.invalid;
    }
    throw CampusRequestException.invalid;
  }

  List<_VenueAttempt> _previous(ActivityVenue venue, DateTime date) =>
      _readAttempts().where((row) => row.venue == venue.id && row.day == _day(date)).toList();

  List<_VenueAttempt> _recentAttempts() {
    final campusNow = _venues._now().toUtc().add(const Duration(hours: 8));
    final earliest = _day(campusNow.subtract(_historyDays));
    return _readAttempts().where((row) => row.day.compareTo(earliest) >= 0).toList();
  }

  List<ActivityVenueApplication> recentApplications() {
    _venues._checkOwner();
    return [
      for (final attempt in _recentAttempts().reversed)
        if (attempt.phase != _ApplicationPhase.submitted)
          (
            number: attempt.number,
            day: attempt.day,
            venueId: attempt.venue,
            venueName: attempt.venueName,
          ),
    ];
  }

  Future<ActivityVenueApplicationStatus> checkApplication(String number) async {
    _venues._checkOwner();
    final attempt = _recentAttempts().where((row) => row.number == number).firstOrNull;
    if (attempt == null) _reject('本机没有这条申请记录，请在 Egate「我的借用」核对。');
    if (await _wasSubmitted(number)) {
      if (attempt.phase != _ApplicationPhase.submitted && !_inFlight.contains(_scope)) {
        await _markSubmitted(attempt);
      }
      return ActivityVenueApplicationStatus.submitted;
    }
    if (attempt.phase == _ApplicationPhase.submitted) {
      if (!_inFlight.contains(_scope)) {
        try {
          await _removeAttempt(attempt.number);
        } catch (_) {
          _venues._checkOwner();
        }
      }
      return ActivityVenueApplicationStatus.notFound;
    }
    if (attempt.phase == _ApplicationPhase.finalSubmission) {
      return ActivityVenueApplicationStatus.awaitingConfirmation;
    }
    final details = await _records('yysdmx', number);
    if (details.rows.any(
      (row) =>
          _text(row['SQBH']) == number &&
          _text(row['CGDM']) == attempt.venue &&
          _text(row['YYRQ']) == attempt.day,
    )) {
      return ActivityVenueApplicationStatus.detailSaved;
    }
    return ActivityVenueApplicationStatus.notFound;
  }

  Future<bool> _matchesDraft(_VenueAttempt attempt, ActivityVenueBookingInput input) async {
    final details = await _records('yysdmx', attempt.number);
    final slots = <String>{};
    if (details.rows.isEmpty) return false;
    if (details.totalSize >= 0 && details.totalSize != details.rows.length) return false;
    for (final row in details.rows) {
      if (_text(row['SQBH']) != attempt.number ||
          _text(row['CGDM']) != attempt.venue ||
          _text(row['YYRQ']) != attempt.day ||
          _text(row['SQBM']) != input.department ||
          _text(row['BMMC']) != input.otherDepartment.trim() ||
          num.tryParse(_text(row['HDRS'])) != input.people ||
          _text(row['SQLY']) != input.reason.trim()) {
        return false;
      }
      slots.addAll(_text(row['SDDM']).split(',').map((code) => code.trim()));
    }
    return slots.length == input.slots.length && slots.containsAll(input.slots);
  }

  static bool _sameSlots(Set<String> left, Set<String> right) =>
      left.length == right.length && left.containsAll(right);

  Future<ActivityVenueReceipt> submit(
    ActivityVenue venue,
    ActivityVenueBookingInput input,
  ) async {
    _venues._checkOwner();
    final other = input.otherDepartment.trim();
    final reason = input.reason.trim();
    if (input.slots.isEmpty || input.slots.any((id) => id.isEmpty || id.contains(','))) {
      _reject('请选择预约时段。');
    }
    if (input.people < 1 ||
        reason.isEmpty ||
        reason.length > 3000 ||
        other.length > 200 ||
        (input.department == '99' && other.isEmpty) ||
        (input.department != '99' && other.isNotEmpty)) {
      _reject('请核对申请部门、活动人数和申请理由。');
    }
    final scope = _scope;
    if (!_inFlight.add(scope)) _reject('本账号已有申请正在提交。');
    try {
      final day = _day(input.date);
      final overlapping =
          _previous(venue, input.date).where((row) => row.slots.any(input.slots.contains)).toList();
      final unresolved =
          overlapping.where((row) => row.phase != _ApplicationPhase.submitted).toList();
      final submittedOverlaps =
          overlapping.where((row) => row.phase == _ApplicationPhase.submitted).toList();
      if (unresolved.length > 1) {
        final prioritized = unresolved
                .where((row) => row.phase == _ApplicationPhase.finalSubmission)
                .firstOrNull ??
            unresolved.first;
        _pending(prioritized.number);
      }
      var attempt = unresolved.firstOrNull;
      if (attempt != null) {
        final previous = attempt;
        final sameSlots = _sameSlots(previous.slots, input.slots);
        try {
          if (previous.phase == _ApplicationPhase.finalSubmission) {
            if (!sameSlots) _pending(previous.number);
            if (await _wasSubmitted(previous.number)) {
              await _markSubmitted(previous);
              return (number: previous.number, existing: true);
            }
            _pending(previous.number);
          } else {
            if (await _wasSubmitted(previous.number)) {
              await _markSubmitted(previous);
              if (sameSlots) return (number: previous.number, existing: true);
              attempt = null;
            } else if (!sameSlots || !await _matchesDraft(previous, input)) {
              await _removeAttempt(previous.number);
              attempt = null;
            }
          }
        } on CampusRequestException {
          _venues._checkOwner();
          _pending(previous.number);
        }
      }

      if (attempt == null) {
        for (final previous in submittedOverlaps) {
          if (!_sameSlots(previous.slots, input.slots)) continue;
          try {
            if (await _wasSubmitted(previous.number, ignoreInactive: true)) {
              return (number: previous.number, existing: true);
            }
            await _removeAttempt(previous.number);
          } on CampusRequestException {
            _venues._checkOwner();
            _pending(previous.number);
          }
        }
      }

      final window = await _venues.loadDateWindow();
      if (day.compareTo(_day(window.first)) < 0 || day.compareTo(_day(window.last)) > 0) {
        _reject('该日期已超出学校允许的预约范围，请重新选择。');
      }
      final header = await _formHeader(venue);
      final departments = await _departments();
      final department = departments.where((item) => item.id == input.department).firstOrNull;
      if (department == null) _reject('请重新选择学校提供的申请部门。');

      final current = await _venues.loadSlots(venue.id, input.date);
      final available = {
        for (final slot in current)
          if (slot.available) slot.id,
      };
      if (!available.containsAll(input.slots)) {
        if (attempt != null) {
          _reject('原申请的部分时段已不可选，请在 Egate「我的借用」核对。');
        }
        _reject('部分所选时段已不可选，请刷新后重新选择。');
      }
      if (attempt == null) {
        final draft = await _row('zdscwid', 'MINE');
        final number = ActivityVenueService._requiredText(draft, 'WID');
        if (!RegExp(r'^[A-Za-z0-9_-]{1,90}$').hasMatch(number)) {
          throw CampusRequestException.invalid;
        }
        final draftAttempt = (
          number: number,
          venue: venue.id,
          venueName: venue.name,
          day: day,
          slots: input.slots,
          phase: _ApplicationPhase.detail,
        );
        attempt = draftAttempt;
        const save = 'T_XG_HDCG_XSSQ_MX_SAVE';
        var detailRecorded = false;
        Map<String, dynamic>? saveReply;
        try {
          saveReply = await _action(
            'modules/hdcgsq/$save.do',
            {
              save: jsonEncode({
                'WID': '',
                'CGDM': venue.id,
                'YYRQ': day,
                'YYRQ_DISPLAY': day,
                'SDDM': input.slots.join(','),
                'XQDM': '',
                'XQDM_DISPLAY': '',
                'SQBM': department.id,
                'SQBM_DISPLAY': department.name,
                'BMMC': other,
                'HDRS': input.people.toString(),
                'SQLY': reason,
                'SQBH': number,
                'PX': '',
              }),
            },
            beforeSubmission: () async {
              await _recordAttempt(draftAttempt);
              detailRecorded = true;
            },
          );
        } on CampusRequestException catch (error) {
          _venues._checkOwner();
          if (!detailRecorded) rethrow;
          if (error.kind == CampusErrorKind.rejected) {
            try {
              if (!await _wasSubmitted(attempt.number) && !await _matchesDraft(attempt, input)) {
                await _removeAttempt(attempt.number);
                rethrow;
              }
            } on CampusRequestException {
              _venues._checkOwner();
            }
          }
        }
        if (saveReply != null) {
          final saveCode = _text(saveReply['code']);
          if (saveCode.isNotEmpty && saveCode != '0') {
            try {
              if (await _wasSubmitted(attempt.number)) {
                await _markSubmitted(attempt);
                return (number: attempt.number, existing: true);
              }
              if (!await _matchesDraft(attempt, input)) {
                await _removeAttempt(attempt.number);
                _reject('学校未保存预约明细，请重试。');
              }
            } on CampusRequestException {
              _venues._checkOwner();
              _pending(attempt.number);
            }
          }
        }
        try {
          if (!await _matchesDraft(attempt, input)) _pending(attempt.number);
        } on CampusRequestException {
          _venues._checkOwner();
          _pending(attempt.number);
        }
      }

      final number = attempt.number;
      final finalAttempt = (
        number: number,
        venue: attempt.venue,
        venueName: venue.name,
        day: day,
        slots: attempt.slots,
        phase: _ApplicationPhase.finalSubmission,
      );
      var finalRecorded = false;
      late final Map<String, dynamic> reply;
      try {
        final now = _venues._now().toUtc().add(const Duration(hours: 8));
        reply = await _action(
          'studentApply/saveStudentApplyInfo.do',
          {
            'requestParamStr': jsonEncode({...header, 'SQBH': number, 'SQRQ': _day(now)}),
          },
          beforeSubmission: () async {
            await _recordAttempt(finalAttempt);
            finalRecorded = true;
          },
        );
      } on CampusRequestException {
        _venues._checkOwner();
        if (!finalRecorded) rethrow;
        _pending(number);
      }
      final status = _text(reply['code']);
      if (status.isNotEmpty && status != '0') _pending(number);
      final code = _text(reply['returnCode']);
      if (code == _success) {
        await _markSubmitted(finalAttempt);
        return (number: number, existing: false);
      }
      if (!RegExp(r'^#E[0-9]{12}$').hasMatch(code)) _pending(number);
      await _recordAttempt(attempt);
      final reasonText = ActivityVenueService._plainText(reply['description']);
      _reject(reasonText.isEmpty ? '学校未接受申请，可核对明细后重试。' : reasonText);
    } finally {
      _inFlight.remove(scope);
    }
  }
}
