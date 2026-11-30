class CourseGrade {
  const CourseGrade({
    required this.semester,
    required this.courseCode,
    required this.courseName,
    required this.courseType,
    required this.credits,
    required this.scoreText,
    required this.gradePoint,
    required this.passed,
    required this.isRetake,
  });

  final String semester, courseCode, courseName, courseType, scoreText;
  final double credits;
  final double? gradePoint;
  final bool? passed;
  final bool isRetake;

  Map<String, Object?> toJson() => {
        'semester': semester,
        'code': courseCode,
        'name': courseName,
        'type': courseType,
        'credits': credits,
        'score': scoreText,
        'point': gradePoint,
        'passed': passed,
        'retake': isRetake,
      };

  factory CourseGrade.fromJson(Map<String, dynamic> row) => CourseGrade(
        semester: row['semester'] as String,
        courseCode: row['code'] as String,
        courseName: row['name'] as String,
        courseType: row['type'] as String,
        credits: (row['credits'] as num).toDouble(),
        scoreText: row['score'] as String,
        gradePoint: (row['point'] as num?)?.toDouble(),
        passed: row['passed'] as bool?,
        isRetake: row['retake'] as bool,
      );
}

class GradeSummary {
  const GradeSummary(this.gpa, this.earnedCredits, this.gradedCredits, this.courseCount);
  final double? gpa;
  final double earnedCredits, gradedCredits;
  final int courseCount;

  factory GradeSummary.of(Iterable<CourseGrade> courses) {
    final deduped = <CourseGrade>[];
    final indexByCode = <String, int>{};
    for (final course in courses) {
      final code = course.courseCode.trim().toUpperCase();
      if (code.isEmpty) {
        deduped.add(course);
        continue;
      }
      final existingIdx = indexByCode[code];
      if (existingIdx == null) {
        indexByCode[code] = deduped.length;
        deduped.add(course);
      } else if (_preferAttempt(course, over: deduped[existingIdx])) {
        deduped[existingIdx] = course;
      }
    }

    double weighted = 0, earned = 0, graded = 0;
    var count = 0;
    for (final course in deduped) {
      count++;
      if (course.credits <= 0) continue;
      if (course.passed == true) earned += course.credits;
      final point = course.gradePoint;
      if (point == null) continue;
      graded += course.credits;
      weighted += point * course.credits;
    }
    return GradeSummary(graded == 0 ? null : weighted / graded, earned, graded, count);
  }

  static bool _preferAttempt(CourseGrade candidate, {required CourseGrade over}) {
    final candidatePassed = candidate.passed == true;
    final overPassed = over.passed == true;
    if (candidatePassed != overPassed) return candidatePassed;
    final candidatePoint = candidate.gradePoint;
    final overPoint = over.gradePoint;
    if (candidatePoint != null && overPoint != null && candidatePoint != overPoint) {
      return candidatePoint > overPoint;
    }
    if (candidatePoint != null && overPoint == null) return true;
    if (candidatePoint == null && overPoint != null) return false;
    final semCmp = candidate.semester.compareTo(over.semester);
    if (semCmp != 0) return semCmp > 0;
    if (candidate.isRetake != over.isRetake) return candidate.isRetake;
    return true;
  }
}

class OtherEnglishGrade {
  const OtherEnglishGrade(this.exam, this.semester, this.score, this.status);
  final String exam, semester, score, status;
}
