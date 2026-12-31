part of 'elrc_windows_http_client.dart';

typedef _StatusCallback = Void Function(Pointer<Void>, UintPtr, Uint32, Pointer<Void>, Uint32);

const _noProxy = 1;
const _namedProxy = 3;
const _asyncSession = 0x10000000;
const _secureRequest = 0x00800000;
const _escapeDisable = 0x00000040;
const _disableFeature = 63;
const _disableCookies = 1;
const _disableRedirects = 2;
const _disableAuth = 4;
const _contextValue = 45;
const _rawHeadersCrlf = 22;

const _handles = 0x00000c00;
const _handleClosing = 0x00000800;
const _headersAvailable = 0x00020000;
const _readComplete = 0x00080000;
const _requestError = 0x00200000;
const _sendRequestComplete = 0x00400000;
const _notifications =
    _handles | _headersAvailable | _readComplete | _requestError | _sendRequestComplete;

final _winHttp = DynamicLibrary.open('winhttp.dll');

final _openSession = _winHttp.lookupFunction<
    Pointer<Void> Function(Pointer<Utf16>, Uint32, Pointer<Utf16>, Pointer<Utf16>, Uint32),
    Pointer<Void> Function(Pointer<Utf16>, int, Pointer<Utf16>, Pointer<Utf16>, int)>(
  'WinHttpOpen',
);
final _connect = _winHttp.lookupFunction<
    Pointer<Void> Function(Pointer<Void>, Pointer<Utf16>, Uint16, Uint32),
    Pointer<Void> Function(Pointer<Void>, Pointer<Utf16>, int, int)>(
  'WinHttpConnect',
);
final _openRequest = _winHttp.lookupFunction<
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Utf16>,
      Pointer<Utf16>,
      Pointer<Utf16>,
      Pointer<Utf16>,
      Pointer<Pointer<Utf16>>,
      Uint32,
    ),
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Utf16>,
      Pointer<Utf16>,
      Pointer<Utf16>,
      Pointer<Utf16>,
      Pointer<Pointer<Utf16>>,
      int,
    )>(
  'WinHttpOpenRequest',
);
final _setOption = _winHttp.lookupFunction<
    Int32 Function(Pointer<Void>, Uint32, Pointer<Void>, Uint32),
    int Function(Pointer<Void>, int, Pointer<Void>, int)>(
  'WinHttpSetOption',
);
final _setStatusCallback = _winHttp.lookupFunction<
    Pointer<NativeFunction<_StatusCallback>> Function(
      Pointer<Void>,
      Pointer<NativeFunction<_StatusCallback>>,
      Uint32,
      UintPtr,
    ),
    Pointer<NativeFunction<_StatusCallback>> Function(
      Pointer<Void>,
      Pointer<NativeFunction<_StatusCallback>>,
      int,
      int,
    )>(
  'WinHttpSetStatusCallback',
);
final _sendRequest = _winHttp.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Utf16>, Uint32, Pointer<Void>, Uint32, Uint32, UintPtr),
    int Function(Pointer<Void>, Pointer<Utf16>, int, Pointer<Void>, int, int, int)>(
  'WinHttpSendRequest',
);
final _receiveResponse = _winHttp.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Void>),
    int Function(Pointer<Void>, Pointer<Void>)>(
  'WinHttpReceiveResponse',
);
final _queryHeaders = _winHttp.lookupFunction<
    Int32 Function(
      Pointer<Void>,
      Uint32,
      Pointer<Utf16>,
      Pointer<Void>,
      Pointer<Uint32>,
      Pointer<Uint32>,
    ),
    int Function(
      Pointer<Void>,
      int,
      Pointer<Utf16>,
      Pointer<Void>,
      Pointer<Uint32>,
      Pointer<Uint32>,
    )>(
  'WinHttpQueryHeaders',
);
final _readData = _winHttp.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Uint8>, Uint32, Pointer<Uint32>),
    int Function(Pointer<Void>, Pointer<Uint8>, int, Pointer<Uint32>)>(
  'WinHttpReadData',
);
final _closeHandle =
    _winHttp.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>(
  'WinHttpCloseHandle',
);
