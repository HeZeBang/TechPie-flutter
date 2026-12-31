import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/tp_button.dart';
import 'package:techpie/services/android_apk_update.dart';
import 'package:techpie/services/update_service.dart';
import 'package:techpie/utils/product_version.dart';
import 'package:techpie/widgets/android_update_dialog.dart';
import 'package:techpie/widgets/update_dialogs.dart';

void main() {
  // The two paths differ on purpose: the check that runs by itself says nothing
  // when it fails, and the one the user asked for has to report it and point
  // somewhere useful — GitHub in a browser, which does not depend on this app
  // reaching GitHub at all.
  testWidgets('a failed manual check reports it and offers GitHub', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showUpdateFailureDialog(
                  context,
                  message: '无法连接 GitHub：SocketException: connection refused',
                  source: UpdateSource.github,
                ),
                child: const Text('check'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('check'));
    await tester.pumpAndSettle();

    expect(find.text('检查更新失败'), findsOneWidget);
    expect(find.textContaining('无法连接 GitHub'), findsOneWidget);
    expect(
      find.textContaining('前往 GitHub 的 releases 页面'),
      findsOneWidget,
      reason: 'the dialog has to say what the button is for',
    );
    expect(find.text('前往 GitHub'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);

    // Taking the way out closes the dialog. The launch itself has no browser to
    // go to in a test, which the helper tolerates.
    await tester.tap(find.text('前往 GitHub'));
    await tester.pumpAndSettle();
    expect(find.text('检查更新失败'), findsNothing);
  });

  testWidgets('both App Store update actions open the same store listing', (tester) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final openings = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'launch');
      openings.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Column(
              children: [
                ElevatedButton(
                  onPressed: () => showUpdateAvailableDialog(
                    context,
                    const ReleaseInfo(
                      version: ProductVersion(1, 0, 2),
                      name: '1.0.2',
                      notes: '更新说明',
                      source: UpdateSource.appStore,
                    ),
                  ),
                  child: const Text('available'),
                ),
                ElevatedButton(
                  onPressed: () => showUpdateFailureDialog(
                    context,
                    message: '连接 App Store 超时，请检查网络后重试。',
                    source: UpdateSource.appStore,
                  ),
                  child: const Text('failed'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('available'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('前往更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('failed'));
    await tester.pumpAndSettle();
    expect(find.textContaining('可以前往 App Store 查看更新'), findsOneWidget);
    await tester.tap(find.text('前往 App Store'));
    await tester.pumpAndSettle();
    expect(openings, List.filled(2, 'itms-apps://apps.apple.com/app/id6771316576'));
  });

  testWidgets('an available update is offered by both paths alike', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showUpdateAvailableDialog(
                  context,
                  const ReleaseInfo(
                    version: ProductVersion(1, 0, 2),
                    name: 'v1.0.2',
                    notes: '## 变更\n\n- 修好了某件事',
                  ),
                ),
                child: const Text('offer'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('offer'));
    await tester.pumpAndSettle();

    expect(find.text('发现新版本 v1.0.2'), findsOneWidget);
    expect(find.textContaining('修好了某件事'), findsOneWidget);
    expect(find.text('以后再说'), findsOneWidget);
    expect(find.text('前往更新'), findsOneWidget);
  });

  testWidgets(
    'Android GitHub update opens in-app updater dialog instead of browser',
    (tester) async {
      const urlChannel = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final launchedUrls = <String>[];
      messenger.setMockMethodCallHandler(urlChannel, (call) async {
        launchedUrls.add(call.arguments['url'] as String);
        return true;
      });
      messenger.setMockMethodCallHandler(androidUpdateChannel, (call) async {
        if (call.method == 'flavors') return <String>['arm64v8'];
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(urlChannel, null);
        messenger.setMockMethodCallHandler(androidUpdateChannel, null);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showUpdateAvailableDialog(
                  context,
                  const ReleaseInfo(
                    version: ProductVersion(1, 0, 8, null, 31),
                    name: 'v1.0.8',
                    notes: '更新说明',
                  ),
                ),
                child: const Text('offer'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('offer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('前往更新'));
      await tester.pumpAndSettle();

      // No matching APK in the test release -> error state with GitHub fallback and no dead Retry button.
      expect(launchedUrls, isEmpty);
      expect(find.text('更新未完成'), findsOneWidget);
      expect(find.textContaining('暂未提供适合本机'), findsOneWidget);
      expect(find.text('重试'), findsNothing);
      expect(find.widgetWithText(TpButton, '前往 GitHub'), findsOneWidget);

      await tester.tap(find.text('前往 GitHub'));
      await tester.pumpAndSettle();
      expect(launchedUrls, [UpdateService.latestReleasePage]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'AndroidUpdateDialog downloads, retries after permission denial, and hands off to installer',
    (tester) async {
      const hash = '4df63f89e343d8e646fb4261a66d0e87f4f9d5caf3f3c996cc4186c078ce6e93';
      final apk = AndroidApk(
        'arm64v8',
        Uri.https('github.com', '/HeZeBang/TechPie-flutter/releases/download/v1.0.8+31/TechPie-1.0.8-android-arm64v8.apk'),
        hash,
        10 * 1024 * 1024,
      );
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var installAttempts = 0;
      String? installedHash;
      messenger.setMockMethodCallHandler(androidUpdateChannel, (call) async {
        if (call.method == 'flavors') return <String>['arm64v8', 'universal'];
        if (call.method == 'install') {
          installAttempts += 1;
          if (installAttempts == 1) {
            throw PlatformException(code: 'install', message: '尚未授权安装，可在允许后重试。');
          }
          installedHash = (call.arguments as Map)['hash'] as String?;
          return null;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(androidUpdateChannel, null));

      final downloadGate = Completer<void>();
      void Function(int, int)? reportProgress;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => AndroidUpdateDialog(
                    assets: [apk],
                    downloadApk: (asset, cancel, onProgress) async {
                      expect(asset.flavor, 'arm64v8');
                      reportProgress = onProgress;
                      if (!downloadGate.isCompleted) {
                        await downloadGate.future;
                      }
                    },
                  ),
                ),
                child: const Text('start'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('start'));
      await tester.pump();
      await tester.pump();

      expect(find.text('正在下载更新'), findsOneWidget);
      expect(find.text('准备安装包…'), findsOneWidget);

      reportProgress!(5 * 1024 * 1024, apk.size);
      await tester.pump();
      expect(find.text('5.0 / 10.0 MB · 50%'), findsOneWidget);

      reportProgress!(apk.size, apk.size);
      await tester.pump();
      expect(find.text('正在校验安装包…'), findsOneWidget);

      downloadGate.complete();
      await tester.pumpAndSettle();

      // First install attempt denied -> shows message and retry button.
      expect(find.text('更新未完成'), findsOneWidget);
      expect(find.text('尚未授权安装，可在允许后重试。'), findsOneWidget);

      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();

      // Second attempt succeeds and closes the dialog.
      expect(installedHash, hash);
      expect(find.text('更新未完成'), findsNothing);
      expect(find.text('安装更新'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'AndroidUpdateDialog cancels active download when user taps 取消',
    (tester) async {
      const hash = '889ec5b5aabf3639c972514d3af071fe66561e8e38f9ec281947a3731bb63b77';
      final apk = AndroidApk(
        'universal',
        Uri.https('github.com', '/HeZeBang/TechPie-flutter/releases/download/v1.0.8+31/TechPie-1.0.8-android-universal.apk'),
        hash,
        4 * 1024 * 1024,
      );
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(androidUpdateChannel, (call) async {
        if (call.method == 'flavors') return <String>['universal'];
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(androidUpdateChannel, null));

      CancelToken? seenCancel;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => AndroidUpdateDialog(
                    assets: [apk],
                    downloadApk: (_, cancel, __) {
                      seenCancel = cancel;
                      return cancel.whenCancel;
                    },
                  ),
                ),
                child: const Text('start'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('start'));
      await tester.pump();
      await tester.pump();
      expect(find.text('取消'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      expect(seenCancel?.isCancelled, isTrue);
      expect(find.text('正在下载更新'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'AndroidUpdateDialog surfaces unexpected Exception instead of hanging',
    (tester) async {
      const hash = '889ec5b5aabf3639c972514d3af071fe66561e8e38f9ec281947a3731bb63b77';
      final apk = AndroidApk(
        'universal',
        Uri.https('github.com', '/HeZeBang/TechPie-flutter/releases/download/v1.0.8+31/TechPie-1.0.8-android-universal.apk'),
        hash,
        4 * 1024 * 1024,
      );
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(androidUpdateChannel, (call) async {
        if (call.method == 'flavors') return <String>['universal'];
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(androidUpdateChannel, null));

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => AndroidUpdateDialog(
                    assets: [apk],
                    downloadApk: (_, __, ___) async => throw Exception('cache unavailable'),
                  ),
                ),
                child: const Text('start'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();

      expect(find.text('更新未完成'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('关闭'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'AndroidUpdateDialog lets user cancel while installer handoff is pending',
    (tester) async {
      const hash = '889ec5b5aabf3639c972514d3af071fe66561e8e38f9ec281947a3731bb63b77';
      final apk = AndroidApk(
        'universal',
        Uri.https('github.com', '/HeZeBang/TechPie-flutter/releases/download/v1.0.8+31/TechPie-1.0.8-android-universal.apk'),
        hash,
        4 * 1024 * 1024,
      );
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final installGate = Completer<void>();
      var cancelInstallCalls = 0;
      messenger.setMockMethodCallHandler(androidUpdateChannel, (call) async {
        if (call.method == 'flavors') return <String>['universal'];
        if (call.method == 'install') {
          await installGate.future;
          return null;
        }
        if (call.method == 'cancelInstall') {
          cancelInstallCalls += 1;
          if (!installGate.isCompleted) {
            installGate.completeError(
              PlatformException(code: 'cancelled', message: '已取消安装。'),
            );
          }
          return null;
        }
        return null;
      });
      addTearDown(() {
        if (!installGate.isCompleted) installGate.complete();
        messenger.setMockMethodCallHandler(androidUpdateChannel, null);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => AndroidUpdateDialog(
                    assets: [apk],
                    downloadApk: (_, __, ___) async {},
                  ),
                ),
                child: const Text('start'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('start'));
      await tester.pump();
      await tester.pump();

      expect(find.text('安装更新'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      expect(cancelInstallCalls, 1);
      expect(find.text('安装更新'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
