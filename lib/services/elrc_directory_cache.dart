import 'dart:convert';

import 'elrc_client.dart';
import 'elrc_history.dart';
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

/// Process-local short-TTL snapshot of authenticated course and lesson metadata,
/// scoped to a [StorageService] instance and isolated by `(primaryUserId, binding)`.
class ElrcMemorySnapshot {
  const ElrcMemorySnapshot({
    required this.courses,
    required this.lessons,
    required this.savedAt,
  });

  final List<ElrcCourse> courses;
  final Map<String, ElrcCourseLessons> lessons;
  final DateTime savedAt;
}

class ElrcSessionMemoryCache {
  static final _stores = Expando<({int epoch, Map<String, ElrcMemorySnapshot> entries})>(
    'elrcMemory',
  );
  static const maxAge = Duration(minutes: 10);

  static Map<String, ElrcMemorySnapshot> _mapFor(StorageService storage) {
    final epoch = storage.campusCacheEpoch;
    final current = _stores[storage];
    if (current != null && current.epoch == epoch) return current.entries;
    final fresh = <String, ElrcMemorySnapshot>{};
    _stores[storage] = (epoch: epoch, entries: fresh);
    return fresh;
  }

  static ElrcMemorySnapshot? read(
    StorageService storage,
    String owner, {
    DateTime Function()? clock,
  }) {
    final map = _mapFor(storage);
    final entry = map[owner];
    if (entry == null) return null;
    final age = (clock ?? DateTime.now)().difference(entry.savedAt);
    if (age.isNegative || age >= maxAge) {
      map.remove(owner);
      return null;
    }
    return entry;
  }

  static void saveCourses(
    StorageService storage,
    String owner,
    List<ElrcCourse> courses, {
    bool keepLessons = true,
    DateTime Function()? clock,
  }) {
    if (courses.isEmpty) {
      remove(storage, owner);
      return;
    }
    final map = _mapFor(storage);
    final existing = keepLessons ? map[owner] : null;
    final validKeys = courses.map(courseKey).toSet();
    final keptLessons = existing == null
        ? const <String, ElrcCourseLessons>{}
        : Map<String, ElrcCourseLessons>.unmodifiable({
            for (final entry in existing.lessons.entries)
              if (validKeys.contains(entry.key)) entry.key: entry.value,
          });
    map[owner] = ElrcMemorySnapshot(
      courses: List.unmodifiable(courses),
      lessons: keptLessons,
      savedAt: (clock ?? DateTime.now)(),
    );
  }

  static void saveLesson(
    StorageService storage,
    String owner,
    String courseId,
    ElrcCourseLessons lessons, {
    DateTime Function()? clock,
  }) {
    final existing = read(storage, owner, clock: clock);
    if (existing == null) return;
    _mapFor(storage)[owner] = ElrcMemorySnapshot(
      courses: existing.courses,
      lessons: Map.unmodifiable({...existing.lessons, courseId: lessons}),
      savedAt: existing.savedAt,
    );
  }

  static void remove(StorageService storage, String owner) => _mapFor(storage).remove(owner);

  static void clear(StorageService storage) => _mapFor(storage).clear();
}
