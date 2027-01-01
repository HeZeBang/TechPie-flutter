import 'elrc_client.dart';
import 'elrc_study.dart';

class ElrcMaterialSource {
  ElrcMaterialSource(this.client);

  static const _summary = '/learn/v1/homepage/course/keywordAndAbstract';
  static const _knowledge = '/rman/v1/intelligent/select/knowledge/summary';
  static const _voice = '/rman/v1/smart/voice/select';
  static const _ppt = '/rman/v1/entity/file/screenshot';
  static const _speechType = 'model_sobey_smart_voice_';

  final ElrcClient client;

  Future<Object?> fetch(ElrcCourse c, ElrcLesson l, ElrcStudyKind kind, String source) async {
    if (c.courseId != l.courseId) throw const ElrcException('课次与课程不匹配');
    // Let the client's bounded, session-scoped lookup serve both material
    // and video requests. A second ID map here would outlive a page refresh.
    final cameras = await client.studyCameras(c, l);
    final preferred = kind == ElrcStudyKind.ppt ? '屏幕画面' : '全景画面';
    final candidates = source.isEmpty
        ? [
            ...cameras.keys.where((id) => cameras[id] == preferred),
            ...cameras.keys.where((id) => cameras[id] != preferred),
          ]
        : cameras.keys.where((id) => cameras[id] == source);
    if (candidates.isEmpty) {
      client.invalidateStudyCameras(c, l, cameras);
      throw const ElrcException('本节没有所选资料机位，请在录播设置中改为自动');
    }
    Object? failure;
    for (final id in candidates) {
      try {
        final item = await _resource(c, id, kind);
        if (ElrcStudyData.empty.withResource(kind, item).hasMaterial) return item;
      } on ElrcException catch (e) {
        if (e.needsLogin || e.issue != null) {
          client.invalidateStudyCameras(c, l, cameras);
          rethrow;
        }
        failure = e;
      } on FormatException catch (e) {
        // One camera may still be processing while the others are ready.
        failure = e;
      }
    }
    if (failure != null) {
      client.invalidateStudyCameras(c, l, cameras);
      throw failure;
    }
    return null;
  }

  Future<Object?> _resource(ElrcCourse c, String id, ElrcStudyKind kind) async {
    switch (kind) {
      case ElrcStudyKind.summary:
        return client.readMaterial(c, _summary, query: {'videoId': id});
      case ElrcStudyKind.knowledge:
        return client.readMaterial(c, _knowledge, query: {'contentId': id, 'isGetCut': 'true'});
      case ElrcStudyKind.voice:
        final value = await client
            .readMaterial(c, _voice, body: {'contentid': id, 'metadataType': _speechType});
        if (value == null) return null;
        if (value case {'data': final List<Object?> rows}) {
          return rows
              .whereType<Map<String, dynamic>>()
              .where((row) => row['type'] == _speechType)
              .firstOrNull;
        }
        throw const FormatException('语音文本格式异常');
      case ElrcStudyKind.ppt:
        final slides = <Object?>[];
        for (var page = 1; page <= 100; page++) {
          final value = await client
              .readMaterial(c, _ppt, query: {'page': '$page', 'size': '100', 'contentId': id});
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
