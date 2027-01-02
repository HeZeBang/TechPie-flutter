import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/services/elrc_client.dart';
import 'package:techpie/services/elrc_history.dart';
import 'package:techpie/widgets/elrc_directory.dart';
import 'package:techpie/widgets/elrc_directory_swipe.dart';
import 'package:techpie/widgets/elrc_history_view.dart';
import 'package:video_player/video_player.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const c = ElrcCourse('示例课程', 'example');
  final l = ElrcLesson(
    courseId: c.courseId,
    courseNo: 'demo',
    week: '1',
    weekDay: '2',
    weekDate: '2025-04-01',
    section: '1-2',
    scheduleIds: ['b', 'a'],
  );
  final key = lessonKey(c, l);
  late SharedPreferences prefs;
  late ElrcHistory history;
  late ElrcSession session;
  var ms = 0;
  void watch(int t, {bool playing = true, double speed = 1, bool completed = false}) {
    session.sample(
      VideoPlayerValue(
        duration: const Duration(seconds: 100),
        isInitialized: true,
        position: Duration(milliseconds: t),
        isPlaying: playing,
        playbackSpeed: speed,
        isCompleted: completed,
      ),
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    history = ElrcHistory('local', prefs);
    ms = 0;
    session = history.start(c, l, clock: () => ms);
  });
  tearDown(() {
    session.finish();
  });
  test('seek gaps, repeats, pauses and 2x speed have distinct coverage and wall times', () {
    watch(0);
    ms = 1000;
    watch(1000);
    session.seek();
    watch(30000, speed: 2);
    ms = 2000;
    watch(32000, playing: false);
    ms = 9000;
    watch(0);
    ms = 10000;
    watch(1000);
    final w = history.lookup(key)!;
    expect(w.ranges, [(0, 1000), (30000, 32000)]);
    expect(w.elapsed, 3000);
    expect(w.position, 1000);
    expect(elrcDate(l), '4月1日 · 星期二 · 第1周 · 1-2节');
    expect(elrcDate(l, compact: true), '4/1 周二 · 1-2节');
  });
  test('only interrupted sessions prompt on a different launch, progress always resumes', () {
    watch(0);
    ms = 1000;
    watch(1000);
    expect(history.interrupted, isNull);
    final cold = ElrcHistory('local', prefs);
    expect(cold.interrupted?.id, key);
    expect(ElrcHistory('other', prefs).items, isEmpty);
    cold.dismiss();
    expect(ElrcHistory('local', prefs).interrupted, isNull);
    expect(cold.lookup(key)?.position, 1000);
    ms = 5000;
    watch(5000);
    session.finish();
    final next = ElrcHistory('local', prefs);
    expect(next.interrupted, isNull);
    final resumed = next.start(c, l);
    expect(resumed.initialPosition.inSeconds, 5);
    resumed.finish();
    next.remove(key);
    expect(ElrcHistory('local', prefs).items, isEmpty);
  });
  test('background flush, completion, opt-out and corrupt history', () {
    watch(0);
    ms = 1000;
    watch(1000);
    ms = 2000;
    watch(2000);
    session.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(ElrcHistory('local', prefs).interrupted?.position, 2000);
    history.settings.reminders = false;
    expect(ElrcHistory('local', prefs).interrupted, isNull);
    history.settings.reminders = true;
    session.seek();
    watch(100000, playing: false, completed: true);
    final after = ElrcHistory('local', prefs);
    expect(after.interrupted, isNull);
    expect(after.lookup(key)!.completed, isTrue);
    final next = after.start(c, l);
    expect(next.initialPosition, Duration.zero);
    next.finish();
    expect(elrcAccount('user', 'id1'), isNot(elrcAccount('user', 'id2')));
  });
  test('malformed local entries never make the player unavailable', () async {
    await prefs.setString('elrc.v1.local.history', '{broken');
    expect(ElrcHistory('local', prefs).items, isEmpty);
    await prefs.setString('elrc.v1.local.history', '{"items":[{},null]}');
    expect(ElrcHistory('local', prefs).items, isEmpty);
  });

  test('favorite metadata is account-scoped, ordered and independent from history', () async {
    await prefs.setStringList('elrc.v1.local.history.stars', [courseKey(c)]);
    expect(ElrcHistory('local', prefs).favorites, isEmpty);
    const other = ElrcCourse('另一门课', 'other');
    final lesson = ElrcLesson(
      courseId: other.courseId,
      courseNo: 'B',
      week: '10',
      weekDay: '3',
      weekDate: '',
      section: '3',
      scheduleIds: ['other'],
    );
    history.toggleFavorite(c, l, number: 2);
    history.toggleFavorite(other, lesson, number: 6);
    watch(0);
    session.finish();
    history.remove();
    final restored = ElrcHistory('local', prefs);
    expect(restored.items, isEmpty);
    expect(restored.favorites.map((item) => item.name), [other.name, c.name]);
    expect(restored.favorites.first.number, 6);
    expect(restored.favorites.first.code, 'B');
    expect(ElrcHistory('other', prefs).favorites, isEmpty);
    restored.removeFavorite(key);
    expect(ElrcHistory('local', prefs).favorites.single.course, courseKey(other));
  });

  test('real week, weekday and period order drive stable lesson numbers and totals', () {
    ElrcLesson row(String week, String day, String section) => ElrcLesson(
          courseId: c.courseId,
          courseNo: 'A',
          week: week,
          weekDay: day,
          weekDate: '',
          section: section,
          scheduleIds: ['$week-$day-$section'],
        );
    final last = row('10', '星期一', '3');
    final first = row('2', '周一', '2-3');
    final later = row('2', '星期三', '1');
    final sameDay = row('2', '1', '10-11');
    final source = [last, later, sameDay, first, first];
    final result = history.catalogue(c, source);
    expect(result, [first, sameDay, later, last]);
    expect(source.first, last);
    expect(history.catalogue(c, result), same(result));
    expect(result.byId[lessonKey(c, later)], same(later));
    expect(ElrcHistory('local', prefs).lessonCount(courseKey(c)), 4);
    expect(ElrcHistory('other', prefs).lessonCount(courseKey(c)), isNull);
    final recording = history.start(c, last);
    expect(recording.watch.number, 4);
    recording.finish();
  });

  testWidgets('full swipe arms once, cancels on retreat and toggles only on release',
      (tester) async {
    final feedback = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    const hapticChannel = MethodChannel('techpie/feedback');
    messenger.setMockMethodCallHandler(hapticChannel, (call) async {
      if (call.method == 'play') {
        feedback.add((call.arguments as Map<Object?, Object?>)['id'] as String);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(hapticChannel, null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: ElrcDirectory(
              initial: c,
              courses: const [c],
              history: history,
              lessons: (_) async => [l],
              open: (_, __, ___) => fail('swiping must not open the player'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final row = find.byType(ElrcLessonSwipe);
    expect(find.descendant(of: row, matching: find.byType(TpDismissible)), findsOneWidget);
    final width = tester.getSize(row).width;
    final start = tester.getTopLeft(row) + const Offset(12, 20);
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(24, 0));
    await gesture.moveBy(Offset(width * .18, 0));
    await tester.pump();
    expect(find.text('收藏课次'), findsOneWidget);
    final softBg = (tester
            .widget<AnimatedContainer>(find.byKey(TpDismissible.revealBackgroundKey))
            .decoration! as BoxDecoration)
        .color;
    await gesture.moveBy(Offset(width * .28, 0));
    await tester.pump();
    final armedBg = (tester
            .widget<AnimatedContainer>(find.byKey(TpDismissible.revealBackgroundKey))
            .decoration! as BoxDecoration)
        .color;
    expect(armedBg, isNot(equals(softBg)));
    expect(history.favorites, isEmpty);
    await gesture.moveBy(Offset(-width * .30, 0));
    await tester.pump();
    final retreatedBg = (tester
            .widget<AnimatedContainer>(find.byKey(TpDismissible.revealBackgroundKey))
            .decoration! as BoxDecoration)
        .color;
    expect(retreatedBg, equals(softBg));
    await gesture.moveBy(Offset(width * .32, 0));
    await tester.pump();
    expect(feedback, contains('selection'));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(history.isFavorite(key), isTrue);
    expect(feedback, contains('success'));
    expect(find.text('收藏课次'), findsNothing);
    final remove = await tester.startGesture(start);
    await remove.moveBy(const Offset(24, 0));
    await remove.moveBy(Offset(width * .55, 0));
    await tester.pump();
    expect(find.text('取消收藏'), findsOneWidget);
    await remove.cancel();
    await tester.pumpAndSettle();
    expect(history.isFavorite(key), isTrue);
    await tester.dragFrom(start, Offset(width * .6, 0));
    await tester.pumpAndSettle();
    expect(history.isFavorite(key), isFalse);
    expect(find.text('取消收藏'), findsNothing);
  });

  testWidgets('continue card, history stats and favorites use the same watch', (tester) async {
    history.catalogue(c, [l]);
    history.toggleFavorite(c, l, number: 1);
    watch(0);
    ms = 5000;
    watch(5000);
    session.finish();
    ElrcWatch? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ElrcDirectory(
            courses: const [c],
            history: history,
            lessons: (_) async => [l],
            open: (_, __, ___) {},
            resume: (w) => opened = w,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('继续观看 · ${c.name}'), findsOneWidget);
    expect(find.text('5%'), findsOneWidget);
    await tester.tap(find.text('续播'));
    expect(opened?.id, key);
    await tester.pumpWidget(
      MaterialApp(home: ElrcHistoryView(history: history, allowed: {courseKey(c)})),
    );
    await tester.pumpAndSettle();
    expect(find.text('实际学习'), findsOneWidget);
    expect(find.text('已看课次'), findsOneWidget);
    expect(find.text('00:05'), findsOneWidget);
    expect(find.text('停在 00:05'), findsOneWidget);
    expect(tester.widget<TpProgressBar>(find.byType(TpProgressBar)).progress, .05);
    await tester.pumpWidget(
      MaterialApp(
        home: ElrcFavoritesView(
          history: history,
          allowed: {courseKey(c)},
          summary: (item) async => '已收藏课次的完整简介',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('第 1 讲'), findsOneWidget);
    expect(find.text('已收藏课次的完整简介'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '无匹配课程');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的收藏课次'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消收藏'));
    await tester.pumpAndSettle();
    expect(find.text('暂未收藏单节课'), findsOneWidget);
    expect(history.items.single.id, key);
  });

  testWidgets('secondary click offers the same action in the narrow player directory',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(240, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ElrcDirectory(
            compact: true,
            active: key,
            initial: c,
            courses: const [c],
            history: history,
            lessons: (_) async => [l],
            open: (_, __, ___) => fail('the context menu must not play the lesson'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['收藏课次', '取消收藏']) {
      await tester.tap(
        find.byType(ElrcLessonSwipe),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(TpPopupMenuButton.menuKey), findsOneWidget);
      expect(find.byType(PopupMenuItem<bool>), findsNothing);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(history.isFavorite(key), label == '收藏课次');
    }
  });

  testWidgets('course expands inline and retains its fetched lessons after collapse',
      (tester) async {
    int count = 0;
    ElrcLesson? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ElrcDirectory(
            courses: const [c],
            history: history,
            lessons: (_) async {
              count++;
              return [l];
            },
            open: (_, lesson, __) => opened = lesson,
          ),
        ),
      ),
    );
    await tester.tap(find.text(c.name));
    await tester.pumpAndSettle();
    expect(find.text(elrcDate(l, compact: true)), findsOneWidget);
    await tester.tap(find.text(elrcDate(l, compact: true)));
    expect(opened, l);
    await tester.tap(find.text(c.name));
    await tester.pumpAndSettle();
    expect(find.text(elrcDate(l, compact: true)), findsNothing);
    await tester.tap(find.text(c.name));
    await tester.pumpAndSettle();
    expect(count, 1);
    expect(find.byTooltip('收藏课程'), findsNothing);
    expect(find.text('第 1 周'), findsOneWidget);
    expect(find.text('第 1 讲'), findsOneWidget);
    expect(find.text('已看 0 / 1 讲'), findsOneWidget);
    final row = find.byType(ElrcLessonSwipe);
    final rowWidth = tester.getSize(row).width;
    await tester.drag(row, const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(find.text('收藏课次'), findsNothing);
    await tester.drag(row, Offset(rowWidth * 0.18, 0));
    await tester.pumpAndSettle();
    expect(history.favorites, isEmpty);
    await tester.drag(row, Offset(rowWidth * 0.55, 0));
    await tester.pumpAndSettle();
    expect(find.text('已收藏'), findsOneWidget);
    final saved = ElrcHistory('local', prefs).favorites.single;
    expect(saved.id, key);
    expect(saved.course, courseKey(c));
    expect(saved.number, 1);
    expect(saved.title, elrcDate(l));
    expect(ElrcHistory('other', prefs).favorites, isEmpty);
  });

  testWidgets('ElrcFavoritesView animates floating search on scroll and filters via floating pill',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final allowed = <String>{};
    for (var i = 0; i < 16; i++) {
      final course = ElrcCourse('收藏课程 $i', 'fav-$i', courseNo: 'CS1$i');
      final lesson = ElrcLesson(
        courseId: course.courseId,
        courseNo: course.courseNo!,
        week: '${i + 1}',
        weekDay: '1',
        weekDate: '',
        section: '1-2',
        scheduleIds: ['fav-$i'],
      );
      allowed.add(courseKey(course));
      history.toggleFavorite(course, lesson, number: i + 1);
    }

    await tester.pumpWidget(
      MaterialApp(
        home: ElrcFavoritesView(history: history, allowed: allowed),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(TpFloatingSearchHost.overlayKey), findsOneWidget);
    expect(find.byKey(TpFloatingSearchHost.floatingFieldKey), findsOneWidget);
    expect(find.byKey(TpFloatingSearchAction.buttonKey), findsNothing);

    await tester.drag(find.byType(ListView), const Offset(0, -320));
    await tester.pumpAndSettle();

    expect(find.byKey(TpFloatingSearchAction.buttonKey), findsOneWidget);
    expect(find.byKey(TpFloatingSearchHost.overlayKey), findsNothing);

    await tester.tap(find.byKey(TpFloatingSearchAction.buttonKey));
    await tester.pumpAndSettle();

    expect(find.byKey(TpFloatingSearchHost.overlayKey), findsOneWidget);
    expect(find.byKey(TpFloatingSearchHost.floatingFieldKey), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(TpFloatingSearchHost.overlayKey),
        matching: find.byType(ModalBarrier),
      ),
      findsNothing,
    );

    await tester.enterText(
      find.descendant(
        of: find.byKey(TpFloatingSearchHost.floatingFieldKey),
        matching: find.byType(TextField),
      ),
      'CS115',
    );
    await tester.pumpAndSettle();
    expect(find.text('收藏课程 15'), findsOneWidget);
    expect(find.text('收藏课程 0'), findsNothing);
  });
}
