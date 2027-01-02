import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:techpie/models/assignment.dart';
import 'package:techpie/models/exam_course.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/graduate_schedule_client.dart';
import 'package:techpie/services/http_client.dart';

const _entry = 'https://graduate.shanghaitech.edu.cn/gsapp/sys/wdksapp/*default/index.do';
const _semester = 'graduate:20261';
const _sid = '20260001';
const _row = {
  'XH': _sid,
  'XM': '模拟姓名',
  'XNXQDM': '20261',
  'SFFBKSAP': 1,
  'KSAPWID': 'sitting-a',
  'KCMC': '模拟课程',
  'KSSJMS': '2026-11-16 09:00-10:40',
  'JASMC': '模拟考场',
  'BY15': '允许携带计算器',
};

http.Response _json(Object body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

http.Response _page(List<Object> rows, {int? total}) => _json({
      'code': '0',
      'datas': {
        'wdksxxcx': {'rows': rows, 'totalSize': total ?? rows.length},
      },
    });

GraduateScheduleClient _client(
  Future<http.Response> Function(http.Request) send, {
  DebugLogger? logger,
}) =>
    GraduateScheduleClient(
      LoggingHttpClient(logger ?? DebugLogger(), inner: MockClient(send)),
      'mock-credential',
    );

void main() {
  test('graduate CAS and paged EMAP reads are student-only and redact diagnostic logs', () async {
    final logger = DebugLogger()..enabled = true;
    final pages = <String>[];
    final client = _client(
      (r) async {
        expect(r.followRedirects, isFalse);
        if (r.url.host == GraduateScheduleClient.idsHost) {
          expect(r.headers['cookie'], contains('CASTGC=mock-credential'));
          return http.Response('', 302, headers: {'location': '$_entry?ticket=mock-ticket'});
        }
        expect(r.url.host, 'graduate.shanghaitech.edu.cn');
        expect(r.headers['cookie'] ?? '', isNot(contains('CASTGC')));
        if (r.url.toString() == _entry) {
          return http.Response(
            '',
            302,
            headers: {
              'location': 'https://ids.shanghaitech.edu.cn/authserver/login?service=test',
            },
          );
        }
        if (r.url.queryParameters.containsKey('ticket')) {
          return http.Response(
            'entry',
            200,
            headers: {'set-cookie': 'GS=mock-session; Path=/gsapp'},
          );
        }
        expect(r.headers['cookie'], contains('GS=mock-session'));
        expect(r.headers['X-Requested-With'], 'XMLHttpRequest');
        if (r.url.path.contains('getAppConfig/')) return _json({});
        expect(r.method, 'POST');
        expect(r.url.hasQuery, isFalse);
        if (r.url.path.endsWith('getWdksxx.do')) {
          expect(r.bodyFields, {'xnxqdm': '20261'});
          return _json({'success': true, 'countKs': 2});
        }
        expect(r.url.path, '/gsapp/sys/wdksapp/modules/ksxxck/wdksxxcx.do');
        final filters =
            (jsonDecode(r.bodyFields['querySetting']!) as List).cast<Map<String, dynamic>>();
        expect(
          {for (final f in filters) f['name']: f['value']},
          {'XNXQDM': '20261', 'XH': _sid, 'SFFBKSAP': '1', 'KSAPWID': null},
        );
        expect(filters.last['builder'], 'notEqual');
        expect(filters.every((f) => f['linkOpt'] == 'AND'), isTrue);
        pages.add(r.bodyFields['pageNumber']!);
        return _page(
          [
            if (pages.length == 1)
              _row
            else
              {..._row, 'KSAPWID': 'sitting-b', 'JASMC': '', 'KSDDMS': '备用教室'},
          ],
          total: 2,
        );
      },
      logger: logger,
    );
    final result = await client.exams(_semester, _sid);
    expect(pages, ['1', '2']);
    expect(result.last.location, '备用教室');
    final saved = result.first.toJson();
    expect(jsonEncode(saved), isNot(contains(_sid)));
    expect(jsonEncode(saved), isNot(contains('模拟姓名')));
    final exam = Assignment.fromJson(saved) as ExamAssignment;
    expect(exam.id, 'graduate:20261:sitting-a');
    expect(exam.notes, '允许携带计算器');
    expect(exam.title, '模拟课程');
    expect(exam.due, DateTime(2026, 11, 16, 9));
    expect(exam.lateDue, DateTime(2026, 11, 16, 10, 40));
    expect(
      exam.shanghaiWallTimes,
      (start: DateTime.utc(2026, 11, 16, 9), end: DateTime.utc(2026, 11, 16, 10, 40)),
    );
    final courses =
        withExamCourses([], examsForSemester([exam], _semester), 1, DateTime(2026, 11, 16));
    expect(courses.single.location, '模拟考场');
    final logs =
        logger.entries.map((e) => '${e.url} ${e.requestBody} ${e.responseBody} ${e.error}').join();
    for (final value in [
      'mock-ticket',
      'mock-session',
      'mock-credential',
      _sid,
      '模拟',
      'sitting-a',
      '计算器',
    ]) {
      expect(logs, isNot(contains(value)));
    }
  });

  test('zero student exams ignores invigilation and assessment counts', () async {
    final client = _client((r) async {
      if (r.method == 'GET') return _json({});
      expect(r.url.path, endsWith('/getWdksxx.do'));
      return _json({'success': true, 'countKs': 0, 'countKcks': 2, 'countJk': 3});
    });
    expect(await client.exams(_semester, _sid), isEmpty);
  });

  test('never sends student forms on redirects or to an unexpected destination', () async {
    for (final redirectEntry in [true, false]) {
      var posts = 0;
      final client = _client((r) async {
        expect(r.url.host, 'graduate.shanghaitech.edu.cn');
        if (r.method == 'POST') posts++;
        if (!redirectEntry && r.method == 'GET') return _json({});
        return http.Response('', 307, headers: {'location': 'https://example.org/'});
      });
      await expectLater(client.exams(_semester, _sid), throwsFormatException);
      expect(posts, redirectEntry ? 0 : 1);
    }
    final noReads = _client((r) async => fail('unexpected request'));
    await expectLater(noReads.exams(_semester, ''), throwsFormatException);
    await expectLater(noReads.exams('263', _sid), throwsFormatException);
  });

  test('invalid or unrelated pages fail instead of replacing cached exams', () async {
    for (final page in [
      http.Response('<html>login</html>', 200),
      _json({'code': 1}),
      _page([], total: 1),
      _page(['malformed']),
      for (final bad in [
        {'XH': 'other'},
        {'XNXQDM': '20262'},
        {'SFFBKSAP': 0},
        {'KSSJMS': '2026-11-31 09:00-10:00'},
        {'KSSJMS': '2026-11-16 10:00-09:00'},
      ])
        _page([{..._row, ...bad}]),
    ]) {
      final client = _client((r) async {
        if (r.method == 'GET') return _json({});
        if (r.url.path.endsWith('/getWdksxx.do')) return _json({'success': true, 'countKs': 1});
        return page;
      });
      await expectLater(client.exams(_semester, _sid), throwsFormatException);
    }
  });
}
