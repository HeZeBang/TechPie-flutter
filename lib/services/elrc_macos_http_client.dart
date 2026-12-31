import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:cupertino_http/cupertino_http.dart';
import 'package:http/http.dart' as http;

/// Streams ELRC responses through Foundation on macOS. Dart's TLS client can
/// keep scheduling I/O while the paused player stops consuming its response.
class ElrcMacosHttpClient extends http.BaseClient {
  ElrcMacosHttpClient() {
    _session = URLSession.sessionWithConfiguration(
      URLSessionConfiguration.ephemeralSessionConfiguration()
        ..httpShouldSetCookies = false
        ..cache = null,
      onRedirect: (_, task, response, redirect) => null,
      onResponse: (_, task, response) {
        final transfer = _transfers[task];
        if (transfer != null && response is HTTPURLResponse) {
          if (transfer.receiveHeaders(response)) {
            return NSURLSessionResponseDisposition.NSURLSessionResponseAllow;
          }
        }
        return NSURLSessionResponseDisposition.NSURLSessionResponseCancel;
      },
      onData: (_, task, data) {
        final transfer = _transfers[task];
        if (transfer != null && !transfer.cancelled && data.length > 0) {
          // The native buffer is only valid for the lifetime of this callback.
          transfer.body.add(
            Uint8List.fromList(data.bytes.cast<Uint8>().asTypedList(data.length)),
          );
        }
      },
      onComplete: (_, task, error) {
        _transfers.remove(task)?.finish(error?.code);
      },
    );
  }

  late final URLSession _session;
  final _transfers = <URLSessionTask, _MediaTransfer>{};
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed) throw http.ClientException('Media session closed', request.url);
    request.finalize();
    final nativeRequest = MutableURLRequest.fromUrl(request.url)..httpMethod = request.method;
    request.headers.forEach(nativeRequest.setValueForHttpHeaderField);

    final task = _session.dataTaskWithRequest(nativeRequest);
    final transfer = _MediaTransfer(task, request);
    _transfers[task] = transfer;
    task.resume();
    return transfer.response.future;
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    for (final task in _transfers.keys) {
      task.cancel();
    }
    _session.finishTasksAndInvalidate();
  }
}

class _MediaTransfer {
  _MediaTransfer(URLSessionTask task, this.request) {
    body = StreamController<List<int>>(
      onPause: () {
        if (!_finished) task.suspend();
      },
      onResume: () {
        if (!_finished) task.resume();
      },
      onCancel: () {
        cancelled = true;
        if (!_finished) task.cancel();
      },
    );
  }

  final http.BaseRequest request;
  final response = Completer<http.StreamedResponse>();
  late final StreamController<List<int>> body;
  bool cancelled = false;
  bool _finished = false;

  bool receiveHeaders(HTTPURLResponse nativeResponse) {
    final headers = nativeResponse.allHeaderFields.map(
      (name, value) => MapEntry(name.toLowerCase(), value),
    );
    final status = nativeResponse.statusCode;
    final encoding = headers.remove(HttpHeaders.contentEncodingHeader);
    final decoded = encoding != null && encoding.toLowerCase() != 'identity';
    if (decoded && status == HttpStatus.partialContent) {
      response.completeError(
        http.ClientException('Encoded media byte range', request.url),
      );
      cancelled = true;
      return false;
    }

    final length = int.tryParse(headers[HttpHeaders.contentLengthHeader] ?? '');
    response.complete(
      http.StreamedResponse(
        body.stream,
        status,
        request: request,
        headers: headers,
        contentLength: decoded ? null : length,
        isRedirect: const {
          HttpStatus.movedPermanently,
          HttpStatus.found,
          HttpStatus.seeOther,
          HttpStatus.temporaryRedirect,
          HttpStatus.permanentRedirect,
        }.contains(status),
      ),
    );
    return true;
  }

  void finish(int? errorCode) {
    _finished = true;
    if (!response.isCompleted) {
      response.completeError(
        http.ClientException('Media request ended before headers ($errorCode)', request.url),
      );
    } else if (errorCode != null && !cancelled) {
      body.addError(http.ClientException('Media request failed ($errorCode)', request.url));
    }
    unawaited(body.close());
  }
}
