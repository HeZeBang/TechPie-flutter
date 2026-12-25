import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fvp/fvp.dart' show FvpCreateCancellation;
import 'package:video_player/video_player.dart';

import '../services/debug_logger.dart';
import '../services/elrc_client.dart';
import '../services/elrc_history.dart';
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
    this.session,
  });

  final ElrcSession? session;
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
  static const _window = MethodChannel('techpie/player_fullscreen');
  static const _android = MethodChannel('techpie/platform');
  bool _fullscreen = false;
  bool _phone = false;
  Orientation? _orientation;
  // On a landscape phone a separate two-line heading can leave no room for
  // the video after manually leaving fullscreen, especially with large text.
  bool get _lessonInAppBar => _phone && _orientation == Orientation.landscape;
  String get _appBarTitle => _lessonInAppBar ? widget.lessonTitle : widget.courseName;
  bool _controlsVisible = true;
  Timer? _hideTimer;
  bool _controlling = false;
  String? _error;
  double? _scrubbingMilliseconds;
  Duration _resumePosition = Duration.zero;
  bool _resumePlaying = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final orientation = MediaQuery.orientationOf(context);
    final phone = isPhoneDisplay(View.of(context));
    if (!_closing && _phone != phone) {
      _phone = phone;
      unawaited(_configurePlayerRotation(phone));
    }
    if (_phone && !_closing && _error == null && orientation != _orientation) {
      _setFullscreen(orientation == Orientation.landscape);
    }
    _orientation = orientation;
  }

  Future<void> _configurePlayerRotation(bool active) async {
    try {
      if (isAndroid()) {
        // MainActivity also reapplies its phone orientation policy on each
        // configuration change, so it needs the entire player route lifetime.
        await _android.invokeMethod<void>('setElrcPlayerActive', active);
      } else if (isIos() || isOhos()) {
        await SystemChrome.setPreferredOrientations([
          if (active || isIos()) DeviceOrientation.portraitUp,
          if (active) ...[DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
        ]);
      }
    } on MissingPluginException {
      // Manual fullscreen remains available with an older host.
    } on PlatformException {
      _trace('屏幕旋转', '系统未能切换屏幕方向');
    }
  }

  Future<void> _updateSystemUi(bool enabled) async {
    try {
      if (isDesktop()) {
        await _window.invokeMethod<void>(enabled ? 'enter' : 'exit');
      } else if (isIos()) {
        await SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.manual,
          overlays: enabled ? [] : SystemUiOverlay.values,
        );
      } else if (isAndroid()) {
        await _android.invokeMethod<void>('setElrcFullscreen', enabled);
      } else if (isOhos()) {
        await SystemChrome.setEnabledSystemUIMode(
          enabled ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
        );
      }
    } on MissingPluginException {
      // An older runner can still expand the video within the app.
    } on PlatformException {
      _trace('全屏', '系统未能切换全屏模式');
    }
  }

  void _setFullscreen(bool enabled) {
    if (_fullscreen == enabled) return;
    setState(() {
      _fullscreen = enabled;
      _controlsVisible = true;
      // Rotating during a drag removes the slider before onChangeEnd fires.
      if (!_controlling) _scrubbingMilliseconds = null;
    });
    _scheduleHide();
    unawaited(_updateSystemUi(enabled));
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!_fullscreen || _controller?.value.isPlaying != true) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (_scrubbingMilliseconds == null && _controller?.value.isPlaying == true) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _showControls() {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _scheduleHide();
  }

  Widget _fullscreenButton() => IconButton(
        tooltip: _fullscreen ? '退出全屏' : '全屏',
        onPressed: () => _setFullscreen(!_fullscreen),
        icon: Icon(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
      );

  @override
  void initState() {
    super.initState();
    _logger = widget.logger;
    _resumePosition = widget.session?.initialPosition ?? Duration.zero;
    if (isMacOs() || isLinux()) {
      _window.setMethodCallHandler((call) async {
        if (call.method == 'exited' && mounted) _setFullscreen(false);
      });
    }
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
    _showControls();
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
      widget.session?.sample(value);
      _resumePosition = value.position;
      _resumePlaying = value.isPlaying;
      if (!_controlsVisible && !value.isPlaying) _showControls();
    }
  }

  void _showError([String? reason]) {
    _setFullscreen(false);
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
        _scheduleHide();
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
    if (!didPop) {
      _setFullscreen(false);
      return;
    }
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
    widget.session?.seek();
    final target = Duration(milliseconds: milliseconds.round());
    // FVP emits completion when MDK has stopped. A seek on a stopped player
    // updates the Flutter position but leaves the last frame on screen and
    // starts playback at zero. Reopen only for a seek away from the end.
    if (!kIsWeb && controller.value.isCompleted && target < controller.value.duration) {
      _resumePosition = target;
      _resumePlaying = false;
      await _load(_selected);
      return;
    }
    _scrubbingMilliseconds = milliseconds;
    await _runControl(controller, '拖动进度', () => controller.seekTo(target));
  }

  @override
  void dispose() {
    widget.session?.finish();
    if (isMacOs() || isLinux()) _window.setMethodCallHandler(null);
    _hideTimer?.cancel();
    if (_fullscreen) unawaited(_updateSystemUi(false));
    if (_phone) unawaited(_configurePlayerRotation(false));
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
    return LayoutBuilder(
      builder: (context, constraints) {
        // Reserve both touch targets and a usable track even with long
        // recordings or a large system font on a narrow phone.
        final labelWidth =
            ((constraints.maxWidth - 4 * kMinInteractiveDimension) / 2).clamp(0.0, double.infinity);
        Widget timeLabel(Duration time) => ConstrainedBox(
              constraints: BoxConstraints(maxWidth: labelWidth),
              child: FittedBox(fit: BoxFit.scaleDown, child: Text(_formatTime(time))),
            );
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
                timeLabel(Duration(milliseconds: position.round())),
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
                timeLabel(value.duration),
                _fullscreenButton(),
              ],
            );
          },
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
    final video = ColoredBox(
      color: Colors.black,
      child: Center(
        child: AspectRatio(
          aspectRatio: controller.value.aspectRatio,
          child: VideoPlayer(controller),
        ),
      ),
    );
    if (!_fullscreen) {
      return Column(children: [Expanded(child: video), _playbackControls(controller)]);
    }
    return MouseRegion(
      onHover: (_) => _showControls(),
      child: Listener(
        onPointerDown: (_) => _showControls(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onDoubleTap: () => _setFullscreen(false),
              child: video,
            ),
            if (_controlsVisible)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ColoredBox(
                  color: Colors.black54,
                  child: SafeArea(top: false, child: _playbackControls(controller)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
        canPop: !_fullscreen,
        onPopInvokedWithResult: _onPop,
        child: _fullscreen
            ? CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape): () => _setFullscreen(false),
                },
                child: Focus(
                  autofocus: true,
                  child: Theme(
                    data: ThemeData.dark(),
                    child: Scaffold(
                      backgroundColor: Colors.black,
                      body: _loading
                          ? SafeArea(
                              child: Stack(
                                children: [
                                  _playbackArea(),
                                  Align(alignment: Alignment.topRight, child: _fullscreenButton()),
                                ],
                              ),
                            )
                          : _playbackArea(),
                    ),
                  ),
                ),
              )
            : Scaffold(
                appBar: isIos()
                    ? IosNativeNavigationBar(
                        title: _appBarTitle,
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
                        title: Text(_appBarTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                body: SafeArea(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!_lessonInAppBar)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                          child: Text(
                            widget.lessonTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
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
