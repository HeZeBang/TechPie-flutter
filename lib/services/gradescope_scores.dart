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
    final response = await client.readOnlyGet(
      Uri.https(_gradescopeHost, '/api/mobile/v1/courses/$courseId/assignments'),
      headers: {'Accept': 'application/json', 'access-token': token},
      tag: 'deadlines:gradescopeScores',
    );
    if (response.statusCode != 200) return const {};
    final rows = jsonDecode(response.body);
    if (rows is! List || rows.any((row) => row is! Map<String, dynamic>)) return const {};
    return {
      for (final id in assignmentIds.values) id: null,
      for (final row in rows.cast<Map<String, dynamic>>())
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
