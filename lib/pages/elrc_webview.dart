import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as windows;
import 'package:webview_core/webview_core.dart' as desktop;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart'
    as platform;

import '../services/elrc_client.dart';
import '../utils/platform.dart';

const _idsHost = 'ids.shanghaitech.edu.cn';
const _idsOrigin = 'https://$_idsHost';
const _recordingsOrigin = 'https://elrc.shanghaitech.edu.cn';
const _mediaChannel = MethodChannel('techpie/elrc_media');
const _linuxAuthChannel = MethodChannel('techpie/uni_auth');
String? _windowsSessionOwner;
String? _windowsCookieDigest;
Future<void>? _windowsSessionWrites;
String? _linuxSessionOwner;
String? _linuxCookieDigest;
Future<void>? _linuxSessionWrites;

Future<bool> prepareLinuxElrcSession({
  required String owner,
  required List<WebViewCookie> cookies,
  required bool Function() isCurrent,
}) async {
  // A new account must clear the store after any in-flight write has finished.
  final previous = _linuxSessionWrites;
  final finished = Completer<void>();
  _linuxSessionWrites = finished.future;
  try {
    await previous;
    if (!isCurrent()) return false;
    if (_linuxSessionOwner != owner) {
      await _mediaChannel.invokeMethod<void>('clearSession');
      _linuxSessionOwner = owner;
      _linuxCookieDigest = null;
    }
    final idsCookies = cookies.where((cookie) => cookie.domain == _idsHost).toList();
    if (idsCookies.isEmpty) {
      _linuxCookieDigest = null;
      return false;
    }
    final digest = idsCookies.map((c) => '${c.name}=${c.value};${c.path}').join('\n');
    if (_linuxCookieDigest == digest) return isCurrent();
    try {
      for (final cookie in idsCookies) {
        if (!isCurrent()) return false;
        await _mediaChannel.invokeMethod<void>('setIdsCookie', {
          'name': cookie.name,
          'value': cookie.value,
        });
      }
      _linuxCookieDigest = digest;
    } on PlatformException catch (error) {
      debugPrint('[ELRC] IDS cookie write failed: ${error.runtimeType}');
      return false;
    }
    return isCurrent();
  } finally {
    if (identical(_linuxSessionWrites, finished.future)) {
      _linuxSessionWrites = null;
    }
    finished.complete();
  }
}

Future<bool> openLinuxElrcLogin(Uri uri) async {
  try {
    await _linuxAuthChannel.invokeMethod<String>(
      'authenticateElrc',
      {'url': uri.toString()},
    );
    return true;
  } on PlatformException catch (error) {
    if (error.code == 'CANCELLED') return false;
    rethrow;
  }
}

Future<void> dismissLinuxElrcLogin() => _linuxAuthChannel.invokeMethod<void>('dismissElrc');

Future<String> elrcCookiesForUrl(WebViewController controller, Uri uri) async {
  if (!isElrcMediaUri(uri)) throw const FormatException('Invalid ELRC media URL');
  final backingController = controller.platform;
  final Iterable<String> cookies;
  if (backingController is _WindowsController) {
    final webView = backingController._webView;
    if (webView == null) throw const FormatException('ELRC WebView is unavailable');
    final Object? result = await webView.callDevToolsProtocolMethod(
      methodName: 'Network.getCookies',
      parameters: {
        'urls': [uri.toString()],
      },
    );
    final stored = result is Map<Object?, Object?> ? result['cookies'] : null;
    if (stored is! List<Object?>) {
      throw const FormatException('Invalid ELRC cookie response');
    }
    cookies = [
      for (final cookie in stored.whereType<Map<Object?, Object?>>())
        if (cookie['name'] is String && cookie['value'] is String)
          '${cookie['name']}=${cookie['value']}',
    ];
  } else if (isLinux() || isOhos()) {
    final value = await _mediaChannel.invokeMethod<String>(
      'cookiesForUrl',
      uri.toString(),
    );
    cookies = value?.split(';') ?? const [];
  } else {
    final stored = await windows.CookieManager.instance().getCookies(
      url: windows.WebUri(uri.toString()),
    );
    cookies = stored
        .where((cookie) => _matchesCookieUrl(cookie, uri))
        .map((cookie) => '${cookie.name}=${cookie.value}');
  }
  return cookies
      .map((cookie) => cookie.trim())
      .where(
        (cookie) =>
            cookie.indexOf('=') > 0 &&
            !cookie.toUpperCase().startsWith('CASTGC=') &&
            !cookie.contains(RegExp(r'[\r\n]')),
      )
      .join('; ');
}

bool _matchesCookieUrl(windows.Cookie cookie, Uri uri) {
  final domain = cookie.domain?.toLowerCase();
  if (domain != null &&
      domain != uri.host &&
      !(domain.startsWith('.') && (uri.host.endsWith(domain) || uri.host == domain.substring(1)))) {
    return false;
  }
  final path = cookie.path ?? '/';
  if (uri.path != path && !uri.path.startsWith(path.endsWith('/') ? path : '$path/')) {
    return false;
  }
  final expires = cookie.expiresDate;
  return expires == null || expires > DateTime.now().millisecondsSinceEpoch;
}

void prepareWindowsElrcSession(
  WebViewController controller, {
  required String owner,
  required List<WebViewCookie> cookies,
  required bool Function() isCurrent,
}) {
  final backingController = controller.platform as _WindowsController;
  backingController.prepareSession = (webView) {
    final operation = (_windowsSessionWrites ?? Future<void>.value()).then((_) async {
      if (!isCurrent()) return false;
      if (_windowsSessionOwner != owner) {
        for (final origin in [_idsOrigin, _recordingsOrigin]) {
          await webView.callDevToolsProtocolMethod(
            methodName: 'Storage.clearDataForOrigin',
            parameters: {'origin': origin, 'storageTypes': 'all'},
          );
        }
        _windowsSessionOwner = owner;
        _windowsCookieDigest = null;
      }
      if (!isCurrent()) return false;
      final idsCookies = [
        for (final cookie in cookies)
          if (cookie.domain == _idsHost)
            {
              'name': cookie.name,
              'value': cookie.value,
              'url': _idsOrigin,
              'path': cookie.path,
              'secure': true,
              'httpOnly': true,
            },
      ];
      final digest = idsCookies.map((c) => '${c['name']}=${c['value']};${c['path']}').join('\n');
      if (idsCookies.isEmpty) {
        _windowsCookieDigest = null;
      } else if (_windowsCookieDigest != digest) {
        try {
          await webView.callDevToolsProtocolMethod(
            methodName: 'Network.setCookies',
            parameters: {'cookies': idsCookies},
          );
          _windowsCookieDigest = digest;
        } on Exception catch (error) {
          debugPrint('[ELRC] IDS cookie write failed: ${error.runtimeType}');
        }
      }
      return isCurrent();
    });
    // Each view must see its own account's cookies even if a previous view
    // closes while a native cookie-store operation is still in flight.
    final pending = operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _windowsSessionWrites = pending;
    unawaited(
      pending.then((_) {
        if (identical(_windowsSessionWrites, pending)) _windowsSessionWrites = null;
      }),
    );
    return operation;
  };
}

WebViewController createElrcWebViewController() {
  if (isDesktop() && !isMacOs()) {
    return WebViewController.fromPlatform(
      isLinux() ? _DesktopController() : _WindowsController(),
    );
  }
  return WebViewController();
}

bool isDesktopElrcWebView(WebViewController controller) =>
    controller.platform is _DesktopController || controller.platform is _WindowsController;

Future<void> checkElrcWebViewRuntime(WebViewController controller) async {
  if (controller.platform is! _WindowsController) return;
  // Without WebView2 the plugin cannot create a native view, so it never
  // calls onWebViewCreated. Check before mounting the platform widget.
  final version =
      await windows.WebViewEnvironment.getAvailableVersion().timeout(const Duration(seconds: 10));
  if (version == null || version.isEmpty) throw StateError('WebView2 is unavailable');
}

Widget buildElrcWebView(WebViewController controller) {
  final backingController = controller.platform;
  if (backingController is _DesktopController) {
    return desktop.WebViewWidget(controller: backingController.webView);
  }
  if (backingController is _WindowsController) {
    return backingController.view;
  }
  return WebViewWidget(controller: controller);
}

Future<void> disposeElrcWebView(WebViewController? controller) async {
  final backingController = controller?.platform;
  if (backingController is _DesktopController) {
    await backingController.webView.dispose();
  } else if (backingController is _WindowsController) {
    backingController.dispose();
  }
}

NavigationDelegate elrcNavigationDelegate(
  WebViewController controller, {
  required platform.NavigationRequestCallback onNavigationRequest,
  platform.PageEventCallback? onPageStarted,
  required platform.PageEventCallback onPageFinished,
  platform.UrlChangeCallback? onUrlChange,
  required platform.WebResourceErrorCallback onWebResourceError,
}) {
  final delegate = isDesktopElrcWebView(controller)
      ? _DesktopNavigationDelegate()
      : platform.PlatformNavigationDelegate(
          const platform.PlatformNavigationDelegateCreationParams(),
        );
  return NavigationDelegate.fromPlatform(
    delegate,
    onNavigationRequest: onNavigationRequest,
    onPageStarted: onPageStarted,
    onPageFinished: onPageFinished,
    onUrlChange: onUrlChange,
    onWebResourceError: onWebResourceError,
  );
}

class _DesktopController extends platform.PlatformWebViewController {
  _DesktopController()
      : super.implementation(const platform.PlatformWebViewControllerCreationParams());

  final webView = desktop.WebViewController();

  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) =>
      webView.setJavaScriptMode(desktop.JavaScriptMode.values.byName(mode.name));

  @override
  Future<void> setPlatformNavigationDelegate(
    platform.PlatformNavigationDelegate handler,
  ) =>
      webView.setNavigationDelegate(
        (handler as _DesktopNavigationDelegate).toDesktop(),
      );

  @override
  Future<void> addJavaScriptChannel(platform.JavaScriptChannelParams params) =>
      webView.addJavaScriptChannel(
        params.name,
        onMessageReceived: (message) => params.onMessageReceived(
          JavaScriptMessage(message: message.message),
        ),
      );

  @override
  Future<void> loadRequest(platform.LoadRequestParams params) => webView.loadRequest(
        params.uri,
        method: desktop.LoadRequestMethod.values.byName(params.method.name),
        headers: params.headers,
        body: params.body,
      );

  @override
  Future<void> runJavaScript(String script) => webView.runJavaScript(script);

  @override
  Future<Object> runJavaScriptReturningResult(String script) =>
      webView.runJavaScriptReturningResult(script);
}

class _WindowsController extends platform.PlatformWebViewController {
  _WindowsController()
      : super.implementation(const platform.PlatformWebViewControllerCreationParams());

  final _channels = <String, platform.JavaScriptChannelParams>{};
  _DesktopNavigationDelegate? _delegate;
  windows.InAppWebViewController? _webView;
  final _ready = Completer<windows.InAppWebViewController?>();
  bool _disposed = false;
  Future<bool> Function(windows.InAppWebViewController)? prepareSession;
  bool _javaScriptEnabled = true;

  void dispose() {
    _disposed = true;
    if (!_ready.isCompleted) _ready.complete(null);
    prepareSession = null;
    _delegate = null;
    _webView = null;
    _channels.clear();
  }

  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {
    _javaScriptEnabled = mode == JavaScriptMode.unrestricted;
  }

  @override
  Future<void> setPlatformNavigationDelegate(
    platform.PlatformNavigationDelegate handler,
  ) async {
    _delegate = handler as _DesktopNavigationDelegate;
  }

  @override
  Future<void> addJavaScriptChannel(platform.JavaScriptChannelParams params) async {
    _channels[params.name] = params;
  }

  @override
  Future<void> loadRequest(platform.LoadRequestParams params) async {
    final webView = await _ready.future.timeout(const Duration(seconds: 20));
    if (webView == null || _disposed) return;
    final request = windows.URLRequest(
      url: windows.WebUri(params.uri.toString()),
      method: params.method.name.toUpperCase(),
      headers: params.headers,
      body: params.body,
    );
    if (prepareSession case final prepare?) {
      if (!await prepare(webView) || _disposed) return;
      prepareSession = null;
    }
    await webView.loadUrl(urlRequest: request);
  }

  @override
  Future<void> runJavaScript(String script) async {
    await _webView?.evaluateJavascript(source: script);
  }

  @override
  Future<Object> runJavaScriptReturningResult(String script) async {
    final Object? result = await _webView?.evaluateJavascript(source: script);
    return result ?? '';
  }

  // The plugin owns its native controller on the widget wrapper. Keep the
  // original wrapper through page rebuilds so dispose reaches that controller.
  late final Widget view = _buildView();

  Widget _buildView() => windows.InAppWebView(
        key: ObjectKey(this),
        initialSettings: windows.InAppWebViewSettings(
          javaScriptEnabled: _javaScriptEnabled,
          useShouldOverrideUrlLoading: true,
        ),
        initialUserScripts: UnmodifiableListView([
          for (final name in _channels.keys)
            windows.UserScript(
              injectionTime: windows.UserScriptInjectionTime.AT_DOCUMENT_START,
              source: '''
window[${jsonEncode(name)}] = {
  postMessage(message) {
    window.flutter_inappwebview.callHandler(${jsonEncode(name)}, message);
  }
};
''',
            ),
        ]),
        onWebViewCreated: (webView) {
          if (_disposed || _ready.isCompleted) return;
          _webView = webView;
          for (final params in _channels.values) {
            webView.addJavaScriptHandler(
              handlerName: params.name,
              callback: (arguments) {
                if (arguments.firstOrNull case final String message) {
                  params.onMessageReceived(JavaScriptMessage(message: message));
                }
                return null;
              },
            );
          }
          _ready.complete(webView);
        },
        shouldOverrideUrlLoading: (_, action) async {
          if (!action.isForMainFrame) {
            return windows.NavigationActionPolicy.ALLOW;
          }
          final decision = await _delegate?._onNavigationRequest(
            NavigationRequest(url: action.request.url.toString(), isMainFrame: true),
          );
          return decision == NavigationDecision.prevent
              ? windows.NavigationActionPolicy.CANCEL
              : windows.NavigationActionPolicy.ALLOW;
        },
        onLoadStart: (_, url) {
          if (url != null) _delegate?._onPageStarted?.call(url.toString());
        },
        onLoadStop: (_, url) {
          if (url != null) _delegate?._onPageFinished(url.toString());
        },
        onUpdateVisitedHistory: (_, url, __) {
          _delegate?._onUrlChange?.call(UrlChange(url: url?.toString()));
        },
        onReceivedError: (_, request, error) {
          _delegate?._onWebResourceError(
            WebResourceError(
              errorCode: error.type.toNativeValue() ?? -1,
              description: error.description,
              isForMainFrame: request.isForMainFrame,
              url: request.url.toString(),
            ),
          );
        },
        onReceivedHttpError: (_, request, response) {
          if (request.isForMainFrame != true) return;
          _delegate?._onWebResourceError(
            WebResourceError(
              errorCode: response.statusCode ?? -1,
              description: response.reasonPhrase ?? 'ELRC HTTP request failed',
              isForMainFrame: true,
              url: request.url.toString(),
            ),
          );
        },
      );
}

class _DesktopNavigationDelegate extends platform.PlatformNavigationDelegate {
  _DesktopNavigationDelegate()
      : super.implementation(
          const platform.PlatformNavigationDelegateCreationParams(),
        );

  late platform.NavigationRequestCallback _onNavigationRequest;
  platform.PageEventCallback? _onPageStarted;
  late platform.PageEventCallback _onPageFinished;
  platform.UrlChangeCallback? _onUrlChange;
  late platform.WebResourceErrorCallback _onWebResourceError;

  @override
  Future<void> setOnNavigationRequest(
    platform.NavigationRequestCallback callback,
  ) async =>
      _onNavigationRequest = callback;

  @override
  Future<void> setOnPageStarted(platform.PageEventCallback callback) async =>
      _onPageStarted = callback;

  @override
  Future<void> setOnPageFinished(platform.PageEventCallback callback) async =>
      _onPageFinished = callback;

  @override
  Future<void> setOnUrlChange(platform.UrlChangeCallback callback) async => _onUrlChange = callback;

  @override
  Future<void> setOnWebResourceError(
    platform.WebResourceErrorCallback callback,
  ) async =>
      _onWebResourceError = callback;

  desktop.NavigationDelegate toDesktop() => desktop.NavigationDelegate(
        onNavigationRequest: (request) async {
          final result = await _onNavigationRequest(
            NavigationRequest(url: request.url, isMainFrame: request.isMainFrame),
          );
          return desktop.NavigationDecision.values.byName(result.name);
        },
        onPageStarted: _onPageStarted,
        onPageFinished: _onPageFinished,
        onUrlChange: (change) => _onUrlChange?.call(UrlChange(url: change.url)),
        onWebResourceError: (error) => _onWebResourceError(
          WebResourceError(
            errorCode: error.errorCode,
            description: error.description,
            isForMainFrame: error.isForMainFrame,
            url: error.url,
          ),
        ),
      );
}
