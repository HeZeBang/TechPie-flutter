import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'campus_user_agent.dart';
import 'elrc_client.dart';

/// Streams authorized ELRC media to the native player, keeping browser cookies
/// in this session and preserving byte ranges for seeking.
class ElrcMediaRelay {
  ElrcMediaRelay._(
    this._server,
    this._sources,
    this._referer,
    this._cookiesForUrl,
    this._path,
  ) {
    _server.listen(_serve);
  }

  final HttpServer _server;
  final List<ElrcSource> _sources;
  final Uri _referer;
  final Future<String> Function(Uri) _cookiesForUrl;
  final String _path;
  final HttpClient _client = HttpClient()..autoUncompress = false;
  bool _closed = false;

  static Future<ElrcMediaRelay> start({
    required List<ElrcSource> sources,
    required Uri referer,
    required Future<String> Function(Uri) cookiesForUrl,
  }) async {
    final random = Random.secure();
    final path = base64Url.encode(
      List.generate(18, (_) => random.nextInt(256)),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return ElrcMediaRelay._(server, sources, referer, cookiesForUrl, path);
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
    var streaming = false;
    try {
      final upstream = await _open(request, _sources[index].uri);
      response.statusCode = upstream.statusCode;
      for (final name in [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
        HttpHeaders.contentEncodingHeader,
      ]) {
        final values = upstream.headers[name];
        if (values != null) response.headers.set(name, values);
      }
      response.contentLength = upstream.contentLength;
      streaming = true;
      await response.addStream(upstream);
    } on Exception {
      if (!streaming) response.statusCode = HttpStatus.badGateway;
    } finally {
      await response.close();
    }
  }

  Future<HttpClientResponse> _open(HttpRequest request, Uri uri) async {
    for (var hop = 0; hop < 5 && !_closed; hop++) {
      if (!isElrcMediaUri(uri)) {
        throw const HttpException('ELRC media redirected outside its origin');
      }
      final cookies = await _cookiesForUrl(uri);
      final upstream = await _client.openUrl(request.method, uri);
      upstream.followRedirects = false;
      upstream.headers.set(HttpHeaders.refererHeader, _referer.toString());
      upstream.headers.set(HttpHeaders.userAgentHeader, CampusUserAgent.value);
      upstream.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (cookies.isNotEmpty) upstream.headers.set(HttpHeaders.cookieHeader, cookies);
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null) upstream.headers.set(HttpHeaders.rangeHeader, range);
      final response = await upstream.close();
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (!response.isRedirect || location == null) return response;
      await response.drain<void>();
      uri = uri.resolve(location);
    }
    throw const HttpException('ELRC media request could not be completed');
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _client.close(force: true);
    await _server.close(force: true);
  }
}
