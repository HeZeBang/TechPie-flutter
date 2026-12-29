import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/elrc_player_levels.dart';
import '../services/elrc_settings.dart';
import '../theme/theme.dart';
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
  Offset? _last;
  double _milliseconds = 0;
  int? _candidatePointer;
  int? _dragPointer;
  Size? _dragViewSize;
  Size? _dragBoxSize;
  bool _resizeCancelScheduled = false;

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
    final fine = 45000 * widget.settings.sensitivity / size.width;
    final fast = widget.duration.inMilliseconds / track.length;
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
    if (!widget.mobile || widget.locked || !widget.settings.gestures) {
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

  void _beginVertical(DragStartDetails details, Size size) {
    _start = details.localPosition;
    _left = _start.dx < size.width / 2;
    _initialVolume = widget.volume;
    final levels = widget.levels;
    if (levels == null || (!_left && !levels.systemVolume)) return;
    levels.begin(_left ? ElrcLevel.brightness : ElrcLevel.volume, (level, value) {
      if (!mounted) return;
      if (value == null) {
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
    if (!_left && widget.levels?.systemVolume != true) {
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
          final touch = widget.mobile && !widget.locked && widget.settings.gestures;
          final continuing = touch && widget.skipping;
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
                  onTapDown:
                      continuing ? (details) => _region = region(details.localPosition) : null,
                  onTap: () {
                    if (continuing && _region != 1) {
                      widget.doubleTap(_region);
                    } else {
                      widget.tap();
                    }
                  },
                  onSecondaryTapUp:
                      widget.mobile ? null : (details) => widget.menu(details.globalPosition),
                  onDoubleTapDown: touch && !continuing
                      ? (details) => _region = region(details.localPosition)
                      : null,
                  onDoubleTap: (!continuing && touch) || !widget.mobile
                      ? () => widget.doubleTap(_region)
                      : null,
                  onLongPressStart: touch ? (_) => widget.hold(true) : null,
                  onLongPressEnd: touch ? (_) => widget.hold(false) : null,
                  onLongPressCancel: touch ? () => widget.hold(false) : null,
                  onHorizontalDragStart: touch
                      ? (details) {
                          _milliseconds = 0;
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
                  onVerticalDragEnd: touch ? (_) => unawaited(widget.levels?.finish()) : null,
                  onVerticalDragCancel: touch ? () => widget.levels?.cancel() : null,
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
