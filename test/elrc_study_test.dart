import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart' show Math;
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/services/elrc_client.dart';
import 'package:techpie/services/elrc_material_source.dart';
import 'package:techpie/services/elrc_study.dart';
import 'package:techpie/widgets/adaptive_select.dart';
import 'package:techpie/widgets/design_system/design_system.dart';
import 'package:techpie/widgets/elrc_settings_sheet.dart';
import 'package:techpie/widgets/elrc_study.dart';
import 'package:techpie/widgets/elrc_study_captions.dart' show ElrcStudyText;

const _course = ElrcCourse('示例课程', 'test');
ElrcLesson _lesson(String week) => ElrcLesson(
      courseId: _course.courseId,
      courseNo: '101',
      week: week,
      weekDay: '4',
      weekDate: '',
      section: '3',
      scheduleIds: ['session-$week'],
    );

Object? _sample(ElrcStudyKind kind) => switch (kind) {
      ElrcStudyKind.summary => {
          'description': '图的遍历',
          'keyword': [
            '算法',
            {'name': '图论'},
          ],
        },
      ElrcStudyKind.knowledge => [
          {
            'inPoint': 10000000,
            'chapterTitle': '遍历',
            'chapterContent': '遍历与算法',
            'knowledgePoints': [
              {'inPoint': 50000000, 'title': '广度优先', 'content': '算法细节'},
              {'inPoint': 30000000, 'title': '深度优先'},
            ],
          },
        ],
      ElrcStudyKind.voice => {
          'languageList': [
            {'fr': '法语'},
          ],
          'metadata': [
            {'_in': 0, '_out': 20000000, 'text': '移除', 'delete': true},
            {
              '_in': 30000000,
              '_out': 50000000,
              'textLanguage': {'text_source': '原句', 'text_en': 'Sample', 'text_fr': 'Bonjour'},
            },
          ],
        },
      ElrcStudyKind.ppt => [
          {
            'keyFrameNo': 150,
            'ocr': '图像识别',
            'description': '幻灯片摘要',
            'filePath': 'https://example.invalid/pic?private-signature',
          },
        ],
    };

class _FakeCampus implements ElrcClient {
  final requests = <String>[];
  int invalidations = 0;
  bool expired = false;
  bool malformed = false;
  @override
  Future<Map<String, String>> studyCameras(ElrcCourse course, ElrcLesson lesson) async {
    return {'s': '屏幕画面', 'p': '全景画面'};
  }

  @override
  void invalidateStudyCameras(
    ElrcCourse course,
    ElrcLesson lesson,
    Map<String, String> previous,
  ) {
    invalidations++;
  }

  @override
  Future<Object?> readMaterial(
    ElrcCourse course,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final id = query?['contentId'] ?? query?['videoId'] ?? (body as Map)['contentid'];
    final resource = switch (path) {
      '/learn/v1/homepage/course/keywordAndAbstract' => 'overview',
      '/rman/v1/intelligent/select/knowledge/summary' => 'chapters',
      '/rman/v1/smart/voice/select' => 'speech',
      '/rman/v1/entity/file/screenshot' => 'slides',
      _ => throw StateError('Unexpected material route $path'),
    };
    requests.add('$resource/$id');
    if (expired) throw const ElrcException('expired', needsLogin: true);
    if (resource == 'slides') {
      return {
        'pageTotal': '2',
        'data': [
          {'keyFrameNo': int.parse(query!['page']!) * 25, 'ocr': '图表'},
        ],
      };
    }
    if (resource == 'speech') {
      expect((body as Map)['metadataType'], 'model_sobey_smart_voice_');
      return {
        'data': [
          {'type': 'other'},
          {
            'type': 'model_sobey_smart_voice_',
            ...(_sample(ElrcStudyKind.voice)! as Map<String, dynamic>),
          },
        ],
      };
    }
    if (resource == 'chapters') return _sample(ElrcStudyKind.knowledge);
    return id == 'p' ? (malformed ? 'pending' : null) : _sample(ElrcStudyKind.summary);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final first = _lesson('1');
  final second = _lesson('2');
  test('campus adapter selects a camera per resource and paginates slides', () async {
    final campus = _FakeCampus();
    final source = ElrcMaterialSource(campus);
    for (final kind in ElrcStudyKind.values) {
      final raw = await source.fetch(_course, first, kind, '');
      final data = ElrcStudyData.empty.withResource(kind, raw);
      expect(data.hasMaterial, isTrue);
      if (kind == ElrcStudyKind.ppt) expect(data.slides, hasLength(2));
    }
    expect(campus.invalidations, 0);
    expect(campus.requests.where((r) => r.startsWith('overview')), ['overview/p', 'overview/s']);
    expect(campus.requests, containsAll(['chapters/p', 'speech/p']));
    expect(campus.requests.where((r) => r.startsWith('slides')), ['slides/s', 'slides/s']);
    campus.requests.clear();
    expect(await source.fetch(_course, first, ElrcStudyKind.summary, '全景画面'), isNull);
    expect(campus.requests, ['overview/p']);
  });

  test('an invalid preview falls back, while a missing selected camera is not cached as empty',
      () async {
    final campus = _FakeCampus()..malformed = true;
    final source = ElrcMaterialSource(campus);
    expect(
      await source.fetch(_course, first, ElrcStudyKind.summary, ''),
      _sample(ElrcStudyKind.summary),
    );
    expect(campus.requests, ['overview/p', 'overview/s']);
    await expectLater(
      source.fetch(_course, first, ElrcStudyKind.summary, '教师画面'),
      throwsA(isA<ElrcException>()),
    );
    expect(campus.requests, hasLength(2));
    expect(campus.invalidations, 1);
  });

  test('expired sessions are distinct from empty materials', () async {
    final campus = _FakeCampus();
    campus.expired = true;
    final source = ElrcMaterialSource(campus);
    await expectLater(
      source.fetch(_course, first, ElrcStudyKind.summary, ''),
      throwsA(isA<ElrcException>().having((e) => e.needsLogin, 'login', true)),
    );
    expect(campus.requests, ['overview/p']);
  });
  late Directory folder;
  late ElrcStudyStore store;
  late List<ElrcStudyKind> calls;
  ElrcStudyStore create({String account = 'test', ElrcStudyFetch? fetch}) => ElrcStudyStore(
        account: account,
        root: folder,
        image: (_) => Future.value(),
        fetch: fetch ??
            (c, l, k, s) async {
              calls.add(k);
              return _sample(k);
            },
      );

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('elrc-study-');
    calls = [];
    store = create();
  });
  tearDown(() async {
    store.dispose();
    await folder.delete(recursive: true);
  });

  test('chapter and subpoint seek times, subtitles, language and timeline', () async {
    await store.load(_course, first);
    final data = store.data(_course, first);
    expect(data.keywords, ['算法', '图论']);
    expect(data.marks.map((m) => m.time.inSeconds), [1, 3, 5]);
    expect(data.markAt(const Duration(seconds: 4))?.title, '深度优先');
    expect(data.speech.length, 1);
    expect(data.languages['fr'], '法语');
    expect(data.captionAt(const Duration(seconds: 3), 'both'), '原句\nSample');
    expect(data.captionAt(const Duration(seconds: 5), 'source'), '');
    expect(data.slides.single.time.inSeconds, 6);
    expect(data.slides.single.ocr, '图像识别');
    expect(store.writeError, isFalse);
    await for (final item in folder.list(recursive: true)) {
      if (item is File) expect(await item.readAsString(), isNot(contains('private-signature')));
    }
  });

  test('plural system keywords survive cache round trips and preserve order', () {
    final data = ElrcStudyData.empty.withResource(ElrcStudyKind.summary, {
      'keywords': '图论，算法、图论；遍历',
    });
    expect(data.keywords, ['图论', '算法', '遍历']);
    expect(ElrcStudyData.fromCache(data.toCache()).keywords, data.keywords);
  });

  testWidgets('literal search highlights surrounding text without splitting inline math',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ElrcStudyText(
            r'看 [a+b] 以及 $x^2$，再看 [a+b]',
            query: '[a+b]',
            style: TextStyle(fontSize: 13),
          ),
        ),
      ),
    );
    final text = tester.widget<Text>(
      find.byWidgetPredicate(
        (w) => w is Text && w.textSpan?.toPlainText().startsWith('看 ') == true,
      ),
    );
    final spans = (text.textSpan! as TextSpan).children!.whereType<TextSpan>();
    expect(spans.where((s) => s.style?.backgroundColor != null), hasLength(2));
    expect(find.byType(Math), findsOneWidget);
  });

  test('simultaneous previews share work and complete batch loads only missing kinds', () async {
    await Future.wait([store.preload(_course, first), store.preload(_course, first)]);
    expect(calls, [ElrcStudyKind.summary]);
    expect(store.summary(_course, first), '图的遍历');
    final partial = await store.index([_course]);
    expect(partial.partialCount, 1);
    final progress = await store.cacheCourse(_course, [first, second], cancelled: () => false).last;
    expect(progress.done, 2);
    expect(progress.errors, 0);
    expect(calls.length, 8);
    final next = create();
    addTearDown(next.dispose);
    await next.cacheCourse(_course, [first, second], cancelled: () => false).drain<void>();
    expect(calls.length, 8);
    await next.load(_course, first);
    expect(next.data(_course, first).slides.single.image, isNull);
    expect(next.data(_course, first).slides.single.ocr, '图像识别');
    await next.refreshSlides(_course, first);
    expect(next.data(_course, first).slides.single.image, isNotNull);
    expect(calls.length, 9);
  });

  test('unavailable or expired slide refresh keeps cached text without a notification loop',
      () async {
    await store.load(_course, first);
    for (final error in [
      const ElrcException('unavailable'),
      const ElrcException('expired', needsLogin: true),
    ]) {
      var notifications = 0;
      final offline = create(fetch: (c, l, k, s) async => throw error);
      addTearDown(offline.dispose);
      await offline.load(_course, first);
      await offline.refreshSlides(_course, first);
      offline.addListener(() => notifications++);
      await offline.refreshSlides(_course, first);
      expect(notifications, 0);
      expect(offline.data(_course, first).slides.single.ocr, '图像识别');
    }
  });

  test('partial failure retries only missing kind and cancellation preserves completed lessons',
      () async {
    var fail = true;
    final testStore = create(
      fetch: (c, l, k, s) async {
        calls.add(k);
        if (k == ElrcStudyKind.voice && fail) throw const FormatException();
        return _sample(k);
      },
    );
    addTearDown(testStore.dispose);
    var stop = false;
    await for (final p in testStore.cacheCourse(_course, [first, second], cancelled: () => stop)) {
      expect(p.errors, 1);
      stop = true;
    }
    expect(calls.length, 4);
    fail = false;
    await testStore.cacheCourse(_course, [first, second], cancelled: () => false).drain<void>();
    expect(calls.length, 9);
    expect(calls[4], ElrcStudyKind.voice);
    expect((await testStore.index([_course])).completeCount, 2);
  });

  test('account, source, authorization, cancellation and bookmark isolation', () async {
    await store.load(_course, first);
    await store.saveBookmark(_course, first, const Duration(seconds: 5), '标记');
    final index = await store.index([_course]);
    for (final query in ['图论', '深度优先', 'Bonjour', '图像识别', '标记']) {
      final hit = await store.search(index, query).single;
      expect(hit.resolve([second, first]), first);
      expect(hit.resolve([second]), isNull);
    }
    expect(await store.search(index, '标记', cancelled: () => true).toList(), isEmpty);
    expect((await store.index([])).completeCount, 0);
    final other = create(account: 'other');
    addTearDown(other.dispose);
    expect((await other.index([_course])).completeCount, 0);
    expect(await other.search(await other.index([_course]), '标记').toList(), isEmpty);
    store.source = '教师画面';
    expect((await store.index([_course])).completeCount, 0);
    expect(await store.search(await store.index([_course]), '标记').length, 1);
    await store.clearCache();
    store.source = '';
    expect((await store.index([_course])).completeCount, 0);
    expect(await store.search(await store.index([_course]), '标记').length, 1);
  });

  test('an in-flight response cannot repopulate a cleared cache', () async {
    final started = Completer<void>();
    final result = Completer<Object?>();
    final delayed = create(
      fetch: (c, l, k, s) {
        started.complete();
        return result.future;
      },
    );
    addTearDown(delayed.dispose);
    final load = delayed.load(_course, first);
    await started.future;
    await delayed.clearCache();
    result.complete(_sample(ElrcStudyKind.summary));
    await load;
    expect(delayed.data(_course, first).summary, isEmpty);
    expect((await delayed.index([_course])).partialCount, 0);
  });

  test('an expired login stops queued requests, keeps partial data and resumes after login',
      () async {
    final expired = create(
      fetch: (c, l, kind, s) async {
        calls.add(kind);
        if (kind == ElrcStudyKind.summary) return _sample(kind);
        throw const ElrcException('expired', needsLogin: true);
      },
    );
    addTearDown(expired.dispose);
    final batch =
        await expired.cacheCourse(_course, [first, second], cancelled: () => false).toList();
    expect(batch, isEmpty);
    expect(expired.needsLogin, isTrue);
    await expired.preload(_course, second);
    await expired.load(_course, second);
    expect(calls, [ElrcStudyKind.summary, ElrcStudyKind.knowledge]);
    expect(expired.data(_course, first).summary, '图的遍历');
    expect((await expired.index([_course])).partialCount, 1);
    calls.clear();
    await store.load(_course, first);
    expect(store.needsLogin, isFalse);
    expect(calls, ElrcStudyKind.values.skip(1));
    expect(store.data(_course, first).complete, isTrue);
  });

  test('one failed request does not suppress available material in later lessons', () async {
    final partial = create(
      fetch: (c, l, k, s) async {
        calls.add(k);
        if (k == ElrcStudyKind.summary) throw const ElrcException('failed');
        return _sample(k);
      },
    );
    addTearDown(partial.dispose);
    final result = await partial.cacheCourse(_course, [first, second], cancelled: () => false).last;
    expect(result.done, 2);
    expect(result.errors, 2);
    expect(partial.data(_course, second).marks, isNotEmpty);
    expect(partial.data(_course, first).slides, isNotEmpty);
    expect(calls, hasLength(8));
  });

  test('timeout stops the batch and retry preserves the loaded summary', () async {
    var offline = true;
    final partial = create(
      fetch: (c, l, k, s) async {
        calls.add(k);
        if (k == ElrcStudyKind.summary) return _sample(k);
        if (offline) throw TimeoutException('sensitive request details');
        return _sample(k);
      },
    );
    addTearDown(partial.dispose);
    final result = await partial.cacheCourse(_course, [first, second], cancelled: () => false).last;
    expect(result.issue, ElrcConnectionIssue.timeout);
    expect(partial.issue(_course, first), ElrcConnectionIssue.timeout);
    expect(calls, [ElrcStudyKind.summary, ElrcStudyKind.knowledge]);
    offline = false;
    await partial.load(_course, first);
    expect(partial.issue(_course, first), isNull);
    expect(partial.failed(_course, first), isEmpty);
    expect(partial.data(_course, first).marks, isNotEmpty);
    expect(calls.where((k) => k == ElrcStudyKind.summary), hasLength(1));
  });

  testWidgets('page failure takes priority over an empty lesson', (tester) async {
    late ElrcStudyStore missing;
    await tester.runAsync(() async {
      missing = create(fetch: (c, l, k, s) async => null);
      await missing.load(_course, first);
    });
    addTearDown(missing.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ElrcStudyPanel(
            store: missing,
            course: _course,
            lesson: first,
            position: Duration.zero,
            seek: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('学校暂未提供本节 AI 资料'), findsOneWidget);
    expect(find.byType(TpStateCard), findsOneWidget);
    expect(find.text('刷新检查'), findsOneWidget);
    expect(find.text('添加时间书签'), findsOneWidget);
    missing.pageIssue = ElrcConnectionIssue.pageTimeout;
    await tester.pump();
    expect(find.textContaining('ELRC 页面加载超时'), findsOneWidget);
    expect(find.text('学校暂未提供本节 AI 资料'), findsNothing);
    expect(find.text('重试'), findsNothing);
    missing.pageIssue = ElrcConnectionIssue.page;
    await tester.pump();
    expect(find.textContaining('ELRC 页面加载失败'), findsOneWidget);
    missing.pageIssue = null;
    await tester.pump();
    expect(find.text('学校暂未提供本节 AI 资料'), findsOneWidget);
  });

  test('empty materials count as successfully loaded', () async {
    final none = create(fetch: (c, l, k, s) async => null);
    addTearDown(none.dispose);
    await none.load(_course, first);
    expect(none.data(_course, first).hasMaterial, isFalse);
    expect(none.data(_course, first).complete, isTrue);
  });

  testWidgets('initial skeleton, cached empty refresh, retry and login are distinct actions',
      (tester) async {
    var logins = 0;
    Widget view(ElrcStudyStore source) => MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: ElrcStudyPanel(
                store: source,
                course: _course,
                lesson: first,
                position: Duration.zero,
                seek: (_) {},
                onRelogin: () => logins++,
              ),
            ),
          ),
        );
    await tester.runAsync(() async {
      final start = Completer<void>();
      final response = Completer<Object?>();
      var published = false;
      final delayed = create(
        fetch: (c, l, k, s) async {
          calls.add(k);
          if (published) return _sample(k);
          if (!start.isCompleted) start.complete();
          return response.future;
        },
      );
      addTearDown(delayed.dispose);
      final loading = delayed.load(_course, first);
      await start.future;
      await tester.pumpWidget(view(delayed));
      expect(find.bySemanticsLabel('正在加载学习资料'), findsOneWidget);
      expect(find.byType(TpStateCard), findsNothing);
      response.complete(null);
      await loading;
      await tester.pump();
      expect(find.bySemanticsLabel('正在加载学习资料'), findsNothing);
      expect(find.text('添加时间书签'), findsOneWidget);
      published = true;
      await tester.tap(find.text('刷新检查'));
      await tester.pump();
      final limit = DateTime.now().add(const Duration(seconds: 3));
      while (delayed.busy(_course, first) && DateTime.now().isBefore(limit)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await tester.pump();
      expect(find.text('深度优先'), findsOneWidget);
      expect(calls, hasLength(8));
      final expired = create(
        account: 'expired',
        fetch: (c, l, k, s) async => throw const ElrcException('private', needsLogin: true),
      );
      addTearDown(expired.dispose);
      await expired.load(_course, first);
      await tester.pumpWidget(view(expired));
      expect(find.text('学习资料加载失败'), findsOneWidget);
      expect(find.text('重试加载'), findsNothing);
      await tester.tap(find.text('重新登录'));
      expect(logins, 1);
      final offline = create(
        account: 'offline',
        fetch: (c, l, k, s) async => throw TimeoutException('private'),
      );
      addTearDown(offline.dispose);
      await offline.load(_course, first);
      await tester.pumpWidget(view(offline));
      expect(find.text('重试加载'), findsOneWidget);
      expect(find.text('重新登录'), findsOneWidget);
      expect(find.textContaining('private'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets('course search shows coverage and only caches the remaining resources on demand',
      (tester) async {
    await tester.runAsync(() async {
      await store.preload(_course, first);
      await tester.pumpWidget(
        MaterialApp(
          home: ElrcStudySearchPage(
            store: store,
            courses: const [_course],
            selected: _course,
            lessons: (_) async => [first, second],
          ),
        ),
      );
      Future<void> waitFor(String label) async {
        final limit = DateTime.now().add(const Duration(seconds: 4));
        while (find.textContaining(label).evaluate().isEmpty && DateTime.now().isBefore(limit)) {
          await Future<void>.delayed(const Duration(milliseconds: 15));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.textContaining(label), findsOneWidget);
      }

      await waitFor('已缓存 0 / 2 节，另有 1 节部分资料');
      expect(calls, [ElrcStudyKind.summary]);
      await tester.tap(find.text('缓存本课程全部 AI 资料'));
      await waitFor('已缓存 2 / 2 节');
      expect(calls, hasLength(8));
      expect(find.text('缓存本课程全部 AI 资料'), findsNothing);
      await tester.enterText(find.byType(TextField), '深度优先');
      await tester.pump(const Duration(milliseconds: 300));
      for (var i = 0; i < 50 && find.textContaining('子要点').evaluate().length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 15));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.textContaining('子要点'), findsNWidgets(2));
      expect(find.byType(AdaptiveSelect), findsOneWidget);
      final highlight = tester.widget<Text>(
        find.byWidgetPredicate((w) => w is Text && w.textSpan?.toPlainText() == '深度优先').first,
      );
      final span = (highlight.textSpan! as TextSpan).children!.first as TextSpan;
      expect(span.style?.fontWeight, FontWeight.w700);
      expect(span.style?.backgroundColor, isNotNull);
      await tester.tap(find.text('PPT'));
      await tester.pump();
      expect(find.textContaining('子要点'), findsNothing);
      await tester.tap(find.text('要点'));
      await tester.pump();
      expect(find.textContaining('子要点'), findsNWidgets(2));
      expect(calls, hasLength(8));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets('panel keeps subpoints, seek and compact tabs', (tester) async {
    await tester.runAsync(() => store.load(_course, first));
    Duration? sought;
    final session = ElrcStudyPanelSession();
    Widget view(bool compact) => MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 310,
              height: 440,
              child: ElrcStudyPanel(
                store: store,
                course: _course,
                lesson: first,
                position: Duration.zero,
                seek: (t) => sought = t,
                compact: compact,
                session: session,
              ),
            ),
          ),
        );
    await tester.pumpWidget(view(false));
    await tester.pumpAndSettle();
    expect(find.text('本节概要'), findsOneWidget);
    expect(find.text('关键词'), findsOneWidget);
    expect(store.settings.summaryExpanded, isFalse);
    expect(find.text('图论'), findsOneWidget);
    expect(find.text('遍历与算法'), findsOneWidget);
    await tester.tap(find.text('算法'));
    await tester.pumpAndSettle();
    expect(find.text('深度优先'), findsNothing);
    expect(find.text('算法细节', findRichText: true), findsOneWidget);
    expect(find.text('广度优先'), findsOneWidget);
    await tester.tap(find.text('清除'));
    await tester.pumpAndSettle();
    expect(find.text('深度优先'), findsOneWidget);
    await tester.tap(find.text('本节概要'));
    await tester.pumpAndSettle();
    expect(store.settings.summaryExpanded, isTrue);
    await tester.tap(find.text('本节概要'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收起子要点'));
    await tester.pumpAndSettle();
    expect(sought, isNull);
    expect(find.text('深度优先'), findsNothing);
    await tester.tap(find.byTooltip('展开子要点'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('深度优先'));
    expect(sought, const Duration(seconds: 3));
    await tester.pumpWidget(view(true));
    await tester.pumpAndSettle();
    expect(find.text('语音'), findsNothing);
    expect(find.text('深度优先'), findsOneWidget);
    await tester.tap(find.text('PPT'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('幻灯片摘要'));
    expect(sought, const Duration(seconds: 6));
    await tester.ensureVisible(find.text('页面文字'));
    await tester.tap(find.text('页面文字'));
    await tester.pumpAndSettle();
    expect(find.text('图像识别', findRichText: true), findsOneWidget);
    // The native PiP surface temporarily removes all the material widgets.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(view(false));
    await tester.pumpAndSettle();
    expect(find.text('幻灯片摘要'), findsOneWidget);
    expect(find.text('图像识别', findRichText: true), findsOneWidget);
    await tester.tap(find.byTooltip('搜索学习资料'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '幻灯片');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(view(true));
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, '幻灯片');
    expect(find.text('幻灯片摘要', findRichText: true), findsOneWidget);
  });

  testWidgets('settings align labels and stack controls at large text sizes', (tester) async {
    tester.view.physicalSize = const Size(300, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showElrcSettings(context, store.settings),
              child: const Text('设置'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('播放速度')).dx, tester.getTopLeft(find.text('播放')).dx);
    await tester.scrollUntilVisible(
      find.byTooltip('延后 0.5 秒'),
      250,
      scrollable:
          find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('延后 0.5 秒'));
    await tester.pumpAndSettle();
    expect(store.settings.subtitleOffset, .5);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search survives panel reparenting without changing the follow preference',
      (tester) async {
    await tester.runAsync(() => store.load(_course, first));
    final key = GlobalKey();
    Widget view(double width) {
      final panel = SizedBox(
        width: width,
        child: ElrcStudyPanel(
          key: key,
          store: store,
          course: _course,
          lesson: first,
          position: Duration.zero,
          seek: (_) => fail('unexpected seek'),
        ),
      );
      return MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(width < 300 ? 2 : 1)),
            child: width < 300 ? Row(children: [panel]) : Center(child: panel),
          ),
        ),
      );
    }

    await tester.pumpWidget(view(460));
    store.settings.follow = false;
    await tester.pumpAndSettle();
    expect(find.text('定位当前'), findsNothing);
    expect(find.text('跟随播放'), findsNothing);
    await tester.tap(find.byTooltip('搜索学习资料'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '图论');
    await tester.pumpWidget(view(250));
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
    expect(find.text('图的遍历'), findsOneWidget);
    await tester.tap(find.text('本节概要'));
    await tester.pumpAndSettle();
    expect(find.text('图的遍历'), findsOneWidget); // Collapsed preview.
    await tester.tap(find.byTooltip('关闭搜索'));
    await tester.pumpAndSettle();
    expect(store.settings.summaryExpanded, isFalse);
    expect(store.settings.follow, isFalse);
  });

  testWidgets('PPT follows distant pages once and stays paused until explicitly located',
      (tester) async {
    final fetches = <Uri>[];
    late ElrcStudyStore pages;
    await tester.runAsync(() async {
      pages = ElrcStudyStore(
        account: 'pages',
        root: folder,
        image: (uri) async {
          fetches.add(uri);
          return null;
        },
        fetch: (_, __, kind, ___) async => kind != ElrcStudyKind.ppt
            ? null
            : [
                for (var i = 0; i < 1000; i++)
                  {
                    'keyFrameNo': i * 25,
                    'filePath': 'https://example.invalid/$i',
                    'ocr': '页面摘要 $i',
                    'description': '第 $i 页',
                  },
              ],
      );
      await pages.load(_course, first);
    });
    addTearDown(pages.dispose);
    Widget view(int seconds) => MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 340,
              height: 420,
              child: ElrcStudyPanel(
                store: pages,
                course: _course,
                lesson: first,
                position: Duration(seconds: seconds),
                seek: (_) {},
              ),
            ),
          ),
        );
    await tester.pumpWidget(view(0));
    await tester.tap(find.text('PPT'));
    await tester.pumpAndSettle();
    final scroll = find.byType(CustomScrollView);
    expect(tester.getSize(find.byType(AspectRatio).first).aspectRatio, closeTo(16 / 9, .001));
    await tester.pumpWidget(view(999));
    await tester.pumpAndSettle();
    expect(find.text('第 999 页').hitTestable(), findsOneWidget);
    expect(fetches.length, lessThan(15));
    final last = tester.getTopLeft(find.text('第 999 页'));
    await tester.pumpWidget(view(1001));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('第 999 页')), last);
    expect(find.textContaining('回到当前'), findsNothing);
    await tester.drag(scroll, const Offset(0, 580));
    await tester.pumpAndSettle();
    expect(find.textContaining('回到当前'), findsOneWidget);
    // The first locate returns to the same anchor, off-screen and recycled.
    await tester.tap(find.text('回到当前 16:41'));
    await tester.pumpAndSettle();
    expect(find.text('第 999 页').hitTestable(), findsOneWidget);
    await tester.drag(scroll, const Offset(0, 580));
    await tester.pumpAndSettle();
    expect(find.textContaining('回到当前'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpWidget(view(0));
    await tester.pumpAndSettle();
    expect(find.text('第 0 页'), findsNothing);
    await tester.tap(find.text('回到当前 00:00'));
    await tester.pumpAndSettle();
    expect(find.text('第 0 页').hitTestable(), findsOneWidget);
    expect(find.textContaining('回到当前'), findsNothing);
    await tester.pumpWidget(view(1));
    await tester.pumpAndSettle();
    expect(find.text('第 1 页').hitTestable(), findsOneWidget);
    await tester.pumpWidget(view(0));
    await tester.pumpAndSettle();
    expect(find.text('第 0 页').hitTestable(), findsOneWidget);
    expect(find.textContaining('回到当前'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('speech uses subtitle preference and note actions remain accessible', (tester) async {
    await tester.runAsync(() async {
      await store.load(_course, first);
      await store.saveBookmark(_course, first, const Duration(seconds: 3), '专属备注');
    });
    Duration? sought;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: ElrcStudyPanel(
              store: store,
              course: _course,
              lesson: first,
              position: const Duration(seconds: 3),
              duration: const Duration(minutes: 20),
              seek: (v) => sought = v,
            ),
          ),
        ),
      ),
    );
    expect(find.textContaining('00:01 – 20:00', findRichText: true), findsOneWidget);
    await tester.tap(find.text('语音'));
    await tester.pumpAndSettle();
    expect(find.text('原句'), findsOneWidget);
    expect(find.text('Sample'), findsOneWidget);
    await tester.tap(find.text('法语'));
    await tester.pumpAndSettle();
    expect(store.settings.captions, 'fr');
    expect(find.text('原句'), findsNothing);
    await tester.tap(find.text('Bonjour'));
    expect(sought, const Duration(seconds: 3));
    store.settings.subtitleOffset = .5;
    await tester.pump();
    await tester.tap(find.text('Bonjour'));
    expect(sought, const Duration(milliseconds: 3500));
    store.settings.captions = 'en';
    await tester.pump();
    expect(find.text('Sample'), findsOneWidget);
    expect(find.text('Bonjour'), findsNothing);
    await tester.tap(find.text('书签'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('编辑书签'), findsOneWidget);
    expect(find.byTooltip('删除书签'), findsOneWidget);
    expect(find.text('添加当前时刻'), findsOneWidget);
    expect(find.text('专属备注'), findsOneWidget);
  });

  testWidgets('PPT keeps 16:9 through decode, zooms and copies the original OCR', (tester) async {
    final data = Completer<Uint8List?>();
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
        (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
      }
      return null;
    });
    late ElrcStudyStore slides;
    await tester.runAsync(() async {
      slides = ElrcStudyStore(
        root: folder,
        account: 'slides',
        fetch: (c, l, k, s) async => _sample(k),
        image: (_) => data.future,
      );
      await slides.load(_course, first);
    });
    addTearDown(slides.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 340,
            height: 570,
            child: ElrcStudyPanel(
              store: slides,
              course: _course,
              lesson: first,
              position: const Duration(seconds: 7),
              seek: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('PPT'));
    await tester.pump();
    final frame = find.byType(AspectRatio);
    final initial = tester.getRect(frame);
    expect(initial.size.aspectRatio, closeTo(16 / 9, .001));
    expect(find.byType(TpSkeleton), findsOneWidget);
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder);
      final picture = recorder.endRecording();
      final image = await picture.toImage(5, 11);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      data.complete(png!.buffer.asUint8List());
      picture.dispose();
      image.dispose();
    });
    await tester.pump();
    await tester.pump();
    expect(tester.getRect(frame), initial);
    await tester.tap(find.byTooltip('放大查看'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.byTooltip('关闭预览'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('页面文字'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('复制文字'));
    await tester.pump();
    expect(copied, '图像识别');
    expect(tester.getRect(frame), initial);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a narrow panel at large text sizes handles tabs, filters and a source change',
      (tester) async {
    await tester.runAsync(() async {
      await store.load(_course, first);
      await store.saveBookmark(_course, first, const Duration(seconds: 3), '有一条很长的书签备注');
    });
    Widget view(double height) => MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data:
                  const MediaQueryData(textScaler: TextScaler.linear(2.2), disableAnimations: true),
              child: SizedBox(
                width: 250,
                height: height,
                child: ElrcStudyPanel(
                  store: store,
                  course: _course,
                  lesson: first,
                  position: Duration.zero,
                  seek: (_) {},
                ),
              ),
            ),
          ),
        );
    await tester.pumpWidget(view(460));
    await tester.tap(find.text('本节概要'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final tab in ['语音', '书签', 'PPT']) {
      expect(find.text(tab).hitTestable(), findsOneWidget);
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      await tester.pumpWidget(view(150));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(view(460));
    }
    await tester.tap(find.text('页面文字'));
    await tester.pumpAndSettle();
    expect(find.text('图像识别'), findsOneWidget);
    await tester.runAsync(() async {
      store.source = '教师画面';
      await store.load(_course, first);
    });
    await tester.pumpAndSettle();
    expect(find.text('图像识别'), findsNothing);
    expect(find.text('页面文字'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('subtitle offsets and draggable caption bounds', (tester) async {
    final data =
        ElrcStudyData.empty.withResource(ElrcStudyKind.voice, _sample(ElrcStudyKind.voice));
    Widget view(double offset) => MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 180,
              child: ElrcStudyCaptions(
                data: data,
                position: const Duration(seconds: 3),
                language: 'source',
                offsetSeconds: offset,
              ),
            ),
          ),
        );
    await tester.pumpWidget(view(1));
    expect(find.text('原句'), findsNothing);
    await tester.pumpWidget(view(0));
    final cue = find.text('原句');
    final before = tester.getCenter(cue);
    await tester.drag(cue, const Offset(-50, -100));
    await tester.pumpAndSettle();
    expect(tester.getCenter(cue).dy, lessThan(before.dy));
  });

  testWidgets('PPT switches to side-by-side layout on wide containers and expands OCR cleanly',
      (tester) async {
    await tester.runAsync(() async {
      await store.load(_course, first);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 820,
            height: 520,
            child: ElrcStudyPanel(
              store: store,
              course: _course,
              lesson: first,
              position: const Duration(seconds: 6),
              seek: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('PPT'));
    await tester.pumpAndSettle();
    final frameRect = tester.getRect(find.byType(AspectRatio));
    final summaryRect = tester.getRect(find.text('PPT 摘要'));
    expect(frameRect.width, inInclusiveRange(220, 300));
    expect(frameRect.size.aspectRatio, closeTo(16 / 9, .01));
    expect(summaryRect.left, greaterThan(frameRect.right));
    expect(summaryRect.top, lessThan(frameRect.bottom));
    await tester.tap(find.text('页面文字'));
    await tester.pumpAndSettle();
    expect(find.text('系统识别文字'), findsOneWidget);
    expect(find.text('复制文字'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('study toolbar uses a rounded TpCard aligned with list cards at 2.2x text scale',
      (tester) async {
    await tester.runAsync(() async {
      await store.load(_course, first);
    });
    for (final (width, scale) in [(420.0, 1.0), (280.0, 2.2)]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: SizedBox(
                width: width,
                height: 520,
                child: ElrcStudyPanel(
                  store: store,
                  course: _course,
                  lesson: first,
                  position: Duration.zero,
                  seek: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final toolbarCard = find.ancestor(
        of: find.byType(TpSegmentedControl),
        matching: find.byType(TpCard),
      );
      expect(toolbarCard, findsOneWidget);
      final summaryCard = find.ancestor(
        of: find.text('本节概要'),
        matching: find.byType(TpCard),
      );
      expect(summaryCard, findsOneWidget);
      final topRect = tester.getRect(toolbarCard);
      final listRect = tester.getRect(summaryCard);
      expect(topRect.left, closeTo(12, 0.5));
      expect(topRect.right, closeTo(width - 12, 0.5));
      expect(topRect.left, closeTo(listRect.left, 0.5));
      expect(topRect.right, closeTo(listRect.right, 0.5));
      await tester.tap(find.byTooltip('搜索学习资料'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('关闭搜索'));
      await tester.pumpAndSettle();
    }
  });
}
