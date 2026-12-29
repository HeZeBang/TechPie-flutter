import 'dart:async';

import 'package:flutter/services.dart';
import 'package:screen_brightness/screen_brightness.dart';

import '../utils/platform.dart';

enum ElrcLevel { brightness, volume }

/// One session per player, including transitions between inline and fullscreen.
/// The native output volume and the gain of a video decoder are independent.
class ElrcPlayerLevels {
  static const _channel = MethodChannel('techpie/player_fullscreen');
  final _screen = ScreenBrightness.instance;
  final bool _ios = isIos();
  final bool systemVolume = isIos() || isAndroid();

  bool _closed = false;
  bool _restoreAnimation = false;
  bool _changedBrightness = false;
  bool _priorOverride = false;
  double? _original;
  double? brightness;
  double? volume;
  int _generation = 0;
  Future<void>? _pending;
  Future<void>? _starting;
  double? _offset;
  double? _initial;
  ElrcLevel? _level;
  void Function(ElrcLevel level, double? value)? _onLevel;

  Future<double?> _read(ElrcLevel level) async {
    try {
      final value = level == ElrcLevel.brightness
          ? await _screen.application
          : await _channel.invokeMethod<double>('mediaVolume');
      if (value != null && value.isFinite) return value.clamp(0.0, 1.0);
    } catch (_) {
      // A disconnected or fixed-volume output must not change player gain.
    }
    return null;
  }

  /// Read-only on entry and foregrounding. Re-read the chosen side on touch
  /// to include changes from Control Center, hardware keys and output routes.
  Future<void> refresh() async {
    if (_closed || _level != null) return;
    final generation = _generation;
    final values = await Future.wait([
      _read(ElrcLevel.brightness),
      if (systemVolume) _read(ElrcLevel.volume),
    ]);
    if (!_closed && generation == _generation) {
      brightness = values.first;
      if (systemVolume) volume = values.last;
    }
  }

  void begin(ElrcLevel level, void Function(ElrcLevel, double?) onLevel) {
    if (_closed) return;
    cancel();
    _level = level;
    _onLevel = onLevel;
    _initial = null;
    _starting = _start(level, _generation);
  }

  Future<void> _start(ElrcLevel level, int generation) async {
    await _pending;
    if (generation != _generation) return;
    final value = await _read(level);
    if (generation != _generation) return;
    if (value == null) {
      _onLevel?.call(level, null);
      cancel();
      return;
    }
    _initial = value;
    _flush();
  }

  /// Preserve the full displacement even if the native read is still pending.
  /// While a write is in flight only the newest target needs to reach the OS.
  void update(double offset) {
    if (_level == null || !offset.isFinite) return;
    _offset = offset;
    _flush();
  }

  void _flush() {
    if (_pending != null || _offset == null || _initial == null || _level == null) return;
    _pending = _drain(_level!, _generation).whenComplete(() {
      _pending = null;
      _flush();
    });
  }

  Future<void> _drain(ElrcLevel level, int generation) async {
    try {
      while (_offset != null && generation == _generation) {
        final target = (_initial! + _offset!).clamp(0.0, 1.0);
        _offset = null;
        final double actual;
        if (level == ElrcLevel.brightness) {
          if (!_changedBrightness) {
            _original = _initial;
            _priorOverride = await _screen.hasApplicationScreenBrightnessChanged;
            if (_ios && await _screen.isAnimate) {
              await _screen.setAnimate(false);
              _restoreAnimation = true;
            }
            if (generation != _generation) return;
          }
          await _screen.setApplicationScreenBrightness(target);
          _changedBrightness = true;
          brightness = actual = target;
        } else {
          final value = await _channel.invokeMethod<double>('setMediaVolume', target);
          if (value == null || !value.isFinite) throw StateError('Media volume unavailable');
          volume = actual = value.clamp(0.0, 1.0);
        }
        if (generation == _generation && _offset == null) _onLevel?.call(level, actual);
      }
    } catch (_) {
      if (generation == _generation) {
        _onLevel?.call(level, null);
        cancel();
      }
    }
  }

  /// Do not interrupt a final pending write on a quick finger lift.
  Future<void> finish() async {
    final generation = _generation;
    await _starting;
    await _pending;
    if (_generation == generation) cancel();
  }

  void cancel() {
    _generation++;
    _level = null;
    _offset = null;
    _initial = null;
    _onLevel = null;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    cancel();
    await _pending;
    if (_ios) {
      try {
        await _channel.invokeMethod<void>('endMediaVolume');
      } catch (_) {
        // The OS can already have removed the hosting window.
      }
    }
    try {
      if (_changedBrightness) {
        if (_priorOverride && _original != null) {
          await _screen.setApplicationScreenBrightness(_original!);
        } else {
          await _screen.resetApplicationScreenBrightness();
        }
      }
    } catch (_) {
      // Some devices remove the window-level override on their own.
    } finally {
      if (_restoreAnimation) {
        try {
          await _screen.setAnimate(true);
        } catch (_) {
          // The platform channel may be gone during app shutdown.
        }
      }
    }
  }
}
