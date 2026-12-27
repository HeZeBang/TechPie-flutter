import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/services/elrc_client.dart';
import 'package:techpie/services/elrc_material_source.dart';
import 'package:techpie/services/elrc_study.dart';
import 'package:techpie/widgets/elrc_settings_sheet.dart';
import 'package:techpie/widgets/elrc_study.dart';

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
            'knowledgePoints': [
              {'inPoint': 50000000, 'title': '广度优先'},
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
  int lookups = 0;
  bool expired = false;
  bool malformed = false;
  @override
  Future<Map<String, String>> studyCameras(ElrcCourse course, ElrcLesson lesson) async {
    lookups++;
    return {'s': '屏幕画面', 'p': '全景画面'};
  }

  @override
  Future<Object?> readMaterial(
    ElrcCourse course,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final id = query?['contentId'] ?? query?['videoId'] ?? (body as Map)['contentid'];
    requests.add('$path/$id');
    if (expired) throw const ElrcException('expired', needsLogin: true);
    if (path == 'slides') {
      return {
        'pageTotal': '2',
        'data': [
          {'keyFrameNo': int.parse(query!['page']!) * 25, 'ocr': '图表'},
        ],
      };
    }
    if (path == 'speech') {
      expect((body as Map)['metadataType'], 'speech');
      return {
        'data': [
          {'type': 'other'},
          {'type': 'speech', ...(_sample(ElrcStudyKind.voice)! as Map<String, dynamic>)},
        ],
      };
    }
    if (path == 'chapters') return _sample(ElrcStudyKind.knowledge);
    return id == 'p' ? (malformed ? 'pending' : null) : _sample(ElrcStudyKind.summary);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final first = _lesson('1');
  final second = _lesson('2');
  const routes = {
    ElrcStudyKind.summary: 'overview',
    ElrcStudyKind.knowledge: 'chapters',
    ElrcStudyKind.voice: 'speech',
    ElrcStudyKind.ppt: 'slides',
  };
  test('campus adapter selects a camera per resource and paginates slides', () async {
    final campus = _FakeCampus();
    final source = ElrcMaterialSource(campus, routes: routes, speechType: 'speech');
    for (final kind in ElrcStudyKind.values) {
      final raw = await source.fetch(_course, first, kind, '');
      final data = ElrcStudyData.empty.withResource(kind, raw);
      expect(data.hasMaterial, isTrue);
      if (kind == ElrcStudyKind.ppt) expect(data.slides, hasLength(2));
    }
    expect(campus.lookups, 1);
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
    final source = ElrcMaterialSource(campus, routes: routes);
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
  });

  test('missing configuration and expired sessions are distinct from empty materials', () async {
    final campus = _FakeCampus();
    final empty = ElrcMaterialSource(campus, routes: const {});
    await expectLater(
      empty.fetch(_course, first, ElrcStudyKind.summary, ''),
      throwsA(isA<ElrcStudyUnavailable>()),
    );
    expect(campus.lookups, 0);
    campus.expired = true;
    final source = ElrcMaterialSource(campus, routes: routes);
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
      const ElrcStudyUnavailable(),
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

  test('one omitted build field does not suppress available material in later lessons', () async {
    final partial = create(
      fetch: (c, l, k, s) async {
        calls.add(k);
        if (k == ElrcStudyKind.summary) throw const ElrcStudyUnavailable();
        return _sample(k);
      },
    );
    addTearDown(partial.dispose);
    final result = await partial.cacheCourse(_course, [first, second], cancelled: () => false).last;
    expect(result.done, 2);
    expect(result.partialConfig, isTrue);
    expect(result.unavailable, isFalse);
    expect(partial.data(_course, second).marks, isNotEmpty);
    expect(partial.data(_course, first).slides, isNotEmpty);
    expect(calls, hasLength(8));
  });

  test('real request failure takes priority over missing config and stops a batch', () async {
    var offline = true;
    final partial = create(
      fetch: (c, l, k, s) async {
        calls.add(k);
        if (k == ElrcStudyKind.summary) throw const ElrcStudyUnavailable();
        if (offline) throw TimeoutException('sensitive request details');
        return _sample(k);
      },
    );
    addTearDown(partial.dispose);
    final result = await partial.cacheCourse(_course, [first, second], cancelled: () => false).last;
    expect(result.issue, ElrcConnectionIssue.timeout);
    expect(result.unavailable, isFalse);
    expect(partial.issue(_course, first), ElrcConnectionIssue.timeout);
    expect(calls, [ElrcStudyKind.summary, ElrcStudyKind.knowledge]);
    offline = false;
    await partial.load(_course, first);
    expect(partial.issue(_course, first), isNull);
    expect(partial.failed(_course, first), isEmpty);
    expect(partial.data(_course, first).marks, isNotEmpty);
    expect(calls.where((k) => k == ElrcStudyKind.summary), hasLength(1));
  });

  testWidgets('page failure is explicit even in an unconfigured build', (tester) async {
    late ElrcStudyStore missing;
    await tester.runAsync(() async {
      missing = create(fetch: (c, l, k, s) async => throw const ElrcStudyUnavailable());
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
    expect(find.text(ElrcStudyStore.missingConfig), findsOneWidget);
    missing.pageIssue = ElrcConnectionIssue.pageTimeout;
    await tester.pump();
    expect(find.textContaining('ELRC 页面加载超时'), findsOneWidget);
    expect(find.text(ElrcStudyStore.missingConfig), findsNothing);
    expect(find.text('重试'), findsNothing);
    missing.pageIssue = ElrcConnectionIssue.page;
    await tester.pump();
    expect(find.textContaining('ELRC 页面加载失败'), findsOneWidget);
    missing.pageIssue = null;
    await tester.pump();
    expect(find.text(ElrcStudyStore.missingConfig), findsOneWidget);
  });

  test('missing materials, adapter unavailable and request errors are distinct', () async {
    final none = create(fetch: (c, l, k, s) async => null);
    addTearDown(none.dispose);
    await none.load(_course, first);
    expect(none.data(_course, first).hasMaterial, isFalse);
    expect(none.data(_course, first).complete, isTrue);
    final missing = create(fetch: (c, l, k, s) async => throw const ElrcStudyUnavailable());
    addTearDown(missing.dispose);
    // The first lesson already has a cached, successfully empty response.
    await missing.load(_course, second);
    expect(missing.unavailable(_course, second), isTrue);
    expect(missing.failed(_course, second), isEmpty);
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
    await tester.tap(find.text('本节概要'));
    await tester.pumpAndSettle();
    expect(store.settings.summaryExpanded, isFalse);
    await tester.tap(find.text('深度优先'));
    expect(sought, const Duration(seconds: 3));
    await tester.pumpWidget(view(true));
    await tester.pumpAndSettle();
    expect(find.text('语音文本'), findsNothing);
    expect(find.text('深度优先'), findsOneWidget);
    await tester.tap(find.text('PPT'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('幻灯片摘要'));
    expect(sought, const Duration(seconds: 6));
    await tester.ensureVisible(find.text('识别文字'));
    await tester.tap(find.text('识别文字'));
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

  testWidgets('follow toggles separately from locate and search survives panel reparenting',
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
    await tester.tap(find.text('跟随播放'));
    await tester.pumpAndSettle();
    expect(store.settings.follow, isFalse);
    for (final tab in ['语音文本', 'PPT', '书签', '知识要点']) {
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      await tester.tap(find.text('定位当前'));
      await tester.pumpAndSettle();
      expect(store.settings.follow, isFalse);
    }
    await tester.tap(find.text('本节概要'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索学习资料'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '图论');
    await tester.pumpWidget(view(250));
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
    expect(find.text('图的遍历'), findsOneWidget);
    await tester.tap(find.text('本节概要'));
    await tester.pumpAndSettle();
    expect(find.text('图的遍历'), findsNothing);
    await tester.tap(find.byTooltip('关闭搜索'));
    await tester.pumpAndSettle();
    expect(store.settings.summaryExpanded, isFalse);
    expect(find.text('当前'), findsOneWidget);
    await tester.tap(find.text('跟随'));
    await tester.pumpAndSettle();
    expect(store.settings.follow, isTrue);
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
}
