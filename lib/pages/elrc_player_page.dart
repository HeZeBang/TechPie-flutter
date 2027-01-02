import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fvp/fvp.dart' show FvpCreateCancellation;
import 'package:video_player/video_player.dart';

import '../components/components.dart';
import '../services/debug_logger.dart';
import '../services/elrc_client.dart';
import '../services/elrc_history.dart';
import '../services/elrc_pip.dart';
import '../services/elrc_player_levels.dart';
import '../services/elrc_settings.dart';
import '../services/elrc_timing.dart';
import '../theme/theme.dart';
import '../utils/adaptive_motion.dart';
import '../utils/haptics.dart';
import '../utils/motion.dart';
import '../utils/platform.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/elrc_desktop_popover.dart';
import '../widgets/elrc_directory_split.dart';
import '../widgets/elrc_player_cameras.dart';
import '../widgets/elrc_player_feedback.dart';
import '../widgets/elrc_player_gestures.dart';
import '../widgets/elrc_player_menus.dart';
import '../widgets/elrc_player_route.dart';
import '../widgets/elrc_player_study.dart';
import '../widgets/elrc_player_timeline.dart';
import '../widgets/elrc_settings_sheet.dart';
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
    this.opening,
    this.session,
    this.settings,
    this.course,
    this.lesson,
    this.study,
    this.directory,
    this.takeFailureStatus,
    this.onPlaybackError,
    this.onRelogin,
  });

  final String courseName;
  final String lessonTitle;
  final List<ElrcSource> sources;
  final DebugLogger logger;
  final ElrcTiming? opening;
  final ElrcSession? session;
  final ElrcSettings? settings;
  final ElrcCourse? course;
  final ElrcLesson? lesson;
  final ElrcStudyStore? study;
  final Widget? directory;
  final int? Function(int index)? takeFailureStatus;
  final VoidCallback? onPlaybackError;
  final VoidCallback? onRelogin;

  @override
  State<ElrcPlayerPage> createState() => _ElrcPlayerPageState();
}

class _ElrcPlayerPageState extends State<ElrcPlayerPage> with WidgetsBindingObserver {
  late final ElrcSettings _settings;
  late final ElrcPreviewBank _previews;
  late final PlayerStudy _study;
  final _pip = ElrcPip();
  final _levels = ElrcPlayerLevels();
  final _inlineVideoKey = GlobalKey();
  final _fullVideoKey = GlobalKey();
  final _fullPanelVideoKey = GlobalKey();
  final _unavailable = <int>{};
  int? _appliedPrimaryBufferMs;
  VideoPlayerController? _appliedPrimaryBufferController;
  bool _pipTransition = false;
  bool _pipActive = false;
  bool _resumeAfterBackground = false;
  bool _background = false;
  bool _helpScheduled = false;
  bool _locked = false;
  bool _directory = true;
  bool _panel = false;
  bool _panelLeft = false;
  bool _temporary = false;
  bool _portrait = true;
  bool _wide = false;
  bool _cancelScrub = false;
  bool _slowScrub = false;
  bool get _mobile => !isDesktop();
  double _volume = 1;
  double _lastVolume = 1;
  Duration? _gestureStart;
  bool get _nativePip => _pip.active && _pip.usesNativePlayer;
  bool get _windowPip => _pip.active && !_pip.usesNativePlayer;
  final _nativeTime = ValueNotifier<Duration>(Duration.zero);
  int _nativeSeek = 0;
  Future<void>? _nativePause;
  VideoPlayerController? _yielding;
  Orientation? _nativeFullscreen;
  bool _nativePlaying = false;
  ElrcSkip? _skip;
  Timer? _skipTimer;
  Timer? _tickTimer;
  Duration? _directStart;
  (ElrcLevel, double)? _level;
  Timer? _noticeTimer;
  String? _notice;
  late String _cameraPreference;
  String _captionChoice = 'both';
  List<int>? _picked;
  List<PlayerMark> _marks = const [];
  List<Duration> _bookmarkTimes = const [];

  String _label(int i) => widget.sources[i].label;
  int _find(String label) => widget.sources.indexWhere((s) => s.label == label);
  int _preferred() {
    if (widget.settings == null) return 0;
    final chosen = _find(_settings.camera);
    if (chosen >= 0) return chosen;
    final screen = widget.sources.indexWhere((s) => s.label.contains('屏幕'));
    return screen < 0 ? 0 : screen;
  }

  String get _layout {
    if (widget.settings == null || _pip.active) return 'single';
    return _settings.layout == 'auto' ? (_mobile && !_wide ? 'single' : 'focus') : _settings.layout;
  }

  List<int> get _visible {
    final count = switch (_layout) { 'single' => 1, 'dual' => 2, _ => 3 };
    return <int>{
      _selected,
      ...?_picked,
      for (int i = 0; i < widget.sources.length; i++) i,
    }.take(count).toList();
  }

  int get _audio {
    final requested = _find(_settings.audio);
    if (requested >= 0) return requested;
    if (_pip.active && _pipActive) return _previews.audio;
    final panorama = _visible.where((i) => _label(i).contains('全景')).firstOrNull;
    return panorama ?? _selected;
  }

  int get _primaryMaxBufferMs => _visible.length > 1 ? 12000 : 15000;

  void _syncPrimaryBuffer(VideoPlayerController c) {
    final target = _primaryMaxBufferMs;
    if (identical(_appliedPrimaryBufferController, c) && _appliedPrimaryBufferMs == target) return;
    _appliedPrimaryBufferController = c;
    _appliedPrimaryBufferMs = target;
    ElrcPreviewBank.applyBufferRange(c, minMs: 1000, maxMs: target);
  }

  void _configurePreviews({bool restoreAudio = false}) {
    final c = _controller;
    if (_closing || c == null || !c.value.isInitialized || _loading) return;
    _syncPrimaryBuffer(c);
    _previews.configure(
      primary: c,
      index: _selected,
      visible: _visible,
      audioIndex: _audio,
      restoreAudio: restoreAudio,
      fallback: widget.settings == null
          ? const []
          : Iterable<int>.generate(widget.sources.length).where((i) => !_unavailable.contains(i)),
      volume: _volume,
      running: !_nativePip && _yielding == null,
    );
  }

  void _settingsChanged() {
    if (!mounted || _closing) return;
    if (_manualFullscreen && _phone && !_pip.active) {
      unawaited(_setRotationLock(_settings.followRotation ? null : _orientation));
    }
    if (_nativePip || _yielding != null) {
      _refreshStudy();
      return;
    }
    if (_cameraPreference != _settings.camera) {
      _cameraPreference = _settings.camera;
      final index = _preferred();
      if (!_loading && !_controlling && _selected != index) unawaited(_load(index));
    }
    _refreshStudy();
    _configurePreviews();
    unawaited(_speed());
  }

  int? _studyGeneration;
  void _refreshStudy() {
    if (!mounted || _closing) return;
    final generation = widget.study?.generation;
    if (_studyGeneration != generation) {
      _studyGeneration = generation;
      scheduleMicrotask(() {
        if (mounted && !_closing) unawaited(_study.load());
      });
    }
    setState(() {
      _marks = _study.marks;
      _bookmarkTimes = _study.bookmarkTimes;
      if (!_settings.gestures) {
        if (_gestureStart != null) _clearPreview();
        _stopSkipping();
      }
    });
  }

  void _firstVisit() {
    if (_helpScheduled ||
        widget.settings == null ||
        (_mobile ? _settings.phoneHelpSeen : _settings.desktopHelpSeen)) {
      return;
    }
    _helpScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closing || ModalRoute.of(context)?.isCurrent == false) return;
      if (!_mobile) _settings.desktopHelpSeen = true;
      unawaited(showElrcHelp(context, _settings, mobile: _mobile));
    });
  }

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
  Orientation? _rotationLock;
  bool _manualFullscreen = false;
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

  bool _viewportPending = false;
  bool _restoreViewport = false;
  bool? _appliedRotation;
  bool _appliedFullscreen = false;
  Size? _metricsSize;
  Timer? _orientationReleaseTimer;
  final _inlineMaterialsFocus = FocusScopeNode(debugLabel: 'Recording materials');
  final _fullMaterialsFocus = FocusScopeNode(debugLabel: 'Recording fullscreen materials');
  double? _dragPlayerRatio;

  bool get _anyMaterialsHasFocus =>
      _inlineMaterialsFocus.hasFocus || _fullMaterialsFocus.hasFocus;

  GlobalKey get _activeVideoKey {
    if (!_fullscreen && !_windowPip) return _inlineVideoKey;
    if (!_loading && _study.available && _panel && !_pip.active) {
      final media = MediaQuery.sizeOf(context);
      if (media.height >= media.width) return _fullPanelVideoKey;
    }
    return _fullVideoKey;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    registerElrcVideoBounds(context, _activeVideoKey);
    // This hook runs before the element is rebuilt. Do not notify the video
    // controller, cross a platform channel or request another build here.
    final size = MediaQuery.sizeOf(context);
    final phone = isPhoneDisplay(View.of(context));
    if (!_windowPip && !_closing) {
      _readViewport(size, phone);
    }
    _scheduleViewport();
  }

  void _readViewport(Size size, bool phone) {
    if (size.isEmpty) return;
    _metricsSize = size;
    final orientation = size.width > size.height ? Orientation.landscape : Orientation.portrait;
    _phone = phone;
    _portrait = orientation == Orientation.portrait;
    _wide = size.width >= 980 && !phone;
    if (phone &&
        !_nativePip &&
        _error == null &&
        _rotationLock == null &&
        _orientation != orientation) {
      final enter = !_portrait;
      final editing = _anyMaterialsHasFocus &&
          FocusManager.instance.primaryFocus?.context
                  ?.findAncestorWidgetOfExactType<EditableText>() !=
              null;
      final keepPanel = enter && (_panel || editing);
      _changeFullscreen(enter);
      _panel = keepPanel;
    }
    _orientation = orientation;
  }

  void _scheduleViewport({bool restore = false}) {
    _restoreViewport |= restore;
    if (_viewportPending || _closing) return;
    _viewportPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewportPending = false;
      if (!mounted || _closing || _windowPip) return;
      final restoring = _restoreViewport;
      _restoreViewport = false;
      if (restoring) {
        final view = View.of(context);
        final logical = view.physicalSize / view.devicePixelRatio;
        // Query the live view again. PiP notifications and the last metrics
        // update may be delivered in either order.
        setState(() => _readViewport(logical, isPhoneDisplay(view)));
      }
      if (_appliedRotation != _phone) {
        if (_phone || _appliedRotation == true) unawaited(_configurePlayerRotation(_phone));
        _appliedRotation = _phone;
      }
      if (_appliedFullscreen != _fullscreen || (restoring && _mobile)) {
        _appliedFullscreen = _fullscreen;
        unawaited(_updateSystemUi(_fullscreen));
      }
      _configurePreviews(restoreAudio: restoring);
      _scheduleHide();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeMetrics() {
    if (_closing || !mounted) return;
    final view = View.maybeOf(context);
    final logical = view == null ? null : view.physicalSize / view.devicePixelRatio;
    final resized = logical != null &&
        _metricsSize != null &&
        ((logical.width - _metricsSize!.width).abs() > 1 ||
            (logical.height - _metricsSize!.height).abs() > 1);
    if (resized) _cancelPreview();
    if (_pip.active) unawaited(_pip.reconcileAndroid());
    _scheduleViewport();
  }

  List<DeviceOrientation> _directions(Orientation target) => target == Orientation.landscape
      ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
      : const [DeviceOrientation.portraitUp];

  Future<void> _stopDeviceRotation() async {
    if (!isIos()) return;
    try {
      await _window.invokeMethod<void>('stopRotation');
    } on MissingPluginException {
      // Older builds do not install a physical orientation observer.
    } on PlatformException {
      _trace('屏幕旋转', '未能结束方向监听');
    }
  }

  /// Only explicitly locked manual fullscreen narrows the allowed orientations.
  /// iOS normally keeps all three directions available throughout this route.
  Future<void> _setRotationLock(Orientation? target) async {
    if (target == _rotationLock) return;
    _rotationLock = target;
    _orientationReleaseTimer?.cancel();
    try {
      if (isAndroid()) {
        await _window.invokeMethod<void>('setOrientationLock', target?.name);
      } else if (isIos() || isOhos()) {
        if (target != null) {
          await _stopDeviceRotation();
          if (_closing || _rotationLock != target) return;
          await SystemChrome.setPreferredOrientations(_directions(target));
        } else {
          await _configurePlayerRotation(_phone);
        }
      }
    } on MissingPluginException {
      // Still preserve fullscreen across metrics changes on an older runner.
    } on PlatformException {
      _trace('屏幕旋转', '系统未能调整方向锁定');
    }
  }

  Future<void> _requestOrientation(Orientation target) async {
    try {
      if (isIos() || isAndroid()) {
        final handled = await _window.invokeMethod<bool>('setOrientation', target.name);
        if (handled != false) return;
      } else if (!isOhos()) {
        return;
      }
      // iOS 15 and OHOS have no one-shot scene geometry request.
      if (_closing || _rotationLock != null) return;
      _orientationReleaseTimer?.cancel();
      await SystemChrome.setPreferredOrientations(_directions(target));
      if (_closing || _rotationLock != null) return;
      _orientationReleaseTimer = Timer(const Duration(milliseconds: 600), () {
        if (mounted && !_closing && _phone && _rotationLock == null) {
          unawaited(_configurePlayerRotation(true));
        }
      });
    } on MissingPluginException {
      // An older runner can still expand or shrink the video within the app.
    } on PlatformException {
      _trace('屏幕旋转', '系统未能切换屏幕方向');
    }
  }

  Future<void> _configurePlayerRotation(bool active) async {
    try {
      if (isAndroid()) {
        // MainActivity also reapplies its phone orientation policy on each
        // configuration change, so it needs the entire player route lifetime.
        await _android.invokeMethod<void>('setElrcPlayerActive', active);
      } else if (isIos() || isOhos()) {
        if (!active) unawaited(_stopDeviceRotation());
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

  void _clearPreview() {
    _tickTimer?.cancel();
    _directStart = null;
    _gestureStart = null;
    _scrubbingMilliseconds = null;
    _cancelScrub = false;
  }

  void _cancelPreview() {
    if (_closing || !mounted || (_gestureStart == null && _scrubbingMilliseconds == null)) return;
    setState(_clearPreview);
    _scheduleHide();
  }

  void _changeFullscreen(bool enabled) {
    _fullscreen = enabled;
    if (!enabled) _manualFullscreen = false;
    _controlsVisible = true;
    _panel = _locked = false;
    _stopSkipping();
    _clearPreview();
  }

  void _setFullscreen(bool enabled, {bool rotate = true}) {
    if (_fullscreen == enabled || _closing) return;
    final shouldRotateLandscape =
        rotate && _phone && enabled && _portrait && _settings.fullscreenLandscape;
    final shouldRotatePortrait =
        rotate && _phone && !enabled && !_portrait && _settings.exitFullscreenPortrait;
    setState(() {
      _changeFullscreen(enabled);
      _manualFullscreen = enabled && rotate && _phone;
    });
    _scheduleViewport();
    if (_manualFullscreen && !_settings.followRotation) {
      unawaited(_setRotationLock(shouldRotateLandscape ? Orientation.landscape : _orientation));
      return;
    }
    unawaited(_setRotationLock(null));
    if (shouldRotateLandscape) {
      unawaited(_requestOrientation(Orientation.landscape));
    } else if (shouldRotatePortrait) {
      unawaited(_requestOrientation(Orientation.portrait));
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (_closing || _pip.active || !_fullscreen || _controller?.value.isPlaying != true) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted &&
          !_closing &&
          !_pip.active &&
          _scrubbingMilliseconds == null &&
          _controller?.value.isPlaying == true) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _showControls() {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _scheduleHide();
  }

  Widget _fullscreenButton({bool compact = false}) => IconButton(
        tooltip: _fullscreen ? '退出全屏' : '全屏',
        onPressed: () => _setFullscreen(!_fullscreen),
        visualDensity: compact ? VisualDensity.standard : VisualDensity.compact,
        iconSize: _controlIconSize,
        style: compact
            ? IconButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size.square(_controlButtonSize),
                maximumSize: const Size.square(_controlButtonSize),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              )
            : null,
        icon: Icon(_fullscreen ? TpIcons.fullscreenExit : TpIcons.fullscreen),
      );

  @override
  void initState() {
    super.initState();
    _logger = widget.logger;
    unawaited(_levels.refresh());
    if (isDesktop()) unawaited(probeDesktopTouchScreen());
    _resumePosition = widget.session?.initialPosition ?? Duration.zero;
    _settings = widget.settings ?? widget.study?.settings ?? ElrcSettings();
    _cameraPreference = _settings.camera;
    _settings.addListener(_settingsChanged);
    _previews = ElrcPreviewBank(widget.sources, () {
      if (mounted && !_closing) setState(() {});
    });
    _study = PlayerStudy(widget.study, widget.course, widget.lesson, _settings);
    _studyGeneration = widget.study?.generation;
    _marks = _study.marks;
    _bookmarkTimes = _study.bookmarkTimes;
    widget.study?.addListener(_refreshStudy);
    WidgetsBinding.instance.addObserver(this);
    _pip.addListener(_pipChanged);
    _pip.onTogglePlayback = _toggle;
    _pip.onDismiss = () {
      if (_controller?.value.isPlaying == true) _toggle();
      _resumeAfterBackground = false;
    };
    _pip.onNativeUpdate = (position, playing) {
      if (_closing || !mounted) return;
      _nativeTime.value = position;
      _nativePlaying = playing;
      final value = _controller?.value;
      if (value != null) {
        widget.session?.sample(
          value.copyWith(
            position: position,
            isPlaying: playing,
            isCompleted: position >= value.duration,
            isBuffering: false,
          ),
        );
      }
    };
    unawaited(_pip.initialize());
    if (isMacOs() || isLinux()) {
      _window.setMethodCallHandler((call) async {
        if (call.method == 'exited' && mounted) _setFullscreen(false, rotate: false);
      });
    }
    unawaited(_load(_preferred()));
    if (_study.available) unawaited(_study.load());
  }

  Future<void> _load(int index) async {
    if (widget.sources.isEmpty) {
      _showError('这个课次暂无视频。');
      return;
    }
    final previous = _controller;
    final switching = index != _selected;
    widget.session?.seek();
    _previews.clear();
    final controller = ElrcPreviewBank.create(widget.sources[index].uri);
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
      _clearPreview();
    });
    if (previous != null) {
      await _disposeController(previous);
    }
    if (!_isCurrent(controller)) return;

    final timing = widget.opening?.running == true ? ElrcStage.initialize.start(_logger) : null;
    try {
      await creation.run(controller.initialize).timeout(const Duration(seconds: 30));
      timing?.finish();
    } on TimeoutException {
      if (_isCurrent(controller)) _showError('连接录播服务超时，请检查网络后重试。');
      return;
    } catch (_) {
      if (_isCurrent(controller)) _showError();
      return;
    } finally {
      if (_isCurrent(controller)) timing?.finish(failed: true);
      if (identical(_creation, creation)) _creation = null;
    }
    if (!_isCurrent(controller)) return;
    _syncPrimaryBuffer(controller);
    // Apply mute/volume before the first play, including on a camera switch.
    if (controller.value.volume != _volume) {
      await _runControl(controller, '恢复音量', () => controller.setVolume(_volume));
      if (!_isCurrent(controller)) return;
    }
    await _speed();
    if (!_isCurrent(controller)) return;
    if (_resumePosition > Duration.zero && _resumePosition < controller.value.duration) {
      await _runControl(controller, '恢复进度', () => controller.seekTo(_resumePosition));
    }
    if (!_isCurrent(controller)) return;
    if (_resumePlaying && !_background) {
      await _runControl(controller, '播放', controller.play);
    }
    if (!_isCurrent(controller)) return;
    // This measures controller readiness, not presentation of the first
    // decoded video frame on the platform's rendering surface.
    widget.opening?.finish();
    setState(() => _loadStage = null);
    _configurePreviews();
    _firstVisit();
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
      _resumePosition = value.position;
      _resumePlaying = value.isPlaying;
      if (!_pip.active || !_pip.usesNativePlayer) widget.session?.sample(value);
      _pip.updatePlaying(value.isPlaying);
      if (!_seeking) _previews.sync();
      if (!_controlsVisible && !value.isPlaying) _showControls();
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
    _previews.clear();
    final controller = _controller;
    if (controller != null) controller.removeListener(_onPlaybackChanged);
    _unavailable.add(_selected);
    final fallback = widget.settings == null
        ? null
        : Iterable<int>.generate(widget.sources.length)
            .where((i) => !_unavailable.contains(i))
            .firstOrNull;
    if (fallback != null && !_closing && status != 401 && status != 403) {
      _controlling = false;
      unawaited(_load(fallback));
      return;
    }
    widget.opening?.finish(failed: true);
    _setFullscreen(false, rotate: false);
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
      _escape();
      return;
    }
    _closing = true;
    _previews.clear();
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

  Duration? _pendingSeek;
  Duration? _seekTarget;
  bool _seeking = false;

  Future<void> _seek(VideoPlayerController controller, double milliseconds) async {
    if (!_isCurrent(controller) || !milliseconds.isFinite) return;
    _cancelPreview();
    if (_controlling && !_seeking) return;
    _pendingSeek = Duration(
      milliseconds: milliseconds.round().clamp(0, controller.value.duration.inMilliseconds),
    );
    if (_seeking) return;
    _seeking = true;
    try {
      while (_isCurrent(controller) && _pendingSeek != null) {
        final target = _pendingSeek!;
        _pendingSeek = null;
        _seekTarget = target;
        widget.session?.seek();
        // A stopped MDK player needs reopening for a seek away from the end.
        if (!kIsWeb && controller.value.isCompleted && target < controller.value.duration) {
          _resumePosition = target;
          _resumePlaying = false;
          await _load(_selected);
          return;
        }
        await _runControl(controller, '拖动进度', () => controller.seekTo(target));
      }
      if (_isCurrent(controller)) _previews.sync(force: true);
    } finally {
      _seeking = false;
      _pendingSeek = null;
      _seekTarget = null;
    }
  }

  @override
  void dispose() {
    _closing = true;
    unawaited(_levels.close());
    widget.session?.finish();
    _settings.removeListener(_settingsChanged);
    if (widget.settings == null && widget.study == null) _settings.dispose();
    widget.study?.removeListener(_refreshStudy);
    WidgetsBinding.instance.removeObserver(this);
    _inlineMaterialsFocus.dispose();
    _fullMaterialsFocus.dispose();
    _previews.dispose();
    _pip.dispose();
    _nativeTime.dispose();
    _noticeTimer?.cancel();
    _tickTimer?.cancel();
    _skipTimer?.cancel();
    _orientationReleaseTimer?.cancel();
    if (isMacOs() || isLinux()) _window.setMethodCallHandler(null);
    _hideTimer?.cancel();
    if (_appliedFullscreen) unawaited(_updateSystemUi(false));
    if (_appliedRotation == true) unawaited(_configurePlayerRotation(false));
    _creation?.cancel();
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onPlaybackChanged);
      unawaited(_disposeController(controller));
    }
    super.dispose();
  }

  void _toggle() {
    final c = _controller;
    if (c == null || _loading || _closing || _controlling) return;
    final play = !c.value.isPlaying;
    if (play && c.value.isCompleted) widget.session?.seek();
    unawaited(_runControl(c, play ? '播放' : '暂停', play ? c.play : c.pause));
    _showControls();
  }

  void _jump(Duration target) {
    final c = _controller;
    if (c == null || _loading) return;
    if (_nativePip) {
      final position = target < Duration.zero
          ? Duration.zero
          : target > c.value.duration
              ? c.value.duration
              : target;
      unawaited(_seekNative(position));
      return;
    }
    unawaited(_seek(c, target.inMilliseconds.toDouble()));
  }

  Future<void> _seekNative(Duration position) async {
    final request = ++_nativeSeek;
    widget.session?.seek();
    final moved = await _pip.seekNative(position);
    if (!moved && mounted && !_closing && _nativePip && request == _nativeSeek) {
      showAdaptiveFeedback(
        context: context,
        message: '画中画跳转失败，请稍后重试',
        style: AdaptiveFeedbackStyle.error,
      );
    }
  }

  void _step(int direction, {bool gesture = false}) {
    final c = _controller;
    if (c == null || _closing || _loading || (_controlling && !_seeking)) return;
    final position = _pendingSeek ?? _seekTarget ?? c.value.position;
    if (!gesture) {
      _info('${direction < 0 ? '后退' : '前进'} ${_settings.step} 秒');
      _jump(position + Duration(seconds: direction * _settings.step));
      return;
    }
    final skip = ElrcSkip.next(
      previous: _skip,
      direction: direction,
      step: _settings.step,
      position: position,
      duration: c.value.duration,
    );
    if (skip == null) return;
    _skipTimer?.cancel();
    setState(() => _skip = skip);
    _skipTimer = Timer(ElrcSkip.window, () {
      if (mounted && !_closing) setState(() => _skip = null);
    });
    if (_settings.gestures && _settings.haptics) unawaited(AppHaptics.recordingSkip(skip.count));
    _jump(skip.target);
  }

  void _stopSkipping() {
    _skipTimer?.cancel();
    _skip = null;
  }

  void _escape() {
    if (_pip.active) {
      unawaited(_pip.exit());
    } else if (_locked) {
      setState(() => _locked = false);
      _showControls();
    } else if (_panel) {
      setState(() => _panel = false);
      _showControls();
    } else if (_fullscreen) {
      _setFullscreen(false);
    }
  }

  void _key(LogicalKeyboardKey key) {
    switch (key) {
      case LogicalKeyboardKey.escape:
        _escape();
      case LogicalKeyboardKey.space:
        _toggle();
      case LogicalKeyboardKey.keyM:
        _changeVolume(_volume == 0 ? _lastVolume : 0);
      case LogicalKeyboardKey.arrowLeft:
        _step(-1);
      case LogicalKeyboardKey.arrowRight:
        _step(1);
      case LogicalKeyboardKey.arrowUp:
        _changeVolume(_volume + .05);
      case LogicalKeyboardKey.arrowDown:
        _changeVolume(_volume - .05);
      case LogicalKeyboardKey.keyF:
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
        if (!_pip.active) _setFullscreen(!_fullscreen);
      case LogicalKeyboardKey.keyS:
        if (!_study.available) return;
        if (_settings.captions == 'off') {
          _settings.captions = _captionChoice;
          _info('已打开字幕');
        } else {
          _captionChoice = _settings.captions;
          _settings.captions = 'off';
          _info('已关闭字幕');
        }
    }
  }

  void _changeVolume(double value) {
    setState(() {
      _volume = value.clamp(0.0, 1.0);
      if (_volume > 0) _lastVolume = _volume;
    });
    _configurePreviews();
    _info(_volume == 0 ? '静音' : '音量  ${(_volume * 100).round()}%');
  }

  void _unmuteDecoderIfMuted() {
    if (_volume > 0) return;
    setState(() {
      _volume = _lastVolume > 0 ? _lastVolume : 1.0;
    });
    _configurePreviews();
  }

  void _wheelVolume(double scrollDy) {
    if (!mounted || _closing || !_fullscreen || _locked || _windowPip) return;
    final abs = scrollDy.abs();
    final double delta;
    if (abs >= 18 && abs <= 160) {
      delta = scrollDy < 0 ? 0.05 : -0.05;
    } else if (abs > 160) {
      delta = (-scrollDy / 120 * 0.05).clamp(-0.25, 0.25);
    } else {
      delta = -scrollDy / 360.0;
    }
    _levels.stepVolume(
      delta,
      onLevel: (kind, amount) {
        if (!mounted || _closing || amount == null) return;
        if (kind == ElrcLevel.volume && amount > 0) _unmuteDecoderIfMuted();
        _showNotice(level: (kind, amount));
      },
      onFallback: usesPlayerVolumeFallback()
          ? (step) {
              if (!mounted || _closing) return;
              _changeVolume(_volume + step);
            }
          : null,
    );
  }

  void _info(String value) => _showNotice(message: value);

  void _showNotice({String? message, (ElrcLevel, double)? level}) {
    if (!mounted || _closing) return;
    _noticeTimer?.cancel();
    setState(() {
      _notice = message;
      _level = level;
    });
    _noticeTimer = Timer(const Duration(milliseconds: 950), () {
      if (mounted && !_closing) {
        setState(() {
          _notice = null;
          _level = null;
        });
      }
    });
  }

  Future<void> _speed() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized || !_isCurrent(c)) return;
    final target = _temporary ? _settings.holdSpeed : _settings.speed;
    if (target == c.value.playbackSpeed) return;
    try {
      await c.setPlaybackSpeed(target);
    } catch (_) {
      if (_isCurrent(c)) _info('当前设备不支持该倍速');
    }
    if (_isCurrent(c)) _previews.sync();
  }

  void _hold(bool value) {
    if (value == _temporary || _closing || (value && _controller?.value.isPlaying != true)) return;
    setState(() => _temporary = value);
    if (value && _settings.gestures && _settings.haptics) {
      unawaited(
        AppHaptics.play(
          AppHaptics.tabHold,
          fallback: HapticFeedback.mediumImpact,
        ),
      );
    }
    unawaited(_speed());
  }

  void _tick(double? from, double to) {
    if (from == null ||
        !_mobile ||
        !_settings.gestures ||
        !_settings.haptics ||
        _marks.isEmpty ||
        _tickTimer?.isActive == true) {
      return;
    }
    final mark = crossedMark(
      _marks,
      Duration(milliseconds: from.round()),
      Duration(milliseconds: to.round()),
    );
    if (mark == null) return;
    unawaited(
      AppHaptics.play(
        mark.subpoint ? AppHaptics.selection : AppHaptics.lightImpact,
        fallback: mark.subpoint ? HapticFeedback.selectionClick : HapticFeedback.lightImpact,
      ),
    );
    _tickTimer = Timer(const Duration(milliseconds: 45), () {});
  }

  void _previewSlider(double ms) {
    _tick(_scrubbingMilliseconds, ms);
    _directStart ??= _pendingSeek ?? _seekTarget ?? _controller?.value.position;
    setState(() => _scrubbingMilliseconds = ms);
  }

  Widget _seekHint(VideoPlayerController controller, double scrub) {
    final start = _gestureStart ?? _directStart;
    final target = Duration(milliseconds: scrub.round());
    return ElrcSeekHint(
      time: target,
      duration: controller.value.duration,
      delta: start == null ? null : target - start,
      cancelled: _cancelScrub,
      slow: _gestureStart == null ? null : _slowScrub,
      marks: _marks,
    );
  }

  void _scrub(Duration delta, bool cancel, bool slow) {
    final c = _controller;
    if (c == null || _controlling) return;
    _gestureStart ??= _pendingSeek ?? _seekTarget ?? c.value.position;
    final target = (_gestureStart! + delta)
        .inMilliseconds
        .toDouble()
        .clamp(0.0, c.value.duration.inMilliseconds.toDouble());
    if (!cancel && !_cancelScrub) {
      _tick(_scrubbingMilliseconds ?? _gestureStart!.inMilliseconds.toDouble(), target);
    }
    setState(() {
      _stopSkipping();
      _slowScrub = slow;
      _cancelScrub = cancel;
      _scrubbingMilliseconds = target;
    });
  }

  void _finishScrub(bool cancel) {
    if (_gestureStart == null || !mounted || _closing) return;
    final target = cancel || _cancelScrub ? null : _scrubbingMilliseconds;
    setState(_clearPreview);
    if (target != null) _jump(Duration(milliseconds: target.round()));
    _scheduleHide();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_closing || !mounted) return;
    if (state != AppLifecycleState.resumed) {
      if (_skip != null) setState(_stopSkipping);
      _cancelPreview();
      _hold(false);
    }
    if (!_mobile) {
      if (state == AppLifecycleState.resumed) {
        unawaited(_levels.refresh());
        _scheduleViewport(restore: true);
      }
      return;
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(_levels.refresh());
      if (_pip.active) unawaited(_pip.reconcileAndroid());
      _scheduleViewport(restore: true);
      _background = false;
      if (!_pip.active && _resumeAfterBackground && _controller?.value.isPlaying == false) {
        _toggle();
      }
      _resumeAfterBackground = false;
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _background = true;
      _hold(false);
      if (!_pip.active && !_pipTransition && _controller?.value.isPlaying == true) {
        _resumeAfterBackground = true;
        _toggle();
      }
    }
  }

  // The inline player stays interactive while AVKit prepares its media.
  // Freeze only the final handoff, after checking that the same feeds still own it.
  Future<ElrcPipPlayback?> _prepareNative(VideoPlayerController c, int audio) async {
    if (!_isCurrent(c) ||
        _loading ||
        _controlling ||
        _scrubbingMilliseconds != null ||
        _temporary ||
        _previews.audio != audio) {
      return null;
    }
    _nativePlaying = c.value.isPlaying;
    setState(() {
      _yielding = c;
      _controlling = true;
    });
    try {
      await Future.wait([
        _previews.pauseForHandoff(),
        if (_nativePlaying) c.pause(),
      ]).timeout(const Duration(seconds: 3));
      if (!_isCurrent(c) || _previews.audio != audio || c.value.isPlaying) return null;
      _nativeTime.value = c.value.position;
      return (
        position: _nativeTime.value,
        playing: _nativePlaying,
        speed: c.value.playbackSpeed,
        volume: _volume,
      );
    } on Object {
      return null;
    }
  }

  void _endHandoff() {
    final owner = _yielding;
    _yielding = null;
    if (owner != null && _isCurrent(owner)) _controlling = false;
  }

  Future<void> _enterPip() async {
    if (_pipTransition || _pip.active || !_pip.supported || _controlling) return;
    _cancelPreview();
    _pipTransition = true;
    try {
      if (_fullscreen && isDesktop()) {
        _setFullscreen(false);
        await Future<void>.delayed(const Duration(milliseconds: 320));
      }
      final c = _controller;
      if (!mounted || _closing || c == null || _loading) return;
      final box = _activeVideoKey.currentContext?.findRenderObject() as RenderBox?;
      final rect = box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size;
      final audio = _previews.audio;
      _nativeTime.value = c.value.position;
      _nativePlaying = c.value.isPlaying;
      Future<ElrcPipPlayback?>? preparation;
      final success = await _pip.enter(
        prepareNative: () => preparation = _prepareNative(c, audio),
        source: widget.sources[_selected].uri,
        audioSource: audio == _selected ? null : widget.sources[audio].uri,
        sourceRect: rect,
        position: c.value.position,
        playing: c.value.isPlaying,
        speed: c.value.playbackSpeed,
        volume: _volume,
        aspectRatio: c.value.aspectRatio,
      );
      // The native timeout may race an asynchronous pause. Never let a late
      // pause stop a player that has already resumed after cancellation.
      if (preparation != null) await preparation;
      if (_yielding != null && mounted && !_closing) {
        setState(_endHandoff);
        if (!success && _isCurrent(c)) {
          _settingsChanged();
          if (_background) {
            _resumeAfterBackground = _nativePlaying;
          } else if (_nativePlaying != c.value.isPlaying) {
            _toggle();
          }
        }
      }
      if (!success && _isCurrent(c)) {
        _info('当前设备无法打开画中画');
        if (_background && c.value.isPlaying) {
          _resumeAfterBackground = true;
          _toggle();
        }
      }
    } finally {
      _pipTransition = false;
    }
  }

  void _pipChanged() {
    if (!mounted || _closing) return;
    final active = _pip.active;
    final changed = _pipActive != active;
    setState(() {
      _pipActive = active;
      if (active) _endHandoff();
      if (changed) {
        _clearPreview();
        _stopSkipping();
        _controlsVisible = true;
        _locked = _panel = false;
        if (_nativePip) {
          _nativeFullscreen = _fullscreen ? _orientation : null;
          _changeFullscreen(false);
        } else if (_pip.usesNativePlayer) {
          final restore = _nativeFullscreen != null && _nativeFullscreen == _orientation;
          // Keep the search panel visible if the keyboard is still open.
          if ((restore || (_phone && !_portrait)) && !_anyMaterialsHasFocus) {
            _changeFullscreen(true);
          }
          _nativeFullscreen = null;
        }
      }
    });
    if (!changed) return;
    if (active) {
      unawaited(_setRotationLock(null));
      unawaited(_stopDeviceRotation());
    }
    _hideTimer?.cancel();
    _hold(false);
    final c = _controller;
    if (_pip.usesNativePlayer && c != null) {
      if (active) {
        _scheduleViewport(restore: true);
        // A quick return may arrive before the platform acknowledges pause.
        if (c.value.isPlaying) _nativePause = _runControl(c, '暂停', c.pause);
      } else {
        unawaited(_restoreNative(c));
      }
    }
    if (active) {
      _configurePreviews();
    } else {
      _scheduleViewport(restore: true);
    }
  }

  Future<void> _restoreNative(VideoPlayerController c) async {
    _nativeSeek++;
    final pause = _nativePause;
    _nativePause = null;
    if (pause != null) await pause;
    if (!_isCurrent(c) || _nativePip) return;
    await _seek(c, _nativeTime.value.inMilliseconds.toDouble());
    if (!_isCurrent(c) || _nativePip) return;
    if (_background) _resumeAfterBackground = _nativePlaying;
    _resumePlaying = _nativePlaying;
    // Apply the preferences the user changed while AVKit owned playback.
    _settingsChanged();
    if (_isCurrent(c) && !_background && _nativePlaying != c.value.isPlaying) _toggle();
  }

  void _applyCameraSelection(CameraSelection selection) {
    if (!mounted || _closing) return;
    setState(() => _picked = selection.indices);
    _settings.layout = selection.layout;
    _settings.audio = selection.audio;
    _settings.camera = _label(selection.indices.first);
    if (_selected != selection.indices.first && !_loading) {
      unawaited(_load(selection.indices.first));
    } else {
      _configurePreviews();
    }
  }

  Future<void> _chooseCameras({BuildContext? anchorContext}) async {
    final selection = await showElrcCameras(
      context,
      widget.sources,
      _visible,
      _settings,
      anchorContext: anchorContext,
      onChanged: isDesktop() ? _applyCameraSelection : null,
    );
    if (selection != null) _applyCameraSelection(selection);
  }

  void _select(int index) {
    if (_loading || _controlling || _selected == index) return;
    _unavailable.remove(index);
    if (_picked case final ids?) {
      _picked = [index, ...ids.where((i) => i != index)];
    }
    if (widget.settings != null) _settings.camera = _label(index);
    if (!_loading && _selected != index) unawaited(_load(index));
  }

  List<({String value, String label, IconData icon, String symbol})> get _menuEntries => [
        if (!_nativePip && widget.sources.length > 1)
          (value: 'cameras', label: '画面与音源', icon: TpIcons.recordings, symbol: 'video'),
        if (_study.available)
          (value: 'bookmark', label: '添加时间书签', icon: TpIcons.addBookmark, symbol: 'bookmark'),
        if (_pip.supported)
          (
            value: 'pip',
            label: _nativePip ? '返回播放器' : '画中画',
            icon: TpIcons.pictureInPicture,
            symbol: _nativePip ? 'pip.exit' : 'pip.enter',
          ),
        (value: 'details', label: '视频详情', icon: TpIcons.info, symbol: 'info.circle'),
        (
          value: 'help',
          label: _mobile ? '手势说明' : '快捷键说明',
          icon: TpIcons.help,
          symbol: 'questionmark.circle',
        ),
        (value: 'settings', label: '录播设置', icon: TpIcons.settings, symbol: 'gearshape'),
      ];

  List<TpPopupMenuItem> get _tpMenuItems => [
        for (final entry in _menuEntries)
          TpPopupMenuItem(
            icon: entry.icon,
            label: entry.label,
            onTap: () => unawaited(_runMenuAction(entry.value)),
          ),
      ];

  Future<void> _runMenuAction(String? choice) async {
    if (_locked || !mounted || _closing || choice == null) return;
    switch (choice) {
      case 'cameras':
        await _chooseCameras();
      case 'pip':
        if (_nativePip) {
          await _pip.exit();
        } else {
          await _enterPip();
        }
      case 'details':
        await showElrcDetails(
          context,
          widget.sources,
          _selected,
          _previews.audio,
          (i) => i == _selected ? _controller : _previews[i],
        );
      case 'bookmark':
        await _study.bookmark(
          context,
          _nativePip ? _nativeTime.value : _controller?.value.position ?? Duration.zero,
        );
      case 'help':
        await showElrcHelp(context, _settings, mobile: _mobile);
      case 'settings':
        await showElrcSettings(context, _settings);
    }
    if (mounted && !_closing) _showControls();
  }

  Future<void> _menuFrom(BuildContext anchorContext) async {
    if (_locked || !mounted) return;
    final renderObject = anchorContext.findRenderObject();
    final anchor = renderObject is RenderBox && renderObject.attached && renderObject.hasSize
        ? (renderObject.localToGlobal(Offset.zero) & renderObject.size)
        : Rect.fromLTWH(MediaQuery.sizeOf(context).width - 48, 50, 40, 40);
    await showTpPopupMenu(
      context: anchorContext,
      anchor: anchor,
      items: _tpMenuItems,
    );
  }

  Future<void> _menu([Offset? point]) async {
    if (_locked || !mounted) return;
    if (point != null) {
      await showTpContextMenu(
        context: context,
        globalPosition: point,
        items: _tpMenuItems,
      );
      return;
    }
    final size = MediaQuery.sizeOf(context);
    await showTpPopupMenu(
      context: context,
      anchor: Rect.fromLTWH(size.width - 48, 50, 40, 40),
      items: _tpMenuItems,
    );
  }

  Future<void> _choose<T>(
    String title,
    Map<T, String> options,
    T current,
    ValueChanged<T> apply,
  ) async {
    final result = await TpBottomSheet.show<T>(
      context: context,
      useRootNavigator: true,
      title: title,
      showCloseButton: true,
      expandable: false,
      padding: EdgeInsets.zero,
      builder: (sheetContext) {
        final colors = sheetContext.tpColors;
        final entries = options.entries.toList();
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            TpTokens.space2,
            0,
            TpTokens.space2,
            TpBottomSheet.contentBottomPaddingOf(sheetContext),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < entries.length; i++)
                TpCell(
                  title: entries[i].value,
                  showDivider: i < entries.length - 1,
                  trailing: entries[i].key == current
                      ? Icon(TpIcons.check, size: TpTokens.iconS, color: colors.brandInk)
                      : null,
                  onTap: () => Navigator.pop(sheetContext, entries[i].key),
                ),
            ],
          ),
        );
      },
    );
    if (result != null && mounted && !_closing) apply(result);
  }

  void _chooseSpeed({BuildContext? anchorContext}) =>
      unawaited(showElrcSpeed(context, _settings, anchorContext: anchorContext));

  void _chooseCaptions({BuildContext? anchorContext}) {
    final options = {
      'off': '关闭',
      'source': '原文',
      'en': '英文',
      'both': '双语',
      ..._study.languages,
    };
    if (!isDesktop()) {
      unawaited(
        _choose<String>(
          '字幕语言',
          options,
          _settings.captions,
          (language) => _settings.captions = language,
        ),
      );
      return;
    }
    unawaited(
      showElrcAnchoredPopover<void>(
        context: context,
        anchorContext: anchorContext,
        width: 248,
        barrierLabel: '关闭字幕设置',
        builder: (popoverContext, _) => ListenableBuilder(
          listenable: _settings,
          builder: (context, _) {
            final colors = context.tpColors;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '字幕语言',
                  style: TpTypography.cardTitle(colors),
                ),
                const SizedBox(height: TpTokens.space1),
                for (final entry in options.entries)
                  TpRipple(
                    borderRadius: BorderRadius.circular(TpTokens.radiusS),
                    onTap: () => _settings.captions = entry.key,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              entry.value,
                              style: TextStyle(
                                color: entry.key == _settings.captions
                                    ? colors.brandInk
                                    : colors.textPrimary,
                                fontWeight: entry.key == _settings.captions
                                    ? FontWeight.w600
                                    : FontWeight.normal,
                              ),
                            ),
                          ),
                          if (entry.key == _settings.captions)
                            Icon(TpIcons.check, size: TpTokens.iconS, color: colors.brandInk),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: TpTokens.space2),
                const TpDivider(height: 1),
                const SizedBox(height: TpTokens.space2),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '字号',
                        style: TpTypography.itemMeta(colors),
                      ),
                    ),
                    Row(
                      spacing: TpTokens.space1,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TpIconButton(
                          tooltip: '减小字号',
                          size: 30,
                          iconSize: 15,
                          icon: TpIcons.minus,
                          onPressed: _settings.subtitleSize <= 12
                              ? null
                              : () => _settings.subtitleSize =
                                  (_settings.subtitleSize - 2).clamp(12.0, 32.0),
                        ),
                        SizedBox(
                          width: 28,
                          child: Text(
                            '${_settings.subtitleSize.toInt()}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontFeatures: TpTypography.tabularFigures,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        TpIconButton(
                          tooltip: '增大字号',
                          size: 30,
                          iconSize: 15,
                          icon: TpIcons.add,
                          onPressed: _settings.subtitleSize >= 32
                              ? null
                              : () => _settings.subtitleSize =
                                  (_settings.subtitleSize + 2).clamp(12.0, 32.0),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  bool get _landscapeControls => _fullscreen && !_portrait && !_pip.active;

  ThemeData get _videoTheme {
    final current = context.tpColors;
    final standard =
        current.brand == TpTokens.techRedLight || current.brand == TpTokens.techRedDark;
    final colors =
        current.isDark ? current : TpColors.dark(accent: standard ? null : current.brand);
    return ThemeData.dark().copyWith(
      colorScheme: colors.toColorScheme(),
      iconTheme: const IconThemeData(color: Colors.white, size: 22),
      extensions: [colors],
    );
  }

  Widget _topControls() => DecoratedBox(
        key: const ValueKey('elrc-top-gradient'),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.black87, Colors.black54, Colors.transparent],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 2, 6, 14),
            child: SizedBox(
              height: 48,
              child: LayoutBuilder(
                builder: (context, box) {
                  final showNames =
                      box.maxWidth >= 675 && MediaQuery.textScalerOf(context).scale(13) < 19;
                  Widget action(IconData icon, String title, VoidCallback onTap) {
                    if (!showNames) {
                      return IconButton(
                        tooltip: title,
                        onPressed: onTap,
                        icon: Icon(icon, size: 20),
                      );
                    }
                    return TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 9),
                        minimumSize: const Size(44, 44),
                      ),
                      onPressed: onTap,
                      icon: Icon(icon, size: 17),
                      label: Text(title, style: const TextStyle(fontSize: 13)),
                    );
                  }

                  return Row(
                    children: [
                      IconButton(
                        tooltip: '返回',
                        onPressed: () => _setFullscreen(false),
                        icon: const Icon(TpIcons.chevronLeft, size: 26),
                      ),
                      Expanded(
                        child: Text(
                          '${widget.courseName} · ${widget.lessonTitle}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                            fontFeatures: TpTypography.tabularFigures,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: box.maxWidth * .63),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              if (widget.sources.length > 1)
                                Builder(
                                  builder: (btnCtx) => action(
                                    TpIcons.recordings,
                                    '机位 · ${_label(_selected)}',
                                    () => _chooseCameras(anchorContext: btnCtx),
                                  ),
                                ),
                              if (_study.available)
                                Builder(
                                  builder: (btnCtx) => action(
                                    _settings.captions == 'off'
                                        ? TpIcons.captionsOff
                                        : TpIcons.captions,
                                    '字幕',
                                    () => _chooseCaptions(anchorContext: btnCtx),
                                  ),
                                ),
                              if (_pip.supported)
                                action(TpIcons.pictureInPicture, '画中画', _enterPip),
                              if (_study.available)
                                action(
                                  TpIcons.course,
                                  '资料',
                                  () => setState(() => _panel = !_panel),
                                ),
                            ],
                          ),
                        ),
                      ),
                      Builder(
                        builder: (btnCtx) => IconButton(
                          tooltip: '更多',
                          onPressed: () => unawaited(_menuFrom(btnCtx)),
                          icon: const Icon(TpIcons.more),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );

  Widget _centerPlay(VideoPlayerController controller) => ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: controller,
        builder: (context, value, _) => IconButton(
          key: const ValueKey('elrc-center-play'),
          tooltip: value.isPlaying ? '暂停' : '播放',
          style: IconButton.styleFrom(
            backgroundColor: Colors.black45,
            foregroundColor: Colors.white,
            minimumSize: const Size.square(60),
          ),
          iconSize: 30,
          icon: Icon(value.isPlaying ? TpIcons.pause : TpIcons.play),
          onPressed: _controlling ? null : _toggle,
        ),
      );

  // Keep the progress bar above the time/actions row on every platform and
  // state with a clear non-overlapping visual gap while preserving a 44dp
  // touch target on phones.
  static const _actionsHeight = 34.0;
  static const _controlButtonSize = 32.0;
  static const _controlIconSize = 22.0;
  double get _actionsBottom => _mobile ? 4.0 : 6.0;
  double get _timelineHeight => _mobile ? 44.0 : 28.0;
  double get _railCenter => _mobile ? 48.0 : 51.0;
  double get _sliderBottom => _railCenter - _timelineHeight / 2;
  double get _controlsHeight => _sliderBottom + _timelineHeight;
  double get _seekHintBottom => _railCenter + 14.0;

  Widget _controls(VideoPlayerController controller) {
    final desktop = isDesktop();
    final landscape = _landscapeControls;
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final duration = value.duration.inMilliseconds.toDouble();
        final position = _scrubbingMilliseconds ??
            (_pendingSeek ?? _seekTarget ?? value.position).inMilliseconds.toDouble();
        final slider = SizedBox(
          height: _timelineHeight,
          child: ElrcTimeline(
            duration: duration,
            position: position,
            ranges: widget.session?.ranges ?? const [],
            buffered: value.buffered,
            marks: _marks,
            bookmarks: _bookmarkTimes,
            emphasized: _scrubbingMilliseconds != null,
            onChanged: _previewSlider,
            onSeek: (ms) => unawaited(_seek(controller, ms)),
            enabled: !_controlling || _seeking,
            onCancel: _cancelPreview,
          ),
        );
        Widget icon(IconData icon, String tooltip, VoidCallback? action) => IconButton(
              onPressed: action,
              tooltip: tooltip,
              iconSize: _controlIconSize,
              visualDensity: VisualDensity.standard,
              style: IconButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size.square(_controlButtonSize),
                maximumSize: const Size.square(_controlButtonSize),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(icon),
            );
        final actions = LayoutBuilder(
          builder: (context, box) {
            final geometry = ElrcTrackGeometry(
              box.maxWidth,
              MediaQuery.systemGestureInsetsOf(context),
            );
            final wide = box.maxWidth >= 640;
            final mark = markAt(_marks, Duration(milliseconds: position.round()));
            final hasTextExit =
                landscape && wide && MediaQuery.textScalerOf(context).scale(14) < 19;
            final leftSkipFirst = landscape && desktop && box.maxWidth >= 380;
            final leftPlayFirst = !landscape;
            // Align the visual edges of the first/last control glyphs directly
            // with the progress bar's track start and end (16dp + gesture insets).
            final leftGlyphMargin = leftPlayFirst ? 5.0 : (leftSkipFirst ? 4.0 : 0.0);
            const rightGlyphMargin = 5.0;
            final leftPad = math.max(0.0, geometry.left - leftGlyphMargin);
            final rightPad = math.max(0.0, geometry.right - rightGlyphMargin);
            final showMark = (landscape || desktop) && mark != null && box.maxWidth >= 500;
            final tools = [
              if (_study.available && _fullscreen && !landscape)
                icon(TpIcons.course, '资料', () => setState(() => _panel = !_panel)),
              Builder(
                builder: (btnCtx) => TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    minimumSize: const Size(40, _controlButtonSize),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => _chooseSpeed(anchorContext: btnCtx),
                  child: Text(
                    prettyRate(_settings.speed),
                    style: const TextStyle(fontFeatures: TpTypography.tabularFigures),
                  ),
                ),
              ),
              if (widget.sources.length > 1 &&
                  (_fullscreen || desktop || _wide || _study.available || isIos()))
                if (landscape && wide)
                  Builder(
                    builder: (btnCtx) => TextButton.icon(
                      onPressed: () => _chooseCameras(anchorContext: btnCtx),
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        minimumSize: const Size(40, _controlButtonSize),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(TpIcons.recordings, size: 17),
                      label: const Text('机位'),
                    ),
                  )
                else
                  Builder(
                    builder: (btnCtx) => icon(
                      TpIcons.recordings,
                      '选择画面',
                      _loading ? null : () => _chooseCameras(anchorContext: btnCtx),
                    ),
                  ),
              if (_study.available && !landscape)
                Builder(
                  builder: (btnCtx) => icon(
                    _settings.captions == 'off' ? TpIcons.captionsOff : TpIcons.captions,
                    '字幕',
                    () => _chooseCaptions(anchorContext: btnCtx),
                  ),
                ),
              if (desktop)
                icon(
                  _volume == 0 ? TpIcons.muted : TpIcons.volume,
                  _volume == 0 ? '取消静音' : '静音',
                  () => _key(LogicalKeyboardKey.keyM),
                ),
              if (desktop && wide)
                SizedBox(
                  width: 78,
                  child: ElrcVolumeControl(volume: _volume, change: _changeVolume),
                ),
              if (_study.available && desktop && wide)
                icon(
                  TpIcons.addBookmark,
                  '添加时间书签',
                  () => unawaited(_study.bookmark(context, value.position)),
                ),
              if (_pip.supported && desktop && wide && !landscape)
                icon(TpIcons.pictureInPicture, '画中画', _enterPip),
            ];
            final toolsStrip = SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(mainAxisSize: MainAxisSize.min, children: tools),
            );
            final indicator = SizedBox(
              width: box.maxWidth < 400 ? 78 : 110,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  children: [
                    Text(playerTime(Duration(milliseconds: position.round()))),
                    const Text(' / ', style: TextStyle(color: Colors.white54)),
                    Text(playerTime(value.duration), style: const TextStyle(color: Colors.white70)),
                  ],
                ),
              ),
            );
            return Padding(
              padding: EdgeInsets.fromLTRB(leftPad, 0, rightPad, 0),
              child: Row(
                children: [
                  if (leftPlayFirst)
                    icon(
                      value.isPlaying ? TpIcons.pause : TpIcons.play,
                      value.isPlaying ? '暂停' : '播放',
                      _controlling ? null : _toggle,
                    ),
                  if (desktop && box.maxWidth >= 380) ...[
                    ElrcSkipButton(
                      seconds: _settings.step,
                      forward: false,
                      action: () => _step(-1),
                    ),
                    ElrcSkipButton(
                      seconds: _settings.step,
                      forward: true,
                      action: () => _step(1),
                    ),
                  ],
                  if (box.maxWidth >= 230) indicator,
                  if (showMark) ...[
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          '·  ${mark.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ),
                    ),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: box.maxWidth * (box.maxWidth < 640 ? 0.42 : 0.52),
                      ),
                      child: toolsStrip,
                    ),
                  ] else
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: toolsStrip,
                      ),
                    ),
                  if (_fullscreen && !landscape && box.maxWidth >= 200)
                    Builder(
                      builder: (btnCtx) => icon(
                        TpIcons.more,
                        '更多',
                        () => unawaited(_menuFrom(btnCtx)),
                      ),
                    ),
                  if (hasTextExit)
                    Tooltip(
                      message: '退出全屏',
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          minimumSize: const Size(40, _controlButtonSize),
                          padding: const EdgeInsets.only(left: 8, right: rightGlyphMargin),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _setFullscreen(false),
                        icon: const Icon(TpIcons.fullscreenExit, size: 18),
                        label: const Text('退出全屏'),
                      ),
                    )
                  else
                    _fullscreenButton(compact: true),
                ],
              ),
            );
          },
        );
        return Material(
          color: Colors.transparent,
          child: Theme(
            data: _videoTheme,
            child: DefaultTextStyle(
              style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                    color: Colors.white,
                    fontSize: 13,
                    fontFeatures: TpTypography.tabularFigures,
                  ),
              child: SizedBox(
                height: _controlsHeight,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: _sliderBottom,
                      child: ExcludeFocus(excluding: desktop, child: slider),
                    ),
                    if (_scrubbingMilliseconds == null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: _actionsBottom,
                        height: _actionsHeight,
                        child: actions,
                      ),
                    if (_scrubbingMilliseconds case final scrub?)
                      Positioned(
                        left: 16,
                        right: 16,
                        bottom: _seekHintBottom,
                        child: IgnorePointer(child: _seekHint(controller, scrub)),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  double _mobilePanelWidth(double width) => (width * .5).clamp(math.min(250.0, width), width);

  Widget _playbackArea({required GlobalKey videoKey}) {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TpCircularProgress(size: 32, strokeWidth: 3),
            SizedBox(height: 16),
            Text('正在加载视频'),
          ],
        ),
      );
    }
    if (_error case final error?) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(TpTokens.pageHorizontalPadding),
          child: TpPageBody(
            maxWidth: 440,
            child: TpStateCard.error(
              title: '视频加载失败',
              message: error,
              primaryActionLabel: '重新加载',
              onPrimaryAction: () {
                _unavailable.clear();
                unawaited(_load(_selected));
              },
              footer: Text(
                ElrcPlayerPage.diagnosticHint,
                textAlign: TextAlign.center,
                style: TpTypography.cardMeta(context.tpColors),
              ),
            ),
          ),
        ),
      );
    }

    if (_nativePip) {
      return Material(
        key: videoKey,
        color: Colors.black,
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: _pip.exit,
              icon: const Icon(TpIcons.pictureInPicture),
              label: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('正在以画中画播放'),
                  SizedBox(width: 12),
                  Text('返回播放器', style: TextStyle(decoration: TextDecoration.underline)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final controller = _controller!;
    final pip = _windowPip;
    final overlayOpen = _panel && _mobile && !_wide && !_portrait && _fullscreen;
    final scrub = _scrubbingMilliseconds;
    final swiping = _gestureStart != null && scrub != null && !pip;
    final skip = !pip && scrub == null && !overlayOpen && !_locked ? _skip : null;
    final visible =
        _controlsVisible && !_locked && !pip && !overlayOpen && !swiping && skip == null;
    final cameras = _visible;
    final feed = ElrcCameraGrid(
      indices: cameras,
      label: _label,
      controller: (i) => i == _selected ? controller : _previews[i],
      error: _previews.failed,
      retry: _previews.retry,
      select: _select,
      grid: _layout == 'grid' || (cameras.length == 2 && _mobile && _portrait && !_wide),
      gridDirection: _mobile && _portrait && _fullscreen ? Axis.vertical : Axis.horizontal,
      showLabels: scrub == null && skip == null,
      topControlsExtent: _landscapeControls && visible ? 50 : 0,
      cover: _settings.fitCover && cameras.length == 1,
      zoomable: _mobile && !_wide,
      mainRatio: _settings.mainRatio,
      topRatio: _settings.topRatio,
      saveRatio: (main, top) {
        _settings.mainRatio = main;
        _settings.topRatio = top;
      },
      resizable: isDesktop(),
      locked: _locked,
    );
    final bottom = _fullscreen && !pip ? MediaQuery.paddingOf(context).bottom : 0.0;
    return Listener(
      onPointerSignal: (isDesktop() && _fullscreen && !_locked && !pip)
          ? (signal) {
              if (signal is PointerScrollEvent && signal.scrollDelta.dy != 0) {
                GestureBinding.instance.pointerSignalResolver.register(signal, (event) {
                  _wheelVolume((event as PointerScrollEvent).scrollDelta.dy);
                });
              }
            }
          : null,
      child: MouseRegion(
        onHover: isDesktop() ? (_) => _showControls() : null,
        child: ColoredBox(
          key: videoKey,
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (pip)
                feed
              else
                ElrcVideoGestures(
                  mobile: _mobile,
                  locked: _locked,
                  settings: _settings,
                  volume: _volume,
                  levels: _levels,
                  skipping: skip != null,
                  onLevel: (kind, amount) {
                    if (kind == ElrcLevel.volume && amount > 0) _unmuteDecoderIfMuted();
                    _showNotice(level: (kind, amount));
                  },
                  duration: controller.value.duration,
                tap: () {
                  if (_skip != null) setState(_stopSkipping);
                  if (_mobile) {
                    if (_controlsVisible) {
                      setState(() {
                        _clearPreview();
                        _controlsVisible = false;
                      });
                    } else {
                      _showControls();
                    }
                  } else if (_fullscreen && !_controlsVisible) {
                    _showControls();
                  } else {
                    _toggle();
                  }
                },
                doubleTap: (region) {
                  if (!_mobile) {
                    if (region != 1) {
                      _step(region - 1, gesture: true);
                    } else {
                      _setFullscreen(!_fullscreen);
                    }
                  } else if (region == 1) {
                    _toggle();
                  } else {
                    _step(region - 1, gesture: true);
                  }
                },
                menu: _menu,
                hold: _hold,
                scrub: _scrub,
                finish: _finishScrub,
                setVolume: _changeVolume,
                info: _info,
                child: feed,
              ),
            if (_study.available && _settings.captions != 'off' && !swiping)
              Positioned.fill(
                right: overlayOpen ? _mobilePanelWidth(MediaQuery.sizeOf(context).width) : 0,
                bottom: visible ? _controlsHeight + bottom : 0,
                child: IgnorePointer(
                  ignoring: _locked || pip,
                  child: ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: controller,
                    builder: (context, value, _) => _study.captions(value.position),
                  ),
                ),
              ),
            if (_landscapeControls && visible && scrub == null) ...[
              Positioned(left: 0, right: 0, top: 0, child: _topControls()),
              Center(child: _centerPlay(controller)),
            ],
            if (visible || swiping)
              Positioned(
                // Hiding the landscape header changes the order of Stack
                // children. Keep the active slider and its pointer together.
                key: const ValueKey('elrc-controls-layer'),
                left: 0,
                right: 0,
                bottom: 0,
                child: DecoratedBox(
                  key: const ValueKey('elrc-bottom-gradient'),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.0, 0.22, 0.48, 0.75, 1.0],
                      colors: [
                        Colors.black.withValues(alpha: 0.0),
                        Colors.black.withValues(alpha: 0.12),
                        Colors.black.withValues(alpha: 0.34),
                        Colors.black.withValues(alpha: 0.58),
                        Colors.black.withValues(alpha: 0.76),
                      ],
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.only(top: visible ? 26.0 : 12.0),
                    child: SafeArea(
                      top: false,
                      bottom: _fullscreen,
                      child: visible
                          ? _controls(controller)
                          : IgnorePointer(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 16),
                                    child: _seekHint(controller, scrub!),
                                  ),
                                  if (!_cancelScrub)
                                    SizedBox(
                                      height: 30,
                                      child: ElrcTimeline(
                                        duration:
                                            controller.value.duration.inMilliseconds.toDouble(),
                                        position: scrub,
                                        marks: _marks,
                                        bookmarks: _bookmarkTimes,
                                        ranges: widget.session?.ranges ?? const [],
                                        buffered: controller.value.buffered,
                                        emphasized: true,
                                        onChanged: (_) {},
                                        onSeek: (_) {},
                                      ),
                                    )
                                  else
                                    const SizedBox(height: 14),
                                ],
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            if (skip != null) ElrcSkipOverlay(skip: skip, duration: controller.value.duration),
            if ((_temporary || _notice != null || _level != null) &&
                !pip &&
                scrub == null &&
                skip == null)
              SafeArea(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: ElrcPlayerHud(
                      level: _level,
                      holdSpeed: _temporary ? _settings.holdSpeed : null,
                      message: _notice,
                    ),
                  ),
                ),
              ),
            if (_mobile &&
                _fullscreen &&
                _controlsVisible &&
                !pip &&
                !overlayOpen &&
                scrub == null &&
                skip == null)
              Align(
                alignment: Alignment.centerLeft,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: IconButton(
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black45,
                        foregroundColor: Colors.white,
                        minimumSize: const Size.square(44),
                      ),
                      tooltip: _locked ? '解锁屏幕' : '锁定屏幕',
                      icon: Icon(_locked ? TpIcons.lock : TpIcons.unlock),
                      onPressed: () {
                        setState(() {
                          _clearPreview();
                          _locked = !_locked;
                        });
                        _showControls();
                      },
                    ),
                  ),
                ),
              ),
            if (pip && !isAndroid())
              Align(
                alignment: Alignment.bottomRight,
                child: Material(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(TpTokens.radiusS),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ValueListenableBuilder<VideoPlayerValue>(
                        valueListenable: controller,
                        builder: (context, value, _) => IconButton(
                          tooltip: value.isPlaying ? '暂停' : '播放',
                          onPressed: _toggle,
                          color: Colors.white,
                          icon: Icon(value.isPlaying ? TpIcons.pause : TpIcons.play),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(TpIcons.fullscreen),
                        color: Colors.white,
                        onPressed: _pip.exit,
                        tooltip: '返回播放器',
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _materials({bool compact = false, bool fullscreen = false}) {
    final c = _controller;
    if (c == null || !_study.available) return const SizedBox.shrink();
    return FocusScope(
      key: ValueKey(fullscreen ? 'elrc-materials-full' : 'elrc-materials-inline'),
      node: fullscreen ? _fullMaterialsFocus : _inlineMaterialsFocus,
      child: _ThrottledStudyPosition(
        listenable: _nativePip ? _nativeTime : c,
        readPosition: () => _nativePip ? _nativeTime.value : c.value.position,
        readDuration: () => c.value.duration,
        builder: (context, position, duration) => _study.panel(
          position,
          (target) {
            if (compact) setState(() => _panel = false);
            _jump(target);
          },
          compact: compact,
          duration: duration,
          onRelogin: widget.onRelogin,
        ),
      ),
    );
  }

  Widget _fullBody() {
    if (_loading) {
      return SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            _playbackArea(videoKey: _fullVideoKey),
            Align(alignment: Alignment.topRight, child: _fullscreenButton()),
          ],
        ),
      );
    }
    if (!_study.available || !_panel || _pip.active) {
      return _playbackArea(videoKey: _fullVideoKey);
    }
    final media = MediaQuery.sizeOf(context);
    final vertical = media.height >= media.width;
    final video = _playbackArea(videoKey: vertical ? _fullPanelVideoKey : _fullVideoKey);
    final compact = !vertical && _mobile && !_wide;
    final width = vertical
        ? media.width
        : compact
            ? _mobilePanelWidth(media.width)
            : math.min(420.0, media.width * .4);
    final panel = SizedBox(
      width: width.toDouble(),
      child: Material(
        color: _videoTheme.colorScheme.surface.withValues(alpha: compact ? .92 : 1),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: TpTokens.space3,
                  vertical: TpTokens.space1,
                ),
                child: Row(
                  spacing: TpTokens.space1,
                  children: [
                    Expanded(
                      child: Text(
                        '学习资料',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TpTypography.cardTitle(context.tpColors),
                      ),
                    ),
                    if (!compact && !vertical)
                      TpIconButton(
                        variant: TpIconButtonVariant.standard,
                        onPressed: () => setState(() => _panelLeft = !_panelLeft),
                        tooltip: _panelLeft ? '停靠右侧' : '停靠左侧',
                        icon: _panelLeft ? TpIcons.sidebar : TpIcons.sidebarRight,
                      ),
                    TpIconButton(
                      variant: TpIconButtonVariant.standard,
                      tooltip: '收起资料',
                      icon: TpIcons.close,
                      onPressed: () => setState(() => _panel = false),
                    ),
                  ],
                ),
              ),
              Expanded(child: _materials(compact: compact, fullscreen: true)),
            ],
          ),
        ),
      ),
    );
    if (vertical) {
      return LayoutBuilder(
        builder: (context, box) {
          final hide = box.maxHeight < 280;
          final height = math.min(box.maxWidth * 9 / 16, box.maxHeight * .5);
          return Column(
            children: [
              Offstage(
                offstage: hide,
                child: SizedBox(height: math.max(130.0, height), child: video),
              ),
              Expanded(child: panel),
            ],
          );
        },
      );
    }
    if (compact) {
      return Stack(
        fit: StackFit.expand,
        children: [
          video,
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _panel = false),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 1, end: 0),
              duration: appAnimationDuration(context, TgMotion.short),
              curve: TgMotion.easeOutQuint,
              builder: (_, value, child) =>
                  FractionalTranslation(translation: Offset(value, 0), child: child),
              child: panel,
            ),
          ),
        ],
      );
    }
    return Row(children: [if (_panelLeft) panel, Expanded(child: video), if (!_panelLeft) panel]);
  }

  Widget _normalBody() {
    final showDirectory = _wide && _directory && widget.directory != null;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return SafeArea(
      top: false,
      child: ElrcDirectorySplit(
        settings: _settings,
        directory: showDirectory ? widget.directory : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_lessonInAppBar && !_study.available && !isIos())
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: Text(
                  widget.lessonTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            if (!_nativePip &&
                widget.sources.length > 1 &&
                ((!_study.available && (!isIos() || _lessonInAppBar)) || _error != null))
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Row(
                  spacing: TpTokens.space2,
                  children: [
                    for (int index = 0; index < widget.sources.length; index++)
                      TpChip(
                        label: _label(index),
                        selected: index == _selected,
                        enabled: !(_loading || _controlling),
                        onTap: () => _select(index),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final video = _playbackArea(videoKey: _inlineVideoKey);
                  if (_nativePip && !_study.available) {
                    return Align(
                      alignment: Alignment.topCenter,
                      child: AspectRatio(aspectRatio: 16 / 9, child: video),
                    );
                  }
                  if (!_study.available || _error != null) return video;
                  final short = box.maxHeight < 260;
                  if (short && !keyboardOpen && !_nativePip) return video;
                  const handle = 12.0;
                  final showSplitter =
                      (_wide || isDesktop()) && !short && !keyboardOpen && !_nativePip;
                  final available = showSplitter ? box.maxHeight - handle : box.maxHeight;
                  final max = math.max(140.0, available - 130.0);
                  final defaultRatio = _wide ? ElrcSettings.defaultPlayerHeightRatio : .53;
                  final savedRatio = _dragPlayerRatio ?? _settings.playerHeightRatio;
                  final desired = savedRatio != null
                      ? available * savedRatio
                      : math.min(box.maxWidth * 9 / 16, available * defaultRatio);
                  final videoHeight = _nativePip && box.maxHeight < 360
                      ? math.min(64.0, box.maxHeight * .3)
                      : desired.clamp(130.0, max).toDouble();
                  double boundRatio(double ratio) {
                    if (available <= 0) return defaultRatio;
                    final minRatio = (130.0 / available).clamp(0.25, 0.80);
                    final maxRatio = (max / available).clamp(minRatio, 0.80);
                    return ratio.clamp(minRatio, maxRatio).toDouble();
                  }

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Keep the search field mounted while the keyboard
                      // takes the space normally reserved for the video.
                      Offstage(
                        offstage: short && (keyboardOpen || box.maxHeight < 170),
                        child: SizedBox(
                          height: videoHeight,
                          child: video,
                        ),
                      ),
                      if (showSplitter)
                        MouseRegion(
                          cursor: SystemMouseCursors.resizeRow,
                          child: GestureDetector(
                            key: const ValueKey('elrc-player-height-splitter'),
                            behavior: HitTestBehavior.opaque,
                            onDoubleTap: () {
                              _settings.playerHeightRatio = null;
                              setState(() => _dragPlayerRatio = null);
                            },
                            onVerticalDragUpdate: (event) {
                              if (available <= 0) return;
                              final current = _dragPlayerRatio ?? (videoHeight / available);
                              setState(
                                () => _dragPlayerRatio =
                                    boundRatio(current + event.delta.dy / available),
                              );
                            },
                            onVerticalDragCancel: () => setState(() => _dragPlayerRatio = null),
                            onVerticalDragEnd: (_) {
                              if (_dragPlayerRatio case final value?) {
                                _settings.playerHeightRatio = boundRatio(value);
                              }
                              setState(() => _dragPlayerRatio = null);
                            },
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Divider(height: handle, color: context.tpColors.divider),
                                Container(
                                  width: 36,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: context.tpColors.textMuted,
                                    borderRadius: BorderRadius.circular(TpTokens.radiusBar),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Expanded(child: _materials()),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final title = Text(_appBarTitle, maxLines: 1, overflow: TextOverflow.ellipsis);
    if (!_study.available || _lessonInAppBar) return title;
    final theme = Theme.of(context);
    final subtitle = Text(
      widget.lessonTitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TpTypography.itemMeta(context.tpColors),
    );
    if (_wide) {
      return Row(
        children: [
          Flexible(child: title),
          const SizedBox(width: 14),
          Flexible(child: subtitle),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, box) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: box.maxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              DefaultTextStyle.merge(style: theme.textTheme.titleMedium, child: title),
              subtitle,
            ],
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _bar() => AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: _appBarTitle,
          subtitle: _lessonInAppBar ? null : widget.lessonTitle,
          leadingItems: const [
            IosNativeNavigationBarItem(
              id: 'back',
              sfSymbol: 'chevron.left',
              accessibilityLabel: '返回',
            ),
          ],
          trailingItems: [
            if (_wide && widget.directory != null)
              const IosNativeNavigationBarItem(
                id: 'directory',
                sfSymbol: 'sidebar.left',
                accessibilityLabel: '切换课程目录',
              ),
            IosNativeNavigationBarItem(
              id: 'more',
              sfSymbol: 'ellipsis',
              accessibilityLabel: '更多',
              enabled: !_locked,
              menuItems: [
                for (final item in _menuEntries)
                  IosNativeNavigationBarMenuItem(
                    value: item.value,
                    title: item.label,
                    sfSymbol: item.symbol,
                  ),
              ],
            ),
          ],
          onItemPressed: (id) {
            if (id == 'directory') {
              setState(() => _directory = !_directory);
            } else if (id == 'back') {
              _close();
            }
          },
          onMenuSelected: (_, value) => unawaited(_runMenuAction(value)),
        ),
        material: () => BlurredAppBar(
          leading: TpIconButton(
            tooltip: '返回',
            onPressed: _close,
            icon: TpIcons.chevronLeft,
          ),
          title: _header(),
          actions: [
            if (_wide && widget.directory != null)
              TpIconButton(
                tooltip: _directory ? '收起课程目录' : '展开课程目录',
                onPressed: () => setState(() => _directory = !_directory),
                icon: TpIcons.sidebarRight,
              ),
            if (isDesktop())
              TpIconButton(
                tooltip: '录播设置',
                onPressed: () => unawaited(showElrcSettings(context, _settings)),
                icon: TpIcons.settings,
              ),
            TpPopupMenuButton(
              tooltip: '更多',
              icon: TpIcons.more,
              items: _locked ? const [] : _tpMenuItems,
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    registerElrcVideoBounds(context, _activeVideoKey);
    return PopScope<void>(
        canPop: !_fullscreen && !_windowPip,
        onPopInvokedWithResult: _onPop,
        child: ElrcPlaybackKeys(
          enabled: !_locked && !_loading && _error == null && !_nativePip,
          action: _key,
          hold: _hold,
          child: _fullscreen || _windowPip
              ? Theme(
                  data: _videoTheme,
                  child: AnnotatedRegion<SystemUiOverlayStyle>(
                    value: SystemUiOverlayStyle.light.copyWith(
                      systemNavigationBarColor: Colors.black,
                      systemNavigationBarDividerColor: Colors.black,
                    ),
                    child: Scaffold(
                      backgroundColor: Colors.black,
                      resizeToAvoidBottomInset: _panel,
                      body: SizedBox.expand(child: _fullBody()),
                    ),
                  ),
                )
              : AdaptiveNavigationScaffold(
                  extendBodyBehindAppBar: AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
                  insetBodyTop: true,
                  appBar: _bar(),
                  body: _normalBody(),
                ),
        ),
      );
  }
}

/// Rebuilds the study panel only when playback crosses a second boundary or
/// when duration changes, avoiding full-panel rebuilds on every video tick.
class _ThrottledStudyPosition extends StatefulWidget {
  const _ThrottledStudyPosition({
    required this.listenable,
    required this.readPosition,
    required this.readDuration,
    required this.builder,
  });

  final Listenable listenable;
  final Duration Function() readPosition;
  final Duration Function() readDuration;
  final Widget Function(BuildContext context, Duration position, Duration duration) builder;

  @override
  State<_ThrottledStudyPosition> createState() => _ThrottledStudyPositionState();
}

class _ThrottledStudyPositionState extends State<_ThrottledStudyPosition> {
  late Duration _position;
  late Duration _duration;

  @override
  void initState() {
    super.initState();
    _position = widget.readPosition();
    _duration = widget.readDuration();
    widget.listenable.addListener(_handleTick);
  }

  @override
  void didUpdateWidget(_ThrottledStudyPosition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listenable != widget.listenable) {
      oldWidget.listenable.removeListener(_handleTick);
      widget.listenable.addListener(_handleTick);
      _position = widget.readPosition();
      _duration = widget.readDuration();
    }
  }

  void _handleTick() {
    final nextPosition = widget.readPosition();
    final nextDuration = widget.readDuration();
    if (nextPosition.inSeconds != _position.inSeconds || nextDuration != _duration) {
      setState(() {
        _position = nextPosition;
        _duration = nextDuration;
      });
    }
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_handleTick);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _position, _duration);
}
