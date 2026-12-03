import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/coursebench_models.dart';
import 'auth_service.dart';

/// Clean-room HTTP client & cache layer for CourseBench (`https://coursebench.org/v1/*`).
class CourseBenchService extends ChangeNotifier {
  static const String defaultBaseUrl = 'https://coursebench.org';
  static const String webBaseUrl = 'https://coursebench.org';
  static const Duration cacheTtl = Duration(hours: 6);
  static const Duration requestTimeout = Duration(seconds: 15);

  static const String _coursesCacheKey = 'coursebench_courses_v1';
  static const String _coursesTsKey = 'coursebench_courses_ts_v1';
  static const String _teachersCacheKey = 'coursebench_teachers_v1';
  static const String _teachersTsKey = 'coursebench_teachers_ts_v1';
  static const String _recentCacheKey = 'coursebench_recent_v1';

  static final RegExp _embeddedCodeRegex =
      RegExp(r'(?:^|[^A-Za-z0-9])([A-Za-z]{2,6}\s*-?\s*\d{3,4}[A-Za-z]?)(?=$|[^A-Za-z0-9])');
  static final RegExp _bracketedCodeStripRegex =
      RegExp(r'(\[[^\]]*\]|\([^\)]*\)|（[^）]*）)');

  final AuthService _authService;
  final SharedPreferences _prefs;
  final http.Client _client;
  final bool _ownsClient;
  final String _baseUrl;
  final DateTime Function() _clock;

  int _lastSessionGeneration;
  bool _disposed = false;
  bool _coursesHydrated = false;
  bool _teachersHydrated = false;
  bool _recentHydrated = false;

  List<CourseBenchCourse> _courses = const [];
  List<CourseBenchTeacherBrief> _teachers = const [];
  List<CourseBenchComment> _recentCommentsCache = const [];
  DateTime? _lastCoursesUpdatedAt;
  DateTime? _lastTeachersUpdatedAt;
  bool _isOfflineFallback = false;

  final Map<String, CourseBenchCourse> _courseByNormalizedCode = {};
  final Map<String, CourseBenchCourse> _courseByNormalizedName = {};

  Future<List<CourseBenchCourse>>? _inFlightCourses;
  Future<List<CourseBenchTeacherBrief>>? _inFlightTeachers;

  int? _myUserId;
  int? _myUserIdGeneration;
  CourseBenchUserProfile? _myProfile;
  int? _myProfileGeneration;

  CourseBenchService(
    this._authService,
    this._prefs, {
    http.Client? client,
    String baseUrl = defaultBaseUrl,
    DateTime Function()? clock,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), ''),
        _clock = clock ?? DateTime.now,
        _lastSessionGeneration = _authService.sessionGeneration {
    _authService.addListener(_onAuthChanged);
  }

  bool get isLoggedIn =>
      _authService.isLoggedIn && (_authService.session?.geekpieToken?.isNotEmpty ?? false);
  bool get hasCourseCache {
    _hydrateCoursesIfNeeded();
    return _courses.isNotEmpty;
  }

  List<CourseBenchCourse> get courses {
    _hydrateCoursesIfNeeded();
    return _courses;
  }

  List<CourseBenchTeacherBrief> get teachers {
    _hydrateTeachersIfNeeded();
    return _teachers;
  }

  List<CourseBenchComment> get cachedRecentComments {
    _hydrateRecentIfNeeded();
    return _recentCommentsCache;
  }

  bool get isOfflineFallback => _isOfflineFallback;
  DateTime? get lastCoursesUpdatedAt => _lastCoursesUpdatedAt;
  int? get myUserId =>
      _myUserIdGeneration == _authService.sessionGeneration ? _myUserId : null;
  CourseBenchUserProfile? get myProfile =>
      _myProfileGeneration == _authService.sessionGeneration ? _myProfile : null;

  void _onAuthChanged() {
    if (_disposed) return;
    if (_authService.sessionGeneration != _lastSessionGeneration) {
      _lastSessionGeneration = _authService.sessionGeneration;
      _myUserId = null;
      _myUserIdGeneration = null;
      _myProfile = null;
      _myProfileGeneration = null;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _authService.removeListener(_onAuthChanged);
    if (_ownsClient) {
      _client.close();
    }
    super.dispose();
  }

  void _notifySafe() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  // ---------- Normalization & Matchers ----------

  static String normalizeCode(String raw) =>
      raw.toUpperCase().replaceAll(RegExp(r'[\s\-_]'), '');

  static String normalizeName(String raw) => raw
      .trim()
      .toLowerCase()
      .replaceAll('（', '(')
      .replaceAll('）', ')')
      .replaceAll('：', ':')
      .replaceAll(RegExp(r'\s+'), '');

  static List<String> _extractCourseCodes(String raw) {
    final codes = <String>[];
    for (final match in _embeddedCodeRegex.allMatches(raw)) {
      final token = match.group(1);
      if (token != null && token.isNotEmpty) {
        codes.add(normalizeCode(token));
      }
    }
    return codes;
  }

  static List<String> _splitTeacherTokens(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    return raw
        .split(RegExp(r'[,，、;；/\s]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != '其他')
        .toList();
  }

  void _rebuildCourseIndexes(List<CourseBenchCourse> items) {
    _courseByNormalizedCode.clear();
    _courseByNormalizedName.clear();
    for (final course in items) {
      final normCode = normalizeCode(course.code);
      if (normCode.isNotEmpty) {
        final existing = _courseByNormalizedCode[normCode];
        if (existing == null || course.commentNum > existing.commentNum) {
          _courseByNormalizedCode[normCode] = course;
        }
      }
      final normName = normalizeName(course.name);
      if (normName.isNotEmpty) {
        final existing = _courseByNormalizedName[normName];
        if (existing == null || course.commentNum > existing.commentNum) {
          _courseByNormalizedName[normName] = course;
        }
      }
    }
  }

  /// Resolves a CourseBench course cleanly in O(1) using code, embedded code
  /// in [name], or normalized course name. Returns `null` when unmatched.
  CourseBenchCourse? matchCourse({String? code, String? name}) {
    _hydrateCoursesIfNeeded();
    if (_courses.isEmpty) return null;

    if (code != null && code.trim().isNotEmpty) {
      final exactCode = _courseByNormalizedCode[normalizeCode(code)];
      if (exactCode != null) return exactCode;
    }

    if (name != null && name.trim().isNotEmpty) {
      for (final extracted in _extractCourseCodes(name)) {
        final byEmbedded = _courseByNormalizedCode[extracted];
        if (byEmbedded != null) return byEmbedded;
      }

      final byName = _courseByNormalizedName[normalizeName(name)];
      if (byName != null) return byName;

      // Also match after stripping embedded course codes or bracketed metadata.
      final stripped = name
          .replaceAll(_embeddedCodeRegex, ' ')
          .replaceAll(_bracketedCodeStripRegex, ' ')
          .trim();
      if (stripped.isNotEmpty) {
        final byStripped = _courseByNormalizedName[normalizeName(stripped)];
        if (byStripped != null) return byStripped;
      }
    }

    return null;
  }

  /// Picks the teaching group in [detail] whose teachers best overlap [teachersHint].
  CourseBenchCourseGroup? matchCourseGroup(
    CourseBenchCourseDetail detail,
    String? teachersHint,
  ) {
    final hintTokens = _splitTeacherTokens(teachersHint).map(normalizeName).toSet();
    if (hintTokens.isEmpty || detail.groups.isEmpty) return null;

    CourseBenchCourseGroup? best;
    var bestOverlap = 0;
    for (final group in detail.groups) {
      final groupNames = group.teachers
          .where((t) => !t.isPlaceholderOther)
          .map((t) => normalizeName(t.name))
          .where((n) => n.isNotEmpty)
          .toSet();
      final overlap = groupNames.intersection(hintTokens).length;
      if (overlap > bestOverlap ||
          (overlap > 0 && overlap == bestOverlap && (best == null || group.commentNum > best.commentNum))) {
        best = group;
        bestOverlap = overlap;
      }
    }
    return best;
  }

  // ---------- Hydration & Cache ----------

  void _hydrateCoursesIfNeeded() {
    if (_coursesHydrated) return;
    _coursesHydrated = true;
    final raw = _prefs.getString(_coursesCacheKey);
    final tsMs = _prefs.getInt(_coursesTsKey);
    if (tsMs != null) {
      _lastCoursesUpdatedAt = DateTime.fromMillisecondsSinceEpoch(tsMs);
    }
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _courses = List<CourseBenchCourse>.unmodifiable(
          decoded
              .whereType<Map<Object?, Object?>>()
              .map((m) => CourseBenchCourse.fromJson(m.cast<String, dynamic>())),
        );
        _rebuildCourseIndexes(_courses);
      }
    } catch (_) {
      // Ignore corrupted local cache and let network refresh overwrite it.
    }
  }

  void _hydrateTeachersIfNeeded() {
    if (_teachersHydrated) return;
    _teachersHydrated = true;
    final raw = _prefs.getString(_teachersCacheKey);
    final tsMs = _prefs.getInt(_teachersTsKey);
    if (tsMs != null) {
      _lastTeachersUpdatedAt = DateTime.fromMillisecondsSinceEpoch(tsMs);
    }
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _teachers = List<CourseBenchTeacherBrief>.unmodifiable(
          decoded
              .whereType<Map<Object?, Object?>>()
              .map((m) => CourseBenchTeacherBrief.fromJson(m.cast<String, dynamic>())),
        );
      }
    } catch (_) {
      // Ignore corrupted local cache.
    }
  }

  void _hydrateRecentIfNeeded() {
    if (_recentHydrated) return;
    _recentHydrated = true;
    final raw = _prefs.getString(_recentCacheKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _recentCommentsCache = List<CourseBenchComment>.unmodifiable(
          decoded
              .whereType<Map<Object?, Object?>>()
              .map((m) => CourseBenchComment.fromJson(m.cast<String, dynamic>())),
        );
      }
    } catch (_) {
      // Ignore corrupted recent cache.
    }
  }

  bool _isFresh(DateTime? timestamp) =>
      timestamp != null && _clock().difference(timestamp) < cacheTtl;

  Future<List<CourseBenchCourse>> loadCourses({bool forceRefresh = false}) async {
    _hydrateCoursesIfNeeded();

    if (!forceRefresh && _courses.isNotEmpty) {
      if (_isFresh(_lastCoursesUpdatedAt)) {
        return _courses;
      }
      // SWR: return cached data immediately and refresh silently in background.
      unawaited(_fetchAndCacheCourses().catchError((_) => _courses));
      return _courses;
    }

    try {
      return await _fetchAndCacheCourses();
    } catch (_) {
      if (_courses.isNotEmpty) {
        _isOfflineFallback = true;
        _notifySafe();
        return _courses;
      }
      rethrow;
    }
  }

  Future<List<CourseBenchCourse>> _fetchAndCacheCourses() {
    final active = _inFlightCourses;
    if (active != null) return active;

    final operation = () async {
      final data = await _requestJson('GET', '/v1/course/all', sendAuth: false);
      if (data is! List) {
        throw const CourseBenchException(message: '课程列表格式异常');
      }
      final parsed = List<CourseBenchCourse>.unmodifiable(
        data
            .whereType<Map<Object?, Object?>>()
            .map((m) => CourseBenchCourse.fromJson(m.cast<String, dynamic>())),
      );
      final now = _clock();
      _courses = parsed;
      _coursesHydrated = true;
      _lastCoursesUpdatedAt = now;
      _isOfflineFallback = false;
      _rebuildCourseIndexes(parsed);
      await _prefs.setString(
        _coursesCacheKey,
        jsonEncode(parsed.map((c) => c.toJson()).toList()),
      );
      await _prefs.setInt(_coursesTsKey, now.millisecondsSinceEpoch);
      _notifySafe();
      return parsed;
    }();

    _inFlightCourses = operation;
    return operation.whenComplete(() {
      if (identical(_inFlightCourses, operation)) {
        _inFlightCourses = null;
      }
    });
  }

  Future<List<CourseBenchTeacherBrief>> loadTeachers({bool forceRefresh = false}) async {
    _hydrateTeachersIfNeeded();

    if (!forceRefresh && _teachers.isNotEmpty) {
      if (_isFresh(_lastTeachersUpdatedAt)) {
        return _teachers;
      }
      unawaited(_fetchAndCacheTeachers().catchError((_) => _teachers));
      return _teachers;
    }

    try {
      return await _fetchAndCacheTeachers();
    } catch (_) {
      if (_teachers.isNotEmpty) {
        _isOfflineFallback = true;
        _notifySafe();
        return _teachers;
      }
      rethrow;
    }
  }

  Future<List<CourseBenchTeacherBrief>> _fetchAndCacheTeachers() {
    final active = _inFlightTeachers;
    if (active != null) return active;

    final operation = () async {
      final data = await _requestJson('GET', '/v1/teacher/all', sendAuth: false);
      if (data is! List) {
        throw const CourseBenchException(message: '教师列表格式异常');
      }
      final parsed = List<CourseBenchTeacherBrief>.unmodifiable(
        data
            .whereType<Map<Object?, Object?>>()
            .map((m) => CourseBenchTeacherBrief.fromJson(m.cast<String, dynamic>())),
      );
      final now = _clock();
      _teachers = parsed;
      _teachersHydrated = true;
      _lastTeachersUpdatedAt = now;
      _isOfflineFallback = false;
      await _prefs.setString(
        _teachersCacheKey,
        jsonEncode(parsed.map((t) => t.toJson()).toList()),
      );
      await _prefs.setInt(_teachersTsKey, now.millisecondsSinceEpoch);
      _notifySafe();
      return parsed;
    }();

    _inFlightTeachers = operation;
    return operation.whenComplete(() {
      if (identical(_inFlightTeachers, operation)) {
        _inFlightTeachers = null;
      }
    });
  }

  // ---------- Read Endpoints ----------

  Future<CourseBenchCourseDetail> getCourseDetail(int courseId) async {
    final data = await _requestJson('GET', '/v1/course/$courseId', sendAuth: false);
    if (data is! Map) {
      throw const CourseBenchException(message: '未找到课程详情');
    }
    return CourseBenchCourseDetail.fromJson(data.cast<String, dynamic>());
  }

  Future<CourseBenchTeacherDetail> getTeacherDetail(int teacherId) async {
    final data = await _requestJson('GET', '/v1/teacher/$teacherId', sendAuth: false);
    if (data is! Map) {
      throw const CourseBenchException(message: '未找到教师信息');
    }
    return CourseBenchTeacherDetail.fromJson(data.cast<String, dynamic>());
  }

  Future<CourseBenchRecentPage> loadRecentComments({int page = 1}) async {
    final data = await _requestJson('GET', '/v1/comment/recent/$page');
    if (data is! Map) {
      throw const CourseBenchException(message: '最新评教格式异常');
    }
    final result = CourseBenchRecentPage.fromJson(data.cast<String, dynamic>());
    if (page == 1 && result.comments.isNotEmpty) {
      _recentHydrated = true;
      _recentCommentsCache = List<CourseBenchComment>.unmodifiable(result.comments);
      await _prefs.setString(
        _recentCacheKey,
        jsonEncode(result.comments.take(10).map((c) => c.toJson()).toList()),
      );
      _notifySafe();
    }
    return result;
  }

  Future<List<CourseBenchComment>> getCourseComments(int courseId) async {
    final data = await _requestJson('GET', '/v1/comment/course/$courseId');
    return _parseCommentList(data);
  }

  Future<List<CourseBenchComment>> getCourseGroupComments(int groupId) async {
    final data = await _requestJson('GET', '/v1/comment/course_group/$groupId');
    return _parseCommentList(data);
  }

  Future<List<CourseBenchComment>> getUserComments(int userId) async {
    final data = await _requestJson('GET', '/v1/comment/user/$userId');
    return _parseCommentList(data);
  }

  List<CourseBenchComment> _parseCommentList(Object? data) {
    if (data is! List) return const [];
    return List<CourseBenchComment>.unmodifiable(
      data
          .whereType<Map<Object?, Object?>>()
          .map((m) => CourseBenchComment.fromJson(m.cast<String, dynamic>())),
    );
  }

  Future<int> getMyUserId({bool forceRefresh = false}) async {
    final generation = _authService.sessionGeneration;
    if (!isLoggedIn) {
      _myUserId = 0;
      _myUserIdGeneration = generation;
      return 0;
    }
    if (!forceRefresh && _myUserIdGeneration == generation && _myUserId != null) {
      return _myUserId!;
    }
    final data = await _requestJson('GET', '/v1/user/my_id');
    if (_authService.sessionGeneration != generation) {
      throw const AuthSessionChangedException();
    }
    final id = data is Map ? _asIntFromMap(data, 'id') : 0;
    _myUserId = id;
    _myUserIdGeneration = generation;
    _notifySafe();
    return id;
  }

  Future<CourseBenchUserProfile> getUserProfile(int userId) async {
    final generation = _authService.sessionGeneration;
    final data = await _requestJson('GET', '/v1/user/profile/$userId');
    if (data is! Map) {
      throw const CourseBenchException(message: '未找到用户信息');
    }
    final profile = CourseBenchUserProfile.fromJson(data.cast<String, dynamic>());
    if (_authService.sessionGeneration == generation && userId == _myUserId) {
      _myProfile = profile;
      _myProfileGeneration = generation;
    }
    return profile;
  }

  /// Explicit consent action linking or creating the caller's CourseBench user
  /// using their current GeekPie Casdoor access token.
  Future<CourseBenchUserProfile> ensureCasdoorAccount() async {
    final generation = _authService.sessionGeneration;
    final data = await _requestJson(
      'POST',
      '/v1/user/casdoor/ensure',
      requireAuth: true,
    );
    if (_authService.sessionGeneration != generation) {
      throw const AuthSessionChangedException();
    }
    if (data is! Map) {
      throw const CourseBenchException(message: '关联 CourseBench 账号失败');
    }
    final profile = CourseBenchUserProfile.fromJson(data.cast<String, dynamic>());
    _myUserId = profile.id;
    _myUserIdGeneration = generation;
    _myProfile = profile;
    _myProfileGeneration = generation;
    _notifySafe();
    return profile;
  }

  // ---------- Write Endpoints (Comments) ----------

  Future<int> postComment({
    required int groupId,
    required String title,
    required String content,
    required int semester,
    required bool isAnonymous,
    required List<int> scores,
    int studentScoreRanking = 2,
  }) async {
    final data = await _requestJson(
      'POST',
      '/v1/comment/post',
      requireAuth: true,
      body: {
        'group': groupId,
        'title': title.trim(),
        'content': content.trim(),
        'semester': semester,
        'is_anonymous': isAnonymous,
        'scores': scores,
        'student_score_ranking': studentScoreRanking,
      },
    );
    return data is Map ? _asIntFromMap(data, 'comment_id') : 0;
  }

  Future<void> updateComment({
    required int commentId,
    required String title,
    required String content,
    required int semester,
    required bool isAnonymous,
    required List<int> scores,
    int studentScoreRanking = 2,
  }) async {
    await _requestJson(
      'POST',
      '/v1/comment/update',
      requireAuth: true,
      body: {
        'id': commentId,
        'title': title.trim(),
        'content': content.trim(),
        'semester': semester,
        'is_anonymous': isAnonymous,
        'scores': scores,
        'student_score_ranking': studentScoreRanking,
      },
    );
  }

  Future<void> deleteComment(int commentId) async {
    await _requestJson(
      'POST',
      '/v1/comment/delete',
      requireAuth: true,
      body: {'id': commentId},
    );
  }

  /// `status`: 0 = neutral, 1 = like, 2 = dislike.
  Future<void> likeComment({required int commentId, required int status}) async {
    await _requestJson(
      'POST',
      '/v1/comment/like',
      requireAuth: true,
      body: {'id': commentId, 'status': status},
    );
  }

  // ---------- Replies ----------

  Future<CourseBenchRepliesResponse> getReplies(
    int commentId, {
    String sort = 'latest',
    bool showAll = true,
  }) async {
    final query = Uri(
      queryParameters: {
        'sort': sort,
        if (showAll) 'all': '1',
      },
    ).query;
    final data = await _requestJson('GET', '/v1/comment/$commentId/replies?$query');
    if (data is! Map) {
      throw const CourseBenchException(message: '回复列表格式异常');
    }
    return CourseBenchRepliesResponse.fromJson(data.cast<String, dynamic>());
  }

  Future<int> postReply({
    required int commentId,
    int? parentReplyId,
    required String content,
    required bool isAnonymous,
  }) async {
    final data = await _requestJson(
      'POST',
      '/v1/comment/$commentId/reply',
      requireAuth: true,
      body: {
        'parent_reply_id': parentReplyId,
        'content': content.trim(),
        'is_anonymous': isAnonymous,
      },
    );
    return data is Map ? _asIntFromMap(data, 'reply_id') : 0;
  }

  Future<CourseBenchReplyChain> getReplyChain(int replyId) async {
    final data = await _requestJson('GET', '/v1/reply/$replyId/chain');
    if (data is! Map) {
      throw const CourseBenchException(message: '回复上下文格式异常');
    }
    return CourseBenchReplyChain.fromJson(data.cast<String, dynamic>());
  }

  Future<void> likeReply({required int replyId, required int status}) async {
    await _requestJson(
      'POST',
      '/v1/reply/like',
      requireAuth: true,
      body: {'id': replyId, 'status': status},
    );
  }

  Future<void> updateReply({required int replyId, required String content}) async {
    await _requestJson(
      'POST',
      '/v1/reply/update',
      requireAuth: true,
      body: {'id': replyId, 'content': content.trim()},
    );
  }

  Future<void> deleteReply(int replyId) async {
    await _requestJson(
      'POST',
      '/v1/reply/delete',
      requireAuth: true,
      body: {'id': replyId},
    );
  }

  // ---------- Per-user Drafts ----------

  String _draftKey(int groupId) {
    final uid = _authService.session?.userId.trim() ?? '';
    final scope = uid.isNotEmpty ? uid : 'anon';
    return 'coursebench_draft_${scope}_$groupId';
  }

  CourseBenchDraft? loadDraft(int groupId) {
    final raw = _prefs.getString(_draftKey(groupId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final draft = CourseBenchDraft.fromJson(decoded.cast<String, dynamic>());
        return draft.hasMeaningfulContent ? draft : null;
      }
    } catch (_) {
      // Ignore malformed draft payload.
    }
    return null;
  }

  Future<void> saveDraft(CourseBenchDraft draft) async {
    if (!draft.hasMeaningfulContent) {
      await clearDraft(draft.groupId);
      return;
    }
    await _prefs.setString(_draftKey(draft.groupId), jsonEncode(draft.toJson()));
  }

  Future<void> clearDraft(int groupId) async {
    await _prefs.remove(_draftKey(groupId));
  }

  // ---------- HTTP Transport & Auth Recovery ----------

  Future<Object?> _requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool sendAuth = true,
    bool requireAuth = false,
  }) async {
    final generation = _authService.sessionGeneration;
    final token = _authService.session?.geekpieToken?.trim();

    if (requireAuth && (token == null || token.isEmpty)) {
      throw const CourseBenchUnauthenticatedException();
    }

    final uri = Uri.parse('$_baseUrl$path');
    final encodedBody = body == null ? null : jsonEncode(body);

    var response = await _sendRaw(
      method: method,
      uri: uri,
      encodedBody: encodedBody,
      token: sendAuth ? token : null,
    );

    if (response.statusCode == 401 && sendAuth && token != null && token.isNotEmpty) {
      if (_authService.sessionGeneration != generation) {
        throw const AuthSessionChangedException();
      }
      final renewal = await _authService.tryRenewSession(force: true);
      if (_authService.sessionGeneration != generation) {
        throw const AuthSessionChangedException();
      }
      final refreshedToken = _authService.session?.geekpieToken?.trim();
      if (renewal.isUsable && refreshedToken != null && refreshedToken.isNotEmpty) {
        response = await _sendRaw(
          method: method,
          uri: uri,
          encodedBody: encodedBody,
          token: refreshedToken,
        );
      } else {
        throw const CourseBenchBearerUnauthorizedException();
      }
    }

    Map<String, dynamic>? payload;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map) {
        payload = decoded.cast<String, dynamic>();
      }
    } catch (_) {
      // Non-JSON error response handled below.
    }

    final errCode = payload?['code']?.toString() ?? '';
    final errMsg = payload?['msg']?.toString() ??
        (response.statusCode >= 500
            ? 'CourseBench 服务暂时不可用 (${response.statusCode})'
            : '请求失败 (${response.statusCode})');

    if (response.statusCode == 403 && errCode == '35' || errCode == '35') {
      throw CourseBenchAccountNotLinkedException(errMsg);
    }
    if (response.statusCode == 503 || errCode == '37') {
      throw CourseBenchIdpUnavailableException(errMsg);
    }
    if (response.statusCode == 401 || errCode == '36') {
      throw CourseBenchBearerUnauthorizedException(errMsg);
    }
    if (response.statusCode == 400 && errCode == '17') {
      throw CourseBenchUnauthenticatedException(errMsg);
    }

    if (response.statusCode >= 400 || payload == null || payload['error'] == true) {
      throw CourseBenchException(
        code: errCode,
        statusCode: response.statusCode,
        message: errMsg,
      );
    }

    return payload['data'];
  }

  Future<http.Response> _sendRaw({
    required String method,
    required Uri uri,
    String? encodedBody,
    String? token,
  }) async {
    final headers = <String, String>{
      'Accept': 'application/json',
      if (encodedBody != null) 'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };

    if (method == 'POST') {
      return _client
          .post(uri, headers: headers, body: encodedBody)
          .timeout(requestTimeout);
    }
    return _client.get(uri, headers: headers).timeout(requestTimeout);
  }

  static int _asIntFromMap(Map<dynamic, dynamic> map, String key) {
    final val = map[key];
    if (val is int) return val;
    if (val is num) return val.toInt();
    if (val is String) return int.tryParse(val) ?? 0;
    return 0;
  }
}
