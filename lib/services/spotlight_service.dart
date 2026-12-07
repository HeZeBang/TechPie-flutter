import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../models/assignment.dart';
import '../models/assignment_overrides.dart';
import '../widgets/app_shell/desktop/desktop_command_palette.dart';
import 'assignment_service.dart';

typedef SpotlightCommandHandler = void Function(String commandId);

/// Mirrors desktop command-palette entries into macOS Spotlight via
/// `techpie/spotlight` and forwards Spotlight item activations back to Flutter.
///
/// Only non-sensitive command metadata (ID, title, subtitle, group, keywords)
/// is sent to CoreSpotlight.
final class SpotlightService with WidgetsBindingObserver {
  SpotlightService({
    MethodChannel? channel,
    bool? enabled,
    DateTime Function()? now,
  })  : _channel = channel ?? const MethodChannel('techpie/spotlight'),
        _enabled =
            enabled ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS),
        _now = now ?? DateTime.now;

  final MethodChannel _channel;
  final bool _enabled;
  final DateTime Function() _now;

  bool get enabled => _enabled;

  SpotlightCommandHandler? _onOpenCommand;
  AssignmentService? _assignments;
  bool Function()? _isDeadlinesAllowed;
  Timer? _deadlineRefreshTimer;
  String? _pendingCommandId;
  String? _lastSyncedDigest;
  String? _lastDeadlinesDigest;
  bool _initialized = false;
  bool _observerRegistered = false;
  bool _disposed = false;
  Future<void> _writes = Future<void>.value();

  void initialize({SpotlightCommandHandler? onOpenCommand}) {
    if (onOpenCommand != null) {
      _onOpenCommand = onOpenCommand;
    }
    if (_initialized || _disposed) {
      _flushPendingCommand();
      return;
    }
    _initialized = true;
    if (!_enabled) return;

    _registerObserver();
    _channel.setMethodCallHandler(_handleMethodCall);
    unawaited(_consumePendingCommand());
  }

  void _registerObserver() {
    if (_observerRegistered || _disposed || !_enabled) return;
    WidgetsBinding.instance.addObserver(this);
    _observerRegistered = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _onAssignmentsChanged();
    }
  }

  void setCommandHandler(SpotlightCommandHandler? handler) {
    _onOpenCommand = handler;
    if (handler != null) {
      _flushPendingCommand();
    }
  }

  /// Wait for queued Spotlight index writes to finish (for tests).
  Future<void> flush() => _writes;

  /// Syncs the given [items] to macOS Spotlight, skipping redundant writes
  /// when the serialized payload has not changed.
  Future<void> syncCommands(List<DesktopCommandItem> items) {
    if (!_enabled || _disposed) return Future<void>.value();
    final payload = serializeCommands(items);
    final digest = jsonEncode(payload);
    if (digest == _lastSyncedDigest) return _writes;
    _lastSyncedDigest = digest;

    _writes = _writes.then((_) async {
      if (_disposed) return;
      try {
        final ok = await _channel.invokeMethod<bool>('syncItems', payload);
        if (ok == false && _lastSyncedDigest == digest) {
          _lastSyncedDigest = null;
        }
      } on MissingPluginException {
        // Native bridge unavailable (e.g. non-macOS test environment).
      } on PlatformException {
        // Spotlight indexing is best-effort; allow retry on next sync.
        if (_lastSyncedDigest == digest) _lastSyncedDigest = null;
      }
    });
    return _writes;
  }

  /// High-frequency commands that receive top CoreSpotlight `rankingHint`.
  static const Set<String> _highPriorityIds = {
    'tab.schedule',
    'tab.deadlines',
    'feature.elrc_recordings',
  };

  /// Computes a CoreSpotlight `rankingHint` (0–100) for [id].
  static int rankingHintFor(String id) {
    if (_highPriorityIds.contains(id)) return 100;
    if (id.startsWith('tab.')) return 85;
    if (id.startsWith('feature.')) return 80;
    return 50;
  }

  /// Donates an in-app command execution to macOS Spotlight (`lastUsedDate` +
  /// `NSUserActivity`) so frequently used commands climb toward Top Hit.
  Future<void> donateCommandUsage(DesktopCommandItem item) {
    if (!_enabled || _disposed) return Future<void>.value();
    final payload = serializeCommand(item);
    if (payload == null) return Future<void>.value();

    _writes = _writes.then((_) async {
      if (_disposed) return;
      try {
        await _channel.invokeMethod<bool>('donateUsage', payload);
      } on MissingPluginException {
        // Native bridge unavailable.
      } on PlatformException {
        // Best-effort usage donation.
      }
    });
    return _writes;
  }

  /// Attaches [assignments] so upcoming course deadlines (`ddl:<course>`) stay
  /// mirrored into macOS Spotlight automatically.
  void attachAssignments(
    AssignmentService assignments, {
    bool Function()? isAllowed,
  }) {
    if (_disposed || !_enabled) return;
    _registerObserver();
    _isDeadlinesAllowed = isAllowed;
    if (!identical(_assignments, assignments)) {
      _assignments?.removeListener(_onAssignmentsChanged);
      _assignments = assignments;
      assignments.addListener(_onAssignmentsChanged);
    }
    _onAssignmentsChanged();
  }

  /// Re-evaluates attached deadlines against current auth/privacy/clock state.
  void refreshDeadlines() => _onAssignmentsChanged();

  void _onAssignmentsChanged() {
    final assignments = _assignments;
    if (_disposed || !_enabled || assignments == null) return;
    if (!(_isDeadlinesAllowed?.call() ?? true)) {
      unawaited(clearDeadlines());
      return;
    }
    if (!assignments.hasCachedData) {
      unawaited(clearDeadlines());
      return;
    }
    unawaited(_syncAttachedDeadlines(assignments));
  }

  Future<void> _syncAttachedDeadlines(AssignmentService assignments) {
    final epoch = assignments.identityEpoch;
    final current = _now();
    final visible = assignments.visibleAssignments;
    final payload = serializeDeadlines(
      visible,
      assignments.isCompleted,
      now: current,
    );
    _scheduleDeadlineRefresh(visible, assignments.isCompleted, current);
    return _enqueueDeadlinesPayload(
      payload,
      shouldWrite: () =>
          !_disposed &&
          identical(_assignments, assignments) &&
          epoch == assignments.identityEpoch &&
          assignments.hasCachedData &&
          (_isDeadlinesAllowed?.call() ?? true),
    );
  }

  void _scheduleDeadlineRefresh(
    Iterable<Assignment> visibleAssignments,
    bool Function(Assignment) isCompleted,
    DateTime current,
  ) {
    _deadlineRefreshTimer?.cancel();
    _deadlineRefreshTimer = null;
    if (_disposed || !_enabled) return;
    final next = _soonestTransition(visibleAssignments, isCompleted, current);
    if (next == null) return;
    final rawDelay = next.difference(current);
    const maxDelay = Duration(days: 7);
    final delay = rawDelay > maxDelay
        ? maxDelay
        : (rawDelay <= Duration.zero
            ? const Duration(milliseconds: 1)
            : rawDelay);
    _deadlineRefreshTimer = Timer(delay, _onAssignmentsChanged);
  }

  /// Syncs upcoming, uncompleted course deadlines to macOS Spotlight so typing
  /// `ddl:<course_name>` surfaces the course's deadlines directly in Spotlight.
  Future<void> syncDeadlines(
    Iterable<Assignment> visibleAssignments,
    bool Function(Assignment) isCompleted, {
    DateTime? now,
  }) {
    if (!_enabled || _disposed) return Future<void>.value();
    final payload = serializeDeadlines(
      visibleAssignments,
      isCompleted,
      now: now ?? _now(),
    );
    return _enqueueDeadlinesPayload(payload);
  }

  Future<void> _enqueueDeadlinesPayload(
    List<Map<String, Object>> payload, {
    bool Function()? shouldWrite,
  }) {
    final digest = jsonEncode(payload);
    if (digest == _lastDeadlinesDigest) return _writes;
    _lastDeadlinesDigest = digest;

    _writes = _writes.then((_) async {
      if (_disposed) return;
      if (shouldWrite != null && !shouldWrite()) {
        if (_lastDeadlinesDigest == digest) _lastDeadlinesDigest = null;
        return;
      }
      try {
        final ok = await _channel.invokeMethod<bool>('syncDeadlines', payload);
        if (ok == false && _lastDeadlinesDigest == digest) {
          _lastDeadlinesDigest = null;
        }
      } on MissingPluginException {
        // Native bridge unavailable.
      } on PlatformException {
        if (_lastDeadlinesDigest == digest) _lastDeadlinesDigest = null;
      }
    });
    return _writes;
  }

  /// Removes all TechPie deadline items from Spotlight (e.g. on logout).
  Future<void> clearDeadlines() {
    _deadlineRefreshTimer?.cancel();
    _deadlineRefreshTimer = null;
    if (!_enabled || _disposed) return Future<void>.value();
    _lastDeadlinesDigest = null;
    _writes = _writes.then((_) async {
      if (_disposed) return;
      try {
        await _channel.invokeMethod<bool>('clearDeadlines');
      } on MissingPluginException {
        // Native bridge unavailable.
      } on PlatformException {
        // Best-effort cleanup.
      }
    });
    return _writes;
  }

  static final RegExp _courseCode = RegExp(r'\b([A-Za-z]{2,6}\d{3,4}[A-Za-z]?)\b');

  static String _normalizeCourse(String course) =>
      course.trim().replaceAll(RegExp(r'\s+'), ' ');

  static String _formatShortDue(DateTime due, DateTime now) {
    final local = due.toLocal();
    final mm = local.month.toString().padLeft(2, '0');
    final dd = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    if (local.year != now.toLocal().year) {
      return '${local.year}/$mm/$dd $hh:$min';
    }
    return '$mm/$dd $hh:$min';
  }

  static String _courseKey(String course) {
    final normalized = _normalizeCourse(course).toLowerCase();
    final slug = normalized
        .replaceAll(RegExp(r'[^\w\u4e00-\u9fff]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final digest = sha256
        .convert(utf8.encode(normalized))
        .toString()
        .substring(0, 8);
    return slug.isEmpty ? 'c_$digest' : '${slug}_$digest';
  }

  static List<String> _courseAliases(String course) {
    final seen = <String>{};
    final aliases = <String>[];
    void add(String value) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return;
      if (seen.add(trimmed.toLowerCase())) aliases.add(trimmed);
    }

    add('ddl:$course');
    add('ddl: $course');
    add('ddl $course');
    add(course);
    final codeMatch = _courseCode.firstMatch(course);
    if (codeMatch != null) {
      final code = codeMatch.group(1)!;
      add('ddl:$code');
      add('ddl: $code');
      add('ddl $code');
      add(code);
    }
    return List<String>.unmodifiable(aliases);
  }

  static bool _isActiveDeadline(Assignment a, DateTime current) {
    if (a.isExpiredAt(current)) return false;
    if (a is ExamAssignment) {
      return a.endTime.isAfter(current);
    }
    return a.effectiveDue.isAfter(current);
  }

  static bool _isInLateWindow(Assignment a, DateTime current) =>
      a is! ExamAssignment &&
      !a.due.isAfter(current) &&
      a.effectiveDue.isAfter(current);

  static DateTime _displayedDue(Assignment a, DateTime current) {
    if (a is ExamAssignment) {
      return a.isInProgressAt(current) ? a.endTime : a.due;
    }
    return _isInLateWindow(a, current) ? a.effectiveDue : a.due;
  }

  static DateTime _nextTransition(Assignment a, DateTime current) {
    if (a is ExamAssignment) {
      return a.due.isAfter(current) ? a.due : a.endTime;
    }
    return a.due.isAfter(current) ? a.due : a.effectiveDue;
  }

  static DateTime _hardExpiry(Assignment a) {
    if (a is ExamAssignment) {
      return a.endTime.isAfter(a.due) ? a.endTime : a.due;
    }
    return a.effectiveDue;
  }

  static String _dueLabel(Assignment a, DateTime current) {
    if (a is ExamAssignment && a.isInProgressAt(current)) {
      return '进行中 · 至 ${_formatShortDue(a.endTime, current)}';
    }
    if (_isInLateWindow(a, current)) {
      return '迟交 ${_formatShortDue(a.effectiveDue, current)}';
    }
    return _formatShortDue(_displayedDue(a, current), current);
  }

  static DateTime? _soonestTransition(
    Iterable<Assignment> visibleAssignments,
    bool Function(Assignment) isCompleted,
    DateTime current,
  ) {
    DateTime? soonest;
    for (final a in visibleAssignments) {
      if (isCompleted(a) || !_isActiveDeadline(a, current)) continue;
      final transition = _nextTransition(a, current);
      if (!transition.isAfter(current)) continue;
      if (soonest == null || transition.isBefore(soonest)) {
        soonest = transition;
      }
    }
    return soonest;
  }

  /// Builds CoreSpotlight deadline entries (one per-course `DDL: <course>`
  /// summary plus individual soonest deadline items, display-only metadata).
  static List<Map<String, Object>> serializeDeadlines(
    Iterable<Assignment> visibleAssignments,
    bool Function(Assignment) isCompleted, {
    DateTime? now,
    int maxIndividualItems = 30,
  }) {
    final current = now ?? DateTime.now();
    final upcoming = <Assignment>[
      for (final a in visibleAssignments)
        if (!isCompleted(a) && _isActiveDeadline(a, current)) a,
    ]..sort((a, b) {
        final cmp = _displayedDue(a, current).compareTo(
          _displayedDue(b, current),
        );
        return cmp != 0
            ? cmp
            : AssignmentOverrides.keyFor(a).compareTo(
                AssignmentOverrides.keyFor(b),
              );
      });

    if (upcoming.isEmpty) return const <Map<String, Object>>[];

    final byCourse = <String, List<Assignment>>{};
    final displayCourseByGroup = <String, String>{};
    for (final item in upcoming) {
      final rawCourse = _normalizeCourse(item.course);
      final course = rawCourse.isNotEmpty ? rawCourse : item.kind.label;
      final groupKey = course.toLowerCase();
      displayCourseByGroup.putIfAbsent(groupKey, () => course);
      byCourse.putIfAbsent(groupKey, () => <Assignment>[]).add(item);
    }

    final result = <Map<String, Object>>[];

    // 1. Per-course summary items (`DDL: <course> — <next> (<due>)`).
    for (final entry in byCourse.entries) {
      final course = displayCourseByGroup[entry.key]!;
      final items = entry.value;
      final first = items.first;
      final firstDisplayedDue = _displayedDue(first, current);
      final firstDue = _dueLabel(first, current);
      final title = items.length == 1
          ? 'DDL: $course — ${first.title} ($firstDue)'
          : 'DDL: $course — ${first.title} ($firstDue) · 共 ${items.length} 项';
      final preview = items.take(3).map((a) => a.title).join(' · ');
      final firstPlatform = first.platform.trim();
      final subtitle = items.length == 1
          ? (firstPlatform.isEmpty
              ? first.kind.label
              : '${first.kind.label} · $firstPlatform')
          : preview;
      final aliases = _courseAliases(course);
      final keywordSeen = <String>{};
      final keywords = <String>[];
      void addKw(String v) {
        final t = v.trim();
        if (t.isEmpty) return;
        if (keywordSeen.add(t.toLowerCase())) keywords.add(t);
      }

      for (final alias in aliases) {
        addKw(alias);
      }
      addKw('ddl');
      addKw('deadline');
      for (final a in items.take(5)) {
        addKw(a.title);
        addKw(a.platform);
        addKw(a.kind.label);
        if (_isInLateWindow(a, current)) {
          addKw('迟交');
        } else if (a is ExamAssignment && a.isInProgressAt(current)) {
          addKw('进行中');
        }
      }

      result.add(<String, Object>{
        'id': 'deadline.course.${_courseKey(course)}',
        'title': title,
        'subtitle': subtitle,
        'group': 'Deadline',
        'aliases': aliases,
        'keywords': List<String>.unmodifiable(keywords),
        'rankingHint': 95,
        'dueAt': firstDisplayedDue.toUtc().millisecondsSinceEpoch / 1000,
        'expiresAt':
            _nextTransition(first, current).toUtc().millisecondsSinceEpoch /
                1000,
      });
    }

    // 2. Individual upcoming deadline items (`DDL: <course> · <title> (<due>)`).
    for (final a in upcoming.take(maxIndividualItems)) {
      final rawCourse = _normalizeCourse(a.course);
      final course = rawCourse.isNotEmpty ? rawCourse : a.kind.label;
      final displayedDue = _displayedDue(a, current);
      final dueLabel = _dueLabel(a, current);
      final aliases = _courseAliases(course);
      final keywordSeen = <String>{};
      final keywords = <String>[];
      void addKw(String v) {
        final t = v.trim();
        if (t.isEmpty) return;
        if (keywordSeen.add(t.toLowerCase())) keywords.add(t);
      }

      for (final alias in aliases) {
        addKw(alias);
      }
      addKw('ddl');
      addKw('deadline');
      addKw(a.title);
      addKw(a.platform);
      addKw(a.kind.label);
      if (_isInLateWindow(a, current)) {
        addKw('迟交');
      } else if (a is ExamAssignment && a.isInProgressAt(current)) {
        addKw('进行中');
      }

      final platform = a.platform.trim();
      result.add(<String, Object>{
        'id': 'deadline.item.${AssignmentOverrides.keyFor(a)}',
        'title': 'DDL: $course · ${a.title} ($dueLabel)',
        'subtitle':
            platform.isEmpty ? a.kind.label : '${a.kind.label} · $platform',
        'group': 'Deadline',
        'aliases': aliases,
        'keywords': List<String>.unmodifiable(keywords),
        'rankingHint': 85,
        'dueAt': displayedDue.toUtc().millisecondsSinceEpoch / 1000,
        'expiresAt': _hardExpiry(a).toUtc().millisecondsSinceEpoch / 1000,
      });
    }

    return result;
  }

  /// Removes all TechPie command items from Spotlight.
  Future<void> clearCommands() {
    if (!_enabled || _disposed) return Future<void>.value();
    _lastSyncedDigest = null;
    _writes = _writes.then((_) async {
      if (_disposed) return;
      try {
        await _channel.invokeMethod<bool>('clearItems');
      } on MissingPluginException {
        // Native bridge unavailable.
      } on PlatformException {
        // Best-effort cleanup.
      }
    });
    return _writes;
  }

  /// Converts a single [DesktopCommandItem] into the wire format expected by
  /// `SpotlightBridge.swift`, or `null` if its ID or title is empty.
  static Map<String, Object>? serializeCommand(DesktopCommandItem item) {
    final id = item.id.trim();
    final title = item.title.trim();
    if (id.isEmpty || title.isEmpty) return null;

    final aliasSeen = <String>{};
    final aliases = <String>[];
    for (final raw in item.aliases) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      if (aliasSeen.add(trimmed.toLowerCase())) {
        aliases.add(trimmed);
      }
    }

    final keywordSeen = <String>{};
    final keywords = <String>[];
    void addKeyword(String value) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return;
      if (keywordSeen.add(trimmed.toLowerCase())) {
        keywords.add(trimmed);
      }
    }

    for (final alias in aliases) {
      addKeyword(alias);
    }
    for (final raw in item.keywords) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      addKeyword(trimmed);
      final joined = trimmed.replaceAll(RegExp(r"[\s'\u2019\u3000]+"), '');
      if (joined != trimmed) {
        addKeyword(joined);
      }
    }

    return <String, Object>{
      'id': id,
      'title': title,
      'subtitle': item.subtitle.trim(),
      'group': item.group.trim(),
      'aliases': List<String>.unmodifiable(aliases),
      'keywords': List<String>.unmodifiable(keywords),
      'rankingHint': rankingHintFor(id),
    };
  }

  /// Converts [DesktopCommandItem]s into the wire format expected by
  /// `SpotlightBridge.swift`.
  ///
  /// Spaced multi-syllable Pinyin keywords (e.g. `"ke biao"`) are expanded to
  /// emit both the spaced form (matched by live Chinese IME preedit in
  /// Spotlight) and the joined form (`"kebiao"`, matched when typed without
  /// spaces).
  static List<Map<String, Object>> serializeCommands(
    List<DesktopCommandItem> items,
  ) {
    final seen = <String>{};
    final result = <Map<String, Object>>[];
    for (final item in items) {
      final serialized = serializeCommand(item);
      if (serialized == null) continue;
      final id = serialized['id'] as String;
      if (!seen.add(id)) continue;
      result.add(serialized);
    }
    return result;
  }

  Future<void> _handleMethodCall(MethodCall call) async {
    if (_disposed) return;
    if (call.method == 'openCommand') {
      final raw = call.arguments;
      if (raw is String && raw.trim().isNotEmpty) {
        _pendingCommandId = raw.trim();
        _flushPendingCommand();
      }
    }
  }

  Future<void> _consumePendingCommand() async {
    if (_disposed || !_enabled) return;
    try {
      final raw = await _channel.invokeMethod<String>('consumePendingCommand');
      if (_disposed) return;
      if (raw != null && raw.trim().isNotEmpty) {
        _pendingCommandId = raw.trim();
        _flushPendingCommand();
      }
    } on MissingPluginException {
      // Native bridge unavailable.
    } on PlatformException {
      // Best-effort cold-start check.
    }
  }

  void _flushPendingCommand() {
    final commandId = _pendingCommandId;
    final handler = _onOpenCommand;
    if (_disposed || commandId == null || handler == null) return;
    _pendingCommandId = null;
    if (_enabled) {
      unawaited(_acknowledgePendingCommand());
    }
    handler(commandId);
  }

  Future<void> _acknowledgePendingCommand() async {
    try {
      await _channel.invokeMethod<void>('acknowledgePendingCommand');
    } on MissingPluginException {
      // Native bridge unavailable.
    } on PlatformException {
      // Best-effort ack.
    }
  }

  void dispose() {
    _disposed = true;
    _deadlineRefreshTimer?.cancel();
    _deadlineRefreshTimer = null;
    if (_observerRegistered) {
      WidgetsBinding.instance.removeObserver(this);
      _observerRegistered = false;
    }
    _onOpenCommand = null;
    _isDeadlinesAllowed = null;
    _assignments?.removeListener(_onAssignmentsChanged);
    _assignments = null;
    if (_initialized && _enabled) {
      _channel.setMethodCallHandler(null);
    }
  }
}
