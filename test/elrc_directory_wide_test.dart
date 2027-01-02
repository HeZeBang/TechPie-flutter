import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/services/elrc_client.dart';
import 'package:techpie/services/elrc_history.dart';
import 'package:techpie/services/elrc_settings.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/widgets/elrc_directory.dart';
import 'package:techpie/widgets/elrc_directory_split.dart';

void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  testWidgets('wide catalogue keeps selection, lazy lessons and synopsis state', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const a = ElrcCourse('Alpha', 'a'), b = ElrcCourse('Beta', 'b');
    final loading = Completer<List<ElrcLesson>>();
    final lessons = List.generate(
      80,
      (i) => ElrcLesson(
        courseId: a.courseId,
        courseNo: 'a',
        week: '${i + 1}',
        weekDay: '1',
        weekDate: '',
        section: '1',
        scheduleIds: [i.toString()],
      ),
    );
    final long = '内容很长' * 150;
    var loads = 0, preloads = 0, opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
            child: ElrcDirectory(
              courses: const [a, b],
              history: ElrcHistory('test', prefs),
              lessons: (course) async {
                loads++;
                if (course == b) return [];
                return loading.future;
              },
              preload: (_, __) async {
                preloads++;
              },
              summary: (_, lesson) => lesson == lessons.first
                  ? long
                  : lesson == lessons[1]
                      ? '短文'
                      : null,
              open: (_, __, ___) => opened++,
            ),
          ),
        ),
      ),
    );
    expect(loads, 0);
    await tester.tap(find.text(a.name));
    await tester.pump();
    expect(find.bySemanticsLabel('正在加载录播课次'), findsOneWidget);
    expect(find.byType(TpSkeletonText), findsWidgets);
    loading.complete(lessons);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    expect(preloads, inExclusiveRange(0, lessons.length));
    expect(find.text('展开全文'), findsNothing);
    expect(find.text('第 1 周'), findsOneWidget);
    expect(tester.widget<Text>(find.text(long)).maxLines, isNull);
    expect(opened, 0);
    await tester.enterText(find.byType(TextField), 'Bet');
    await tester.pumpAndSettle();
    expect(find.text(long), findsOneWidget);
    await tester.tap(find.text(b.name));
    await tester.pumpAndSettle();
    expect(find.text('暂无课次'), findsOneWidget);
    await tester.tap(find.byKey(TpTextField.clearButtonKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text(a.name));
    await tester.pumpAndSettle();
    expect(loads, 2);
    expect(find.text('收起'), findsNothing);
    expect(tester.widget<Text>(find.text(long)).maxLines, isNull);
    await tester.binding.setSurfaceSize(const Size(480, 760));
    await tester.pumpAndSettle();
    expect(find.byType(ListView), findsOneWidget);
    expect(find.text(long), findsOneWidget);
  });

  testWidgets('directory width persists only after drag and adapts on resize', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = ElrcSettings(storage: prefs);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ElrcDirectorySplit(
            settings: settings,
            directory: const Text('目录'),
            child: const Text('播放'),
          ),
        ),
      ),
    );
    final handle = find.byWidgetPredicate((w) => w is GestureDetector && w.onDoubleTap != null);
    await tester.drag(handle, const Offset(800, 0));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text('播放')).width, 620);
    expect(ElrcSettings(storage: prefs).directoryWidth, 566);
    await tester.binding.setSurfaceSize(const Size(980, 600));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text('目录')).width, 346);
    expect(settings.directoryWidth, 566);
    await tester.drag(handle, const Offset(-700, 0));
    await tester.pumpAndSettle();
    expect(settings.directoryWidth, 240);
    await tester.tap(handle);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(settings.directoryWidth, 270);
  });

  testWidgets('only visible courses warm their real counts, two at a time', (tester) async {
    final courses = [for (var i = 0; i < 40; i++) ElrcCourse('Course $i', '$i')];
    final requests = <String, Completer<List<ElrcLesson>>>{};
    var synopses = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ElrcDirectory(
            courses: courses,
            history: ElrcHistory('warmup', prefs),
            lessons: (course) {
              final pending = Completer<List<ElrcLesson>>();
              requests[course.courseId] = pending;
              return pending.future;
            },
            preload: (_, __) async => synopses++,
            open: (_, __, ___) {},
          ),
        ),
      ),
    );
    expect(requests, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(requests.keys, ['0', '1']);
    requests['0']!.complete([
      ElrcLesson(
        courseId: '0',
        courseNo: 'A',
        week: '7',
        weekDay: '3',
        weekDate: '',
        section: '1',
        scheduleIds: ['a'],
      ),
    ]);
    await tester.pumpAndSettle();
    expect(requests.keys, ['0', '1', '2']);
    expect(find.text('已看 0 / 1 讲'), findsOneWidget);
    expect(find.text('第 7 周'), findsNothing);
    expect(synopses, 0);
    await tester.tap(find.text('Course 0'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('第 7 周'), findsOneWidget);
    expect(synopses, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    requests['1']!.complete([]);
    requests['2']!.complete([]);
    await tester.pump();
    expect(requests.length, 3);
  });

  testWidgets('hidden directories defer synopsis and course count requests until visible',
      (tester) async {
    const course = ElrcCourse('Alpha', 'a');
    final history = ElrcHistory('covered', prefs);
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    var summaries = 0, counts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (_, active, child) => TickerMode(enabled: active, child: child!),
            child: ElrcDirectory(
              initial: course,
              courses: const [course, ElrcCourse('Beta', 'b')],
              history: history,
              lessons: (c) async {
                if (c != course) {
                  counts++;
                  return [];
                }
                return [
                  ElrcLesson(
                    courseId: c.courseId,
                    courseNo: 'A',
                    week: '7',
                    weekDay: '3',
                    weekDate: '',
                    section: '1',
                    scheduleIds: ['a'],
                  ),
                ];
              },
              preload: (_, __) async => summaries++,
              open: (_, __, ___) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('第 7 周'), findsOneWidget);
    visible.value = false;
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect((summaries, counts), (0, 0));
    visible.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect((summaries, counts), (1, 1));
  });

  testWidgets('revalidation prioritizes the selected course and bounds background requests',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final history = ElrcHistory('reconnect', prefs);
    final connected = ValueNotifier(false);
    addTearDown(connected.dispose);
    final requests = <String, Completer<List<ElrcLesson>>>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: connected,
            builder: (_, online, __) => ElrcDirectory(
              connected: online,
              courses: [
                for (var i = 0; i < 6; i++)
                  ElrcCourse('Course $i', '$i', courseNo: online ? 'N' : 'O'),
              ],
              history: history,
              lessons: (c) {
                final result = Completer<List<ElrcLesson>>();
                requests['${c.courseNo}${c.courseId}'] = result;
                return result.future;
              },
              open: (_, __, ___) {},
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.text('Course $i').first);
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 1));
    expect(requests, isEmpty);
    connected.value = true;
    await tester.pump();
    expect(requests.keys, ['N4', 'N0', 'N1']);
    requests['N0']!.complete([]);
    await tester.pump();
    expect(requests.keys, ['N4', 'N0', 'N1', 'N2']);
    await tester.pumpWidget(const SizedBox.shrink());
    for (final request in requests.values) {
      if (!request.isCompleted) request.complete([]);
    }
    await tester.pump();
    expect(requests.length, 4);
  });

  testWidgets('lesson errors offer retry and login and recover to an empty state', (tester) async {
    var attempts = 0, logins = 0;
    const course = ElrcCourse('Alpha', 'a');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ElrcDirectory(
            initial: course,
            courses: const [course],
            history: ElrcHistory('errors', prefs),
            lessons: (_) async {
              if (attempts++ == 0) throw const ElrcException('登录已失效', needsLogin: true);
              return const [];
            },
            login: () => logins++,
            open: (_, __, ___) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TpStateCard), findsOneWidget);
    await tester.tap(find.text('重新登录'));
    expect(logins, 1);
    await tester.tap(find.text('重试加载'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('暂无课次'), findsOneWidget);
    expect(find.text('登录已失效'), findsNothing);
  });

  testWidgets(
    'directory course search uses a single-layer themed field without a TpCard wrapper on iOS',
    (tester) async {
      final storage = StorageService(prefs);
      final themeService = ThemeService(storage);
      for (final theme in [themeService.lightTheme, themeService.darkTheme]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: ElrcDirectory(
                courses: const [ElrcCourse('Alpha', 'a')],
                history: ElrcHistory('test', prefs),
                lessons: (_) async => const [],
                open: (_, __, ___) {},
              ),
            ),
          ),
        );
        final field = find.byType(TextField);
        expect(field, findsOneWidget);
        expect(find.ancestor(of: field, matching: find.byType(TpCard)), findsNothing);
        final decoration = tester.widget<TextField>(field).decoration!;
        expect(find.ancestor(of: field, matching: find.byType(TpTextField)), findsOneWidget);
        expect(decoration.border, InputBorder.none);
        expect(decoration.enabledBorder, isNull);
        expect(decoration.focusedBorder, isNull);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('course search stays sticky at the top when scrolling the directory', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final courses = [for (var i = 0; i < 30; i++) ElrcCourse('Course $i', '$i')];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ElrcDirectory(
            courses: courses,
            history: ElrcHistory('sticky', prefs),
            lessons: (_) async => const [],
            open: (_, __, ___) {},
          ),
        ),
      ),
    );
    final field = find.byType(TpTextField);
    final before = tester.getTopLeft(field);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(field, findsOneWidget);
    expect(tester.getTopLeft(field), before);
  });

  testWidgets(
    'mobile ElrcDirectory collapses inline search on scroll, floats shadowed capsule, and preserves query across resize',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 680));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final courses = [for (var i = 0; i < 30; i++) ElrcCourse('Course $i', '$i')];
      final search = TpFloatingSearchController();
      addTearDown(search.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: TpAppBar(
              title: '课程录播',
              glass: false,
              actions: [
                TpFloatingSearchAction(controller: search, tooltip: '搜索课程'),
              ],
            ),
            body: ElrcDirectory(
              courses: courses,
              history: ElrcHistory('mobile-float', prefs),
              lessons: (_) async => const [],
              open: (_, __, ___) {},
              floatingSearch: search,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsOneWidget);
      expect(find.byKey(TpFloatingSearchHost.floatingFieldKey), findsOneWidget);
      expect(find.byKey(TpFloatingSearchAction.buttonKey), findsNothing);

      // Scroll down past collapseOffset -> floating search hides and AppBar search animates in.
      await tester.drag(find.byType(ListView), const Offset(0, -320));
      await tester.pumpAndSettle();
      expect(search.isScrolledPast, isTrue);
      expect(search.isFloatingOpen, isFalse);
      expect(search.showAppBarAction, isTrue);
      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsNothing);
      expect(find.byKey(TpFloatingSearchAction.buttonKey), findsOneWidget);

      // Tap AppBar search -> floating shadowed capsule opens with no opaque backdrop.
      await tester.tap(find.byKey(TpFloatingSearchAction.buttonKey));
      await tester.pumpAndSettle();
      expect(search.isFloatingOpen, isTrue);
      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(TpFloatingSearchHost.overlayKey),
          matching: find.byType(ModalBarrier),
        ),
        findsNothing,
      );

      // Type in floating pill -> filters course list.
      await tester.enterText(
        find.descendant(
          of: find.byKey(TpFloatingSearchHost.floatingFieldKey),
          matching: find.byType(TextField),
        ),
        '29',
      );
      await tester.pumpAndSettle();
      expect(find.text('Course 29'), findsOneWidget);
      expect(find.text('Course 0'), findsNothing);

      // Resizing to wide split-pane disables floating overlay and preserves query in sticky sidebar.
      await tester.binding.setSurfaceSize(const Size(1200, 680));
      await tester.pumpAndSettle();
      expect(search.enabled, isFalse);
      expect(search.showAppBarAction, isFalse);
      expect(find.byKey(TpFloatingSearchHost.overlayKey), findsNothing);
      expect(find.byKey(TpFloatingSearchAction.buttonKey), findsNothing);
      expect(find.text('Course 29'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '29');
    },
  );
}
