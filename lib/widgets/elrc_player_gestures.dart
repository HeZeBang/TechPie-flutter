import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:screen_brightness/screen_brightness.dart';

import '../services/elrc_settings.dart';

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
    required this.volume,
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
  final double volume;
  final VoidCallback tap;
  final ValueChanged<int> doubleTap;
  final ValueChanged<Offset> menu;
  final ValueChanged<bool> hold;
  final void Function(Duration delta, bool cancel) scrub;
  final void Function(bool cancel) finish;
  final ValueChanged<double> setVolume;
  final ValueChanged<String> info;
  final Widget child;

  @override
  State<ElrcVideoGestures> createState() => _ElrcVideoGesturesState();
}

class _ElrcVideoGesturesState extends State<ElrcVideoGestures> with WidgetsBindingObserver {
  Offset? _last;
  double _milliseconds = 0;
  bool _confirm = false;
  int? _candidatePointer;
  int? _dragPointer;
  Size? _dragViewSize;
  Size? _dragBoxSize;
  bool _resizeCancelScheduled = false;

  double _edge(Size size) => (size.width * .08).clamp(20.0, 48.0);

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
    final rate = 45000 * fraction + 135000 * (1 - fraction);
    final dx = position.dx.clamp(0.0, size.width) - last.dx.clamp(0.0, size.width);
    _milliseconds += dx / size.width * rate * widget.settings.sensitivity;
    final cancel = !(Offset.zero & size).contains(position) ||
        position.dx < edge ||
        position.dx >= size.width - edge;
    final repaint = cancel != _cancel || upper != (position.dy < mid);
    _cancel = cancel;
    _last = position;
    if (repaint) setState(() {});
    widget.scrub(Duration(milliseconds: _milliseconds.round()), cancel);
  }

  void _clearDragState() {
    _last = null;
    _dragPointer = null;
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
    if (!widget.mobile || widget.locked || !widget.settings.gestures) _clearDragState();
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
    if (state != AppLifecycleState.resumed) _finish(true);
  }

  Offset _start = Offset.zero;
  bool _cancel = false;
  bool _left = false;
  int _region = 1;
  int _generation = 0;
  double _initial = .5;
  double? _brightness;
  bool _changedBrightness = false;
  bool _brightnessUnavailable = false;
  Future<void>? _adjusting;
  double? _target;
  final _screen = ScreenBrightness.instance;

  void _beginVertical(DragStartDetails details, Size size) {
    _start = details.localPosition;
    _left = _start.dx < size.width / 2;
    _initial = _left ? _brightness ?? .5 : widget.volume;
    final generation = ++_generation;
    if (_left && _brightness == null && !_brightnessUnavailable) {
      unawaited(_readBrightness(generation));
    }
  }

  Future<void> _readBrightness(int generation) async {
    try {
      final value = await _screen.application;
      if (mounted && generation == _generation && _brightness == null) _initial = value;
    } catch (_) {
      _brightnessUnavailable = true;
    }
  }

  Future<void> _applyBrightness() async {
    try {
      while (mounted && _target != null) {
        final target = _target!;
        _target = null;
        await _screen.setApplicationScreenBrightness(target);
        _changedBrightness = true;
      }
    } catch (_) {
      _brightnessUnavailable = true;
      if (mounted) widget.info('当前设备不支持调节亮度');
    } finally {
      _adjusting = null;
    }
  }

  void _adjust(DragUpdateDetails details, Size size) {
    final target =
        (_initial - (details.localPosition.dy - _start.dy) / size.height).clamp(0.0, 1.0);
    if (_left) {
      if (_brightnessUnavailable) {
        widget.info('当前设备不支持调节亮度');
        return;
      }
      _brightness = _target = target.clamp(.02, 1.0);
      _adjusting ??= _applyBrightness();
      widget.info('亮度  ${(_brightness! * 100).round()}%');
    } else {
      widget.setVolume(target);
    }
  }

  Future<void> _restore() async {
    await _adjusting;
    if (_changedBrightness) {
      try {
        await _screen.resetApplicationScreenBrightness();
      } catch (_) {
        // The native brightness override is scoped to the application.
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _target = null;
    unawaited(_restore());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final touch = widget.mobile && !widget.locked && widget.settings.gestures;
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
          // An accepted drag can receive onHorizontalDragEnd even when the
          // system cancelled the pointer (for example, the back gesture).
          return Stack(
            fit: StackFit.passthrough,
            children: [
              Listener(
                onPointerDown: touch
                    ? (event) {
                        if (_last == null) _candidatePointer = event.pointer;
                      }
                    : null,
                onPointerCancel: touch
                    ? (event) {
                        if (_dragPointer == null || event.pointer == _dragPointer) {
                          _finish(true);
                        }
                      }
                    : null,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.tap,
                  onSecondaryTapUp:
                      widget.mobile ? null : (details) => widget.menu(details.globalPosition),
                  onDoubleTapDown: touch
                      ? (details) =>
                          _region = (details.localPosition.dx * 3 / size.width).floor().clamp(0, 2)
                      : null,
                  onDoubleTap: touch || !widget.mobile ? () => widget.doubleTap(_region) : null,
                  onLongPressStart: touch ? (_) => widget.hold(true) : null,
                  onLongPressEnd: touch ? (_) => widget.hold(false) : null,
                  onLongPressCancel: touch ? () => widget.hold(false) : null,
                  onHorizontalDragStart: touch
                      ? (details) {
                          _milliseconds = 0;
                          _confirm = false;
                          _cancel = false;
                          _dragPointer = _candidatePointer;
                          _dragBoxSize = size;
                          final view = View.maybeOf(context);
                          _dragViewSize =
                              view == null ? null : view.physicalSize / view.devicePixelRatio;
                          _resizeCancelScheduled = false;
                          setState(() => _last = details.localPosition);
                        }
                      : null,
                  onHorizontalDragUpdate:
                      touch ? (details) => _move(details.localPosition, size) : null,
                  onHorizontalDragEnd: touch ? (_) => _finish(_cancel) : null,
                  onHorizontalDragCancel: touch ? () => _finish(true) : null,
                  onVerticalDragStart: touch ? (details) => _beginVertical(details, size) : null,
                  onVerticalDragUpdate: touch ? (details) => _adjust(details, size) : null,
                  child: widget.child,
                ),
              ),
              // A sibling keeps the second finger out of the drag recognizer.
              if (_last case final position?)
                Positioned.fill(
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    child: widget.settings.scrubHints
                        ? _guide(size, position.dy < size.height / 2)
                        : null,
                  ),
                ),
            ],
          );
        },
      );

  Widget _guide(Size size, bool slow) {
    final edge = _edge(size);
    Widget label(String text, bool active) => FittedBox(
          fit: BoxFit.scaleDown,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: active ? Colors.white : Colors.black54,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: active ? Colors.black : Colors.white,
                  fontSize: 13,
                  height: 1.2,
                ),
              ),
            ),
          ),
        );
    Widget side() => SizedBox(
          width: edge,
          child: ColoredBox(
            color: _cancel ? Colors.white54 : Colors.white24,
            child: Center(child: label('取\n消', _cancel)),
          ),
        );
    return Row(
      children: [
        side(),
        Expanded(
          child: Column(
            children: [
              Expanded(
                child: ColoredBox(
                  color: slow && !_cancel ? Colors.white24 : Colors.white10,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: SafeArea(
                      bottom: false,
                      child: SizedBox(
                        height: 48,
                        child: Row(
                          children: [
                            const SizedBox(width: 4),
                            Flexible(child: label('慢速', slow && !_cancel)),
                            Expanded(
                              flex: 3,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  style: TextButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    backgroundColor: Colors.black87,
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                    minimumSize: const Size(48, 40),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  onPressed: () {
                                    if (_last == null) return;
                                    if (!_confirm) {
                                      setState(() => _confirm = true);
                                    } else {
                                      widget.settings.scrubHints = false;
                                      setState(() => _confirm = false);
                                    }
                                  },
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      _confirm ? '确认隐藏\n可在录播设置中重新开启' : '隐藏提示',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontSize: 13, height: 1.2),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: ColoredBox(
                  color: !slow && !_cancel ? Colors.white24 : Colors.white10,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: SafeArea(top: false, child: label('快速', !slow && !_cancel)),
                  ),
                ),
              ),
            ],
          ),
        ),
        side(),
      ],
    );
  }
}
