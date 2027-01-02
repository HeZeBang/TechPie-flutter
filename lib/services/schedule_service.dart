import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/campus_identity.dart';
import '../models/course.dart';
import '../models/course_table.dart';
import '../models/custom_course.dart';
import '../models/graduate_schedule.dart';
import 'auth_service.dart';
import 'campus/campus_session.dart' hide CampusIdentity;
import 'campus/eams_client.dart';
import 'campus/eams_schedule_parser.dart';
import 'graduate_schedule_client.dart';
import 'http_client.dart';
import 'school_calendar_client.dart';
import 'session/session_tree.dart';
import 'storage_service.dart';
import 'third_party_auth_service.dart';

typedef _GraduateTerm = ({Map<String, CourseTable> tables, TermCalendar? calendar});
typedef _FetchContext = ({int accountRevision, String? idsSession});

typedef DailyScheduleTerm = ({
  String? id,
  CourseTable? table,
  TermCalendar? calendar,
  int weeks,
  bool graduate,
});

class ScheduleService extends ChangeNotifier {
  final StorageService _storage;
  final LoggingHttpClient _http;
  final ThirdPartyAuthService _tpAuth;

  SemesterInfo? _semesterInfo;
  CourseTable? _courseTable;
  TermCalendar? _termCalendar;
  String? _selectedSemesterId;
  bool _loading = false;
  String? _error;
  GraduateSchedule? _graduateSchedule;
  Map<String, CourseTable> _graduateTables = const {};
  String? _graduateScheme;
  String? _identityForAccount;
  String? _identityForSession;
  bool _identityResolved = false;
  Completer<void>? _fetchCompletion;
  Completer<void>? _semesterSelection;
  int? _fetchRevision;
  bool _graduateIdentity = false;
  String? _identityLabel;
  String? _identityWarning;
  String? _observedAccount;
  String? _observedIdsSession;
  int _accountRevision = 0;

  bool get isGraduate => _semesterInfo?.tableId == graduateTableId;
  bool get hasGraduateIdentity => _graduateIdentity;
  String? get identityLabel => _identityLabel;
  String? get identityWarning => _identityWarning;
  CampusScheduleSource get scheduleSource => _storage.scheduleSourceFor(_campusAccount());
  String? get _idsSession => _tpAuth.idsNode.cookieProvider?.cookies;
  bool get _identityIsCurrent => _identityResolved &&
      (scheduleSource != CampusScheduleSource.automatic || _identityForSession == _idsSession);

  Future<void> selectScheduleSource(CampusScheduleSource source) async {
    if (_loading) throw const FormatException('课表加载中，请稍后切换来源');
    final owner = _campusAccount();
    if (owner == null) throw const FormatException('请先绑定 CpDaily / IDS');
    final saved = _storage.setScheduleSource(owner, source);
    _identityForAccount = null;
    _identityForSession = null;
    _identityResolved = false;
    _graduateIdentity = source == CampusScheduleSource.graduate;
    _identityLabel = null;
    _identityWarning = null;
    _restoreCachedSchedule(source);
    _suppressAssignmentRefetch = true;
    notifyListeners();
    try {
      await saved;
      if (owner == _campusAccount()) await fetchAll();
    } finally {
      _suppressAssignmentRefetch = false;
      notifyListeners();
    }
  }

  Map<String, String> get graduateSchemes => _selectedSemesterId == null
      ? const {}
      : _graduateSchedule?.schemesFor(_selectedSemesterId!) ?? const {};
  String? get graduateScheme => _graduateScheme;
  List<Map<String, dynamic>> get graduateUnarranged => _selectedSemesterId == null
      ? const []
      : _graduateSchedule?.unarrangedFor(_selectedSemesterId!) ?? const [];
  List<Map<String, dynamic>> get graduateCancelled => _selectedSemesterId == null
      ? const []
      : _graduateSchedule?.cancelledFor(_selectedSemesterId!) ?? const [];
  // Delay exam refreshes until a changed timetable selection has finished
  // priming the stateful EAMS session.
  bool _suppressAssignmentRefetch = false;
  bool get suppressAssignmentRefetch => _suppressAssignmentRefetch;

  late final EamsClient eams;
  late final Dio _eamsTransport;
  String? _projectId;

  // Fallback used before the school calendar has been fetched at least once.
  static const _fallbackTotalWeeks = 25;

  SemesterInfo? get semesterInfo => _semesterInfo;
  CourseTable? get courseTable => _courseTable;

  String gridTitle(Course course) {
    final key = course.shortNameKey;
    if (key == null) return course.name;
    return _storage.courseShortName(_campusAccount(), key) ?? course.defaultShortName;
  }

  Future<void> setGridTitle(Course course, String value) async {
    final key = course.shortNameKey;
    if (key == null) return;
    final title = value.trim();
    await _storage.setCourseShortName(
      _campusAccount(),
      key,
      title.isEmpty || title == course.defaultShortName ? null : title,
    );
    notifyListeners();
  }

  /// All fetched courses, with the selected period grid for display.
  CourseTable? get fullCourseTable => _combineTables(_courseTable, _graduateTables);

  static CourseTable? _combineTables(
    CourseTable? table,
    Map<String, CourseTable> schemeTables,
  ) {
    if (table == null || schemeTables.length <= 1) return table;
    return CourseTable(
      periods: table.periods,
      courses: [for (final schemeTable in schemeTables.values) ...schemeTable.courses],
    );
  }

  /// Uses the school-provided current term for background work such as reminders.
  /// The selected term remains the default for views that follow the picker.
  DailyScheduleTerm dailyScheduleTerm({bool current = false}) {
    final id = current
        ? _validSemester(_semesterInfo?.defaultSemester ?? _selectedSemesterId)
        : _selectedSemesterId;
    if (id == null || id == _selectedSemesterId) {
      return (
        id: id,
        table: fullCourseTable,
        calendar: _termCalendar,
        weeks: totalWeeks,
        graduate: isGraduate,
      );
    }
    var calendar = termCalendarFor(id);
    var table = courseTableFor(id);
    Map<String, CourseTable> schemes = const {};
    if (_graduateSchedule case final snapshot?) {
      try {
        final term = _buildGraduateTerm(snapshot, id);
        schemes = term.tables;
        calendar = term.calendar;
        table = _combineTables(schemes[_schemeFor(snapshot, id)], schemes);
      } on FormatException {
        // Fall back to the timetable and calendar previously saved for this term.
      }
    }
    return (
      id: id,
      table: table,
      calendar: calendar,
      weeks: _lastGraduateWeek(schemes, _weeksOf(calendar)),
      graduate: isGraduate,
    );
  }

  TermCalendar? get termCalendar => _termCalendar;
  DateTime? get termBegin => _termCalendar?.termBegin;
  String? get selectedSemesterId => _selectedSemesterId;
  int get campusAccountRevision => _accountRevision;
  bool get loading => _loading;
  String? get error => _error;

  /// Calendar weeks in the selected semester, including an exam period after
  /// teaching ends. Falls back to a generous default until the calendar loads.
  int get totalWeeks => _lastGraduateWeek(_graduateTables, _calendarWeeks);

  int get _calendarWeeks => _weeksOf(_termCalendar);

  static int _weeksOf(TermCalendar? calendar) {
    if (calendar == null) return _fallbackTotalWeeks;
    final weeks = math.max(calendar.allTeachWeeks, calendar.allTermWeeks);
    return weeks > 0 ? weeks : _fallbackTotalWeeks;
  }

  static int _lastGraduateWeek(Map<String, CourseTable> tables, int minimum) => tables.values
      .expand((table) => table.courses)
      .fold<int>(minimum, (max, course) => math.max(max, course.weeks.length - 1));

  ScheduleService(
    this._storage,
    this._http,
    AuthService auth,
    this._tpAuth, {
    Dio? eamsTransport,
    Duration eamsInterval = const Duration(milliseconds: 1600),
    EamsRequestQueue? eamsQueue,
  }) {
    _eamsTransport =
        eamsTransport ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 20),
          ),
        );
    eams = EamsClient(
      CampusSession(
        Uri.https('eams.shanghaitech.edu.cn'),
        _eamsTransport,
        <T>(action) => _tpAuth.sessionTree.withCookie<T>(_tpAuth.eamsNode, (cp) async {
          final revision = _accountRevision;
          final session = _idsSession;
          _checkUndergraduate(revision, session);
          final result = await action(cp);
          _checkUndergraduate(revision, session);
          return result;
        }),
        // A local IDS binding alone has always supported timetable access.
        () => (user: auth.session?.userId ?? '', ids: _campusAccount()),
      ),
      minInterval: eamsInterval,
      queue: eamsQueue,
    );
    _observedAccount = _campusAccount();
    _observedIdsSession = _idsSession;
    // Passkey replacement suppresses facade notifications until persistence
    // finishes. Observe the IDS node so old timetable requests expire at once.
    _tpAuth.idsNode.addListener(_onCampusChanged);
  }

  void _onCampusChanged() {
    final account = _campusAccount();
    final session = _idsSession;
    final accountChanged = account != _observedAccount;
    final sessionChanged = session != _observedIdsSession;
    _observedIdsSession = session;
    if (accountChanged) {
      _observedAccount = account;
      _accountRevision++;
      _projectId = null;
      eams.session.reset();
      _identityForAccount = null;
      _identityForSession = null;
      _identityResolved = false;
      _graduateIdentity = false;
      _identityLabel = null;
      _identityWarning = null;
      _clearSchedule();
      notifyListeners();
    }
    // Failure notifications and clearing a cookie supply no usable session.
    if (account != null && (accountChanged || (sessionChanged && session != null))) {
      requestFetch();
    }
  }

  _FetchContext? _lastFetch;
  _FetchContext get _fetchContext => (accountRevision: _accountRevision, idsSession: _idsSession);
  Timer? _pendingFetch;

  String? _campusAccount() {
    final account = _tpAuth.idsNode.account;
    if (account == null) return null;
    return '${account.sid}|${account.account}';
  }

  bool _needsFetch({required bool retry, bool reminderPrefetch = false}) {
    if (!_hasIdsBinding) return false;
    final previous = _lastFetch;
    if (previous == null || previous.accountRevision != _accountRevision) return true;
    if (retry && _error != null) return true;
    if (!isGraduate && _semesterInfo != null && _termCalendar == null) return true;
    final reminderTerm = reminderPrefetch ? _otherReminderTerm : null;
    if (reminderTerm != null &&
        (courseTableFor(reminderTerm) == null || termCalendarFor(reminderTerm) == null)) {
      return true;
    }
    return previous.idsSession != _idsSession &&
        (scheduleSource == CampusScheduleSource.automatic ||
            _loading ||
            _semesterInfo == null ||
            _error != null);
  }

  String? get _otherReminderTerm {
    final info = _semesterInfo;
    final current = info == null ? null : _validSemester(info.defaultSemester);
    if (!_storage.classRemindersEnabled ||
        isGraduate ||
        current == null ||
        current.isEmpty ||
        current == _selectedSemesterId) {
      return null;
    }
    return current;
  }

  /// Combine boot and binding notifications for the same IDS account and
  /// session. A failed renewal still notifies listeners, with the same session.
  void requestFetch({bool force = false}) {
    final retry = force && !_loading;
    // A round already in progress may have passed reminder prefetch, or may
    // not have discovered the current semester yet. Re-evaluate after it.
    final reminderPrefetch = force && _storage.classRemindersEnabled;
    if (!_needsFetch(retry: retry, reminderPrefetch: reminderPrefetch) &&
        !(_loading && reminderPrefetch)) {
      return;
    }

    _pendingFetch?.cancel();
    _pendingFetch = Timer(const Duration(milliseconds: 600), () async {
      // Let an in-flight round finish before deciding whether it covered the
      // account and session that triggered this refresh.
      final timer = _pendingFetch;
      final active = _fetchCompletion;
      if (active != null) await active.future;
      if (_pendingFetch != timer) return;
      _pendingFetch = null;
      if (_needsFetch(retry: retry, reminderPrefetch: reminderPrefetch)) {
        await fetchAll();
      }
    });
  }

  int currentWeek() {
    final begin = termBegin;
    if (begin == null) return 1;
    final diff = DateTime.now().difference(begin).inDays;
    if (diff < 0) return 1;
    return ((diff ~/ 7) + 1).clamp(1, totalWeeks).toInt();
  }

  /// Whether "today" actually falls within the selected semester — false
  /// before the calendar has loaded, before the term begins, or after its
  /// last calendar week. Callers should hide "this week"/"today" indicators
  /// when this is false, since there is no meaningful "current week".
  bool get isTodayInTerm {
    final begin = termBegin;
    if (begin == null) return false;
    final diff = DateTime.now().difference(begin).inDays;
    if (diff < 0) return false;
    final week = (diff ~/ 7) + 1;
    return week <= _calendarWeeks;
  }

  bool get _hasIdsBinding => _tpAuth.hasIdsBinding;

  // Include the owner since a semester ID can be shared by several accounts.
  final _customCourses = <(String?, String), List<CustomCourse>>{};

  List<CustomCourse> get customCourses => customCoursesFor(_selectedSemesterId);

  CourseTable? courseTableForWatch(String watchOwner) {
    final id = _selectedSemesterId;
    if (id == null) return null;
    return _storage.loadCourseTable(id, owner: _campusAccount(), watchOwner: watchOwner);
  }

  Future<void> adoptLegacyCourseTable(String watchOwner) async {
    final id = _selectedSemesterId;
    if (id != null && _courseTable != null && !_loading) {
      await _storage.adoptLegacyCourseTable(id, _campusAccount(), watchOwner);
    }
  }

  CourseTable? courseTableFor(String? semesterId) {
    if (semesterId == null) return null;
    return semesterId == _selectedSemesterId
        ? _courseTable
        : _storage.loadCourseTable(semesterId, owner: _campusAccount());
  }

  TermCalendar? termCalendarFor(String? semesterId) {
    if (semesterId == null) return null;
    return semesterId == _selectedSemesterId
        ? _termCalendar
        : _storage.loadTermCalendar(semesterId);
  }

  List<CustomCourse> customCoursesFor(String? semesterId) {
    if (semesterId == null) return const [];
    final owner = _campusAccount();
    return _customCourses.putIfAbsent(
      (owner, semesterId),
      () => List.unmodifiable(_storage.loadCustomCourses(semesterId, owner: owner)),
    );
  }

  Future<void> _saveCustomCourses(
    String semesterId,
    List<CustomCourse> courses,
    String? owner,
  ) async {
    try {
      await _storage.saveCustomCourses(semesterId, courses, owner: owner);
    } finally {
      _customCourses.remove((owner, semesterId));
    }
  }

  CustomCourse? findCustomCourse(String id) =>
      customCourses.where((course) => course.id == id).firstOrNull;

  /// Adds [course], or replaces the session sharing its id. A session moved to
  /// another semester is dropped from the old one in the same step.
  Future<void> saveCustomCourse(
    String semesterId,
    CustomCourse course, {
    List<Period>? periods,
  }) async {
    final owner = _campusAccount();
    final previous = course.semesterId;
    final courses = [..._storage.loadCustomCourses(semesterId, owner: owner)];
    final index = courses.indexWhere((existing) => existing.id == course.id);
    var stored = course.copyWith(semesterId: semesterId);
    if (semesterId.startsWith(graduateSemesterPrefix) && stored.usesPeriods) {
      final grid = periods ?? courseTableFor(semesterId)?.periods.map((p) => p.toPeriod()).toList();
      if (grid != null) stored = stored.withFixedTime(grid);
    }
    if (index < 0) {
      courses.add(stored);
    } else {
      courses[index] = stored;
    }
    await _saveCustomCourses(semesterId, courses, owner);
    if (previous.isNotEmpty && previous != semesterId) {
      await _removeCustomCourse(previous, course.id, owner);
    }
    notifyListeners();
  }

  Future<void> deleteCustomCourse(String semesterId, String id) async {
    await _removeCustomCourse(semesterId, id, _campusAccount());
    notifyListeners();
  }

  Future<void> _removeCustomCourse(String semesterId, String id, String? owner) =>
      _saveCustomCourses(
        semesterId,
        _storage
            .loadCustomCourses(semesterId, owner: owner)
            .where((course) => course.id != id)
            .toList(),
        owner,
      );

  Future<void> loadCachedData() async {
    if (_campusAccount() == null) await _storage.clearGraduateScheduleCache();
    _restoreCachedSchedule(scheduleSource, onStartup: true);
    final selected = _selectedSemesterId;
    if (selected != null && _storage.selectedSemester != selected) {
      await _storage.setSelectedSemester(selected);
    }
    notifyListeners();
  }

  void _clearSchedule() {
    _customCourses.clear();
    _semesterInfo = null;
    _selectedSemesterId = null;
    _courseTable = null;
    _termCalendar = null;
    _graduateSchedule = null;
    _graduateTables = const {};
    _graduateScheme = null;
    _error = null;
  }

  /// Clear in-memory timetable state and abort any pending/in-flight fetch on
  /// primary-account logout so widgets never re-publish a signed-out user's
  /// schedule on the next app resume.
  void clearOnLogout() {
    _pendingFetch?.cancel();
    _pendingFetch = null;
    _accountRevision++;
    _projectId = null;
    eams.session.reset();
    _identityForAccount = null;
    _identityForSession = null;
    _identityResolved = false;
    _graduateIdentity = false;
    _identityLabel = null;
    _identityWarning = null;
    _lastFetch = null;
    _clearSchedule();
    notifyListeners();
  }

  void _restoreCachedSchedule(CampusScheduleSource source, {bool onStartup = false}) {
    _clearSchedule();
    final owner = _campusAccount();
    final saved = _storage.loadSemesters();
    final kind = switch (source) {
      CampusScheduleSource.graduate => CampusStudentKind.graduate,
      CampusScheduleSource.undergraduate => CampusStudentKind.undergraduate,
      CampusScheduleSource.automatic => owner == null ? null : _storage.loadCampusIdentity(owner)?.kind,
    };
    // A fresh switch to automatic must wait for IDS when no identity is cached.
    // On boot, older installations can still display their last timetable.
    if (!onStartup && kind == null) return;
    final graduate = kind == null ? saved?.info.tableId == graduateTableId : kind == CampusStudentKind.graduate;
    if (graduate) {
      if (owner == null || _storage.graduateScheduleOwner != owner) return;
      _graduateSchedule = _storage.loadGraduateSchedule();
      _semesterInfo = _graduateSchedule?.semesterInfo;
      if (_semesterInfo == null) return;
    } else {
      if (saved != null &&
          (saved.info.tableId == graduateTableId || (saved.owner != null && saved.owner != owner))) {
        return;
      }
      _semesterInfo = saved?.info;
    }
    final cachedId = _storage.selectedSemester;
    // Older undergraduate caches may contain just a selected term and its calendar.
    if (_semesterInfo == null && (!onStartup || cachedId?.startsWith(graduateSemesterPrefix) != false)) {
      return;
    }
    final id = _validSemester(cachedId);
    if (id == null) return;
    _selectedSemesterId = id;
    _courseTable = _storage.loadCourseTable(id, owner: owner);
    _termCalendar = _storage.loadTermCalendar(id);
    if (_graduateSchedule case final snapshot?) {
      try {
        _applyGraduateTerm(_buildGraduateTerm(snapshot, id), _schemeFor(snapshot, id));
      } on FormatException {
        _error = '研究生课表日期缓存需要刷新';
      }
    }
  }

  String? _validSemester(String? selected) {
    final normalized = selected?.trim();
    final info = _semesterInfo;
    if (info == null) {
      return normalized != null && normalized.isNotEmpty ? normalized : null;
    }
    bool contains(String? id) =>
        id != null &&
        id.isNotEmpty &&
        info.semesters.values.any((terms) => terms.containsValue(id));
    if (contains(normalized)) return normalized;
    if (contains(info.defaultSemester)) return info.defaultSemester;
    final inferred = EamsScheduleParser.inferDefaultSemester(info.semesters);
    return inferred.isNotEmpty ? inferred : null;
  }

  /// Both exam systems must wait for the same IDS decision as the timetable.
  Future<CampusStudentKind?> examStudentKind() async {
    if (!_hasIdsBinding) return null;
    final revision = _accountRevision;
    final active = _fetchCompletion;
    if (active != null) {
      await active.future;
    } else if (scheduleSource == CampusScheduleSource.automatic && !_identityIsCurrent) {
      await fetchAll();
    }
    if (revision != _accountRevision) return null;
    return switch (scheduleSource) {
      CampusScheduleSource.undergraduate => CampusStudentKind.undergraduate,
      CampusScheduleSource.graduate => CampusStudentKind.graduate,
      CampusScheduleSource.automatic when _idsSession == null || !_identityIsCurrent => null,
      CampusScheduleSource.automatic =>
        _graduateIdentity ? CampusStudentKind.graduate : CampusStudentKind.undergraduate,
    };
  }

  Future<({GraduateScheduleClient client, String session})?> graduateExamClient(
    String semesterId,
  ) async {
    final revision = _accountRevision;
    final school = await _graduateClient();
    // A renewal may have changed the IDS principal while acquiring the cookie.
    if (await examStudentKind() != CampusStudentKind.graduate ||
        revision != _accountRevision ||
        school.session != _idsSession ||
        semesterId != _selectedSemesterId) {
      return null;
    }
    return school;
  }

  Future<void> fetchAll() async {
    final revision = _accountRevision;
    if (_loading) {
      final coversCurrentAccount = _fetchRevision == revision;
      await _fetchCompletion?.future;
      if (!coversCurrentAccount && revision == _accountRevision) await fetchAll();
      return;
    }
    if (!_hasIdsBinding) return;
    _pendingFetch?.cancel();
    _pendingFetch = null;
    _lastFetch = _fetchContext;
    final completion = _fetchCompletion = Completer<void>();
    _fetchRevision = revision;
    _loading = true;
    _error = null;
    _identityWarning = null;
    notifyListeners();

    try {
      if (await _fetchGraduateIfEligible() || revision != _accountRevision) return;
      await fetchSemesters();
      if (revision != _accountRevision || !_identityIsCurrent) return;
      _selectedSemesterId = _validSemester(_selectedSemesterId);
      if (_otherReminderTerm case final current?) {
        try {
          await Future.wait([
            fetchCourseTable(current, cacheOnly: true),
            _fetchTermBeginForSemester(current, cacheOnly: true),
          ]);
        } catch (_) {
          // Continue loading the visible timetable if the reminder cache fails.
        }
        if (revision != _accountRevision || !_identityIsCurrent) return;
      }
      if (_selectedSemesterId != null) {
        if (_storage.selectedSemester != _selectedSemesterId) {
          await _storage.setSelectedSemester(_selectedSemesterId!);
          if (revision != _accountRevision || !_identityIsCurrent) return;
        }
        await Future.wait([
          fetchCourseTable(_selectedSemesterId!),
          _fetchTermBeginForSemester(_selectedSemesterId!),
        ]);
      }
    } catch (e) {
      if (revision == _accountRevision) _error = e.toString();
    } finally {
      _loading = false;
      if (revision == _accountRevision && _error == null && _identityIsCurrent) {
        _lastFetch = _fetchContext;
      }
      _fetchCompletion = null;
      _fetchRevision = null;
      completion.complete();
      notifyListeners();
    }
  }

  Future<({GraduateScheduleClient client, String session})> _graduateClient() async {
    final revision = _accountRevision;
    final cookie = await _tpAuth.sessionTree.freshCookie(_tpAuth.idsNode);
    if (cookie == null) throw const FormatException('IDS 学校会话暂时不可用，请刷新 IDS 绑定');
    // This fetch already uses the session reported by the renewal notification.
    if (revision == _accountRevision && cookie.cookies == _idsSession) _lastFetch = _fetchContext;
    final tgc = RegExp(r'(?:^|;)\s*CASTGC=([^;]*)').firstMatch(cookie.cookies)?.group(1) ??
        _tpAuth.idsNode.rawFields['tgc'] as String? ?? '';
    return (client: GraduateScheduleClient(_http, tgc), session: cookie.cookies);
  }

  /// Resolve the current IDS principal before touching either academic system.
  /// A failed graduate application is never evidence of undergraduate identity.
  Future<bool> _fetchGraduateIfEligible() async {
    final account = _campusAccount();
    if (account == null) return false;
    final revision = _accountRevision;
    late final client = _graduateClient();
    final source = scheduleSource;
    if (source != CampusScheduleSource.automatic) {
      _graduateIdentity = source == CampusScheduleSource.graduate;
      _identityLabel = _graduateIdentity ? '手动选择研究生课表' : '手动选择本科课表';
      _identityForAccount = account;
      _identityForSession = _idsSession;
    } else {
      var session = _idsSession;
      try {
        final school = await client;
        session = school.session;
        if (revision != _accountRevision || session != _idsSession) return true;
        if (_identityForAccount != account || !_identityIsCurrent) {
          _identityResolved = false;
          final identity = await school.client.identity(_tpAuth.idsStudentId);
          if (revision != _accountRevision || session != _idsSession) return true;
          if (identity.kind == CampusStudentKind.unknown) {
            throw const CampusIdentityConflict('IDS 未返回可识别的本研身份，请手动选择课表来源');
          }
          _graduateIdentity = identity.kind == CampusStudentKind.graduate;
          _identityLabel = 'IDS：${identity.categoryName}';
          _identityWarning = null;
          _identityForAccount = account;
          _identityForSession = session;
          await _storage.saveCampusIdentity(account, identity);
        }
      } catch (error) {
        if (revision != _accountRevision || session != _idsSession) return true;
        _identityResolved = false;
        _identityForAccount = null;
        if (error is CampusIdentityConflict) {
          await _storage.clearCampusIdentity();
          if (revision != _accountRevision || session != _idsSession) return true;
        }
        final cached = _storage.loadCampusIdentity(account);
        if (error is CampusIdentityConflict ||
            cached == null ||
            cached.kind == CampusStudentKind.unknown) {
          throw FormatException('身份识别失败：${_schoolError(error)}；可手动选择课表来源');
        }
        _graduateIdentity = cached.kind == CampusStudentKind.graduate;
        _identityLabel = 'IDS 已缓存身份：${cached.categoryName}';
        _identityWarning = 'IDS 身份暂时无法刷新，沿用此账号已确认的身份';
        _identityForSession = session;
      }
    }
    if (revision != _accountRevision ||
        (source == CampusScheduleSource.automatic && _identityForSession != _idsSession)) {
      return true;
    }
    _identityResolved = true;
    if (_semesterInfo == null || isGraduate != _graduateIdentity) {
      _restoreCachedSchedule(
        _graduateIdentity ? CampusScheduleSource.graduate : CampusScheduleSource.undergraduate,
      );
      notifyListeners();
    }
    if (!_graduateIdentity) return false;
    // Public info supplies the official current term, including empty terms.
    // A broken optional configuration endpoint must not discard an otherwise valid
    // timetable. Prefer its term labels only when the metadata is available.
    Map<String, dynamic> public = const {};
    try {
      public = await (await client).client.publicInfo();
    } catch (error) {
      if (revision != _accountRevision || !_identityIsCurrent) return true;
      final warning = '学期配置暂时不可用：${_schoolError(error)}；按课表中的学期显示';
      _identityWarning = [_identityWarning, warning].whereType<String>().join('；');
    }
    if (revision != _accountRevision || !_identityIsCurrent) return true;
    final Map<String, dynamic> raw;
    try {
      raw = await (await client).client.timetable();
    } catch (error) {
      throw FormatException('研究生课表获取失败：${_schoolError(error)}');
    }
    if (revision != _accountRevision || !_identityIsCurrent) return true;
    final current = public['lcxxMap'];
    final snapshot = GraduateSchedule.fromJson({
      ...raw,
      if (current is Map) 'currentTerm': current['XNXQDM'],
      if (current is Map) 'currentTermName': current['XNXQMC'],
    });
    final info = snapshot.semesterInfo;
    final ids = info.semesters.values.expand((terms) => terms.values);
    final semester =
        ids.contains(_selectedSemesterId) ? _selectedSemesterId! : info.defaultSemester;
    final scheme = _schemeFor(snapshot, semester);
    final term = _buildGraduateTerm(snapshot, semester);
    // Parse before committing anything, so malformed responses retain the last
    // good timetable rather than caching an empty success.
    _graduateSchedule = snapshot;
    _semesterInfo = info;
    _selectedSemesterId = semester;
    _applyGraduateTerm(term, scheme);
    await _storage.saveGraduateSchedule(account, snapshot);
    if (revision != _accountRevision || !_identityIsCurrent) return true;
    await _storage.setSelectedSemester(semester);
    if (revision != _accountRevision || !_identityIsCurrent) return true;
    await _saveGraduateTerm(semester, term, scheme);
    return true;
  }

  String _schoolError(Object error) {
    if (error is FormatException) return error.message;
    if (error is TimeoutException) return '查询超时，请检查网络或稍后重试';
    return '网络请求失败（${error.runtimeType}），请检查学校会话和连接';
  }

  String _schemeFor(GraduateSchedule snapshot, String semesterId) {
    final saved = _storage.graduateSchemeFor(semesterId);
    return saved != null && snapshot.schemesFor(semesterId).containsKey(saved)
        ? saved
        : snapshot.defaultScheme(semesterId);
  }

  _GraduateTerm _buildGraduateTerm(GraduateSchedule snapshot, String semester) {
    final date =
        snapshot.firstMondayFor(semester) ?? _storage.loadTermCalendar(semester)?.termBegin;
    final tables = {
      for (final scheme in snapshot.schemesFor(semester).keys)
        scheme: snapshot.tableFor(semester, scheme, firstMonday: date),
    };
    if (date == null) return (tables: tables, calendar: null);
    final published = snapshot.publishedCalendarFor(semester);
    final weeks = published?.termWeeks ?? _lastGraduateWeek(tables, _fallbackTotalWeeks);
    final calendar = TermCalendar(
      code: 200,
      schoolYearTerm: semester,
      termBegin: date,
      snapshotDate: null,
      snapshotWeekOfTerm: null,
      allTeachWeeks: published?.teachingWeeks ?? weeks,
      allTermWeeks: weeks,
      amClasses: 0,
      pmClasses: 0,
      eveClasses: 0,
    );
    return (tables: tables, calendar: calendar);
  }

  void _applyGraduateTerm(_GraduateTerm term, String scheme) {
    _graduateTables = term.tables;
    _termCalendar = term.calendar;
    _graduateScheme = scheme;
    _courseTable = term.tables[scheme]!;
  }

  Future<void> _saveGraduateTerm(String semester, _GraduateTerm term, String scheme) async {
    final revision = _accountRevision;
    final owner = _campusAccount();
    final session = _idsSession;
    if (term.calendar case final calendar?) {
      await _storage.saveTermCalendar(semester, calendar);
      if (revision != _accountRevision || session != _idsSession) return;
    }
    await _storage.saveCourseTable(semester, term.tables[scheme]!, owner: owner);
    if (revision == _accountRevision && session == _idsSession) notifyListeners();
  }

  Future<void> selectGraduateScheme(String scheme) async {
    final semester = _selectedSemesterId;
    final table = _graduateTables[scheme];
    if (semester == null || table == null || scheme == _graduateScheme) return;
    final revision = _accountRevision;
    final owner = _campusAccount();
    // Older records have only period numbers. Preserve their current clock
    // times before the selected grid changes.
    final courses = customCourses;
    if (courses.any((course) => course.usesPeriods)) {
      final periods = _courseTable!.periods.map((p) => p.toPeriod()).toList();
      await _saveCustomCourses(
        semester,
        courses.map((course) => course.withFixedTime(periods)).toList(),
        owner,
      );
      if (revision != _accountRevision || semester != _selectedSemesterId) return;
    }
    _graduateScheme = scheme;
    _courseTable = table;
    await _storage.setGraduateScheme(semester, scheme);
    if (revision != _accountRevision) return;
    await _storage.saveCourseTable(semester, table, owner: owner);
    if (revision != _accountRevision) return;
    notifyListeners();
  }

  Future<({ScheduleEntry entry, String html})> undergraduateEntry() async {
    var page = await eams.getHtml('/eams/courseTableForStd.action');
    try {
      return (entry: EamsScheduleParser.entry(page), html: page);
    } on FormatException {
      // A freshly minted EAMS session can return its shell until home is visited.
      await eams.getHtml('/eams/home.action');
      page = await eams.getHtml('/eams/courseTableForStd.action');
      return (entry: EamsScheduleParser.entry(page), html: page);
    }
  }

  Future<void> fetchSemesters() async {
    final owner = _campusAccount();
    final revision = _accountRevision;
    final session = _idsSession;
    final page = await undergraduateEntry();
    final entry = page.entry;
    _checkUndergraduate(revision, session);
    final tag = RegExp(r'''id=["']semesterBar([a-zA-Z0-9_]+)["']''').firstMatch(page.html)?[1];
    final source = await eams.postForm(
      '/eams/dataQuery.action',
      tag == null || entry.semester.isEmpty
          ? {'dataType': 'semester'}
          : {
              'tagId': 'semesterBar${tag}Semester',
              'dataType': 'semesterCalendar',
              'value': entry.semester,
              'empty': 'false',
            },
    );
    _checkUndergraduate(revision, session);
    _semesterInfo = EamsScheduleParser.semesters(entry, source);
    _projectId = entry.project;
    await _storage.saveSemesters(_semesterInfo!, owner: owner);
    notifyListeners();
  }

  Future<void> fetchCourseTable(String semesterId, {bool cacheOnly = false}) async {
    if (semesterId.startsWith(graduateSemesterPrefix)) {
      final snapshot = _graduateSchedule;
      if (snapshot == null) throw const FormatException('请先刷新研究生课表');
      final scheme = _schemeFor(snapshot, semesterId);
      final term = _buildGraduateTerm(snapshot, semesterId);
      _applyGraduateTerm(term, scheme);
      await _saveGraduateTerm(semesterId, term, scheme);
      return;
    }
    final owner = _campusAccount();
    final revision = _accountRevision;
    final session = _idsSession;
    // Older caches store a setting kind in tableId. Re-read the entry before
    // using any cached timetable id with the direct endpoint.
    if (_projectId == null) await fetchSemesters();
    _checkUndergraduate(revision, session);
    final source = await eams.postForm('/eams/courseTableForStd!courseTable.action', {
      'ignoreHead': '1',
      'setting.kind': 'std',
      'startWeek': '',
      'semester.id': semesterId,
      'ids': _semesterInfo!.tableId,
      'project.id': _projectId!,
      'tutorRedirectstudentId': _semesterInfo!.tableId,
    });
    _checkUndergraduate(revision, session);
    if (!cacheOnly && semesterId != _selectedSemesterId) return;
    final table = EamsScheduleParser.timetable(source);
    if (!cacheOnly) _courseTable = table;
    await _storage.saveCourseTable(semesterId, table, owner: owner);
    if (!cacheOnly) notifyListeners();
  }

  Future<void> _fetchTermBeginForSemester(
    String semesterId, {
    bool cacheOnly = false,
  }) async {
    // Try to find the year and semester number from semesterInfo
    if (_semesterInfo == null) return;

    String? year;
    String? semNum;
    for (final yearEntry in _semesterInfo!.semesters.entries) {
      for (final semEntry in yearEntry.value.entries) {
        if (semEntry.value == semesterId) {
          // yearEntry.key is like "2024-2025"
          year = yearEntry.key.split('-').first;
          // rank 0/1/2 (秋/春/暑) -> the term number the backend expects (1/2/3);
          // unrecognized term keys fall back to spring (2).
          final rank = semesterTermRank(semEntry.key);
          semNum = rank < kSemesterTermNames.length ? (rank + 1).toString() : '2';
          break;
        }
      }
      if (year != null) break;
    }

    if (year == null || semNum == null) return;
    await fetchTermBegin(year, semNum, semesterId, cacheOnly: cacheOnly);
  }

  Future<void> fetchTermBegin(
    String year,
    String semester,
    String cacheKey, {
    bool cacheOnly = false,
  }) async {
    final revision = _accountRevision;
    final automatic = scheduleSource == CampusScheduleSource.automatic;
    const changedSession = FormatException('IDS 会话不可用或已变更，请刷新课表');

    void checkIdentity() {
      if (revision != _accountRevision) throw StateError('学校账号已切换');
      if (automatic && (!_identityIsCurrent || _graduateIdentity || _idsSession == null)) {
        throw changedSession;
      }
    }

    checkIdentity();
    String? requestSession;
    final calendar = await _tpAuth.sessionTree.withCookie<TermCalendar?>(
      _tpAuth.idsNode,
      (cp) async {
        checkIdentity();
        final session = requestSession = _idsSession;
        final tgc = RegExp(r'(?:^|;)\s*CASTGC=([^;]*)').firstMatch(cp.cookies)?.group(1) ??
            _tpAuth.idsNode.rawFields['tgc'] as String? ??
            '';
        final result = await SchoolCalendarClient(_http, tgc).fetchTermCalendar(
          year: year,
          semester: semester,
        );
        checkIdentity();
        if (session != _idsSession) throw changedSession;
        return CookieAction(result.calendar, expired: result.sessionExpired);
      },
    );
    checkIdentity();
    if (requestSession != _idsSession) throw changedSession;
    if (calendar == null) {
      throw const FormatException('校历登录会话已失效，请刷新 IDS 绑定后重试');
    }
    if (!cacheOnly && _selectedSemesterId != null && cacheKey != _selectedSemesterId) return;
    if (!cacheOnly) _termCalendar = calendar;
    await _storage.saveTermCalendar(cacheKey, calendar);
    if (!cacheOnly) notifyListeners();
  }

  Future<void> selectSemester(String semesterId) async {
    final revision = _accountRevision;
    final previous = _semesterSelection;
    final selection = _semesterSelection = Completer<void>();
    bool isCurrent() => revision == _accountRevision && identical(selection, _semesterSelection);

    try {
      // Keep writes and EAMS requests in order, including selections submitted
      // while an earlier preference write is still pending.
      if (previous != null) await previous.future;
      while (isCurrent() && _fetchCompletion != null) {
        await _fetchCompletion!.future;
      }
      if (!isCurrent() ||
          (_selectedSemesterId == semesterId && _storage.selectedSemester == semesterId)) {
        return;
      }
      await _applySemesterSelection(semesterId, revision, isCurrent);
    } finally {
      if (identical(selection, _semesterSelection)) _semesterSelection = null;
      selection.complete();
    }
  }

  Future<void> _applySemesterSelection(
    String semesterId,
    int revision,
    bool Function() isCurrent,
  ) async {
    final completion = _fetchCompletion = Completer<void>();
    _fetchRevision = revision;
    _loading = true;
    // EAMS exams must wait until the course-table request has primed the session.
    _suppressAssignmentRefetch = true;
    var published = false;
    var bootstrap = false;
    try {
      if (_storage.selectedSemester != semesterId) {
        await _storage.setSelectedSemester(semesterId);
      }
      if (!isCurrent() || _selectedSemesterId == semesterId) return;

      _selectedSemesterId = semesterId;
      _courseTable = _storage.loadCourseTable(semesterId, owner: _campusAccount());
      _termCalendar = _storage.loadTermCalendar(semesterId);
      _graduateTables = const {};
      _error = null;
      published = true;
      if (!_hasIdsBinding) return;

      final graduate = semesterId.startsWith(graduateSemesterPrefix);
      bootstrap =
          !graduate && scheduleSource == CampusScheduleSource.automatic && !_identityIsCurrent;
      if (bootstrap) return;

      notifyListeners();
      await Future.wait([
        fetchCourseTable(semesterId),
        if (!graduate) _fetchTermBeginForSemester(semesterId),
      ]);
    } catch (error) {
      if (!published) rethrow;
      if (revision == _accountRevision) _error = error.toString();
    } finally {
      _loading = false;
      _fetchCompletion = null;
      _fetchRevision = null;
      completion.complete();
      try {
        if (bootstrap) await fetchAll();
      } finally {
        _suppressAssignmentRefetch = false;
        if (published || revision != _accountRevision) notifyListeners();
      }
    }
  }

  /// EAMS can renew the IDS parent while acquiring or retrying a cookie.
  /// A new IDS session in automatic mode must first go through classification.
  void _checkUndergraduate(int revision, String? session) {
    if (revision != _accountRevision) throw StateError('学校账号已切换');
    if (session != _idsSession ||
        scheduleSource == CampusScheduleSource.graduate ||
        (scheduleSource == CampusScheduleSource.automatic &&
            (!_identityIsCurrent || _graduateIdentity || session == null))) {
      throw const FormatException('IDS 会话不可用或已变更，请刷新课表');
    }
  }

  @override
  void dispose() {
    _pendingFetch?.cancel();
    _pendingFetch = null;
    _tpAuth.idsNode.removeListener(_onCampusChanged);
    eams.session.reset();
    _eamsTransport.close(force: true);
    super.dispose();
  }
}
