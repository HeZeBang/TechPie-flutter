import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/elrc_client.dart';
import 'package:techpie/services/elrc_media_relay.dart';

void main() {
  test('ELRC relay forwards byte ranges and limits session cookies to ELRC', () async {
    final fixture = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => fixture.close(force: true));
    final requests = <(String, String?, String?)>[];
    fixture.listen((request) async {
      final response = request.response;
      final path = request.uri.path;
      if (path == '/redirect' || path == '/local-redirect') {
        response.statusCode = HttpStatus.found;
        response.headers.set(
          HttpHeaders.locationHeader,
          path == '/redirect' ? 'https://example.org/video.mp4' : '/video.mp4',
        );
      } else {
        requests.add(
          (
            request.headers.value(HttpHeaders.cookieHeader) ?? '',
            request.headers.value(HttpHeaders.refererHeader),
            request.headers.value(HttpHeaders.rangeHeader),
          ),
        );
        response.statusCode = HttpStatus.partialContent;
        response.headers.contentType = ContentType('video', 'mp4');
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes 3-5/6');
        response.contentLength = 3;
        if (request.method != 'HEAD') response.write('def');
      }
      await response.close();
    });

    final referer = Uri.https('elrc.shanghaitech.edu.cn', '/learn/videoreview/test');
    final video = Uri.https(referer.host, '/video.mp4');
    final localRedirect = Uri.https(referer.host, '/local-redirect');
    final redirect = Uri.https(referer.host, '/redirect');
    final cookieLookups = <Uri>[];
    final upstream = HttpClient();
    final logger = DebugLogger()..enabled = true;
    final relay = await ElrcMediaRelay.start(
      logger: logger,
      sources: [
        ElrcSource('视频', video),
        ElrcSource('站内重定向', localRedirect),
        ElrcSource('站外重定向', redirect),
      ],
      referer: referer,
      cookiesForUrl: (uri) async {
        cookieLookups.add(uri);
        return 'ELRC_SESSION=test';
      },
      upstreamClient: IOClient(_FixtureHttpClient(upstream, fixture.port)),
    );
    addTearDown(relay.close);

    final player = HttpClient();
    addTearDown(() => player.close(force: true));
    final request = await player.getUrl(relay.sources.first.uri);
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=3-5');
    final response = await request.close();
    expect(response.statusCode, HttpStatus.partialContent);
    expect(response.headers.value(HttpHeaders.contentRangeHeader), 'bytes 3-5/6');
    expect(await utf8.decodeStream(response), 'def');
    expect(requests, [('ELRC_SESSION=test', referer.toString(), 'bytes=3-5')]);

    final head = await player.openUrl('HEAD', relay.sources[1].uri);
    head.headers.set(HttpHeaders.rangeHeader, 'bytes=3-5');
    final headResponse = await head.close();
    expect(headResponse.statusCode, HttpStatus.partialContent);
    expect(headResponse.contentLength, 3);
    expect(await utf8.decodeStream(headResponse), isEmpty);
    expect(requests.last, ('ELRC_SESSION=test', referer.toString(), 'bytes=3-5'));

    final rejected = await (await player.getUrl(relay.sources.last.uri)).close();
    expect(rejected.statusCode, HttpStatus.badGateway);
    await rejected.drain<void>();
    expect(cookieLookups, [video, localRedirect, video, redirect]);
    final timing = logger.entries.single;
    expect(timing.url, '首个媒体请求至响应头');
    expect(timing.statusCode, HttpStatus.partialContent);
    expect(timing.durationMicros, greaterThanOrEqualTo(0));
    expect(logger.formatForExport(), isNot(contains('video.mp4')));
    expect(logger.formatForExport(), isNot(contains('ELRC_SESSION')));
  });

  test('ELRC relay isolates HTTP failures by camera and clears stale errors', () async {
    final origin = Uri.https('elrc.shanghaitech.edu.cn', '/video.mp4');
    var status = HttpStatus.forbidden;
    final relay = await ElrcMediaRelay.start(
      sources: [ElrcSource('讲台', origin), ElrcSource('全景', origin)],
      referer: origin,
      cookiesForUrl: (_) async => '',
      upstreamClient: MockClient((request) async => http.Response('', status)),
    );
    addTearDown(relay.close);
    final player = HttpClient();
    addTearDown(() => player.close(force: true));
    Future<void> read(int index) async {
      final response = await (await player.getUrl(relay.sources[index].uri)).close();
      await response.drain<void>();
    }

    await read(0);
    status = HttpStatus.notFound;
    await read(1);
    expect(relay.takeFailureStatus(0), HttpStatus.forbidden);
    expect(relay.takeFailureStatus(0), isNull);
    status = HttpStatus.ok;
    await read(1);
    expect(relay.takeFailureStatus(1), isNull);
  });

  test('ELRC relay reports truncated media as a failed read', () async {
    final origin = Uri.https('elrc.shanghaitech.edu.cn', '/video.mp4');
    var truncate = true;
    final relay = await ElrcMediaRelay.start(
      sources: [ElrcSource('视频', origin)],
      referer: origin,
      cookiesForUrl: (_) async => '',
      upstreamClient: MockClient.streaming((request, _) async {
        final payload = truncate ? 'def' : 'defghi';
        return http.StreamedResponse(
          Stream.value(utf8.encode(payload)),
          HttpStatus.ok,
          contentLength: 6,
          request: request,
        );
      }),
    );
    addTearDown(relay.close);

    final player = HttpClient();
    addTearDown(() => player.close(force: true));
    Future<String> read() async =>
        utf8.decodeStream(await (await player.getUrl(relay.sources.single.uri)).close());

    await expectLater(read(), throwsA(isA<HttpException>()));
    truncate = false;
    expect(await read(), 'defghi');
  });
}

class _FixtureHttpClient implements HttpClient {
  _FixtureHttpClient(this.client, this.port);

  final HttpClient client;
  final int port;

  @override
  set autoUncompress(bool value) => client.autoUncompress = value;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) => client.openUrl(
        method,
        url.replace(scheme: 'http', host: '127.0.0.1', port: port),
      );

  @override
  void close({bool force = false}) => client.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
