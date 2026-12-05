import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:fvp/fvp.dart' show FvpCreateCancellation;
import 'package:video_player/video_player.dart';

import '../services/elrc_client.dart';
import '../utils/platform.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';

class ElrcPlayerPage extends StatefulWidget {
  const ElrcPlayerPage({
    super.key,
    required this.courseName,
    required this.lessonTitle,
    required this.sources,
    this.onPlaybackError,
  });

  final String courseName;
  final String lessonTitle;
  final List<ElrcSource> sources;
  final VoidCallback? onPlaybackError;

  @override
  State<ElrcPlayerPage> createState() => _ElrcPlayerPageState();
}

class _ElrcPlayerPageState extends State<ElrcPlayerPage> {
  VideoPlayerController? _controller;
  FvpCreateCancellation? _creation;
  int _selected = 0;
  bool _loading = true;
  bool _closing = false;
  bool _seeking = false;
  String? _error;
  double? _scrubbingMilliseconds;
  Duration _resumePosition = Duration.zero;
  bool _resumePlaying = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load(0));
  }

  Future<void> _load(int index) async {
    if (widget.sources.isEmpty) {
      _showError('这个课次暂无视频');
      return;
    }
    final previous = _controller;
    final controller = VideoPlayerController.networkUrl(widget.sources[index].uri);
    final creation = FvpCreateCancellation();
    _creation?.cancel();
    _creation = creation;
    if (previous != null) previous.removeListener(_onPlaybackChanged);
    controller.addListener(_onPlaybackChanged);
    setState(() {
      _controller = controller;
      _selected = index;
      _loading = true;
      _error = null;
      _scrubbingMilliseconds = null;
    });
    if (previous != null) {
      await _disposeController(previous);
    }
    if (!_isCurrent(controller)) return;

    try {
      await creation.run(controller.initialize).timeout(const Duration(seconds: 30));
      if (!_isCurrent(controller)) return;
      if (_resumePosition > Duration.zero) {
        await controller.seekTo(_resumePosition);
      }
      if (!_isCurrent(controller)) return;
      if (_resumePlaying) await controller.play();
      if (!_isCurrent(controller)) return;
      setState(() => _loading = false);
      _onPlaybackChanged();
    } on TimeoutException {
      if (_isCurrent(controller)) _showError('视频加载超时');
    } catch (error) {
      if (_isCurrent(controller)) {
        _trace('could not initialize player (${error.runtimeType})');
        _showError('视频加载失败');
      }
    } finally {
      if (identical(_creation, creation)) _creation = null;
    }
  }

  bool _isCurrent(VideoPlayerController controller) =>
      mounted && !_closing && identical(_controller, controller);

  void _onPlaybackChanged() {
    if (_closing) return;
    final value = _controller?.value;
    if (value == null) return;
    if (value.hasError) {
      _trace('player reported a playback error');
      _showError('视频加载失败');
    } else if (!_loading && value.isInitialized) {
      if (!_seeking) _resumePosition = value.position;
      _resumePlaying = value.isPlaying;
    }
  }

  void _showError(String message) {
    _creation?.cancel();
    final controller = _controller;
    if (controller != null) controller.removeListener(_onPlaybackChanged);
    setState(() {
      _controller = null;
      _loading = false;
      _seeking = false;
      _scrubbingMilliseconds = null;
      _error = message;
    });
    if (controller != null) unawaited(_disposeController(controller));
    widget.onPlaybackError?.call();
  }

  Future<void> _disposeController(VideoPlayerController controller) async {
    try {
      await controller.dispose();
    } catch (error) {
      _trace('could not dispose player (${error.runtimeType})');
    }
  }

  Future<void> _runControl(
    VideoPlayerController controller,
    Future<void> Function() action,
  ) async {
    if (!_isCurrent(controller)) return;
    try {
      await action();
    } catch (error) {
      if (_isCurrent(controller)) {
        _trace('playback control failed (${error.runtimeType})');
        _showError('视频加载失败');
      }
    }
  }

  void _trace(String message) {
    if (kDebugMode) debugPrint('[ELRC player] $message');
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
          _trace('could not pause player on exit (${error.runtimeType})');
        }),
      );
    }
  }

  Future<void> _seek(VideoPlayerController controller, double milliseconds) async {
    if (!_isCurrent(controller) || _seeking) return;
    final target = Duration(milliseconds: milliseconds.round());
    _resumePosition = target;
    setState(() {
      _seeking = true;
      _scrubbingMilliseconds = milliseconds;
    });
    await _runControl(controller, () => controller.seekTo(target));
    if (!_isCurrent(controller)) return;
    setState(() {
      _seeking = false;
      _scrubbingMilliseconds = null;
    });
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
              onPressed: _seeking
                  ? null
                  : () => unawaited(
                        _runControl(
                          controller,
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
                onChanged: duration == 0 || _seeking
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 40),
            const SizedBox(height: 12),
            Text(error),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => unawaited(_load(_selected)),
              child: const Text('重新加载'),
            ),
          ],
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
                            onSelected: _loading || _seeking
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
