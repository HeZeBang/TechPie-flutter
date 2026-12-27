part of 'elrc_study.dart';

class ElrcStudyHit implements ElrcTimed {
  const ElrcStudyHit(
    this.course,
    this.lessonKey,
    this.lessonTitle,
    this.kind,
    this.time,
    this.text,
  );
  final ElrcCourse course;
  final String lessonKey;
  final String lessonTitle;
  final String kind;
  @override
  final Duration time;
  final String text;

  ElrcLesson? resolve(Iterable<ElrcLesson> lessons) {
    for (final lesson in lessons) {
      if (lesson.courseId == course.courseId && _lessonKey(lesson) == lessonKey) return lesson;
    }
    return null;
  }
}

class ElrcStudyIndex {
  final _full = <String>{};
  final _part = <String>{};
  final _notes = <String>{};
  final _courses = <String, ElrcCourse>{};
  int get completeCount => _full.length;
  int get partialCount => _part.length;
  int get courseCount => {
        for (final key in {..._full, ..._part}) key.split('_').first,
      }.length;
  bool complete(ElrcCourse c, ElrcLesson l) => _full.contains(_key(c, l));
}

class ElrcBatchProgress {
  const ElrcBatchProgress(
    this.done,
    this.total,
    this.errors, {
    this.unavailable = false,
    this.partialConfig = false,
    this.issue,
  });
  final int done;
  final int total;
  final int errors;
  final bool unavailable;
  final bool partialConfig;
  final ElrcConnectionIssue? issue;
}

extension ElrcStudySearch on ElrcStudyStore {
  /// Enumerate local files without reading or fetching a single transcript.
  Future<ElrcStudyIndex> index(List<ElrcCourse> courses, {List<ElrcLesson>? lessons}) async {
    final index = ElrcStudyIndex();
    final epoch = _epoch;
    final permitted = lessons?.map(_lessonKey).toSet();
    for (final course in courses) {
      index._courses[_courseKey(course)] = course;
    }
    await _writes;
    final root = await _root;
    for (final dir in [_bucket, 'bookmarks']) {
      final folder = Directory('${root.path}/$dir');
      if (!await folder.exists()) continue;
      await for (final file in folder.list(followLinks: false)) {
        if (epoch != _epoch) return ElrcStudyIndex();
        if (file is! File) continue;
        final parts = file.uri.pathSegments.last.split('.');
        if (parts.last != 'json') continue;
        final id = parts.first;
        final names = id.split('_');
        if (names.length != 2 ||
            !index._courses.containsKey(names.first) ||
            (permitted != null && !permitted.contains(names.last))) {
          continue;
        }
        if (dir == 'bookmarks') {
          index._notes.add(id);
        } else if (parts.length == 3) {
          if (parts[1] == 'full') index._full.add(id);
          if (parts[1] == 'part') index._part.add(id);
        }
      }
    }
    index._part.removeAll(index._full);
    return index;
  }

  /// Continue from the first missing resource, including lessons where only
  /// one category failed. Cancellation never deletes the completed prefix.
  Stream<ElrcBatchProgress> cacheCourse(
    ElrcCourse course,
    List<ElrcLesson> lessons, {
    required bool Function() cancelled,
  }) async* {
    final epoch = _epoch;
    var done = 0;
    var errors = 0;
    var partialConfig = false;
    bool stop() => epoch != _epoch || cancelled();
    final saved = await index([course], lessons: lessons);
    for (final lesson in lessons) {
      if (stop()) return;
      if (!saved.complete(course, lesson)) {
        await _load(course, lesson, ElrcStudyKind.values, priority: 1, cancelled: stop);
        if (stop()) return;
        if (needsLogin) return;
        final failure = issue(course, lesson);
        if (failure != null) {
          yield ElrcBatchProgress(done, lessons.length, errors + 1, issue: failure);
          return;
        }
        if (missingAll(course, lesson)) {
          yield ElrcBatchProgress(done, lessons.length, errors, unavailable: true);
          return;
        }
        partialConfig |= unavailable(course, lesson);
        if (!data(course, lesson).complete || writeError) errors++;
      }
      yield ElrcBatchProgress(++done, lessons.length, errors, partialConfig: partialConfig);
    }
  }

  /// Stream hits instead of assembling every transcript in memory. A cancelled
  /// query checks its generation even on a long run of non-matching lessons.
  Stream<ElrcStudyHit> search(
    ElrcStudyIndex index,
    String input, {
    bool Function()? cancelled,
  }) async* {
    final query = input.trim().toLowerCase();
    if (query.isEmpty) return;
    final epoch = _epoch;
    for (final id in {...index._full, ...index._part, ...index._notes}) {
      if (epoch != _epoch || cancelled?.call() == true) return;
      final course = index._courses[id.split('_').first]!;
      final key = id.split('_').last;
      final full = index._full.contains(id);
      final record = full || index._part.contains(id)
          ? await _read('$_bucket/$id.${full ? 'full' : 'part'}.json')
          : null;
      final saved = index._notes.contains(id) ? await _read('bookmarks/$id.json') : null;
      if (epoch != _epoch || cancelled?.call() == true) return;
      final title = (record?['title'] ?? saved?['title'] ?? '').toString();
      ElrcStudyHit hit(String kind, Duration time, String text) =>
          ElrcStudyHit(course, key, title, kind, time, text);
      for (final item in _notes(saved)) {
        if (item.note.toLowerCase().contains(query)) {
          yield hit('书签', item.time, item.note);
        }
      }
      try {
        if (record?['data'] case final Map<String, dynamic> value) {
          final data = ElrcStudyData.fromCache(value);
          final intro = [data.summary, ...data.keywords].join(' · ');
          if (intro.toLowerCase().contains(query)) yield hit('概要', Duration.zero, intro);
          for (final item in data.marks) {
            if (item.matches(query)) {
              yield hit(
                item.subpoint ? '子要点' : '知识要点',
                item.time,
                [item.title, item.text].where((s) => s.isNotEmpty).join(' · '),
              );
            }
          }
          for (final cue in data.speech) {
            final text = cue.lines.values.join(' · ');
            if (text.toLowerCase().contains(query)) yield hit('语音文本', cue.time, text);
          }
          for (final slide in data.slides) {
            final text = [slide.description, slide.ocr].where((s) => s.isNotEmpty).join(' · ');
            if (text.toLowerCase().contains(query)) yield hit('PPT', slide.time, text);
          }
        }
      } on FormatException {
        continue;
      }
    }
  }
}
