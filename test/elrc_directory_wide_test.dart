import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/services/elrc_client.dart';
import 'package:techpie/services/elrc_history.dart';
import 'package:techpie/services/elrc_settings.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/widgets/design_system/design_system.dart';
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
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    loading.complete(lessons);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    expect(preloads, inExclusiveRange(0, lessons.length));
    expect(find.text('短文'), findsOneWidget);
    expect(find.text('展开全文'), findsOneWidget);
    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(long)).maxLines, isNull);
    expect(opened, 0);
    await tester.enterText(find.byType(TextField), 'Bet');
    await tester.pumpAndSettle();
    expect(find.text(long), findsOneWidget);
    await tester.tap(find.text(b.name));
    await tester.pumpAndSettle();
    expect(find.text('暂无课次'), findsOneWidget);
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(a.name));
    await tester.pumpAndSettle();
    expect(loads, 2);
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(long)).maxLines, 3);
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
        expect(decoration.border, isNull);
        expect(decoration.enabledBorder, isNull);
        expect(decoration.focusedBorder, isNull);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
