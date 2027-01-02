import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/models/assignment.dart';
import 'package:techpie/models/course.dart';
import 'package:techpie/models/course_table.dart';
import 'package:techpie/models/custom_course.dart';
import 'package:techpie/services/ics/ics_export_service.dart';
import 'package:techpie/services/ics/ics_file_saver.dart';
import 'package:techpie/services/ics/ics_file_saver_native_impl.dart';
import 'package:techpie/services/library_reservation_service.dart';

void main() {

  const weeklyTable = CourseTable(
    periods: [CoursePeriod(index: 1, timeRange: '08:00-08:45')],
    courses: [
      EamsCourse(
        name: 'Lab',
        classroom: 'Room',
        teachers: 'Staff',
        weeks: '01',
        times: {1: [1]},
      ),
    ],
  );

  test('term dates distinguish repeated course event identities', () async {
    final exporter = IcsExportService();
    final spring = DateTime(2026, 3, 2);
    final autumn = DateTime(2026, 9, 7);
    final springIcs = exporter.buildCalendar(table: weeklyTable, termBegin: spring);
    final autumnIcs = exporter.buildCalendar(table: weeklyTable, termBegin: autumn);
    String uid(String calendar) => RegExp(r'^UID:([^\r\n]+)', multiLine: true)
        .firstMatch(calendar.replaceAll('\r\n ', ''))![1]!;
    expect(uid(springIcs), isNot(uid(autumnIcs)));
    final springImport = await exporter.buildCalendarEventPayloads(
      table: weeklyTable,
      termBegin: spring,
    );
    final retry = await exporter.buildCalendarEventPayloads(
      table: weeklyTable,
      termBegin: spring,
    );
    final autumnImport = await exporter.buildCalendarEventPayloads(
      table: weeklyTable,
      termBegin: autumn,
    );
    expect(springImport.single['id'], uid(springIcs));
    expect(springImport.single['id'], retry.single['id']);
    expect(springImport.single['id'], isNot(autumnImport.single['id']));
  });

  test('native calendar import uses Shanghai wall time as the event instant', () async {
    final events = await IcsExportService().buildCalendarEventPayloads(
      table: weeklyTable,
      termBegin: DateTime(2026, 9, 7),
    );
    expect(events.single['startMillis'], DateTime.utc(2026, 9, 7).millisecondsSinceEpoch);
    expect(events.single['endMillis'], DateTime.utc(2026, 9, 7, 0, 45).millisecondsSinceEpoch);
  });

  const thursdayPeriods = [
    CoursePeriod(index: 1, timeRange: '08:15-09:00'),
    CoursePeriod(index: 2, timeRange: '09:10-09:55'),
    CoursePeriod(index: 10, timeRange: '18:00-18:45'),
    CoursePeriod(index: 11, timeRange: '18:55-19:40'),
  ];

  test('Thursday blocks have distinct stable IDs in ICS and native calendars', () async {
    const table = CourseTable(
      periods: thursdayPeriods,
      courses: [
        EamsCourse(
          name: 'GEMA1003.01',
          classroom: '102',
          teachers: 'Staff',
          weeks: '001',
          times: {4: [10, 1, 2, 11, 2]},
        ),
      ],
    );
    final exporter = IcsExportService();
    final begin = DateTime(2027, 2, 15);
    final ics = exporter.buildCalendar(table: table, termBegin: begin);
    final blocks = ics.replaceAll('\r\n ', '').split('BEGIN:VEVENT').skip(1).toList();
    expect(blocks, hasLength(2));
    expect(blocks.first, contains('DTSTART;TZID=Asia/Shanghai:20270225T081500'));
    expect(blocks.first, contains('DTEND;TZID=Asia/Shanghai:20270225T095500'));
    expect(blocks.last, contains('DTSTART;TZID=Asia/Shanghai:20270225T180000'));
    expect(blocks.last, contains('DTEND;TZID=Asia/Shanghai:20270225T194000'));

    final events = await exporter.buildCalendarEventPayloads(table: table, termBegin: begin);
    expect(events, hasLength(2));
    int instant(int h, int m) => DateTime.utc(2027, 2, 25, h - 8, m).millisecondsSinceEpoch;
    expect(events.first['startMillis'], instant(8, 15));
    expect(events.first['endMillis'], instant(9, 55));
    expect(events.last['startMillis'], instant(18, 0));
    expect(events.last['endMillis'], instant(19, 40));
    expect(events.first['id'], isNot(events.last['id']));
    for (var i = 0; i < events.length; i++) {
      expect(blocks[i], contains("UID:${events[i]['id']}"));
    }
    expect(await exporter.buildCalendarEventPayloads(table: table, termBegin: begin), events);

    // The same schedule can also arrive as two already-separated records.
    final separate = CourseTable(
      periods: thursdayPeriods,
      courses: [
        for (final block in [[1, 2], [10, 11]])
          EamsCourse(
            name: 'GEMA1003.01',
            classroom: '102',
            teachers: 'Staff',
            weeks: '001',
            times: {4: block},
          ),
      ],
    );
    expect(await exporter.buildCalendarEventPayloads(table: separate, termBegin: begin), events);
  });

  test('an explicit clock range stays one event even with gaps in its placement', () async {
    final table = CourseTable(
      periods: thursdayPeriods,
      courses: [
        EamsCourse(
          name: 'Seminar',
          classroom: '102',
          teachers: 'Staff',
          weeks: '',
          dates: [DateTime(2027, 2, 25)],
          clockTime: const ClockCourseTime(startTime: '08:20', endTime: '18:30'),
          times: const {4: [1, 2, 10]},
        ),
      ],
    );
    final events = await IcsExportService().buildCalendarEventPayloads(table: table, termBegin: null);
    expect(events.single['startMillis'], DateTime.utc(2027, 2, 25, 0, 20).millisecondsSinceEpoch);
    expect(events.single['endMillis'], DateTime.utc(2027, 2, 25, 10, 30).millisecondsSinceEpoch);
  });

  test('custom event UIDs use their stable id and occurrence date', () {
    const table = CourseTable(periods: [], courses: []);
    const first = CustomCourse(
      id: 'a',
      name: '习题课',
      location: '教室',
      weekdays: [3],
      time: ClockCourseTime(startTime: '19:00', endTime: '20:30'),
      weeks: [1],
    );
    const second = CustomCourse(
      id: 'b',
      name: '习题课',
      location: '教室',
      weekdays: [3],
      time: ClockCourseTime(startTime: '19:00', endTime: '20:30'),
      weeks: [1],
    );

    final calendar = IcsExportService().buildCalendar(
      table: table,
      termBegin: DateTime(2026, 9, 7),
      customCourses: const [first, second],
    );

    expect(calendar, contains('UID:custom-a-20260909@techpie'));
    expect(calendar, contains('UID:custom-b-20260909@techpie'));
    expect(calendar, isNot(contains('custom-a-20260909-1-1')));
  });

  test('cached exams export their original Shanghai time and stable id', () async {
    const table = CourseTable(periods: [], courses: []);
    final exam = ExamAssignment(
      id: '263:1222:CS130.01:7987',
      title: '操作系统I 期中考试',
      course: '操作系统I · 教学中心204',
      due: DateTime(2026, 4, 23, 15),
      lateDue: DateTime(2026, 4, 23, 16, 40),
      shanghaiWallTimes: (
        start: DateTime.utc(2026, 4, 23, 15),
        end: DateTime.utc(2026, 4, 23, 16, 40),
      ),
      semesterId: '263',
      location: '教学中心204',
      batchName: '期中考试',
    );

    final exported = Assignment.fromJson(exam.toJson()) as ExamAssignment;
    final exporter = IcsExportService();
    final calendar = exporter.buildCalendar(
      table: table,
      termBegin: DateTime(2026, 3, 2),
      exams: [exported],
    );

    expect(calendar, contains('UID:exam-263%3A1222%3ACS130.01%3A7987@techpie'));
    expect(calendar, contains('DTSTART;TZID=Asia/Shanghai:20260423T150000'));
    final events = await exporter.buildCalendarEventPayloads(
      table: table,
      termBegin: null,
      exams: [exported],
    );
    expect(events.single['startMillis'], DateTime.utc(2026, 4, 23, 7).millisecondsSinceEpoch);
  });

  test('a legacy exam retains its cached absolute time on import', () async {
    final start = DateTime.utc(2026, 4, 23, 7);
    final exam = ExamAssignment(
      id: 'legacy',
      title: 'Exam',
      course: 'Course',
      due: start,
      lateDue: start.add(const Duration(hours: 1)),
      semesterId: '263',
      location: '',
      batchName: '',
    );
    final events = await IcsExportService().buildCalendarEventPayloads(
      table: const CourseTable(periods: [], courses: []),
      termBegin: null,
      exams: [exam],
    );
    expect(events.single['startMillis'], start.millisecondsSinceEpoch);
  });

  test('library export sorts and deduplicates remaining Shanghai bookings', () {
    final service = IcsExportService();
    final record = _libraryReservation(
      dates: [
        '2026-11-22',
        '2026-11-19',
        '2026-11-31',
        '2026-11-20',
        '2026-11-20',
      ],
      start: '9:30:05',
    );
    final now = DateTime.utc(2026, 11, 20, 1, 45);

    final calendar = service.buildLibraryReservationCalendar(record, now: now)!;
    final lines = calendar.replaceAll('\r\n ', '').split('\r\n');
    expect(
      lines.where((line) => line.startsWith('DTSTART;TZID=')),
      [
        'DTSTART;TZID=Asia/Shanghai:20261120T093005',
        'DTSTART;TZID=Asia/Shanghai:20261122T093005',
      ],
    );
    expect(lines, contains('DTEND;TZID=Asia/Shanghai:20261120T110000'));
    expect(lines, contains(r'SUMMARY:图书馆预约 · 研习室 A\, B\; 二楼'));
    expect(lines, contains(r'LOCATION:研习室 A\, B\; 二楼 上海科技大学图书馆'));
    expect(lines.any((line) => line.startsWith('DESCRIPTION:请到预约研习室门口')), isTrue);
    expect(lines, contains(r'DESCRIPTION:请到预约研习室门口刷本人校园一卡通。连续预约期间，每天按当天预约开始时间签到。\n请在 10:30 前签到\n个人研习室'));
    expect(lines, contains('PRODID:-//TechPie//Library Reservation Export//CN'));
    expect(lines, contains('X-WR-CALNAME:图书馆预约'));
    final uid = lines.where((line) => line.startsWith('UID:')).toList();
    expect(uid, ['UID:library-42-20261120@techpie', 'UID:library-42-20261122@techpie']);
    final reexport = service.buildLibraryReservationCalendar(
      _libraryReservation(dates: ['2026-11-20'], start: '08:30'),
      now: now.toLocal(),
    )!;
    expect(reexport, contains(uid.first));
  });

  test('library export accepts only active statuses', () {
    final service = IcsExportService();
    final now = DateTime.utc(2026, 11, 19);
    for (final status in ['WAIT_SIGN', 'INIT', 'IN_USE']) {
      final record = _libraryReservation(status: status);
      expect(record.canExportCalendar, isTrue, reason: status);
      expect(service.buildLibraryReservationCalendar(record, now: now), isNotNull);
    }
    for (final status in ['CANCELED', 'COMPLETED', 'VIOLATED', 'UNKNOWN']) {
      final record = _libraryReservation(status: status);
      expect(record.canExportCalendar, isFalse, reason: status);
      expect(service.buildLibraryReservationCalendar(record, now: now), isNull);
    }
  });

  test('library export excludes a slot once it ends in Shanghai', () {
    final service = IcsExportService();
    final record = _libraryReservation();
    final end = DateTime.utc(2026, 11, 20, 3);
    expect(
      service.buildLibraryReservationCalendar(
        record,
        now: end.subtract(const Duration(seconds: 1)),
      ),
      isNotNull,
    );
    expect(service.buildLibraryReservationCalendar(record, now: end), isNull);
  });

  test('library export strictly validates date and clock fields', () {
    final service = IcsExportService();
    final now = DateTime.utc(2026, 11, 19);
    final records = [
      _libraryReservation(dates: ['2026-11-31', '2026-13-01', '20261120']),
      _libraryReservation(start: '08:60'),
      _libraryReservation(start: '08:30:60'),
      _libraryReservation(end: '24:01'),
      _libraryReservation(end: '25:00'),
      _libraryReservation(start: '24:00', end: '24:00'),
      _libraryReservation(start: '11:00'),
      _libraryReservation(start: '12:00'),
    ];
    for (final record in records) {
      expect(service.buildLibraryReservationCalendar(record, now: now), isNull);
    }
  });

  test('library export supports 24:00 end time, trimmed dates, and multi-day IN_USE guidance', () {
    final service = IcsExportService();
    final now = DateTime.utc(2026, 11, 19, 12);

    final midnightCalendar = service.buildLibraryReservationCalendar(
      _libraryReservation(dates: [' 2026-11-20 '], start: '21:00', end: '24:00'),
      now: now,
    )!;
    final midnightLines = midnightCalendar.replaceAll('\r\n ', '').split('\r\n');
    expect(midnightLines, contains('DTEND;TZID=Asia/Shanghai:20261121T000000'));

    final multiDay = service.buildLibraryReservationCalendar(
      _libraryReservation(
        status: 'IN_USE',
        dates: ['2026-11-20', '2026-11-21'],
      ),
      now: now,
    )!;
    final descriptions = multiDay
        .replaceAll('\r\n ', '')
        .split('\r\n')
        .where((line) => line.startsWith('DESCRIPTION:'))
        .toList();
    expect(descriptions, hasLength(2));
    expect(descriptions[0], 'DESCRIPTION:个人研习室');
    expect(
      descriptions[1],
      r'DESCRIPTION:请到预约研习室门口刷本人校园一卡通。连续预约期间，每天按当天预约开始时间签到。\n请在 10:30 前签到\n个人研习室',
    );
  });

  test('saveIcsFile sanitizes file names, creates missing directories, and prevents traversal', () async {
    final root = Directory.systemTemp.createTempSync('techpie-ics-saver-test');
    addTearDown(() => root.deleteSync(recursive: true));
    final missingTarget = Directory('${root.path}/nested/downloads');
    debugIcsDirectoryOverride = (_) async => missingTarget;
    addTearDown(() => debugIcsDirectoryOverride = null);

    final sanitized = await saveIcsFile(
      '../../library&report^%!.ics',
      'BEGIN:VCALENDAR\r\nEND:VCALENDAR\r\n',
      location: IcsSaveLocation.downloads,
    );
    expect(sanitized.fileName, 'library_report___.ics');
    expect(File(sanitized.filePath!).parent.path, missingTarget.path);
    expect(File(sanitized.filePath!).existsSync(), isTrue);

    final fallback = await saveIcsFile(
      '...',
      'BEGIN:VCALENDAR\r\nEND:VCALENDAR\r\n',
      location: IcsSaveLocation.downloads,
    );
    expect(fallback.fileName, 'calendar.ics');
    expect(File(fallback.filePath!).parent.path, missingTarget.path);
  });
}

LibraryReservationRecord _libraryReservation({
  String status = 'WAIT_SIGN',
  List<String> dates = const [],
  String start = '09:30',
  String end = '11:00',
}) =>
    LibraryReservationRecord(
      id: '42',
      name: '研习室 A, B; 二楼',
      typeLabel: '个人研习室',
      date: '2026-11-20',
      startTime: start,
      endTime: end,
      statusLabel: '预约有效',
      status: status,
      spaceType: LibrarySpaceType.study,
      dates: dates,
    );
