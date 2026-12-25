import 'dart:async';
import 'dart:convert';
import 'dart:ui' show AppExitResponse;
import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'elrc_client.dart';
import 'elrc_settings.dart';

String _key(Object data) => sha256.convert(utf8.encode(jsonEncode(data))).toString();
String elrcAccount(String primary, String? binding) => _key([primary, binding]);
String courseKey(ElrcCourse c) => _key([c.courseId, c.reviewId, c.schoolYear, c.semester]);
String lessonKey(ElrcCourse c, ElrcLesson l) =>
    _key([courseKey(c), l.week, l.weekDay, l.section, l.scheduleIds.toList()..sort()]);

String elrcTime(int ms) {
  final d = Duration(milliseconds: ms);
  String pad(int v) => v.toString().padLeft(2, '0');
  return '${d.inHours > 0 ? "${d.inHours}:" : ""}${pad(d.inMinutes % 60)}:${pad(d.inSeconds % 60)}';
}

String elrcDate(ElrcLesson l) {
  final raw = l.weekDate.trim();
  if (raw.isEmpty) return l.title;
  final date = DateTime.tryParse(raw.replaceAll('/', '-'));
  final day = int.tryParse(l.weekDay) ?? date?.weekday;
  final weekday = day != null && day >= 1 && day <= 7 ? '星期${"一二三四五六日"[day - 1]}' : l.weekDay;
  return [
    if (date != null) '${date.month}月${date.day}日' else if (raw.isNotEmpty) raw,
    weekday,
    '第${l.week}周',
    '${l.section}节',
  ].join(' · ');
}

class ElrcWatch {
  ElrcWatch(this.id, this.course, this.name, this.title);
  final String id, course, name, title;
  int at = 0, position = 0, duration = 0, elapsed = 0;
  bool completed = false;
  final ranges = <(int, int)>[];
  int get covered => ranges.fold(0, (n, r) => n + r.$2 - r.$1);
  double get progress => duration <= 0 ? 0 : (covered / duration).clamp(0, 1);
  // Merge only intervals reached through actual forward playback.
  void cover(int start, int end) {
    if (end <= start) return;
    var index = 0;
    while (index < ranges.length && ranges[index].$2 < start) {
      index++;
    }
    while (index < ranges.length && ranges[index].$1 <= end) {
      final old = ranges.removeAt(index);
      if (old.$1 < start) start = old.$1;
      if (old.$2 > end) end = old.$2;
    }
    ranges.insert(index, (start, end));
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'course': course,
        'name': name,
        'title': title,
        'at': at,
        'position': position,
        'duration': duration,
        'elapsed': elapsed,
        'completed': completed,
        'ranges': [
          for (final r in ranges) [r.$1, r.$2],
        ],
      };
  factory ElrcWatch.read(Map<String, dynamic> item) {
    final w = ElrcWatch(
      item['id'] as String,
      item['course'] as String,
      item['name'] as String,
      item['title'] as String,
    )
      ..at = item['at'] as int
      ..position = item['position'] as int
      ..duration = item['duration'] as int
      ..elapsed = item['elapsed'] as int
      ..completed = item['completed'] == true;
    if (w.duration <= 0 || w.position < 0 || w.position > w.duration || w.elapsed < 0) {
      throw const FormatException();
    }
    for (final pair in item['ranges'] as List) {
      final start = pair[0] as int, end = pair[1] as int;
      if (start >= 0 && end <= w.duration) w.cover(start, end);
    }
    return w;
  }
}

/// One in-process instance per account. An interrupted marker is captured
/// exactly once, before any player in this process can write one.
class ElrcHistory extends ChangeNotifier {
  ElrcHistory(this.account, this._prefs)
      : settings = ElrcSettings(storage: _prefs, account: account) {
    try {
      final raw = _prefs.getString(_storageKey);
      if (raw != null) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        for (final item in data['items'] as List) {
          try {
            final w = ElrcWatch.read(item as Map<String, dynamic>);
            _items[w.id] = w;
          } catch (_) {
            continue;
          }
        }
        _saved = data['open'] as String?;
        _interrupted = _saved;
      }
    } catch (_) {/* Leave malformed data isolated to this account. */}
    favorites.addAll(_prefs.getStringList('$_storageKey.stars') ?? []);
    settings.addListener(_settingsChanged);
  }
  static final _instances = <String, ElrcHistory>{};
  static Future<ElrcHistory> open(String account) async {
    final prefs = await SharedPreferences.getInstance();
    final cached = _instances[account];
    if (cached != null && identical(cached._prefs, prefs)) return cached;
    return _instances[account] = ElrcHistory(account, prefs);
  }
  final String account;
  final SharedPreferences _prefs;
  final ElrcSettings settings;
  String get _storageKey => 'elrc.v1.$account.history';
  final _items = <String, ElrcWatch>{};
  final favorites = <String>{};
  String? _saved, _interrupted;
  ElrcSession? _active;
  ElrcWatch? get interrupted => settings.reminders ? _items[_interrupted] : null;
  ElrcWatch? lookup(String key) => _items[key];
  List<ElrcWatch> get items => _items.values.toList()..sort((a, b) => b.at.compareTo(a.at));
  void notifyListenersForPlayback() => notifyListeners();
  void _settingsChanged() {
    if (!settings.reminders) dismiss();
  }

  void star(String key) {
    if (!favorites.add(key)) favorites.remove(key);
    unawaited(
      _prefs.setStringList('$_storageKey.stars', favorites.toList()).catchError((_) => false),
    );
    notifyListeners();
  }

  void dismiss() {
    if (_saved == null && _interrupted == null) return;
    _saved = null;
    _interrupted = null;
    unawaited(_flush());
    notifyListeners();
  }

  void remove([String? id]) {
    if (id == null) {
      _items.clear();
    } else {
      _items.remove(id);
    }
    if (id == null || _interrupted == id) _interrupted = null;
    if (id == null || _saved == id) _saved = null;
    unawaited(_flush());
    notifyListeners();
  }

  Future<void> _flush() async {
    try {
      await _prefs.setString(
        _storageKey,
        jsonEncode({'open': _saved, 'items': _items.values.toList()}),
      );
    } catch (_) {/* A storage failure must not interrupt playback. */}
  }

  ElrcSession start(
    ElrcCourse course,
    ElrcLesson lesson, {
    Duration? target,
    int Function()? clock,
  }) {
    _active?.finish();
    final id = lessonKey(course, lesson);
    final w = _items[id] ?? ElrcWatch(id, courseKey(course), course.name, elrcDate(lesson));
    return _active = ElrcSession._(this, w, target, clock);
  }
}

class ElrcSession with WidgetsBindingObserver {
  ElrcSession._(this._history, this.watch, Duration? target, int Function()? clock)
      : initialPosition = target ?? Duration(milliseconds: watch.completed ? 0 : watch.position) {
    final timer = Stopwatch()..start();
    _now = clock ?? () => timer.elapsedMilliseconds;
    WidgetsBinding.instance.addObserver(this);
  }
  final ElrcHistory _history;
  final ElrcWatch watch;
  final Duration initialPosition;
  List<(int, int)> get ranges => watch.ranges;
  late final int Function() _now;
  int? _lastPosition, _lastTick, _lastSave;
  double _speed = 1;
  bool _finished = false, _started = false;
  void seek() {
    _lastPosition = null;
    _lastTick = null;
  }

  void sample(VideoPlayerValue value) {
    if (_finished || !value.isInitialized || value.hasError) return;
    final now = _now(), duration = value.duration.inMilliseconds;
    if (duration <= 0) return;
    final p = value.position.inMilliseconds.clamp(0, duration);
    final wasPlaying = _lastTick != null;
    final active = value.isPlaying && !value.isBuffering && !value.isCompleted;
    if (!_started && !active) return;
    final prior = _lastPosition;
    if (prior != null && _lastTick != null && p > prior) {
      final wall = now - _lastTick!, delta = p - prior;
      final rate = _speed > 0 ? _speed : 1;
      if (wall >= 0 && wall <= 10000 && delta <= wall * rate + 350) {
        watch.cover(prior, p);
        watch.elapsed += (delta / rate).round().clamp(0, wall + 50);
      }
    }
    if (!active) {
      seek();
    } else if (prior == null || prior != p) {
      _lastPosition = p;
      _lastTick = now;
      _speed = value.playbackSpeed;
    }
    _started = true;
    final previousCompleted = watch.completed;
    watch
      ..position = p
      ..duration = duration
      ..at = DateTime.now().millisecondsSinceEpoch
      ..completed = value.isCompleted || p >= duration;
    _history._items[watch.id] = watch;
    final oldMarker = _history._saved;
    _history._interrupted = null;
    _history._saved = (!watch.completed && p > 0 && _history.settings.reminders) ? watch.id : null;
    if (_lastSave == null ||
        oldMarker != _history._saved ||
        previousCompleted != watch.completed ||
        now - _lastSave! >= 4000 ||
        (wasPlaying && !active)) {
      _lastSave = now;
      unawaited(_history._flush());
      // The session can start while a route is being built.
      scheduleMicrotask(_history.notifyListenersForPlayback);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _started) unawaited(_history._flush());
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    finish();
    await _history._flush();
    return AppExitResponse.exit;
  }

  void finish() {
    if (_finished) return;
    _finished = true;
    WidgetsBinding.instance.removeObserver(this);
    if (_history._active != this) return;
    _history._active = null;
    if (!_started) return;
    _history._saved = null;
    unawaited(_history._flush());
    scheduleMicrotask(_history.notifyListenersForPlayback);
  }
}
