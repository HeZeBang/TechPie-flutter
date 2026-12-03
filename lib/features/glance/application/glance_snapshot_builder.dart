import '../../../models/assignment.dart';
import '../../../models/course.dart';
import '../../../services/schedule_timeline_service.dart';
import '../domain/glance_snapshot.dart';
import '../presentation/glance_formatters.dart';

/// Builds a glance snapshot from the day's courses and visible deadlines.
final class GlanceSnapshotBuilder {
  const GlanceSnapshotBuilder._();

  static GlanceSnapshot build({
    required List<Course> courses,
    required int? week,
    required List<Assignment> pendingAssignments,
    required DateTime now,
    required bool loggedIn,
    required bool inTerm,
    required bool scheduleLoading,
    required String? scheduleError,
    required bool assignmentsLoading,
    required String? assignmentsError,
  }) {
    final pending = [...pendingAssignments]
      ..sort((a, b) => a.effectiveDue.compareTo(b.effectiveDue));

    return GlanceSnapshot(
      now: now,
      week: week,
      inTerm: inTerm,
      loggedIn: loggedIn,
      courses: [
        for (final course in courses) GlanceCourse(course: course, state: _stateOf(course, now)),
      ],
      pendingAssignments: [
        for (final assignment in pending)
          GlanceAssignment(
            assignment: assignment,
            dueLabel: formatGlanceDue(assignment.effectiveDue, now),
          ),
      ],
      scheduleLoading: scheduleLoading,
      scheduleError: scheduleError,
      assignmentsLoading: assignmentsLoading,
      assignmentsError: assignmentsError,
    );
  }

  static GlanceCourseState _stateOf(Course course, DateTime now) =>
      switch (ScheduleTimeline.courseState(course, now)) {
        'past' => GlanceCourseState.past,
        'ongoing' => GlanceCourseState.ongoing,
        'soon' => GlanceCourseState.soon,
        _ => GlanceCourseState.upcoming,
      };
}
