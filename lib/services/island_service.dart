import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../models/assignment.dart';
import '../models/island_frame.dart';
import '../utils/platform.dart';
import '../utils/today_courses.dart';
import 'assignment_service.dart';
import 'schedule_service.dart';
import 'storage_service.dart';

/// What the device can show the schedule as, as reported by the platform.
class IslandCapability {
  const IslandCapability({
    required this.backend,
    required this.notificationsEnabled,
    required this.islandGranted,
    required this.liveUpdateGranted,
    this.islandLikely = false,
  });

  /// `hyper_island`, `live_update` or `plain`.
  final String backend;
  final bool notificationsEnabled;

  /// The focus-notification grant is Xiaomi's own approval, so a device can be
  /// capable and still not allowed to float.
  final bool islandGranted;
  final bool liveUpdateGranted;
  final bool islandLikely;

  /// Reject inconsistent native snapshots rather than advertising a tier the
  /// device probe did not actually confirm.
  String get displayBackend => switch (backend) {
        'hyper_island' when islandLikely && islandGranted => 'hyper_island',
        'live_update' when !islandGranted && liveUpdateGranted => 'live_update',
        _ => 'plain',
      };

  static IslandCapability? fromMap(Object? map) {
    if (map is! Map) return null;
    return IslandCapability(
      backend: map['backend'] as String? ?? 'plain',
      notificationsEnabled: map['postNotifications'] as bool? ?? false,
      islandGranted: map['islandGranted'] as bool? ?? false,
      liveUpdateGranted: map['liveUpdateGranted'] as bool? ?? false,
      islandLikely: map['islandLikely'] as bool? ?? false,
    );
  }
}

/// Keeps the status-bar island on one screen of schedule state.
///
/// The island is a reflection of what the app already cached: it never hits the
/// network, because the campus session lives here and the widget host has no
/// business holding it.
final class IslandService {
  IslandService(
    this._storage,
    this._schedule,
    this._assignments, {
    MethodChannel? channel,
    DateTime Function()? now,
  })  : _channel = channel ?? const MethodChannel('techpie/island'),
        _now = now ?? DateTime.now;

  static const _refreshCooldown = Duration(seconds: 30);
  static const _tick = Duration(minutes: 1);

  final StorageService _storage;
  final ScheduleService _schedule;
  final AssignmentService _assignments;
  final MethodChannel _channel;
  final DateTime Function() _now;

  Timer? _timer;
  Timer? _timelineDebounce;
  DateTime? _lastRefresh;
  int? _timelineGeneration;
  int _timelineRevision = 0;
  bool _showing = false;
  bool _started = false;
  bool? _lastNotificationsEnabled;

  bool get supported => isAndroid();

  bool get enabled => supported && _storage.islandEnabled;

  Future<IslandCapability?> capability() async {
    if (!supported) return null;
    try {
      final map = await _channel.invokeMethod<Object>('probe');
      return IslandCapability.fromMap(map);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Turn the island on or off. Enabling asks for the notification permission
  /// first, since a denied permission means nothing can be shown at all.
  Future<void> setEnabled(bool value) async {
    await _storage.setIslandEnabled(value);
    if (!value) {
      await clearOnLogout();
      return;
    }
    final alreadyGranted = await _requestNotificationPermission();
    _lastNotificationsEnabled = alreadyGranted;
    if (!alreadyGranted) _showing = false;
    await _scheduleTimelineThenRefresh();
  }

  /// Dismiss any active island notification and cancel background alarms
  /// without mutating the user's [StorageService.islandEnabled] preference.
  Future<void> clearOnLogout() async {
    _timelineDebounce?.cancel();
    _timelineDebounce = null;
    _lastRefresh = null;
    await _invokeQuiet('cancelFrames');
    await dismiss(force: true);
  }

  /// Follow the schedule and deadlines while the app runs; the platform side
  /// keeps the last frame on screen once this process is gone.
  void start() {
    if (!supported || _started) return;
    _started = true;
    // Whatever the last run left on screen is ours to settle: assume it is up,
    // so the first refresh either refreshes it or clears it exactly once.
    _showing = enabled;
    _channel.setMethodCallHandler(_handleMethodCall);
    _schedule.addListener(_onDataChanged);
    _assignments.addListener(_onDataChanged);
    _timer = Timer.periodic(_tick, (_) => unawaited(refreshNow()));
    // Rebuild alarms first: doing this after updateFrame would cancel its
    // repaint alarm before the app goes back to the background.
    unawaited(_scheduleTimelineThenRefresh());
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _timelineDebounce?.cancel();
    _timelineDebounce = null;
    if (!_started) return;
    _started = false;
    _channel.setMethodCallHandler(null);
    _schedule.removeListener(_onDataChanged);
    _assignments.removeListener(_onDataChanged);
  }

  Future<Object?> _handleMethodCall(MethodCall call) async {
    if (call.method == 'permissionGranted') {
      _lastNotificationsEnabled = true;
      _showing = false;
      if (enabled) {
        await _scheduleTimelineThenRefresh();
      }
    }
    return null;
  }

  /// Refresh capability on foreground resume and force-push if notification
  /// permission just transitioned to granted or the active frame was never
  /// confirmed as posted.
  Future<void> onAppResumed() async {
    if (!enabled) return;
    IslandCapability? cap;
    try {
      final map = await _channel.invokeMethod<Object>('refreshProbe');
      cap = IslandCapability.fromMap(map);
    } on PlatformException {
      // Fall back to probe.
    } on MissingPluginException {
      // Non-Android platforms do not register the channel.
    }
    cap ??= await capability();
    if (cap != null) {
      final wasEnabled = _lastNotificationsEnabled;
      _lastNotificationsEnabled = cap.notificationsEnabled;
      if (!cap.notificationsEnabled) {
        _showing = false;
        return;
      }
      if (wasEnabled == false || !_showing) {
        await _scheduleTimelineThenRefresh();
        return;
      }
    }
    await refreshNow(force: true);
  }

  Future<void> refreshNow({bool force = false}) async {
    if (!enabled) return;
    final now = _now();
    final last = _lastRefresh;
    if (!force && last != null && now.difference(last) < _refreshCooldown) {
      return;
    }
    _lastRefresh = now;
    final frame = _frameAt(now);
    if (frame == null) {
      await dismiss();
      return;
    }
    await _push(frame);
  }

  /// [force] clears even what this run never showed — turning the feature off
  /// means a frame left up by an earlier run has to go.
  Future<void> dismiss({bool force = false}) async {
    if (!supported) return;
    if (!_showing && !force) return;
    _showing = false;
    try {
      final dismissed = await _channel.invokeMethod<bool>('dismiss', {
        'force': force,
        if (_timelineGeneration != null) 'generation': _timelineGeneration,
      });
      if (dismissed == false && !force) _showing = true;
    } on PlatformException {
      // Already gone.
    } on MissingPluginException {
      // Non-Android platforms do not register the channel.
    }
  }

  List<Assignment> _openDeadlines() => _assignments.visibleAssignments
      .where((assignment) => !_assignments.isCompleted(assignment))
      .toList();

  IslandFrame? _frameAt(DateTime now) => buildIslandFrame(
        dayCourses: coursesOnDay(_schedule, _assignments, now),
        upcomingDeadlines: _openDeadlines(),
        now: now,
      );

  Future<void> _push(IslandFrame frame, {bool retryStale = false}) async {
    try {
      final backend = await _channel.invokeMethod<String>('updateFrame', {
        'frame': jsonEncode(frame.toJson()),
        if (_timelineGeneration != null) 'generation': _timelineGeneration,
      });
      _showing = backend != null && backend != 'unposted';
      if (_showing) {
        _lastNotificationsEnabled = true;
      }
    } on PlatformException catch (error) {
      if (error.code == 'STALE_FRAME' && enabled && !retryStale) {
        await scheduleTimeline();
        final current = _frameAt(_now());
        if (current == null) {
          await dismiss();
        } else {
          await _push(current, retryStale: true);
        }
      }
    } on MissingPluginException {
      // Non-Android platforms do not register the channel.
    }
  }

  Future<void> _onDataChanged() async {
    if (!enabled) return;
    await refreshNow(force: true);
    // A schedule/assignment load arrives as a burst of changes; rescheduling is
    // a full alarm rebuild, so let it settle first.
    _timelineDebounce?.cancel();
    _timelineDebounce = Timer(
      const Duration(seconds: 2),
      () => unawaited(_scheduleTimelineThenRefresh()),
    );
  }

  Future<void> _scheduleTimelineThenRefresh() async {
    await scheduleTimeline();
    await refreshNow(force: true);
  }

  /// Precompute the frames for the next days so the platform can post them with
  /// AlarmManager while this process is gone. A null frame is a dismissal.
  Future<void> scheduleTimeline() async {
    if (!supported) return;
    if (!enabled) {
      await _invokeQuiet('cancelFrames');
      await dismiss(force: true);
      return;
    }
    final revision = ++_timelineRevision;
    final events = buildIslandTimeline(
      coursesForDay: (day) => coursesOnDay(_schedule, _assignments, day),
      deadlines: _openDeadlines(),
      now: _now(),
    ).entries;
    final payload = [
      for (final entry in events) {'at': entry.key, 'frame': entry.value?.toJson()},
    ];
    try {
      final generation = await _channel.invokeMethod<int>('scheduleFrames', {
        'frames': jsonEncode(payload),
      });
      if (revision == _timelineRevision) _timelineGeneration = generation;
    } on PlatformException {
      // Best effort: the in-process refresh still runs while the app is open.
    } on MissingPluginException {
      // Non-Android platforms do not register the channel.
    }
  }

  Future<void> _invokeQuiet(String method) async {
    if (method == 'cancelFrames') {
      _timelineRevision++;
      _timelineGeneration = null;
    }
    try {
      await _channel.invokeMethod<Object?>(method);
    } on PlatformException {
      // Best effort.
    } on MissingPluginException {
      // Non-Android platforms do not register the channel.
    }
  }

  Future<bool> _requestNotificationPermission() async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } on PlatformException {
      // The prompt is advisory; the capability probe still says whether the
      // island can be shown.
      return false;
    } on MissingPluginException {
      // Non-Android platforms do not register the channel.
      return false;
    }
  }
}
