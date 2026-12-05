import 'dart:async';

import 'package:flutter/services.dart';

import '../utils/platform.dart';
import '../utils/reactive_projections.dart';

/// Tracks the visibility and key-window status reported by the macOS host.
final class WindowService {
  WindowService._();

  static final WindowService instance = WindowService._();
  static const _channel = MethodChannel('techpie/window_chrome');

  bool _attached = false;

  void ensureInitialized() {
    if (_attached || !isMacOs()) return;
    _attached = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'windowStateChanged') _update(call.arguments);
    });
    unawaited(_readInitialState());
  }

  Future<void> _readInitialState() async {
    try {
      _update(await _channel.invokeMethod<Object?>('windowState'));
    } on MissingPluginException {
      // Flutter widget tests do not have a native window.
    } on PlatformException {
      // Later visibility notifications still update the tracker.
    }
  }

  void _update(Object? state) {
    if (state case {'isKey': final bool isKey, 'isVisible': final bool visible}) {
      WindowActivityTracker.instance.setNativeWindowActive(isKey && visible);
    }
  }
}
