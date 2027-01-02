import 'dart:convert';

import '../models/assignment.dart';
import 'http_client.dart';

const _gradescopeHost = 'www.gradescope.com';
const _gradescopeLinkHosts = {_gradescopeHost, 'gradescope.com'};
const _maxConcurrentCourses = 4;
final _assignmentPath = RegExp(r'^/courses/(\d+)/assignments/(\d+)(?:/|$)');
final _scorePattern = RegExp(r'^(-?\d+(?:\.\d+)?)(?:\s*/\s*(\d+(?:\.\d+)?))?$');
final _possiblePattern = RegExp(r'^\d+(?:\.\d+)?$');
final _wholePointSuffix = RegExp(r'\.0+$');

typedef GradescopeAssignmentRef = ({String courseId, String assignmentId});

GradescopeAssignmentRef? parseGradescopeAssignmentRef(String? url) {
  final uri = url == null ? null : Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'https' ||
      !_gradescopeLinkHosts.contains(uri.host) ||
      uri.port != 443) {
    return null;
  }
  final match = _assignmentPath.firstMatch(uri.path);
  if (match == null) return null;
  return (courseId: match.group(1)!, assignmentId: match.group(2)!);
}

bool canFetchGradescopeScore(Assignment assignment) =>
    parseGradescopeAssignmentRef(assignment.url) != null;

Future<List<Map<String, dynamic>>> _readGradescopeRows(
  LoggingHttpClient client,
  String token,
  String path,
  String tag, {
  Map<String, String>? query,
}) async {
  final response = await client.readOnlyGet(
    Uri.https(_gradescopeHost, path, query),
    headers: {'Accept': 'application/json', 'access-token': token},
    tag: tag,
  );
  if (response.statusCode != 200) throw const FormatException('Gradescope request failed');
  final rows = jsonDecode(utf8.decode(response.bodyBytes));
  if (rows is! List || rows.any((row) => row is! Map<String, dynamic>)) {
    throw const FormatException('Invalid Gradescope list');
  }
  return rows.cast<Map<String, dynamic>>();
}

String _numericId(Object? value) {
  final id = value.toString();
  if (!RegExp(r'^\d+$').hasMatch(id)) throw const FormatException('Invalid Gradescope ID');
  return id;
}

String? _text(Object? value) => value is String && value.trim().isNotEmpty ? value.trim() : null;

/// Verify an empty proxy response against the same mobile API used for grades.
/// A failed course must not erase its cached deadlines or hide other courses.
Future<({List<Assignment> items, bool partial})> fetchGradescopeDeadlines(
  LoggingHttpClient client,
  String token, {
  required DateTime now,
  required Iterable<Assignment> cached,
  required bool Function() isCurrent,
}) async {
  const tag = 'deadlines:gradescopeDirect';
  const path = '/api/mobile/v1/courses';
  // Fall courses remain in the same academic year through July in Shanghai.
  final campusNow = now.toUtc().add(const Duration(hours: 8));
  final startYear = campusNow.month < 8 ? campusNow.year - 1 : campusNow.year;
  final courses = await _readGradescopeRows(
    client,
    token,
    '$path/',
    tag,
    query: {'min_year': startYear.toString()},
  );
  final names = {
    for (final course in courses)
      _numericId(course['id']): _text(course['name']) ?? _text(course['shortname']) ?? 'Gradescope',
  };
  final previous = {
    for (final item in cached)
      if (parseGradescopeAssignmentRef(item.url) case final ref?) ref: item,
  };
  final ids = names.keys.toList();
  final byCourse = <String, List<Assignment>>{};
  var next = 0;
  Future<void> worker() async {
    while (next < ids.length && isCurrent()) {
      final courseId = ids[next++];
      try {
        final rows = await _readGradescopeRows(client, token, '$path/$courseId/assignments', tag);
        final items = <String, Assignment>{};
        for (final row in rows) {
          if (_numericId(row['course_id']) != courseId) throw const FormatException();
          final id = _numericId(row['id']);
          final title = _text(row['title']);
          if (title == null || !row.containsKey('due_date')) throw const FormatException();
          if (row['due_date'] == null) continue; // No scheduled deadline.
          final due = DateTime.parse(row['due_date'].toString()).toLocal();
          final late = row['final_due_date'] ?? row['hard_due_date'];
          final finalDue = late is String ? DateTime.tryParse(late)?.toLocal() : null;
          final submission = row['submission'];
          final submitted = submission is Map && submission['assignment_id']?.toString() == id;
          final score = _publishedScore(row);
          final old = previous[(courseId: courseId, assignmentId: id)];
          items[id] = Assignment(
            id: old?.id ?? id,
            platform: old?.platform ?? 'Gradescope',
            title: title,
            course: names[courseId]!,
            due: due,
            lateDue: finalDue != null && finalDue.isAfter(due) ? finalDue : null,
            status: score != null ? 'Graded' : (submitted ? 'Submitted' : null),
            score: score,
            url: Uri.https(_gradescopeHost, '/courses/$courseId/assignments/$id').toString(),
          );
        }
        byCourse[courseId] = items.values.toList();
      } on Exception {
        // Missing entry denotes a failed read, distinct from a verified empty course.
      }
    }
  }

  await Future.wait([
    for (var i = 0; i < ids.length && i < _maxConcurrentCourses; i++) worker(),
  ]);
  if (!isCurrent() || (ids.isNotEmpty && byCourse.isEmpty)) {
    throw const FormatException('No Gradescope course could be verified');
  }
  return (
    items: [
      for (final id in ids) ...?byCourse[id],
      if (byCourse.length < ids.length)
        for (final item in cached)
          if (!byCourse.containsKey(parseGradescopeAssignmentRef(item.url)?.courseId)) item,
    ],
    partial: byCourse.length < ids.length,
  );
}

/// A null value means the course was read successfully without a published
/// score for this assignment. Failed courses leave their assignments out.
Future<Map<String, String?>> fetchGradescopeScores(
  LoggingHttpClient client,
  String token,
  Iterable<Assignment> assignments,
) async {
  final byCourse = <String, Map<String, String>>{};
  for (final assignment in assignments) {
    final ref = parseGradescopeAssignmentRef(assignment.url);
    if (ref == null) continue;
    (byCourse[ref.courseId] ??= {})[ref.assignmentId] = assignment.id;
  }
  if (byCourse.isEmpty) return const {};

  final courses = byCourse.entries.toList(growable: false);
  final workerCount =
      courses.length < _maxConcurrentCourses ? courses.length : _maxConcurrentCourses;
  final results = <String, String?>{};
  var next = 0;
  await Future.wait([
    for (var worker = 0; worker < workerCount; worker++)
      () async {
        while (next < courses.length) {
          final entry = courses[next++];
          results.addAll(await _fetchCourseScores(client, token, entry.key, entry.value));
        }
      }(),
  ]);
  return results;
}

Future<Map<String, String?>> _fetchCourseScores(
  LoggingHttpClient client,
  String token,
  String courseId,
  Map<String, String> assignmentIds,
) async {
  try {
    final rows = await _readGradescopeRows(
      client, token, '/api/mobile/v1/courses/$courseId/assignments', 'deadlines:gradescopeScores',
    );
    return {
      for (final id in assignmentIds.values) id: null,
      for (final row in rows)
        if (row['course_id'].toString() == courseId)
          if (assignmentIds[row['id']?.toString()] case final id?) id: _publishedScore(row),
    };
  } on Exception {
    return const {};
  }
}

String? _publishedScore(Map<String, dynamic> row) {
  final submission = row['submission'];
  if (row['published'] != true ||
      submission is! Map<String, dynamic> ||
      submission['graded'] != true ||
      submission['assignment_id'] != row['id']) {
    return null;
  }
  final score = submission['score'];
  final rawScore = switch (score) {
    num() => score.toString(),
    String() => score.trim(),
    _ => null,
  };
  final match = rawScore == null ? null : _scorePattern.firstMatch(rawScore);
  if (match == null) return null;
  final earned = match.group(1)!.replaceFirst(_wholePointSuffix, '');
  final total = row['total_points'];
  final fallbackTotal = switch (total) {
    num() => total.toString(),
    String() when _possiblePattern.hasMatch(total.trim()) => total.trim(),
    _ => null,
  };
  final possible = match.group(2) ?? fallbackTotal;
  return possible == null ? earned : '$earned / ${possible.replaceFirst(_wholePointSuffix, '')}';
}
