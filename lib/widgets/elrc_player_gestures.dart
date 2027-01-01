import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/elrc_player_levels.dart';
import '../services/elrc_settings.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import 'elrc_player_timeline.dart';

/// Key repeats from the OS must not also skip while the right arrow is held.
class ElrcPlaybackKeys extends StatefulWidget {
  const ElrcPlaybackKeys({
    super.key,
    required this.enabled,
    required this.action,
    required this.hold,
    required this.child,
  });
  final bool enabled;
  final ValueChanged<LogicalKeyboardKey> action;
  final ValueChanged<bool> hold;
  final Widget child;

  @override
  State<ElrcPlaybackKeys> createState() => _ElrcPlaybackKeysState();
}

class _ElrcPlaybackKeysState extends State<ElrcPlaybackKeys> with WidgetsBindingObserver {
  static final _controls = {
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.keyF,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.keyM,
    LogicalKeyboardKey.keyS,
    LogicalKeyboardKey.escape,
  };
  Timer? _delay;
  bool _held = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_key);
  }

  void _release() {
    _delay?.cancel();
    _delay = null;
    if (_held) widget.hold(false);
    _held = false;
  }

  bool _key(KeyEvent event) {
    final key = event.logicalKey;
    if (!_controls.contains(key)) return false;
    final keyboard = HardwareKeyboard.instance;
    final focus = FocusManager.instance.primaryFocus?.context;
    final editing = focus?.findAncestorWidgetOfExactType<EditableText>() != null ||
        focus?.widget is EditableText;
    if (!widget.enabled ||
        editing ||
        ModalRoute.of(context)?.isCurrent == false ||
        keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed) {
      if (key == LogicalKeyboardKey.arrowRight && event is KeyUpEvent) _release();
      return false;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (event is KeyDownEvent) {
        _release();
        _delay = Timer(const Duration(milliseconds: 300), () {
          if (mounted && widget.enabled && ModalRoute.of(context)?.isCurrent != false) {
            _held = true;
            widget.hold(true);
          }
        });
      } else if (event is KeyUpEvent) {
        final tapped = _delay != null && !_held && !event.synthesized;
        _release();
        if (tapped) widget.action(key);
      }
    } else if (event is KeyDownEvent ||
        event is KeyRepeatEvent &&
            (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown)) {
      widget.action(key);
    }
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _release();
  }

  @override
  void dispose() {
    _delay?.cancel();
    HardwareKeyboard.instance.removeHandler(_key);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class ElrcVideoGestures extends StatefulWidget {
  const ElrcVideoGestures({
    super.key,
    required this.mobile,
    required this.locked,
    required this.settings,
    required this.duration,
    this.skipping = false,
    required this.volume,
    this.levels,
    this.onLevel,
    required this.tap,
    required this.doubleTap,
    required this.menu,
    required this.hold,
    required this.scrub,
    required this.finish,
    required this.setVolume,
    required this.info,
    required this.child,
  });
  final bool mobile;
  final bool locked;
  final ElrcSettings settings;
  final Duration duration;
  final bool skipping;
  final double volume;
  final ElrcPlayerLevels? levels;
  final void Function(ElrcLevel level, double value)? onLevel;
  final VoidCallback tap;
  final ValueChanged<int> doubleTap;
  final ValueChanged<Offset> menu;
  final ValueChanged<bool> hold;
  final void Function(Duration delta, bool cancel, bool slow) scrub;
  final void Function(bool cancel) finish;
  final ValueChanged<double> setVolume;
  final ValueChanged<String> info;
  final Widget child;

  @override
  State<ElrcVideoGestures> createState() => _ElrcVideoGesturesState();
}

class _ElrcVideoGesturesState extends State<ElrcVideoGestures> with WidgetsBindingObserver {
  static const _touchPointerKinds = <PointerDeviceKind>{
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
  };

  Offset? _last;
  double _milliseconds = 0;
  int? _candidatePointer;
  PointerDeviceKind? _candidateKind;
  PointerDeviceKind? _lastPointerKind;
  int? _dragPointer;
  PointerDeviceKind? _dragPointerKind;
  Size? _dragViewSize;
  Size? _dragBoxSize;
  bool _resizeCancelScheduled = false;

  bool get _allowTouchDrag =>
      !widget.locked &&
      (widget.mobile
          ? widget.settings.gestures
          : (widget.settings.gestures || widget.settings.forceTouchGestures));

  bool get _allowMouseDrag =>
      !widget.locked &&
      (widget.mobile ? widget.settings.gestures : widget.settings.forceTouchGestures);

  Set<PointerDeviceKind>? get _dragDevices {
    if (!_allowTouchDrag) return const <PointerDeviceKind>{};
    if (_allowMouseDrag) return null;
    return _touchPointerKinds;
  }

  bool _isTouchKind(PointerDeviceKind kind) => _touchPointerKinds.contains(kind);

  bool _canDragKind(PointerDeviceKind kind) =>
      _allowMouseDrag || (_allowTouchDrag && _isTouchKind(kind));

  double _edge(Size size) => (size.width * .06).clamp(18.0, 48.0);

  void _move(Offset position, Size size) {
    final last = _last;
    if (last == null || size.isEmpty) return;
    final edge = _edge(size);
    final mid = size.height / 2;
    // Integrate each segment, splitting diagonal moves at the boundary.
    // Changing bands alone must never rescale the distance already travelled.
    final upper = last.dy < mid;
    final fraction = upper == (position.dy < mid)
        ? (upper ? 1.0 : 0.0)
        : (mid - (upper ? last.dy : position.dy)) / (position.dy - last.dy).abs();
    // Inline playback already sits inside SafeArea. Only subtract the insets
    // that are still visible here, just like the sibling timeline does.
    final track = ElrcTrackGeometry(
      (size.width - MediaQuery.paddingOf(context).horizontal).clamp(1.0, double.infinity),
      MediaQuery.systemGestureInsetsOf(context),
    );
    final fast = widget.duration.inMilliseconds / track.length;
    // Standard sensitivity moves 20 seconds per quarter of the video width.
    // Scale all three presets down together on short clips to keep fine < fast.
    final span = math.min(80000.0, widget.duration.inMilliseconds / 1.5);
    final fine = math.min(span * widget.settings.sensitivity / size.width, fast * .95);
    final dx = position.dx.clamp(0.0, size.width) - last.dx.clamp(0.0, size.width);
    _milliseconds += dx * (fine * fraction + fast * (1 - fraction));
    final cancel = position.dx < edge || position.dx >= size.width - edge;
    final repaint = cancel != _cancel || upper != (position.dy < mid);
    _cancel = cancel;
    _last = position;
    if (repaint) setState(() {});
    widget.scrub(Duration(milliseconds: _milliseconds.round()), cancel, position.dy < mid);
  }

  void _clearDragState() {
    _last = null;
    _dragPointer = null;
    _dragPointerKind = null;
    _dragViewSize = null;
    _dragBoxSize = null;
    _resizeCancelScheduled = false;
  }

  void _finish(bool cancel) {
    if (_last == null) return;
    setState(_clearDragState);
    widget.finish(cancel);
  }

  @override
  void didUpdateWidget(ElrcVideoGestures oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_allowTouchDrag) {
      _clearDragState();
      widget.levels?.cancel();
    } else if (!_allowMouseDrag &&
        _dragPointerKind != null &&
        !_isTouchKind(_dragPointerKind!)) {
      _clearDragState();
      widget.levels?.cancel();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeMetrics() {
    if (_last == null || !mounted) return;
    final view = View.maybeOf(context);
    final startSize = _dragViewSize;
    if (view == null || startSize == null) return;
    final logical = view.physicalSize / view.devicePixelRatio;
    if ((logical.width - startSize.width).abs() > 1 ||
        (logical.height - startSize.height).abs() > 1) {
      _finish(true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _finish(true);
      widget.levels?.cancel();
    }
  }

  Offset _start = Offset.zero;
  bool _cancel = false;
  bool _left = false;
  int _region = 1;
  double _initialVolume = 1;
  bool _fallbackVolume = false;
  double _latestVerticalOffset = 0;

  void _beginVertical(DragStartDetails details, Size size) {
    _start = details.localPosition;
    _left = _start.dx < size.width / 2;
    _initialVolume = widget.volume;
    _fallbackVolume = false;
    _latestVerticalOffset = 0;
    final levels = widget.levels;
    if (levels == null) {
      if (!_left) _fallbackVolume = true;
      return;
    }
    levels.begin(_left ? ElrcLevel.brightness : ElrcLevel.volume, (level, value) {
      if (!mounted) return;
      if (value == null) {
        if (level == ElrcLevel.volume && usesPlayerVolumeFallback()) {
          _fallbackVolume = true;
          widget.setVolume((_initialVolume + _latestVerticalOffset).clamp(0.0, 1.0));
          return;
        }
        widget.info(level == ElrcLevel.brightness ? '当前设备不支持调节亮度' : '请使用设备音量键调节');
      } else if (widget.onLevel != null) {
        widget.onLevel!(level, value);
      } else {
        final name = level == ElrcLevel.brightness ? '亮度' : '系统音量';
        widget.info('$name  ${(value * 100).round()}%');
      }
    });
  }

  void _adjust(DragUpdateDetails details, Size size) {
    if (size.height <= 0) return;
    final offset = (_start.dy - details.localPosition.dy) / size.height;
    _latestVerticalOffset = offset;
    if (!_left && (_fallbackVolume || widget.levels == null)) {
      widget.setVolume((_initialVolume + offset).clamp(0.0, 1.0));
    } else {
      widget.levels?.update(offset);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.levels?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final allowTouch = _allowTouchDrag;
          final allowMouse = _allowMouseDrag;
          final dragDevices = _dragDevices;
          final continuing = allowTouch && widget.skipping;
          final deviceSettings = MediaQuery.maybeGestureSettingsOf(context);
          int region(Offset point) => (point.dx * 3 / size.width).floor().clamp(0, 2);
          if (_last != null &&
              _dragBoxSize != null &&
              !_resizeCancelScheduled &&
              ((size.width - _dragBoxSize!.width).abs() > 1 ||
                  (size.height - _dragBoxSize!.height).abs() > 1)) {
            _resizeCancelScheduled = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _resizeCancelScheduled = false;
              if (mounted) _finish(true);
            });
          }
          final enableDoubleTap = (!continuing && allowTouch && widget.mobile) || !widget.mobile;
          final gestures = <Type, GestureRecognizerFactory>{
            TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              () => TapGestureRecognizer(debugOwner: this),
              (instance) {
                instance.gestureSettings = deviceSettings;
                instance.onTapDown =
                    continuing ? (details) => _region = region(details.localPosition) : null;
                instance.onTap = () {
                  if (continuing && _region != 1) {
                    widget.doubleTap(_region);
                  } else {
                    widget.tap();
                  }
                };
                instance.onSecondaryTapUp =
                    widget.mobile ? null : (details) => widget.menu(details.globalPosition);
              },
            ),
            if (enableDoubleTap)
              DoubleTapGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<DoubleTapGestureRecognizer>(
                () => DoubleTapGestureRecognizer(debugOwner: this),
                (instance) {
                  instance.gestureSettings = deviceSettings;
                  instance.onDoubleTapDown = allowTouch && !continuing
                      ? (details) => _region = region(details.localPosition)
                      : null;
                  instance.onDoubleTap = () {
                    if (!widget.mobile) {
                      final touchTap = _lastPointerKind != null &&
                          _isTouchKind(_lastPointerKind!) &&
                          allowTouch;
                      widget.doubleTap(touchTap ? _region : 1);
                    } else {
                      widget.doubleTap(_region);
                    }
                  };
                },
              ),
            if (allowTouch) ...{
              LongPressGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  duration: const Duration(milliseconds: 360),
                  supportedDevices: dragDevices,
                  debugOwner: this,
                ),
                (instance) {
                  instance.gestureSettings = deviceSettings;
                  instance.onLongPressStart = (_) => widget.hold(true);
                  instance.onLongPressEnd = (_) => widget.hold(false);
                  instance.onLongPressCancel = () => widget.hold(false);
                },
              ),
              HorizontalDragGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
                () => HorizontalDragGestureRecognizer(
                  supportedDevices: dragDevices,
                  debugOwner: this,
                ),
                (instance) {
                  instance.gestureSettings = deviceSettings;
                  instance.onStart = (details) {
                    _milliseconds = 0;
                    _cancel = false;
                    _dragPointer = _candidatePointer;
                    _dragPointerKind = _candidateKind;
                    _dragBoxSize = size;
                    final view = View.maybeOf(context);
                    _dragViewSize =
                        view == null ? null : view.physicalSize / view.devicePixelRatio;
                    _resizeCancelScheduled = false;
                    setState(() => _last = details.localPosition);
                  };
                  instance.onUpdate = (details) => _move(details.localPosition, size);
                  instance.onEnd = (_) => _finish(_cancel);
                  instance.onCancel = () => _finish(true);
                },
              ),
              VerticalDragGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<VerticalDragGestureRecognizer>(
                () => VerticalDragGestureRecognizer(
                  supportedDevices: dragDevices,
                  debugOwner: this,
                ),
                (instance) {
                  instance.gestureSettings = deviceSettings;
                  instance.onStart = (details) => _beginVertical(details, size);
                  instance.onUpdate = (details) => _adjust(details, size);
                  instance.onEnd = (_) => unawaited(widget.levels?.finish());
                  instance.onCancel = () => widget.levels?.cancel();
                },
              ),
            },
          };
          // An accepted drag can receive onHorizontalDragEnd even when the
          // system cancelled the pointer (for example, the back gesture).
          return Stack(
            fit: StackFit.passthrough,
            children: [
              Listener(
                onPointerDown: (event) {
                  _lastPointerKind = event.kind;
                  if (!widget.mobile && _isTouchKind(event.kind)) {
                    noteDesktopTouchInput();
                  }
                  if (_canDragKind(event.kind) && _last == null) {
                    _candidatePointer = event.pointer;
                    _candidateKind = event.kind;
                  }
                },
                onPointerCancel: allowTouch
                    ? (event) {
                        if (_dragPointer == null || event.pointer == _dragPointer) {
                          _finish(true);
                        }
                      }
                    : null,
                child: RawGestureDetector(
                  key: ValueKey((allowTouch, allowMouse)),
                  behavior: HitTestBehavior.opaque,
                  gestures: gestures,
                  child: widget.child,
                ),
              ),
              // A sibling keeps the second finger out of the drag recognizer.
              if (_last case final position?)
                Positioned.fill(
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    child: _guide(size, position),
                  ),
                ),
            ],
          );
        },
      );

  Widget _guide(Size size, Offset position) {
    if (!_cancel) {
      if (!widget.settings.scrubHints) return const SizedBox.shrink();
      return const CustomPaint(
        key: ValueKey('elrc-scrub-divider'),
        painter: _ScrubDivider(),
      );
    }
    final left = position.dx < size.width / 2;
    final edge = left ? Alignment.centerLeft : Alignment.centerRight;
    final color = context.tpColors.dangerRed;
    return Align(
      alignment: edge,
      child: SizedBox(
        width: _edge(size) * 2,
        height: size.height,
        child: DecoratedBox(
          key: ValueKey(left ? 'elrc-cancel-left' : 'elrc-cancel-right'),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: edge,
              end: -edge,
              colors: [color.withValues(alpha: .68), color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScrubDivider extends CustomPainter {
  const _ScrubDivider();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..strokeWidth = 1
      ..color = Colors.white24;
    final y = size.height / 2;
    for (double x = 0; x < size.width; x += 10) {
      canvas.drawLine(Offset(x, y), Offset((x + 5).clamp(0, size.width), y), paint);
    }
  }

  @override
  bool shouldRepaint(_ScrubDivider oldDelegate) => false;
}
