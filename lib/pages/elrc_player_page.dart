import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:fvp/fvp.dart' show FvpCreateCancellation;
import 'package:video_player/video_player.dart';

import '../services/debug_logger.dart';
import '../services/elrc_client.dart';
import '../utils/platform.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';

class ElrcPlayerPage extends StatefulWidget {
  static const diagnosticHint = '如需排查，请在「设置 → 诊断日志」中开启记录，重试后回到该页查看详情。'
      '报告问题时，可在「问题反馈 / 功能建议」中勾选「附带最近诊断日志」。';

  const ElrcPlayerPage({
    super.key,
    required this.courseName,
    required this.lessonTitle,
    required this.sources,
    required this.logger,
    this.takeFailureStatus,
    this.onPlaybackError,
  });

  final String courseName;
  final String lessonTitle;
  final List<ElrcSource> sources;
  final DebugLogger logger;
  final int? Function(int index)? takeFailureStatus;
  final VoidCallback? onPlaybackError;

  @override
  State<ElrcPlayerPage> createState() => _ElrcPlayerPageState();
}

class _ElrcPlayerPageState extends State<ElrcPlayerPage> {
  late final DebugLogger _logger;
  VideoPlayerController? _controller;
  FvpCreateCancellation? _creation;
  int _selected = 0;
  String? _loadStage = '初始化';
  bool get _loading => _loadStage != null;
  bool _closing = false;
  bool _controlling = false;
  String? _error;
  double? _scrubbingMilliseconds;
  Duration _resumePosition = Duration.zero;
  bool _resumePlaying = true;

  @override
  void initState() {
    super.initState();
    _logger = widget.logger;
    unawaited(_load(0));
  }

  Future<void> _load(int index) async {
    if (widget.sources.isEmpty) {
      _showError('这个课次暂无视频。');
      return;
    }
    final previous = _controller;
    final switching = index != _selected;
    final controller = VideoPlayerController.networkUrl(widget.sources[index].uri);
    final creation = FvpCreateCancellation();
    _creation?.cancel();
    _creation = creation;
    if (previous != null) previous.removeListener(_onPlaybackChanged);
    controller.addListener(_onPlaybackChanged);
    setState(() {
      _controller = controller;
      _selected = index;
      _loadStage = switching ? '切换机位' : '初始化';
      _error = null;
      _scrubbingMilliseconds = null;
    });
    if (previous != null) {
      await _disposeController(previous);
    }
    if (!_isCurrent(controller)) return;

    try {
      await creation.run(controller.initialize).timeout(const Duration(seconds: 30));
    } on TimeoutException {
      if (_isCurrent(controller)) _showError('连接录播服务超时，请检查网络后重试。');
      return;
    } catch (_) {
      if (_isCurrent(controller)) _showError();
      return;
    } finally {
      if (identical(_creation, creation)) _creation = null;
    }
    if (!_isCurrent(controller)) return;
    if (_resumePosition > Duration.zero) {
      await _runControl(controller, '恢复进度', () => controller.seekTo(_resumePosition));
    }
    if (!_isCurrent(controller)) return;
    if (_resumePlaying) await _runControl(controller, '播放', controller.play);
    if (!_isCurrent(controller)) return;
    setState(() => _loadStage = null);
    _onPlaybackChanged();
  }

  bool _isCurrent(VideoPlayerController controller) =>
      mounted && !_closing && identical(_controller, controller);

  void _onPlaybackChanged() {
    if (_closing) return;
    final value = _controller?.value;
    if (value == null) return;
    if (value.hasError) {
      _showError();
    } else if (!_loading && !_controlling && value.isInitialized) {
      _resumePosition = value.position;
      _resumePlaying = value.isPlaying;
    }
  }

  void _showError([String? reason]) {
    final status = widget.takeFailureStatus?.call(_selected);
    final message = reason ??
        switch (status) {
          401 => '录播登录已失效，请返回课程录播重新登录。',
          403 => '录播服务拒绝了访问，请确认你有权限观看这门课。',
          404 || 410 => '找不到这个机位的视频，请尝试其他机位或稍后重试。',
          408 || 504 => '连接录播服务超时，请检查网络后重试。',
          502 => '无法获取视频数据，请检查网络后重试。',
          int code when code >= 500 => '录播服务暂时不可用，请稍后重试。',
          int() => '录播服务未能提供视频，请稍后重试。',
          null when _controller?.value.errorDescription?.contains('invalid video size') == true =>
            '播放器无法识别视频画面，请尝试其他机位或稍后重试。',
          null when _loading => '播放器无法读取视频，可能是网络中断或视频格式不受支持。',
          null => '视频播放中断，请检查网络后重新加载。',
        };
    _trace(_loadStage ?? '播放中断', message, status: status);
    _creation?.cancel();
    final controller = _controller;
    if (controller != null) controller.removeListener(_onPlaybackChanged);
    setState(() {
      _controller = null;
      _loadStage = null;
      _controlling = false;
      _scrubbingMilliseconds = null;
      _error = message;
    });
    if (controller != null) unawaited(_disposeController(controller));
    widget.onPlaybackError?.call();
  }

  Future<void> _disposeController(VideoPlayerController controller) async {
    try {
      await controller.dispose();
    } catch (_) {
      _trace('释放播放器', '释放失败');
    }
  }

  Future<void> _runControl(
    VideoPlayerController controller,
    String stage,
    Future<void> Function() action,
  ) async {
    if (!_isCurrent(controller) || _controlling) return;
    final wasPlaying = controller.value.isPlaying;
    setState(() => _controlling = true);
    try {
      await action();
    } catch (_) {
      if (!mounted || !_isCurrent(controller)) return;
      final message = '$stage失败，请重试。';
      _trace(stage, message);
      showAdaptiveFeedback(context: context, message: message, style: AdaptiveFeedbackStyle.error);
      // video_player changes isPlaying and stops polling before the platform
      // acknowledges pause. Restore both the button and the position timer.
      if (_scrubbingMilliseconds == null && controller.value.isPlaying != wasPlaying) {
        try {
          await (wasPlaying ? controller.play() : controller.pause());
        } catch (_) {
          if (_isCurrent(controller)) _trace('恢复播放状态', '恢复失败');
        }
      }
    } finally {
      if (_isCurrent(controller)) {
        setState(() {
          _controlling = false;
          _scrubbingMilliseconds = null;
        });
        _onPlaybackChanged();
      }
    }
  }

  void _trace(String stage, String message, {int? status}) {
    if (kDebugMode) debugPrint('[ELRC player] $stage $message');
    _logger.log(
      method: 'PLAYER',
      operation: stage,
      tag: 'ELRC',
      error: message,
      statusCode: status,
    );
  }

  void _close() => Navigator.of(context).maybePop();

  void _onPop(bool didPop, void _) {
    if (!didPop) return;
    _closing = true;
    _creation?.cancel();
    final controller = _controller;
    if (controller != null && controller.value.isPlaying) {
      unawaited(
        controller.pause().onError((error, _) {
          _trace('退出播放器', '暂停失败');
        }),
      );
    }
  }

  Future<void> _seek(VideoPlayerController controller, double milliseconds) async {
    if (!_isCurrent(controller) || _controlling) return;
    final target = Duration(milliseconds: milliseconds.round());
    _scrubbingMilliseconds = milliseconds;
    await _runControl(controller, '拖动进度', () => controller.seekTo(target));
  }

  @override
  void dispose() {
    _creation?.cancel();
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onPlaybackChanged);
      unawaited(_disposeController(controller));
    }
    super.dispose();
  }

  static String _formatTime(Duration time) {
    final minutes = time.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = time.inSeconds.remainder(60).toString().padLeft(2, '0');
    return time.inHours > 0 ? '${time.inHours}:$minutes:$seconds' : '$minutes:$seconds';
  }

  Widget _playbackControls(VideoPlayerController controller) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final duration = value.duration.inMilliseconds.toDouble();
        final position = _scrubbingMilliseconds ?? value.position.inMilliseconds.toDouble();
        return Row(
          children: [
            IconButton(
              tooltip: value.isPlaying ? '暂停' : '播放',
              onPressed: _controlling
                  ? null
                  : () => unawaited(
                        _runControl(
                          controller,
                          value.isPlaying ? '暂停' : '播放',
                          value.isPlaying ? controller.pause : controller.play,
                        ),
                      ),
              icon: Icon(value.isPlaying ? Icons.pause : Icons.play_arrow),
            ),
            Text(_formatTime(Duration(milliseconds: position.round()))),
            Expanded(
              child: Slider(
                value: position.clamp(0.0, duration).toDouble(),
                max: duration,
                onChanged: duration == 0 || _controlling
                    ? null
                    : (position) {
                        setState(() => _scrubbingMilliseconds = position);
                      },
                onChangeEnd: (position) => unawaited(_seek(controller, position)),
              ),
            ),
            Text(_formatTime(value.duration)),
            const SizedBox(width: 12),
          ],
        );
      },
    );
  }

  Widget _playbackArea() {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('正在加载视频'),
          ],
        ),
      );
    }
    if (_error case final error?) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 40),
                const SizedBox(height: 12),
                Text('视频加载失败', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(error, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => unawaited(_load(_selected)),
                  child: const Text('重新加载'),
                ),
                const SizedBox(height: 16),
                Text(ElrcPlayerPage.diagnosticHint, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ),
      );
    }

    final controller = _controller!;
    return Column(
      children: [
        Expanded(
          child: ColoredBox(
            color: Colors.black,
            child: Center(
              child: AspectRatio(
                aspectRatio: controller.value.aspectRatio,
                child: VideoPlayer(controller),
              ),
            ),
          ),
        ),
        _playbackControls(controller),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
        onPopInvokedWithResult: _onPop,
        child: Scaffold(
          appBar: isIos()
              ? IosNativeNavigationBar(
                  title: widget.courseName,
                  leadingItems: const [
                    IosNativeNavigationBarItem(
                      id: 'back',
                      sfSymbol: 'chevron.left',
                      accessibilityLabel: '返回',
                    ),
                  ],
                  onItemPressed: (_) => _close(),
                )
              : AppBar(
                  leading: BackButton(onPressed: _close),
                  title: Text(widget.courseName),
                ),
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Text(
                    widget.lessonTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (widget.sources.length > 1)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Row(
                      children: [
                        for (var index = 0; index < widget.sources.length; index++) ...[
                          if (index > 0) const SizedBox(width: 8),
                          ChoiceChip(
                            label: Text(widget.sources[index].label),
                            selected: index == _selected,
                            onSelected: _loading || _controlling
                                ? null
                                : (selected) {
                                    if (selected) unawaited(_load(index));
                                  },
                          ),
                        ],
                      ],
                    ),
                  ),
                Expanded(child: _playbackArea()),
              ],
            ),
          ),
        ),
      );
}
