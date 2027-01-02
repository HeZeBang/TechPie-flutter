import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../models/assignment.dart';
import '../../models/course.dart';
import '../../models/course_table.dart';
import '../../models/custom_course.dart';
import '../library_reservation_service.dart';
import 'ics_file_saver.dart';

class StructuredLocation {
  final String keyword;
  final String title;
  final double latitude;
  final double longitude;

  const StructuredLocation({
    required this.keyword,
    required this.title,
    required this.latitude,
    required this.longitude,
  });
}

class _CalendarEventData {
  final String name;
  final String description;
  final String uidSeed;
  final DateTime startDateTime;
  final DateTime endDateTime;
  final String location;
  final StructuredLocation? structuredLocation;

  const _CalendarEventData({
    required this.name,
    required this.description,
    required this.uidSeed,
    required this.startDateTime,
    required this.endDateTime,
    required this.location,
    required this.structuredLocation,
  });
}

class IcsExportService {
  static const List<StructuredLocation> _structuredLocations = [
    StructuredLocation(
      keyword: '信息学院',
      title: '上海科技大学信息科学与技术学院',
      latitude: 31.18043,
      longitude: 121.5907,
    ),
    StructuredLocation(
      keyword: '创管学院',
      title: '上海科技大学创业与管理学院',
      latitude: 31.17872,
      longitude: 121.59061,
    ),
    StructuredLocation(
      keyword: '生命学院',
      title: '上海科技大学生命科学与技术学院',
      latitude: 31.1818,
      longitude: 121.59018,
    ),
    StructuredLocation(
      keyword: '物质学院',
      title: '上海科技大学物质科学与技术学院',
      latitude: 31.17894,
      longitude: 121.58821,
    ),
    StructuredLocation(
      keyword: '教学中心',
      title: '上海科技大学教学中心',
      latitude: 31.17772,
      longitude: 121.59093,
    ),
    StructuredLocation(
      keyword: '创艺学院',
      title: '上海科技大学创意与艺术学院',
      latitude: 31.17887,
      longitude: 121.58887,
    ),
    StructuredLocation(
      keyword: '生医工学院',
      title: '上海科技大学生物医学工程学院',
      latitude: 31.17997,
      longitude: 121.59122,
    ),
  ];

  static const String _structuredLocationAddress = '上海市浦东新区中科路1号';
  static final _reservationClock = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$');

  String buildCalendar({
    required CourseTable table,
    required DateTime? termBegin,
    String calendarName = '课表',
    List<CustomCourse> customCourses = const [],
    List<ExamAssignment> exams = const [],
  }) =>
      _renderCalendar(
        _expandCalendarEvents(table, termBegin, customCourses, exams),
        calendarName: calendarName,
        productId: '-//TechPie//Schedule Export//CN',
      );

  String? buildLibraryReservationCalendar(
    LibraryReservationRecord record, {
    DateTime? now,
  }) {
    if (!record.canExportCalendar) return null;
    final start = _reservationClockOffset(record.startTime);
    final end = _reservationClockOffset(record.endTime, allowMidnightEnd: true);
    if (start == null || end == null || end <= start) return null;

    final utcNow = (now ?? DateTime.now()).toUtc();
    // UTC DateTimes hold Shanghai clock fields here so host DST rules cannot
    // change the values. The ICS properties supply the actual time zone.
    final campusNow = utcNow.add(const Duration(hours: 8));
    final dates = record.reservationDates.map((d) => d.trim()).toSet().toList()..sort();
    final firstDate = record.reservationDates.first.trim();
    final room = record.name.trim();
    final name = room.isEmpty ? '图书馆预约' : '图书馆预约 · $room';
    final location = room.isEmpty ? '上海科技大学图书馆' : '$room 上海科技大学图书馆';
    final signInLocation = record.signInLocation?.trim() ?? '';
    final typeLabel = record.typeLabel.trim();
    final events = <_CalendarEventData>[];
    for (final label in dates) {
      if (label.length != 10) continue;
      final date = DateTime.tryParse('${label}T00:00:00Z');
      if (date == null || !date.toIso8601String().startsWith('${label}T')) continue;
      final endTime = date.add(Duration(seconds: end));
      if (!endTime.isAfter(campusNow)) continue;
      final isFirstDay = label == firstDate;
      final needsSignIn = isFirstDay ? record.awaitsSignIn : record.canRemindOnLaterDays;
      final deadline = isFirstDay ? record.signInWindow.end : record.dailySignInDeadline;
      final descriptionLines = <String>[
        if (needsSignIn) ...[
          if (signInLocation.isNotEmpty) signInLocation,
          if (deadline != null && deadline.trim().isNotEmpty) '请在 ${deadline.trim()} 前签到',
        ],
        if (typeLabel.isNotEmpty) typeLabel,
      ];
      events.add(
        _CalendarEventData(
          name: name,
          description: descriptionLines.join('\n'),
          uidSeed: 'library-${record.id}-${_formatDateForUid(date)}',
          startDateTime: date.add(Duration(seconds: start)),
          endDateTime: endTime,
          location: location,
          structuredLocation: null,
        ),
      );
    }
    if (events.isEmpty) return null;
    return _renderCalendar(
      events,
      calendarName: '图书馆预约',
      productId: '-//TechPie//Library Reservation Export//CN',
      timestamp: utcNow,
    );
  }

  static int? _reservationClockOffset(
    String value, {
    bool allowMidnightEnd = false,
  }) {
    final match = _reservationClock.firstMatch(value.trim());
    if (match == null) return null;
    final hour = int.parse(match[1]!);
    final minute = int.parse(match[2]!);
    final second = int.parse(match[3] ?? '0');
    if (minute >= 60 || second >= 60) return null;
    if (hour == 24) {
      if (!allowMidnightEnd || minute != 0 || second != 0) return null;
      return 24 * 3600;
    }
    if (hour > 24) return null;
    return hour * 3600 + minute * 60 + second;
  }

  String _renderCalendar(
    Iterable<_CalendarEventData> events, {
    required String calendarName,
    required String productId,
    DateTime? timestamp,
  }) {
    final lines = <String>[
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:$productId',
      'CALSCALE:GREGORIAN',
      'METHOD:PUBLISH',
      'X-WR-CALNAME:${_escapeText(calendarName)}',
      'X-WR-TIMEZONE:Asia/Shanghai',
      'BEGIN:VTIMEZONE',
      'TZID:Asia/Shanghai',
      'BEGIN:STANDARD',
      'TZOFFSETFROM:+0800',
      'TZOFFSETTO:+0800',
      'TZNAME:CST',
      'DTSTART:19700101T000000',
      'END:STANDARD',
      'END:VTIMEZONE',
    ];

    for (final event in events) {
      lines.add('BEGIN:VEVENT');
      lines.add('UID:${_buildUid(event)}');
      lines.add(
        'DTSTAMP:${_formatUtcTimestamp(timestamp ?? DateTime.now().toUtc())}',
      );
      lines.add(
        'DTSTART;TZID=Asia/Shanghai:${_formatDateTimeForIcs(event.startDateTime)}',
      );
      lines.add(
        'DTEND;TZID=Asia/Shanghai:${_formatDateTimeForIcs(event.endDateTime)}',
      );
      lines.add('SUMMARY:${_escapeText(event.name)}');
      lines.add('LOCATION-TYPE:SCHOOL');
      lines.add('LOCATION:${_escapeText(event.location)}');
      final structuredLocation = event.structuredLocation;
      if (structuredLocation != null) {
        lines.add(
          'GEO:${structuredLocation.latitude};${structuredLocation.longitude}',
        );
        lines.add(
          'X-APPLE-STRUCTURED-LOCATION;VALUE=URI;X-ADDRESS="${_escapeAppleText(_structuredLocationAddress)}";X-APPLE-RADIUS=200;X-TITLE="${_escapeAppleText(structuredLocation.title)}":geo:${structuredLocation.latitude},${structuredLocation.longitude}',
        );
      }
      if (event.description.trim().isNotEmpty) {
        lines.add('DESCRIPTION:${_escapeText(event.description)}');
      }
      lines.add('SEQUENCE:0');
      lines.add('END:VEVENT');
    }

    lines.add('END:VCALENDAR');
    final buffer = StringBuffer();
    for (final line in lines) {
      _writeFoldedLine(buffer, line);
    }
    return buffer.toString();
  }

  Future<SavedIcsFile> saveCalendar({
    required CourseTable table,
    required DateTime? termBegin,
    required String fileName,
    required IcsSaveLocation location,
    String calendarName = 'Course Table',
    List<CustomCourse> customCourses = const [],
    List<ExamAssignment> exams = const [],
  }) async {
    final content = await compute(_buildCalendarInBackground, {
      'table': table.toJson(),
      'termBegin': termBegin?.toIso8601String(),
      'calendarName': calendarName,
      'customCourses': customCourses.map((c) => c.toJson()).toList(),
      'exams': exams.map((exam) => exam.toJson()).toList(),
    });
    return saveIcsFile(fileName, content, location: location);
  }

  Future<List<Map<String, Object?>>> buildCalendarEventPayloads({
    required CourseTable table,
    required DateTime? termBegin,
    List<CustomCourse> customCourses = const [],
    List<ExamAssignment> exams = const [],
  }) {
    return compute(_buildCalendarEventPayloadsInBackground, {
      'table': table.toJson(),
      'termBegin': termBegin?.toIso8601String(),
      'customCourses': customCourses.map((c) => c.toJson()).toList(),
      'exams': exams.map((exam) => exam.toJson()).toList(),
    });
  }

  StructuredLocation? _findStructuredLocation(String classroom) {
    for (final candidate in _structuredLocations) {
      if (classroom.contains(candidate.keyword)) {
        return candidate;
      }
    }
    return null;
  }

  static String _buildUid(_CalendarEventData event) {
    final seed = event.uidSeed;
    final id = seed.startsWith('course-')
        ? sha256.convert(utf8.encode(seed)).toString()
        : Uri.encodeComponent(seed);
    return '$id@techpie';
  }

  Iterable<_CalendarEventData> _expandCalendarEvents(
    CourseTable table,
    DateTime? termBegin,
    List<CustomCourse> customCourses,
    List<ExamAssignment> exams,
  ) sync* {
    final mondayOfWeekOne = termBegin == null
        ? null
        : DateTime.utc(
            termBegin.year,
            termBegin.month,
            termBegin.day - termBegin.weekday + 1,
          );
    final periods = table.periods.map((p) => p.toPeriod()).toList();

    DateTime dateFor(int week, int day) =>
        mondayOfWeekOne!.add(Duration(days: (week - 1) * 7 + day - 1));

    for (final course in table.courses) {
      final classroom = course.classroom.trim();
      final location = classroom.isEmpty ? '上海科技大学' : '$classroom 上海科技大学';
      final dated = course.dates;
      for (final entry in course.times.entries) {
        if (entry.value.isEmpty) continue;
        final meetings = <DateTime>[
          if (dated != null)
            for (final date in dated)
              if (date.weekday == entry.key) date,
          if (dated == null && mondayOfWeekOne != null)
            for (final week in course.activeWeeks) dateFor(week, entry.key),
        ];
        for (final clock in _courseMeetingTimes(entry.value, course.clockTime)) {
          final times = clock.clockRange(periods);
          if (times == null) continue;
          for (final date in meetings) {
            final timing = clock is PeriodCourseTime && dated == null
                ? [clock.startPeriod, clock.endPeriod]
                : [times.$1, times.$2];
            final identity = [_formatDateForUid(date), course.name, classroom, ...timing];
            yield _CalendarEventData(
              name: course.name,
              description: course.teachers,
              uidSeed: 'course-${jsonEncode(identity)}',
              startDateTime: _combineDateAndTime(date, times.$1),
              endDateTime: _combineDateAndTime(date, times.$2),
              location: location,
              structuredLocation: _findStructuredLocation(classroom),
            );
          }
        }
      }
    }

    for (final custom in customCourses) {
      final times = custom.time.clockRange(periods);
      if (times == null) continue;
      final date = custom.date;
      final dates = [
        if (date != null && (termBegin == null || teachingWeekOf(date, termBegin) != null)) date,
        if (date == null && mondayOfWeekOne != null)
          for (final week in custom.weeks)
            for (final day in custom.effectiveWeekdays) dateFor(week, day),
      ];
      final classroom = custom.location.trim();
      for (final classDate in dates) {
        yield _CalendarEventData(
          name: custom.name,
          description: custom.teachers,
          uidSeed: 'custom-${custom.id}-${_formatDateForUid(classDate)}',
          startDateTime: _combineDateAndTime(classDate, times.$1),
          endDateTime: _combineDateAndTime(classDate, times.$2),
          location: classroom.isEmpty ? '上海科技大学' : '$classroom 上海科技大学',
          structuredLocation: _findStructuredLocation(classroom),
        );
      }
    }

    for (final exam in exams) {
      final legacyEnd = exam.lateDue;
      final wall = exam.shanghaiWallTimes;
      // A legacy cache has only the saved instant. Its original timezone cannot be recovered.
      final start = wall?.start ?? exam.due.toUtc().add(_shanghaiOffset);
      final end = wall?.end ?? legacyEnd?.toUtc().add(_shanghaiOffset);
      if (end == null || !end.isAfter(start)) continue;
      final classroom = exam.location.trim();
      final examDesc = <String>[
        if (exam.course.trim().isNotEmpty) exam.course.trim(),
        if (exam.batchName.trim().isNotEmpty &&
            !exam.course.contains(exam.batchName.trim()))
          exam.batchName.trim(),
      ].join(' · ');
      yield _CalendarEventData(
        name: exam.title,
        description: examDesc,
        uidSeed: 'exam-${exam.id}',
        startDateTime: start,
        endDateTime: end,
        location: classroom.isEmpty ? '上海科技大学' : '$classroom 上海科技大学',
        structuredLocation: _findStructuredLocation(classroom),
      );
    }
  }

  String _formatDateTimeForIcs(DateTime dateTime) {
    return '${dateTime.year.toString().padLeft(4, '0')}'
        '${dateTime.month.toString().padLeft(2, '0')}'
        '${dateTime.day.toString().padLeft(2, '0')}'
        'T'
        '${dateTime.hour.toString().padLeft(2, '0')}'
        '${dateTime.minute.toString().padLeft(2, '0')}'
        '${dateTime.second.toString().padLeft(2, '0')}';
  }

  String _formatUtcTimestamp(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}'
        '${date.month.toString().padLeft(2, '0')}'
        '${date.day.toString().padLeft(2, '0')}'
        'T'
        '${date.hour.toString().padLeft(2, '0')}'
        '${date.minute.toString().padLeft(2, '0')}'
        '${date.second.toString().padLeft(2, '0')}Z';
  }

  void _writeFoldedLine(StringBuffer buffer, String line) {
    if (utf8.encode(line).length <= 75) {
      buffer
        ..write(line)
        ..write('\r\n');
      return;
    }
    var segment = StringBuffer();
    var octets = 0;
    var limit = 75;
    var first = true;
    for (final rune in line.runes) {
      final ch = String.fromCharCode(rune);
      final chOctets = utf8.encode(ch).length;
      if (octets > 0 && octets + chOctets > limit) {
        if (!first) buffer.write(' ');
        buffer
          ..write(segment)
          ..write('\r\n');
        segment = StringBuffer();
        octets = 0;
        first = false;
        limit = 74;
      }
      segment.write(ch);
      octets += chOctets;
    }
    if (octets > 0) {
      if (!first) buffer.write(' ');
      buffer
        ..write(segment)
        ..write('\r\n');
    }
  }

  String _escapeText(String value) {
    return value
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(r'\', r'\\')
        .replaceAll(';', r'\;')
        .replaceAll(',', r'\,')
        .replaceAll('\n', r'\n');
  }

  String _escapeAppleText(String value) {
    return value
        .replaceAll('\r\n', ' ')
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ')
        .replaceAll('"', '');
  }
}

String _formatDateForUid(DateTime date) => '${date.year.toString().padLeft(4, '0')}'
    '${date.month.toString().padLeft(2, '0')}'
    '${date.day.toString().padLeft(2, '0')}';

List<CustomCourse> _customCoursesFromPayload(Map<String, Object?> payload) =>
    ((payload['customCourses'] as List?) ?? const [])
        .map((e) => CustomCourse.fromJson((e as Map).cast<String, dynamic>()))
        .toList();

List<ExamAssignment> _examsFromPayload(Map<String, Object?> payload) =>
    ((payload['exams'] as List?) ?? const [])
        .map((e) => Assignment.fromJson((e as Map).cast<String, dynamic>()))
        .whereType<ExamAssignment>()
        .toList();

String _buildCalendarInBackground(Map<String, Object?> payload) {
  final table = CourseTable.fromJson(
    (payload['table'] as Map<Object?, Object?>).cast<String, dynamic>(),
  );
  final termBegin = DateTime.tryParse(payload['termBegin'] as String? ?? '');
  final calendarName = payload['calendarName'] as String? ?? '课表';

  return IcsExportService().buildCalendar(
    table: table,
    termBegin: termBegin,
    calendarName: calendarName,
    customCourses: _customCoursesFromPayload(payload),
    exams: _examsFromPayload(payload),
  );
}

List<Map<String, Object?>> _buildCalendarEventPayloadsInBackground(
  Map<String, Object?> payload,
) {
  final table = CourseTable.fromJson(
    (payload['table'] as Map<Object?, Object?>).cast<String, dynamic>(),
  );
  final termBegin = DateTime.tryParse(payload['termBegin'] as String? ?? '');
  final service = IcsExportService();
  final customCourses = _customCoursesFromPayload(payload);
  final exams = _examsFromPayload(payload);
  return service._expandCalendarEvents(table, termBegin, customCourses, exams).map((event) {
    final payload = <String, Object?>{
      'id': IcsExportService._buildUid(event),
      'title': event.name,
      'location': event.location,
      'notes': event.description.trim(),
      'startMillis': _shanghaiInstant(event.startDateTime).millisecondsSinceEpoch,
      'endMillis': _shanghaiInstant(event.endDateTime).millisecondsSinceEpoch,
    };
    final structuredLocation = event.structuredLocation;
    if (structuredLocation != null) {
      payload.addAll({
        'structuredLocationTitle': event.location,
        'structuredLocationAddress':
            '${structuredLocation.title} ${IcsExportService._structuredLocationAddress}',
        'structuredLocationLatitude': structuredLocation.latitude,
        'structuredLocationLongitude': structuredLocation.longitude,
      });
    }
    return payload;
  }).toList(growable: false);
}

/// Split one day's period numbers at gaps, keeping consecutive lessons together.
Iterable<CourseTime> _courseMeetingTimes(List<int> indices, ClockCourseTime? clock) sync* {
  if (indices.isEmpty) return;
  // Explicit times describe one meeting regardless of its grid placement.
  if (clock != null) {
    yield clock;
    return;
  }
  final sorted = indices.toSet().toList()..sort();
  var start = sorted.first;
  var end = start;
  for (final period in sorted.skip(1)) {
    if (period != end + 1) {
      yield PeriodCourseTime(startPeriod: start, endPeriod: end);
      start = period;
    }
    end = period;
  }
  yield PeriodCourseTime(startPeriod: start, endPeriod: end);
}

DateTime _combineDateAndTime(DateTime date, String hhmm) {
  final parts = hhmm.split(':');
  final hour = parts.isNotEmpty ? int.tryParse(parts[0]) ?? 0 : 0;
  final minute = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
  // Store wall-clock components independent of the device's daylight saving rules.
  return DateTime.utc(date.year, date.month, date.day, hour, minute);
}

const _shanghaiOffset = Duration(hours: 8);

DateTime _shanghaiInstant(DateTime wallTime) => DateTime.utc(
      wallTime.year,
      wallTime.month,
      wallTime.day,
      wallTime.hour,
      wallTime.minute,
      wallTime.second,
    ).subtract(_shanghaiOffset);
