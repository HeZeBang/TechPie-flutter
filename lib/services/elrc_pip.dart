import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef ElrcPipPlayback = ({Duration position, bool playing, double speed, double volume});

/// One instance for the lifetime of the visible recording player.
///
/// Desktop and Android resize the existing window. iOS accepts only a local
/// relay URL and hands playback back before it releases the AVPlayer.
final class ElrcPip extends ChangeNotifier {
  static const _channel = MethodChannel('techpie/player_pip');
  static ElrcPip? _owner;
  bool _supported = false;
  bool _active = false;
  bool _entering = false;
  bool _exiting = false;
  bool _disposed = false;
  bool? _playing;
  int _revision = 0;
  static int _nextHandoff = 0;
  int? _handoff;
  Future<ElrcPipPlayback?> Function()? _prepare;

  bool get supported => _supported;
  bool get active => _active;
  bool get usesNativePlayer => defaultTargetPlatform == TargetPlatform.iOS;

  void Function(Duration position, bool playing)? onNativeUpdate;
  VoidCallback? onTogglePlayback;
  VoidCallback? onDismiss;

  Future<void> initialize() async {
    if (_disposed || identical(_owner, this)) return;
    _owner = this;
    _channel.setMethodCallHandler(_handleCall);
    if (await _invoke('supported') && identical(_owner, this)) {
      _supported = true;
      notifyListeners();
    }
  }

  Future<Object?> _handleCall(MethodCall call) async {
    if (_disposed || !identical(_owner, this)) return null;
    switch (call.method) {
      case 'prepare':
        // AVKit may finish loading after a camera change, cancellation, or
        // a new player opening on this channel. Only yield the current session.
        final prepare = _prepare;
        if (prepare == null || call.arguments != _handoff || _exiting || _active) return null;
        _prepare = null;
        final state = await prepare();
        if (state == null ||
            call.arguments != _handoff ||
            _exiting ||
            _disposed ||
            !identical(_owner, this)) {
          return null;
        }
        return {
          'position': state.position.isNegative ? 0 : state.position.inMilliseconds,
          'playing': state.playing,
          'speed': state.speed.clamp(0.25, 5.0),
          'volume': state.volume.clamp(0.0, 1.0),
        };
      case 'changed':
        if (call.arguments case final bool enabled) {
          if (enabled && (!_entering || _exiting)) return null;
          _revision++;
          _setActive(enabled);
        }
      case 'progress':
        if (call.arguments case {'position': final int ms, 'playing': final bool playing}) {
          if (_active && usesNativePlayer && ms >= 0) {
            onNativeUpdate?.call(Duration(milliseconds: ms), playing);
          }
        }
      case 'toggle':
        if (_active) onTogglePlayback?.call();
      case 'dismissed':
        if (_active) onDismiss?.call();
    }
    return null;
  }

  /// Expansion can race a viewport resize, backgrounding and the enter reply.
  /// A newer native notification always wins over an in-flight snapshot.
  Future<void> reconcileAndroid() async {
    if (_disposed ||
        !_active ||
        _entering ||
        _exiting ||
        defaultTargetPlatform != TargetPlatform.android ||
        !identical(_owner, this)) {
      return;
    }
    final revision = ++_revision;
    try {
      final active = await _channel.invokeMethod<bool>('active');
      if (_disposed ||
          revision != _revision ||
          !identical(_owner, this) ||
          _entering ||
          _exiting ||
          active == null) {
        return;
      }
      _setActive(active);
    } on MissingPluginException {
      // Hosts predating the snapshot still send mode-change events.
    } on PlatformException {
      // An unavailable snapshot must not end a live system PiP session.
    }
  }

  void _setActive(bool value) {
    if (_active == value || _disposed) return;
    _active = value;
    notifyListeners();
  }

  Future<bool> _invoke(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static bool _relayUrl(Uri uri) =>
      uri.scheme == 'http' &&
      uri.host == '127.0.0.1' &&
      uri.hasPort &&
      uri.port > 0 &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.pathSegments.length == 2 &&
      uri.pathSegments.first.isNotEmpty &&
      int.tryParse(uri.pathSegments.last) != null;

  Future<bool> enter({
    required Uri source,
    Uri? audioSource,
    Rect? sourceRect,
    required Duration position,
    required bool playing,
    required double speed,
    required double volume,
    required double aspectRatio,
    Future<ElrcPipPlayback?> Function()? prepareNative,
  }) async {
    if (!_supported || _disposed || _entering || _exiting || !identical(_owner, this)) {
      return false;
    }
    if (_active) return true;
    if (usesNativePlayer &&
        (!_relayUrl(source) ||
            (audioSource != null &&
                (!_relayUrl(audioSource) ||
                    source.port != audioSource.port ||
                    source.pathSegments.first != audioSource.pathSegments.first)))) {
      return false;
    }
    _entering = true;
    if (usesNativePlayer && prepareNative != null) {
      _handoff = ++_nextHandoff;
      _prepare = prepareNative;
    }
    _playing = playing;
    final revision = _revision;
    try {
      final success = await _invoke('enter', <String, Object>{
        'aspectRatio': aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 16 / 9,
        'playing': playing,
        if (usesNativePlayer) ...{
          if (_handoff != null) 'handoff': _handoff!,
          'source': source.toString(),
          if (audioSource != null && audioSource != source) 'audioSource': audioSource.toString(),
          'position': position.isNegative ? 0 : position.inMilliseconds,
          'speed': speed.isFinite ? speed.clamp(0.25, 5.0) : 1.0,
          'volume': volume.isFinite ? volume.clamp(0.0, 1.0) : 1.0,
          if (sourceRect != null && sourceRect.isFinite && !sourceRect.isEmpty)
            'rect': [sourceRect.left, sourceRect.top, sourceRect.width, sourceRect.height],
        },
      });
      if (_disposed || !identical(_owner, this)) return false;
      // Native close/restore notifications can arrive ahead of the reply.
      if (_revision == revision) _setActive(success);
      return _active;
    } finally {
      _entering = false;
      _handoff = null;
      _prepare = null;
    }
  }

  /// Keep the Android system action in sync without a channel call per frame.
  void updatePlaying(bool playing) {
    if (_disposed ||
        !_active ||
        _playing == playing ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    _playing = playing;
    unawaited(_invoke('playing', playing));
  }

  Future<bool> seekNative(Duration position) async {
    if (!usesNativePlayer || !_active || _exiting || _disposed || !identical(_owner, this)) {
      return false;
    }
    return _invoke('seek', position.inMilliseconds);
  }

  Future<void> exit() async {
    if (_disposed || !_supported || _exiting || (!_active && !_entering)) return;
    _exiting = true;
    _handoff = null;
    _prepare = null;
    _revision++;
    try {
      if (await _invoke('exit')) _setActive(false);
    } finally {
      _exiting = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (identical(_owner, this)) {
      _owner = null;
      _channel.setMethodCallHandler(null);
      if (_active || _entering) unawaited(_invoke('dispose'));
    }
    super.dispose();
  }
}
