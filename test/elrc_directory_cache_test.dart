import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/services/elrc_client.dart';
import 'package:techpie/services/elrc_directory_cache.dart';
import 'package:techpie/services/elrc_history.dart';
import 'package:techpie/services/storage_service.dart';

void main() {
  final account = elrcAccount('sso-user', 'binding');
  const course = ElrcCourse(
    '示例课程',
    'id',
    reviewId: 'review',
    courseNo: 'EX101',
    schoolYear: '2026-2027',
    semester: '1',
    description: 'EX101 · 秋季',
  );
  late StorageService storage;
  late DateTime clock;
  late ElrcDirectoryCache cache;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService(await SharedPreferences.getInstance());
    clock = DateTime.utc(2027);
    cache = ElrcDirectoryCache(storage, account, clock: () => clock);
  });

  test('directory restores only bounded course metadata for the original owner', () async {
    expect(cache.read(), isNull);
    await cache.replace(const [course]);
    final restored = cache.read()!.single;
    expect(restored.name, course.name);
    expect(restored.courseNo, course.courseNo);
    expect(restored.description, course.description);
    expect(restored.referer, course.referer);
    final raw = storage.elrcDirectory!;
    expect(raw, isNot(contains('sso-user')));
    expect(raw, isNot(contains('https://')));
    final data = jsonDecode(raw) as Map<String, dynamic>;
    expect(data.keys, unorderedEquals(['owner', 'at', 'courses']));
    expect(
      (data['courses'] as List<dynamic>).single,
      {
        'id': 'id',
        'name': '示例课程',
        'review': 'review',
        'number': 'EX101',
        'year': '2026-2027',
        'term': '1',
        'description': 'EX101 · 秋季',
      },
    );
    for (final owner in [elrcAccount('other', 'binding'), elrcAccount('sso-user', 'new')]) {
      expect(ElrcDirectoryCache(storage, owner, clock: () => clock).read(), isNull);
    }
    await storage.clearCampusCaches(includeSchedule: false);
    expect(storage.elrcDirectory, isNull);
    expect(cache.read(), isNull);
  });

  test('clock rollback and expiry cannot revive a stale snapshot', () async {
    final origin = clock;
    await cache.replace(const [course]);
    clock = origin.subtract(const Duration(milliseconds: 1));
    expect(cache.read(), isNull);
    clock = origin.add(ElrcDirectoryCache.maxAge).subtract(const Duration(milliseconds: 1));
    expect(cache.read(), isNotNull);
    clock = origin.add(ElrcDirectoryCache.maxAge);
    expect(cache.read(), isNull);
  });

  test('invalid, oversized, duplicate and empty responses fail closed', () async {
    for (final broken in ['{', 'null', '{}', '[]']) {
      await storage.saveElrcDirectory(broken);
      expect(cache.read(), isNull);
    }
    await cache.replace(const [course, course]);
    expect(cache.read(), isNull);
    await cache.replace([ElrcCourse('课' * 180000, 'too-large')]);
    expect(storage.elrcDirectory, isNull);
    await cache.replace(const [course]);
    await cache.replace(const []);
    expect(storage.elrcDirectory, isNull);
  });

  test('in-process memory cache keeps bounded lessons, expires and isolates owners', () async {
    final otherOwner = elrcAccount('sso-user', 'other');
    expect(ElrcSessionMemoryCache.read(storage, account, clock: () => clock), isNull);
    ElrcSessionMemoryCache.saveCourses(storage, account, const [course], clock: () => clock);
    final history = ElrcHistory(account, await SharedPreferences.getInstance());
    final lessons = history.catalogue(course, [
      ElrcLesson(
        courseId: 'id',
        courseNo: 'EX101',
        week: '1',
        weekDay: '1',
        weekDate: '',
        section: '1',
        scheduleIds: ['s1'],
      ),
    ]);
    final id = courseKey(course);
    ElrcSessionMemoryCache.saveLesson(storage, account, id, lessons, clock: () => clock);

    final hit = ElrcSessionMemoryCache.read(storage, account, clock: () => clock)!;
    expect(hit.courses.single.courseId, 'id');
    expect(hit.lessons[id]?.length, 1);
    expect(ElrcSessionMemoryCache.read(storage, otherOwner, clock: () => clock), isNull);

    ElrcSessionMemoryCache.saveCourses(
      storage,
      account,
      const [course],
      keepLessons: false,
      clock: () => clock,
    );
    expect(ElrcSessionMemoryCache.read(storage, account, clock: () => clock)!.lessons, isEmpty);

    clock = clock.add(ElrcSessionMemoryCache.maxAge);
    expect(ElrcSessionMemoryCache.read(storage, account, clock: () => clock), isNull);

    ElrcSessionMemoryCache.saveCourses(storage, account, const [course], clock: () => clock);
    await storage.clearCampusCaches(includeSchedule: false);
    expect(ElrcSessionMemoryCache.read(storage, account, clock: () => clock), isNull);

    ElrcSessionMemoryCache.saveCourses(storage, account, const [course], clock: () => clock);
    ElrcSessionMemoryCache.clear(storage);
    expect(ElrcSessionMemoryCache.read(storage, account, clock: () => clock), isNull);
  });
}
