import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../tool/configure_elrc_apple.dart' show appleSettings;

void main() {
  const config = {
    'ELRC_SUMMARY': '/example/summary',
    'ELRC_KNOWLEDGE': '/example/points',
    'ELRC_VOICE': '/example/voice',
    'ELRC_PPT': '/example/slides',
    'ELRC_SPEECH_TYPE': 'speech',
  };

  test('Xcode keeps existing Flutter flags and imports only the five recording fields', () {
    final output = appleSettings(jsonEncode({...config, 'UNRELATED': 'ignored'}));
    final flags = const LineSplitter().convert(output).last.split(',');
    expect(flags.first, r'DART_DEFINES = $(inherited)');
    expect(
      flags.skip(1).map((item) => utf8.decode(base64Decode(item))),
      config.entries.map((e) => '${e.key}=${e.value}'),
    );
  });

  test('missing or invalid private values are rejected without echoing the input', () {
    for (final value in [null, '', 'https://example.org/path', '//host', '/a/../b', '/a?q=1']) {
      expect(
        () => appleSettings(jsonEncode({...config, 'ELRC_VOICE': value})),
        throwsFormatException,
      );
    }
    expect(() => appleSettings('{}'), throwsFormatException);
    expect(
      () => appleSettings(jsonEncode({...config, 'ELRC_SPEECH_TYPE': 'a,b'})),
      throwsFormatException,
    );
  });
}
