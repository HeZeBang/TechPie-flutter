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
  bool _interrupted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeMetrics() => _interrupted = true;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _interrupted = true;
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
          // An accepted drag can receive onHorizontalDragEnd even when the
          // system cancelled the pointer (for example, the back gesture).
          return Listener(
            onPointerCancel: touch
                ? (_) {
                    _cancel = true;
                    widget.finish(true);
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
                      _start = details.localPosition;
                      _interrupted = _cancel = false;
                    }
                  : null,
              onHorizontalDragUpdate: touch
                  ? (details) {
                      if (_interrupted) return;
                      final shift = details.localPosition - _start;
                      _cancel = !(Offset.zero & size).contains(details.localPosition) ||
                          shift.dy.abs() > (size.height * .35).clamp(48.0, 100.0);
                      final ms = 90000 *
                          widget.settings.sensitivity *
                          (shift.dx / size.width).clamp(-1, 1);
                      widget.scrub(Duration(milliseconds: ms.round()), _cancel);
                    }
                  : null,
              onHorizontalDragEnd: touch ? (_) => widget.finish(_cancel || _interrupted) : null,
              onHorizontalDragCancel: touch ? () => widget.finish(true) : null,
              onVerticalDragStart: touch ? (details) => _beginVertical(details, size) : null,
              onVerticalDragUpdate: touch ? (details) => _adjust(details, size) : null,
              child: widget.child,
            ),
          );
        },
      );
}
