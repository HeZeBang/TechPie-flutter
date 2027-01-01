import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:webview_flutter/webview_flutter.dart';

import 'debug_logger.dart';
import 'elrc_timing.dart';

const _origin = 'https://elrc.shanghaitech.edu.cn';
const _courseList = '/learn/v1/course/video/review/1';
const _courseInfo = '/learn/v1/course/recording/video/info';
const _videoInfo = '/rman/v1/search/new/relation/videos';
const _fileInfo = '/rman/v1/entity/download/fileinfo';

class ElrcCourse {
  const ElrcCourse(
    this.name,
    this.courseId, {
    this.reviewId,
    this.courseNo,
    this.schoolYear,
    this.semester,
    this.description = '',
  });

  final String name;
  final String courseId;
  final String? reviewId;
  final String? courseNo;
  final String? schoolYear;
  final String? semester;
  final String description;

  Uri get referer => Uri.https(
        'elrc.shanghaitech.edu.cn',
        '/learn/videoreview/$courseId',
        {
          if (reviewId != null) 'id': reviewId!,
          if (schoolYear != null) 'schoolYear': schoolYear!,
          if (semester != null) 'semester': semester!,
        },
      );
}

class ElrcLesson {
  ElrcLesson({
    required this.courseId,
    required this.courseNo,
    required this.week,
    required this.weekDay,
    required this.weekDate,
    required this.section,
    required List<String> scheduleIds,
  }) : scheduleIds = List.unmodifiable(scheduleIds);

  final String courseId;
  final String courseNo;
  final String week;
  final String weekDay;
  final String weekDate;
  final String section;
  final List<String> scheduleIds;

  String get title => '第$week周 $weekDay · $section节';

  Map<String, Object> get query => {
        'courseId': courseId,
        'courseNo': courseNo,
        'week': week,
        'weekDay': weekDay,
        'section': section,
        'scheduleIds': scheduleIds,
      };
}

class ElrcSource {
  const ElrcSource(this.label, this.uri);

  final String label;
  final Uri uri;
}

/// Safe to display without exposing a response body or the failing URL.
enum ElrcConnectionIssue {
  page('ELRC 页面加载失败'),
  pageTimeout('ELRC 页面加载超时'),
  timeout('ELRC 请求超时'),
  network('ELRC 网络连接失败');

  const ElrcConnectionIssue(this.message);
  final String message;

  bool get needsPageReload => this == page || this == pageTimeout;
  String get guidance => needsPageReload ? '$message，请返回课程目录重新加载。' : '$message，请检查网络后重试。';
}

class ElrcException implements Exception {
  const ElrcException(this.message, {this.needsLogin = false, this.issue});
  ElrcException.connection(ElrcConnectionIssue issue) : this(issue.message, issue: issue);

  final String message;
  final bool needsLogin;
  final ElrcConnectionIssue? issue;

  @override
  String toString() => message;
}

enum _EnvelopeKind { status, success, material }

typedef _Camera = ({String seat, String name});

class _CameraLookup {
  _CameraLookup(this.result, this.created);
  final Future<Map<String, _Camera>> result;
  final Duration created;
  Map<String, String>? labels;
}

class ElrcClient {
  ElrcClient(this.webView, {Duration Function()? elapsed, DebugLogger? logger})
      : _logger = logger,
        _elapsed = elapsed ?? _monotonicClock();

  final DebugLogger? _logger;

  static Duration Function() _monotonicClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final Duration Function() _elapsed;

  final WebViewController webView;
  final _pending = <int, Completer<_Response>>{};
  final _cameraLookups = <String, _CameraLookup>{};
  var _requestId = 0;
  var _disposed = false;
  ElrcConnectionIssue? _pageIssue;
  static const _timeout = Duration(seconds: 25);

  // A failed navigation cannot deliver messages for the previous document.
  // Release its callers now, even when WKWebView never finishes evaluating JS.
  void pageFailed(ElrcConnectionIssue issue) {
    _pageIssue = issue;
    _cameraLookups.clear();
    for (final pending in _pending.values) {
      if (!pending.isCompleted) pending.complete(_Response(0, '', issue));
    }
  }

  void pageReady() {
    _cameraLookups.clear();
    _pageIssue = null;
  }

  Future<void> initialize() => webView.addJavaScriptChannel(
        'TechPieElrc',
        onMessageReceived: (message) {
          if (_disposed || message.message.length > 5 * 1024 * 1024) return;
          try {
            final Object? value = jsonDecode(message.message);
            if (value is! Map<String, dynamic>) return;
            final pending = _pending[value['id']];
            if (value['status'] is! num ||
                value['body'] is! String ||
                pending == null ||
                pending.isCompleted) {
              return;
            }
            pending.complete(
              _Response(
                (value['status'] as num).toInt(),
                value['body'] as String,
              ),
            );
          } on FormatException {
            return;
          }
        },
      );

  Future<List<ElrcCourse>> courses() async {
    _cameraLookups.clear();
    final result = <String, ElrcCourse>{};
    for (var page = 1; page <= 400; page++) {
      final data = _object(
        await _request(
          _courseList,
          kind: _EnvelopeKind.status,
          query: {
            'type': '1',
            'page': '$page',
            'size': '50',
            'courseTime': '1',
            'playType': '0',
            'orderBy': 'course_name',
          },
        ),
      );
      final total = data['total'];
      final size = data['size'];
      if (data['page'] != page || total is! int || total < 0 || size is! int || size < 1) {
        throw const ElrcException('课程列表格式发生变化');
      }

      final rows = _items(data['results']);
      final previousCount = result.length;
      for (final value in rows) {
        final row = _object(value);
        final name = _requiredText(row['courseName']);
        final id = _requiredText(row['courseId']);
        final number = _optional(row['courseNumber']);
        final serial = _optional(row['serialNumber']);
        final term = _optional(row['showSemester']);
        final course = ElrcCourse(
          name,
          id,
          reviewId: _optional(row['id']),
          courseNo: number,
          schoolYear: _optional(row['schoolYear']),
          semester: _optional(row['semester']),
          description: [number, serial, term]
              .whereType<String>()
              .where((part) => part.isNotEmpty)
              .join(' · '),
        );
        result.putIfAbsent(course.referer.toString(), () => course);
      }
      if (page * size >= total) {
        return List.unmodifiable(result.values);
      }
      if (rows.isEmpty || result.length == previousCount) {
        throw const ElrcException('课程列表分页异常');
      }
    }
    throw const ElrcException('课程列表分页异常');
  }

  Future<List<ElrcLesson>> lessons(ElrcCourse course) async {
    final data = _object(
      await _request(
        _courseInfo,
        kind: _EnvelopeKind.status,
        referer: course.referer,
        query: {
          'courseId': course.courseId,
          if (course.reviewId != null) 'id': course.reviewId!,
          if (course.schoolYear != null) 'schoolYear': course.schoolYear!,
          if (course.semester != null) 'semester': course.semester!,
        },
      ),
    );
    if (_requiredText(data['courseId']) != course.courseId) {
      throw const ElrcException('返回的课程与所选课程不一致');
    }
    final result = <String, ElrcLesson>{};
    // The timetable can include future weeks and lesson placeholders without
    // recordings. A present, malformed collection must still be rejected.
    for (final weekValue in _items(data['recordingVideoInfoShows'] ?? const [])) {
      final week = _object(weekValue);
      for (final detailValue in _items(week['recordInfoDetailList'] ?? const [])) {
        final detail = _object(detailValue);
        final live = detail['courseLiveInfo'] == null
            ? <String, dynamic>{}
            : _object(detail['courseLiveInfo']);
        final nestedCourseId = _text(live['courseId']);
        if (nestedCourseId.isNotEmpty && nestedCourseId != course.courseId) {
          throw const ElrcException('课次与所选课程不一致');
        }
        final schedules = <String>{};
        final liveSchedule = _text(live['scheduleId']);
        if (liveSchedule.isNotEmpty) schedules.add(liveSchedule);
        for (final value in _items(detail['videoInfoList'] ?? const [])) {
          final scheduleId = _text(_object(value)['scheduleId']);
          if (scheduleId.isNotEmpty) schedules.add(scheduleId);
        }
        final lesson = ElrcLesson(
          courseId: nestedCourseId.isEmpty ? course.courseId : nestedCourseId,
          courseNo: _first([
            live['courseNo'],
            detail['courseNo'],
            detail['course_number'],
            detail['courseNumber'],
            data['courseNo'],
            data['course_number'],
            data['courseNumber'],
            course.courseNo,
          ]),
          week: _text(week['week']),
          weekDay: _text(detail['weekDay']),
          weekDate: _text(detail['weekDate']),
          section: _text(detail['section']),
          scheduleIds: schedules.toList(),
        );
        if (lesson.courseNo.isEmpty ||
            lesson.week.isEmpty ||
            lesson.weekDay.isEmpty ||
            lesson.section.isEmpty ||
            lesson.scheduleIds.isEmpty) {
          continue;
        }
        result[jsonEncode([
          lesson.courseId,
          lesson.courseNo,
          lesson.week,
          lesson.weekDay,
          lesson.section,
          lesson.scheduleIds,
        ])] = lesson;
      }
    }
    if (result.isEmpty) throw const ElrcException('这门课程暂无录播课次');
    return List.unmodifiable(result.values);
  }

  // Only stable, course-authorized identifiers are reused. File locations
  // and signed URLs are resolved afresh when opening a recording.
  String _cameraKey(ElrcCourse course, ElrcLesson lesson) =>
      jsonEncode([course.referer.toString(), lesson.query]);

  /// The visible-row synopsis and the player need the same catalogue. Share
  /// the in-flight lookup too. Only IDs and display labels outlive the request.
  Future<(_CameraLookup, Map<String, _Camera>)> _videos(
    ElrcCourse course,
    ElrcLesson lesson,
  ) async {
    final key = _cameraKey(course, lesson);
    final previous = _cameraLookups.remove(key);
    final now = _elapsed();
    final lookup = previous != null && now - previous.created < const Duration(minutes: 2)
        ? previous
        : _CameraLookup(_loadCameras(course, lesson), now);
    _cameraLookups[key] = lookup;
    if (_cameraLookups.length > 32) _cameraLookups.remove(_cameraLookups.keys.first);
    try {
      return (lookup, await lookup.result);
    } catch (_) {
      if (identical(_cameraLookups[key], lookup)) _cameraLookups.remove(key);
      rethrow;
    }
  }

  Future<Map<String, _Camera>> _loadCameras(
    ElrcCourse course,
    ElrcLesson lesson,
  ) async {
    if (lesson.courseId != course.courseId) {
      throw const ElrcException('课次与所选课程不一致');
    }

    final videoPage = _object(
      await _request(
        _videoInfo,
        kind: _EnvelopeKind.success,
        body: lesson.query,
        referer: course.referer,
      ),
    );
    final videos = <String, _Camera>{};
    for (final value in _items(videoPage['data'])) {
      final video = _object(value);
      final contentId = _requiredText(video['contentId_']);
      if (videos.containsKey(contentId)) {
        throw const ElrcException('视频标识重复');
      }
      videos[contentId] = (
        seat: _text(video['seat']),
        name: _first([video['name'], video['name_']]),
      );
    }
    if (videos.isEmpty) throw const ElrcException('这个课次暂无视频');
    return videos;
  }

  Future<Map<String, String>> studyCameras(ElrcCourse course, ElrcLesson lesson) async {
    final (lookup, videos) = await _videos(course, lesson);
    if (lookup.labels case final labels?) return labels;
    final result = <String, String>{};
    for (final entry in videos.entries) {
      final v = entry.value;
      result[entry.key] = _sourceLabel(_first([v.seat, v.name]), result.length);
    }
    return lookup.labels = Map<String, String>.unmodifiable(result);
  }

  /// A late material failure must not discard a newer page's camera list.
  void invalidateStudyCameras(
    ElrcCourse course,
    ElrcLesson lesson,
    Map<String, String> previous,
  ) {
    final key = _cameraKey(course, lesson);
    if (identical(_cameraLookups[key]?.labels, previous)) _cameraLookups.remove(key);
  }

  Future<Object?> readMaterial(
    ElrcCourse course,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    if (!RegExp(r'^/[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*$').hasMatch(path)) {
      throw const ElrcException('学习资料来源不可用');
    }
    return _request(
      path,
      kind: _EnvelopeKind.material,
      query: query,
      body: body,
      referer: course.referer,
    );
  }

  Future<Uint8List?> readSlide(Uri value) async {
    final uri = Uri.parse(_origin).resolveUri(value);
    if (!isElrcMediaUri(uri) || uri.path == '/') return null;
    final response = await _send(uri, null, Uri.parse(_origin), image: true);
    if (response.status != 200 || response.body.isEmpty) return null;
    return base64Decode(response.body);
  }

  Future<List<ElrcSource>> sources(
    ElrcCourse course,
    ElrcLesson lesson, {
    bool Function()? isActive,
  }) async {
    final (lookup, videos) = await _videos(course, lesson);
    if (isActive?.call() == false) throw const ElrcException('已取消加载');
    final key = _cameraKey(course, lesson);
    try {
      // Always resolve and validate file addresses for this playback.
      return await _resolveFiles(course, videos);
    } catch (_) {
      // A retried launch must rediscover cameras that are still being processed.
      if (identical(_cameraLookups[key], lookup)) _cameraLookups.remove(key);
      rethrow;
    }
  }

  Future<List<ElrcSource>> _resolveFiles(
    ElrcCourse course,
    Map<String, _Camera> videos,
  ) async {
    final files = <String, Map<String, dynamic>>{};
    for (final value in _items(
      await _request(
        _fileInfo,
        kind: _EnvelopeKind.success,
        body: videos.keys.toList(),
        referer: course.referer,
      ),
    )) {
      final file = _object(value);
      final contentId = _requiredText(file['contentId']);
      if (files.containsKey(contentId)) {
        throw const ElrcException('视频文件标识重复');
      }
      files[contentId] = file;
    }

    final result = <ElrcSource>[];
    ElrcException? failure;
    for (final entry in videos.entries) {
      final video = entry.value;
      final file = files[entry.key];
      if (file == null) {
        failure ??= const ElrcException('视频信息与文件信息不一致');
        continue;
      }
      final name = _first([
        video.seat,
        file['seat'],
        video.name,
        file['entityName'],
      ]);
      for (final address in _addresses(file)) {
        try {
          result.add(ElrcSource(_sourceLabel(name, result.length), _mediaUri(address)));
          break;
        } on ElrcException catch (e) {
          // Never pass an invalid link to the relay, even as a fallback.
          failure ??= e;
        }
      }
    }
    if (result.isEmpty) throw failure ?? const ElrcException('没有可播放的视频地址');
    return List.unmodifiable(result);
  }

  String _sourceLabel(String name, int index) {
    final normalized = name.toLowerCase();
    if (normalized.contains('tchpan') || name.contains('全景')) {
      return '全景画面';
    }
    if (normalized.contains('screen') || name.contains('屏幕')) {
      return '屏幕画面';
    }
    if (normalized == 'tch' ||
        normalized.contains('teacher') ||
        name.contains('教师') ||
        name.contains('近景')) {
      return '教师画面';
    }
    return name.isEmpty ? '机位 ${index + 1}' : name;
  }

  Future<Object?> _request(
    String path, {
    required _EnvelopeKind kind,
    Map<String, String>? query,
    Object? body,
    Uri? referer,
  }) async {
    final stage = switch (path) {
      _courseList => ElrcStage.courses,
      _courseInfo => ElrcStage.lessons,
      _videoInfo => ElrcStage.cameras,
      _fileInfo => ElrcStage.files,
      _ => null,
    };
    final timer = stage?.start(_logger);
    final _Response response;
    try {
      response = await _send(
        Uri.https('elrc.shanghaitech.edu.cn', path, query),
        body,
        referer ?? Uri.parse('$_origin/learn/videoreview?type=1'),
      );
      timer?.finish(status: response.status);
    } catch (_) {
      timer?.finish(failed: true);
      rethrow;
    }
    final responseBody = response.body.replaceFirst('\uFEFF', '');
    if (response.status == 408 || response.status == 504) {
      throw ElrcException.connection(ElrcConnectionIssue.timeout);
    }
    if (response.status == 0 || response.status == 429 || response.status >= 500) {
      throw ElrcException.connection(ElrcConnectionIssue.network);
    }
    if (response.status == 401 || responseBody.trimLeft().startsWith('<')) {
      throw const ElrcException('ELRC 登录已失效', needsLogin: true);
    }
    if (response.status == 403) throw const ElrcException('没有访问权限');
    if (response.status < 200 || response.status >= 300) {
      throw ElrcException('ELRC 请求失败（${response.status}）');
    }
    try {
      final Object? decoded = jsonDecode(responseBody);
      final envelope = _object(decoded);
      return switch (kind) {
        _EnvelopeKind.material => _readMaterial(envelope),
        _EnvelopeKind.status => _readStatusData(envelope),
        _EnvelopeKind.success => _readSuccessData(envelope),
      };
    } on FormatException {
      throw const ElrcException('ELRC 返回格式发生变化');
    }
  }

  Object? _readMaterial(Map<String, dynamic> envelope) {
    if (envelope['status'] == 401) throw const ElrcException('登录已失效', needsLogin: true);
    if (envelope['success'] == false ||
        !const [null, 0, 200].contains(envelope['status']) ||
        !envelope.containsKey('data')) {
      throw const ElrcException('读取学习资料失败');
    }
    return envelope['data'];
  }

  Object? _readStatusData(Map<String, dynamic> envelope) {
    final status = envelope['status'];
    if (status != null && status is! num) {
      throw const ElrcException('ELRC 返回格式发生变化');
    }
    if (status is num && status != 0 && status != 200) {
      if (status == 401) {
        throw const ElrcException('ELRC 登录已失效', needsLogin: true);
      }
      if (status == 403) throw const ElrcException('没有访问权限');
      final message = _text(envelope['message']);
      throw ElrcException(message.isEmpty ? 'ELRC 请求失败' : message);
    }
    if (!envelope.containsKey('data') || !_hasData(envelope['data'])) {
      throw const ElrcException('ELRC 返回格式发生变化');
    }
    return envelope['data'];
  }

  Object? _readSuccessData(Map<String, dynamic> envelope) {
    final success = envelope['success'];
    if (success != null && success is! bool) {
      throw const ElrcException('ELRC 返回格式发生变化');
    }
    if (success == false) throw const ElrcException('ELRC 请求失败');
    if (!envelope.containsKey('data') || !_hasData(envelope['data'])) {
      throw const ElrcException('ELRC 返回格式发生变化');
    }
    return envelope['data'];
  }

  Future<_Response> _send(Uri uri, Object? body, Uri referer, {bool image = false}) async {
    if (_disposed) throw const ElrcException('ELRC 页面已关闭');
    if (_pageIssue case final issue?) throw ElrcException.connection(issue);
    final id = ++_requestId;
    final pending = _pending[id] = Completer<_Response>();
    final encodedBody = body == null ? null : jsonEncode(body);
    final readBody = image
        ? '''
    let text = '';
    const type = response.headers.get('content-type') || '';
    if (response.ok && type.toLowerCase().startsWith('image/')) {
      const blob = await response.blob();
      if (blob.size <= 3 * 1024 * 1024) {
        text = await new Promise((resolve, reject) => {
          const reader = new FileReader();
          reader.onerror = reject;
          reader.onload = () => resolve(String(reader.result).split(',')[1]);
          reader.readAsDataURL(blob);
        });
      }
    }
'''
        : 'const text = await response.text();';
    try {
      // The channel, not the script result (a Promise on WebKit), carries
      // the response. The deadline also covers a stalled script dispatch.
      final dispatch = webView.runJavaScript('''
void (async () => {
  const id = $id;
  if (location.origin !== ${jsonEncode(_origin)}) {
    TechPieElrc.postMessage(JSON.stringify({id, status: 0, body: ''}));
    return;
  }
  const abort = new AbortController();
  const timer = setTimeout(() => abort.abort(), ${_timeout.inMilliseconds});
  try {
    const response = await fetch(${jsonEncode(uri.toString())}, {
      method: ${jsonEncode(body == null ? 'GET' : 'POST')},
      signal: abort.signal,
      credentials: 'same-origin',
      redirect: 'error',
      cache: 'no-store',
      referrer: ${jsonEncode(referer.toString())},
      headers: {
        'Accept': '*/*',
        'Accept-Language': 'zh-CN,zh;q=0.8,en-US;q=0.7',
        ${encodedBody == null ? '' : "'Content-Type': 'application/json; charset=utf-8',"}
      },
      ${encodedBody == null ? '' : 'body: ${jsonEncode(encodedBody)},'}
    });
    $readBody
    const message = JSON.stringify({id, status: response.status, body: text});
    TechPieElrc.postMessage(text.length <= 4 * 1024 * 1024 && message.length <= 5 * 1024 * 1024
      ? message : JSON.stringify({id, status: 413, body: ''}));
  } catch (_) {
    TechPieElrc.postMessage(JSON.stringify({id, status: abort.signal.aborted ? 408 : 0, body: ''}));
  } finally {
    clearTimeout(timer);
  }
})();
''');
      unawaited(
        dispatch.catchError((Object _) {
          if (!pending.isCompleted) pending.complete(const _Response(0, ''));
        }),
      );
      final result = await pending.future.timeout(_timeout);
      if (result.issue case final issue?) throw ElrcException.connection(issue);
      return result;
    } on TimeoutException {
      throw ElrcException.connection(ElrcConnectionIssue.timeout);
    } on ElrcException {
      rethrow;
    } catch (_) {
      throw ElrcException.connection(ElrcConnectionIssue.network);
    } finally {
      _pending.remove(id);
    }
  }

  void dispose() {
    _disposed = true;
    _cameraLookups.clear();
    for (final pending in _pending.values) {
      if (!pending.isCompleted) pending.complete(const _Response(0, ''));
    }
    _pending.clear();
  }
}

class _Response {
  const _Response(this.status, this.body, [this.issue]);
  final ElrcConnectionIssue? issue;
  final int status;
  final String body;
}

Map<String, dynamic> _object(Object? value) {
  if (value is Map<String, dynamic>) return value;
  throw const ElrcException('ELRC 返回格式发生变化');
}

List<dynamic> _items(Object? value) {
  if (value is List<dynamic>) return value;
  throw const ElrcException('ELRC 返回格式发生变化');
}

bool _hasData(Object? value) {
  if (value == null) return false;
  if (value is List<Object?>) return value.isNotEmpty;
  if (value is Map<Object?, Object?>) return value.isNotEmpty;
  return true;
}

String _text(Object? value) {
  if (value is String) return value.trim();
  if (value is num) return value.toString();
  return '';
}

String _requiredText(Object? value) {
  final result = _text(value);
  if (result.isEmpty) {
    throw const ElrcException('ELRC 返回格式发生变化');
  }
  return result;
}

String? _optional(Object? value) {
  if (value == null) return null;
  final result = _text(value);
  if (value is String && result.isEmpty) return null;
  if (result.isEmpty) {
    throw const ElrcException('ELRC 返回格式发生变化');
  }
  return result;
}

String _first(Iterable<Object?> values) {
  for (final value in values) {
    final result = _text(value);
    if (result.isNotEmpty) return result;
  }
  return '';
}

Iterable<String> _addresses(Map<String, dynamic> file) sync* {
  // Some lessons list an empty camera or keep a secondary file alongside
  // the stream. Prefer streaming groups and validate every candidate.
  final groups = file['fileGroups'];
  if (groups is List) {
    for (final streaming in [true, false]) {
      for (final group in groups.whereType<Map<String, dynamic>>()) {
        if (_text(group['showName']).contains('流媒体') != streaming) continue;
        for (final field in ['fileItems', 'files']) {
          final files = group[field];
          if (files is! List) continue;
          for (final item in files.whereType<Map<String, dynamic>>()) {
            for (final name in ['displayPath', 'filePath', 'fileAddress', 'downloadAddress']) {
              final address = _text(item[name]);
              if (address.isNotEmpty) yield address;
            }
          }
        }
      }
    }
  }
  final fallback = file['downloadAddress'];
  for (final value in fallback is List ? fallback : [fallback]) {
    final address = _text(value);
    if (address.isNotEmpty) yield address;
  }
}

Uri _mediaUri(String address) {
  final normalized = address.trim();
  if (normalized.isEmpty ||
      normalized.codeUnits.any(
        (value) => value <= 0x20 || value == 0x7f || value == 0x5c,
      )) {
    throw const ElrcException('视频地址格式不正确');
  }
  final Uri uri;
  try {
    uri = Uri.parse(_origin).resolve(normalized);
  } on FormatException {
    throw const ElrcException('视频地址格式不正确');
  }
  if (!isElrcMediaUri(uri)) {
    throw const ElrcException('视频地址不属于 ELRC');
  }
  if (!uri.path.contains('/bucket-z/') || uri.queryParameters.containsKey('isSysAuth')) {
    return uri;
  }
  return Uri.parse(
    '${uri.toString()}${uri.query.isEmpty ? '?' : '&'}isSysAuth=true',
  );
}

bool isElrcMediaUri(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host == 'elrc.shanghaitech.edu.cn' &&
    uri.port == 443 &&
    uri.userInfo.isEmpty &&
    !uri.hasFragment;
