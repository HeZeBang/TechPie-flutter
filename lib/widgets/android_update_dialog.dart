import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/android_apk_update.dart';
import '../theme/theme.dart';

typedef AndroidApkDownloader = Future<void> Function(
  AndroidApk asset,
  CancelToken cancel,
  void Function(int received, int total) onProgress,
);

class AndroidUpdateDialog extends StatefulWidget {
  const AndroidUpdateDialog({
    super.key,
    required this.assets,
    this.onOpenReleasePage,
    this.downloadApk,
  });

  final List<AndroidApk> assets;
  final VoidCallback? onOpenReleasePage;
  final AndroidApkDownloader? downloadApk;

  @override
  State<AndroidUpdateDialog> createState() => _AndroidUpdateDialogState();
}

class _AndroidUpdateDialogState extends State<AndroidUpdateDialog> {
  CancelToken? _cancel;
  int? _receivedBytes;
  int? _totalBytes;
  bool _installing = false;
  bool _nativeInstallPending = false;
  bool _canRetry = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  @override
  void dispose() {
    unawaited(_cancelNativeInstall());
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _cancelNativeInstall() async {
    if (!_nativeInstallPending) return;
    _nativeInstallPending = false;
    try {
      await androidUpdateChannel.invokeMethod<void>('cancelInstall');
    } on MissingPluginException {
      // Non-native test harness without the Android update channel.
    } on PlatformException {
      // Ignore best-effort cancellation cleanup failures.
    }
  }

  void _dismiss() {
    _cancel?.cancel();
    unawaited(_cancelNativeInstall());
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _run() async {
    _cancel?.cancel();
    final cancel = CancelToken();
    _cancel = cancel;
    setState(() {
      _error = null;
      _receivedBytes = null;
      _totalBytes = null;
      _installing = false;
      _canRetry = true;
    });
    try {
      final flavors = await androidUpdateChannel.invokeListMethod<String>('flavors');
      final AndroidApk asset;
      try {
        asset = AndroidApk.select(widget.assets, flavors ?? const []);
      } on FormatException catch (e) {
        _failed(cancel, e.message, canRetry: false);
        return;
      }
      if (!mounted || cancel.isCancelled) return;
      setState(() => _totalBytes = asset.size);

      void onProgress(int received, int _) {
        if (!mounted || cancel.isCancelled) return;
        setState(() {
          _receivedBytes = received.clamp(0, asset.size);
          _totalBytes = asset.size;
        });
      }

      final downloader = widget.downloadApk;
      if (downloader != null) {
        await downloader(asset, cancel, onProgress);
      } else {
        await asset.download(cancel, onProgress);
      }
      if (!mounted || cancel.isCancelled) return;

      setState(() => _installing = true);
      _nativeInstallPending = true;
      try {
        await androidUpdateChannel.invokeMethod<void>('install', {'hash': asset.hash});
      } finally {
        _nativeInstallPending = false;
      }
      if (mounted && !cancel.isCancelled) {
        Navigator.of(context).pop();
      }
    } on PlatformException catch (e) {
      _failed(cancel, e.message ?? '无法打开系统安装器。');
    } on MissingPluginException {
      _failed(cancel, '当前设备不支持应用内安装更新。');
    } on FormatException catch (e) {
      _failed(cancel, e.message);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) return;
      _failed(cancel, '下载失败，请检查网络和可用空间后重试。');
    } on FileSystemException {
      _failed(cancel, '无法保存安装包，请检查可用空间后重试。');
    } on Exception {
      _failed(cancel, '更新过程出现异常，请重试或前往 GitHub 下载。');
    }
  }

  void _failed(CancelToken cancel, String message, {bool canRetry = true}) {
    if (mounted && !cancel.isCancelled) {
      setState(() {
        _installing = false;
        _canRetry = canRetry;
        _error = message;
      });
    }
  }

  String _formatMegabytes(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final received = _receivedBytes;
    final total = _totalBytes;
    final double? progress = (received != null && total != null && total > 0)
        ? (received / total).clamp(0.0, 1.0)
        : null;

    final String statusText;
    if (progress == null) {
      statusText = '准备安装包…';
    } else if (progress >= 1.0) {
      statusText = '正在校验安装包…';
    } else {
      final percent = (progress * 100).floor();
      statusText = '${_formatMegabytes(received!)} / ${_formatMegabytes(total!)} MB · $percent%';
    }

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _cancel?.cancel();
          unawaited(_cancelNativeInstall());
        }
      },
      child: AlertDialog(
        title: Text(
          _error != null
              ? '更新未完成'
              : _installing
                  ? '安装更新'
                  : '正在下载更新',
        ),
        content: _error != null
            ? Text(_error!)
            : _installing
                ? const Text('如系统提示，请允许 TechPie 安装应用，然后确认更新。')
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(TpTokens.radiusPill),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 6,
                          backgroundColor: colors.surfaceSubtle,
                        ),
                      ),
                      const SizedBox(height: TpTokens.space3),
                      Text(
                        statusText,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: colors.textSecondary),
            onPressed: _dismiss,
            child: Text(_error == null ? '取消' : '关闭'),
          ),
          if (_error != null && widget.onOpenReleasePage != null)
            _canRetry
                ? TextButton(
                    onPressed: () {
                      final open = widget.onOpenReleasePage!;
                      Navigator.of(context).pop();
                      open();
                    },
                    child: const Text('前往 GitHub'),
                  )
                : FilledButton(
                    onPressed: () {
                      final open = widget.onOpenReleasePage!;
                      Navigator.of(context).pop();
                      open();
                    },
                    child: const Text('前往 GitHub'),
                  ),
          if (_error != null && _canRetry)
            FilledButton(
              onPressed: _run,
              child: const Text('重试'),
            ),
        ],
      ),
    );
  }
}
