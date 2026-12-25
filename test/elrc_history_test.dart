import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/services/elrc_client.dart';
import 'package:techpie/services/elrc_history.dart';
import 'package:techpie/widgets/elrc_directory.dart';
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
    expect(find.text(elrcDate(l)), findsOneWidget);
    await tester.tap(find.text(elrcDate(l)));
    expect(opened, l);
    await tester.tap(find.text(c.name));
    await tester.pumpAndSettle();
    expect(find.text(elrcDate(l)), findsNothing);
    await tester.tap(find.text(c.name));
    await tester.pumpAndSettle();
    expect(count, 1);
    await tester.tap(find.byTooltip('收藏课程'));
    await tester.pumpAndSettle();
    expect(ElrcHistory('local', prefs).favorites, contains(courseKey(c)));
  });
}
