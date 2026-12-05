import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Projects a minimal slice `R` from a [Listenable] `T` and rebuilds [builder]
/// ONLY when the projected slice changes (`map |> distinctUntilChanged` from
/// Telegram-macOS's `StateWithSignals.md`).
class SelectListenableBuilder<T extends Listenable, R> extends StatefulWidget {
  const SelectListenableBuilder({
    super.key,
    required this.listenable,
    required this.selector,
    required this.builder,
    this.equals,
    this.child,
  });

  final T listenable;
  final R Function(T listenable) selector;
  final Widget Function(BuildContext context, R value, Widget? child) builder;
  final bool Function(R previous, R next)? equals;
  final Widget? child;

  @override
  State<SelectListenableBuilder<T, R>> createState() => _SelectListenableBuilderState<T, R>();
}

class _SelectListenableBuilderState<T extends Listenable, R>
    extends State<SelectListenableBuilder<T, R>> {
  late R _selectedValue;

  @override
  void initState() {
    super.initState();
    _selectedValue = widget.selector(widget.listenable);
    widget.listenable.addListener(_onSourceChanged);
  }

  @override
  void didUpdateWidget(covariant SelectListenableBuilder<T, R> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listenable != widget.listenable) {
      oldWidget.listenable.removeListener(_onSourceChanged);
      widget.listenable.addListener(_onSourceChanged);
      _selectedValue = widget.selector(widget.listenable);
    } else {
      final next = widget.selector(widget.listenable);
      if (!_areEqual(_selectedValue, next)) {
        _selectedValue = next;
      }
    }
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_onSourceChanged);
    super.dispose();
  }

  bool _areEqual(R a, R b) {
    final custom = widget.equals;
    if (custom != null) return custom(a, b);
    return a == b;
  }

  void _onSourceChanged() {
    if (!mounted) return;
    final next = widget.selector(widget.listenable);
    if (_areEqual(_selectedValue, next)) return;
    setState(() {
      _selectedValue = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context, _selectedValue, widget.child);
  }
}

/// Coalesces multiple rapid state notifications within the same event-loop turn
/// into a single listener dispatch (`delay(0, queue: .mainQueue())` in
/// Telegram-macOS's `StateWithSignals.md`).
mixin CoalescedChangeNotifier on ChangeNotifier {
  bool _coalesceScheduled = false;
  bool _isDisposed = false;

  void notifyListenersCoalesced() {
    if (_isDisposed || _coalesceScheduled) return;
    _coalesceScheduled = true;
    scheduleMicrotask(() {
      _coalesceScheduled = false;
      if (!_isDisposed) {
        notifyListeners();
      }
    });
  }

  @override
  void dispose() {
    _isDisposed = true;
    _coalesceScheduled = false;
    super.dispose();
  }
}

/// Tracks whether the application window is actively visible/focused so
/// background timers, polling, and looping animations can pause at rest
/// (modeled on `LoomView.pausesWhenInactive` in Telegram-macOS).
final class WindowActivityTracker with WidgetsBindingObserver {
  WindowActivityTracker._();

  static final WindowActivityTracker instance = WindowActivityTracker._();

  final ValueNotifier<bool> _active = ValueNotifier<bool>(true);
  bool _lifecycleActive = true;
  bool _nativeWindowActive = true;
  bool _attached = false;

  ValueListenable<bool> get isActive => _active;
  bool get value => _active.value;

  void ensureAttached() {
    if (_attached) return;
    _attached = true;
    WidgetsBinding.instance.addObserver(this);
    final initial = WidgetsBinding.instance.lifecycleState;
    if (initial != null) {
      _lifecycleActive = initial == AppLifecycleState.resumed;
      _sync();
    }
  }

  void setNativeWindowActive(bool active) {
    if (_nativeWindowActive == active) return;
    _nativeWindowActive = active;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // On desktop, losing focus emits `inactive` while hiding/minimizing emits
    // `hidden`/`paused`. Treat only `resumed` as active so background windows
    // burn zero periodic timer wakeups.
    _lifecycleActive = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    final next = _lifecycleActive && _nativeWindowActive;
    if (_active.value != next) {
      _active.value = next;
    }
  }
}
