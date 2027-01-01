import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// These preferences never enter TechPie's synced settings.
class ElrcSettings extends ChangeNotifier {
  ElrcSettings({SharedPreferences? storage, String account = ''})
      : _storage = storage,
        _key = 'elrc.v1.$account.player' {
    try {
      final raw = storage?.getString(_key);
      if (raw != null) _data.addAll(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      // Keep the defaults when an old preference file is unreadable.
    }
  }
  final SharedPreferences? _storage;
  final String _key;
  final _data = <String, Object?>{};
  Future<void> Function()? clearCache;

  void _set(String name, Object value) {
    if (_data[name] == value) return;
    _data[name] = value;
    _save();
  }

  void _save() {
    final storage = _storage;
    if (storage != null) {
      unawaited(storage.setString(_key, jsonEncode(_data)).catchError((_) => false));
    }
    notifyListeners();
  }

  void reset() {
    _data.clear();
    _save();
  }

  // One tick is 0.05×. Normalize legacy rates as well as new selections.
  static double normalizeSpeed(double value) =>
      value.isFinite ? (value.clamp(.5, 3) * 20).round() / 20 : 1;
  double get speed =>
      _data['speed'] is num ? normalizeSpeed((_data['speed'] as num).toDouble()) : 1;
  set speed(double value) => _set('speed', normalizeSpeed(value));
  double get holdSpeed =>
      _data['holdSpeed'] is num ? (_data['holdSpeed'] as num).clamp(1, 5).toDouble() : 3;
  set holdSpeed(double value) => _set('holdSpeed', value);
  static const defaultDirectoryWidth = 270.0;
  double get directoryWidth => _data['directoryWidth'] is num
      ? (_data['directoryWidth'] as num).toDouble()
      : defaultDirectoryWidth;
  set directoryWidth(double value) => _set('directoryWidth', value);
  static const defaultPlayerHeightRatio = 0.62;
  double? get playerHeightRatio => _data['playerHeightRatio'] is num
      ? (_data['playerHeightRatio'] as num).clamp(0.25, 0.80).toDouble()
      : null;
  set playerHeightRatio(double? value) {
    if (value == null) {
      if (!_data.containsKey('playerHeightRatio')) return;
      _data.remove('playerHeightRatio');
      _save();
      return;
    }
    _set('playerHeightRatio', value.clamp(0.25, 0.80).toDouble());
  }
  double get mainRatio =>
      _data['mainRatio'] is num ? (_data['mainRatio'] as num).clamp(0.2, 0.85).toDouble() : 2 / 3;
  set mainRatio(double value) => _set('mainRatio', value);
  double get topRatio =>
      _data['topRatio'] is num ? (_data['topRatio'] as num).clamp(0.15, 0.85).toDouble() : 0.5;
  set topRatio(double value) => _set('topRatio', value);
  double get subtitleSize =>
      _data['subtitleSize'] is num ? (_data['subtitleSize'] as num).clamp(10, 44).toDouble() : 16;
  set subtitleSize(double value) => _set('subtitleSize', value);
  double get subtitleOffset => _data['subtitleOffset'] is num
      ? (_data['subtitleOffset'] as num).clamp(-120, 120).toDouble()
      : 0;
  set subtitleOffset(double value) => _set('subtitleOffset', value);
  double get sensitivity =>
      _data['sensitivity'] is num ? (_data['sensitivity'] as num).clamp(0.25, 3).toDouble() : 1;
  set sensitivity(double value) => _set('sensitivity', value);
  int get step => _data['step'] is num ? (_data['step'] as num).clamp(1, 120).toInt() : 10;
  set step(int value) => _set('step', value);
  String get camera => _data['camera'] is String ? (_data['camera'] as String) : '';
  set camera(String value) => _set('camera', value);
  String get audio => _data['audio'] is String ? (_data['audio'] as String) : '';
  set audio(String value) => _set('audio', value);
  String get layout => _data['layout'] is String ? (_data['layout'] as String) : 'auto';
  set layout(String value) => _set('layout', value);
  String get captions => _data['captions'] is String ? (_data['captions'] as String) : 'both';
  set captions(String value) => _set('captions', value);
  String get source => _data['source'] is String ? (_data['source'] as String) : '';
  set source(String value) => _set('source', value);
  bool get fitCover => _data['fitCover'] is bool ? (_data['fitCover'] as bool) : false;
  set fitCover(bool value) => _set('fitCover', value);
  bool get gestures => _data['gestures'] is bool ? (_data['gestures'] as bool) : true;
  set gestures(bool value) => _set('gestures', value);
  bool get forceTouchGestures =>
      _data['forceTouchGestures'] is bool ? (_data['forceTouchGestures'] as bool) : false;
  set forceTouchGestures(bool value) => _set('forceTouchGestures', value);
  bool get scrubHints => _data['scrubDividers'] == true;
  set scrubHints(bool value) => _set('scrubDividers', value);
  bool get haptics => _data['haptics'] != false;
  set haptics(bool value) => _set('haptics', value);
  bool get followRotation => _data['followRotation'] != false;
  set followRotation(bool value) => _set('followRotation', value);
  bool get follow => _data['follow'] is bool ? (_data['follow'] as bool) : true;
  set follow(bool value) => _set('follow', value);
  bool get showMarks => _data['showMarks'] is bool ? (_data['showMarks'] as bool) : true;
  set showMarks(bool value) => _set('showMarks', value);
  bool get phoneHelpSeen =>
      _data['phoneHelpSeen'] is bool ? (_data['phoneHelpSeen'] as bool) : false;
  set phoneHelpSeen(bool value) => _set('phoneHelpSeen', value);
  bool get desktopHelpSeen =>
      _data['desktopHelpSeen'] is bool ? (_data['desktopHelpSeen'] as bool) : false;
  set desktopHelpSeen(bool value) => _set('desktopHelpSeen', value);
  bool get summaryExpanded =>
      _data['summaryExpanded'] is bool ? (_data['summaryExpanded'] as bool) : false;
  set summaryExpanded(bool value) => _set('summaryExpanded', value);
  bool get reminders => _data['reminders'] is bool ? (_data['reminders'] as bool) : true;
  set reminders(bool value) => _set('reminders', value);
  bool get fullscreenLandscape => _data['fullscreenLandscape'] != false;
  set fullscreenLandscape(bool value) => _set('fullscreenLandscape', value);
  bool get exitFullscreenPortrait => _data['exitFullscreenPortrait'] != false;
  set exitFullscreenPortrait(bool value) => _set('exitFullscreenPortrait', value);
}
