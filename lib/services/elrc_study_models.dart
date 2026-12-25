import 'dart:typed_data';

import 'elrc_client.dart';

enum ElrcStudyKind { summary, knowledge, voice, ppt }

/// An empty source means automatic selection. A null result means the school
/// returned no material. Authentication and transport errors must throw.
typedef ElrcStudyFetch = Future<Object?> Function(
  ElrcCourse course,
  ElrcLesson lesson,
  ElrcStudyKind kind,
  String source,
);

typedef ElrcSlideImage = Future<Uint8List?> Function(Uri uri);

class ElrcStudyUnavailable implements Exception {
  const ElrcStudyUnavailable();
}

String _text(Object? value) => value is String ? value.trim() : '';

Map<String, dynamic> _map(Object? value) {
  if (value == null) return const {};
  if (value is Map<String, dynamic>) return value;
  throw const FormatException();
}

Iterable<Object?> _list(Object? value) {
  if (value == null) return const [];
  if (value is List<Object?>) return value;
  throw const FormatException();
}

num? _number(Object? value) {
  final number = value is num ? value : num.tryParse(_text(value));
  return number != null && number.isFinite && number >= 0 ? number : null;
}

// The site uses 100 ns video ticks, but slide frame numbers use 25 fps.
Duration? _time(Object? value, {bool frames = false}) {
  final ticks = _number(value);
  if (ticks == null) return null;
  final micros = frames ? ticks * 40000 : ticks / 10;
  if (micros > const Duration(days: 7).inMicroseconds) return null;
  return Duration(microseconds: micros.round());
}

String studyClock(Duration time) {
  String pad(int n) => n.toString().padLeft(2, '0');
  final hours = time.inHours > 0 ? '${time.inHours}:' : '';
  return '$hours${pad(time.inMinutes % 60)}:${pad(time.inSeconds % 60)}';
}

abstract interface class ElrcTimed {
  Duration get time;
}

/// Resolves the latest entry at or before [position], including equal times.
int studyIndexAt(List<ElrcTimed> entries, Duration position) {
  var low = 0;
  var high = entries.length;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    if (entries[mid].time <= position) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  return low - 1;
}

int _byTime(ElrcTimed a, ElrcTimed b) => a.time.compareTo(b.time);

class ElrcStudyMark implements ElrcTimed {
  const ElrcStudyMark({
    required this.time,
    required this.title,
    this.text = '',
    this.subpoint = false,
    this.children = const [],
  });

  @override
  final Duration time;
  final String title;
  final String text;
  final bool subpoint;
  final List<ElrcStudyMark> children;

  bool matches(String query) =>
      title.toLowerCase().contains(query) || text.toLowerCase().contains(query);

  static List<ElrcStudyMark> _parse(Object? value, {bool child = false}) {
    final result = <ElrcStudyMark>[];
    for (final row in _list(value).whereType<Map<String, dynamic>>()) {
      final time = _time(row['inPoint']);
      if (time == null) continue;
      final title = _text(row[child ? 'title' : 'chapterTitle']);
      final text = _text(child ? row['content'] ?? row['description'] : row['chapterContent']);
      final points = child ? const <ElrcStudyMark>[] : _parse(row['knowledgePoints'], child: true);
      if (title.isEmpty && text.isEmpty && points.isEmpty) continue;
      result.add(
        ElrcStudyMark(
          time: time,
          title: title.isEmpty ? '知识要点' : title,
          text: text,
          subpoint: child,
          children: points,
        ),
      );
    }
    return result..sort(_byTime);
  }

  Map<String, Object> _json() => {
        'inPoint': time.inMicroseconds * 10,
        if (subpoint) ...{
          'title': title,
          'content': text,
        } else ...{
          'chapterTitle': title,
          'chapterContent': text,
          'knowledgePoints': children.map((p) => p._json()).toList(),
        },
      };
}

class ElrcSpeech implements ElrcTimed {
  const ElrcSpeech(this.time, this.end, this.lines);
  @override
  final Duration time;
  final Duration end;
  final Map<String, String> lines;

  String line(String language) => switch (language) {
        'off' => '',
        'both' => [lines['source'], lines['en']].whereType<String>().toSet().join('\n'),
        _ => lines[language] ?? '',
      };

  static List<ElrcSpeech> _parse(Object? value) {
    final result = <ElrcSpeech>[];
    for (final row in _list(value).whereType<Map<String, dynamic>>()) {
      if (row['delete'] == true || row['delete'] == 1) continue;
      final start = _time(row['_in']);
      final end = _time(row['_out']);
      if (start == null || end == null || end <= start) continue;
      final lines = <String, String>{
        'source': _text(row['text']),
        'en': _text(row['text_en']),
      };
      for (final entry in _map(row['textLanguage']).entries) {
        if (!entry.key.startsWith('text_')) continue;
        final code = entry.key.substring(5);
        final text = _text(entry.value);
        if (text.isNotEmpty && code.isNotEmpty && code != 'off' && code != 'both') {
          lines[code] = text;
        }
      }
      lines.removeWhere((_, line) => line.isEmpty);
      if (lines.isNotEmpty) result.add(ElrcSpeech(start, end, lines));
    }
    return result..sort(_byTime);
  }

  Map<String, Object> _json() => {
        '_in': time.inMicroseconds * 10,
        '_out': end.inMicroseconds * 10,
        'textLanguage': {for (final line in lines.entries) 'text_${line.key}': line.value},
      };
}

class ElrcSlide implements ElrcTimed {
  const ElrcSlide(this.time, this.description, this.ocr, this.image);
  @override
  final Duration time;
  final String description;
  final String ocr;

  /// Temporary signed addresses stay in memory and never enter saved data.
  final Uri? image;

  static List<ElrcSlide> _parse(Object? value) {
    final result = <ElrcSlide>[];
    for (final row in _list(value).whereType<Map<String, dynamic>>()) {
      final time = _time(row['keyFrameNo'], frames: true) ?? _time(row['inPoint']);
      if (time == null) continue;
      final path = _text(row['filePath']);
      result.add(
        ElrcSlide(
          time,
          _text(row['description']),
          _text(row['ocr']),
          path.isEmpty ? null : Uri.tryParse(path),
        ),
      );
    }
    return result..sort(_byTime);
  }

  Map<String, Object> _json() => {
        'inPoint': time.inMicroseconds * 10,
        'description': description,
        'ocr': ocr,
      };
}

class ElrcBookmark implements ElrcTimed {
  const ElrcBookmark(this.time, this.note);
  @override
  final Duration time;
  final String note;
}

class ElrcStudyData {
  ElrcStudyData._({
    this.summary = '',
    this.keywords = const [],
    this.chapters = const [],
    this.speech = const [],
    this.slides = const [],
    this.languages = _defaults,
    this.loaded = const {},
  });

  static const _defaults = {'off': '关闭', 'source': '原文', 'en': '英文', 'both': '双语'};
  static final empty = ElrcStudyData._();

  final String summary;
  final List<String> keywords;
  final List<ElrcStudyMark> chapters;
  final List<ElrcSpeech> speech;
  final List<ElrcSlide> slides;
  final Map<String, String> languages;
  final Set<ElrcStudyKind> loaded;
  bool get complete => loaded.length == ElrcStudyKind.values.length;
  bool get hasMaterial =>
      summary.isNotEmpty ||
      keywords.isNotEmpty ||
      chapters.isNotEmpty ||
      speech.isNotEmpty ||
      slides.isNotEmpty;

  late final List<ElrcStudyMark> marks = [
    for (final chapter in chapters) ...[chapter, ...chapter.children],
  ]..sort((a, b) {
      final delta = _byTime(a, b);
      if (delta != 0 || a.subpoint == b.subpoint) return delta;
      return a.subpoint ? 1 : -1;
    });

  ElrcStudyMark? markAt(Duration position) {
    final i = studyIndexAt(marks, position);
    return i < 0 ? null : marks[i];
  }

  String captionAt(Duration position, String language) {
    if (language == 'off') return '';
    final i = studyIndexAt(speech, position);
    return i >= 0 && position < speech[i].end ? speech[i].line(language) : '';
  }

  ElrcStudyData withResource(ElrcStudyKind kind, Object? value) {
    final overview = kind == ElrcStudyKind.summary ? _map(value) : null;
    final voice = kind == ElrcStudyKind.voice ? _map(value) : null;
    final cues = voice == null ? speech : ElrcSpeech._parse(voice['metadata']);
    final options = voice == null
        ? languages
        : {
            ..._defaults,
            for (final item in _list(voice['languageList']).whereType<Map<String, dynamic>>())
              for (final label in item.entries)
                if (!_defaults.containsKey(label.key) && _text(label.value).isNotEmpty)
                  label.key: _text(label.value),
          };
    if (voice != null) {
      for (final cue in cues) {
        for (final code in cue.lines.keys) {
          options.putIfAbsent(code, () => code);
        }
      }
    }
    return ElrcStudyData._(
      summary: overview == null ? summary : _text(overview['description']),
      keywords: overview == null ? keywords : _keywords(overview['keyword']),
      chapters: kind == ElrcStudyKind.knowledge ? ElrcStudyMark._parse(value) : chapters,
      speech: cues,
      slides: kind == ElrcStudyKind.ppt ? ElrcSlide._parse(value) : slides,
      languages: options,
      loaded: {...loaded, kind},
    );
  }

  static List<String> _keywords(Object? value) {
    if (value is String) {
      return value
          .split(RegExp('[,，、;；]'))
          .map((v) => v.trim())
          .where((v) => v.isNotEmpty)
          .toList();
    }
    return _list(value)
        .map((v) => v is Map<String, dynamic> ? _text(v['name'] ?? v['keyword']) : _text(v))
        .where((v) => v.isNotEmpty)
        .toSet()
        .toList();
  }

  Map<String, Object> toCache() => {
        for (final kind in loaded)
          kind.name: switch (kind) {
            ElrcStudyKind.summary => {'description': summary, 'keyword': keywords},
            ElrcStudyKind.knowledge => chapters.map((m) => m._json()).toList(),
            ElrcStudyKind.voice => {
                'languageList': [languages],
                'metadata': speech.map((c) => c._json()).toList(),
              },
            ElrcStudyKind.ppt => slides.map((s) => s._json()).toList(),
          },
      };

  factory ElrcStudyData.fromCache(Map<String, dynamic> value) {
    var data = empty;
    for (final kind in ElrcStudyKind.values) {
      if (value.containsKey(kind.name)) data = data.withResource(kind, value[kind.name]);
    }
    return data;
  }
}
