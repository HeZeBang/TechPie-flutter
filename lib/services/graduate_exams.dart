part of 'graduate_schedule_client.dart';

const _examHost = 'graduate.shanghaitech.edu.cn';
const _examBase = '/gsapp/sys/wdksapp/';
final _examEntry = Uri.https(_examHost, '$_examBase*default/index.do');
final _examConfig = Uri.https(
  _examHost,
  '/gsapp/sys/funauthapp/api/getAppConfig/wdksapp-5051542166524964.do',
);
final _examCount = Uri.https(_examHost, '${_examBase}modules/ksxxck/getWdksxx.do');
final _examList = Uri.https(_examHost, '${_examBase}modules/ksxxck/wdksxxcx.do');

/// The graduate portal has its own CAS service and EMAP application. Only
/// "我的考试" contains student sittings, not the assessment or invigilation tabs.
extension GraduateExams on GraduateScheduleClient {
  Future<List<ExamAssignment>> exams(String semesterId, String studentId) async {
    if (!semesterId.startsWith(graduateSemesterPrefix) || studentId.trim().isEmpty) {
      throw const FormatException('缺少研究生学期或学号');
    }
    final term = semesterId.substring(graduateSemesterPrefix.length);
    if (!RegExp(r'^\d{5}$').hasMatch(term)) throw const FormatException('研究生学期无效');
    for (final target in [_examEntry, _examConfig]) {
      final (uri, response) = await _request(target);
      if (uri.host != _examHost || uri.path != target.path || response.statusCode != 200) {
        throw const FormatException('研究生考试系统认证失败');
      }
    }
    Future<Map<String, dynamic>> query(Uri target, Map<String, String> form) async {
      final (uri, response) = await _request(target, examForm: form);
      return _decodeJson(uri, response, '研究生考试');
    }

    final counts = await query(_examCount, {'xnxqdm': term});
    final count = int.tryParse('${counts['countKs']}');
    if (counts['success'] != true || count == null || count < 0) {
      throw const FormatException('无法读取研究生考试数量');
    }
    if (count == 0) return const [];

    // Mirror ksxxck's default filters, including the publication flag.
    Map<String, Object?> filter(String name, String? value) => {
          'name': name,
          'builder': value == null ? 'notEqual' : 'equal',
          'linkOpt': 'AND',
          'value': value,
        };
    final settings = jsonEncode([
      filter('XNXQDM', term),
      filter('SFFBKSAP', '1'),
      filter('XH', studentId),
      filter('KSAPWID', null),
    ]);
    final items = <String, ExamAssignment>{};
    var received = 0;
    for (var page = 1; page <= 100; page++) {
      final body = await query(_examList, {
        'querySetting': settings,
        'pageNumber': '$page',
        'pageSize': '20',
      });
      final datas = body['datas'];
      final table = datas is Map ? datas['wdksxxcx'] : null;
      final rows = table is Map ? table['rows'] : null;
      final total = table is Map ? int.tryParse('${table['totalSize']}') : null;
      if ('${body['code']}' != '0' ||
          rows is! List ||
          rows.isEmpty ||
          total == null ||
          total < received + rows.length) {
        throw const FormatException('研究生考试列表不完整');
      }
      for (final row in rows) {
        if (row is! Map<String, dynamic> ||
            '${row['XH']}' != studentId ||
            '${row['XNXQDM']}' != term ||
            '${row['SFFBKSAP']}' != '1') {
          throw const FormatException('研究生考试记录与查询条件不符');
        }
        final exam = _parseGraduateExam(row, semesterId);
        if (exam != null) items[exam.id] = exam;
      }
      received += rows.length;
      if (received == total) return items.values.toList();
    }
    throw const FormatException('研究生考试分页异常');
  }
}

final _examTime = RegExp(
  r'^(\d{4})-(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})\s*[-~—至]\s*(\d{1,2}):(\d{2})$',
);

ExamAssignment? _parseGraduateExam(Map<String, dynamic> row, String semesterId) {
  String field(String name) => row[name]?.toString().trim() ?? '';
  final name = field('KCMC');
  final sitting = field('KSAPWID');
  final date = field('KSSJMS');
  if (sitting.isEmpty || name.isEmpty || !row.containsKey('KSSJMS')) {
    throw const FormatException('研究生考试字段缺失');
  }
  // As with EAMS, an undated sitting cannot be shown as a deadline.
  if (date.isEmpty) return null;
  final match = _examTime.firstMatch(date);
  if (match == null) throw const FormatException('无法解析研究生考试时间');
  int part(int index) => int.parse(match[index]!);
  DateTime wall(int offset) {
    final time = DateTime.utc(part(1), part(2), part(3), part(offset), part(offset + 1));
    if (time.year != part(1) ||
        time.month != part(2) ||
        time.day != part(3) ||
        time.hour != part(offset) ||
        time.minute != part(offset + 1)) {
      throw const FormatException('研究生考试时间无效');
    }
    return time;
  }

  final start = wall(4), end = wall(6);
  if (!end.isAfter(start)) throw const FormatException('研究生考试时间段无效');
  DateTime clock(DateTime t) => DateTime(t.year, t.month, t.day, t.hour, t.minute);
  final room = field('JASMC').isNotEmpty ? field('JASMC') : field('KSDDMS');
  return ExamAssignment(
    id: '$semesterId:$sitting',
    semesterId: semesterId,
    title: name,
    course: [name, if (room.isNotEmpty) room].join(' · '),
    notes: field('BY15'),
    due: clock(start),
    lateDue: clock(end),
    shanghaiWallTimes: (start: start, end: end),
    location: room,
    batchName: '',
  );
}
