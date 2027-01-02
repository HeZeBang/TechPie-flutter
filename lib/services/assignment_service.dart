import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../features/campus_card/core/async_mutex.dart';
import '../models/assignment.dart';
import '../models/assignment_overrides.dart';
import '../models/campus_identity.dart';
import '../models/graduate_schedule.dart';
import '../models/third_party_account.dart';
import '../utils/isolate_runner.dart';
import 'api_base_url.dart';
import 'auth_service.dart';
import 'campus/eams_schedule_parser.dart';
import 'ecourse_client.dart';
import 'gradescope_scores.dart';
import 'graduate_schedule_client.dart';
import 'http_client.dart';
import 'schedule_service.dart';
import 'session/session_tree.dart';
import 'storage_service.dart';
import 'third_party_auth_service.dart';

typedef _ExamSelection = ({
  CampusScheduleSource source,
  String? semesterId,
  bool graduate,
});
typedef _ExamResult = ({
  _ExamSelection selection,
  String? idsSession,
  List<Assignment> items,
});

enum AssignmentRefreshOutcome {
  succeeded,
  partiallySucceeded,
  failed,
  noSources,
}

class AssignmentService extends ChangeNotifier {
  final StorageService _storage;
  final LoggingHttpClient _http;
  final AuthService _auth;
  final ThirdPartyAuthService _tpAuth;
  final ScheduleService _schedule;
  final Future<List<Assignment>> Function()? blackboardDeadlines;
  final bool _syncReminders;
  final DateTime Function() _now;

  List<Assignment> _assignments = const [];
  List<Assignment> _remoteAssignments = const [];
  bool? _displayedGraduateExams;
  Map<String, CustomDeadline>? _customDeadlines;
  Map<String, DeadlineReminderChange> _customReminderChanges = {};
  late final _writes = AsyncMutex();
  late final _snapshotWrites = AsyncMutex();
  List<Assignment>? _visibleAssignments;
  int _pendingHides = 0;
  AssignmentOverrides _overrides = AssignmentOverrides();
  int _reminderChangesRevision = 0;
  bool _loading = false;
  Completer<Map<String, AssignmentRefreshOutcome>>? _refreshCompletion;
  String? _refreshPlatform;
  bool _examRefetchPending = false;
  int? _refreshEpoch;
  int _identityEpoch = 0;
  int _gradescopeRefresh = 0;
  bool _hasCachedData = false;
  bool _cacheHydrated = false;
  bool _refetchPending = false;
  bool _signedOut = false;
  bool _disposed = false;
  String? _primaryIdentity;
  Map<String, String> _sourceIdentities = {};
  Map<String, String> _hiddenSourceIdentities = {};
  String? _error;
  // Per-platform error messages (keyed by lowercase platform id).
  final Map<String, String> _platformErrors = {};

  String get _baseUrl => apiBaseUrl(_storage);

  List<Assignment> get assignments => _assignments;

  /// Same list as [assignments] but with locally hidden ids filtered out.
  /// Use this in UI; use [assignments] only for places that need the raw
  /// (e.g. the hidden-list screen).
  List<Assignment> get visibleAssignments => _visibleAssignments ??= List.unmodifiable(
        _assignments.where((assignment) => !isHidden(assignment)),
      );

  AssignmentOverrides get overrides => _overrides;

  bool get loading => _loading;
  int get identityEpoch => _identityEpoch;

  bool get supportsEcourseSync =>
      _sourcePlatform('ecourse') == ThirdPartyPlatform.ids.id;
  int get reminderChangesRevision => _reminderChangesRevision;
  bool get hasCachedData => _hasCachedData || _customDeadlines != null;
  String? get customDeadlineOwner => _primaryIdentity;
  String? get error => _error;
  Map<String, String> get platformErrors => Map.unmodifiable(_platformErrors);

  bool isCompleted(Assignment a) =>
      _overrides.effectiveCompleted(a, reminderKey: reminderKeyFor(a));
  bool hasCompletionOverride(Assignment a) =>
      _overrides.hasCompletionOverride(a, reminderKey: reminderKeyFor(a));
  bool isHidden(Assignment a) {
    final key = AssignmentOverrides.keyFor(a);
    final scoped = _overrides.scopedHidden;
    return _overrides.hidden.contains(key) ||
        (scoped.isNotEmpty &&
            (scoped.contains(_scopedHiddenKey(key)) ||
                (a.hydroDomain != null &&
                    scoped.contains(_scopedHiddenKey(_hiddenAssignmentKey(a))))));
  }

  Set<String> get hiddenKeys {
    final currentHydroKeys = {
      for (final item in _assignments)
        if (item.hydroDomain != null)
          _hiddenAssignmentKey(item): AssignmentOverrides.keyFor(item),
    };
    return {
      ..._overrides.hidden,
      for (final key in _activeScopedHiddenKeys()) currentHydroKeys[key] ?? key,
    };
  }

  Iterable<String> _activeScopedHiddenKeys() sync* {
    for (final stored in _overrides.scopedHidden) {
      final separator = stored.indexOf(':');
      if (separator < 0) continue;
      final key = stored.substring(separator + 1);
      if (stored == _scopedHiddenKey(key)) yield key;
    }
  }

  String _hiddenAssignmentKey(Assignment item) {
    final domain = item.hydroDomain;
    if (domain == null) return AssignmentOverrides.keyFor(item);
    // A Hydro row can acquire a domain prefix when another domain uses the
    // same ID. The hide should follow the course domain and original ID.
    final prefix = '$domain:';
    final rawId =
        item.id.startsWith(prefix) ? item.id.substring(prefix.length) : item.id;
    return '${item.platform}:$domain:$rawId';
  }

  String _hiddenSource(String key) => _sourcePlatform(key.split(':').first.toLowerCase());

  String _hiddenKeyFor(String key, String? primary, Map<String, String> sources) {
    final source = _hiddenSource(key);
    final scope = _hash(jsonEncode([primary, source, sources[source]]));
    return '$scope:$key';
  }

  String _scopedHiddenKey(String key) =>
      _hiddenKeyFor(key, _primaryIdentity, _hiddenSourceIdentities);

  bool _canScopeHidden(String key, Map<String, String> sources) {
    final source = _hiddenSource(key);
    return source == 'custom' || sources.containsKey(source);
  }

  CustomDeadline? findCustomDeadline(String id) => _customDeadlines?[id];

  Assignment? findImportedDeadline(Assignment assignment) =>
      _assignments.where((item) => _sameImportedDeadline(item, assignment)).firstOrNull;

  static bool _sameImportedDeadline(Assignment item, Assignment assignment) =>
      item.kind == DeadlineKind.assignment &&
      item.id == assignment.id &&
      item.platform.toLowerCase() == assignment.platform.toLowerCase();

  bool hasImportedDeadlineSourceEdit(Assignment assignment) {
    final edit = _overrides.edits[_importedEditKey(assignment)];
    return edit?.title != null ||
        edit?.course != null ||
        edit?.due != null ||
        edit?.lateDue != null ||
        (edit?.clearLateDue ?? false);
  }

  void _rebuildAssignments() {
    _visibleAssignments = null;
    _displayedGraduateExams = _graduateExamSource;
    _assignments = List.unmodifiable(
      <Assignment>[
        for (final source in _remoteAssignments)
          if (source is! ExamAssignment ||
              _displayedGraduateExams == null ||
              source.semesterId.startsWith(graduateSemesterPrefix) == _displayedGraduateExams)
            if (source.kind == DeadlineKind.assignment && _overrides.edits.isNotEmpty)
              _overrides.applyEdit(source, _importedEditKey(source))
            else
              source,
        ...?_customDeadlines?.values,
      ]..sort((a, b) => a.due.compareTo(b.due)),
    );
  }

  String scopedKeyFor(Assignment assignment) => _scopedAssignmentKey(
        AssignmentOverrides.keyFor(assignment),
        assignment.platform,
      );

  String _scopedAssignmentKey(String key, String platform) => jsonEncode([
        _primaryIdentity,
        _sourceIdentities[_sourcePlatform(platform)],
        key,
      ]);

  String reminderKeyFor(Assignment assignment) =>
      _hash(scopedKeyFor(assignment));

  String _importedEditKey(Assignment assignment) {
    final platform = assignment.platform.toLowerCase();
    return _hash(_scopedAssignmentKey('$platform:${assignment.id}', platform));
  }

  // A reminder can have pending detail and completion changes at the same time.
  String _importedReminderEditKey(Assignment assignment) =>
      'edit:${_importedEditKey(assignment)}';

  String? _reminderKeyForOverride(String key) {
    final separator = key.indexOf(':');
    if (separator < 0) return null;
    return _hash(_scopedAssignmentKey(key, key.substring(0, separator)));
  }

  ({
    Map<String, DeadlineReminderChange> changes,
    Duration? nextRemoval,
  }) get reminderSyncWork {
    final changes = {
      for (final entry
          in _activeOverrideReminderKeys(_overrides.reminderChanges.keys).entries)
        entry.value: _overrides.reminderChanges[entry.key]!,
      for (final entry in _customReminderChanges.entries)
        if (entry.value != DeadlineReminderChange.edit) entry.key: entry.value,
    };
    final now = _now().millisecondsSinceEpoch;
    int? nextRemoval;
    for (final entry
        in _activeOverrideReminderKeys(_overrides.reminderRemovals.keys).entries) {
      final after = _overrides.reminderRemovals[entry.key]!.after;
      if (after <= now) {
        changes[entry.value] = DeadlineReminderChange.remove;
      } else if (nextRemoval == null || after < nextRemoval) {
        nextRemoval = after;
      }
    }
    return (
      changes: changes,
      nextRemoval: nextRemoval == null ? null : Duration(milliseconds: nextRemoval - now),
    );
  }

  // Read after any local undo that has already started persisting.
  Future<({Map<String, DeadlineReminderChange> changes, Duration? nextRemoval})>
      readReminderSyncWork() => _writes.protect(() async => reminderSyncWork);

  Map<String, Assignment> get pendingReminderEdits => {
        if (_customReminderChanges.containsValue(DeadlineReminderChange.edit))
          for (final deadline in _customDeadlines?.values ?? const <CustomDeadline>[])
            if (_customReminderChanges.containsKey(_reminderEditKey(deadline.id)))
              reminderKeyFor(deadline): deadline,
        if (_overrides.reminderChanges.containsValue(DeadlineReminderChange.edit))
          for (final assignment in _assignments)
            if (assignment.kind == DeadlineKind.assignment &&
                _overrides.reminderChanges.containsKey(_importedReminderEditKey(assignment)))
              reminderKeyFor(assignment): assignment,
      };

  // Details and completion changes can both be pending for the same deadline.
  static String _reminderEditKey(String id) => 'edit:$id';

  static String _hash(String value) => sha256.convert(utf8.encode(value)).toString();

  String _reminderSourceScope(String source) =>
      _hash(jsonEncode([_primaryIdentity, source, _sourceIdentities[source]]));

  String _overrideReminderKey(Assignment assignment, String reminderKey) =>
      '${_reminderSourceScope(_sourcePlatform(assignment.platform))}:$reminderKey';

  // Retry changes from the current account and bindings even when a refresh
  // or semester switch has removed the original assignment from the list.
  Map<String, String> _activeOverrideReminderKeys(Iterable<String> storedKeys) {
    if (storedKeys.isEmpty) return const {};
    final scopes = {
      'custom',
      ...ThirdPartyPlatform.values.map((platform) => platform.id),
      ..._remoteAssignments.map((assignment) => _sourcePlatform(assignment.platform)),
    }.map(_reminderSourceScope).toSet();
    return {
      for (final storedKey in storedKeys)
        if (storedKey.split(':') case [final scope, final reminderKey]
            when scopes.contains(scope))
          storedKey: reminderKey,
    };
  }

  static String _sourcePlatform(String platform) => switch (platform) {
        'blackboard' || 'exam' || EcourseClient.platform => ThirdPartyPlatform.ids.id,
        _ => platform,
      };

  AssignmentService(
    this._storage,
    this._http,
    this._auth,
    this._tpAuth,
    this._schedule, {
    this.blackboardDeadlines,
    bool syncReminders = false,
    DateTime Function() now = DateTime.now,
  })  : _syncReminders = syncReminders,
        _now = now {
    _primaryIdentity = _auth.session?.userId;
    _sourceIdentities = _currentSources();
    _hiddenSourceIdentities = _currentHiddenSources();
    _lastConfiguredSources = _configuredSources;
    // Refetch when bindings or auth change *after* initial app boot.
    // The initial fetch is kicked off explicitly from main.dart so we
    // don't double-fire during service initialization.
    _tpAuth.addListener(_onBindingsOrAuthChanged);
    _auth.addListener(_onBindingsOrAuthChanged);
    _schedule.addListener(_onScheduleChanged);
  }

  bool _autoRefetchEnabled = false;
  bool _startupSourcesChanged = false;
  Set<String> _lastConfiguredSources = const {};
  _ExamSelection? _lastRefetchedExamSelection;

  /// Allow auto-refetch on auth/binding changes. Call after the first
  /// explicit fetch from app boot has been kicked off.
  void enableAutoRefetch() {
    _autoRefetchEnabled = true;
    _lastRefetchedExamSelection = _examSelection;
    // Cloud restore can change bindings during or after the initial fetch,
    // while listener-triggered refreshes are still disabled.
    if (_startupSourcesChanged && !_signedOut && _configuredSources.isNotEmpty) {
      unawaited(fetchAssignments());
    }
  }

  /// Queue a refetch during an active sync only when the identity changes.
  void _onBindingsOrAuthChanged() {
    final primary = _auth.session?.userId;
    final sources = _currentSources();
    final primaryChanged = primary != _primaryIdentity;
    final changed = <String>{
      for (final key in {..._sourceIdentities.keys, ...sources.keys})
        if (_sourceIdentities[key] != sources[key]) key,
    };
    final nextConfigured = _configuredSources;
    final configuredChanged = !setEquals(_lastConfiguredSources, nextConfigured);
    _lastConfiguredSources = nextConfigured;
    if (primaryChanged || changed.isNotEmpty || configuredChanged) {
      final wasSignedIn = _primaryIdentity != null;
      final previousHiddenSources = _hiddenSourceIdentities;
      _primaryIdentity = primary;
      _sourceIdentities = sources;
      _hiddenSourceIdentities = _currentHiddenSources();
      if (_cacheHydrated) {
        _queueHiddenMigration(
          guestSources: !wasSignedIn && primary != null ? previousHiddenSources : null,
        );
        _identityEpoch++;
        if (!_autoRefetchEnabled) _startupSourcesChanged = true;
        if (primaryChanged) {
          _signedOut = wasSignedIn && primary == null;
        }
        if (primary != null) _signedOut = false;
        if (primaryChanged) {
          _remoteAssignments = const [];
        } else {
          final hydro = _tpAuth.account(ThirdPartyPlatform.hydro);
          final retainedHydroDomains = hydro != null &&
                  previousHiddenSources['hydro'] == _hiddenSourceIdentities['hydro']
              ? hydro.hydroDomains ?? const <String>[]
              : const <String>[];
          _remoteAssignments = _remoteAssignments.where((assignment) {
            final source = _sourcePlatform(assignment.platform.toLowerCase());
            return !changed.contains(source) ||
                (source == 'hydro' && retainedHydroDomains.contains(assignment.hydroDomain));
          }).toList();
        }
        if (primaryChanged) {
          _loadCustomDeadlines();
          _hasCachedData = false;
          unawaited(_snapshotWrites.protect(_storage.clearCachedAssignments));
        } else if (_hasCachedData) {
          unawaited(
            _saveSnapshot(_remoteAssignments, epoch: _identityEpoch).catchError((Object error) {
              debugPrint('Could not save deadline cache: ${error.runtimeType}');
            }),
          );
        }
        _rebuildAssignments();
        notifyListeners();
      }
    }
    if (!_autoRefetchEnabled) return;
    if (_signedOut) return;
    if (_loading) {
      // Renewal status notifications must not retry the active sync.
      if (primaryChanged || changed.isNotEmpty || configuredChanged) {
        _refetchPending = true;
      }
      return;
    }
    if (!_schedule.suppressAssignmentRefetch) _lastRefetchedExamSelection = _examSelection;
    unawaited(fetchAssignments());
  }

  /// Who each binding is, not which session it holds. Token rotations and
  /// derived campus sessions must not count as an account change.
  Map<String, String> _currentSources() => {
        for (final account in _tpAuth.accounts)
          account.platform.id: jsonEncode([
            account.account,
            account.hydroOrigin,
            account.hydroDomains,
          ]),
      };

  // A Hydro account can subscribe to different course domains over time.
  // The account and its server identify the owner of its hidden deadlines.
  Map<String, String> _currentHiddenSources() => {
        for (final account in _tpAuth.accounts)
          account.platform.id: jsonEncode([
            account.account,
            if (account.platform == ThirdPartyPlatform.hydro)
              (account.hydroOrigin ?? 'https://acm.shanghaitech.edu.cn')
                  .replaceAll(RegExp(r'/+$'), ''),
          ]),
      };

  /// Wait for the timetable switch to finish priming EAMS before fetching
  /// exams for the new selection.
  void _onScheduleChanged() {
    // Reminders and Deadline read all terms. Hide the previous system's
    // exams immediately, even if the next refresh fails or is still pending.
    if (_displayedGraduateExams != _graduateExamSource &&
        _remoteAssignments.any((a) => a is ExamAssignment)) {
      _rebuildAssignments();
      notifyListeners();
    }
    if (!_autoRefetchEnabled) return;
    if (_schedule.suppressAssignmentRefetch) return;
    final selection = _examSelection;
    if (selection == _lastRefetchedExamSelection) return;
    _lastRefetchedExamSelection = selection;
    if (_signedOut || !_tpAuth.hasIdsBinding) return;
    if (_loading) {
      _examRefetchPending = true;
      return;
    }
    unawaited(fetchPlatform('exam'));
  }

  @override
  void dispose() {
    _disposed = true;
    _tpAuth.removeListener(_onBindingsOrAuthChanged);
    _auth.removeListener(_onBindingsOrAuthChanged);
    _schedule.removeListener(_onScheduleChanged);
    super.dispose();
  }

  /// Clear fetched deadlines (called on primary logout).
  Future<void> clearCache() async {
    _identityEpoch++;
    _hasCachedData = false;
    _remoteAssignments = const [];
    _rebuildAssignments();
    _platformErrors.clear();
    _error = null;
    await _snapshotWrites.protect(_storage.clearCachedAssignments);
    if (!_disposed) notifyListeners();
  }

  Future<void> _saveSnapshot(List<Assignment> items, {required int epoch}) =>
      _snapshotWrites.protect(() async {
        if (!_hasRefreshIdentity(epoch)) return;
        if (items.length < 20) {
          await _storage.saveCachedAssignments(
            items.map((item) => item.toJson()).toList(),
          );
          return;
        }
        final encoded = await _encodeSnapshot(items);
        if (_hasRefreshIdentity(epoch)) {
          await _storage.saveCachedAssignmentsJson(encoded);
        }
      });

  static Future<String> _encodeSnapshot(List<Assignment> items) =>
      runOffMainIsolate(() => jsonEncode(items.map((item) => item.toJson()).toList()));

  /// Hydrate from local cache so the UI doesn't flash empty on app start
  /// or tab switch. Safe to call before login. Also loads overrides.
  void loadCached() {
    _cacheHydrated = true;
    _hasCachedData = _storage.hasCachedAssignments;
    _overrides = _storage.loadAssignmentOverrides();
    _queueHiddenMigration();
    _migrateLegacyReminderCompletions();
    _remoteAssignments = _storage
        .loadCachedAssignments()
        .map(Assignment.fromJson)
        .toList();
    _loadCustomDeadlines();
    _rebuildAssignments();
    notifyListeners();
  }

  bool _moveGuestHidden(
    Map<String, String> previous,
    Map<String, String> current,
    String primary,
  ) {
    var changed = false;
    final hidden = _overrides.scopedHidden;
    for (final stored in hidden.toList()) {
      final separator = stored.indexOf(':');
      if (separator < 0) continue;
      final key = stored.substring(separator + 1);
      final source = _hiddenSource(key);
      if (previous[source] == null ||
          previous[source] != current[source] ||
          stored != _hiddenKeyFor(key, null, previous)) {
        continue;
      }
      hidden.remove(stored);
      hidden.add(_hiddenKeyFor(key, primary, current));
      changed = true;
    }
    return changed;
  }

  void _queueHiddenMigration({Map<String, String>? guestSources}) {
    final primary = _primaryIdentity;
    final sources = _hiddenSourceIdentities;
    final hasLegacy = _overrides.hidden.any((key) => _canScopeHidden(key, sources));
    final mayHaveGuestHides = guestSources != null && _overrides.scopedHidden.isNotEmpty;
    // A hide already saving can add an entry before this migration runs.
    if (!hasLegacy && !mayHaveGuestHides && _pendingHides == 0) return;

    unawaited(
      _writes.protect(() async {
        if (_disposed) return;
        final guestMoved = guestSources != null &&
            primary != null &&
            _moveGuestHidden(guestSources, sources, primary);
        // Bindings may be restored by cloud sync after the cache is hydrated.
        final known = _overrides.hidden.where((key) => _canScopeHidden(key, sources)).toList();
        if (known.isEmpty && !guestMoved) return;
        _overrides.scopedHidden.addAll(known.map((key) => _hiddenKeyFor(key, primary, sources)));
        _overrides.hidden.removeAll(known);
        _visibleAssignments = null;
        try {
          await _storage.saveAssignmentOverrides(_overrides);
        } catch (error) {
          debugPrint('Could not migrate legacy hidden deadlines: ${error.runtimeType}');
        }
        if (!_disposed) notifyListeners();
      }),
    );
  }

  void _migrateLegacyReminderCompletions() {
    if (_overrides.reminderCompletions.isEmpty) return;
    final migrated = <String, String>{};
    for (final entry in _overrides.completed.entries) {
      if (!entry.value) continue;
      final reminderKey = _reminderKeyForOverride(entry.key);
      if (reminderKey != null &&
          _overrides.reminderCompletions.containsKey(reminderKey)) {
        migrated[entry.key] = reminderKey;
      }
    }
    if (migrated.isEmpty) return;

    // Older builds stored Apple completions under an unscoped assignment key.
    // Move entries we can match to a reminder and preserve the other overrides.
    for (final entry in migrated.entries) {
      _overrides.scopedCompleted.putIfAbsent(entry.value, () => true);
      _overrides.completed.remove(entry.key);
    }
    unawaited(
      _writes.protect(() async {
        if (_disposed) return;
        try {
          await _storage.saveAssignmentOverrides(_overrides);
        } catch (error) {
          debugPrint('Could not migrate legacy reminder completions: ${error.runtimeType}');
        }
      }),
    );
  }

  void _loadCustomDeadlines() {
    final saved = _storage.loadCustomDeadlines(_primaryIdentity);
    _customDeadlines = saved?.deadlines;
    _customReminderChanges = saved?.reminderChanges ?? {};
  }

  Future<void> saveCustomDeadline({
    required String? owner,
    String? id,
    required String title,
    required DateTime due,
    String course = '',
    String? location,
    String notes = '',
  }) {
    final name = title.trim();
    if (name.isEmpty) throw ArgumentError.value(title, 'title', 'Required');
    return _mutateCustomDeadlines(owner, (deadlines, changes) {
      final previous = deadlines[id];
      if (id != null && previous == null) {
        throw StateError('Custom deadline no longer exists');
      }
      final deadlineId = id ?? _newCustomDeadlineId();
      deadlines[deadlineId] = CustomDeadline(
        id: deadlineId,
        title: name,
        course: course.trim(),
        due: due,
        location: location?.trim() ?? previous?.location ?? '',
        notes: notes.trim(),
        completed: previous?.completed ?? false,
        reminderCompletedAt: previous?.reminderCompletedAt,
      );
      if (_syncReminders && previous != null) {
        changes[_reminderEditKey(deadlineId)] = DeadlineReminderChange.edit;
      }
      return true;
    });
  }

  static String _newCustomDeadlineId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<void> deleteCustomDeadline(String id, {required String? owner}) =>
      _mutateCustomDeadlines(owner, (deadlines, changes) {
        final deleted = deadlines.remove(id);
        if (deleted == null) return false;
        if (_syncReminders) {
          changes.remove(_reminderEditKey(id));
          changes[reminderKeyFor(deleted)] = DeadlineReminderChange.remove;
        }
        return true;
      });

  Future<void> _mutateCustomDeadlines(
    String? owner,
    bool Function(
      Map<String, CustomDeadline>,
      Map<String, DeadlineReminderChange>,
    ) apply, {
    int? expectedEpoch,
  }) =>
      _writes.protect(() async {
        if (_disposed ||
            owner != _primaryIdentity ||
            (expectedEpoch != null && expectedEpoch != _identityEpoch)) {
          throw StateError('Deadline workspace changed');
        }
        final updated = {...?_customDeadlines};
        final changes = {..._customReminderChanges};
        if (!apply(updated, changes)) return;
        await _storage.saveCustomDeadlines(owner, updated.values, changes);
        if (_disposed || owner != _primaryIdentity) return;
        if (!mapEquals(_customDeadlines, updated)) {
          _customDeadlines = updated;
          _rebuildAssignments();
        }
        if (!mapEquals(_customReminderChanges, changes)) {
          _customReminderChanges = changes;
          _reminderChangesRevision++;
        }
        notifyListeners();
      });

  Future<void> _setCustomCompletion(String id, {bool? completed}) => _mutateCustomDeadlines(
        _primaryIdentity,
        (deadlines, changes) => _applyCustomCompletion(deadlines, changes, id, completed),
      );

  bool _applyCustomCompletion(
    Map<String, CustomDeadline> deadlines,
    Map<String, DeadlineReminderChange> changes,
    String id,
    bool? completed,
  ) {
    final deadline = deadlines[id];
    if (deadline == null) return false;
    final next = completed ?? !deadline.completed;
    if (deadline.completed == next) return false;
    deadlines[id] = deadline.withCompletion(
      next,
      reminderCompletedAt: deadline.reminderCompletedAt,
    );
    _recordReminderCompletion(changes, deadline, next);
    return true;
  }

  // -- Override mutators --

  Future<void> saveImportedDeadlineEdit(
    Assignment assignment, {
    required int epoch,
    String? title,
    String? course,
    String? notes,
    DateTime? due,
    DateTime? lateDue,
    bool clearLateDue = false,
  }) =>
      _changeImportedDeadlineEdit(assignment, epoch, (source, previous) {
        if (title?.trim().isEmpty ?? false) throw ArgumentError('请输入标题');
        if (lateDue != null && !source.supportsLateDue) {
          throw ArgumentError('此作业不支持迟交时间');
        }

        String? editedText(String? input, String original, String? existing) {
          if (input == null) return existing;
          final text = input.trim();
          return text == original.trim() ? null : text;
        }

        DateTime? editedTime(DateTime? input, DateTime? original, DateTime? existing) {
          if (input == null) return existing;
          return (original?.isAtSameMomentAs(input) ?? false) ? null : input.toLocal();
        }

        final nextDue = editedTime(due, source.due, previous?.due);
        final effectiveDue = nextDue ?? source.due;
        DateTime? nextLateDue;
        bool nextClearLateDue;
        if (clearLateDue) {
          nextLateDue = null;
          nextClearLateDue = source.lateDue != null;
        } else if (lateDue != null) {
          nextLateDue = editedTime(lateDue, source.lateDue, previous?.lateDue);
          nextClearLateDue = false;
        } else {
          nextLateDue = previous?.lateDue;
          nextClearLateDue = previous?.clearLateDue ?? false;
          final candidateLate = nextClearLateDue ? null : (nextLateDue ?? source.lateDue);
          if (source.supportsLateDue &&
              due != null &&
              candidateLate != null &&
              candidateLate.isBefore(effectiveDue)) {
            nextLateDue = null;
            nextClearLateDue = source.lateDue != null;
          }
        }

        final edit = (
          title: editedText(title, source.title, previous?.title),
          course: editedText(course, source.course, previous?.course),
          notes: editedText(notes, source.notes, previous?.notes),
          due: nextDue,
          lateDue: nextLateDue,
          clearLateDue: nextClearLateDue,
        );
        final effectiveLateDue =
            edit.clearLateDue ? null : (edit.lateDue ?? source.lateDue);
        if (source.supportsLateDue &&
            (due != null || lateDue != null) &&
            effectiveLateDue != null &&
            effectiveLateDue.isBefore(effectiveDue)) {
          throw ArgumentError('迟交截止时间不能早于普通截止时间');
        }
        return edit ==
                (
                  title: null,
                  course: null,
                  notes: null,
                  due: null,
                  lateDue: null,
                  clearLateDue: false,
                )
            ? null
            : edit;
      });

  Future<void> restoreImportedDeadline(Assignment assignment, {required int epoch}) =>
      _changeImportedDeadlineEdit(assignment, epoch, (_, previous) {
        final notes = previous?.notes;
        if (notes == null) return null;
        return (
          title: null,
          course: null,
          notes: notes,
          due: null,
          lateDue: null,
          clearLateDue: false,
        );
      });

  Future<void> _changeImportedDeadlineEdit(
    Assignment assignment,
    int epoch,
    AssignmentEdit? Function(Assignment, AssignmentEdit?) change,
  ) =>
      _mutateOverrides(
        (overrides) {
          final key = _importedEditKey(assignment);
          final source = _remoteAssignments
              .where((item) => _sameImportedDeadline(item, assignment))
              .firstOrNull;
          if (source == null) throw StateError('Imported deadline no longer exists');
          final previous = overrides.edits[key];
          final next = change(source, previous);
          if (next == previous) return false;
          if (next == null) {
            overrides.edits.remove(key);
          } else {
            overrides.edits[key] = next;
          }
          if (_syncReminders) {
            overrides.reminderChanges[_importedReminderEditKey(source)] =
                DeadlineReminderChange.edit;
          }
          return true;
        },
        expectedEpoch: epoch,
      );

  Future<void> _mutateOverrides(
    bool Function(AssignmentOverrides) apply, {
    int? expectedEpoch,
  }) {
    final epoch = _identityEpoch;
    final primary = _primaryIdentity;
    return _writes.protect(() async {
      if (_disposed ||
          epoch != _identityEpoch ||
          (expectedEpoch != null && expectedEpoch != _identityEpoch)) {
        if (expectedEpoch != null) throw StateError('Deadline workspace changed');
        return;
      }
      final updated = _overrides.copy();
      if (!apply(updated)) return;
      await _storage.saveAssignmentOverrides(updated);
      if (_disposed) return;
      final editsChanged = !mapEquals(_overrides.edits, updated.edits);
      if (!mapEquals(_overrides.reminderChanges, updated.reminderChanges) ||
          !mapEquals(_overrides.reminderRemovals, updated.reminderRemovals)) {
        _reminderChangesRevision++;
      }
      final hidden = _overrides.hidden;
      final scopedHidden = _overrides.scopedHidden;
      _overrides = epoch == _identityEpoch
          ? updated
          : AssignmentOverrides(
              completed: _overrides.completed,
              hidden: primary == null || primary == _primaryIdentity
                  ? updated.hidden
                  : _overrides.hidden,
              scopedHidden: updated.scopedHidden,
              scopedCompleted: updated.scopedCompleted,
              reminderCompletions: updated.reminderCompletions,
              reminderChanges: updated.reminderChanges,
              reminderRemovals: updated.reminderRemovals,
              edits: updated.edits,
            );
      if (editsChanged) {
        _rebuildAssignments();
      } else if (!setEquals(hidden, _overrides.hidden) ||
          !setEquals(scopedHidden, _overrides.scopedHidden)) {
        _visibleAssignments = null;
      }
      notifyListeners();
    });
  }

  void _recordReminderCompletion(
    Map<String, DeadlineReminderChange> changes,
    Assignment assignment,
    bool completed,
  ) {
    if (!_syncReminders) return;
    final key = reminderKeyFor(assignment);
    final storedKey = assignment is CustomDeadline
        ? key
        : _overrideReminderKey(assignment, key);
    changes[storedKey] = completed
        ? DeadlineReminderChange.complete
        : DeadlineReminderChange.reopen;
  }

  Future<void> setCompleted(Assignment a, bool completed) {
    if (a is CustomDeadline) {
      return _setCustomCompletion(a.id, completed: completed);
    }
    return _setOverrideCompletion(a, completed: completed);
  }

  Future<void> setCompletedBatch(
    Iterable<Assignment> items,
    bool completed, {
    int? epoch,
  }) async {
    final expectedEpoch = epoch ?? _identityEpoch;
    final current = items.toList();
    final custom = current.whereType<CustomDeadline>().toList();
    final imported = current.where((item) => item is! CustomDeadline).toList();
    await Future.wait([
      if (custom.isNotEmpty)
        _mutateCustomDeadlines(
          _primaryIdentity,
          (deadlines, changes) {
            var changed = false;
            for (final item in custom) {
              if (_applyCustomCompletion(deadlines, changes, item.id, completed)) {
                changed = true;
              }
            }
            return changed;
          },
          expectedEpoch: expectedEpoch,
        ),
      if (imported.isNotEmpty)
        _mutateOverrides(
          (overrides) {
            var changed = false;
            for (final item in imported) {
              if (_applyOverrideCompletion(overrides, item, completed)) {
                changed = true;
              }
            }
            return changed;
          },
          expectedEpoch: expectedEpoch,
        ),
    ]);
  }

  Future<void> _setOverrideCompletion(Assignment a, {bool? completed}) =>
      _mutateOverrides((overrides) => _applyOverrideCompletion(overrides, a, completed));

  bool _applyOverrideCompletion(
    AssignmentOverrides overrides,
    Assignment assignment,
    bool? completed,
  ) {
    final key = reminderKeyFor(assignment);
    final previous = overrides.effectiveCompleted(assignment, reminderKey: key);
    final next = completed ?? !previous;
    if (overrides.scopedCompleted[key] == next) return false;
    overrides.scopedCompleted[key] = next;
    overrides.completed.remove(AssignmentOverrides.keyFor(assignment));
    if (previous != next) {
      _recordReminderCompletion(overrides.reminderChanges, assignment, next);
    }
    return true;
  }

  Future<void> acknowledgeReminderChanges(
    Map<String, DeadlineReminderChange> sent, {
    required int epoch,
  }) async {
    final owner = _primaryIdentity;
    await _mutateOverrides((overrides) {
      if (epoch != _identityEpoch) return false;
      final pending = overrides.reminderChanges;
      final removals = overrides.reminderRemovals;
      final now = _now().millisecondsSinceEpoch;
      var changed = false;
      for (final entry
          in _activeOverrideReminderKeys({...pending.keys, ...removals.keys}).entries) {
        final action = sent[entry.value];
        if (action == null) continue;
        final removal = removals[entry.key];
        if (action == DeadlineReminderChange.remove &&
            removal != null &&
            (removal.after <= now || _customReminderChanges[entry.value] == action)) {
          removals.remove(entry.key);
          pending.remove(entry.key);
          changed = true;
        } else if (pending[entry.key] == action) {
          pending.remove(entry.key);
          changed = true;
        }
      }
      return changed;
    });
    if (_disposed || epoch != _identityEpoch) return;
    await _mutateCustomDeadlines(owner, (_, pending) {
      if (epoch != _identityEpoch) return false;
      final previousLength = pending.length;
      pending.removeWhere((key, change) => sent[key] == change);
      return pending.length != previousLength;
    });
  }

  Future<void> acknowledgeReminderEdits(
    Iterable<Assignment> saved, {
    required int epoch,
  }) async {
    await _mutateOverrides((overrides) {
      if (epoch != _identityEpoch) return false;
      var changed = false;
      for (final assignment in saved) {
        if (assignment.kind == DeadlineKind.assignment &&
            identical(findImportedDeadline(assignment), assignment) &&
            overrides.reminderChanges.remove(_importedReminderEditKey(assignment)) != null) {
          changed = true;
        }
      }
      return changed;
    });
    if (_disposed || epoch != _identityEpoch) return;
    await _mutateCustomDeadlines(_primaryIdentity, (deadlines, pending) {
      if (epoch != _identityEpoch) return false;
      var changed = false;
      for (final deadline in saved.whereType<CustomDeadline>()) {
        if (identical(deadlines[deadline.id], deadline) &&
            pending.remove(_reminderEditKey(deadline.id)) != null) {
          changed = true;
        }
      }
      return changed;
    });
  }

  /// A null completion timestamp represents a linked reminder that is open.
  Future<void> applyReminderCompletions(
    Map<String, ({Assignment assignment, int? completedAt})> states, {
    required int epoch,
  }) async {
    if (states.isEmpty) return;
    final owner = _primaryIdentity;
    await _mutateOverrides((overrides) {
      if (epoch != _identityEpoch) return false;
      var recorded = false;
      for (final entry in states.entries) {
        final key = entry.key;
        final (:assignment, :completedAt) = entry.value;
        if (assignment is CustomDeadline ||
            overrides.reminderChanges.containsKey(
              _overrideReminderKey(assignment, key),
            )) {
          continue;
        }
        final previous = overrides.reminderCompletions[key];
        final completed = overrides.effectiveCompleted(assignment, reminderKey: key);
        if (completedAt == null) {
          // A freshly linked, open reminder can coexist with a platform
          // submission. Reopen a completion seen in Reminders or set in TechPie.
          if (!completed) continue;
          if (previous == null &&
              !overrides.hasCompletionOverride(assignment, reminderKey: key)) {
            continue;
          }
          if (assignment.submitted) {
            overrides.scopedCompleted[key] = false;
          } else {
            // The course platform already reports this assignment as open.
            overrides.scopedCompleted.remove(key);
            overrides.completed.remove(AssignmentOverrides.keyFor(assignment));
          }
          overrides.reminderCompletions.remove(key);
          recorded = true;
          continue;
        }
        if (previous != null && previous >= completedAt) continue;
        overrides.reminderCompletions[key] = completedAt;
        recorded = true;
        if (!completed) {
          overrides.scopedCompleted[key] = true;
        }
      }
      return recorded;
    });
    if (epoch != _identityEpoch || _disposed) return;
    await _mutateCustomDeadlines(owner, (deadlines, changes) {
      if (epoch != _identityEpoch) return false;
      var updated = false;
      for (final entry in states.entries) {
        final (:assignment, :completedAt) = entry.value;
        if (assignment is! CustomDeadline || changes.containsKey(entry.key)) {
          continue;
        }
        final deadline = deadlines[assignment.id];
        if (deadline == null) continue;
        if (completedAt == null
            ? !deadline.completed
            : (deadline.reminderCompletedAt ?? -1) >= completedAt) {
          continue;
        }
        deadlines[assignment.id] = deadline.withCompletion(
          completedAt != null,
          reminderCompletedAt: completedAt,
        );
        updated = true;
      }
      return updated;
    });
  }

  Future<void> toggleCompleted(Assignment a) {
    if (a is CustomDeadline) return _setCustomCompletion(a.id);
    return _setOverrideCompletion(a);
  }

  Future<void> clearCompletionOverride(Assignment a) =>
      resetOverrides([AssignmentOverrides.keyFor(a)]);

  Future<void> resetOverrides(Iterable<String> keys) =>
      _mutateOverrides((overrides) {
        final removed = <String, bool>{};
        for (final key in keys.toSet()) {
          final reminderKey = _reminderKeyForOverride(key);
          if (reminderKey == null) continue;
          final scoped = overrides.scopedCompleted.remove(reminderKey);
          final legacy = overrides.completed.remove(key);
          if ((scoped ?? legacy) case final completed?) removed[key] = completed;
        }
        for (final assignment in _remoteAssignments) {
          final previous = removed[AssignmentOverrides.keyFor(assignment)];
          if (previous != null && previous != assignment.submitted) {
            _recordReminderCompletion(
              overrides.reminderChanges,
              assignment,
              assignment.submitted,
            );
          }
        }
        return removed.isNotEmpty;
      });

  Future<void> hide(Assignment a, {Duration? reminderUndoWindow}) =>
      hideBatch([a], reminderUndoWindow: reminderUndoWindow);

  Future<void> hideBatch(
    Iterable<Assignment> items, {
    Duration? reminderUndoWindow,
    int? epoch,
  }) async {
    final targets = items.toList();
    if (targets.isEmpty) return;
    _pendingHides++;
    try {
      await _mutateOverrides(
        (overrides) {
          final removeAfter = reminderUndoWindow == null
              ? null
              : _now().add(reminderUndoWindow).millisecondsSinceEpoch;
          var changed = false;
          for (final item in targets) {
            final key = AssignmentOverrides.keyFor(item);
            final added = _canScopeHidden(key, _hiddenSourceIdentities)
                ? overrides.scopedHidden.add(_scopedHiddenKey(_hiddenAssignmentKey(item)))
                : overrides.hidden.add(key);
            if (!added) continue;
            changed = true;
            if (_syncReminders && removeAfter != null) {
              overrides.reminderRemovals[_overrideReminderKey(item, reminderKeyFor(item))] = (
                assignmentKey: key,
                after: removeAfter,
              );
            }
          }
          return changed;
        },
        expectedEpoch: epoch,
      );
    } finally {
      _pendingHides--;
    }
  }

  Future<void> unhide(String key, {int? epoch}) => unhideBatch([key], epoch: epoch);

  Future<void> unhideBatch(Iterable<String> keys, {int? epoch}) {
    final targets = keys.toSet();
    return _mutateOverrides(
      (overrides) {
        final previousCount = overrides.hidden.length + overrides.scopedHidden.length;
        overrides.hidden.removeAll(targets);
        overrides.scopedHidden.removeAll({
          ...targets.map(_scopedHiddenKey),
          for (final item in _assignments)
            if (item.hydroDomain != null && targets.contains(AssignmentOverrides.keyFor(item)))
              _scopedHiddenKey(_hiddenAssignmentKey(item)),
        });
        if (previousCount == overrides.hidden.length + overrides.scopedHidden.length) {
          return false;
        }
        _cancelReminderRemovals(overrides, targets);
        return true;
      },
      expectedEpoch: epoch,
    );
  }

  Future<void> unhideAll() => _mutateOverrides((overrides) {
        final keys = hiddenKeys;
        if (keys.isEmpty) return false;
        _cancelReminderRemovals(overrides, keys);
        overrides.hidden.clear();
        overrides.scopedHidden.removeAll(_activeScopedHiddenKeys().map(_scopedHiddenKey));
        return true;
      });

  void _cancelReminderRemovals(AssignmentOverrides overrides, Set<String> keys) {
    final removals = overrides.reminderRemovals;
    for (final storedKey in _activeOverrideReminderKeys(removals.keys).keys) {
      if (keys.contains(removals[storedKey]!.assignmentKey)) removals.remove(storedKey);
    }
  }

  Future<void> clearAllOverrides() => _writes.protect(() async {
        if (_disposed) return;
        final reminderChanges = {..._overrides.reminderChanges};
        if (_syncReminders && _overrides.edits.isNotEmpty) {
          for (final source in _remoteAssignments) {
            if (source.kind == DeadlineKind.assignment &&
                _overrides.edits.containsKey(_importedEditKey(source))) {
              reminderChanges[_importedReminderEditKey(source)] =
                  DeadlineReminderChange.edit;
            }
          }
        }
        final reset = AssignmentOverrides(
          reminderChanges: reminderChanges,
          reminderRemovals: {..._overrides.reminderRemovals},
        );
        if (reset.reminderChanges.isEmpty && reset.reminderRemovals.isEmpty) {
          await _storage.clearAssignmentOverrides();
        } else {
          await _storage.saveAssignmentOverrides(reset);
        }
        if (_disposed) return;
        final hadEdits = _overrides.edits.isNotEmpty;
        if (!mapEquals(_overrides.reminderChanges, reset.reminderChanges)) {
          _reminderChangesRevision++;
        }
        _overrides = reset;
        _visibleAssignments = null;
        if (hadEdits) _rebuildAssignments();
        notifyListeners();
      });

  Map<String, String> _jsonHeaders() => {
        'Content-Type': 'application/json; charset=UTF-8',
      };

  Set<String> get _configuredSources => {
        if (_tpAuth.hasIdsBinding) ...['blackboard', EcourseClient.platform, 'exam'],
        for (final account in _tpAuth.accounts)
          if (account.platform != ThirdPartyPlatform.ids) account.platform.id,
      };

  bool canRefreshPlatform(String platform) => _configuredSources.contains(platform);

  bool hasCachedItemsFor(String platform) => _remoteAssignments.any(
        (item) =>
            item.platform.toLowerCase() == platform &&
            (item is! ExamAssignment || item.semesterId == _examSelection.semesterId),
      );

  Future<AssignmentRefreshOutcome> fetchAssignments() => _requestRefresh();

  Future<AssignmentRefreshOutcome> fetchPlatform(String platformId) =>
      _requestRefresh(platformId.toLowerCase());

  Future<AssignmentRefreshOutcome> _requestRefresh([String? platform]) async {
    if (_signedOut || _disposed) return AssignmentRefreshOutcome.noSources;
    final epoch = _identityEpoch;
    final pending = _refreshCompletion;
    if (pending != null) {
      final coversRequest =
          _refreshEpoch == epoch && (_refreshPlatform == null || _refreshPlatform == platform);
      final outcomes = await pending.future;
      if (!_hasRefreshIdentity(epoch)) return AssignmentRefreshOutcome.noSources;
      return coversRequest ? _summarizeRefresh(outcomes, platform) : _requestRefresh(platform);
    }

    final sources = _configuredSources;
    if (platform != null) sources.retainAll([platform]);
    final completion = _refreshCompletion = Completer<Map<String, AssignmentRefreshOutcome>>();
    _refreshEpoch = epoch;
    _refreshPlatform = platform;
    _loading = true;
    _error = null;
    if (platform == null) {
      _startupSourcesChanged = false;
      _platformErrors.clear();
    } else {
      _platformErrors.remove(platform);
    }
    notifyListeners();

    final successfulResults = <String, List<Assignment>>{};
    final outcomes = <String, AssignmentRefreshOutcome>{};
    _ExamResult? exams;
    final accounts = {for (final account in _tpAuth.accounts) account.platform.id: account};
    try {
      await Future.wait(
        sources.map((id) async {
          final items = switch (id) {
            'blackboard' => await _fetchBlackboard(),
            EcourseClient.platform => await _fetchEcourse(epoch),
            'gradescope' => await _fetchGradescope(completion.future.then<void>((_) {})),
            'hydro' => await _fetchHydro(accounts[id]!),
            _ => null,
          };
          if (id == 'exam') exams = await _fetchExamTable();
          if (items != null) successfulResults[id] = items;
        }),
      );
      if (!_hasRefreshIdentity(epoch)) return AssignmentRefreshOutcome.noSources;
      final examSelection = _examSelection;
      final merged = _mergeAssignments(
        successfulResults: successfulResults,
        exams: exams,
      );
      for (final id in sources) {
        outcomes[id] =
            switch ((successfulResults.containsKey(id), _platformErrors.containsKey(id))) {
          (true, true) => AssignmentRefreshOutcome.partiallySucceeded,
          (_, true) => AssignmentRefreshOutcome.failed,
          _ when id == 'exam' && examSelection.semesterId == null =>
            AssignmentRefreshOutcome.noSources,
          (true, false) => AssignmentRefreshOutcome.succeeded,
          _ => AssignmentRefreshOutcome.failed,
        };
      }

      // A failed fetch keeps the cached data without re-serializing it.
      if (successfulResults.isNotEmpty) {
        _remoteAssignments = merged;
        _rebuildAssignments();
        _hasCachedData = true;
        await _saveSnapshot(merged, epoch: epoch);
      }
    } catch (_) {
      if (_hasRefreshIdentity(epoch)) {
        _error = '同步失败，请检查网络或稍后重试';
        for (final id in sources) {
          outcomes[id] = AssignmentRefreshOutcome.failed;
        }
      }
    } finally {
      _loading = false;
      _refreshCompletion = null;
      _refreshPlatform = null;
      _refreshEpoch = null;
      if (!_hasRefreshIdentity(epoch)) outcomes.clear();
      completion.complete(outcomes);
      if (!_disposed) {
        notifyListeners();
        final refreshAll = _refetchPending;
        final refreshExams = _examRefetchPending;
        _refetchPending = false;
        _examRefetchPending = false;
        if (refreshAll) {
          unawaited(fetchAssignments());
        } else if (refreshExams) {
          unawaited(fetchPlatform('exam'));
        }
      }
    }
    return _summarizeRefresh(outcomes, platform);
  }

  AssignmentRefreshOutcome _summarizeRefresh(
    Map<String, AssignmentRefreshOutcome> outcomes,
    String? platform,
  ) {
    if (platform != null) return outcomes[platform] ?? AssignmentRefreshOutcome.noSources;
    final values = outcomes.values;
    if (values.contains(AssignmentRefreshOutcome.partiallySucceeded)) {
      return AssignmentRefreshOutcome.partiallySucceeded;
    }
    return switch ((
      values.contains(AssignmentRefreshOutcome.succeeded),
      values.contains(AssignmentRefreshOutcome.failed)
    )) {
      (true, true) => AssignmentRefreshOutcome.partiallySucceeded,
      (true, false) => AssignmentRefreshOutcome.succeeded,
      (false, true) => AssignmentRefreshOutcome.failed,
      (false, false) => AssignmentRefreshOutcome.noSources,
    };
  }

  List<Assignment> _mergeAssignments({
    required Map<String, List<Assignment>> successfulResults,
    required _ExamResult? exams,
  }) {
    final selection = _examSelection;
    if (exams != null && exams.selection == selection && exams.idsSession == _idsSession) {
      successfulResults['exam'] = [
        for (final exam in _remoteAssignments.whereType<ExamAssignment>())
          if (exam.semesterId.isNotEmpty &&
              exam.semesterId != selection.semesterId &&
              exam.semesterId.startsWith(graduateSemesterPrefix) == selection.graduate)
            exam,
        ...exams.items,
      ];
    }
    final successfulPlatforms =
        successfulResults.keys.map((p) => p.toLowerCase()).toSet();

    return <Assignment>[
      for (final a in _remoteAssignments)
        if (!successfulPlatforms.contains(a.platform.toLowerCase())) a,
      ...successfulResults.values.expand((items) => items),
    ];
  }

  Future<List<Assignment>?> _fetchEcourse(int epoch) async {
    final tree = _tpAuth.sessionTree;
    final client = EcourseClient(_http);
    try {
      final items = await tree.withCookie<List<Assignment>?>(
        tree.ecourse,
        (provider) async {
          if (!_hasRefreshIdentity(epoch)) {
            return const CookieAction(null, expired: false);
          }
          try {
            final assignments = await client.fetchAssignments(
              provider.cookies,
              now: _now(),
            );
            return CookieAction(assignments, expired: false);
          } on EcourseSessionExpired {
            return const CookieAction(null, expired: true);
          }
        },
      );
      if (!_hasRefreshIdentity(epoch)) return null;
      if (items != null) return items;
    } catch (_) {
      // A failed refresh leaves the cached E 云课堂 deadlines visible.
    }
    if (_hasRefreshIdentity(epoch)) {
      _platformErrors[EcourseClient.platform] = '同步失败，请检查网络或稍后重试';
    }
    return null;
  }

  Future<List<Assignment>?> _fetchBlackboard() async {
    if (!_tpAuth.hasIdsBinding || blackboardDeadlines == null) return null;
    final epoch = _identityEpoch;
    try {
      final items = await blackboardDeadlines!();
      if (!_hasRefreshIdentity(epoch)) return null;
      // The previous endpoint capitalized its platform label. Existing
      // overrides, widget entries and Apple reminder hashes include that case.
      final previousById = {
        for (final item in _remoteAssignments)
          if (item.platform.toLowerCase() == 'blackboard') item.id: item,
      };
      return items.map((item) {
        final previous = previousById[item.id];
        final platform = previous?.platform == 'Blackboard' ? 'Blackboard' : item.platform;
        // Dates and links can be refreshed even if My Grades is unavailable.
        final status = item.status ?? (previous?.submitted == true ? previous!.status : null);
        final score = status == 'Graded' && (item.status == null || item.scoreLookupFailed)
            ? item.score ?? previous?.score
            : item.score;
        if (platform == item.platform && status == item.status && score == item.score) return item;
        return Assignment(
          id: item.id,
          platform: platform,
          kind: item.kind,
          title: item.title,
          course: item.course,
          notes: item.notes,
          due: item.due,
          lateDue: item.lateDue,
          status: status,
          score: score,
          url: item.url,
          blackboardContent: item.blackboardContent,
        );
      }).toList();
    } catch (e) {
      if (_hasRefreshIdentity(epoch)) {
        _platformErrors['blackboard'] = '同步失败，请检查网络或稍后重试';
      }
      return null;
    }
  }

  bool _hasRefreshIdentity(int epoch) => !_disposed && epoch == _identityEpoch;

  bool? get _graduateExamSource => switch (_schedule.scheduleSource) {
      CampusScheduleSource.graduate => true,
      CampusScheduleSource.undergraduate => false,
      CampusScheduleSource.automatic when _schedule.hasGraduateIdentity => true,
      CampusScheduleSource.automatic => _schedule.semesterInfo == null ? null : _schedule.isGraduate,
    };

  _ExamSelection get _examSelection {
    final graduate = _graduateExamSource ?? false;
    // Graduate terms must belong to the restored/loaded timetable for this
    // account. The legacy selectedSemester fallback is undergraduate-only.
    final id = graduate ? _schedule.selectedSemesterId : _selectedSemesterId();
    return (
      source: _schedule.scheduleSource,
      semesterId: id?.startsWith(graduateSemesterPrefix) == graduate ? id : null,
      graduate: graduate,
    );
  }

  String? get _idsSession => _tpAuth.idsNode.cookieProvider?.cookies;

  Future<_ExamResult?> _fetchExamTable() async {
    final epoch = _identityEpoch;
    final kind = await _schedule.examStudentKind();
    if (kind == null || !_hasRefreshIdentity(epoch)) return null;
    final selection = _examSelection;
    final semester = selection.semesterId;
    if (semester == null ||
        semester.isEmpty ||
        selection.graduate != (kind == CampusStudentKind.graduate)) {
      return null;
    }
    // A selection published while awaiting classification is covered by this read.
    if (_lastRefetchedExamSelection == selection) _examRefetchPending = false;
    var idsSession = _idsSession;
    bool requestIsCurrent() => _hasRefreshIdentity(epoch) &&
        selection == _examSelection &&
        idsSession == _idsSession;
    try {
      if (selection.graduate) {
        final school = await _schedule.graduateExamClient(semester);
        if (school == null) return null;
        idsSession = school.session;
        if (!requestIsCurrent()) return null;
        final items = await school.client.exams(semester, _tpAuth.idsStudentId);
        if (!requestIsCurrent()) return null;
        return (selection: selection, idsSession: idsSession, items: items);
      }
      // Cookie acquisition can renew the IDS parent. Reclassify before sending
      // any selected semester to the undergraduate system.
      final ready = await _tpAuth.sessionTree.withCookie<bool>(
        _tpAuth.eamsNode,
        (cp) async => const CookieAction(true, expired: false),
      );
      if (ready != true ||
          await _schedule.examStudentKind() != CampusStudentKind.undergraduate ||
          !_hasRefreshIdentity(epoch) ||
          selection != _examSelection) {
        return null;
      }
      idsSession = _idsSession;
      final source = await _schedule.eams.getHtml(
        '/eams/stdExamTable.action',
        query: {'semester.id': semester},
      );
      if (!requestIsCurrent()) return null;
      final items = <Assignment>[];
      late final Map<String, String> batches;
      String? student;
      try {
        batches = EamsScheduleParser.batches(source);
      } on FormatException {
        // Older EAMS deployments render a shell and load this semester fragment.
        student = (await _schedule.undergraduateEntry()).entry.table;
        if (!requestIsCurrent()) return null;
        final inner = await _schedule.eams.postForm('/eams/stdExamTable!innerIndex.action', {
          'semesterId': semester,
          'examBatch.id': '',
          'tutorRedirectstudentId': student,
        });
        batches = EamsScheduleParser.batches(inner);
      }
      for (final batch in batches.entries) {
        if (!requestIsCurrent()) return null;
        final page = await _schedule.eams.getHtml(
          '/eams/stdExamTable!examTable.action',
          query: {
            'examBatch.id': batch.key,
            if (student != null) 'tutorRedirectstudentId': student,
          },
        );
        if (!requestIsCurrent()) return null;
        items.addAll(EamsScheduleParser.exams(page, semester, batch.key, batch.value));
      }
      return (selection: selection, idsSession: idsSession, items: items);
    } catch (_) {
      if (requestIsCurrent()) {
        _platformErrors['exam'] = '同步失败，请检查网络或稍后重试';
      }
      return null;
    }
  }

  Future<List<Assignment>?> _fetchGradescope(Future<void> mainRefreshDone) async {
    final epoch = _identityEpoch;
    final refresh = ++_gradescopeRefresh;
    final node = _tpAuth.gradescopeNode;
    if (!node.isAvailable && !node.canRenew) {
      if (_hasRefreshIdentity(epoch)) {
        _platformErrors['gradescope'] = 'token 已失效，请重新绑定';
      }
      return null;
    }
    try {
      final result = await _tpAuth.sessionTree.withCookie<({http.Response response, String token})?>(
        node,
        (cp) async {
          if (!_hasRefreshIdentity(epoch)) return const CookieAction(null, expired: false);
          // cp.cookies is the gradescope bearer token.
          final r = await _http.post(
            Uri.parse('$_baseUrl/deadlines/gradescope'),
            headers: _jsonHeaders(),
            body: jsonEncode({'token': cp.cookies}),
            tag: 'deadlines:gradescope',
          );
          return CookieAction(
            (response: r, token: cp.cookies),
            expired: _hasRefreshIdentity(epoch) && r.statusCode == 401,
          );
        },
      );
      if (!_hasRefreshIdentity(epoch)) return null;
      if (result == null || result.response.statusCode == 401) {
        _platformErrors['gradescope'] = 'token 已失效，请重新绑定';
        return null;
      }
      final resp = result.response;
      final items = _parseDeadlinesResponse(resp, 'gradescope');
      if (items == null || kIsWeb) return items;
      if (items.isEmpty) {
        bool isCurrent() => _hasRefreshIdentity(epoch) && refresh == _gradescopeRefresh;
        final verified = await fetchGradescopeDeadlines(
          _http,
          result.token,
          now: _now(),
          cached: _remoteAssignments.where((a) => a.platform.toLowerCase() == 'gradescope'),
          isCurrent: isCurrent,
        );
        if (!isCurrent()) return null;
        if (verified.partial) {
          _platformErrors['gradescope'] = '部分课程同步失败，已保留这些课程的缓存';
        }
        return verified.items;
      }
      final candidates = {
        for (final item in items)
          if (item.submitted && item.score == null && canFetchGradescopeScore(item))
            item.id: item,
      };
      if (candidates.isEmpty) return items;

      unawaited(
        _refreshGradescopeScores(
          candidates: candidates,
          token: result.token,
          mainRefreshDone: mainRefreshDone,
          epoch: epoch,
          refresh: refresh,
        ),
      );
      final previousScores = {
        for (final item in _remoteAssignments)
          if (item.platform.toLowerCase() == 'gradescope' && item.graded)
            if (item.score case final score?) item.id: score,
      };
      return [
        for (final item in items)
          if (previousScores[item.id] case final score? when candidates.containsKey(item.id))
            item.withGrade(score)
          else
            item,
      ];
    } catch (e) {
      if (!_hasRefreshIdentity(epoch)) return null;
      _platformErrors['gradescope'] = '同步失败，请检查网络或稍后重试';
      return null;
    }
  }

  Future<void> _refreshGradescopeScores({
    required Map<String, Assignment> candidates,
    required String token,
    required Future<void> mainRefreshDone,
    required int epoch,
    required int refresh,
  }) async {
    bool isCurrent() => _hasRefreshIdentity(epoch) && refresh == _gradescopeRefresh;

    // The optional grade lookup can update the list after deadlines are visible.
    await mainRefreshDone;
    if (!isCurrent()) return;
    final scores = await fetchGradescopeScores(_http, token, candidates.values);
    if (!isCurrent() || scores.isEmpty) return;

    final updated = _remoteAssignments.map((item) {
      if (item.platform.toLowerCase() != 'gradescope' || !scores.containsKey(item.id)) return item;
      final source = candidates[item.id]!;
      final score = scores[item.id];
      final status = score == null ? source.status : 'Graded';
      if (item.status == status && item.score == score) return item;
      return score == null ? source : source.withGrade(score);
    }).toList();
    if (listEquals(updated, _remoteAssignments)) return;

    _remoteAssignments = updated;
    _rebuildAssignments();
    try {
      await _saveSnapshot(updated, epoch: epoch);
    } on Exception {
      // Keep fresh grades visible if the local cache could not be updated.
    }
    if (isCurrent()) notifyListeners();
  }

  Future<List<Assignment>?> _fetchHydro(ThirdPartyAccount acc) async {
    final epoch = _identityEpoch;
    final origin = acc.hydroOrigin ?? 'https://acm.shanghaitech.edu.cn';
    final domains = acc.hydroDomains ?? const <String>[];
    if (domains.isEmpty) {
      _platformErrors['hydro'] = '未配置 Hydro 课程域 (domain),前往设置补全';
      return null;
    }

    final node = _tpAuth.hydroNode;
    if (!node.isAvailable && !node.canRenew) {
      if (_hasRefreshIdentity(epoch)) {
        _platformErrors['hydro'] = 'token 已失效，请重新绑定';
      }
      return null;
    }

    final byDomain = <(String, List<Assignment>)>[];
    var hadError = false;
    for (final domain in domains) {
      final url = '${origin.replaceAll(RegExp(r'/+$'), '')}/d/$domain';
      try {
        final resp = await _tpAuth.sessionTree.withCookie<http.Response?>(
          node,
          (cp) async {
            if (!_hasRefreshIdentity(epoch)) return const CookieAction(null, expired: false);
            // cp.cookies is the hydro sid cookie.
            final r = await _http.post(
              Uri.parse('$_baseUrl/deadlines/hydro'),
              headers: _jsonHeaders(),
              body: jsonEncode({
                'token': cp.cookies,
                'args': {'url': url},
              }),
              tag: 'deadlines:hydro',
            );
            return CookieAction(r, expired: _hasRefreshIdentity(epoch) && r.statusCode == 401);
          },
        );
        if (!_hasRefreshIdentity(epoch)) return null;
        if (resp == null || resp.statusCode == 401) {
          _platformErrors['hydro'] = 'token 已失效，请重新绑定';
          hadError = true;
          break;
        }
        final items = _parseDeadlinesResponse(resp, 'hydro');
        if (items != null) {
          byDomain.add((domain, items));
        } else {
          hadError = true;
        }
      } catch (e) {
        if (!_hasRefreshIdentity(epoch)) return null;
        _platformErrors['hydro'] = '同步失败，请检查网络或稍后重试';
        hadError = true;
      }
    }

    final previous = _remoteAssignments
        .where((assignment) => assignment.platform.toLowerCase() == 'hydro');
    String? domainOf(Assignment item) =>
        item.hydroDomain ??
        domains.where((domain) => item.id.startsWith('$domain:')).firstOrNull;
    if (byDomain.isEmpty || (hadError && previous.any((item) => domainOf(item) == null))) {
      // A legacy row with no identifiable domain may belong to the failed
      // request. Wait for a complete refresh before replacing those rows.
      return null;
    }

    String rawId(String id, String domain) =>
        id.startsWith('$domain:') ? id.substring(domain.length + 1) : id;

    final successfulDomains = byDomain.map((result) => result.$1).toSet();
    final retained = [
      for (final item in previous)
        if (domainOf(item) case final domain?
            when domains.contains(domain) && !successfulDomains.contains(domain))
          item,
    ];
    final previousIds = {
      for (final item in previous)
        if (domainOf(item) case final domain?)
          (domain, rawId(item.id, domain)): item.id,
    };
    final occupiedIds = {
      for (final item in retained) item.id,
      for (final (domain, items) in byDomain)
        for (final item in items)
          if (previousIds[(domain, rawId(item.id, domain))] case final id?) id,
    };
    final newIdCounts = <String, int>{};
    for (final (_, items) in byDomain) {
      for (final item in items) {
        newIdCounts.update(item.id, (count) => count + 1, ifAbsent: () => 1);
      }
    }

    return [
      ...retained,
      for (final (domain, items) in byDomain)
        for (final item in items)
          Assignment(
            id: previousIds[(domain, rawId(item.id, domain))] ??
                (occupiedIds.contains(item.id) || newIdCounts[item.id]! > 1
                    ? '$domain:${rawId(item.id, domain)}'
                    : item.id),
            platform: item.platform,
            kind: item.kind,
            title: item.title,
            course: item.course,
            notes: item.notes,
            due: item.due,
            lateDue: item.lateDue,
            status: item.status,
            score: item.score,
            url: item.url,
            blackboardContent: item.blackboardContent,
            hydroDomain: domain,
          ),
    ];
  }

  List<Assignment>? _parseDeadlinesResponse(
    http.Response resp,
    String platformKey,
  ) {
    Map<String, dynamic> data;
    try {
      data = jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {
      _platformErrors[platformKey] = '同步失败，服务器返回异常数据';
      return null;
    }

    if (resp.statusCode != 200 || data['success'] != true) {
      _platformErrors[platformKey] =
          (data['error'] as String?) ?? '同步失败 (HTTP ${resp.statusCode})';
      return null;
    }

    final raw = data['data'] as List<dynamic>? ?? const [];
    return raw
        .map((e) => Assignment.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  String? _selectedSemesterId() {
    for (final candidate in [
      _schedule.selectedSemesterId,
      _storage.selectedSemester,
      _schedule.semesterInfo?.defaultSemester,
    ]) {
      final trimmed = candidate?.trim();
      if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }
}
