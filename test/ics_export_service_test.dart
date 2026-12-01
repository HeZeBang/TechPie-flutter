import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/models/assignment.dart';
import 'package:techpie/models/course.dart';
import 'package:techpie/models/course_table.dart';
import 'package:techpie/models/custom_course.dart';
import 'package:techpie/services/ics/ics_export_service.dart';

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
}
