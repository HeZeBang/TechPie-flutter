import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/assignment.dart';
import '../models/course.dart';
import '../utils/platform.dart';
import '../utils/today_courses.dart';
import 'assignment_service.dart';
import 'auth_service.dart';
import 'schedule_service.dart';
import 'storage_service.dart';

enum ClassReminderKind { course, exam }

@immutable
class ScheduledClassReminder {
  const ScheduledClassReminder({
    required this.id,
    required this.kind,
    required this.fireAt,
    required this.startAt,
    required this.title,
    required this.body,
  });

  final String id;
  final ClassReminderKind kind;
  final DateTime fireAt;
  final DateTime startAt;
  final String title;
  final String body;

  Map<String, Object> toJson() => {
        'id': id,
        'kind': kind.name,
        'fireAt': fireAt.millisecondsSinceEpoch,
        'expiresAt': startAt.millisecondsSinceEpoch,
        'title': title,
        'body': body,
      };
}

/// Computes upcoming class and exam reminder notifications from cached schedule
/// and exam data. Strictly excludes past trigger times, ghost courses, and
/// duplicate course-wrapped exams so each event notifies at most once.
List<ScheduledClassReminder> buildUpcomingClassReminders({
  required ScheduleService schedule,
  required AssignmentService assignments,
  required DateTime now,
  required int leadMinutes,
  int maxItems = 48,
}) {
  final lead = Duration(minutes: leadMinutes.clamp(5, 120));
  final localNow = now.toLocal();
  final today = DateTime(localNow.year, localNow.month, localNow.day);
  final byId = <String, ScheduledClassReminder>{};
  final term = schedule.dailyScheduleTerm(current: true);

  for (var offset = 0; offset < 7; offset++) {
    final day = DateTime(today.year, today.month, today.day + offset);
    final dayKey = '${day.year.toString().padLeft(4, '0')}-'
        '${day.month.toString().padLeft(2, '0')}-'
        '${day.day.toString().padLeft(2, '0')}';
    final courses = coursesOnDay(schedule, assignments, day, term: term);
    for (final course in courses) {
      if (course.isGhost ||
          course.source is ExamCourseSource ||
          (!term.graduate && term.calendar == null && course.source is EamsCourseSource)) {
        continue;
      }
      final clockMin = parseClockMinutes(course.startTime);
      if (clockMin == null) continue;
      final startAt = DateTime(
        day.year,
        day.month,
        day.day,
        clockMin ~/ 60,
        clockMin % 60,
      );
      if (!startAt.isAfter(localNow)) continue;
      final fireAt = startAt.subtract(lead);
      if (!fireAt.isAfter(localNow)) continue;
      final id = 'course:$dayKey:${course.startTime}:${course.name}';
      final location = course.location.trim();
      final body = <String>[
        course.startTime,
        if (location.isNotEmpty) location,
        '还有 ${lead.inMinutes} 分钟上课',
      ].join(' · ');
      byId[id] = ScheduledClassReminder(
        id: id,
        kind: ClassReminderKind.course,
        fireAt: fireAt,
        startAt: startAt,
        title: '即将上课 · ${course.name}',
        body: body,
      );
    }
  }

  final horizon = localNow.add(const Duration(days: 14));
  for (final exam in assignments.visibleAssignments.whereType<ExamAssignment>()) {
    final startAt = exam.due.toLocal();
    if (!startAt.isAfter(localNow) || startAt.isAfter(horizon)) continue;
    final fireAt = startAt.subtract(lead);
    if (!fireAt.isAfter(localNow)) continue;
    final id = 'exam:${exam.id}:${startAt.millisecondsSinceEpoch}';
    final startClock = '${startAt.hour.toString().padLeft(2, '0')}:'
        '${startAt.minute.toString().padLeft(2, '0')}';
    final name = exam.course.trim().isNotEmpty ? exam.course.trim() : exam.title;
    final location = exam.location.trim();
    final batch = exam.batchName.trim();
    final body = <String>[
      startClock,
      if (location.isNotEmpty) location,
      if (batch.isNotEmpty && !name.contains(batch)) batch,
      '还有 ${lead.inMinutes} 分钟开考',
    ].join(' · ');
    byId[id] = ScheduledClassReminder(
      id: id,
      kind: ClassReminderKind.exam,
      fireAt: fireAt,
      startAt: startAt,
      title: '即将考试 · $name',
      body: body,
    );
  }

  final sorted = byId.values.toList()
    ..sort((a, b) {
      final cmp = a.fireAt.compareTo(b.fireAt);
      return cmp != 0 ? cmp : a.id.compareTo(b.id);
    });
  return sorted.take(maxItems).toList(growable: false);
}

/// Schedules local OS notifications before upcoming classes and exams on
/// Android, iOS, and macOS. Cleared immediately on disable or sign-out.
final class ClassReminderService extends ChangeNotifier {
  ClassReminderService(
    this._storage,
    this._auth,
    this._schedule,
    this._assignments, {
    MethodChannel? channel,
    DateTime Function()? now,
  })  : _channel = channel ?? const MethodChannel('techpie/class_reminders'),
        _now = now ?? DateTime.now;

  static const List<int> supportedLeadMinutes = [10, 15, 20, 30];

  final StorageService _storage;
  final AuthService _auth;
  final ScheduleService _schedule;
  final AssignmentService _assignments;
  final MethodChannel _channel;
  final DateTime Function() _now;

  Timer? _debounce;
  bool _started = false;
  bool _disposed = false;
  bool _requestingPermission = false;
  int _revision = 0;
  Future<void> _nativeOperations = Future.value();

  bool get supported =>
      isAndroid() || isIos() || (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS);

  bool get enabled => supported && _storage.classRemindersEnabled;
  int get leadMinutes => _storage.classReminderLeadMinutes;

  void start() {
    if (!supported || _started || _disposed) return;
    _started = true;
    _auth.addListener(_onSourceChanged);
    _schedule.addListener(_onSourceChanged);
    _assignments.addListener(_onSourceChanged);
    unawaited(synchronize());
  }

  void _onSourceChanged() {
    if (_disposed) return;
    if (!_auth.isLoggedIn || !enabled) {
      _debounce?.cancel();
      _debounce = null;
      unawaited(clearOnLogout());
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 500),
      () => unawaited(synchronize()),
    );
  }

  Future<void> setEnabled(bool value) async {
    if (!supported || _disposed || _requestingPermission) return;
    if (value) {
      _requestingPermission = true;
      try {
        final granted = await _notificationPermission('requestPermission');
        if (_disposed) return;
        if (granted != true) {
          notifyListeners();
          return;
        }
      } finally {
        _requestingPermission = false;
      }
    }
    await _storage.setClassRemindersEnabled(value);
    if (_disposed) return;
    notifyListeners();
    if (value) {
      _schedule.requestFetch(force: true);
      await _synchronize(checkPermission: false);
    } else {
      await clearOnLogout();
    }
  }

  Future<bool?> _notificationPermission(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> setLeadMinutes(int minutes) async {
    if (!supportedLeadMinutes.contains(minutes) || _disposed) return;
    await _storage.setClassReminderLeadMinutes(minutes);
    if (_disposed) return;
    notifyListeners();
    if (enabled) {
      await synchronize();
    }
  }

  Future<void> synchronize() => _synchronize(checkPermission: true);

  Future<void> _synchronize({required bool checkPermission}) async {
    if (!supported || _disposed) return;
    final rev = ++_revision;
    if (enabled && checkPermission && await _notificationPermission('permissionGranted') == false) {
      if (_disposed || rev != _revision) return;
      await _storage.setClassRemindersEnabled(false);
      if (_disposed || rev != _revision) return;
      notifyListeners();
    }
    if (_disposed || rev != _revision) return;
    if (!enabled || !_storage.privacyAccepted || !_auth.isLoggedIn) {
      await _queueNative(rev, 'cancelAll');
      return;
    }
    final items = buildUpcomingClassReminders(
      schedule: _schedule,
      assignments: _assignments,
      now: _now(),
      leadMinutes: leadMinutes,
    );
    await _queueNative(rev, 'schedule', {
      'items': [for (final item in items) item.toJson()],
    });
  }

  Future<void> clearOnLogout() async {
    _debounce?.cancel();
    _debounce = null;
    final rev = ++_revision;
    if (!supported) return;
    await _queueNative(rev, 'cancelAll');
  }

  Future<void> _queueNative(
    int revision,
    String method, [
    Map<String, Object>? arguments,
  ]) {
    return _nativeOperations = _nativeOperations.then((_) async {
      if (_disposed || revision != _revision) return;
      try {
        await _channel.invokeMethod<Object?>(method, arguments);
      } on PlatformException {
        // Best effort.
      } on MissingPluginException {
        // Non-native test hosts.
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _revision++;
    _debounce?.cancel();
    _debounce = null;
    if (_started) {
      _started = false;
      _auth.removeListener(_onSourceChanged);
      _schedule.removeListener(_onSourceChanged);
      _assignments.removeListener(_onSourceChanged);
    }
    super.dispose();
  }
}
