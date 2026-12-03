import '../models/course.dart';
import '../models/course_table.dart';
import '../models/custom_course.dart';
import '../models/exam_course.dart';
import '../services/assignment_service.dart';
import '../services/schedule_service.dart';

/// The sessions scheduled for [day], timetable + custom + exam entries merged,
/// in clock order. Supports both undergraduate and graduate timetables.
List<Course> coursesOnDay(
  ScheduleService schedule,
  AssignmentService assignments,
  DateTime day, {
  DailyScheduleTerm? term,
}) {
  final source = term ?? schedule.dailyScheduleTerm();
  final table = source.table;
  final periods = table != null && table.periods.isNotEmpty
      ? table.periods.map((period) => period.toPeriod()).toList()
      : defaultPeriods;
  final begin = source.calendar?.termBegin;
  final date = DateTime(day.year, day.month, day.day);
  final firstDay =
      begin == null ? null : DateTime(begin.year, begin.month, begin.day);
  final int week;
  if (source.graduate) {
    week = teachingWeekOf(date, begin) ?? 0;
  } else {
    week = firstDay == null ? 1 : date.difference(firstDay).inDays ~/ 7 + 1;
  }
  final inTerm = source.graduate ||
      firstDay == null ||
      (!date.isBefore(firstDay) && week <= source.weeks);
  final timetableCourses =
      inTerm ? (table?.courses ?? const <EamsCourse>[]) : const <EamsCourse>[];
  final withCustom = withCustomCourses(
    eamsToDisplayCourses(
      timetableCourses,
      week,
      timetablePeriods: periods,
      onDate: date,
    ),
    source.id == schedule.selectedSemesterId
        ? schedule.customCourses
        : schedule.customCoursesFor(source.id),
    week,
    begin,
    periods: periods,
    onDate: date,
  );
  final all = withExamCourses(
    withCustom,
    examsForSemester(
      assignments.visibleAssignments,
      source.id,
    ),
    week,
    begin,
    periods: periods,
  );
  return all
      .where(
        (course) => course.dayOfWeek == date.weekday && course.occursOn(date),
      )
      .toList()
    ..sort((a, b) {
      final startA = parseClockMinutes(a.startTime) ?? 0;
      final startB = parseClockMinutes(b.startTime) ?? 0;
      return startA.compareTo(startB);
    });
}
