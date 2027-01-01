import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const androidUpdateChannel = MethodChannel('techpie/android_update');

class AndroidApk {
  const AndroidApk(this.flavor, this.url, this.hash, this.size);

  final String flavor;
  final Uri url;
  final String hash;
  final int size;

  static final RegExp _sha256Digest = RegExp(r'^sha256:[0-9a-f]{64}$');
  static const List<String> _supportedFlavors = ['arm64v8', 'arm32v7', 'universal'];

  static List<AndroidApk> fromRelease(
    Object? assets,
    String tag,
    String version,
    String repository,
  ) {
    if (assets is! List) return const [];
    final result = <AndroidApk>[];
    for (final asset in assets) {
      if (asset
          case {
            'name': final String name,
            'digest': final String rawDigest,
            'browser_download_url': final String url,
            'size': final int size,
          }) {
        final digest = rawDigest.toLowerCase();
        final expected = Uri.https('github.com', '/$repository/releases/download/$tag/$name');
        final uri = Uri.tryParse(url);
        if (uri == null ||
            uri.scheme != 'https' ||
            uri.authority != expected.authority ||
            uri.hasQuery ||
            uri.hasFragment ||
            !listEquals(uri.pathSegments, expected.pathSegments) ||
            !_sha256Digest.hasMatch(digest) ||
            size <= 0) {
          continue;
        }
        for (final flavor in _supportedFlavors) {
          if (name == 'TechPie-$version-android-$flavor.apk') {
            result.add(AndroidApk(flavor, uri, digest.substring(7), size));
          }
        }
      }
    }
    return result;
  }

  static AndroidApk select(List<AndroidApk> assets, List<String> flavors) {
    for (final flavor in flavors) {
      for (final asset in assets) {
        if (asset.flavor == flavor) return asset;
      }
    }
    throw const FormatException('此版本暂未提供适合本机且可校验的 APK。');
  }

  Future<void> download(
    CancelToken cancel,
    void Function(int received, int total) progress, {
    Dio? client,
    Future<Directory> Function()? cacheDirectory,
  }) async {
    final cache = await (cacheDirectory ?? getTemporaryDirectory)();
    final dir = await Directory('${cache.path}/app_updates').create(recursive: true);
    final apk = File('${dir.path}/$hash.apk');

    Future<bool> matches(File file) async =>
        await file.length() == size &&
        (await sha256.bind(file.openRead()).first).toString() == hash;

    if (await apk.exists() && await matches(apk)) return;

    final work = await dir.createTemp('download-');
    final partial = File('${work.path}/update.part');
    final dio = client ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 20),
            receiveTimeout: const Duration(seconds: 30),
          ),
        );
    final downloadCancel = CancelToken();
    var sizeExceeded = false;
    if (cancel.isCancelled) {
      downloadCancel.cancel(cancel.cancelError?.error);
    } else {
      unawaited(
        cancel.whenCancel.then(
          (error) {
            if (!downloadCancel.isCancelled) {
              downloadCancel.cancel(error.error);
            }
          },
          onError: (Object _) {},
        ),
      );
    }
    try {
      try {
        await dio.downloadUri(
          url,
          partial.path,
          cancelToken: downloadCancel,
          // The entire staging directory is removed below. Dio's asynchronous
          // deletion on cancellation would race that cleanup on Windows.
          deleteOnError: false,
          onReceiveProgress: (received, total) {
            if (received > size) {
              sizeExceeded = true;
              if (!downloadCancel.isCancelled) {
                downloadCancel.cancel('size exceeded');
              }
              return;
            }
            progress(received, total);
          },
        );
      } on DioException {
        if (sizeExceeded && !cancel.isCancelled) {
          throw const FormatException('安装包校验失败，请重新下载。');
        }
        rethrow;
      }
      if (cancel.isCancelled) return;
      if (!await matches(partial)) {
        throw const FormatException('安装包校验失败，请重新下载。');
      }
      if (cancel.isCancelled) return;
      await partial.rename(apk.path);
      // Keep the verified APK across permission changes and interrupted installs,
      // while sweeping older APKs and abandoned temp staging directories.
      await for (final entry in dir.list()) {
        if (entry.uri == apk.uri || entry.uri == work.uri) continue;
        try {
          if (entry is File && entry.path.endsWith('.apk')) {
            await entry.delete();
          } else if (entry is Directory &&
              entry.uri.pathSegments.where((s) => s.isNotEmpty).last.startsWith('download-')) {
            await entry.delete(recursive: true);
          }
        } catch (_) {
          // Best-effort cleanup of stale artifacts.
        }
      }
    } finally {
      if (client == null) dio.close(force: true);
      try {
        if (await work.exists()) await work.delete(recursive: true);
      } catch (_) {
        // Never mask a download or verification failure with temp cleanup noise.
      }
    }
  }
}
