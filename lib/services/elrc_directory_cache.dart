import 'dart:convert';

import 'elrc_client.dart';
import 'storage_service.dart';

/// A display-only snapshot. It never substitutes for the authenticated
/// course response, and never holds lessons, signed URLs or browser state.
class ElrcDirectoryCache {
  ElrcDirectoryCache(this._storage, this._owner, {DateTime Function()? clock})
      : _now = clock ?? DateTime.now;

  final StorageService _storage;
  final String _owner;
  final DateTime Function() _now;

  // Match the existing CourseBench cache window. Revalidate on every visit.
  static const maxAge = Duration(hours: 6);
  static const _maxBytes = 512 * 1024;

  List<ElrcCourse>? read() {
    try {
      final raw = _storage.elrcDirectory;
      if (raw == null || raw.length > _maxBytes) return null;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['owner'] != _owner) return null;
      final age = _now().millisecondsSinceEpoch - (data['at'] as int);
      if (age < 0 || age >= maxAge.inMilliseconds) return null;
      final rows = data['courses'] as List<dynamic>;
      if (rows.isEmpty) return null;
      final courses = <ElrcCourse>[];
      final seen = <String>{};
      for (final item in rows) {
        final row = item as Map<String, dynamic>;
        final course = ElrcCourse(
          row['name'] as String,
          row['id'] as String,
          reviewId: row['review'] as String?,
          courseNo: row['number'] as String?,
          schoolYear: row['year'] as String?,
          semester: row['term'] as String?,
          description: row['description'] as String,
        );
        if (course.name.trim().isEmpty ||
            course.courseId.trim().isEmpty ||
            !seen.add(course.referer.toString())) {
          return null;
        }
        courses.add(course);
      }
      return List.unmodifiable(courses);
    } catch (_) {
      // A damaged or foreign preference must not prevent real login.
      return null;
    }
  }

  Future<void> replace(List<ElrcCourse> courses) async {
    try {
      final raw = courses.isEmpty
          ? null
          : jsonEncode({
              'owner': _owner,
              'at': _now().millisecondsSinceEpoch,
              'courses': [
                for (final course in courses)
                  {
                    'name': course.name,
                    'id': course.courseId,
                    'review': course.reviewId,
                    'number': course.courseNo,
                    'year': course.schoolYear,
                    'term': course.semester,
                    'description': course.description,
                  },
              ],
            });
      await _storage.saveElrcDirectory(
        raw != null && utf8.encode(raw).length <= _maxBytes ? raw : null,
      );
    } catch (_) {
      // Best effort only. A storage error must not hide a successful response.
    }
  }
}
