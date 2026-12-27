import 'elrc_client.dart';
import 'elrc_history.dart';
import 'elrc_study.dart';

/// Campus deployments supply their own read-only routes at build time.
/// No host, cookies, user identifiers or media links belong in these values.
class ElrcMaterialSource {
  ElrcMaterialSource(
    this.client, {
    this.routes = const {
      ElrcStudyKind.summary: String.fromEnvironment('ELRC_SUMMARY'),
      ElrcStudyKind.knowledge: String.fromEnvironment('ELRC_KNOWLEDGE'),
      ElrcStudyKind.voice: String.fromEnvironment('ELRC_VOICE'),
      ElrcStudyKind.ppt: String.fromEnvironment('ELRC_PPT'),
    },
    this.speechType = const String.fromEnvironment('ELRC_SPEECH_TYPE'),
  });
  final ElrcClient client;
  final Map<ElrcStudyKind, String> routes;
  final String speechType;
  final _ids = <String, Map<String, String>>{};

  Future<Object?> fetch(ElrcCourse c, ElrcLesson l, ElrcStudyKind kind, String source) async {
    final path = routes[kind];
    if (path == null || path.isEmpty || (kind == ElrcStudyKind.voice && speechType.isEmpty)) {
      throw const ElrcStudyUnavailable();
    }
    if (c.courseId != l.courseId) throw const ElrcException('课次与课程不匹配');
    final key = lessonKey(c, l);
    final cameras = _ids[key] ??= await client.studyCameras(c, l);
    final preferred = kind == ElrcStudyKind.ppt ? '屏幕画面' : '全景画面';
    final candidates = source.isEmpty
        ? [
            ...cameras.keys.where((id) => cameras[id] == preferred),
            ...cameras.keys.where((id) => cameras[id] != preferred),
          ]
        : cameras.keys.where((id) => cameras[id] == source);
    if (candidates.isEmpty) {
      _ids.remove(key);
      throw const ElrcException('本节没有所选资料机位，请在录播设置中改为自动');
    }
    Object? failure;
    for (final id in candidates) {
      try {
        final item = await _resource(c, path, id, kind);
        if (ElrcStudyData.empty.withResource(kind, item).hasMaterial) return item;
      } on ElrcException catch (e) {
        if (e.needsLogin || e.issue != null) {
          _ids.remove(key);
          rethrow;
        }
        failure = e;
      } on FormatException catch (e) {
        // One camera may still be processing while the others are ready.
        failure = e;
      }
    }
    if (failure != null) {
      _ids.remove(key);
      throw failure;
    }
    return null;
  }

  Future<Object?> _resource(ElrcCourse c, String path, String id, ElrcStudyKind kind) async {
    switch (kind) {
      case ElrcStudyKind.summary:
        return client.readMaterial(c, path, query: {'videoId': id});
      case ElrcStudyKind.knowledge:
        return client.readMaterial(c, path, query: {'contentId': id, 'isGetCut': 'true'});
      case ElrcStudyKind.voice:
        final value =
            await client.readMaterial(c, path, body: {'contentid': id, 'metadataType': speechType});
        if (value == null) return null;
        if (value case {'data': final List<Object?> rows}) {
          return rows
              .whereType<Map<String, dynamic>>()
              .where((row) => row['type'] == speechType)
              .firstOrNull;
        }
        throw const FormatException('语音文本格式异常');
      case ElrcStudyKind.ppt:
        final slides = <Object?>[];
        for (var page = 1; page <= 100; page++) {
          final value = await client
              .readMaterial(c, path, query: {'page': '$page', 'size': '100', 'contentId': id});
          if (value == null) return slides;
          if (value case {'data': final List<Object?> rows}) {
            slides.addAll(rows);
            final total = int.tryParse('${(value as Map)['pageTotal']}') ?? 1;
            if (page >= total || rows.isEmpty) return slides;
          } else {
            throw const FormatException('课件格式异常');
          }
        }
        throw const ElrcException('课件页数异常');
    }
  }
}
