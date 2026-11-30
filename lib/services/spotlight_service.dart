import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/assignment.dart';
import '../widgets/app_shell/desktop/desktop_command_palette.dart';
import 'assignment_service.dart';

typedef SpotlightCommandHandler = void Function(String commandId);

/// Mirrors desktop command-palette entries into macOS Spotlight via
/// `techpie/spotlight` and forwards Spotlight item activations back to Flutter.
///
/// Only non-sensitive command metadata (ID, title, subtitle, group, keywords)
/// is sent to CoreSpotlight.
final class SpotlightService {
  SpotlightService({
    MethodChannel? channel,
    bool? enabled,
  })  : _channel = channel ?? const MethodChannel('techpie/spotlight'),
        _enabled =
            enabled ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS);

  final MethodChannel _channel;
  final bool _enabled;

  bool get enabled => _enabled;

  SpotlightCommandHandler? _onOpenCommand;
  AssignmentService? _assignments;
  String? _pendingCommandId;
  String? _lastSyncedDigest;
  String? _lastDeadlinesDigest;
  bool _initialized = false;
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

    _channel.setMethodCallHandler(_handleMethodCall);
    unawaited(_consumePendingCommand());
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
        await _channel.invokeMethod<bool>('syncItems', payload);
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
  void attachAssignments(AssignmentService assignments) {
    if (_disposed || !_enabled) return;
    if (identical(_assignments, assignments)) return;
    _assignments?.removeListener(_onAssignmentsChanged);
    _assignments = assignments;
    assignments.addListener(_onAssignmentsChanged);
    _onAssignmentsChanged();
  }

  void _onAssignmentsChanged() {
    final assignments = _assignments;
    if (_disposed || !_enabled || assignments == null) return;
    if (!assignments.hasCachedData) {
      unawaited(clearDeadlines());
      return;
    }
    unawaited(
      syncDeadlines(
        assignments.visibleAssignments,
        assignments.isCompleted,
      ),
    );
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
      now: now,
    );
    final digest = jsonEncode(payload);
    if (digest == _lastDeadlinesDigest) return _writes;
    _lastDeadlinesDigest = digest;

    _writes = _writes.then((_) async {
      if (_disposed) return;
      try {
        await _channel.invokeMethod<bool>('syncDeadlines', payload);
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

  static final RegExp _courseCodePrefix = RegExp(r'^([A-Za-z]{2,6}\d{3,4}[A-Za-z]?)\b');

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

  static String _courseKey(String course) =>
      course.toLowerCase().replaceAll(RegExp(r'\s+'), '_');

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
    add(course);
    final codeMatch = _courseCodePrefix.firstMatch(course);
    if (codeMatch != null) {
      final code = codeMatch.group(1)!;
      add('ddl:$code');
      add('ddl: $code');
      add(code);
    }
    return List<String>.unmodifiable(aliases);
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
        if (!isCompleted(a) &&
            !a.isExpiredAt(current) &&
            a.effectiveDue.isAfter(current))
          a,
    ]..sort((a, b) {
        final cmp = a.effectiveDue.compareTo(b.effectiveDue);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });

    if (upcoming.isEmpty) return const <Map<String, Object>>[];

    final byCourse = <String, List<Assignment>>{};
    for (final item in upcoming) {
      final course =
          item.course.trim().isNotEmpty ? item.course.trim() : item.kind.label;
      byCourse.putIfAbsent(course, () => <Assignment>[]).add(item);
    }

    final result = <Map<String, Object>>[];

    // 1. Per-course summary items (`DDL: <course> — <next> (<due>)`).
    for (final entry in byCourse.entries) {
      final course = entry.key;
      final items = entry.value;
      final first = items.first;
      final last = items.last;
      final firstDue = _formatShortDue(first.effectiveDue, current);
      final title = items.length == 1
          ? 'DDL: $course — ${first.title} ($firstDue)'
          : 'DDL: $course — ${first.title} ($firstDue) · 共 ${items.length} 项';
      final preview = items.take(3).map((a) => a.title).join(' · ');
      final subtitle = items.length == 1
          ? '${first.kind.label} · ${first.platform}'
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
      addKw('作业');
      for (final a in items.take(5)) {
        addKw(a.title);
        addKw(a.platform);
      }

      result.add(<String, Object>{
        'id': 'deadline.course.${_courseKey(course)}',
        'title': title,
        'subtitle': subtitle,
        'group': 'Deadlines',
        'aliases': aliases,
        'keywords': List<String>.unmodifiable(keywords),
        'rankingHint': 95,
        'dueAt': first.effectiveDue.toUtc().millisecondsSinceEpoch / 1000,
        'expiresAt': last.effectiveDue
                .add(const Duration(hours: 24))
                .toUtc()
                .millisecondsSinceEpoch /
            1000,
      });
    }

    // 2. Individual upcoming deadline items (`DDL: <course> · <title> (<due>)`).
    for (final a in upcoming.take(maxIndividualItems)) {
      final course =
          a.course.trim().isNotEmpty ? a.course.trim() : a.kind.label;
      final dueLabel = _formatShortDue(a.effectiveDue, current);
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

      result.add(<String, Object>{
        'id': 'deadline.item.${a.id}',
        'title': 'DDL: $course · ${a.title} ($dueLabel)',
        'subtitle': '${a.kind.label} · ${a.platform}',
        'group': 'Deadlines',
        'aliases': aliases,
        'keywords': List<String>.unmodifiable(keywords),
        'rankingHint': 85,
        'dueAt': a.effectiveDue.toUtc().millisecondsSinceEpoch / 1000,
        'expiresAt': a.effectiveDue
                .add(const Duration(hours: 24))
                .toUtc()
                .millisecondsSinceEpoch /
            1000,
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
    _onOpenCommand = null;
    _assignments?.removeListener(_onAssignmentsChanged);
    _assignments = null;
    if (_initialized && _enabled) {
      _channel.setMethodCallHandler(null);
    }
  }
}
