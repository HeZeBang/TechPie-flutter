import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'elrc_client.dart';
import 'elrc_settings.dart';
import 'elrc_study_models.dart';

export 'elrc_study_models.dart';

part 'elrc_study_search.dart';

String _digest(Object key) => sha256.convert(utf8.encode(jsonEncode(key))).toString();
String _courseKey(ElrcCourse c) =>
    _digest([c.courseId, c.reviewId, c.courseNo, c.schoolYear, c.semester]);
String _lessonKey(ElrcLesson l) =>
    _digest([l.courseId, l.courseNo, l.week, l.weekDay, l.section, l.scheduleIds.toList()..sort()]);
String _key(ElrcCourse c, ElrcLesson l) => '${_courseKey(c)}_${_lessonKey(l)}';

class _Entry {
  ElrcStudyData data = ElrcStudyData.empty;
  List<ElrcBookmark> notes = const [];
  final failed = <ElrcStudyKind, ElrcConnectionIssue?>{};
  final missing = <ElrcStudyKind>{};
  Future<void>? reading;
  int loading = 0;
  bool liveSlides = false;
}

class _Request {
  _Request(this.key, this.run, this.priority);
  final String key;
  final Future<void> Function() run;
  int priority;
  final done = Completer<void>();
}

/// Material only, isolated by campus account and selected camera. The local
/// index contains opaque IDs, so a cached hit must be resolved against the
/// current account's authorized course list before jumping to it.
class ElrcStudyStore extends ChangeNotifier {
  ElrcStudyStore({
    required String account,
    required ElrcStudyFetch fetch,
    required ElrcSlideImage image,
    Directory? root,
  })  : _fetch = fetch,
        _image = image,
        _directoryForAccount = (() => _directory(account, root)) {
    if (account.trim().isEmpty) throw ArgumentError('需要账号');
  }

  static Future<Directory> _directory(String account, Directory? root) async {
    final base = root ?? await getApplicationSupportDirectory();
    return Directory('${base.path}/elrc-study-v1/${_digest(account)}');
  }

  final Future<Directory> Function() _directoryForAccount;
  late final Future<Directory> _root = _directoryForAccount();
  int get generation => _epoch;
  final ElrcStudyFetch _fetch;
  final ElrcSlideImage _image;
  final _entries = <String, _Entry>{};
  final _summaries = <String, String>{};
  final _queue = <_Request>[];
  _Request? _active;
  Future<void> _writes = Future<void>.value();
  String _source = '';
  int _epoch = 0;
  bool _closed = false;
  bool _writeError = false;
  bool _needsLogin = false;
  ElrcConnectionIssue? _pageIssue;

  ElrcConnectionIssue? get pageIssue => _pageIssue;

  set pageIssue(ElrcConnectionIssue? value) {
    if (_closed || _pageIssue == value) return;
    _pageIssue = value;
    _changed();
  }

  static const missingConfig = '当前安装包缺少 AI 资料配置，请使用已配置的版本。';
  static const partialConfig = '当前安装包只启用了部分 AI 资料。';
  ElrcSettings settings = ElrcSettings();

  bool get closed => _closed;
  bool get writeError => _writeError;
  // A successful catalogue refresh creates a fresh, authenticated store.
  // Keep the current one readable offline without retrying every lesson.
  bool get needsLogin => _needsLogin;
  String get source => _source;
  String get _bucket => 'cache/${_digest(source)}';

  set source(String value) {
    if (_closed || _source == value) return;
    _source = value;
    _reset();
    _changed();
  }

  ElrcStudyData data(ElrcCourse c, ElrcLesson l) =>
      _entries[_key(c, l)]?.data ?? ElrcStudyData.empty;
  String? summary(ElrcCourse c, ElrcLesson l) => _summaries[_key(c, l)];
  List<ElrcBookmark> bookmarks(ElrcCourse c, ElrcLesson l) =>
      _entries[_key(c, l)]?.notes ?? const [];
  bool busy(ElrcCourse c, ElrcLesson l) => (_entries[_key(c, l)]?.loading ?? 0) > 0;
  bool unavailable(ElrcCourse c, ElrcLesson l) => _entries[_key(c, l)]?.missing.isNotEmpty ?? false;
  bool missingAll(ElrcCourse c, ElrcLesson l) =>
      _entries[_key(c, l)]?.missing.length == ElrcStudyKind.values.length;
  Set<ElrcStudyKind> failed(ElrcCourse c, ElrcLesson l) =>
      _entries[_key(c, l)]?.failed.keys.toSet() ?? const {};
  ElrcConnectionIssue? issue(ElrcCourse c, ElrcLesson l) =>
      _pageIssue ?? _entries[_key(c, l)]?.failed.values.nonNulls.firstOrNull;

  void _changed() {
    if (!_closed) notifyListeners();
  }

  // All changes to cache documents, preferences and bookmarks are serialized.
  // A reset invalidates pending fetches before the previous files are removed.
  Future<void> _serialize(Future<void> Function(Directory directory) task) {
    _writes = _writes.then((_) async {
      try {
        await task(await _root);
      } on Object {
        if (!_writeError) {
          _writeError = true;
          _changed();
        }
      }
    });
    return _writes;
  }

  Future<void> _write(String file, Map<String, Object> contents, {String? replace}) =>
      _serialize((dir) async {
        final path = '${dir.path}/$file';
        final temp = File('$path.tmp');
        await temp.parent.create(recursive: true);
        await temp.writeAsString(jsonEncode(contents), flush: true);
        await temp.rename(path);
        if (replace != null) {
          final old = File('${dir.path}/$replace');
          if (await old.exists()) await old.delete();
        }
      });

  Future<Map<String, dynamic>?> _read(String file) async {
    try {
      await _writes;
      final path = File('${(await _root).path}/$file');
      if (!await path.exists()) return null;
      final json = jsonDecode(await path.readAsString());
      return json is Map<String, dynamic> ? json : null;
    } on Object {
      // A damaged or pruned cache is a miss; it must not break playback.
      return null;
    }
  }

  Future<void> _hydrate(String id, _Entry e) async {
    final dir = _bucket;
    final saved = await _read('$dir/$id.full.json') ?? await _read('$dir/$id.part.json');
    final notes = await _read('bookmarks/$id.json');
    if (_entries[id] != e) return;
    e.notes = _notes(notes);
    try {
      if (saved?['data'] case final Map<String, dynamic> value) {
        e.data = ElrcStudyData.fromCache(value);
        if (e.data.loaded.contains(ElrcStudyKind.summary)) _summaries[id] = e.data.summary;
      }
    } on FormatException {
      e.data = ElrcStudyData.empty;
    }
  }

  List<ElrcBookmark> _notes(Map<String, dynamic>? saved) {
    if (saved?['notes'] case final List<Object?> rows) {
      return [
        for (final item in rows)
          if (item case {'ms': final int t, 'note': final String note})
            if (t >= 0) ElrcBookmark(Duration(milliseconds: t), note),
      ];
    }
    return const [];
  }

  _Entry _touch(String id) {
    final e = _entries.remove(id) ?? _Entry();
    _entries[id] = e;
    return e;
  }

  // Only a small number of full transcripts are needed while playing.
  // A course-wide batch must not displace the current video.
  String? _pinned;
  void _trim() {
    if (_entries.length <= 10) return;
    final removable =
        _entries.keys.where((id) => id != _pinned && _entries[id]!.loading == 0).toList();
    for (final id in removable) {
      if (_entries.length <= 10) break;
      _entries.remove(id);
    }
  }

  Future<void> saveBookmark(ElrcCourse c, ElrcLesson l, Duration position, String? note) async {
    if (_closed || c.courseId != l.courseId || position.isNegative) return;
    final id = _key(c, l);
    final e = _touch(id);
    await (e.reading ??= _hydrate(id, e));
    if (_entries[id] != e) return;
    final trimmed = note?.trim();
    final entries = [
      for (final previous in e.notes)
        if (previous.time.inMilliseconds != position.inMilliseconds) previous,
      if (trimmed != null && trimmed.isNotEmpty) ElrcBookmark(position, trimmed),
    ]..sort((a, b) => a.time.compareTo(b.time));
    e.notes = entries;
    _changed();
    await _write('bookmarks/$id.json', {
      'title': l.title,
      'notes': [
        for (final b in entries) {'ms': b.time.inMilliseconds, 'note': b.note},
      ],
    });
  }

  Future<Uint8List?> slideImage(Uri uri) async {
    if (_closed || _needsLogin || _pageIssue != null) return null;
    final epoch = _epoch;
    try {
      final bytes = await _image(uri);
      return epoch == _epoch ? bytes : null;
    } on Object {
      return null;
    }
  }

  Future<void> preload(ElrcCourse c, ElrcLesson l) async {
    if (summary(c, l) != null) return;
    await _load(c, l, const [ElrcStudyKind.summary], priority: 0);
  }

  Future<void> load(ElrcCourse c, ElrcLesson l) async {
    _pinned = _key(c, l);
    await _load(c, l, ElrcStudyKind.values, priority: 2);
  }

  /// Local snapshots retain slide descriptions and OCR, never signed links.
  /// Resolve the image addresses only when the PPT tab is shown.
  Future<void> refreshSlides(ElrcCourse c, ElrcLesson l, {bool force = false}) async {
    final e = _entries[_key(c, l)];
    if (_needsLogin || _pageIssue != null || e == null || e.missing.contains(ElrcStudyKind.ppt)) {
      return;
    }
    if (!force && (e.liveSlides || e.data.slides.isEmpty)) return;
    await _load(c, l, const [ElrcStudyKind.ppt], priority: 2, refresh: true);
  }

  Future<void> _load(
    ElrcCourse c,
    ElrcLesson l,
    List<ElrcStudyKind> kinds, {
    required int priority,
    bool refresh = false,
    bool Function()? cancelled,
  }) async {
    if (_closed || c.courseId != l.courseId) return;
    final id = _key(c, l);
    final e = _touch(id);
    final epoch = _epoch;
    final dir = _bucket;
    bool valid() => epoch == _epoch && _entries[id] == e;
    e.loading++;
    try {
      await (e.reading ??= _hydrate(id, e));
      if (!valid()) return;
      _changed();
      var changed = false;
      for (final kind in kinds) {
        if (!valid() || _needsLogin || _pageIssue != null || cancelled?.call() == true) break;
        if (e.missing.contains(kind)) continue;
        if (!refresh && e.data.loaded.contains(kind) && !e.failed.containsKey(kind)) continue;
        final request = '$epoch/$id/${kind.name}';
        await _schedule(request, priority, () async {
          if (!valid() || _needsLogin || _pageIssue != null) return;
          try {
            final raw = await _fetch(c, l, kind, source);
            if (!valid()) return;
            e.data = e.data.withResource(kind, raw);
            e.failed.remove(kind);
            changed = true;
            if (kind == ElrcStudyKind.summary) _summaries[id] = e.data.summary;
            if (kind == ElrcStudyKind.ppt) e.liveSlides = true;
          } on ElrcStudyUnavailable {
            // Configuration is per resource. A missing transcript must not
            // prevent the other school-provided materials from loading.
            e.missing.add(kind);
            e.failed.remove(kind);
          } on ElrcException catch (error) {
            if (error.needsLogin) {
              if (valid()) _needsLogin = true;
            } else {
              e.failed[kind] = error.issue;
            }
          } on TimeoutException {
            e.failed[kind] = ElrcConnectionIssue.timeout;
          } on Object {
            e.failed[kind] = null;
          }
          if (valid()) _changed();
        });
        // Do not multiply a connection timeout by the number of categories.
        if (e.failed[kind] != null) break;
      }
      if (changed && valid()) {
        final full = e.data.complete;
        await _write(
          '$dir/$id.${full ? 'full' : 'part'}.json',
          {
            'title': l.title,
            'data': e.data.toCache(),
          },
          replace: full ? '$dir/$id.part.json' : null,
        );
      }
    } finally {
      e.loading--;
      _trim();
      if (valid()) _changed();
    }
  }

  // The authenticated web client can serve one material request at a time.
  // Share in-flight work and let a selected lesson overtake directory previews.
  Future<void> _schedule(String key, int priority, Future<void> Function() run) {
    if (_active?.key == key) return _active!.done.future;
    for (final queued in _queue) {
      if (queued.key == key) {
        if (priority > queued.priority) queued.priority = priority;
        return queued.done.future;
      }
    }
    final next = _Request(key, run, priority);
    _queue.add(next);
    if (_active == null) unawaited(_drain());
    return next.done.future;
  }

  Future<void> _drain() async {
    while (_queue.isNotEmpty) {
      final item = _queue.reduce((a, b) => a.priority >= b.priority ? a : b);
      _queue.remove(item);
      _active = item;
      try {
        await item.run();
      } finally {
        item.done.complete();
        _active = null;
      }
    }
  }

  void _reset() {
    _epoch++;
    _entries.clear();
    _summaries.clear();
    for (final item in _queue) {
      item.done.complete();
    }
    _queue.clear();
    _pinned = null;
  }

  Future<void> clearCache() async {
    if (_closed) return;
    _reset();
    _writeError = false;
    final clear = _serialize((dir) async {
      final files = Directory('${dir.path}/cache');
      if (await files.exists()) await files.delete(recursive: true);
    });
    _changed();
    await clear;
    if (_writeError) throw const FileSystemException('无法清除学习资料缓存');
  }

  @override
  void dispose() {
    _closed = true;
    _reset();
    super.dispose();
  }
}
