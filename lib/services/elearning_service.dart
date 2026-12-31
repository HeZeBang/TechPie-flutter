import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import '../models/assignment.dart';
import '../models/elearning_models.dart';
import 'campus/campus_errors.dart';
import 'campus/campus_session.dart';
import 'campus/elearning_client.dart';
import 'storage_service.dart';

class ElearningService {
  static const _assignmentPath = '/webapps/assignment/uploadAssignment';

  ElearningService(this.client, {this.storage}) : _owner = client.session.identity() {
    final saved = storage?.blackboardIndex;
    if (saved == null) return;
    if (saved['owner'] != _key || _owner.ids == null || _owner.user == null) {
      unawaited(storage!.clearBlackboardIndex());
      return;
    }
    try {
      cachedCourses = _sortCachedCourses(
        _rows(saved['courses']).map(BlackboardCourse.fromJson).toList(),
      );
      cachedAnnouncements =
          _rows(saved['announcements']).map(BlackboardAnnouncement.fromJson).toList();
    } on TypeError {
      cachedCourses = [];
      cachedAnnouncements = [];
      unawaited(storage!.clearBlackboardIndex());
    }
  }
  final ElearningClient client;
  final StorageService? storage;
  CampusIdentity _owner;
  String? _userId;
  int _version = 0;
  bool _disposed = false;
  Future<List<BlackboardCourse>>? _loading;
  List<BlackboardCourse>? _loadedCourses;
  List<Map<String, dynamic>> _lastTermRows = const [];
  Map<String, String> _courseTermIds = const {};
  List<BlackboardCourse> cachedCourses = [];
  List<BlackboardAnnouncement> cachedAnnouncements = [];
  static List<Map<String, dynamic>> _rows(Object? v) =>
      (v as List? ?? []).cast<Map<String, dynamic>>();
  String get _key => sha256.convert(utf8.encode(jsonEncode([_owner.user, _owner.ids]))).toString();

  Future<void> accountChanged() {
    final owner = client.session.identity();
    if (_owner == owner) return Future.value();
    _owner = owner;
    _version++;
    _userId = null;
    _loading = null;
    _loadedCourses = null;
    _lastTermRows = const [];
    _courseTermIds = const {};
    cachedCourses = [];
    cachedAnnouncements = [];
    return storage?.clearBlackboardIndex() ?? Future.value();
  }

  void dispose() {
    _disposed = true;
    _version++;
  }

  void _check(int version) {
    unawaited(accountChanged());
    if (_disposed || version != _version) throw CampusRequestException.expired;
  }

  Future<void> _save() async {
    await storage?.saveBlackboardIndex({
      'owner': _key,
      'courses': cachedCourses.map((v) => v.toJson()).toList(),
      'announcements': cachedAnnouncements.map((v) => v.toJson()).toList(),
    });
  }

  Future<List<BlackboardCourse>> courses({bool refresh = false}) {
    unawaited(accountChanged());
    if (!refresh && _loadedCourses != null) {
      return Future.value(_loadedCourses!);
    }
    final pending = _loading;
    if (pending != null) return pending;
    final version = _version;
    return _loading = _courses(version).whenComplete(() {
      if (version == _version) _loading = null;
    });
  }

  static int? _parseBlackboardNumericId(String id) {
    final trimmed = id.trim();
    if (trimmed.isEmpty) return null;
    final direct = int.tryParse(trimmed);
    if (direct != null) return direct;
    final match = RegExp(r'_(\d+)_').firstMatch(trimmed);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  static int? _termDurationSortKey(Map<String, dynamic> row) {
    final duration = row['duration'] as Map?;
    final dt = _deadlineTime(duration?['start']) ?? _deadlineTime(duration?['end']);
    return dt == null ? null : dt.year * 100 + dt.month;
  }

  static List<BlackboardCourse> _sortCachedCourses(List<BlackboardCourse> courses) {
    final entries = [
      for (var i = 0; i < courses.length; i++) (course: courses[i], index: i),
    ]..sort((a, b) {
        final byTerm = compareBlackboardTermNames(a.course.term, b.course.term);
        return byTerm != 0 ? byTerm : a.index.compareTo(b.index);
      });
    return [for (final e in entries) e.course];
  }

  Future<List<BlackboardCourse>> _courses(int version) async {
    final user = await client.getMe();
    _check(version);
    final userId = user['id'] as String;
    _userId = userId;
    final memberships =
        _rows((await client.getMyCourses(userId, allPages: true))['results']);
    _check(version);
    final termRows = _rows((await client.getTerms(allPages: true))['results']);
    final terms = <String, String>{};
    final termDurationKeys = <String, int>{};
    for (final row in termRows) {
      final termId = row['id']?.toString() ?? '';
      if (termId.isEmpty) continue;
      final name = row['name'] as String?;
      if (name != null) terms[termId] = name;
      final durationKey = _termDurationSortKey(row);
      if (durationKey != null) termDurationKeys[termId] = durationKey;
    }
    final entries = <({
      BlackboardCourse course,
      bool hasTerm,
      int? sortKey,
      int? numericTermId,
      int index,
    })>[];
    final courseTermIds = <String, String>{};
    for (final id in {
      for (final m in memberships)
        if ((m['availability'] as Map?)?['available'] != 'No') m['courseId'] as String,
    }) {
      _check(version);
      try {
        final row = await client.getCourse(id);
        if ((row['availability'] as Map?)?['available'] == 'No') continue;
        final termId = row['termId'] as String? ?? '';
        courseTermIds[id] = termId;
        final course = BlackboardCourse.fromJson({...row, 'term': terms[termId] ?? ''});
        final trimmedTerm = course.term.trim();
        final hasTerm = trimmedTerm.isNotEmpty && trimmedTerm != '其他学期';
        entries.add((
          course: course,
          hasTerm: hasTerm,
          sortKey: parseBlackboardTermSortKey(course.term) ?? termDurationKeys[termId],
          numericTermId: _parseBlackboardNumericId(termId),
          index: entries.length,
        ),);
      } on CampusRequestException catch (e) {
        if (e.kind != CampusErrorKind.forbidden && e.kind != CampusErrorKind.notFound) rethrow;
      }
    }
    _check(version);
    entries.sort((a, b) {
      if (a.hasTerm != b.hasTerm) return a.hasTerm ? -1 : 1;
      final keyA = a.sortKey;
      final keyB = b.sortKey;
      if (keyA != null && keyB != null && keyA != keyB) {
        return keyB.compareTo(keyA);
      }
      if ((keyA != null) != (keyB != null)) return keyA != null ? -1 : 1;
      final numA = a.numericTermId;
      final numB = b.numericTermId;
      if (numA != null && numB != null && numA != numB) {
        return numB.compareTo(numA);
      }
      return a.index.compareTo(b.index);
    });
    final courses = [for (final entry in entries) entry.course];
    _lastTermRows = termRows;
    _courseTermIds = courseTermIds;
    _loadedCourses = List.unmodifiable(courses);
    cachedCourses = courses;
    await _save();
    _check(version);
    return _loadedCourses!;
  }

  Future<List<BlackboardContent>> contents(String course, [String? parent]) async {
    final data = parent == null
        ? await client.getCourseContents(course, allPages: true)
        : await client.getContentChildren(course, parent, allPages: true);
    return _rows(data['results']).map(_contentFromRow).toList();
  }

  Future<BlackboardContent> content(BlackboardContentReference reference) async {
    unawaited(accountChanged());
    final version = _version;
    final row = await client.getContent(reference.courseId, reference.contentId);
    _check(version);
    if (row['id'] != reference.contentId) throw CampusRequestException.invalid;
    return _contentFromRow(row);
  }

  static BlackboardContent _contentFromRow(Map<String, dynamic> row) {
    final fragment = html.parseFragment(row['body']?.toString() ?? '');
    for (final element in fragment.querySelectorAll('script, style')) {
      element.remove();
    }
    for (final element in fragment.querySelectorAll('p, div, li, br, h1, h2, h3, h4, h5, h6, tr')) {
      element.nodes.add(dom.Text('\n'));
    }
    final handler = (row['contentHandler'] as Map?)?['id'];
    final parentId = row['parentId'] as String?;
    return BlackboardContent(
      row['id'] as String,
      row['title'] as String? ?? '',
      fragment.text?.trim() ?? '',
      row['hasChildren'] == true || handler == 'resource/x-bb-folder',
      handler == 'resource/x-bb-assignment',
      parentId: parentId != null && parentId.isNotEmpty ? parentId : null,
    );
  }

  Future<List<BlackboardAttachment>> attachments(String course, String content) async => [
        for (final row
            in _rows((await client.getAttachments(course, content, allPages: true))['results']))
          BlackboardAttachment(row['id'] as String, row['fileName'] as String? ?? 'attachment'),
      ];

  Future<List<int>> downloadBytes(
    String course,
    String content,
    BlackboardAttachment attachment,
  ) async {
    unawaited(accountChanged());
    final version = _version;
    final bytes = await client.downloadAttachment(course, content, attachment.id);
    _check(version);
    return bytes;
  }

  Uri web(String path, Map<String, String> query) =>
      client.session.origin.resolve(path).replace(queryParameters: query);
  Uri courseUrl(String course) => web(
        '/webapps/blackboard/execute/launcher',
        {'type': 'Course', 'id': course, 'url': ''},
      );
  Uri contentListUrl(String course, String contentId) => web(
        '/webapps/blackboard/content/listContent.jsp',
        {'course_id': course, 'content_id': contentId},
      );
  Uri assignmentUrl(String course, String content) => web(
        _assignmentPath,
        {'content_id': content, 'course_id': course, 'mode': 'view'},
      );
  Uri contentWebUrl(String course, BlackboardContent node) {
    if (node.assignment) return assignmentUrl(course, node.id);
    if (node.folder) return contentListUrl(course, node.id);
    if (node.parentId case final parent? when parent.isNotEmpty) {
      return contentListUrl(course, parent);
    }
    return courseUrl(course);
  }

  BlackboardContentReference? assignmentContent(Assignment assignment) {
    if (assignment.platform.toLowerCase() != 'blackboard') return null;
    if (assignment.blackboardContent case final reference?) return reference;
    final uri = Uri.tryParse(assignment.url ?? '');
    if (uri == null ||
        uri.scheme != client.session.origin.scheme ||
        !uri.hasAuthority ||
        uri.origin != client.session.origin.origin ||
        uri.path != _assignmentPath) {
      return null;
    }
    final course = uri.queryParameters['course_id'];
    final content = uri.queryParameters['content_id'];
    if (course == null || course.isEmpty || content == null || content.isEmpty) return null;
    return (courseId: course, contentId: content);
  }
  static String _plain(Object? text) =>
      html.parseFragment(text?.toString() ?? '').text?.trim() ?? '';

  Future<List<BlackboardGrade>> grades(String course) async {
    final version = _version;
    final user = await client.getMe();
    _check(version);
    final columns = _rows((await client.getGradebookColumns(course, allPages: true))['results']);
    _check(version);
    final byId = await _marksByColumn(course, user['id'] as String);
    _check(version);
    return [for (final col in columns) _grade(course, col, byId[col['id']])];
  }

  Future<Map<Object?, Map<String, dynamic>>> _marksByColumn(String course, String userId) async => {
        for (final row in _rows(
          (await client.getMyGrades(course, userId, allPages: true))['results'],
        ))
          row['columnId']: row,
      };

  Uri myGradesUrl(String course) => web('/webapps/bb-mygrades-BBLEARN/myGrades', {
        'course_id': course,
        'stream_name': 'mygrades',
      });

  Future<BlackboardReceiptPage> submissionReceipts(String course) async {
    unawaited(accountChanged());
    final version = _version;
    final stream = myGradesUrl(course);
    final grades = html.parse(await client.getWebHtml(stream.toString()));
    _check(version);
    final link = grades.querySelector('#submissionReceipts a[href]');
    final count = int.tryParse(link?.text.trim() ?? '');
    if (count == null || count < 0) throw CampusRequestException.invalid;
    if (count == 0) return const BlackboardReceiptPage(0, []);
    final url = stream.resolve(link!.attributes['href']!);
    if (url.userInfo.isNotEmpty ||
        !url.isScheme('https') ||
        url.origin != stream.origin ||
        url.path != '/webapps/gradebook/do/instructor/viewAttemptReceipts' ||
        url.queryParameters['course_id'] != course ||
        (url.queryParameters['user_id'] ?? '').isEmpty ||
        (url.queryParameters['is_stream'] ?? '').isEmpty) {
      throw CampusRequestException.invalid;
    }
    final detail = html.parse(await client.getWebHtml(url.toString()));
    _check(version);
    final table = detail.querySelector('table#listContainer_datatable');
    if (table == null) throw CampusRequestException.invalid;
    final headings = table.querySelectorAll('thead th').map((h) => h.text.trim()).toList();
    final indexes = [
      for (final alternatives in const [
        ['确认编号', 'Confirmation Number'],
        ['课程作业', 'Coursework'],
        ['日期', 'Date'],
        ['提交', 'Submission'],
        ['大小', 'Size'],
      ])
        headings.indexWhere(alternatives.contains),
    ];
    if (indexes.contains(-1)) throw CampusRequestException.invalid;
    final receipts = <BlackboardReceipt>[];
    for (final row in table.querySelectorAll('tbody > tr')) {
      final cells = row.children;
      if (cells.length != headings.length) continue;
      final number = cells[indexes[0]].text.trim();
      final assignment = cells[indexes[1]].text.trim();
      if (number.isEmpty || assignment.isEmpty) continue;
      receipts.add(
        BlackboardReceipt(
          number,
          assignment,
          cells[indexes[2]].text.trim(),
          cells[indexes[3]].text.trim(),
          cells[indexes[4]].text.trim(),
        ),
      );
    }
    if (receipts.isEmpty) throw CampusRequestException.invalid;
    return BlackboardReceiptPage(count, receipts);
  }

  BlackboardGrade _grade(String course, Map<String, dynamic> col, Map<String, dynamic>? mark) {
    final display = mark?['displayGrade'] as Map?;
    return BlackboardGrade(
      col['id'] as String,
      (col['displayName'] ?? col['name'] ?? '').toString(),
      (display?['text'] ?? display?['score'] ?? mark?['score'] ?? mark?['text'] ?? '').toString(),
      ((col['score'] as Map?)?['possible'] ?? '').toString(),
      (mark?['status'] ?? '').toString(),
      mark?['id'] == null
          ? null
          : web('/webapps/gradebook/do/student/viewAttempts', {
              'method': 'list',
              'course_id': course,
              'outcome_definition_id': col['id'] as String,
              'outcome_id': mark!['id'] as String,
            }),
    );
  }

  Future<List<BlackboardGroup>> groups(String course) async => [
        for (final row in _rows((await client.getCourseGroups(course, allPages: true))['results']))
          BlackboardGroup(row['name'] as String? ?? '', _plain(row['description'])),
      ];

  static String _announcementText(dom.Element? root) {
    if (root == null) return '';
    final fragment = html.parseFragment(root.innerHtml);
    for (final element in fragment.querySelectorAll('script, style')) {
      element.remove();
    }
    for (final element in fragment.querySelectorAll(
      'p, div, li, br, h1, h2, h3, h4, h5, h6, tr',
    )) {
      element.nodes.add(dom.Text('\n'));
    }
    return (fragment.text ?? '')
        .replaceAll(RegExp(r'[ \t]*\n[ \t]*'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  static List<BlackboardAnnouncement> parseAnnouncements(String source) {
    final doc = html.parse(source);
    final items = doc.querySelectorAll(
      '#announcementList > li, li.announcement, .announcementInfo, article.announcement',
    );
    return [
      for (final item
          in items.where((item) => !items.any((other) => other != item && other.contains(item))))
        if (item.querySelector('h3,h2,.announcementTitle') case final heading?)
          BlackboardAnnouncement(
            heading.text.trim(),
            _announcementText(
              item.querySelector('.vtbegenerated,.announcementBody,.details'),
            ),
          ),
    ];
  }

  Future<List<BlackboardAnnouncement>> announcements([String? course]) async {
    final version = _version;
    final items = parseAnnouncements(
      await client.getWebHtml(
        '/webapps/blackboard/execute/announcement',
        query: {
          'method': 'search',
          'context': course == null ? 'mybb' : 'course_entry',
          'handle': course == null ? 'my_announcements' : 'announcements_entry',
          if (course != null) ...{'course_id': course, 'mode': 'view'},
        },
      ),
    );
    _check(version);
    if (course == null) {
      cachedAnnouncements = [
        for (final a in items)
          BlackboardAnnouncement(a.title, a.text.length > 180 ? a.text.substring(0, 180) : a.text),
      ];
      await _save();
    }
    _check(version);
    return items;
  }

  static DateTime? _deadlineTime(Object? raw) {
    if (raw is num) {
      return DateTime.fromMillisecondsSinceEpoch(raw > 1e12 ? raw.toInt() : raw.toInt() * 1000);
    }
    if (raw is! String || raw.trim().isEmpty) return null;
    final time = raw.trim().replaceFirst(' ', 'T');
    return DateTime.tryParse(
      RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(time) ? time : '$time+08:00',
    )?.toLocal();
  }

  Future<Map<String, String>?> _deadlineStatuses(String course) async {
    try {
      final page = html.parse(await client.getWebHtml(myGradesUrl(course).toString()));
      final grades = page.querySelector('#streamDetailMainBodyRight');
      if (grades == null) return null;
      return {
        // My Grades uses the numeric part of the REST gradebook column ID.
        for (final row in grades.querySelectorAll('.sortable_item_row[id]'))
          if (row.querySelector('.gradeStatus img[src*="needs_grading.png"]') != null)
            '_${row.id}_1': 'Submitted'
          else if (row.classes.contains('graded_item_row'))
            '_${row.id}_1': 'Graded',
      };
    } on CampusRequestException catch (e) {
      switch (e.kind) {
        case CampusErrorKind.notLoggedIn:
        case CampusErrorKind.idsNotBound:
        case CampusErrorKind.sessionExpired:
          rethrow;
        default:
          return null;
      }
    }
  }

  static String? _deadlineScore(Map<String, dynamic> column, Map<String, dynamic>? mark) {
    if (mark == null || (mark['status'] != 'Graded' && mark['status'] != 'Posted')) return null;
    final display = mark['displayGrade'];
    final text = (display is Map ? display['text'] : null) ?? mark['text'];
    final label = text is String ? text.trim() : null;
    final validLabel = label != null && label.isNotEmpty && label != '-' ? label : null;
    final points = (display is Map ? display['score'] : null) ?? mark['score'];
    if (points is num) {
      final columnScore = column['score'];
      final possible = (display is Map ? display['possible'] : null) ??
          (columnScore is Map ? columnScore['possible'] : null);
      final earned = _formatPoints(points);
      if (possible is num && possible > 0) {
        return '$earned / ${_formatPoints(possible)}';
      }
      if (display is Map &&
          display['scaleType'] is String &&
          display['scaleType'] != 'Score' &&
          validLabel != null) {
        return validLabel;
      }
      return earned;
    }
    return validLabel;
  }

  static String _formatPoints(num value) => value.toString().replaceFirst(RegExp(r'\.0$'), '');

  Future<List<Assignment>> deadlines() async {
    unawaited(accountChanged());
    final version = _version, now = DateTime.now();
    final staleCutoff = now.subtract(const Duration(days: 30));
    final events = await client.getCalendarEvents(
      now.subtract(const Duration(days: 14)),
      end: now.add(const Duration(days: 180)),
    );
    final result = <
        String,
        ({
          String title,
          String course,
          DateTime due,
          String status,
          String? url,
          BlackboardContentReference? blackboardContent,
        })>{};
    final calendarEntries = <(String, String, int), Set<String>>{};
    // A null value means the student's submission status could not be checked.
    final submissionStatuses = <String, String?>{};
    final scores = <String, String>{};
    for (final event in events) {
      final due = _deadlineTime(event['end'] ?? event['start']);
      if (due == null || due.isBefore(staleCutoff)) continue;
      final source = event['itemSourceId']?.toString() ?? '';
      final course = event['calendarName'] as String? ?? '';
      final title = event['title'] as String? ?? '';
      final seconds = due.millisecondsSinceEpoch ~/ 1000;
      final id = source.isNotEmpty ? source : "${event['calendarId'] ?? ''}:$title:$seconds";
      result[id] = (
        title: title,
        course: course,
        due: due,
        status: event['attemptable'] == true && now.isBefore(due) ? 'Open' : 'Closed',
        url: source.isEmpty
            ? null
            : client.session.origin
                .resolve(
                  '/webapps/calendar/launch/attempt/_blackboard.platform.gradebook2.GradableItem-${segment(source)}',
                )
                .toString(),
        blackboardContent: null,
      );
      (calendarEntries[(course, title, seconds)] ??= {}).add(id);
    }
    _check(version);
    final courseList = await courses();
    _check(version);
    Future<String>? studentIdFuture;
    Future<String> resolveStudentId() {
      final cached = _userId;
      if (cached != null) return Future.value(cached);
      return studentIdFuture ??= client.getMe().then((student) {
        final id = student['id'] as String;
        if (!_disposed && version == _version) _userId = id;
        return id;
      }).whenComplete(() => studentIdFuture = null);
    }
    final expiredTerms = <String>{};
    for (final term in _lastTermRows) {
      final id = term['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final available = (term['availability'] as Map?)?['available'];
      final end = _deadlineTime((term['duration'] as Map?)?['end']);
      if (available == 'No' || (end != null && end.isBefore(staleCutoff))) {
        expiredTerms.add(id);
      }
    }
    final activeCourses = <BlackboardCourse>[
      for (final course in courseList)
        if ((_courseTermIds[course.id] ?? '').isEmpty ||
            !expiredTerms.contains(_courseTermIds[course.id]))
          course,
    ];
    final courseNameCounts = <String, int>{};
    for (final course in activeCourses) {
      courseNameCounts.update(course.name, (count) => count + 1, ifAbsent: () => 1);
    }

    final fetchedByCourse = List<
        ({
          BlackboardCourse course,
          List<Map<String, dynamic>> columns,
          Map<String, String> fallbackIds,
          Map<String, String>? statuses,
          bool hasStatuses,
          Map<Object?, Map<String, dynamic>>? marks,
        })?>.filled(activeCourses.length, null);
    var nextCourseIndex = 0;
    var courseFailed = false;
    await Future.wait([
      for (var worker = 0;
          worker < 4 && worker < activeCourses.length;
          worker++)
        () async {
          while (!courseFailed && nextCourseIndex < activeCourses.length) {
            final idx = nextCourseIndex++;
            final course = activeCourses[idx];
            try {
              _check(version);
              final columns = _rows(
                (await client.getGradebookColumns(course.id, allPages: true))['results'],
              );
              _check(version);
              final deadlineColumns = <Map<String, dynamic>>[];
              final fallbackCandidates = <String, List<Map<String, dynamic>>>{};
              final directColumnIds = columns.map((col) => col['id'] as String).toSet();
              for (final col in columns) {
                final id = col['id'] as String;
                if (result.containsKey(id)) {
                  deadlineColumns.add(col);
                  continue;
                }
                final due = _deadlineTime((col['grading'] as Map?)?['due']);
                if (due == null || due.isBefore(staleCutoff)) continue;
                final title = (col['name'] ?? col['displayName'] ?? '').toString();
                final candidates = calendarEntries[(course.name, title, due.millisecondsSinceEpoch ~/ 1000)];
                if (candidates == null) {
                  deadlineColumns.add(col);
                } else if (candidates.length == 1 &&
                    courseNameCounts[course.name] == 1 &&
                    !directColumnIds.contains(candidates.single)) {
                  (fallbackCandidates[candidates.single] ??= []).add(col);
                }
              }
              final fallbackIds = <String, String>{};
              for (final MapEntry(key: calendarId, value: candidates) in fallbackCandidates.entries) {
                if (candidates.length != 1) continue;
                final column = candidates.single;
                fallbackIds[column['id'] as String] = calendarId;
                deadlineColumns.add(column);
              }
              final needsStatuses = deadlineColumns.isNotEmpty;
              final statuses = needsStatuses ? await _deadlineStatuses(course.id) : null;
              _check(version);
              Map<Object?, Map<String, dynamic>>? marks;
              if (statuses != null &&
                  deadlineColumns.any((col) => statuses[col['id']] == 'Graded')) {
                try {
                  final studentId = await resolveStudentId();
                  _check(version);
                  marks = await _marksByColumn(course.id, studentId);
                } on CampusRequestException catch (e) {
                  if (e.kind == CampusErrorKind.notLoggedIn ||
                      e.kind == CampusErrorKind.idsNotBound ||
                      e.kind == CampusErrorKind.sessionExpired) {
                    rethrow;
                  }
                  // My Grades already supplied the status and the deadline.
                }
                _check(version);
              }
              fetchedByCourse[idx] = (
                course: course,
                columns: deadlineColumns,
                fallbackIds: fallbackIds,
                statuses: statuses,
                hasStatuses: needsStatuses,
                marks: marks,
              );
            } on CampusRequestException catch (e) {
              if (e.kind == CampusErrorKind.forbidden ||
                  e.kind == CampusErrorKind.notFound) {
                continue;
              }
              courseFailed = true;
              rethrow;
            } catch (_) {
              courseFailed = true;
              rethrow;
            }
          }
        }(),
    ]);
    final failedScoreIds = <String>{};
    for (final fetched in fetchedByCourse) {
      if (fetched == null) continue;
      final (:course, :columns, :fallbackIds, :statuses, :hasStatuses, :marks) = fetched;
      for (final col in columns) {
        final columnId = col['id'] as String;
        final id = fallbackIds[columnId] ?? columnId;
        final due = _deadlineTime((col['grading'] as Map?)?['due']);
        final title = (col['name'] ?? col['displayName'] ?? '').toString();
        final content = col['contentId'] as String?;
        final reference = content == null || content.isEmpty
            ? null
            : (courseId: course.id, contentId: content);
        final calendarItem = result[id];
        if (calendarItem != null) {
          if (reference != null) {
            result[id] = (
              title: calendarItem.title,
              course: calendarItem.course,
              due: calendarItem.due,
              status: calendarItem.status,
              url: id == columnId
                  ? calendarItem.url
                  : assignmentUrl(course.id, reference.contentId).toString(),
              blackboardContent: reference,
            );
          }
        } else {
          if (due == null || due.isBefore(staleCutoff)) continue;
          result[id] = (
            title: title,
            course: course.name,
            due: due,
            status: now.isBefore(due) ? 'Open' : 'Closed',
            url: reference == null ? null : assignmentUrl(course.id, reference.contentId).toString(),
            blackboardContent: reference,
          );
        }
        if (hasStatuses) {
          if (statuses == null) {
            submissionStatuses[id] = null;
          } else if (statuses[columnId] case final status?) {
            submissionStatuses[id] = status;
            if (status == 'Graded') {
              if (marks == null) {
                failedScoreIds.add(id);
              } else if (_deadlineScore(col, marks[columnId]) case final score?) {
                scores[id] = score;
              }
            }
          }
        }
      }
    }
    _check(version);
    return [
      for (final MapEntry(key: id, value: item) in result.entries)
        Assignment(
          id: id,
          platform: 'blackboard',
          title: item.title,
          course: item.course,
          due: item.due,
          status: submissionStatuses.containsKey(id) ? submissionStatuses[id] : item.status,
          score: scores[id],
          scoreLookupFailed: failedScoreIds.contains(id),
          url: item.url,
          blackboardContent: item.blackboardContent,
        ),
    ];
  }
}
