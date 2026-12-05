import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:http/http.dart' as http;

part 'elrc_winhttp_bindings.dart';

/// Uses Windows TLS for ELRC and reads only while the media relay consumes data.
class ElrcWindowsHttpClient extends http.BaseClient {
  ElrcWindowsHttpClient({String? proxy}) {
    _session = using(
      (arena) => _openSession(
        nullptr,
        proxy == null ? _noProxy : _namedProxy,
        proxy?.toNativeUtf16(allocator: arena) ?? nullptr,
        nullptr,
        _asyncSession,
      ),
    );
    if (_session == nullptr) {
      throw http.ClientException('Cannot open a Windows media session');
    }
  }

  late final Pointer<Void> _session;
  final _transfers = <_WinHttpTransfer>{};
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed) throw http.ClientException('Media session closed', request.url);
    if (request.method != 'GET' && request.method != 'HEAD') {
      throw http.ClientException('Expected a GET or HEAD media request', request.url);
    }
    request.finalize();
    final transfer = _WinHttpTransfer(request, _remove);
    _transfers.add(transfer);
    try {
      transfer.start(_session);
    } catch (error) {
      transfer.finish(failure: 'Cannot start the Windows media request (${error.runtimeType})');
    }
    return transfer.response.future;
  }

  void _remove(_WinHttpTransfer transfer) {
    _transfers.remove(transfer);
    if (_closed && _transfers.isEmpty) _closeHandle(_session);
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    if (_transfers.isEmpty) {
      _closeHandle(_session);
    } else {
      for (final transfer in _transfers.toList()) {
        transfer.finish(failure: 'Media session closed');
      }
    }
  }
}

class _WinHttpTransfer {
  _WinHttpTransfer(this.request, this._onReleased) {
    _body = StreamController<List<int>>(
      onListen: _read,
      onResume: _read,
      onCancel: finish,
    );
  }

  static const _chunkSize = 64 * 1024;
  static final _statusLine = RegExp(r'^HTTP/\S+ (\d{3})\b');
  static final _lineBreak = RegExp(r'[\r\n]');

  final http.BaseRequest request;
  final void Function(_WinHttpTransfer) _onReleased;
  final response = Completer<http.StreamedResponse>();
  late final StreamController<List<int>> _body;
  Pointer<Void> _connection = nullptr;
  Pointer<Void> _handle = nullptr;
  Pointer<Uint8> _buffer = nullptr;
  NativeCallable<_StatusCallback>? _callback;
  bool _reading = false;
  bool _finished = false;

  void start(Pointer<Void> session) {
    final uri = request.url;
    final headers = StringBuffer();
    for (final entry in request.headers.entries) {
      if (entry.key.contains(_lineBreak) || entry.value.contains(_lineBreak)) {
        finish(failure: 'Invalid media request header');
        return;
      }
      headers.write('${entry.key}: ${entry.value}\r\n');
    }

    using((arena) {
      _connection = _connect(session, uri.host.toNativeUtf16(allocator: arena), uri.port, 0);
      if (_connection == nullptr) {
        finish(failure: 'Cannot connect to the media server');
        return;
      }
      final path = uri.path.isEmpty ? '/' : uri.path;
      _handle = _openRequest(
        _connection,
        request.method.toNativeUtf16(allocator: arena),
        '$path${uri.hasQuery ? '?${uri.query}' : ''}'.toNativeUtf16(allocator: arena),
        nullptr,
        nullptr,
        nullptr,
        _escapeDisable | (uri.scheme == 'https' ? _secureRequest : 0),
      );
      if (_handle == nullptr) {
        finish(failure: 'Cannot open the media request');
        return;
      }
      final disabled = arena<Uint32>()..value = _disableCookies | _disableRedirects | _disableAuth;
      // A nonzero context also enables the final notification if sending fails.
      final context = arena<UintPtr>()..value = 1;
      if (_setOption(_handle, _disableFeature, disabled.cast(), sizeOf<Uint32>()) == 0 ||
          _setOption(_handle, _contextValue, context.cast(), sizeOf<UintPtr>()) == 0) {
        finish(failure: 'Cannot configure the media request');
        return;
      }
      final callback = NativeCallable<_StatusCallback>.listener(_onStatus);
      final previous = _setStatusCallback(_handle, callback.nativeFunction, _notifications, 0);
      if (previous == Pointer<NativeFunction<_StatusCallback>>.fromAddress(-1)) {
        callback.close();
        finish(failure: 'Cannot observe the media request');
        return;
      }
      _callback = callback;
      final block = headers.toString();
      final sent = _sendRequest(
        _handle,
        block.toNativeUtf16(allocator: arena),
        block.length,
        nullptr,
        0,
        0,
        1,
      );
      if (sent == 0) {
        finish(failure: 'Cannot send the media request');
      }
    });
  }

  void _onStatus(Pointer<Void> handle, int context, int status, Pointer<Void> info, int length) {
    if (status == _handleClosing) {
      _release();
      return;
    }
    if (_finished) return;
    switch (status) {
      case _sendRequestComplete:
        if (_receiveResponse(_handle, nullptr) == 0) {
          finish(failure: 'Cannot receive the media response');
        }
      case _headersAvailable:
        _receiveHeaders();
      case _readComplete:
        _reading = false;
        if (length == 0) {
          finish();
        } else {
          // Only this buffer is ours. WinHTTP's callback data can expire before Dart runs.
          _body.add(Uint8List.fromList(_buffer.asTypedList(length)));
          // Give the relay's listener a turn to pause before issuing another read.
          scheduleMicrotask(_read);
        }
      case _requestError:
        finish(failure: 'Windows media request failed');
    }
  }

  void _receiveHeaders() {
    final rawHeaders = _readHeaders();
    if (rawHeaders == null) {
      finish(failure: 'Cannot read media response headers');
      return;
    }
    final lines = rawHeaders.split('\r\n');
    final match = _statusLine.firstMatch(lines.first);
    if (match == null) {
      finish(failure: 'Invalid media response');
      return;
    }
    final status = int.parse(match.group(1)!);
    final headers = <String, String>{};
    for (final line in lines.skip(1)) {
      final colon = line.indexOf(':');
      if (colon < 1) continue;
      final name = line.substring(0, colon).toLowerCase();
      final value = line.substring(colon + 1).trim();
      headers.update(name, (previous) => '$previous, $value', ifAbsent: () => value);
    }
    response.complete(
      http.StreamedResponse(
        _body.stream,
        status,
        headers: headers,
        request: request,
        contentLength: int.tryParse(headers[HttpHeaders.contentLengthHeader] ?? ''),
        isRedirect: const {
          HttpStatus.movedPermanently,
          HttpStatus.found,
          HttpStatus.seeOther,
          HttpStatus.temporaryRedirect,
          HttpStatus.permanentRedirect,
        }.contains(status),
      ),
    );
    if (request.method == 'HEAD') finish();
  }

  String? _readHeaders() => using((arena) {
        final size = arena<Uint32>();
        _queryHeaders(_handle, _rawHeadersCrlf, nullptr, nullptr, size, nullptr);
        if (size.value == 0) return null;
        final buffer = arena<Uint16>(size.value ~/ sizeOf<Uint16>());
        if (_queryHeaders(_handle, _rawHeadersCrlf, nullptr, buffer.cast(), size, nullptr) == 0) {
          return null;
        }
        return buffer.cast<Utf16>().toDartString();
      });

  void _read() {
    if (_finished || _reading || !_body.hasListener || _body.isPaused) return;
    if (_buffer == nullptr) _buffer = calloc<Uint8>(_chunkSize);
    _reading = true;
    if (_readData(_handle, _buffer, _chunkSize, nullptr) == 0) {
      finish(failure: 'Cannot read the media response');
    }
  }

  void finish({String? failure}) {
    if (_finished) return;
    _finished = true;
    if (!response.isCompleted) {
      response.completeError(
        http.ClientException(failure ?? 'Media request was cancelled', request.url),
      );
    } else if (failure != null) {
      _body.addError(http.ClientException(failure, request.url));
    }
    unawaited(_body.close());
    if (_handle != nullptr) _closeHandle(_handle);
    if (_callback == null) _release();
  }

  void _release() {
    // HANDLE_CLOSING is the last notification. Keep the callback and read buffer
    // alive until WinHTTP has finished any pending operation on this request.
    _callback?.close();
    if (_buffer != nullptr) calloc.free(_buffer);
    if (_connection != nullptr) _closeHandle(_connection);
    _onReleased(this);
  }
}
