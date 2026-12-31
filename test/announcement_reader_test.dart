import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/tp_button.dart';
import 'package:techpie/services/announcement_service.dart';
import 'package:techpie/widgets/announcement_reader.dart';

Future<GlobalKey<NavigatorState>> openReader(
  WidgetTester tester, {
  required Future<void> Function() onConfirm,
  int seconds = 0,
  String markdown = '正文',
  bool history = false,
  bool setResumed = true,
  List<AnnouncementLink> buttons = const [],
}) async {
  if (setResumed) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }
  final nav = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: nav,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              barrierDismissible: false,
              builder: (_) => AnnouncementReader(
                announcement: AppAnnouncement(
                  id: 1,
                  publishedAt: 1000,
                  title: '服务公告',
                  markdown: markdown,
                  minReadSeconds: seconds,
                  buttons: buttons,
                ),
                history: history,
                onConfirm: onConfirm,
              ),
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
  return nav;
}

bool confirmEnabled(WidgetTester tester) =>
    tester.widget<TpButton>(find.widgetWithText(TpButton, '确认已读')).onPressed != null;

void main() {
  testWidgets('forced notice counts foreground time before the first lifecycle event',
      (tester) async {
    expect(tester.binding.lifecycleState, isNull);
    var confirmed = 0;
    await openReader(
      tester,
      seconds: 2,
      setResumed: false,
      onConfirm: () async {
        confirmed++;
      },
    );
    expect(confirmEnabled(tester), isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(confirmEnabled(tester), isTrue);
    await tester.tap(find.text('确认已读'));
    await tester.pumpAndSettle();
    expect(confirmed, 1);
  });

  testWidgets('forced short notice counts only time visible in the foreground', (tester) async {
    var confirmed = 0;
    final nav = await openReader(
      tester,
      seconds: 4,
      onConfirm: () async {
        confirmed++;
      },
    );
    expect(confirmEnabled(tester), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('服务公告'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 8));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(confirmEnabled(tester), isFalse);

    unawaited(
      nav.currentState!.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('上层页面')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 8));
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(confirmEnabled(tester), isFalse);
    await tester.pump(const Duration(seconds: 4));
    expect(confirmEnabled(tester), isTrue);
    await tester.tap(find.text('确认已读'));
    await tester.pumpAndSettle();
    expect(confirmed, 1);
  });

  testWidgets('long forced notice needs the end of the scrollable content and enough time',
      (tester) async {
    await openReader(
      tester,
      seconds: 3,
      markdown: List.generate(45, (i) => '## 第 ${i + 1} 段\n\n很长的正文。').join('\n\n'),
      onConfirm: () async {},
    );
    await tester.pump(const Duration(seconds: 4));
    expect(confirmEnabled(tester), isFalse);
    final scroll = tester
        .widget<SingleChildScrollView>(
          find
              .descendant(
                of: find.byType(AnnouncementReader),
                matching: find.byType(SingleChildScrollView),
              )
              .first,
        )
        .controller!;
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    expect(confirmEnabled(tester), isTrue);
    await tester.tap(find.text('确认已读'));
    await tester.pumpAndSettle();
  });

  testWidgets('the acknowledgement and the end of the notice stay reachable on a narrow display',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 560);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await openReader(
      tester,
      seconds: 1,
      markdown: List.filled(16, '服务更新内容。').join('\n\n'),
      onConfirm: () async {},
    );
    final scroll = tester
        .widget<SingleChildScrollView>(
          find
              .descendant(
                of: find.byType(AnnouncementReader),
                matching: find.byType(SingleChildScrollView),
              )
              .first,
        )
        .controller!;
    expect(scroll.position.viewportDimension, greaterThan(0));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump(const Duration(seconds: 2));
    expect(confirmEnabled(tester), isTrue);
    expect(find.text('确认已读').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('confirmation retries after failure and accepts one request at a time',
      (tester) async {
    var attempts = 0;
    final saved = Completer<void>();
    await openReader(
      tester,
      onConfirm: () async {
        if (++attempts == 1) throw StateError('公告确认失败，请重试。');
        await saved.future;
      },
    );
    await tester.tap(find.text('确认已读'));
    await tester.pumpAndSettle();
    expect(find.textContaining('未能保存已读状态'), findsOneWidget);
    await tester.tap(find.text('确认已读'));
    await tester.pump();
    expect(find.text('正在确认…'), findsOneWidget);
    expect(attempts, 2);
    saved.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AnnouncementReader), findsNothing);
  });

  testWidgets('a withdrawn route cannot dismiss its replacement when an acknowledgement returns',
      (tester) async {
    final saved = Completer<void>();
    final nav = await openReader(tester, onConfirm: () => saved.future);
    final route = ModalRoute.of(tester.element(find.byType(AnnouncementReader)))!;
    await tester.tap(find.text('确认已读'));
    await tester.pump();
    nav.currentState!.removeRoute(route);
    unawaited(
      nav.currentState!.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('下一条')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    saved.complete();
    await tester.pumpAndSettle();
    expect(find.text('下一条'), findsOneWidget);
  });

  testWidgets('Markdown links and action buttons open web URLs only on a tap', (tester) async {
    const platform = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final opened = <String>[];
    messenger.setMockMethodCallHandler(platform, (call) async {
      expect(call.method, 'launch');
      expect(call.arguments['useWebView'], false);
      opened.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(platform, null));
    await openReader(
      tester,
      markdown: '[官方文档](https://example.org/docs)',
      buttons: const [
        AnnouncementLink(label: '帮助中心', url: 'https://example.org/help'),
        AnnouncementLink(label: '无效地址', url: 'file:///tmp/page'),
      ],
      onConfirm: () async {},
    );
    expect(opened, isEmpty);
    await tester.tap(find.text('官方文档', findRichText: true));
    await tester.tap(find.text('帮助中心'));
    await tester.tap(find.text('无效地址'));
    await tester.pump();
    expect(opened, ['https://example.org/docs', 'https://example.org/help']);
    expect(find.textContaining('仅支持 HTTP'), findsOneWidget);
  });

  testWidgets('history is immediately dismissible; Markdown images never load remote resources',
      (tester) async {
    var confirmed = false;
    await openReader(
      tester,
      seconds: 120,
      history: true,
      markdown:
          '# 标题\n\n**正文**与[链接](https://example.org/)\n\n![图片描述](https://example.org/image.png)',
      buttons: const [AnnouncementLink(label: '官网', url: 'https://example.org/')],
      onConfirm: () async {
        confirmed = true;
      },
    );
    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(find.text('官网'), findsOneWidget);
    expect(find.text('图片描述'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AnnouncementReader), findsNothing);
    expect(confirmed, isFalse);
  });
}
