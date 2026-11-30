import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:techpie/models/assignment.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/gradescope_scores.dart';
import 'package:techpie/services/http_client.dart';

void main() {
  test('matches published scores by assignment ID in one read-only request per course', () async {
    final requested = <String>[];
    final client = LoggingHttpClient(
      DebugLogger(),
      inner: MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.origin, 'https://www.gradescope.com');
        expect(request.followRedirects, isFalse);
        expect(request.headers['access-token'], 'fake-token');
        requested.add(request.url.path);
        return http.Response(
          jsonEncode([
            _row(1, '0.0', possible: 20.0),
            _row(2, ' 8.25/10.50 ', possible: 12),
            _row(3, '4.75', possible: 5.5),
            _row(4, '7', published: false),
            _row(5, '3', graded: false),
            _row(6, null),
            _row(7, '7', course: 99),
            _row(8, '8', submissionAssignmentId: 99),
          ]),
          200,
        );
      }),
    );
    addTearDown(client.close);

    final scores = await fetchGradescopeScores(client, 'fake-token', [
      for (var id = 1; id <= 9; id++) _assignment('local-$id', '/courses/10/assignments/$id'),
      _assignment('other-origin', '/courses/99/assignments/9', origin: 'https://example.com'),
    ]);

    expect(requested, ['/api/mobile/v1/courses/10/assignments']);
    expect(scores, {
      'local-1': '0 / 20',
      'local-2': '8.25 / 10.50',
      'local-3': '4.75 / 5.5',
      for (var id = 4; id <= 9; id++) 'local-$id': null,
    });
  });

  test('keeps available grades when another course request fails', () async {
    final client = LoggingHttpClient(
      DebugLogger(),
      inner: MockClient((request) async {
        if (request.url.pathSegments[4] == '99') {
          throw const HandshakeException('network error');
        }
        return http.Response(jsonEncode([_row(42, '10')]), 200);
      }),
    );
    addTearDown(client.close);

    final scores = await fetchGradescopeScores(client, 'fake-token', [
      _assignment('failed', '/courses/99/assignments/42'),
      _assignment(
        'valid',
        '/courses/10/assignments/42/submissions/2',
        origin: 'https://gradescope.com',
      ),
    ]);

    expect(scores, {'valid': '10 / 10'});
  });
}

Assignment _assignment(
  String id,
  String path, {
  String origin = 'https://www.gradescope.com',
}) =>
    Assignment(
      id: id,
      platform: 'gradescope',
      title: 'Assignment',
      course: 'Course',
      due: DateTime.utc(2026, 11, 28),
      url: '$origin$path',
    );

Map<String, Object?> _row(
  int assignmentId,
  String? score, {
  int course = 10,
  int? submissionAssignmentId,
  bool graded = true,
  bool published = true,
  num possible = 10,
}) =>
    {
      'id': assignmentId,
      'course_id': course,
      'published': published,
      'total_points': possible,
      'submission': {
        'assignment_id': submissionAssignmentId ?? assignmentId,
        'graded': graded,
        'submitted': true,
        'score': score,
      },
    };
