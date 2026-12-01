import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/services/android_apk_update.dart';

void main() {
  const repo = 'HeZeBang/TechPie-flutter';
  const tag = 'v1.0.8+31';
  const version = '1.0.8';
  const arm64Hash = '4df63f89e343d8e646fb4261a66d0e87f4f9d5caf3f3c996cc4186c078ce6e93';
  const arm32Hash = 'f8d7f09ec969296f418882b3a393d283a5f4fe43f2131569c64b6d8cb7908679';
  const universalHash = '889ec5b5aabf3639c972514d3af071fe66561e8e38f9ec281947a3731bb63b77';

  group('AndroidApk.fromRelease', () {
    test('parses verified Android APKs with encoded tag paths and ignores other assets', () {
      final apks = AndroidApk.fromRelease(
        [
          {
            'name': 'TechPie-1.0.8-android-arm64v8.apk',
            'digest': 'sha256:$arm64Hash',
            'browser_download_url':
                'https://github.com/$repo/releases/download/v1.0.8%2B31/TechPie-1.0.8-android-arm64v8.apk',
            'size': 33470383,
          },
          {
            'name': 'TechPie-1.0.8-android-arm32v7.apk',
            'digest': 'SHA256:${arm32Hash.toUpperCase()}',
            'browser_download_url':
                'https://github.com/$repo/releases/download/v1.0.8+31/TechPie-1.0.8-android-arm32v7.apk',
            'size': 29946436,
          },
          {
            'name': 'TechPie-1.0.8-android-universal.apk',
            'digest': 'sha256:$universalHash',
            'browser_download_url':
                'https://github.com/$repo/releases/download/v1.0.8%2B31/TechPie-1.0.8-android-universal.apk',
            'size': 87883728,
          },
          // Non-Android asset
          {
            'name': 'TechPie-1.0.8-linux-x86-64.tar.gz',
            'digest': 'sha256:$universalHash',
            'browser_download_url':
                'https://github.com/$repo/releases/download/v1.0.8%2B31/TechPie-1.0.8-linux-x86-64.tar.gz',
            'size': 22706326,
          },
          // Reject untrusted host, query string, wrong version, bad digest, zero size
          {
            'name': 'TechPie-1.0.8-android-arm64v8.apk',
            'digest': 'sha256:$arm64Hash',
            'browser_download_url':
                'https://evil.example/$repo/releases/download/v1.0.8%2B31/TechPie-1.0.8-android-arm64v8.apk',
            'size': 100,
          },
          {
            'name': 'TechPie-1.0.8-android-arm64v8.apk',
            'digest': 'sha256:$arm64Hash',
            'browser_download_url':
                'https://github.com/$repo/releases/download/v1.0.8%2B31/TechPie-1.0.8-android-arm64v8.apk?token=1',
            'size': 100,
          },
          {
            'name': 'TechPie-1.0.8-android-arm64v8.apk',
            'digest': 'md5:deadbeef',
            'browser_download_url':
                'https://github.com/$repo/releases/download/v1.0.8%2B31/TechPie-1.0.8-android-arm64v8.apk',
            'size': 100,
          },
          {
            'name': 'TechPie-1.0.8-android-arm64v8.apk',
            'digest': 'sha256:$arm64Hash',
            'browser_download_url':
                'https://github.com/$repo/releases/download/v1.0.8%2B31/TechPie-1.0.8-android-arm64v8.apk',
            'size': 0,
          },
          {
            'name': 'TechPie-1.0.7-android-arm64v8.apk',
            'digest': 'sha256:$arm64Hash',
            'browser_download_url':
                'https://github.com/$repo/releases/download/v1.0.8%2B31/TechPie-1.0.7-android-arm64v8.apk',
            'size': 100,
          },
          {
            'name': 'TechPie-1.0.8-android-arm64v8.apk',
            'digest': 'sha256:$arm64Hash',
            'browser_download_url':
                'https://github.com/$repo/releases/download/v1.0.8%2B31%2FTechPie-1.0.8-android-arm64v8.apk',
            'size': 100,
          },
        ],
        tag,
        version,
        repo,
      );

      expect(apks.map((a) => a.flavor), ['arm64v8', 'arm32v7', 'universal']);
      expect(apks[0].hash, arm64Hash);
      expect(apks[1].hash, arm32Hash);
      expect(apks[2].size, 87883728);
    });
  });

  group('AndroidApk.select', () {
    final assets = [
      AndroidApk('arm32v7', Uri.https('github.com', '/arm32'), arm32Hash, 100),
      AndroidApk('arm64v8', Uri.https('github.com', '/arm64'), arm64Hash, 200),
      AndroidApk('universal', Uri.https('github.com', '/uni'), universalHash, 300),
    ];

    test('follows device flavor preference order', () {
      expect(
        AndroidApk.select(assets, const ['arm64v8', 'arm32v7', 'universal']).flavor,
        'arm64v8',
      );
      expect(AndroidApk.select(assets, const ['universal']).flavor, 'universal');
      expect(
        AndroidApk.select([assets[0], assets[2]], const ['arm64v8', 'universal']).flavor,
        'universal',
      );
    });

    test('throws when no compatible flavor is available', () {
      expect(
        () => AndroidApk.select([assets[2]], const ['arm64v8']),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('AndroidApk.download', () {
    late Directory tempRoot;
    late HttpServer server;
    late List<int> payload;
    late String payloadHash;
    var requests = 0;
    var serveTampered = false;
    var serveOversized = false;
    Completer<void>? hangGate;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('techpie-apk-test-');
      payload = utf8.encode('fake-apk-binary-payload-for-verification-' * 64);
      payloadHash = sha256.convert(payload).toString();
      requests = 0;
      serveTampered = false;
      serveOversized = false;
      hangGate = null;

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        requests += 1;
        if (hangGate != null) {
          request.response.bufferOutput = false;
          request.response.contentLength = payload.length;
          request.response.add(payload.sublist(0, 16));
          await request.response.flush();
          await hangGate!.future;
          try {
            await request.response.close();
          } catch (_) {}
          return;
        }
        final bytes = serveOversized
            ? [for (var i = 0; i < 4; i++) ...payload]
            : serveTampered
                ? List<int>.filled(payload.length, 0)
                : payload;
        request.response.contentLength = bytes.length;
        request.response.add(bytes);
        await request.response.close();
      });
    });

    tearDown(() async {
      if (hangGate != null && !hangGate!.isCompleted) hangGate!.complete();
      await server.close(force: true);
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });

    Uri serverUri(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

    test('downloads, verifies sha256, reuses cache, and sweeps stale artifacts', () async {
      final updatesDir = await Directory('${tempRoot.path}/app_updates').create(recursive: true);
      final staleApk = await File('${updatesDir.path}/old.apk').writeAsString('stale');
      final staleTmp = await Directory('${updatesDir.path}/download-abandoned').create();
      await File('${staleTmp.path}/update.part').writeAsString('partial');

      final apk = AndroidApk('arm64v8', serverUri('/good.apk'), payloadHash, payload.length);
      final progressEvents = <int>[];

      await apk.download(
        CancelToken(),
        (received, _) => progressEvents.add(received),
        cacheDirectory: () async => tempRoot,
      );

      final saved = File('${updatesDir.path}/$payloadHash.apk');
      expect(await saved.exists(), isTrue);
      expect(await saved.readAsBytes(), payload);
      expect(await staleApk.exists(), isFalse);
      expect(await staleTmp.exists(), isFalse);
      expect(progressEvents, isNotEmpty);
      expect(requests, 1);

      // A second download hits the verified cache without a network request.
      await apk.download(
        CancelToken(),
        (_, __) {},
        cacheDirectory: () async => tempRoot,
      );
      expect(requests, 1);
    });

    test('rejects checksum mismatch and cleans staging directory', () async {
      serveTampered = true;
      final apk = AndroidApk('arm64v8', serverUri('/bad.apk'), payloadHash, payload.length);

      await expectLater(
        apk.download(
          CancelToken(),
          (_, __) {},
          cacheDirectory: () async => tempRoot,
        ),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('校验失败'))),
      );

      final updatesDir = Directory('${tempRoot.path}/app_updates');
      expect(await updatesDir.list().toList(), isEmpty);
    });

    test('aborts cleanly on CancelToken cancellation', () async {
      hangGate = Completer<void>();
      final cancel = CancelToken();
      final apk = AndroidApk('arm64v8', serverUri('/slow.apk'), payloadHash, payload.length);

      final future = apk.download(
        cancel,
        (_, __) {
          if (!cancel.isCancelled) cancel.cancel('user cancelled');
        },
        cacheDirectory: () async => tempRoot,
      );

      await expectLater(future, throwsA(isA<DioException>()));
      if (!hangGate!.isCompleted) hangGate!.complete();

      final updatesDir = Directory('${tempRoot.path}/app_updates');
      expect(await updatesDir.list().toList(), isEmpty);
    });

    test('aborts oversized response stream before buffering past expected size', () async {
      serveOversized = true;
      final apk = AndroidApk('arm64v8', serverUri('/oversized.apk'), payloadHash, payload.length);

      await expectLater(
        apk.download(
          CancelToken(),
          (_, __) {},
          cacheDirectory: () async => tempRoot,
        ),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('校验失败'))),
      );

      final updatesDir = Directory('${tempRoot.path}/app_updates');
      expect(await updatesDir.list().toList(), isEmpty);
    });
  });
}
