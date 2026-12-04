import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../utils/reactive_projections.dart';

class LogEntry {
  static int _nextId = 0;

  final int id;
  final DateTime timestamp;
  final String method;
  final String url;
  final int? statusCode;
  final String? requestBody;
  final String? responseBody;
  final String? error;
  final String? tag;

  /// How long the request took on the wire, and how much of the wait happened
  /// before it was sent (session preparation, identity checks). The second is
  /// what separates our own overhead from the server's.
  final int? durationMicros;
  final int? prepMicros;

  LogEntry({
    required this.timestamp,
    required this.method,
    required this.url,
    this.statusCode,
    this.requestBody,
    this.responseBody,
    this.error,
    this.tag,
    this.durationMicros,
    this.prepMicros,
  }) : id = _nextId++;
}

class DebugLogger extends ChangeNotifier with CoalescedChangeNotifier {
  static const int _maxEntries = 500;
  static const int _maxSummaryLength = 512;

  static final RegExp _sensitiveKeyPattern = RegExp(
    r'(password|passwd|pwd|secret|token|cookie|castgc|jsessionid|authorization|bearer|passkey|private_?key|openid|idserial|cardpassword)',
    caseSensitive: false,
  );
  static final RegExp _inlineSecretPattern = RegExp(
    r'(?:Bearer\s+[A-Za-z0-9._~+/=-]+|(?:CASTGC|JSESSIONID|MOD_AUTH_CAS|session_id|token|password|openId)\s*[=:]\s*[^\s;,}"&\x27]+)',
    caseSensitive: false,
  );

  final List<LogEntry> _entries = [];
  List<LogEntry>? _entrySnapshot;
  bool _enabled = false;

  List<LogEntry> get entries => _entrySnapshot ??= List.unmodifiable(_entries);
  int get entryCount => _entries.length;
  bool get enabled => _enabled;

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    notifyListeners();
  }

  /// Summaries contain locally selected diagnostic fields. Callers keep payloads,
  /// exception messages and headers on the transport side of this boundary;
  /// defense-in-depth redaction below strips any accidental secret key/token
  /// so opt-in diagnostics remain safe in release builds as well.
  void log({
    required String method,
    Uri? uri,
    String? operation,
    int? statusCode,
    Map<String, Object?>? requestSummary,
    Map<String, Object?>? responseSummary,
    String? error,
    String? tag,
    int? durationMicros,
    int? prepMicros,
  }) {
    assert((uri == null) != (operation == null));
    if (!_enabled) return;
    if (_entries.length >= _maxEntries) {
      _entries.removeAt(0);
    }
    final entry = LogEntry(
      timestamp: DateTime.now(),
      method: _redactText(method, maxLength: 32),
      url: operation != null
          ? _redactText(operation, maxLength: 120)
          : _origin(uri!),
      statusCode: statusCode,
      requestBody:
          requestSummary == null ? null : _encodeSanitizedMap(requestSummary),
      responseBody:
          responseSummary == null ? null : _encodeSanitizedMap(responseSummary),
      error: error == null ? null : _redactText(error, maxLength: 200),
      tag: tag == null ? null : _redactText(tag, maxLength: 48),
      durationMicros: durationMicros,
      prepMicros: prepMicros,
    );
    _entries.add(entry);
    _entrySnapshot = null;
    notifyListenersCoalesced();
    if (kDebugMode) {
      final took = entry.durationMicros == null
          ? ''
          : ' ${(entry.durationMicros! / 1000).round()}ms'
              '${entry.prepMicros == null ? '' : ' (prep ${(entry.prepMicros! / 1000).round()}ms)'}';
      debugPrint(
        '[HTTP] ${entry.method} ${entry.url} '
        '${entry.statusCode ?? '—'}$took ${entry.tag ?? ''}',
      );
    }
  }

  static String _origin(Uri uri) =>
      uri.host.isNotEmpty && (uri.isScheme('https') || uri.isScheme('http'))
          ? uri.origin
          : '—';

  static String _encodeSanitizedMap(Map<String, Object?> input) {
    final sanitized = _sanitizeValue(input);
    final encoded = jsonEncode(sanitized);
    if (encoded.length <= _maxSummaryLength) return encoded;
    return '${encoded.substring(0, _maxSummaryLength)}…';
  }

  static Object? _sanitizeValue(Object? value, {int depth = 0}) {
    if (depth > 4) return '…';
    if (value == null || value is num || value is bool) return value;
    if (value is String) return _redactText(value, maxLength: 160);
    if (value is List) {
      return [
        for (final item in value.take(20))
          _sanitizeValue(item, depth: depth + 1),
      ];
    }
    if (value is Map) {
      final out = <String, Object?>{};
      for (final entry in value.entries.take(24)) {
        final key = entry.key.toString();
        if (_sensitiveKeyPattern.hasMatch(key)) {
          out[key] = '[REDACTED]';
        } else {
          out[key] = _sanitizeValue(entry.value, depth: depth + 1);
        }
      }
      return out;
    }
    return _redactText(value.runtimeType.toString(), maxLength: 64);
  }

  static String _redactText(String input, {int maxLength = 200}) {
    final cleaned = input.replaceAll(_inlineSecretPattern, '[REDACTED]');
    if (cleaned.length <= maxLength) return cleaned;
    return '${cleaned.substring(0, maxLength)}…';
  }

  /// Formats all in-memory diagnostic entries as a plain-text `.log` document
  /// suitable for clipboard copy or file export.
  String formatForExport({String appVersion = '', String platform = ''}) {
    final buffer = StringBuffer()
      ..writeln('# TechPie Diagnostics Log (Sanitized)')
      ..writeln('# Generated: ${DateTime.now().toUtc().toIso8601String()}')
      ..writeln(
        '# Version: ${appVersion.isEmpty ? 'unknown' : appVersion}'
        ' | Platform: ${platform.isEmpty ? defaultTargetPlatform.name : platform}'
        ' | Entries: ${_entries.length}',
      )
      ..writeln();
    for (final entry in _entries) {
      buffer.writeln(_formatSingleLine(entry, includeSummaries: true));
    }
    return buffer.toString();
  }

  /// Compact tail of recent entries bounded by [maxEntries] and [maxChars] for
  /// optional inclusion in user-initiated feedback reports.
  String formatTailForFeedback({int maxEntries = 20, int maxChars = 600}) {
    if (_entries.isEmpty || maxChars <= 0) return '';
    final recent = _entries.length <= maxEntries
        ? _entries
        : _entries.sublist(_entries.length - maxEntries);
    final lines = <String>[];
    var used = 0;
    for (final entry in recent.reversed) {
      final line = _formatSingleLine(entry, includeSummaries: false);
      final nextUsed = used + line.length + (lines.isEmpty ? 0 : 1);
      if (nextUsed > maxChars) break;
      lines.add(line);
      used = nextUsed;
    }
    return lines.reversed.join('\n');
  }

  static String _formatSingleLine(
    LogEntry entry, {
    required bool includeSummaries,
  }) {
    final ts = entry.timestamp.toIso8601String();
    final status = entry.statusCode?.toString() ?? '—';
    final dur = entry.durationMicros == null
        ? ''
        : ' ${(entry.durationMicros! / 1000).round()}ms'
            '${entry.prepMicros == null ? '' : '(prep:${(entry.prepMicros! / 1000).round()}ms)'}';
    final tag = entry.tag == null || entry.tag!.isEmpty ? '' : ' [${entry.tag}]';
    final err =
        entry.error == null || entry.error!.isEmpty ? '' : ' err=${entry.error}';
    final req = includeSummaries && entry.requestBody != null
        ? ' req=${entry.requestBody}'
        : '';
    final res = includeSummaries && entry.responseBody != null
        ? ' res=${entry.responseBody}'
        : '';
    return '$ts ${entry.method} ${entry.url} $status$dur$tag$err$req$res';
  }

  void clear() {
    _entries.clear();
    _entrySnapshot = null;
    notifyListeners();
  }
}
