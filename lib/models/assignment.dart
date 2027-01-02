enum DeadlineReminderChange {
  complete,
  reopen,
  remove,
  edit;

  static Map<String, DeadlineReminderChange> decode(dynamic value) => {
        if (value is Map)
          for (final entry in value.entries)
            for (final change in values)
              if (entry.key is String && entry.value == change.name)
                entry.key as String: change,
      };
}

enum DeadlineKind {
  assignment('assignment', '作业'),
  exam('exam', '考试'),
  custom('custom', '自定义');

  final String id;
  final String label;

  const DeadlineKind(this.id, this.label);

  static DeadlineKind fromJson(dynamic value) {
    final id = value?.toString().toLowerCase();
    return DeadlineKind.values.firstWhere(
      (kind) => kind.id == id,
      orElse: () => DeadlineKind.assignment,
    );
  }
}

typedef BlackboardContentReference = ({String courseId, String contentId});

class Assignment {
  final String id;
  final String platform;
  final DeadlineKind kind;
  final String title;
  final String course;
  final String notes;
  final DateTime due;
  final DateTime? lateDue;
  final String? status;
  final String? score;

  /// Transient Blackboard gradebook failure. The cache only stores the grade.
  final bool scoreLookupFailed;
  final String? url;
  final BlackboardContentReference? blackboardContent;
  final String? hydroDomain;

  const Assignment({
    required this.id,
    required this.platform,
    this.kind = DeadlineKind.assignment,
    required this.title,
    required this.course,
    this.notes = '',
    required this.due,
    this.lateDue,
    this.status,
    this.score,
    this.scoreLookupFailed = false,
    this.url,
    this.blackboardContent,
    this.hydroDomain,
  });

  bool get graded => status == 'Graded';
  bool get submitted => status == 'Submitted' || graded;

  Assignment withGrade(String score) => Assignment(
        id: id,
        platform: platform,
        kind: kind,
        title: title,
        course: course,
        notes: notes,
        due: due,
        lateDue: lateDue,
        status: 'Graded',
        score: score,
        url: url,
        blackboardContent: blackboardContent,
        hydroDomain: hydroDomain,
      );

  /// Whether this item can enter the overdue state once past due.
  bool get canBeOverdue => true;

  /// Whether this item has expired and should disappear from active deadline
  /// views rather than being shown as overdue.
  bool isExpiredAt(DateTime now) => false;

  /// Only Gradescope exposes a late-submission deadline. Other platforms use
  /// their primary [due] time as the final deadline.
  bool get supportsLateDue => platform.toLowerCase() == 'gradescope';

  DateTime? get effectiveLateDue {
    final late = lateDue;
    return supportsLateDue && late != null && !late.isBefore(due) ? late : null;
  }

  DateTime get effectiveDue => effectiveLateDue ?? due;

  factory Assignment.fromJson(Map<String, dynamic> json) {
    DateTime parseDate(dynamic v) {
      if (v is num) {
        return DateTime.fromMillisecondsSinceEpoch(v.toInt() * 1000);
      }
      if (v is String) {
        final asNum = num.tryParse(v);
        if (asNum != null) {
          return DateTime.fromMillisecondsSinceEpoch(asNum.toInt() * 1000);
        }
        final parsed = DateTime.tryParse(v);
        if (parsed != null) return parsed.toLocal();
      }
      return DateTime.now();
    }

    final kind = DeadlineKind.fromJson(json['kind']);
    final due = json['due'] != null ? parseDate(json['due']) : DateTime.now();
    final lateDue = json['lateDue'] != null ? parseDate(json['lateDue']) : null;
    if (kind == DeadlineKind.exam) {
      final rawExam = json['exam'];
      final exam = rawExam is Map ? rawExam.cast<String, dynamic>() : const <String, dynamic>{};
      final id = json['id'] as String? ?? '';
      final wallStart = DateTime.tryParse(exam['wallStart']?.toString() ?? '');
      final wallEnd = DateTime.tryParse(exam['wallEnd']?.toString() ?? '');
      return ExamAssignment(
        id: id,
        title: json['title'] as String? ?? '',
        course: json['course'] as String? ?? '',
        notes: json['notes'] is String ? json['notes'] as String : '',
        due: due,
        lateDue: lateDue,
        status: json['status'] as String?,
        url: json['url'] as String?,
        semesterId: exam['semesterId'] as String? ?? _semesterIdFromExamId(id),
        location: exam['location'] as String? ?? '',
        batchName: exam['batchName'] as String? ?? '',
        shanghaiWallTimes: wallStart != null && wallEnd != null
            ? (start: wallStart, end: wallEnd)
            : null,
      );
    }

    final status = json['status'] as String?;
    final score = json['score'];
    return Assignment(
      id: json['id'] as String? ?? '',
      platform: json['platform'] as String? ?? 'unknown',
      kind: kind,
      title: json['title'] as String? ?? '',
      course: json['course'] as String? ?? '',
      notes: json['notes'] is String ? json['notes'] as String : '',
      due: due,
      lateDue: lateDue,
      status: status,
      score: status == 'Graded' && score is String && score.trim().isNotEmpty
          ? score.trim()
          : null,
      url: json['url'] as String?,
      hydroDomain: json['hydroDomain'] is String ? json['hydroDomain'] as String : null,
      blackboardContent: switch (json['blackboardContent']) {
        {'courseId': final String course, 'contentId': final String content}
            when course.isNotEmpty && content.isNotEmpty =>
          (courseId: course, contentId: content),
        _ => null,
      },
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'platform': platform,
        'kind': kind.id,
        'title': title,
        'course': course,
        if (notes.isNotEmpty) 'notes': notes,
        'due': due.millisecondsSinceEpoch ~/ 1000,
        if (lateDue != null) 'lateDue': lateDue!.millisecondsSinceEpoch ~/ 1000,
        'status': status,
        if (graded && score != null) 'score': score,
        'url': url,
        if (hydroDomain != null) 'hydroDomain': hydroDomain,
        if (blackboardContent case final reference?)
          'blackboardContent': {
            'courseId': reference.courseId,
            'contentId': reference.contentId,
          },
      };
}

class CustomDeadline extends Assignment {
  final String location;
  final bool completed;
  final int? reminderCompletedAt;

  const CustomDeadline({
    required super.id,
    required super.title,
    required super.course,
    required super.due,
    this.location = '',
    super.notes,
    this.completed = false,
    this.reminderCompletedAt,
  }) : super(platform: 'custom', kind: DeadlineKind.custom);

  @override
  bool get submitted => completed;

  CustomDeadline withCompletion(
    bool completed, {
    required int? reminderCompletedAt,
  }) => CustomDeadline(
        id: id,
        title: title,
        course: course,
        due: due,
        location: location,
        notes: notes,
        completed: completed,
        reminderCompletedAt: reminderCompletedAt,
      );

  factory CustomDeadline.fromJson(Map<String, dynamic> json) => CustomDeadline(
        id: json['id'] as String,
        title: json['title'] as String,
        course: json['course'] as String? ?? '',
        due: DateTime.fromMillisecondsSinceEpoch((json['due'] as int) * 1000),
        location: json['location'] as String? ?? '',
        notes: json['notes'] as String? ?? '',
        completed: json['completed'] as bool? ?? false,
        reminderCompletedAt: json['reminderCompletedAt'] as int?,
      );

  @override
  Map<String, dynamic> toJson() => {
        ...super.toJson(),
        if (location.isNotEmpty) 'location': location,
        'completed': completed,
        if (reminderCompletedAt != null)
          'reminderCompletedAt': reminderCompletedAt,
      };
}

class ExamAssignment extends Assignment {
  final String semesterId;
  final String location;
  final String batchName;

  /// Shanghai wall-clock fields from the school, stored in UTC to preserve the fields.
  final ({DateTime start, DateTime end})? shanghaiWallTimes;

  const ExamAssignment({
    required super.id,
    super.notes,
    required super.title,
    required super.course,
    required super.due,
    super.lateDue,
    super.status,
    super.url,
    required this.semesterId,
    required this.location,
    required this.batchName,
    this.shanghaiWallTimes,
  }) : super(platform: 'exam', kind: DeadlineKind.exam);

  /// The exam's end time, falling back to [due] when no end time is available.
  DateTime get endTime =>
      lateDue != null && lateDue!.isAfter(due) ? lateDue! : due;

  @override
  bool get canBeOverdue => false;

  @override
  bool isExpiredAt(DateTime now) => !endTime.isAfter(now);

  /// True while the exam is underway ([due] <= [now] < [endTime]).
  bool isInProgressAt(DateTime now) =>
      !now.isBefore(due) && endTime.isAfter(now);

  @override
  Map<String, dynamic> toJson() => {
        ...super.toJson(),
        'exam': {
          'semesterId': semesterId,
          'location': location,
          'batchName': batchName,
          if (shanghaiWallTimes case (:final start, :final end)) ...{
            'wallStart': start.toIso8601String(),
            'wallEnd': end.toIso8601String(),
          },
        },
      };
}

String _semesterIdFromExamId(String id) {
  final separator = id.indexOf(':');
  return separator < 0 ? '' : id.substring(0, separator);
}
