import 'dart:convert';

import '../models/assignment.dart';
import 'http_client.dart';

const _gradescopeHost = 'www.gradescope.com';
const _gradescopeLinkHosts = {_gradescopeHost, 'gradescope.com'};
final _assignmentPath = RegExp(r'^/courses/(\d+)/assignments/(\d+)(?:/|$)');
final _scorePattern = RegExp(r'^(-?\d+(?:\.\d+)?)(?:\s*/\s*(\d+(?:\.\d+)?))?$');
final _wholePointSuffix = RegExp(r'\.0+$');

/// A null value means the course was read successfully without a published
/// score for this assignment. Failed courses leave their assignments out.
Future<Map<String, String?>> fetchGradescopeScores(
  LoggingHttpClient client,
  String token,
  Iterable<Assignment> assignments,
) async {
  final byCourse = <String, Map<String, String>>{};
  for (final assignment in assignments) {
    final url = assignment.url;
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        !_gradescopeLinkHosts.contains(uri.host) ||
        uri.port != 443) {
      continue;
    }
    final match = _assignmentPath.firstMatch(uri.path);
    if (match == null) continue;
    final courseId = match.group(1)!;
    final assignmentId = match.group(2)!;
    (byCourse[courseId] ??= {})[assignmentId] = assignment.id;
  }

  final courseScores = await Future.wait([
    for (final entry in byCourse.entries) _fetchCourseScores(client, token, entry.key, entry.value),
  ]);
  return {for (final scores in courseScores) ...scores};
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
  final match = score is String ? _scorePattern.firstMatch(score.trim()) : null;
  if (match == null) return null;
  final earned = match.group(1)!.replaceFirst(_wholePointSuffix, '');
  final total = row['total_points'];
  final possible = match.group(2) ?? (total is num ? total.toString() : null);
  return possible == null ? earned : '$earned / ${possible.replaceFirst(_wholePointSuffix, '')}';
}
