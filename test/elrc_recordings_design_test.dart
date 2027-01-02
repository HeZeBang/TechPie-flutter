import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as windows;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/components/tp_chip.dart';
import 'package:techpie/components/tp_dismissible.dart';
import 'package:techpie/models/third_party_account.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/pages/elrc_player_page.dart';
import 'package:techpie/pages/elrc_recordings_page.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/campus_card_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/ecard_bind_service.dart';
import 'package:techpie/services/egate_app_service.dart';
import 'package:techpie/services/elrc_client.dart';
import 'package:techpie/services/elrc_history.dart';
import 'package:techpie/services/elrc_material_source.dart';
import 'package:techpie/services/elrc_study.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/oa_gym_service.dart';
import 'package:techpie/services/schedule_service.dart';
import 'package:techpie/services/service_provider.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/student_allowance_service.dart';
import 'package:techpie/services/sync_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';
import 'package:techpie/services/update_service.dart';
import 'package:techpie/widgets/adaptive_feedback.dart';
import 'package:techpie/widgets/design_system/design_system.dart';
import 'package:techpie/widgets/elrc_history_view.dart';
import 'package:techpie/widgets/elrc_study_search.dart';
import 'package:video_player/video_player.dart' show VideoPlayer, VideoPlayerValue;
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:webview_core/webview_core.dart' as desktop;
import 'package:webview_flutter/webview_flutter.dart' show WebViewController, WebViewWidget;
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

const _portal = 'https://elrc.shanghaitech.edu.cn/learn/videoreview?type=1';

void main() {
  testWidgets(
    'a warm directory is searchable before login and revalidates before fetching lessons',
    (tester) async {
      final oldBrowser = WebViewPlatform.instance;
      addTearDown(() {
        if (oldBrowser != null) WebViewPlatform.instance = oldBrowser;
      });
      var revision = 1;
      final browser = _Browser(
        responseData: (uri) => switch (uri.path) {
          '/learn/v1/course/video/review/1' => {
              'page': 1,
              'size': 50,
              'total': revision == 1 ? 2 : 1,
              'results': [
                {'courseId': 'live', 'courseName': revision == 1 ? 'Warm A' : 'Warm B'},
                if (revision == 1) {'courseId': 'removed', 'courseName': 'Retired'},
              ],
            },
          '/learn/v1/course/recording/video/info' => {
              'courseId': 'live',
              'recordingVideoInfoShows': <Object>[],
            },
          _ => throw StateError('Unexpected request'),
        },
      );
      WebViewPlatform.instance = browser;
      final auth = await _pumpRecordingsPage(
        tester,
        idsAccount: ThirdPartyAccount(
          platform: ThirdPartyPlatform.ids,
          account: 'ids-1',
          token: '',
          raw: const {'authMethod': 'passkey', 'tgc': 'test-ticket'},
          boundAt: DateTime(2026),
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => const ElrcRecordingsPage()),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
      }

      Future<void> authorize() async {
        browser.delegate.pageStarted!(_portal);
        browser.delegate.pageFinished!(_portal);
        await tester.pumpAndSettle();
      }

      await open();
      expect(find.text('Warm A'), findsNothing);
      await authorize();
      expect(find.text('Warm A'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      revision++;
      await open();
      expect(find.text('上次同步的课程'), findsOneWidget);
      expect(find.text('Warm A'), findsOneWidget);
      await tester.tap(find.text('Retired'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'Warm');
      await tester.pump();
      await tester.tap(find.text('Warm A'));
      await tester.pump(const Duration(seconds: 2));
      expect(browser.controller.scripts, isEmpty);
      expect(find.text('课程同步后显示课次'), findsOneWidget);
      await authorize();
      expect(find.text('Warm B'), findsOneWidget);
      expect(find.text('Warm A'), findsNothing);
      expect(find.text('上次同步的课程'), findsNothing);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'Warm');
      expect(
        browser.controller.scripts.where((s) => s.contains('recording/video/info')),
        hasLength(1),
      );
      expect(browser.controller.scripts.any((s) => s.contains('courseId=removed')), isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await open();
      expect(find.text('Warm B'), findsOneWidget);
      auth.idsNode.setAccount(null);
      await tester.pump();
      expect(find.text('Warm B'), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      expect(browser.controller.scripts, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('a stalled WebView dispatch times out and page failure releases pending callers',
      (tester) async {
    final previous = WebViewPlatform.instance;
    final browser = _Browser(responseData: (_) => {'description': '示例资料'});
    WebViewPlatform.instance = browser;
    addTearDown(() {
      if (previous != null) WebViewPlatform.instance = previous;
    });
    final client = ElrcClient(WebViewController());
    addTearDown(client.dispose);
    await client.initialize();
    const course = ElrcCourse('示例课程', 'fixture');
    Future<Object?> request() => client.readMaterial(course, '/fixture/text');
    Matcher failsWith(ElrcConnectionIssue issue) =>
        throwsA(isA<ElrcException>().having((e) => e.issue, 'issue', issue));

    final stalled = browser.controller.stalled = Completer<void>();
    final deadline = expectLater(request(), failsWith(ElrcConnectionIssue.timeout));
    await tester.pump(const Duration(seconds: 26));
    await deadline;
    final pending = expectLater(request(), failsWith(ElrcConnectionIssue.page));
    await tester.pump();
    client.pageFailed(ElrcConnectionIssue.page);
    await pending;
    await expectLater(request(), failsWith(ElrcConnectionIssue.page));
    stalled.complete();
    browser.controller.stalled = null;
    client.pageReady();
    expect(await request(), {'description': '示例资料'});
    for (final code in [408, 504, 503]) {
      browser.controller.status = code;
      await expectLater(
        request(),
        failsWith(
          code == 503 ? ElrcConnectionIssue.network : ElrcConnectionIssue.timeout,
        ),
      );
    }
  });

  test('study and playback share camera metadata, never signed addresses or failed requests',
      () async {
    final previous = WebViewPlatform.instance;
    var cameraRequests = 0, fileRequests = 0;
    var brokenFile = false, brokenCamera = false;
    var elapsed = Duration.zero;
    final browser = _Browser(
      responseData: (uri) {
        switch (uri.path) {
          case '/rman/v1/search/new/relation/videos':
            cameraRequests++;
            return {
              'data': [
                if (!brokenCamera)
                  {'contentId_': 'screen-id', 'seat': 'screen', 'downloadAddress': '/unused'},
              ],
            };
          case '/rman/v1/entity/download/fileinfo':
            fileRequests++;
            return [
              {
                'contentId': brokenFile ? 'wrong' : 'screen-id',
                'fileGroups': [
                  {
                    'files': [
                      {'fileAddress': '/clip-$fileRequests.mp4'},
                    ],
                  },
                ],
              },
            ];
          default:
            throw StateError('Unexpected lookup');
        }
      },
    );
    WebViewPlatform.instance = browser;
    addTearDown(() {
      if (previous != null) WebViewPlatform.instance = previous;
    });
    final client = ElrcClient(WebViewController(), elapsed: () => elapsed);
    addTearDown(client.dispose);
    await client.initialize();
    const course = ElrcCourse('示例', 'c');
    ElrcLesson lesson([String id = 'a']) => ElrcLesson(
          courseId: 'c',
          courseNo: '01',
          week: '1',
          weekDay: '1',
          weekDate: '',
          section: '1',
          scheduleIds: [id],
        );
    final preview = client.studyCameras(course, lesson());
    final first = client.sources(course, lesson());
    expect(await preview, {'screen-id': '屏幕画面'});
    expect((await first).single.uri.path, '/clip-1.mp4');
    expect((await client.sources(course, lesson())).single.uri.path, '/clip-2.mp4');
    expect((cameraRequests, fileRequests), (1, 2));
    await client.studyCameras(course, lesson('b'));
    expect(cameraRequests, 2);
    elapsed = const Duration(minutes: 2);
    await client.studyCameras(course, lesson());
    expect(cameraRequests, 3);
    brokenFile = true;
    await expectLater(client.sources(course, lesson()), throwsA(isA<ElrcException>()));
    brokenFile = false;
    await client.sources(course, lesson());
    expect((cameraRequests, fileRequests), (4, 4));
    client.pageFailed(ElrcConnectionIssue.page);
    await expectLater(client.studyCameras(course, lesson()), throwsA(isA<ElrcException>()));
    client.pageReady();
    brokenCamera = true;
    await expectLater(client.studyCameras(course, lesson()), throwsA(isA<ElrcException>()));
    brokenCamera = false;
    await client.studyCameras(course, lesson());
    expect(cameraRequests, 6);
    await expectLater(
      client.sources(const ElrcCourse('other', 'other'), lesson()),
      throwsA(isA<ElrcException>()),
    );
    expect(fileRequests, 4);
    for (var i = 0; i < 32; i++) {
      await client.studyCameras(course, lesson('additional-$i'));
    }
    await client.studyCameras(course, lesson());
    expect(cameraRequests, 39);
    client.dispose();
    await expectLater(client.studyCameras(course, lesson()), throwsA(isA<ElrcException>()));
  });

  test('material camera IDs follow client expiry, failed selections and page changes', () async {
    final previous = WebViewPlatform.instance;
    var now = Duration.zero;
    var lookups = 0;
    final requests = <String>[];
    final browser = _Browser(
      responseData: (uri) {
        if (uri.path.endsWith('/relation/videos')) {
          lookups++;
          return {
            'data': [
              {'contentId_': 'id-$lookups', 'seat': lookups == 4 ? 'teacher' : 'screen'},
            ],
          };
        }
        if (uri.path.endsWith('/keywordAndAbstract')) {
          requests.add(uri.queryParameters['videoId']!);
          return {'description': '模拟摘要'};
        }
        throw StateError('Unexpected request');
      },
    );
    WebViewPlatform.instance = browser;
    addTearDown(() {
      if (previous != null) WebViewPlatform.instance = previous;
    });
    final client = ElrcClient(WebViewController(), elapsed: () => now);
    addTearDown(client.dispose);
    await client.initialize();
    final source = ElrcMaterialSource(client);
    const course = ElrcCourse('示例', 'c');
    final lesson = ElrcLesson(
      courseId: 'c',
      courseNo: '01',
      week: '1',
      weekDay: '1',
      weekDate: '',
      section: '1',
      scheduleIds: ['a'],
    );
    Future<Object?> fetch([String selected = '']) =>
        source.fetch(course, lesson, ElrcStudyKind.summary, selected);
    await fetch();
    await fetch('屏幕画面');
    expect(requests, ['id-1', 'id-1']);
    expect(lookups, 1);
    final stale = await client.studyCameras(course, lesson);
    client.pageReady();
    await fetch();
    expect(requests.last, 'id-2');
    client.invalidateStudyCameras(course, lesson, stale);
    await fetch();
    expect(requests.last, 'id-2');
    expect(lookups, 2);
    now = const Duration(minutes: 2);
    await fetch();
    expect(requests.last, 'id-3');
    await expectLater(fetch('教师画面'), throwsA(isA<ElrcException>()));
    await fetch('教师画面');
    expect(requests.last, 'id-4');
    expect(lookups, 4);
  });

  test('the web bridge separates text from images and blocks off-site requests', () async {
    final previous = WebViewPlatform.instance;
    final browser = _Browser(responseData: (uri) => {'description': '示例资料'});
    WebViewPlatform.instance = browser;
    addTearDown(() {
      if (previous != null) WebViewPlatform.instance = previous;
    });
    final client = ElrcClient(WebViewController());
    addTearDown(client.dispose);
    await client.initialize();
    const course = ElrcCourse('示例课程', 'fixture');
    final materials = await client.readMaterial(course, '/fixture/text');
    expect(materials, {'description': '示例资料'});
    final image = await client.readSlide(Uri.parse('/fixture/image'));
    expect(image, [1, 2, 3]);
    final scripts = browser.controller.scripts;
    expect(scripts.first, contains('await response.text()'));
    expect(scripts.first, isNot(contains('response.blob()')));
    expect(scripts.last, contains('await response.blob()'));
    expect(scripts.last, isNot(contains('response.text()')));
    for (final script in scripts) {
      expect(script, contains("credentials: 'same-origin'"));
      expect(script, contains("redirect: 'error'"));
    }
    expect(await client.readSlide(Uri.parse('https://example.invalid/image')), isNull);
    expect(
      () => client.readMaterial(course, '//example.invalid/fixture'),
      throwsA(isA<ElrcException>()),
    );
    expect(scripts, hasLength(2));
  });

  for (final action in ['正常退出', '关闭', '滑动', '停用', '切换账号']) {
    testWidgets('首页续播提醒 · $action', (tester) async {
      final account = elrcAccount('test-techpie', 'test-ids');
      final auth = await _pumpRecordingsPage(
        tester,
        idsAccount: ThirdPartyAccount(
          platform: ThirdPartyPlatform.ids,
          account: 'test-ids',
          token: '',
          raw: const {},
          boundAt: DateTime(2026),
        ),
        home: const Scaffold(body: Column(children: [ElrcContinueBanner()])),
        seed: (prefs) {
          final previous = ElrcHistory(account, prefs);
          final session = previous.start(
            const ElrcCourse('示例课程', 'test'),
            ElrcLesson(
              courseId: 'test',
              courseNo: 'A',
              week: '3',
              weekDay: '星期一',
              weekDate: '',
              section: '1-2',
              scheduleIds: ['a'],
            ),
          );
          addTearDown(session.finish);
          session.sample(
            const VideoPlayerValue(
              duration: Duration(hours: 1),
              position: Duration(minutes: 12, seconds: 5),
              isInitialized: true,
              isPlaying: true,
            ),
          );
          if (action == '正常退出') session.finish();
        },
      );
      await tester.pumpAndSettle();
      final history = await ElrcHistory.open(account);
      if (action != '正常退出') {
        expect(find.text('继续观看 · 示例课程'), findsOneWidget);
        final swipe = find.byType(TpDismissible);
        final card = tester.widget<TpCard>(
          find.descendant(of: swipe, matching: find.byType(TpCard)),
        );
        expect(card.borderRadius, greaterThan(0));
        expect(
          tester.widget<TpDismissible>(swipe).borderRadius,
          BorderRadius.circular(card.borderRadius),
        );
        expect(find.textContaining('第3周 星期一 · 1-2节  ·  停在 12:05'), findsOneWidget);
      }
      switch (action) {
        case '关闭':
          await tester.tap(find.byTooltip('关闭续播提醒'));
        case '滑动':
          await tester.drag(find.byType(TpDismissible), const Offset(-680, 0));
        case '停用':
          history.settings.reminders = false;
        case '切换账号':
          auth.idsNode.setAccount(null);
      }
      await tester.pumpAndSettle();
      expect(find.byType(TpDismissible), findsNothing);
      expect(tester.getSize(find.byType(ElrcContinueBanner)).height, 0);
      expect(history.items.single.position, 725000);
      if (action != '切换账号') expect(history.interrupted, isNull);
    });
  }

  testWidgets(
    'Linux opens native ELRC login, supports cancel and retry, then loads courses',
    (tester) async {
      const channel = MethodChannel('com.infradise.webview_core');
      const sessionChannel = MethodChannel('techpie/elrc_media');
      const loginChannel = MethodChannel('techpie/uni_auth');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      late Map<Object?, Object?> creation;
      final logins = <String>[];
      late Completer<String> login;
      final calls = <String>[];
      final loads = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'create') {
          creation = call.arguments as Map<Object?, Object?>;
        } else if (call.method == 'loadRequest') {
          loads.add(call.arguments['url'] as String);
        }
        return null;
      });
      messenger.setMockMethodCallHandler(loginChannel, (call) {
        expect(call.method, 'authenticateElrc');
        logins.add(call.arguments['url'] as String);
        login = Completer<String>();
        return login.future;
      });
      messenger.setMockMethodCallHandler(sessionChannel, (call) async {
        expect(call.method, 'clearSession');
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      addTearDown(() => messenger.setMockMethodCallHandler(sessionChannel, null));
      addTearDown(() => messenger.setMockMethodCallHandler(loginChannel, null));

      await _pumpRecordingsPage(tester);
      await tester.pump();
      expect(creation['initialUrl'], _portal);
      expect(find.byType(desktop.WebViewWidget), findsNothing);

      Future<void> notify(String method, [Map<String, Object?> arguments = const {}]) =>
          messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(
              MethodCall(method, {
                'controllerId': creation['controllerId'],
                ...arguments,
              }),
            ),
            null,
          );

      await notify('onViewCreated');
      await notify('onPageStarted', {'url': _portal});
      await notify('onPageFinished', {'url': _portal});
      expect(calls, contains('runJavaScript'));
      await notify('onJavaScriptMessage', {
        'channel': 'TechPieElrc',
        'message': jsonEncode({
          'id': 1,
          'status': 200,
          'body': jsonEncode({
            'data': {'page': 1, 'total': 0, 'size': 50, 'results': <Object?>[]},
          }),
        }),
      });
      await tester.pump();
      final loginUri = Uri.parse(logins.single);
      expect(loginUri.host, 'elrc.shanghaitech.edu.cn');
      expect(loginUri.path, '/unifiedlogin/v1/loginmanage/login/direction');
      expect(loginUri.queryParameters['redirect_url'], _portal);
      expect(find.text('请在登录窗口完成校园认证'), findsOneWidget);
      expect(find.byType(desktop.WebViewWidget), findsNothing);

      login.completeError(PlatformException(code: 'CANCELLED'));
      await tester.pump();
      expect(find.text('已取消课程录播登录'), findsOneWidget);
      await tester.tap(find.text('重新加载'));
      await tester.pump();
      expect(logins, [loginUri.toString(), loginUri.toString()]);

      login.complete('');
      await tester.pump();
      expect(loads, [_portal]);
      await notify('onPageStarted', {'url': _portal});
      await notify('onPageFinished', {'url': _portal});
      await notify('onJavaScriptMessage', {
        'channel': 'TechPieElrc',
        'message': jsonEncode({
          'id': 2,
          'status': 200,
          'body': jsonEncode({
            'data': {
              'page': 1,
              'total': 1,
              'size': 50,
              'results': [
                {'courseName': 'Computer Networks', 'courseId': 'course-1'},
              ],
            },
          }),
        }),
      });
      await tester.pump();

      expect(find.text('Computer Networks'), findsOneWidget);
      expect(find.byType(desktop.WebViewWidget), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'Linux waits for IDS cookies, tries ELRC sign-in silently, and clears on unbind',
    (tester) async {
      const webViewChannel = MethodChannel('com.infradise.webview_core');
      const sessionChannel = MethodChannel('techpie/elrc_media');
      const loginChannel = MethodChannel('techpie/uni_auth');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final sessionCalls = <MethodCall>[];
      final loginCalls = <MethodCall>[];
      final creations = <Map<Object?, Object?>>[];
      final loads = <String>[];
      final write = Completer<void>();
      final clearAfterUnbind = Completer<void>();
      messenger.setMockMethodCallHandler(sessionChannel, (call) async {
        sessionCalls.add(call);
        if (call.method == 'setIdsCookie') await write.future;
        if (sessionCalls.length == 3) await clearAfterUnbind.future;
        return null;
      });
      messenger.setMockMethodCallHandler(webViewChannel, (call) async {
        if (call.method == 'create') {
          creations.add(call.arguments as Map<Object?, Object?>);
        } else if (call.method == 'loadRequest') {
          loads.add(call.arguments['url'] as String);
        }
        return null;
      });
      messenger.setMockMethodCallHandler(loginChannel, (call) async {
        loginCalls.add(call);
        throw PlatformException(code: 'CANCELLED');
      });
      for (final channel in [webViewChannel, sessionChannel, loginChannel]) {
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }

      final auth = await _pumpRecordingsPage(
        tester,
        idsAccount: ThirdPartyAccount(
          platform: ThirdPartyPlatform.ids,
          account: 'test-ids',
          token: '',
          raw: const {'authMethod': 'passkey', 'tgc': 'test-linux-ticket'},
          boundAt: DateTime(2026),
        ),
      );
      await tester.pump();
      expect(sessionCalls.map((call) => call.method), ['clearSession', 'setIdsCookie']);
      expect(sessionCalls.last.arguments, {
        'name': 'CASTGC',
        'value': 'test-linux-ticket',
      });
      expect(creations, isEmpty);

      write.complete();
      await tester.pump();
      expect(creations.single['initialUrl'], _portal);

      Future<void> notify(String method, [Map<String, Object?> arguments = const {}]) =>
          messenger.handlePlatformMessage(
            webViewChannel.name,
            webViewChannel.codec.encodeMethodCall(
              MethodCall(method, {
                'controllerId': creations.single['controllerId'],
                ...arguments,
              }),
            ),
            null,
          );

      Future<void> deliverCourses(int id, List<Map<String, String>> courses) async {
        await notify('onPageStarted', {'url': _portal});
        await notify('onPageFinished', {'url': _portal});
        await notify('onJavaScriptMessage', {
          'channel': 'TechPieElrc',
          'message': jsonEncode({
            'id': id,
            'status': 200,
            'body': jsonEncode({
              'data': {
                'page': 1,
                'size': 50,
                'total': courses.length,
                'results': courses,
              },
            }),
          }),
        });
        await tester.pump();
      }

      await notify('onViewCreated');
      await deliverCourses(1, []);
      final loginUri = Uri.parse(loads.single);
      expect(loginUri.path, '/unifiedlogin/v1/loginmanage/login/direction');
      expect(loginUri.queryParameters['redirect_url'], _portal);
      expect(loginCalls, isEmpty);

      await deliverCourses(2, [
        {'courseName': 'Computer Networks', 'courseId': 'course-1'},
      ]);
      expect(find.text('Computer Networks'), findsOneWidget);
      expect(loginCalls, isEmpty);

      auth.idsNode.setAccount(null);
      await tester.pump();
      expect(sessionCalls.map((call) => call.method), [
        'clearSession',
        'setIdsCookie',
        'clearSession',
      ]);
      expect(creations, hasLength(1));
      clearAfterUnbind.complete();
      await tester.pump();
      expect(creations, hasLength(2));
      expect(creations.last['initialUrl'], _portal);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'Windows installs the current IDS session before loading ELRC',
    (tester) async {
      final browser = _WindowsBrowser();
      final previousPlatform = windows.InAppWebViewPlatform.instance;
      windows.InAppWebViewPlatform.instance = browser;
      if (previousPlatform != null) {
        addTearDown(() => windows.InAppWebViewPlatform.instance = previousPlatform);
      }

      final auth = await _pumpRecordingsPage(
        tester,
        idsAccount: ThirdPartyAccount(
          platform: ThirdPartyPlatform.ids,
          account: 'test-ids',
          token: '',
          raw: const {'authMethod': 'passkey', 'tgc': 'test-ticket'},
          boundAt: DateTime(2026),
        ),
      );
      await tester.pump();
      final view = browser.view;
      final controller = _WindowsMediaController();
      final write = Completer<void>();
      controller.onDevToolsCall =
          (method, _) => method == 'Network.setCookies' ? write.future : Future.value();
      view.params.onWebViewCreated!(
        view.controllerFromPlatform<windows.InAppWebViewController>(controller),
      );
      await tester.pump();

      expect(controller.hasRequest, isFalse);
      expect(controller.devToolsCalls.map((call) => call.$1), [
        'Storage.clearDataForOrigin',
        'Storage.clearDataForOrigin',
        'Network.setCookies',
      ]);
      expect(controller.devToolsCalls.last.$2, {
        'cookies': [
          {
            'name': 'CASTGC',
            'value': 'test-ticket',
            'url': 'https://ids.shanghaitech.edu.cn',
            'path': '/',
            'secure': true,
            'httpOnly': true,
          },
        ],
      });

      write.complete();
      await tester.pump();
      expect(controller.request.url.toString(), _portal);
      view.params.onLoadStart!(
        view.controllerFromPlatform<windows.InAppWebViewController>(
          controller,
        ),
        windows.WebUri(_portal),
      );
      await tester.pump();
      expect(browser.view, same(view));

      auth.idsNode.setAccount(null);
      await tester.pump();
      expect(view.disposed, isTrue);
      final unboundView = browser.view;
      final unboundController = _WindowsMediaController();
      unboundView.params.onWebViewCreated!(
        unboundView.controllerFromPlatform<windows.InAppWebViewController>(
          unboundController,
        ),
      );
      await tester.pump();
      expect(unboundController.devToolsCalls.map((call) => call.$1), [
        'Storage.clearDataForOrigin',
        'Storage.clearDataForOrigin',
      ]);
      expect(unboundController.request.url.toString(), _portal);

      final handleHttpError = unboundView.params.onReceivedHttpError!;
      final activeView = unboundView.controllerFromPlatform<windows.InAppWebViewController>(
        unboundController,
      );
      final response = windows.WebResourceResponse(statusCode: 503);
      handleHttpError(
        activeView,
        windows.WebResourceRequest(
          url: windows.WebUri('https://elrc.shanghaitech.edu.cn/missing.png'),
          isForMainFrame: false,
        ),
        response,
      );
      await tester.pump();
      expect(find.text('正在连接课程录播…'), findsOneWidget);
      handleHttpError(
        activeView,
        windows.WebResourceRequest(url: windows.WebUri(_portal), isForMainFrame: true),
        response,
      );
      await tester.pump();
      expect(find.text('正在连接课程录播…'), findsNothing);
      expect(find.text('ELRC 页面加载失败'), findsOneWidget);
      expect(find.text('重新加载'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows can retry when WebView2 is missing or its native view never starts',
    (tester) async {
      final browser = _WindowsBrowser()..environment.version = null;
      final previousPlatform = windows.InAppWebViewPlatform.instance;
      windows.InAppWebViewPlatform.instance = browser;
      if (previousPlatform != null) {
        addTearDown(() => windows.InAppWebViewPlatform.instance = previousPlatform);
      }
      await _pumpRecordingsPage(tester);
      await tester.pump();
      expect(find.text('前往课程录播网站'), findsOneWidget);
      expect(find.byType(windows.InAppWebView, skipOffstage: false), findsNothing);
      browser.environment.version = '125.0.0.0';
      await tester.tap(find.text('重新加载'));
      await tester.pump();
      await tester.pump();
      final stale = browser.view;
      expect(find.text('正在连接课程录播…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 21));
      await tester.pump();
      expect(find.text('前往课程录播网站'), findsOneWidget);
      expect(stale.disposed, isTrue);
      await tester.tap(find.text('重新加载'));
      await tester.pump();
      await tester.pump();
      final live = browser.view;
      expect(live, isNot(same(stale)));
      final controller = _WindowsMediaController();
      stale.params.onWebViewCreated!(
        stale.controllerFromPlatform<windows.InAppWebViewController>(controller),
      );
      await tester.pump();
      expect(controller.hasRequest, isFalse);
      live.params.onWebViewCreated!(
        live.controllerFromPlatform<windows.InAppWebViewController>(controller),
      );
      await tester.pump();
      expect(controller.request.url.toString(), _portal);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Apple keeps the portal attached and excludes hidden web content from the UI',
    (tester) async {
      final browser = _Browser();
      WebViewPlatform.instance = browser;
      await _pumpRecordingsPage(tester);
      await tester.pump();

      expect(find.text('正在连接课程录播…'), findsOneWidget);
      expect(browser.controller.loads.single.uri.toString(), _portal);
      expect(find.byType(WebViewWidget), findsOneWidget);
      final ignores =
          find.ancestor(of: find.byType(WebViewWidget), matching: find.byType(IgnorePointer));
      expect(tester.widgetList<IgnorePointer>(ignores).any((w) => w.ignoring), isTrue);

      browser.delegate.pageStarted!('https://ids.shanghaitech.edu.cn/authserver/login');
      await tester.pump();
      expect(find.text('登录课程录播'), findsOneWidget);
      expect(find.byType(WebViewWidget), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.iOS}),
  );

  testWidgets(
    'the portal fails visibly on a missing navigation callback, without timing out sign-in',
    (tester) async {
      final browser = _Browser();
      WebViewPlatform.instance = browser;
      await _pumpRecordingsPage(tester);
      await tester.pump();
      await tester.pump(const Duration(seconds: 31));
      expect(find.text('ELRC 页面加载超时'), findsOneWidget);
      await tester.tap(find.text('重新加载'));
      await tester.pump();
      browser.delegate.pageStarted!('https://ids.shanghaitech.edu.cn/authserver/login');
      await tester.pump(const Duration(minutes: 2));
      expect(find.text('登录课程录播'), findsOneWidget);
      expect(find.text('ELRC 页面加载超时'), findsNothing);
      browser.delegate.pageStarted!(_portal);
      browser.delegate.resourceError!(
        const WebResourceError(
          errorCode: -1001,
          description: 'timeout',
          isForMainFrame: true,
        ),
      );
      await tester.pump();
      expect(find.text('ELRC 页面加载超时'), findsOneWidget);
      expect(find.text('重新加载'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'small phone keeps material search focused with the keyboard and captions clear of the panel',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.display.size = view.physicalSize = const Size(320, 568);
      addTearDown(view.resetDevicePixelRatio);
      addTearDown(view.resetPhysicalSize);
      addTearDown(view.display.resetSize);
      addTearDown(view.resetViewInsets);
      final original = VideoPlayerPlatform.instance;
      final player = _VideoPlayer();
      VideoPlayerPlatform.instance = player;
      addTearDown(() => VideoPlayerPlatform.instance = original);
      const course = ElrcCourse('示例课程', 'test');
      final lesson = ElrcLesson(
        courseId: course.courseId,
        courseNo: 'A',
        week: '1',
        weekDay: '2',
        weekDate: '',
        section: '1',
        scheduleIds: ['test'],
      );
      final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('elrc-panel-')))!;
      addTearDown(() => folder.delete(recursive: true));
      late ElrcStudyStore store;
      await tester.runAsync(() async {
        store = ElrcStudyStore(
          account: 'test',
          root: folder,
          image: (_) async => null,
          fetch: (_, __, kind, ___) async => switch (kind) {
            ElrcStudyKind.knowledge => [
                {'chapterTitle': '图的遍历', 'inPoint': 0},
              ],
            ElrcStudyKind.voice => {
                'metadata': [
                  {'_in': 0, '_out': 600000000, 'text': '示例字幕'},
                ],
              },
            _ => null,
          },
        );
        store.settings.phoneHelpSeen = true;
        await store.load(course, lesson);
      });
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ElrcPlayerPage(
            logger: DebugLogger(),
            courseName: course.name,
            lessonTitle: lesson.title,
            course: course,
            lesson: lesson,
            study: store,
            settings: store.settings,
            sources: [ElrcSource('屏幕画面', Uri.https('example.invalid', '/fixture'))],
          ),
        ),
      );
      // The video and cursor keep scheduling frames while search is active.
      Future<void> frame() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
      }

      await frame();
      await tester.tap(find.byTooltip('搜索学习资料'));
      await frame();
      await tester.enterText(find.byType(TextField), '遍历');
      view.viewInsets = const FakeViewPadding(bottom: 300);
      await frame();
      expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
      expect(find.text('图的遍历', findRichText: true), findsOneWidget);
      view.resetViewInsets();
      await frame();
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, '遍历');
      await tester.tap(find.byTooltip('关闭搜索'));
      await frame();
      view.display.size = view.physicalSize = const Size(568, 320);
      await frame();
      await tester.tap(find.byTooltip('资料'));
      await frame();
      final caption = find.textContaining('示例字幕', findRichText: true);
      expect(tester.getRect(caption.first).right, lessThanOrEqualTo(284));
      expect(player.sources, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'recordings play, pause, seek and preserve position when changing cameras',
    (tester) async {
      final player = _VideoPlayer();
      final previousPlatform = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = player;
      addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);

      const first = 'https://elrc.shanghaitech.edu.cn/first.mp4';
      const second = 'https://elrc.shanghaitech.edu.cn/second.mp4';
      await tester.pumpWidget(
        MaterialApp(
          home: ElrcPlayerPage(
            logger: DebugLogger(),
            courseName: 'Computer Networks',
            lessonTitle: 'Week 1',
            sources: [
              ElrcSource('讲台', Uri.parse(first)),
              ElrcSource('全景', Uri.parse(second)),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(player.sources.single.uri, first);
      expect(find.byType(VideoPlayer), findsOneWidget);
      expect(player.played, [0]);

      await tester.tap(find.byTooltip('暂停'));
      await tester.pump();
      expect(player.paused.last, 0);

      final slider = tester.widget<Slider>(find.byType(Slider));
      final pendingSeek = Completer<void>();
      player.pendingSeek = pendingSeek.future;
      slider.onChanged!(12000);
      slider.onChangeEnd!(12000);
      await tester.pump();
      expect(find.text('00:12'), findsOneWidget);
      expect(tester.widget<TpChip>(find.widgetWithText(TpChip, '全景')).enabled, isFalse);
      expect(player.sources, hasLength(1));
      player.pendingSeek = null;
      pendingSeek.complete();
      await tester.pumpAndSettle();
      expect(player.positions[0], const Duration(seconds: 12));

      await tester.tap(find.widgetWithText(TpChip, '全景'));
      await tester.pumpAndSettle();
      expect(player.sources.last.uri, second);
      expect(player.positions[1], const Duration(seconds: 12));
      expect(player.disposed, [0]);
      expect(player.played, [0]);
      expect(find.byTooltip('播放'), findsOneWidget);

      await tester.tap(find.byTooltip('播放'));
      await tester.pump();
      expect(player.played, [0, 1]);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(player.disposed, [0, 1]);
    },
  );

  testWidgets(
    'fullscreen keeps the recording and handles Escape and back',
    (tester) async {
      final player = _VideoPlayer();
      final previous = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = player;
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      final calls = <String>[];
      const channel = MethodChannel('techpie/player_fullscreen');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        // Read-only probes share the fullscreen channel with the transition commands.
        if (call.method == 'mediaVolume' || call.method == 'hasTouchScreen') return null;
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ElrcPlayerPage(
            logger: DebugLogger(),
            courseName: 'Networks',
            lessonTitle: 'Week 1',
            sources: [ElrcSource('Main', Uri.parse('https://example.com/1.mp4'))],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      expect(find.text('Week 1'), findsNothing);
      final video = tester.getRect(find.byType(VideoPlayer));
      final slider = tester.getRect(find.byType(Slider));
      expect(slider.height, lessThanOrEqualTo(56));
      expect(slider.top, greaterThan(video.center.dy));
      await tester.pump(const Duration(seconds: 4));
      expect(find.byType(Slider), findsNothing);
      // Single taps wait for the desktop double-click recognizer.
      await tester.tapAt(tester.getCenter(find.byType(VideoPlayer)));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('暂停'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Week 1'), findsOneWidget);
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('播放'), findsOneWidget);
      expect(calls, ['enter', 'exit', 'enter', 'exit']);
      if (Theme.of(tester.element(find.byType(VideoPlayer))).platform != TargetPlatform.windows) {
        await tester.tap(find.byTooltip('全屏'));
        await tester.pumpAndSettle();
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(const MethodCall('exited')),
          null,
        );
        await tester.pumpAndSettle();
        expect(find.text('Week 1'), findsOneWidget);
        expect(find.byTooltip('播放'), findsOneWidget);
      }
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      expect(player.sources, hasLength(1));
      expect(player.disposed, isEmpty);
      await tester.pumpWidget(const SizedBox());
      expect(calls.last, 'exit');
      expect(player.disposed, [0]);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'seeking after playback ends prepares the requested paused frame in fullscreen',
    (tester) async {
      final player = _VideoPlayer();
      final previous = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = player;
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      await tester.pumpWidget(
        MaterialApp(
          home: ElrcPlayerPage(
            logger: DebugLogger(),
            courseName: 'Networks',
            lessonTitle: 'Week 1',
            sources: [ElrcSource('Main', Uri.parse('https://example.com/1.mp4'))],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      expect(find.byType(Slider), findsNothing);
      player._events[0]!.add(VideoEvent(eventType: VideoEventType.completed));
      await tester.pumpAndSettle();
      expect(find.byTooltip('播放'), findsOneWidget);
      tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(12000);
      await tester.pumpAndSettle();
      expect(player.disposed, [0]);
      expect(player.positions[1], const Duration(seconds: 12));
      expect(player.played, [0]);
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      expect(player.played, [0, 1]);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'phone rotation follows orientation and respects manual exit',
    (tester) async {
      final player = _VideoPlayer();
      final previous = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = player;
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      tester.view.devicePixelRatio = 1;
      tester.view.display.size = const Size(390, 844);
      addTearDown(tester.view.display.resetSize);
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: ElrcPlayerPage(
            logger: DebugLogger(),
            courseName: 'Networks',
            lessonTitle: 'Week 1',
            sources: [ElrcSource('Main', Uri.parse('https://example.com/1.mp4'))],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('全屏'), findsOneWidget);
      tester.widget<Slider>(find.byType(Slider)).onChanged!(35000);
      await tester.pump();
      expect(find.text('00:35'), findsOneWidget);
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      expect(find.text('00:35'), findsNothing);
      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pumpAndSettle();
      expect(find.text('Week 1'), findsOneWidget);
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(find.text('Week 1'), findsOneWidget);
      expect(player.sources, hasLength(1));
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(Slider)).width, greaterThanOrEqualTo(96));
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(Slider)).width, greaterThanOrEqualTo(96));
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets(
    'a narrow tablet window does not trigger phone rotation or automatic fullscreen',
    (tester) async {
      final previous = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = _VideoPlayer();
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      tester.view.devicePixelRatio = 1;
      tester.view.display.size = const Size(1280, 800);
      tester.view.physicalSize = const Size(390, 700);
      addTearDown(tester.view.display.resetSize);
      addTearDown(tester.view.reset);
      final messenger = tester.binding.defaultBinaryMessenger;
      const android = MethodChannel('techpie/platform');
      final requests = <String>[];
      for (final channel in [android, SystemChannels.platform]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'setElrcPlayerActive' ||
              call.method == 'SystemChrome.setPreferredOrientations') {
            requests.add(call.method);
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      await tester.pumpWidget(
        MaterialApp(
          home: ElrcPlayerPage(
            logger: DebugLogger(),
            courseName: 'Networks',
            lessonTitle: 'Week 1',
            sources: [ElrcSource('Main', Uri.parse('https://example.com/1.mp4'))],
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(700, 390);
      await tester.pumpAndSettle();
      expect(find.byTooltip('全屏'), findsOneWidget);
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(requests, isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets(
    'leaving fullscreen on a short landscape phone keeps camera and playback controls usable',
    (tester) async {
      final player = _VideoPlayer();
      final previous = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = player;
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      tester.view.devicePixelRatio = 1;
      tester.view.display.size = const Size(320, 568);
      tester.view.physicalSize = const Size(568, 320);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.display.resetSize);
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final orientations = <Object?>[];
      final systemUi = <Object?>[];
      final androidCalls = <(String, Object?)>[];
      const androidChannel = MethodChannel('techpie/platform');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(androidChannel, (call) async {
        androidCalls.add((call.method, call.arguments));
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(androidChannel, null));
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          orientations.add(call.arguments);
        }
        if (call.method.startsWith('SystemChrome.setEnabledSystemUI')) {
          systemUi.add(call.arguments);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.pumpWidget(
        MaterialApp(
          home: ElrcPlayerPage(
            logger: DebugLogger(),
            courseName: 'Networks',
            lessonTitle: 'Week 1 — Introduction to computer networks and network protocols',
            sources: [
              ElrcSource('Main', Uri.parse('https://example.com/1.mp4')),
              ElrcSource('Slides', Uri.parse('https://example.com/2.mp4')),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(VideoPlayer)).height, greaterThan(0));
      await tester.tap(find.widgetWithText(TpChip, 'Slides'));
      await tester.pumpAndSettle();
      expect(player.sources, hasLength(2));
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      final platform = Theme.of(tester.element(find.byType(VideoPlayer))).platform;
      await tester.pumpWidget(const SizedBox());
      if (platform == TargetPlatform.iOS) {
        expect(androidCalls, isEmpty);
        expect(orientations, [
          [
            'DeviceOrientation.portraitUp',
            'DeviceOrientation.landscapeLeft',
            'DeviceOrientation.landscapeRight',
          ],
          ['DeviceOrientation.portraitUp'],
        ]);
        expect(systemUi.first, isEmpty);
        expect(systemUi.last, ['SystemUiOverlay.top', 'SystemUiOverlay.bottom']);
      } else {
        expect(androidCalls, [
          ('setElrcPlayerActive', true),
          ('setElrcFullscreen', true),
          ('setElrcFullscreen', false),
          ('setElrcFullscreen', true),
          ('setElrcFullscreen', false),
          ('setElrcPlayerActive', false),
        ]);
        expect(orientations, isEmpty);
        expect(systemUi, isEmpty);
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets('failed controls keep the recording and its last confirmed position', (tester) async {
    final player = _VideoPlayer()..failNextPlay = true;
    final previousPlatform = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = player;
    addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);
    final logger = DebugLogger();
    var errors = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => AdaptiveFeedbackHost(
          key: adaptiveFeedbackHostKey,
          child: child!,
        ),
        home: ElrcPlayerPage(
          logger: logger,
          courseName: 'Computer Networks',
          lessonTitle: 'Week 1',
          sources: [
            ElrcSource('讲台', Uri.parse('https://example.org/private-path')),
            ElrcSource('全景', Uri.parse('https://example.org/second')),
          ],
          onPlaybackError: () => errors++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('播放失败，请重试。'), findsOneWidget);
    expect(logger.entries, isEmpty);
    logger.enabled = true;

    await tester.tap(find.byTooltip('播放'));
    await tester.pumpAndSettle();
    player.failNextPause = true;
    await tester.tap(find.byTooltip('暂停'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('暂停'), findsOneWidget);
    await tester.tap(find.byTooltip('暂停'));
    await tester.pumpAndSettle();
    player.failNextPlay = true;
    await tester.tap(find.byTooltip('播放'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('播放'), findsOneWidget);

    tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(12000);
    await tester.pumpAndSettle();
    player.failNextSeek = true;
    tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(34000);
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byType(Slider)).value, 12000);
    expect(find.text('拖动进度失败，请重试。'), findsOneWidget);
    expect(player.disposed, isEmpty);
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(find.text('重新加载'), findsNothing);
    await tester.tap(find.text('全景'));
    await tester.pumpAndSettle();
    expect(player.positions[1], const Duration(seconds: 12));

    player.failNextSeek = true;
    await tester.tap(find.text('讲台'));
    await tester.pumpAndSettle();
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(find.byTooltip('播放'), findsOneWidget);
    expect(player.disposed, [0, 1]);
    expect(errors, 0);
    expect(logger.entries.map((entry) => entry.url), ['暂停', '播放', '拖动进度', '恢复进度']);
    expect(logger.formatForExport(), isNot(contains('private-path')));
  });

  testWidgets('recording load errors can be retried', (tester) async {
    final player = _VideoPlayer()..failNextLoad = true;
    final previousPlatform = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = player;
    addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);

    var errors = 0;
    final logger = DebugLogger()..enabled = true;
    final failures = {0: 403, 1: 404};
    await tester.pumpWidget(
      MaterialApp(
        home: ElrcPlayerPage(
          logger: logger,
          takeFailureStatus: failures.remove,
          courseName: 'Computer Networks',
          lessonTitle: 'Week 1',
          sources: [
            ElrcSource('讲台', Uri.parse('https://elrc.shanghaitech.edu.cn/recording.mp4')),
            ElrcSource('全景', Uri.parse('https://elrc.shanghaitech.edu.cn/second.mp4')),
          ],
          onPlaybackError: () => errors++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('视频加载失败'), findsOneWidget);
    expect(find.textContaining('拒绝了访问'), findsOneWidget);
    expect(find.textContaining('设置 → 诊断日志'), findsOneWidget);
    expect(logger.entries.single.url, '初始化');
    expect(logger.entries.single.statusCode, 403);
    expect(logger.formatTailForFeedback(), contains('初始化'));
    expect(errors, 1);

    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(player.sources, hasLength(2));
    expect(player.disposed, [0]);

    player.failNextLoad = true;
    await tester.tap(find.text('全景'));
    await tester.pumpAndSettle();
    expect(find.textContaining('找不到这个机位的视频'), findsOneWidget);
    expect(logger.entries.last.url, '切换机位');
    expect(logger.entries.last.statusCode, 404);
    expect(logger.entryCount, 2);
    expect(errors, 2);
    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    player._events.values.single.addError(PlatformException(code: 'error', message: 'secret-url'));
    await tester.pumpAndSettle();
    expect(logger.entries.last.url, '播放中断');
    expect(find.textContaining('视频播放中断'), findsOneWidget);
    expect(logger.formatForExport(), isNot(contains('secret-url')));
    expect(find.textContaining('secret-url'), findsNothing);
    expect(find.text('重新加载'), findsOneWidget);
    expect(errors, 3);
  });

  testWidgets(
    'changing the campus binding closes the root player above the recordings navigator',
    (tester) async {
      final player = _VideoPlayer();
      final previousPlayer = VideoPlayerPlatform.instance;
      final previousBrowser = WebViewPlatform.instance;
      VideoPlayerPlatform.instance = player;
      addTearDown(() {
        VideoPlayerPlatform.instance = previousPlayer;
        if (previousBrowser != null) WebViewPlatform.instance = previousBrowser;
      });

      final browser = _Browser(
        responseData: (uri) => switch (uri.path) {
          '/learn/v1/course/video/review/1' => {
              'page': 1,
              'size': 50,
              'total': 1,
              'results': [
                {'courseId': '1', 'courseName': 'Course 1', 'courseNumber': 'CODE1'},
              ],
            },
          '/learn/v1/course/recording/video/info' => {
              'courseId': '1',
              'courseNo': 'CODE1',
              'recordingVideoInfoShows': [
                {
                  'week': '1',
                  'recordInfoDetailList': [
                    {
                      'weekDay': '星期一',
                      'section': '1',
                      'courseLiveInfo': {'scheduleId': '1'},
                      'videoInfoList': <Object?>[],
                    },
                  ],
                },
              ],
            },
          '/rman/v1/search/new/relation/videos' => {
              'data': [
                {'contentId_': 'missing-camera'},
                {'contentId_': 'empty-camera'},
                {'contentId_': 'untrusted-camera'},
                {'contentId_': 'video-1'},
              ],
            },
          '/rman/v1/entity/download/fileinfo' => [
              {'contentId': 'empty-camera', 'fileGroups': <Object>[]},
              {
                'contentId': 'untrusted-camera',
                'fileGroups': [
                  {
                    'files': [
                      {'downloadAddress': 'https://example.invalid/unsafe'},
                    ],
                  },
                ],
              },
              {
                'contentId': 'video-1',
                'fileGroups': [
                  {
                    'files': [
                      {'displayPath': 'https://example.invalid/video', 'fileAddress': '/video.mp4'},
                    ],
                  },
                ],
              },
            ],
          _ => throw StateError('Unexpected ELRC request: ${uri.path}'),
        },
      );
      WebViewPlatform.instance = browser;
      final logger = DebugLogger()..enabled = true;
      final auth = await _pumpRecordingsPage(
        tester,
        diagnostics: logger,
        nestedNavigation: true,
        idsAccount: ThirdPartyAccount(
          platform: ThirdPartyPlatform.ids,
          account: 'test-ids',
          token: '',
          raw: const {'authMethod': 'passkey', 'tgc': 'test-ticket'},
          boundAt: DateTime(2026),
        ),
      );
      await tester.pump();
      browser.delegate.pageStarted!(_portal);
      browser.delegate.pageFinished!(_portal);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Course 1'));
      await tester.pumpAndSettle();

      // Cancelling while camera lookup is delayed must not start playback,
      // fetch a signed URL, or prevent opening this lesson again.
      final controller = browser.controller;
      final pending = controller.beforeResponse = Completer<void>();
      await tester.tap(find.text('第1周 星期一 · 1节'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('正在获取视频信息'), findsOneWidget);
      expect(controller.scripts.last, contains('relation/videos'));
      await tester.tap(find.text('取消加载'));
      await tester.pumpAndSettle();
      expect(find.text('第1周 星期一 · 1节'), findsOneWidget);
      controller.beforeResponse = null;
      pending.complete();
      await tester.pumpAndSettle();
      expect(controller.scripts.where((s) => s.contains('fileinfo')), isEmpty);
      expect(player.sources, isEmpty);

      // Even a failure before the loading route finishes animating must
      // close it, preserve the directory, and allow retrying the same lesson.
      controller.status = 403;
      await tester.tap(find.text('第1周 星期一 · 1节'));
      await tester.pumpAndSettle();
      expect(find.text('正在获取视频信息'), findsNothing);
      expect(find.textContaining('没有访问权限'), findsOneWidget);
      expect(player.sources, isEmpty);
      controller.status = 200;
      await tester.ensureVisible(find.text('第1周 星期一 · 1节'));
      await tester.pumpAndSettle();

      // The recording route opens a real loopback listener, even with a fake player.
      await tester.runAsync(() async {
        await tester.tap(find.text('第1周 星期一 · 1节'));
        final deadline = DateTime.now().add(const Duration(seconds: 3));
        while (player.sources.isEmpty && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump(const Duration(milliseconds: 100));
        }
        // Background material loading may still be active. The player must
        // already be usable and must close even during an in-flight fetch.
        for (var i = 0; i < 10 && find.byType(VideoPlayer).evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(ElrcPlayerPage), findsOneWidget);
        expect(find.byType(VideoPlayer), findsOneWidget);
        final stages = logger.entries
            .where((entry) => entry.tag == 'ELRC' && entry.durationMicros != null)
            .map((entry) => entry.url);
        expect(
          stages,
          containsAllInOrder([
            '会话准备至录播页就绪',
            '课程列表请求',
            '课次列表请求',
            '机位信息请求',
            '播放地址请求',
            '播放器初始化',
            '打开课次至播放器就绪',
          ]),
        );
        expect(stages.where((s) => s == '打开课次至播放器就绪'), hasLength(1));
        for (final sensitive in ['video-1', 'Course 1', 'test-ids', 'test-ticket', 'video.mp4']) {
          expect(logger.formatForExport(), isNot(contains(sensitive)));
        }

        auth.idsNode.setAccount(null);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(find.byType(ElrcPlayerPage), findsNothing);
        expect(player.disposed, [0]);
        expect(find.byType(ElrcRecordingsPage), findsOneWidget);
      });
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final (label, pageType) in [
    ('观看历史', ElrcHistoryView),
    ('收藏课次', ElrcFavoritesView),
    ('检索学习资料', ElrcStudySearchPage),
  ]) {
    testWidgets(
      'changing campus accounts closes the $label page',
      (tester) async {
        final previous = WebViewPlatform.instance;
        final browser = _Browser(
          responseData: (_) => {
            'page': 1,
            'size': 50,
            'total': 1,
            'results': [
              {'courseId': '1', 'courseName': 'Course 1', 'courseNumber': 'CODE1'},
            ],
          },
        );
        WebViewPlatform.instance = browser;
        addTearDown(() {
          if (previous != null) WebViewPlatform.instance = previous;
        });
        final auth = await _pumpRecordingsPage(
          tester,
          nestedNavigation: true,
          idsAccount: ThirdPartyAccount(
            platform: ThirdPartyPlatform.ids,
            account: 'test-ids',
            token: '',
            raw: const {},
            boundAt: DateTime(2026),
          ),
        );
        await tester.pump();
        browser.delegate.pageStarted!(_portal);
        browser.delegate.pageFinished!(_portal);
        await tester.pumpAndSettle();
        if (pageType == ElrcStudySearchPage) {
          await tester.tap(find.byTooltip('更多操作'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('检索学习资料'));
        } else {
          await tester.tap(find.byTooltip(label));
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final page = find.byType(pageType);
        expect(page, findsOneWidget);
        auth.idsNode.setAccount(null);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(page, findsNothing);
        expect(find.byType(ElrcRecordingsPage), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'catalogue lazily expands lessons inline without losing the course search',
    (tester) async {
      const courseCount = 40;
      const lessonCount = 80;
      final browser = _Browser(
        responseData: (uri) {
          if (uri.path == '/learn/v1/course/video/review/1') {
            return {
              'page': 1,
              'total': courseCount,
              'size': 50,
              'results': [
                for (var i = 1; i <= courseCount; i++)
                  {'courseId': '$i', 'courseName': 'Course $i', 'courseNumber': 'CODE$i'},
              ],
            };
          }
          expect(uri.path, '/learn/v1/course/recording/video/info');
          expect(uri.queryParameters['courseId'], '40');
          return {
            'courseId': '40',
            'courseNo': 'CODE40',
            'recordingVideoInfoShows': [
              {'week': '81', 'recordInfoDetailList': null},
              {'week': '82'},
              for (var i = 1; i <= lessonCount; i++)
                {
                  'week': '$i',
                  'recordInfoDetailList': [
                    {'weekDay': '星期二', 'section': '2', 'videoInfoList': null},
                    {
                      'weekDay': '星期一',
                      'section': '1',
                      'courseLiveInfo': {'scheduleId': '$i'},
                      if (i != 1) 'videoInfoList': <Object?>[],
                    },
                  ],
                },
            ],
          };
        },
      );
      WebViewPlatform.instance = browser;
      await _pumpRecordingsPage(tester);
      await tester.pump();
      browser.delegate.pageStarted!(_portal);
      browser.delegate.pageFinished!(_portal);
      await tester.pumpAndSettle();

      expect(find.text('课程列表 · 40 门'), findsOneWidget);
      expect(find.byType(TpCard).evaluate().length, lessThan(courseCount));
      expect(find.text('Course 40'), findsNothing);
      await tester.enterText(find.byType(TextField), 'CODE40');
      await tester.pumpAndSettle();
      expect(find.byType(TpCard), findsOneWidget);

      await tester.tap(find.text('Course 40'));
      await tester.pumpAndSettle();
      expect(find.text('第1周 星期一 · 1节'), findsOneWidget);
      expect(find.text('CODE40'), findsWidgets);
      expect(find.byType(TextField), findsOneWidget);
      final lastLesson = find.text('第80周 星期一 · 1节');
      expect(lastLesson, findsNothing);
      await tester.scrollUntilVisible(
        lastLesson,
        300,
        scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)),
      );
      expect(lastLesson, findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'silent SSO suppresses IDS flash for bound accounts and reveals login only if stalled',
    (tester) async {
      final oldBrowser = WebViewPlatform.instance;
      addTearDown(() {
        if (oldBrowser != null) WebViewPlatform.instance = oldBrowser;
      });
      final browser = _Browser(
        responseData: (uri) => {
          'page': 1,
          'size': 50,
          'total': 1,
          'results': [
            {'courseId': 'sso-course', 'courseName': 'SSO Course'},
          ],
        },
      );
      WebViewPlatform.instance = browser;
      await _pumpRecordingsPage(
        tester,
        idsAccount: ThirdPartyAccount(
          platform: ThirdPartyPlatform.ids,
          account: 'bound-non-passkey',
          token: 'legacy-token',
          raw: const {},
          boundAt: DateTime(2026),
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => const ElrcRecordingsPage()),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );

      Future<void> open() async {
        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
      }

      // First visit passes through IDS silently and never flashes the webview.
      await open();
      browser.delegate.pageStarted!('https://ids.shanghaitech.edu.cn/authserver/login');
      await tester.pump();
      expect(find.text('登录课程录播'), findsNothing);
      browser.delegate.pageStarted!(_portal);
      browser.delegate.pageFinished!(_portal);
      await tester.pumpAndSettle();
      expect(find.text('SSO Course'), findsOneWidget);
      expect(find.text('登录课程录播'), findsNothing);

      // Re-opening restores snapshot immediately even for a non-passkey bound account.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await open();
      expect(find.text('SSO Course'), findsOneWidget);
      expect(find.text('上次同步的课程'), findsOneWidget);

      // If IDS actually finishes loading without redirecting back, reveal login after grace window.
      browser.delegate.pageStarted!('https://ids.shanghaitech.edu.cn/authserver/login');
      browser.delegate.pageFinished!('https://ids.shanghaitech.edu.cn/authserver/login');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('登录课程录播'), findsNothing);
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('登录课程录播'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}

Future<ThirdPartyAuthService> _pumpRecordingsPage(
  WidgetTester tester, {
  ThirdPartyAccount? idsAccount,
  bool nestedNavigation = false,
  Widget? home,
  void Function(SharedPreferences)? seed,
  DebugLogger? diagnostics,
}) async {
  SharedPreferences.setMockInitialValues({'privacy_accepted_v1': true});
  final prefs = await SharedPreferences.getInstance();
  seed?.call(prefs);
  final storage = StorageService(prefs);
  final logger = diagnostics ?? DebugLogger();
  final http = LoggingHttpClient(logger);
  final uniAuth = UniAuthService();
  final auth = _SignedInAuth(storage, http, uniAuth);
  final tpAuth = ThirdPartyAuthService(storage, http);
  auth.testSession = UserSession(
    userId: 'test-techpie',
    userName: 'Test',
    schoolName: 'ShanghaiTech',
    createdAt: DateTime(2026),
  );
  if (idsAccount != null) {
    tpAuth.campusWebSession.attachAuth(auth);
    tpAuth.idsNode.setAccount(idsAccount);
  }
  final themeService = ThemeService(storage);
  final schedule = ScheduleService(storage, http, auth, tpAuth);
  final assignments = AssignmentService(storage, http, auth, tpAuth, schedule);
  final campusCard = CampusCardService();
  final allowance = StudentAllowanceService(auth, tpAuth);
  addTearDown(campusCard.dispose);
  addTearDown(allowance.dispose);
  addTearDown(http.close);

  await tester.pumpWidget(
    ServiceProvider(
      authService: auth,
      debugLogger: logger,
      storageService: storage,
      themeService: themeService,
      scheduleService: schedule,
      assignmentService: assignments,
      thirdPartyAuthService: tpAuth,
      oaGymService: OaGymService(auth, storage, tpAuth),
      egateAppService: EgateAppService(auth, storage, tpAuth),
      studentAllowanceService: allowance,
      uniAuthService: uniAuth,
      syncService: SyncService(auth, tpAuth, storage),
      updateService: UpdateService(),
      campusCardService: campusCard,
      ecardBindService: EcardBindService(),
      child: MaterialApp(
        theme: themeService.lightTheme,
        home: home ??
            (nestedNavigation
                ? Navigator(
                    onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (_) => const ElrcRecordingsPage(),
                    ),
                  )
                : const ElrcRecordingsPage()),
      ),
    ),
  );
  return tpAuth;
}

class _VideoPlayer extends VideoPlayerPlatform {
  final sources = <DataSource>[];
  final positions = <int, Duration>{};
  final played = <int>[];
  final paused = <int>[];
  final disposed = <int>[];
  final _events = <int, StreamController<VideoEvent>>{};
  bool failNextLoad = false;
  bool failNextPlay = false;
  bool failNextPause = false;
  bool failNextSeek = false;
  Future<void>? pendingSeek;

  @override
  Future<void> init() async {}

  @override
  Future<int> createWithOptions(VideoCreationOptions options) async {
    sources.add(options.dataSource);
    return sources.length - 1;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final events = _events[playerId] = StreamController<VideoEvent>(
      // Native event subscriptions acknowledge cancellation asynchronously.
      onCancel: () async {},
    );
    if (failNextLoad) {
      failNextLoad = false;
      events.addError(
        PlatformException(code: 'video_error', message: 'video failed'),
      );
    } else {
      events.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 60),
          size: const Size(640, 360),
        ),
      );
    }
    return events.stream;
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox.expand();

  @override
  Future<void> dispose(int playerId) async {
    disposed.add(playerId);
    unawaited(_events.remove(playerId)?.close());
  }

  @override
  Future<void> play(int playerId) async {
    if (failNextPlay) {
      failNextPlay = false;
      throw PlatformException(code: 'play_error', message: 'private-path');
    }
    played.add(playerId);
  }

  @override
  Future<void> pause(int playerId) async {
    if (failNextPause) {
      failNextPause = false;
      throw PlatformException(code: 'pause_error', message: 'private-path');
    }
    paused.add(playerId);
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    if (failNextSeek) {
      failNextSeek = false;
      throw PlatformException(code: 'seek_error', message: 'private-path');
    }
    await pendingSeek;
    positions[playerId] = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async => positions[playerId] ?? Duration.zero;

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
}

class _SignedInAuth extends AuthService {
  _SignedInAuth(super.storage, super.http, super.uniAuth);

  UserSession? testSession;

  @override
  UserSession? get session => testSession;

  @override
  bool get isLoggedIn => true;
}

class _WindowsBrowser extends windows.InAppWebViewPlatform {
  late _WindowsMediaWidget view;
  final environment = _WindowsEnvironment();

  @override
  windows.PlatformWebViewEnvironment createPlatformWebViewEnvironmentStatic() => environment;

  @override
  windows.PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    windows.PlatformInAppWebViewWidgetCreationParams params,
  ) =>
      view = _WindowsMediaWidget(params);
}

class _WindowsEnvironment extends windows.PlatformWebViewEnvironment {
  _WindowsEnvironment()
      : super.implementation(const windows.PlatformWebViewEnvironmentCreationParams());

  String? version = '125.0.0.0';

  @override
  Future<String?> getAvailableVersion({String? browserExecutableFolder}) async => version;

  @override
  Future<void> dispose() async {}
}

class _WindowsMediaWidget extends windows.PlatformInAppWebViewWidget {
  _WindowsMediaWidget(super.params) : super.implementation();
  bool disposed = false;

  @override
  Widget build(BuildContext context) => const SizedBox.expand();

  @override
  T controllerFromPlatform<T>(windows.PlatformInAppWebViewController controller) =>
      params.controllerFromPlatform!(controller) as T;

  @override
  void dispose() => disposed = true;
}

class _WindowsMediaController extends windows.PlatformInAppWebViewController {
  _WindowsMediaController()
      : super.implementation(const windows.PlatformInAppWebViewControllerCreationParams(id: 1));

  late windows.URLRequest request;
  bool hasRequest = false;
  final devToolsCalls = <(String, Map<String, dynamic>?)>[];
  Future<void> Function(String, Map<String, dynamic>?)? onDevToolsCall;

  @override
  Future<void> loadUrl({
    required windows.URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    windows.WebUri? allowingReadAccessTo,
  }) async {
    request = urlRequest;
    hasRequest = true;
  }

  @override
  Future<Object?> callDevToolsProtocolMethod({
    required String methodName,
    Map<String, dynamic>? parameters,
  }) async {
    devToolsCalls.add((methodName, parameters));
    await onDevToolsCall?.call(methodName, parameters);
    return null;
  }

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required windows.JavaScriptHandlerCallback callback,
  }) {}

  @override
  Future<Object?> evaluateJavascript({
    required String source,
    windows.ContentWorld? contentWorld,
  }) async =>
      null;
}

class _Browser extends WebViewPlatform {
  _Browser({this.responseData});

  final Object? Function(Uri)? responseData;
  late _Controller controller;
  late _Delegate delegate;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) =>
      controller = _Controller(params, responseData);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) =>
      delegate = _Delegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) =>
      _View(params);

  @override
  PlatformWebViewCookieManager createPlatformCookieManager(
    PlatformWebViewCookieManagerCreationParams params,
  ) =>
      _Cookies(params);
}

class _Controller extends PlatformWebViewController {
  _Controller(super.params, this.responseData) : super.implementation();

  final Object? Function(Uri)? responseData;
  JavaScriptChannelParams? _channel;
  Completer<void>? stalled;
  Completer<void>? beforeResponse;
  int status = 200;
  final scripts = <String>[];
  final loads = <LoadRequestParams>[];

  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {}
  @override
  Future<void> setPlatformNavigationDelegate(PlatformNavigationDelegate handler) async {}
  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async => _channel = params;
  @override
  Future<void> clearLocalStorage() async {}
  @override
  Future<void> runJavaScript(String javaScript) async {
    if (stalled case final pending?) return pending.future;
    if (responseData == null || !javaScript.contains('TechPieElrc.postMessage')) return;
    scripts.add(javaScript);
    if (beforeResponse case final barrier?) await barrier.future;
    final id = RegExp(r'const id = (\d+);').firstMatch(javaScript)!.group(1)!;
    final url = RegExp(r'fetch\("([^"]+)"').firstMatch(javaScript)!.group(1)!;
    _channel!.onMessageReceived(
      JavaScriptMessage(
        message: jsonEncode({
          'id': int.parse(id),
          'status': status,
          'body': javaScript.contains('response.blob()')
              ? base64Encode([1, 2, 3])
              : jsonEncode({'status': 0, 'data': responseData!(Uri.parse(url))}),
        }),
      ),
    );
  }

  @override
  Future<void> loadRequest(LoadRequestParams params) async => loads.add(params);
}

class _Delegate extends PlatformNavigationDelegate {
  _Delegate(super.params) : super.implementation();

  PageEventCallback? pageStarted;
  PageEventCallback? pageFinished;
  WebResourceErrorCallback? resourceError;

  @override
  Future<void> setOnNavigationRequest(NavigationRequestCallback callback) async {}
  @override
  Future<void> setOnPageStarted(PageEventCallback callback) async => pageStarted = callback;
  @override
  Future<void> setOnPageFinished(PageEventCallback callback) async => pageFinished = callback;
  @override
  Future<void> setOnUrlChange(UrlChangeCallback callback) async {}
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback callback) async =>
      resourceError = callback;
}

class _View extends PlatformWebViewWidget {
  _View(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _Cookies extends PlatformWebViewCookieManager {
  _Cookies(super.params) : super.implementation();

  @override
  Future<bool> clearCookies() async => true;
}
