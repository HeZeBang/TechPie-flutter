import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:techpie/services/elrc_windows_http_client.dart';

void main() {
  test(
    'WinHTTP preserves the request target, Range, and encoded response bytes',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = ElrcWindowsHttpClient();
      addTearDown(() => server.close(force: true));
      addTearDown(client.close);

      final requests = <(String, String, String?, String?, String?)>[];
      final body = gzip.encode([0, 1, 255]);
      server.listen((request) async {
        final response = request.response;
        requests.add(
          (
            request.method,
            request.uri.toString(),
            request.headers.value(HttpHeaders.cookieHeader),
            request.headers.value(HttpHeaders.rangeHeader),
            request.headers.value(HttpHeaders.refererHeader),
          ),
        );
        if (request.uri.path == '/redirect') {
          response.statusCode = HttpStatus.found;
          response.headers.set(HttpHeaders.locationHeader, '/video');
          response.cookies.add(Cookie('server_cookie', 'ignored'));
        } else {
          response.statusCode = HttpStatus.partialContent;
          response.contentLength = body.length;
          response.headers
              .set(HttpHeaders.contentRangeHeader, 'bytes 0-${body.length - 1}/${body.length}');
          response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
          if (request.method == 'GET') response.add(body);
        }
        await response.close();
      });

      final origin = 'http://127.0.0.1:${server.port}';
      final redirect = await client.send(http.Request('GET', Uri.parse('$origin/redirect')));
      expect(redirect.statusCode, HttpStatus.found);
      expect(redirect.isRedirect, isTrue);
      expect(redirect.headers[HttpHeaders.locationHeader], '/video');
      await redirect.stream.listen(null).cancel();
      expect(requests, [('GET', '/redirect', null, null, null)]);

      const target = '/video?sig=x%2By';
      for (final method in ['GET', 'HEAD']) {
        final request = http.Request(method, Uri.parse('$origin$target'))
          ..headers[HttpHeaders.cookieHeader] = 'ELRC_SESSION=test'
          ..headers[HttpHeaders.rangeHeader] = 'bytes=0-'
          ..headers[HttpHeaders.refererHeader] = '$origin/review';
        final response = await client.send(request);
        expect(response.statusCode, HttpStatus.partialContent);
        expect(response.contentLength, body.length);
        expect(response.headers[HttpHeaders.contentEncodingHeader], 'gzip');
        expect(
          response.headers[HttpHeaders.contentRangeHeader],
          'bytes 0-${body.length - 1}/${body.length}',
        );
        expect(await response.stream.toBytes(), method == 'GET' ? body : isEmpty);
        expect(requests.last, (method, target, 'ELRC_SESSION=test', 'bytes=0-', '$origin/review'));
      }
    },
    skip: !Platform.isWindows,
  );

  test(
    'WinHTTP can cancel an in-flight body and a request awaiting headers',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = ElrcWindowsHttpClient();
      addTearDown(() => server.close(force: true));
      addTearDown(client.close);

      final awaitingHeaders = Completer<void>();
      server.listen((request) async {
        final response = request.response;
        switch (request.uri.path) {
          case '/slow-body':
            response.contentLength = 2 * 65536;
            response.bufferOutput = false;
            response.add(Uint8List(65536));
            await response.flush();
          case '/slow-headers':
            awaitingHeaders.complete();
          default:
            response.write('still available');
            await response.close();
        }
      });

      Uri uri(String path) => Uri.http('127.0.0.1:${server.port}', path);
      final slowBody = await client.send(http.Request('GET', uri('/slow-body')));
      final firstChunk = Completer<void>();
      final subscription = slowBody.stream.listen((bytes) {
        if (bytes.isNotEmpty && !firstChunk.isCompleted) firstChunk.complete();
      });
      await firstChunk.future;
      // Let WinHTTP request more bytes while the server holds the rest of the body.
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      expect((await client.get(uri('/fast'))).body, 'still available');

      final pending = client.get(uri('/slow-headers'));
      final failure = expectLater(pending, throwsA(isA<http.ClientException>()));
      await awaitingHeaders.future;
      client.close();
      await failure;
    },
    skip: !Platform.isWindows,
  );

  test(
    'WinHTTP uses the configured HTTP proxy',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = ElrcWindowsHttpClient(proxy: '127.0.0.1:${server.port}');
      addTearDown(() => server.close(force: true));
      addTearDown(client.close);

      final received = Completer<String>();
      server.listen((request) async {
        received.complete(request.uri.toString());
        request.response.write('proxied');
        await request.response.close();
      });

      final target = Uri.http('media.example.test', '/recording');
      expect((await client.get(target)).body, 'proxied');
      expect(await received.future, target.toString());
    },
    skip: !Platform.isWindows,
  );
}
