import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'campus_user_agent.dart';
import 'debug_logger.dart';
import 'elrc_client.dart';
import 'elrc_macos_http_client_stub.dart' if (dart.library.io) 'elrc_macos_http_client.dart';
import 'elrc_timing.dart';
import 'elrc_windows_http_client_stub.dart' if (dart.library.io) 'elrc_windows_http_client.dart';
import 'http_client.dart' show isValidAppProxy, normalizeAppProxy, resolveAppProxy;

/// Streams authorized ELRC media to the native player, keeping browser cookies
/// in this session and preserving byte ranges for seeking.
class ElrcMediaRelay {
  ElrcMediaRelay._(
    this._server,
    this._sources,
    this._referer,
    this._cookiesForUrl,
    this._path,
    this._client,
    this._firstRequestLogger,
  ) {
    _server.listen(_serve);
  }

  final HttpServer _server;
  final List<ElrcSource> _sources;
  final Uri _referer;
  final Future<String> Function(Uri) _cookiesForUrl;
  final String _path;
  final http.Client _client;
  DebugLogger? _firstRequestLogger;
  bool _closed = false;
  final _failures = <int, int>{};

  // The native player reports a generic media error even for HTTP failures.
  // Keep only the status of the latest request per camera, never its URL.
  int? takeFailureStatus(int index) => _failures.remove(index);

  static Future<ElrcMediaRelay> start({
    required List<ElrcSource> sources,
    required Uri referer,
    required Future<String> Function(Uri) cookiesForUrl,
    http.Client? upstreamClient,
    DebugLogger? logger,
  }) async {
    final random = Random.secure();
    final path = base64Url.encode(
      List.generate(18, (_) => random.nextInt(256)),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final client = upstreamClient ?? _upstreamFor(referer);
      return ElrcMediaRelay._(server, sources, referer, cookiesForUrl, path, client, logger);
    } catch (_) {
      await server.close(force: true);
      rethrow;
    }
  }

  static http.Client _upstreamFor(Uri referer) {
    // Foundation uses system proxy settings. For a proxy configured inside
    // TechPie, let its HttpClient override route the media request too.
    if (Platform.isMacOS && resolveAppProxy(referer) == 'DIRECT') {
      return ElrcMacosHttpClient();
    }
    if (Platform.isWindows) {
      final directive = resolveAppProxy(referer);
      if (directive == 'DIRECT') return ElrcWindowsHttpClient();
      if (directive.startsWith('PROXY ')) {
        final proxy = normalizeAppProxy(directive.substring('PROXY '.length));
        if (isValidAppProxy(proxy)) return ElrcWindowsHttpClient(proxy: proxy);
      }
      // Keep the existing handling for environment proxies with credentials.
    }
    return IOClient(HttpClient()..autoUncompress = false);
  }

  List<ElrcSource> get sources => [
        for (final (index, source) in _sources.indexed)
          ElrcSource(
            source.label,
            Uri.http('127.0.0.1:${_server.port}', '/$_path/$index'),
          ),
      ];

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    final segments = request.uri.pathSegments;
    final index =
        segments.length == 2 && segments.first == _path ? int.tryParse(segments.last) : null;
    if (index == null || index < 0 || index >= _sources.length) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      await response.close();
      return;
    }
    // Count only the first accepted request, including cookie lookup and
    // redirects. Seeks and preview requests must not flood diagnostics.
    final timer = ElrcStage.media.start(_firstRequestLogger);
    _firstRequestLogger = null;
    var streaming = false;
    try {
      final upstream = await _open(request, _sources[index].uri);
      timer?.finish(status: upstream.statusCode);
      response.statusCode = upstream.statusCode;
      if (upstream.statusCode >= 400) {
        _failures[index] = upstream.statusCode;
      } else {
        _failures.remove(index);
      }
      for (final name in [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
        HttpHeaders.contentEncodingHeader,
      ]) {
        final value = upstream.headers[name];
        if (value != null) response.headers.set(name, value);
      }
      response.contentLength = upstream.contentLength ?? -1;
      streaming = true;
      await response.addStream(upstream.stream);
    } on Exception {
      timer?.finish(failed: true);
      if (!streaming) {
        response.statusCode = HttpStatus.badGateway;
        _failures[index] = response.statusCode;
      }
    } finally {
      try {
        await response.close();
      } on IOException {
        // The client sees the failed read if the body ended early or its
        // connection closed. Keep that response failure local to this request.
      }
    }
  }

  Future<http.StreamedResponse> _open(HttpRequest request, Uri uri) async {
    for (var hop = 0; hop < 5 && !_closed; hop++) {
      if (!isElrcMediaUri(uri)) {
        throw const HttpException('ELRC media redirected outside its origin');
      }
      final cookies = await _cookiesForUrl(uri);
      if (_closed) break;
      final upstream = http.Request(request.method, uri)
        ..followRedirects = false
        ..headers[HttpHeaders.refererHeader] = _referer.toString()
        ..headers[HttpHeaders.userAgentHeader] = CampusUserAgent.value
        ..headers[HttpHeaders.acceptEncodingHeader] = 'identity';
      if (cookies.isNotEmpty) upstream.headers[HttpHeaders.cookieHeader] = cookies;
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null) upstream.headers[HttpHeaders.rangeHeader] = range;
      final response = await _client.send(upstream);
      final location = response.headers[HttpHeaders.locationHeader];
      if (!response.isRedirect || location == null) return response;
      await response.stream.listen(null).cancel();
      uri = uri.resolve(location);
    }
    throw const HttpException('ELRC media request could not be completed');
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _client.close();
    await _server.close(force: true);
  }
}
