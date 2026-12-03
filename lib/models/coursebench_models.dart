import 'package:flutter/material.dart';

/// Official ShanghaiTech institute display metadata matching CourseBench.
class CourseBenchInstitute {
  const CourseBenchInstitute({
    required this.name,
    required this.abbr,
    required this.color,
  });

  final String name;
  final String abbr;
  final Color color;

  static const Map<String, CourseBenchInstitute> catalog = {
    '信息科学与技术学院': CourseBenchInstitute(
      name: '信息科学与技术学院',
      abbr: 'SIST',
      color: Color(0xFF4690F0),
    ),
    '物质科学与技术学院': CourseBenchInstitute(
      name: '物质科学与技术学院',
      abbr: 'SPST',
      color: Color(0xFF00A650),
    ),
    '生命科学与技术学院': CourseBenchInstitute(
      name: '生命科学与技术学院',
      abbr: 'SLST',
      color: Color(0xFFF39800),
    ),
    '创意与艺术学院': CourseBenchInstitute(
      name: '创意与艺术学院',
      abbr: 'SCA',
      color: Color(0xFF000000),
    ),
    '创业与管理学院': CourseBenchInstitute(
      name: '创业与管理学院',
      abbr: 'SEM',
      color: Color(0xFF7D3C92),
    ),
    '人文科学研究院': CourseBenchInstitute(
      name: '人文科学研究院',
      abbr: 'IH',
      color: Color(0xFFA40050),
    ),
    '生物医学工程学院': CourseBenchInstitute(
      name: '生物医学工程学院',
      abbr: 'BME',
      color: Color(0xFF101F5B),
    ),
    '数学科学研究所': CourseBenchInstitute(
      name: '数学科学研究所',
      abbr: 'IMS',
      color: Color(0xFF2800AE),
    ),
    '其他学院': CourseBenchInstitute(
      name: '其他学院',
      abbr: 'Other',
      color: Color(0xFF757575),
    ),
  };

  static final List<String> knownNames = List<String>.unmodifiable(catalog.keys);

  static String abbrOf(String institute) {
    final trimmed = institute.trim();
    if (trimmed.isEmpty) return 'None';
    return catalog[trimmed]?.abbr ?? trimmed;
  }

  static Color colorOf(String institute, {Brightness brightness = Brightness.light}) {
    final raw = catalog[institute.trim()]?.color ?? const Color(0xFF757575);
    if (brightness == Brightness.dark && raw.toARGB32() == 0xFF000000) {
      return const Color(0xFF52525B);
    }
    return raw;
  }
}

/// Overall CourseBench rating tier label & color.
class CourseBenchScoreTier {
  const CourseBenchScoreTier({
    required this.label,
    required this.color,
    required this.hasEnoughData,
  });

  final String label;
  final Color color;
  final bool hasEnoughData;
}

/// Constants and helpers matching CourseBench's 4-dimension scoring semantics.
abstract final class CourseBenchScore {
  static const int dimensionCount = 4;
  static const int enoughDataThreshold = 3;

  static const List<String> dimensionLabels = [
    '课程质量',
    '作业用时',
    '考核难度',
    '给分情况',
  ];

  static const List<List<String>> dimensionScaleLabels = [
    ['很差', '较差', '一般', '较好', '很好'],
    ['>8h', '4-8h', '2-4h', '1-2h', '<1h'],
    ['很难', '较难', '适中', '偏易', '简单'],
    ['很差', '较差', '一般', '较好', '很好'],
  ];

  static const List<String> ratingEmojis = ['😭', '☹️', '🙁', '🙂', '😊'];

  static const List<Color> scaleColors = [
    Color(0xFFFF5252),
    Color(0xFFFF892F),
    Color(0xFFFFC107),
    Color(0xFFA4BE23),
    Color(0xFF1B5E20),
  ];

  static const List<(String, Color)> tierEntries = [
    ('数据不足', Color(0xFFB0B0B0)),
    ('差评如潮', Color(0xFFB71C1C)),
    ('特别差评', Color(0xFFFF5252)),
    ('多半差评', Color(0xFFFF892F)),
    ('褒贬不一', Color(0xFFFFC107)),
    ('多半好评', Color(0xFFA4BE23)),
    ('特别好评', Color(0xFF709800)),
    ('好评如潮', Color(0xFF1B5E20)),
  ];

  static double averageOf(List<double> scores) {
    if (scores.isEmpty) return 0;
    var sum = 0.0;
    for (final s in scores) {
      sum += s;
    }
    return sum / scores.length;
  }

  static CourseBenchScoreTier tierOf(double average, int commentCount) {
    if (commentCount < enoughDataThreshold || average <= 0) {
      final (label, color) = tierEntries[0];
      return CourseBenchScoreTier(
        label: label,
        color: color,
        hasEnoughData: false,
      );
    }
    final rounded = average.round();
    final int idx;
    if (rounded <= 1) {
      idx = 1;
    } else if (rounded >= 5) {
      idx = 6;
    } else {
      idx = rounded;
    }
    final (label, color) = tierEntries[idx];
    return CourseBenchScoreTier(
      label: label,
      color: color,
      hasEnoughData: true,
    );
  }

  static (String label, Color color) dimensionInfo(int dimensionIndex, num value) {
    final dim = dimensionIndex.clamp(0, dimensionCount - 1);
    final idx = value.round().clamp(1, 5) - 1;
    return (dimensionScaleLabels[dim][idx], scaleColors[idx]);
  }

  static String formatScore(double value) => value.toStringAsFixed(1);
}

/// Semester encoding (`YYYYSS`: 1=秋学期, 2=春学期, 3=暑学期).
abstract final class CourseBenchSemester {
  static const int minYear = 2014;
  static const Map<int, String> termNames = {
    1: '秋学期',
    2: '春学期',
    3: '暑学期',
  };

  static int encode(int year, int term) => year * 100 + term;

  static (int year, int term)? decode(int value) {
    final year = value ~/ 100;
    final term = value % 100;
    if (year < minYear || term < 1 || term > 3) return null;
    return (year, term);
  }

  static String format(int value) {
    final decoded = decode(value);
    if (decoded == null) return value > 0 ? '$value' : '未知学期';
    final (year, term) = decoded;
    return '$year ${termNames[term] ?? ''}';
  }

  static int defaultSemester({DateTime? now}) {
    final dt = now ?? DateTime.now();
    if (dt.month >= 9) return encode(dt.year, 1);
    if (dt.month >= 6) return encode(dt.year - 1, 3);
    if (dt.month >= 2) return encode(dt.year - 1, 2);
    return encode(dt.year - 1, 1);
  }

  static List<int> availableSemesters({DateTime? now}) {
    final maxYear = (now ?? DateTime.now()).year;
    final out = <int>[];
    for (var year = maxYear; year >= minYear; year--) {
      for (var term = 3; term >= 1; term--) {
        out.add(encode(year, term));
      }
    }
    return out;
  }
}

List<double> _parseScoreList(Object? raw) {
  if (raw is! List) return const [0, 0, 0, 0];
  final result = List<double>.filled(CourseBenchScore.dimensionCount, 0);
  for (var i = 0; i < CourseBenchScore.dimensionCount && i < raw.length; i++) {
    final item = raw[i];
    if (item is num) {
      result[i] = item.toDouble();
    }
  }
  return List<double>.unmodifiable(result);
}

int _asInt(Object? raw, {int fallback = 0}) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw) ?? fallback;
  return fallback;
}

double _asDouble(Object? raw, {double fallback = 0}) {
  if (raw is double) return raw;
  if (raw is num) return raw.toDouble();
  if (raw is String) return double.tryParse(raw) ?? fallback;
  return fallback;
}

String _asString(Object? raw, {String fallback = ''}) =>
    raw is String ? raw : (raw?.toString() ?? fallback);

bool _asBool(Object? raw, {bool fallback = false}) {
  if (raw is bool) return raw;
  if (raw is num) return raw != 0;
  return fallback;
}

@immutable
class CourseBenchTeacherBrief {
  const CourseBenchTeacherBrief({
    required this.id,
    required this.name,
    this.institute = '',
    this.photo = '',
    this.job = '',
    this.introduction = '',
  });

  final int id;
  final String name;
  final String institute;
  final String photo;
  final String job;
  final String introduction;

  bool get isPlaceholderOther => name.trim() == '其他';

  factory CourseBenchTeacherBrief.fromJson(Map<String, dynamic> json) {
    return CourseBenchTeacherBrief(
      id: _asInt(json['id']),
      name: _asString(json['name']),
      institute: _asString(json['institute']),
      photo: _asString(json['photo']),
      job: _asString(json['job']),
      introduction: _asString(json['introduction']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (institute.isNotEmpty) 'institute': institute,
        if (photo.isNotEmpty) 'photo': photo,
        if (job.isNotEmpty) 'job': job,
        if (introduction.isNotEmpty) 'introduction': introduction,
      };
}

@immutable
class CourseBenchCourse {
  const CourseBenchCourse({
    required this.id,
    required this.name,
    required this.code,
    required this.institute,
    required this.credit,
    required this.scores,
    required this.commentNum,
  });

  final int id;
  final String name;
  final String code;
  final String institute;
  final double credit;
  final List<double> scores;
  final int commentNum;

  double get averageScore => CourseBenchScore.averageOf(scores);
  CourseBenchScoreTier get tier => CourseBenchScore.tierOf(averageScore, commentNum);

  factory CourseBenchCourse.fromJson(Map<String, dynamic> json) {
    return CourseBenchCourse(
      id: _asInt(json['id']),
      name: _asString(json['name']),
      code: _asString(json['code']),
      institute: _asString(json['institute']),
      credit: _asDouble(json['credit']),
      scores: _parseScoreList(json['score']),
      commentNum: _asInt(json['comment_num']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'code': code,
        'institute': institute,
        'credit': credit,
        'score': scores,
        'comment_num': commentNum,
      };
}

@immutable
class CourseBenchCourseGroup {
  const CourseBenchCourseGroup({
    required this.id,
    required this.code,
    required this.scores,
    required this.commentNum,
    required this.teachers,
  });

  final int id;
  final String code;
  final List<double> scores;
  final int commentNum;
  final List<CourseBenchTeacherBrief> teachers;

  double get averageScore => CourseBenchScore.averageOf(scores);
  CourseBenchScoreTier get tier => CourseBenchScore.tierOf(averageScore, commentNum);

  String get teacherDisplay {
    if (teachers.isEmpty) return '未署名授课组';
    return teachers.map((t) => t.name).where((n) => n.isNotEmpty).join(' / ');
  }

  factory CourseBenchCourseGroup.fromJson(Map<String, dynamic> json) {
    final rawTeachers = json['teachers'];
    return CourseBenchCourseGroup(
      id: _asInt(json['id']),
      code: _asString(json['code']),
      scores: _parseScoreList(json['score']),
      commentNum: _asInt(json['comment_num']),
      teachers: rawTeachers is List
          ? rawTeachers
              .whereType<Map<Object?, Object?>>()
              .map((m) => CourseBenchTeacherBrief.fromJson(m.cast<String, dynamic>()))
              .toList()
          : const [],
    );
  }
}

@immutable
class CourseBenchCourseDetail {
  const CourseBenchCourseDetail({
    required this.course,
    required this.groups,
  });

  final CourseBenchCourse course;
  final List<CourseBenchCourseGroup> groups;

  factory CourseBenchCourseDetail.fromJson(Map<String, dynamic> json) {
    final rawGroups = json['groups'];
    return CourseBenchCourseDetail(
      course: CourseBenchCourse.fromJson(json),
      groups: rawGroups is List
          ? rawGroups
              .whereType<Map<Object?, Object?>>()
              .map((m) => CourseBenchCourseGroup.fromJson(m.cast<String, dynamic>()))
              .toList()
          : const [],
    );
  }
}

@immutable
class CourseBenchTeacherDetail {
  const CourseBenchTeacherDetail({
    required this.teacher,
    required this.courses,
  });

  final CourseBenchTeacherBrief teacher;
  final List<CourseBenchCourse> courses;

  factory CourseBenchTeacherDetail.fromJson(Map<String, dynamic> json) {
    final rawCourses = json['courses'];
    return CourseBenchTeacherDetail(
      teacher: CourseBenchTeacherBrief.fromJson(json),
      courses: rawCourses is List
          ? rawCourses
              .whereType<Map<Object?, Object?>>()
              .map((m) => CourseBenchCourse.fromJson(m.cast<String, dynamic>()))
              .toList()
          : const [],
    );
  }
}

@immutable
class CourseBenchUserProfile {
  const CourseBenchUserProfile({
    required this.id,
    this.email = '',
    this.year = 0,
    this.grade = 0,
    this.nickname = '',
    this.realname = '',
    this.avatar = '',
    this.isAnonymous = false,
    this.isAdmin = false,
    this.isCommunityAdmin = false,
    this.invitationCode = '',
    this.reward = -1,
    this.hasCasdoorBound = false,
  });

  final int id;
  final String email;
  final int year;
  final int grade;
  final String nickname;
  final String realname;
  final String avatar;
  final bool isAnonymous;
  final bool isAdmin;
  final bool isCommunityAdmin;
  final String invitationCode;
  final int reward;
  final bool hasCasdoorBound;

  String get displayName {
    if (nickname.trim().isNotEmpty) return nickname.trim();
    if (realname.trim().isNotEmpty) return realname.trim();
    if (email.trim().isNotEmpty) return email.split('@').first;
    return '匿名同学';
  }

  String get gradeLabel => switch (grade) {
        1 => '本科生',
        2 => '硕士研究生',
        3 => '博士研究生',
        _ => '',
      };

  factory CourseBenchUserProfile.fromJson(Map<String, dynamic> json) {
    return CourseBenchUserProfile(
      id: _asInt(json['id']),
      email: _asString(json['email']),
      year: _asInt(json['year']),
      grade: _asInt(json['grade']),
      nickname: _asString(json['nickname']),
      realname: _asString(json['realname']),
      avatar: _asString(json['avatar']),
      isAnonymous: _asBool(json['is_anonymous']),
      isAdmin: _asBool(json['is_admin']),
      isCommunityAdmin: _asBool(json['is_community_admin']),
      invitationCode: _asString(json['invitation_code']),
      reward: _asInt(json['reward'], fallback: -1),
      hasCasdoorBound: _asBool(json['has_casdoor_bound']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'year': year,
        'grade': grade,
        'nickname': nickname,
        'realname': realname,
        'avatar': avatar,
        'is_anonymous': isAnonymous,
        'is_admin': isAdmin,
        'is_community_admin': isCommunityAdmin,
        'invitation_code': invitationCode,
        'reward': reward,
        'has_casdoor_bound': hasCasdoorBound,
      };
}

@immutable
class CourseBenchCommentCourseBrief {
  const CourseBenchCommentCourseBrief({
    required this.id,
    required this.name,
    required this.code,
    required this.institute,
  });

  final int id;
  final String name;
  final String code;
  final String institute;

  factory CourseBenchCommentCourseBrief.fromJson(Map<String, dynamic> json) {
    return CourseBenchCommentCourseBrief(
      id: _asInt(json['id']),
      name: _asString(json['name']),
      code: _asString(json['code']),
      institute: _asString(json['institute']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'code': code,
        'institute': institute,
      };
}

@immutable
class CourseBenchCommentGroupBrief {
  const CourseBenchCommentGroupBrief({
    required this.id,
    required this.code,
    required this.teachers,
  });

  final int id;
  final String code;
  final List<CourseBenchTeacherBrief> teachers;

  String get teacherDisplay {
    if (teachers.isEmpty) return '';
    return teachers.map((t) => t.name).where((n) => n.isNotEmpty).join(' / ');
  }

  factory CourseBenchCommentGroupBrief.fromJson(Map<String, dynamic> json) {
    final rawTeachers = json['teachers'];
    return CourseBenchCommentGroupBrief(
      id: _asInt(json['id']),
      code: _asString(json['code']),
      teachers: rawTeachers is List
          ? rawTeachers
              .whereType<Map<Object?, Object?>>()
              .map((m) => CourseBenchTeacherBrief.fromJson(m.cast<String, dynamic>()))
              .toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'teachers': teachers.map((t) => t.toJson()).toList(),
      };
}

@immutable
class CourseBenchComment {
  const CourseBenchComment({
    required this.id,
    required this.title,
    required this.content,
    required this.postTime,
    required this.updateTime,
    required this.semester,
    required this.isAnonymous,
    required this.like,
    required this.dislike,
    required this.likeStatus,
    required this.scores,
    this.studentScoreRanking,
    this.user,
    this.course,
    this.group,
    this.isFold = false,
    this.isCovered = false,
    this.coverTitle = '',
    this.coverContent = '',
    this.coverReason = '',
    this.reward = 0,
  });

  final int id;
  final String title;
  final String content;
  final int postTime;
  final int updateTime;
  final int semester;
  final bool isAnonymous;
  final int like;
  final int dislike;
  final int likeStatus;
  final List<double> scores;
  final int? studentScoreRanking;
  final CourseBenchUserProfile? user;
  final CourseBenchCommentCourseBrief? course;
  final CourseBenchCommentGroupBrief? group;
  final bool isFold;
  final bool isCovered;
  final String coverTitle;
  final String coverContent;
  final String coverReason;
  final int reward;

  double get averageScore => CourseBenchScore.averageOf(scores);
  String get semesterLabel => CourseBenchSemester.format(semester);

  bool isOwnedBy(int? viewerUserId) =>
      viewerUserId != null && viewerUserId > 0 && user?.id == viewerUserId;

  String get displayTitle => isCovered && coverTitle.isNotEmpty ? coverTitle : title;
  String get displayContent => isCovered && coverContent.isNotEmpty ? coverContent : content;

  CourseBenchComment copyWith({
    int? like,
    int? dislike,
    int? likeStatus,
    String? title,
    String? content,
    int? semester,
    bool? isAnonymous,
    List<double>? scores,
    int? updateTime,
  }) {
    return CourseBenchComment(
      id: id,
      title: title ?? this.title,
      content: content ?? this.content,
      postTime: postTime,
      updateTime: updateTime ?? this.updateTime,
      semester: semester ?? this.semester,
      isAnonymous: isAnonymous ?? this.isAnonymous,
      like: like ?? this.like,
      dislike: dislike ?? this.dislike,
      likeStatus: likeStatus ?? this.likeStatus,
      scores: scores ?? this.scores,
      studentScoreRanking: studentScoreRanking,
      user: user,
      course: course,
      group: group,
      isFold: isFold,
      isCovered: isCovered,
      coverTitle: coverTitle,
      coverContent: coverContent,
      coverReason: coverReason,
      reward: reward,
    );
  }

  factory CourseBenchComment.fromJson(Map<String, dynamic> json) {
    final rawUser = json['user'];
    final rawCourse = json['course'];
    final rawGroup = json['group'];
    return CourseBenchComment(
      id: _asInt(json['id']),
      title: _asString(json['title']),
      content: _asString(json['content']),
      postTime: _asInt(json['post_time']),
      updateTime: _asInt(json['update_time']),
      semester: _asInt(json['semester']),
      isAnonymous: _asBool(json['is_anonymous']),
      like: _asInt(json['like']),
      dislike: _asInt(json['dislike']),
      likeStatus: _asInt(json['like_status']),
      scores: _parseScoreList(json['score']),
      studentScoreRanking:
          json['student_score_ranking'] == null ? null : _asInt(json['student_score_ranking']),
      user: rawUser is Map
          ? CourseBenchUserProfile.fromJson(rawUser.cast<String, dynamic>())
          : null,
      course: rawCourse is Map
          ? CourseBenchCommentCourseBrief.fromJson(rawCourse.cast<String, dynamic>())
          : null,
      group: rawGroup is Map
          ? CourseBenchCommentGroupBrief.fromJson(rawGroup.cast<String, dynamic>())
          : null,
      isFold: _asBool(json['is_fold']),
      isCovered: _asBool(json['is_covered']),
      coverTitle: _asString(json['cover_title']),
      coverContent: _asString(json['cover_content']),
      coverReason: _asString(json['cover_reason']),
      reward: _asInt(json['reward']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'content': content,
        'post_time': postTime,
        'update_time': updateTime,
        'semester': semester,
        'is_anonymous': isAnonymous,
        'like': like,
        'dislike': dislike,
        'like_status': likeStatus,
        'score': scores,
        if (studentScoreRanking != null) 'student_score_ranking': studentScoreRanking,
        if (user != null) 'user': user!.toJson(),
        if (course != null) 'course': course!.toJson(),
        if (group != null) 'group': group!.toJson(),
        'is_fold': isFold,
        'is_covered': isCovered,
        'cover_title': coverTitle,
        'cover_content': coverContent,
        'cover_reason': coverReason,
        'reward': reward,
      };
}

@immutable
class CourseBenchRecentPage {
  const CourseBenchRecentPage({
    required this.pageCount,
    required this.hasMore,
    required this.comments,
  });

  final int pageCount;
  final bool hasMore;
  final List<CourseBenchComment> comments;

  factory CourseBenchRecentPage.fromJson(Map<String, dynamic> json) {
    final rawComments = json['comments'];
    return CourseBenchRecentPage(
      pageCount: _asInt(json['page_count'], fallback: 1),
      hasMore: _asBool(json['has_more']),
      comments: rawComments is List
          ? rawComments
              .whereType<Map<Object?, Object?>>()
              .map((m) => CourseBenchComment.fromJson(m.cast<String, dynamic>()))
              .toList()
          : const [],
    );
  }
}

@immutable
class CourseBenchReplyUserBrief {
  const CourseBenchReplyUserBrief({
    required this.id,
    required this.nickname,
    required this.avatar,
    required this.isAnonymous,
  });

  final int id;
  final String nickname;
  final String avatar;
  final bool isAnonymous;

  String get displayName => nickname.trim().isNotEmpty ? nickname.trim() : '匿名同学';

  factory CourseBenchReplyUserBrief.fromJson(Map<String, dynamic> json) {
    return CourseBenchReplyUserBrief(
      id: _asInt(json['id']),
      nickname: _asString(json['nickname']),
      avatar: _asString(json['avatar']),
      isAnonymous: _asBool(json['is_anonymous']),
    );
  }
}

@immutable
class CourseBenchReplyTo {
  const CourseBenchReplyTo({
    required this.replyId,
    this.user,
  });

  final int replyId;
  final CourseBenchReplyUserBrief? user;

  factory CourseBenchReplyTo.fromJson(Map<String, dynamic> json) {
    final rawUser = json['user'];
    return CourseBenchReplyTo(
      replyId: _asInt(json['reply_id']),
      user: rawUser is Map
          ? CourseBenchReplyUserBrief.fromJson(rawUser.cast<String, dynamic>())
          : null,
    );
  }
}

@immutable
class CourseBenchReply {
  const CourseBenchReply({
    required this.id,
    required this.commentId,
    this.parentReplyId,
    required this.content,
    required this.postTime,
    required this.updateTime,
    required this.like,
    required this.dislike,
    required this.likeStatus,
    required this.isAnonymous,
    this.hasSubReplies = false,
    this.user,
    this.replyTo,
    this.isFold = false,
  });

  final int id;
  final int commentId;
  final int? parentReplyId;
  final String content;
  final int postTime;
  final int updateTime;
  final int like;
  final int dislike;
  final int likeStatus;
  final bool isAnonymous;
  final bool hasSubReplies;
  final CourseBenchReplyUserBrief? user;
  final CourseBenchReplyTo? replyTo;
  final bool isFold;

  bool isOwnedBy(int? viewerUserId) =>
      viewerUserId != null && viewerUserId > 0 && user?.id == viewerUserId;

  CourseBenchReply copyWith({
    String? content,
    int? updateTime,
    int? like,
    int? dislike,
    int? likeStatus,
  }) {
    return CourseBenchReply(
      id: id,
      commentId: commentId,
      parentReplyId: parentReplyId,
      content: content ?? this.content,
      postTime: postTime,
      updateTime: updateTime ?? this.updateTime,
      like: like ?? this.like,
      dislike: dislike ?? this.dislike,
      likeStatus: likeStatus ?? this.likeStatus,
      isAnonymous: isAnonymous,
      hasSubReplies: hasSubReplies,
      user: user,
      replyTo: replyTo,
      isFold: isFold,
    );
  }

  factory CourseBenchReply.fromJson(Map<String, dynamic> json) {
    final rawUser = json['user'];
    final rawReplyTo = json['reply_to'];
    return CourseBenchReply(
      id: _asInt(json['id']),
      commentId: _asInt(json['comment_id']),
      parentReplyId: json['parent_reply_id'] == null ? null : _asInt(json['parent_reply_id']),
      content: _asString(json['content']),
      postTime: _asInt(json['post_time']),
      updateTime: _asInt(json['update_time']),
      like: _asInt(json['like']),
      dislike: _asInt(json['dislike']),
      likeStatus: _asInt(json['like_status']),
      isAnonymous: _asBool(json['is_anonymous']),
      hasSubReplies: _asBool(json['has_sub_replies']),
      user: rawUser is Map
          ? CourseBenchReplyUserBrief.fromJson(rawUser.cast<String, dynamic>())
          : null,
      replyTo: rawReplyTo is Map
          ? CourseBenchReplyTo.fromJson(rawReplyTo.cast<String, dynamic>())
          : null,
      isFold: _asBool(json['is_fold']),
    );
  }
}

@immutable
class CourseBenchRepliesResponse {
  const CourseBenchRepliesResponse({
    required this.totalCount,
    required this.filteredCount,
    required this.replies,
  });

  final int totalCount;
  final int filteredCount;
  final List<CourseBenchReply> replies;

  factory CourseBenchRepliesResponse.fromJson(Map<String, dynamic> json) {
    final rawReplies = json['replies'];
    return CourseBenchRepliesResponse(
      totalCount: _asInt(json['total_count']),
      filteredCount: _asInt(json['filtered_count']),
      replies: rawReplies is List
          ? rawReplies
              .whereType<Map<Object?, Object?>>()
              .map((m) => CourseBenchReply.fromJson(m.cast<String, dynamic>()))
              .toList()
          : const [],
    );
  }
}

@immutable
class CourseBenchReplyChainNode {
  const CourseBenchReplyChainNode({
    required this.reply,
    required this.children,
  });

  final CourseBenchReply reply;
  final List<CourseBenchReplyChainNode> children;

  factory CourseBenchReplyChainNode.fromJson(Map<String, dynamic> json) {
    final rawReply = json['reply'];
    final rawChildren = json['children'];
    return CourseBenchReplyChainNode(
      reply: rawReply is Map
          ? CourseBenchReply.fromJson(rawReply.cast<String, dynamic>())
          : throw const FormatException('Missing reply in chain node'),
      children: rawChildren is List
          ? rawChildren
              .whereType<Map<Object?, Object?>>()
              .map((m) => CourseBenchReplyChainNode.fromJson(m.cast<String, dynamic>()))
              .toList()
          : const [],
    );
  }
}

@immutable
class CourseBenchReplyChain {
  const CourseBenchReplyChain({
    required this.ancestors,
    required this.current,
    required this.descendants,
  });

  final List<CourseBenchReply> ancestors;
  final CourseBenchReply current;
  final List<CourseBenchReplyChainNode> descendants;

  factory CourseBenchReplyChain.fromJson(Map<String, dynamic> json) {
    final rawAncestors = json['ancestors'];
    final rawCurrent = json['current'];
    final rawDescendants = json['descendants'];
    return CourseBenchReplyChain(
      ancestors: rawAncestors is List
          ? rawAncestors
              .whereType<Map<Object?, Object?>>()
              .map((m) => CourseBenchReply.fromJson(m.cast<String, dynamic>()))
              .toList()
          : const [],
      current: rawCurrent is Map
          ? CourseBenchReply.fromJson(rawCurrent.cast<String, dynamic>())
          : throw const FormatException('Missing current reply in chain'),
      descendants: rawDescendants is List
          ? rawDescendants
              .whereType<Map<Object?, Object?>>()
              .map((m) => CourseBenchReplyChainNode.fromJson(m.cast<String, dynamic>()))
              .toList()
          : const [],
    );
  }
}

@immutable
class CourseBenchDraft {
  const CourseBenchDraft({
    required this.groupId,
    required this.title,
    required this.content,
    required this.semester,
    required this.isAnonymous,
    required this.scores,
    this.studentScoreRanking = 2,
    required this.updatedAt,
  });

  final int groupId;
  final String title;
  final String content;
  final int semester;
  final bool isAnonymous;
  final List<int> scores;
  final int studentScoreRanking;
  final DateTime updatedAt;

  bool get hasMeaningfulContent => title.trim().isNotEmpty || content.trim().isNotEmpty;

  factory CourseBenchDraft.fromJson(Map<String, dynamic> json) {
    final rawScores = json['scores'];
    final parsedScores = List<int>.filled(CourseBenchScore.dimensionCount, 3);
    if (rawScores is List) {
      for (var i = 0; i < CourseBenchScore.dimensionCount && i < rawScores.length; i++) {
        parsedScores[i] = _asInt(rawScores[i], fallback: 3).clamp(1, 5);
      }
    }
    return CourseBenchDraft(
      groupId: _asInt(json['group_id']),
      title: _asString(json['title']),
      content: _asString(json['content']),
      semester: _asInt(json['semester'], fallback: CourseBenchSemester.defaultSemester()),
      isAnonymous: _asBool(json['is_anonymous'], fallback: true),
      scores: List<int>.unmodifiable(parsedScores),
      studentScoreRanking: _asInt(json['student_score_ranking'], fallback: 2),
      updatedAt:
          DateTime.tryParse(_asString(json['updated_at'])) ?? DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  Map<String, dynamic> toJson() => {
        'group_id': groupId,
        'title': title,
        'content': content,
        'semester': semester,
        'is_anonymous': isAnonymous,
        'scores': scores,
        'student_score_ranking': studentScoreRanking,
        'updated_at': updatedAt.toUtc().toIso8601String(),
      };
}

class CourseBenchException implements Exception {
  const CourseBenchException({
    required this.message,
    this.code = '',
    this.statusCode,
  });

  final String code;
  final int? statusCode;
  final String message;

  @override
  String toString() => message;
}

class CourseBenchUnauthenticatedException extends CourseBenchException {
  const CourseBenchUnauthenticatedException([
    String message = '请先登录 TechPie 账号',
  ]) : super(code: '17', statusCode: 400, message: message);
}

class CourseBenchAccountNotLinkedException extends CourseBenchException {
  const CourseBenchAccountNotLinkedException([
    String message = '请先创建或绑定 CourseBench 账号',
  ]) : super(code: '35', statusCode: 403, message: message);
}

class CourseBenchBearerUnauthorizedException extends CourseBenchException {
  const CourseBenchBearerUnauthorizedException([
    String message = '登录凭据已失效，请重新登录 GeekPie 账号',
  ]) : super(code: '36', statusCode: 401, message: message);
}

class CourseBenchIdpUnavailableException extends CourseBenchException {
  const CourseBenchIdpUnavailableException([
    String message = 'GeekPie 统一身份认证暂不可用，请稍后重试',
  ]) : super(code: '37', statusCode: 503, message: message);
}
