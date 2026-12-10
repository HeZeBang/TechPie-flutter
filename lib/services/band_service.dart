import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/assignment.dart';
import '../models/course.dart';
import '../models/custom_course.dart';
import '../utils/platform.dart';
import '../utils/today_courses.dart';
import 'assignment_service.dart';
import 'schedule_service.dart';

/// 手机端小米手环通信状态（经小米运动健康穿戴服务中转）。
class BandService extends ChangeNotifier {
  BandService({
    MethodChannel? method,
    EventChannel? events,
    Duration timeout = const Duration(seconds: 12),
    Duration permissionTimeout = const Duration(seconds: 125),
  })  : _method = method ?? const MethodChannel('techpie/band'),
        _events = events ?? const EventChannel('techpie/band_events'),
        _timeout = timeout,
        _permissionTimeout = permissionTimeout;

  static final BandService instance = BandService();

  final MethodChannel _method;
  final EventChannel _events;
  final Duration _timeout;
  final Duration _permissionTimeout;
  StreamSubscription<dynamic>? _subscription;
  Future<void>? _starting;
  Future<void>? _stopping;
  bool _wantStarted = false;
  bool _started = false;
  bool _disposed = false;
  int _revision = 0;
  int _lifecycleRevision = 0;
  ScheduleService? _schedule;
  AssignmentService? _assignments;

  bool serviceConnected = false;
  String? nodeId;
  String? nodeName;
  bool permissionGranted = false;
  bool? wearAppInstalled;
  String? lastError;
  int? lastMessageAt;
  int? lastPongAt;
  List<String> messages = const [];

  bool get hasDevice => nodeId != null;

  /// Called by the Xiaomi settings page; attaching cached data performs no IPC.
  void attach(ScheduleService schedule, AssignmentService assignments) {
    _schedule = schedule;
    _assignments = assignments;
  }

  Future<void> start() {
    if (!isAndroid() || _disposed) return Future.value();
    _wantStarted = true;
    final stopping = _stopping;
    if (stopping != null) {
      final revision = _lifecycleRevision;
      return stopping.then((_) {
        if (_wantStarted && !_disposed && revision == _lifecycleRevision) return start();
      });
    }
    if (_started) return _starting ?? Future.value();
    _started = true;
    _method.setMethodCallHandler(_onMethodCall);
    _subscription = _events.receiveBroadcastStream().listen(
          _onEvent,
          onError: (Object _) {},
        );
    final starting = refresh();
    _starting = starting;
    unawaited(
      starting.whenComplete(() {
        if (identical(_starting, starting)) _starting = null;
      }),
    );
    return starting;
  }

  Future<void> refresh() => _call('refresh');
  Future<void> requestPermission() => _call('requestPermission');
  Future<void> sendTest() => _call('sendTest');
  Future<void> sendTestNotification() => _call('sendNotification');

  Future<void> stop() {
    _wantStarted = false;
    _lifecycleRevision++;
    if (_stopping != null) return _stopping!;
    if (!_started) return Future.value();
    _started = false;
    _revision++;
    _starting = null;
    _method.setMethodCallHandler(null);
    final subscription = _subscription;
    _subscription = null;
    _clearConnection();
    _notify();
    return _stopping = _disconnect(subscription).whenComplete(() => _stopping = null);
  }

  Future<void> _disconnect(StreamSubscription<dynamic>? subscription) async {
    try {
      await Future.wait<Object?>([
        if (subscription != null) subscription.cancel(),
        _method.invokeMethod<Object?>('disconnect'),
      ]).timeout(_timeout);
    } on PlatformException {
      // The native connection may already be closed.
    } on MissingPluginException {
      // No native bridge on test hosts.
    } on TimeoutException {
      // Leaving the page must not wait for an unresponsive vendor service.
    }
  }

  Future<void> _call(String method) async {
    if (!_started || _disposed) return;
    final revision = ++_revision;
    try {
      final status = await _method.invokeMapMethod<String, dynamic>(method).timeout(
            method == 'requestPermission' ? _permissionTimeout : _timeout,
          );
      if (_started && !_disposed && revision == _revision && status != null) {
        _apply(status);
      }
    } on PlatformException catch (error) {
      if (revision != _revision) return;
      if (const {'DISCONNECTED', 'SERVICE_UNAVAILABLE'}.contains(error.code) ||
          (method == 'refresh' && error.code != 'BUSY')) {
        _clearConnection();
      } else if (error.code == 'PERMISSION_DENIED') {
        permissionGranted = false;
        wearAppInstalled = null;
      }
      _setError(error.message ?? '小米穿戴通信暂不可用');
    } on MissingPluginException {
      if (revision == _revision) _setError('当前平台不支持小米穿戴通信');
    } on TimeoutException {
      if (revision != _revision) return;
      if (method == 'refresh') _clearConnection();
      _setError(
        method == 'requestPermission' ? '通信授权等待超时，可重新申请授权' : '小米运动健康未响应，请打开后重试',
      );
    }
  }

  void _clearConnection() {
    serviceConnected = false;
    nodeId = null;
    nodeName = null;
    permissionGranted = false;
    wearAppInstalled = null;
    lastMessageAt = null;
    lastPongAt = null;
    messages = const [];
  }

  /// 手环快应用请求课表快照（由 Kotlin 侧经 MethodChannel 反向调用）。
  Future<Object?> _onMethodCall(MethodCall call) async {
    if (call.method == 'scheduleRequest') {
      final args = call.arguments;
      final date = args is Map ? args['date'] as String? : null;
      final wantWeek = args is Map && args['week'] == true;
      if (wantWeek) {
        final week = _buildWeekSnapshot();
        debugPrint('[BandService] scheduleRequest week -> '
            '${(week['days'] as List?)?.length ?? 0} days');
        return week;
      }
      final snapshot = _buildSnapshot(date);
      debugPrint('[BandService] scheduleRequest $date -> '
          '${(snapshot['courses'] as List?)?.length ?? 0} courses');
      return snapshot;
    }
    if (call.method == 'assignmentsRequest') {
      final snapshot = _buildAssignmentsSnapshot();
      debugPrint('[BandService] assignmentsRequest -> '
          '${(snapshot['items'] as List?)?.length ?? 0} items');
      return snapshot;
    }
    throw MissingPluginException('unknown method ${call.method}');
  }

  Map<String, Object?> _buildSnapshot(String? dateArg) {
    final schedule = _schedule;
    if (schedule == null) {
      return {'t': 'schedule.snap', 'error': 'not_ready'};
    }
    final actualNow = DateTime.now();
    final requested = _parseDate(dateArg) ?? actualNow;
    final isToday = _sameDay(requested, actualNow);
    // 非当天用中午判定周次/日期，状态一律视为未开始。
    final day = isToday ? actualNow : DateTime(requested.year, requested.month, requested.day, 12);
    final assignments = _assignments;
    if (assignments == null) return {'t': 'schedule.snap', 'error': 'not_ready'};
    final week = teachingWeekOf(requested, schedule.termBegin) ?? schedule.currentWeek();
    final courses = coursesOnDay(schedule, assignments, day);
    String stateOf(Course course) => isToday ? _courseState(course, actualNow) : 'upcoming';
    Map<String, Object?>? next;
    for (final course in courses) {
      final state = stateOf(course);
      if (!isToday || state == 'soon' || state == 'upcoming') {
        next = {
          'name': course.name,
          'location': course.location,
          'start': course.startTime,
          'end': course.endTime,
          'day': isToday ? '今天' : '当日',
        };
        break;
      }
    }
    return {
      't': 'schedule.snap',
      'date': _fmtDate(requested),
      'isToday': isToday,
      'week': week,
      'now': _fmtClock(actualNow),
      'next': next,
      'courses': [
        for (final course in courses)
          {
            'n': course.name,
            'loc': course.location,
            's': course.startTime,
            'e': course.endTime,
            'st': stateOf(course),
          },
      ],
    };
  }

  /// 整周快照：前 7 天后 6 天，一次同步覆盖手环翻页浏览（手环侧缓存 7 天）。
  Map<String, Object?> _buildWeekSnapshot() {
    if (_schedule == null) {
      return {'t': 'schedule.week', 'error': 'not_ready'};
    }
    final actualNow = DateTime.now();
    final today = DateTime(actualNow.year, actualNow.month, actualNow.day);
    Map<String, Object?> day(int offset) {
      final snap = _buildSnapshot(
        _fmtDate(DateTime(today.year, today.month, today.day + offset)),
      );
      return {'date': snap['date'], 'courses': snap['courses']};
    }

    return {
      't': 'schedule.week',
      'now': _fmtClock(actualNow),
      'days': [for (var offset = -7; offset <= 6; offset++) day(offset)],
    };
  }

  Map<String, Object?> _buildAssignmentsSnapshot() {
    final now = DateTime.now();
    final items = (_assignments?.visibleAssignments ?? const <Assignment>[])
        .where(
          (item) => !(_assignments?.isCompleted(item) ?? item.submitted) && item.due.isAfter(now),
        )
        .toList()
      ..sort((a, b) => a.due.compareTo(b.due));
    return {
      't': 'assignments.snap',
      'items': [
        for (final item in items.take(10))
          {
            'title': item.title,
            'course': item.course,
            'kind': item.kind.label,
            'due': '${_fmtMonthDay(item.due)} ${_fmtClock(item.due)}',
            'left': _dayLabel(item.due),
          },
      ],
    };
  }

  static String _fmtMonthDay(DateTime time) =>
      '${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';

  static String _dayLabel(DateTime due) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(due.year, due.month, due.day);
    final diff = target.difference(today).inDays;
    if (diff <= 0) return '今天';
    if (diff == 1) return '明天';
    return _fmtMonthDay(due);
  }

  static DateTime? _parseDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String _fmtDate(DateTime time) =>
      '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';

  static String _fmtClock(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  void _onEvent(dynamic event) {
    if (!_started || _disposed || event is! Map) return;
    final map = event.cast<String, dynamic>();
    _apply(map);
  }

  void _apply(Map<String, dynamic> status) {
    serviceConnected = status['serviceConnected'] as bool? ?? false;
    nodeId = status['nodeId'] as String?;
    nodeName = status['nodeName'] as String?;
    permissionGranted = status['permissionGranted'] as bool? ?? false;
    wearAppInstalled = status['wearAppInstalled'] as bool?;
    lastError = status['lastError'] as String?;
    lastMessageAt = (status['lastMessageAt'] as num?)?.toInt();
    lastPongAt = (status['lastPongAt'] as num?)?.toInt();
    final list = status['messages'];
    if (list is List) {
      messages = list.whereType<String>().toList().reversed.toList(growable: false);
    }
    _notify();
  }

  void _setError(String? message) {
    lastError = message;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  static String _courseState(Course course, DateTime now) {
    final start = parseClockMinutes(course.startTime);
    final end = parseClockMinutes(course.endTime);
    final minute = now.hour * 60 + now.minute;
    if (start == null || end == null) return 'upcoming';
    if (minute >= end) return 'past';
    if (minute >= start) return 'ongoing';
    return start - minute <= 15 ? 'soon' : 'upcoming';
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
