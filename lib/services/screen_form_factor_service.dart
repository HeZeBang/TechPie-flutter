import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/screen_form_factor.dart';
import '../utils/platform.dart';

/// Reports the display the activity is on and classifies it as a small surface.
///
/// The channel is Android-only; every other platform simply reports [none].
class ScreenFormFactorService extends ChangeNotifier {
  ScreenFormFactorService({
    Future<ScreenFormFactorInfo?> Function()? loader,
    bool? androidOverride,
  })  : _loader = loader ?? _loadFromChannel,
        _android = androidOverride ?? isAndroid();

  static const MethodChannel _channel = MethodChannel(
    'techpie/screen_form_factor',
  );

  final Future<ScreenFormFactorInfo?> Function() _loader;
  final bool _android;

  ScreenFormFactorInfo? _info;
  Future<void>? _inFlight;
  bool _refreshQueued = false;
  bool _disposed = false;
  bool _hasResolved = false;

  ScreenFormFactorInfo? get info => _info;

  /// True after the Android probe completes, including unsupported devices.
  bool get isReady => !_android || _hasResolved;

  /// Whether the native probe confirmed MIUI/HyperOS and a supported Xiaomi
  /// cover or rear display. Keep this false until the probe completes so the
  /// settings row never flashes on ordinary Android devices.
  bool get supported {
    final info = _info;
    final manufacturer = info?.manufacturer.toLowerCase();
    final isXiaomiFamily = manufacturer == 'xiaomi' || manufacturer == 'redmi';
    return _android &&
        info?.isMiuiOrHyperOs == true &&
        isXiaomiFamily &&
        (info?.isFlipDevice == true || info?.isRearDevice == true);
  }

  Future<void> initialize() => _inFlight ?? (isReady ? Future.value() : refresh());

  Future<void> refresh() {
    if (!_android || _disposed) return Future.value();
    final active = _inFlight;
    if (active != null) {
      _refreshQueued = true;
      return active;
    }
    return _inFlight = _refreshUntilCurrent();
  }

  Future<void> _refreshUntilCurrent() async {
    try {
      do {
        _refreshQueued = false;
        final next = await _loadWithRetry();
        if (_disposed) return;
        // Window metrics or lifecycle changed while the native probe was running.
        if (_refreshQueued) continue;
        final changed = !_hasResolved || (next != null && next != _info);
        _hasResolved = true;
        if (next != null) _info = next;
        if (changed) notifyListeners();
      } while (_refreshQueued && !_disposed);
    } finally {
      _inFlight = null;
    }
  }

  Future<ScreenFormFactorInfo?> _loadWithRetry() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await _loader().timeout(const Duration(seconds: 2));
      } on MissingPluginException {
        if (attempt == 1) return null;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      } on TimeoutException {
        return null;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static Future<ScreenFormFactorInfo?> _loadFromChannel() async {
    final map = await _channel.invokeMapMethod<Object?, Object?>('info');
    if (map == null) return null;
    return ScreenFormFactorInfo.fromMap(map);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Pure classification, kept free of platform checks so it can be unit-tested.
///
/// - The rear screen must be a secondary display on a rear-screen device, and
///   its window must match the small panel's approximate dimensions.
/// - The MIX Flip cover shares display 0 with the inner screen, so the window
///   size is the signal: the 4.01" panel is 1392x1208 px, a wide near-square
///   window of about 506x439 dp. The inner screen is about 1059x445 dp in
///   landscape, so its width is the separator: the cover is wider than tall
///   but no wider than [600] dp, while the unfolded inner screen is much wider.
GlanceSurface classifyGlanceSurface({
  required Size logicalSize,
  required ScreenFormFactorInfo? info,
  required bool enabled,
}) {
  if (!enabled || info == null || !info.isMiuiOrHyperOs) {
    return GlanceSurface.none;
  }
  if (info.isInMultiWindowMode) return GlanceSurface.none;
  final manufacturer = info.manufacturer.toLowerCase();
  if (manufacturer != 'xiaomi' && manufacturer != 'redmi') {
    return GlanceSurface.none;
  }
  final width = logicalSize.width;
  final height = logicalSize.height;
  if (width <= 0 || height <= 0) return GlanceSurface.none;

  final secondary = info.displayId != 0;
  final shortSide = width < height ? width : height;
  final longSide = width > height ? width : height;
  if (info.isRearDevice &&
      secondary &&
      shortSide >= 180 &&
      shortSide <= 240 &&
      longSide >= 300 &&
      longSide <= 380) {
    return GlanceSurface.rear;
  }
  if (info.isFlipDevice &&
      !secondary &&
      width >= 400 &&
      width <= 600 &&
      height <= 600 &&
      width > height) {
    return GlanceSurface.cover;
  }
  return GlanceSurface.none;
}
