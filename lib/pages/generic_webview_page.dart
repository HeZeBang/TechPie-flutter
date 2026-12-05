import 'dart:async';

import 'package:desktop_webview_window/desktop_webview_window.dart'
    show Webview;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart'
    show
        JavaScriptMessage,
        WebViewController,
        WebViewUserScript,
        JavaScriptMode,
        NavigationDelegate,
        NavigationDecision,
        WebViewWidget,
        WebViewCookieManager;
import 'package:webview_flutter_android/webview_flutter_android.dart'
    show AndroidWebViewController;
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart'
    show WebKitWebViewControllerCreationParams;

import '../models/feature.dart';
import '../services/auth_service.dart';
import '../services/service_provider.dart';
import '../services/third_party_auth_service.dart';
import '../services/webview_bridge.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import '../widgets/adaptive_feedback.dart';
import 'webview_host.dart';

/// A page that hosts a webview.
///
/// On Linux and Windows it opens a separate popup window via
/// [WebviewWindow] (WebKitGTK on Linux, WebView2 on Windows). On all
/// other platforms it uses [WebViewWidget] (webview_flutter) for an
/// in-app webview.
class GenericWebViewPage extends StatefulWidget {
  const GenericWebViewPage({
    super.key,
    required this.title,
    required this.url,
    this.cookieType,
    this.initialUserScripts = const <WebViewUserScript>[],
    this.useWideViewport = false,
    this.allowExternalBrowser = false,
  });

  final String title;
  final String url;

  /// The campus session this page authenticates against. Null for a page with
  /// no campus session (a plain URL).
  final CookieType? cookieType;

  final List<WebViewUserScript> initialUserScripts;

  /// Allows Android to honor a desktop-width viewport and fit it to the view.
  final bool useWideViewport;
  final bool allowExternalBrowser;

  @visibleForTesting
  static bool shouldIgnoreMainFrameError({
    required int errorCode,
    required bool isApple,
  }) =>
      isApple && (errorCode == -999 || errorCode == 102);

  @override
  State<GenericWebViewPage> createState() => _GenericWebViewPageState();
}

class _GenericWebViewPageState extends State<GenericWebViewPage>
    with BhWebViewHost<GenericWebViewPage>, WidgetsBindingObserver {
  WebViewController? _controller;
  Webview? _desktopWebview;

  ThirdPartyAuthService? _tpAuth;
  AuthService? _auth;
  String? _primaryUserId;
  String? _owner;
  String? _error;

  @override
  Webview? get desktopWebview => _desktopWebview;

  @override
  CookieType? get hostCookieType => widget.cookieType;

  @override
  Future<void> runPageJavaScript(String script) async {
    if (isDesktopWebView) {
      await _desktopWebview?.evaluateJavaScript(script);
      return;
    }
    await _controller?.runJavaScript(script);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_tpAuth != null) return;
    final services = ServiceProvider.of(context);
    _tpAuth = services.thirdPartyAuthService;
    _auth = services.authService;
    _primaryUserId = _auth!.session?.userId;
    _auth!.addListener(_primaryAccountChanged);
    if (!_auth!.isLoggedIn) {
      _error = '请先登录 TechPie';
      return;
    }
    _owner = _tpAuth!.campusWebSession.owner;
    _tpAuth!.addListener(_bindingChanged);
    if (isDesktopWebView) {
      unawaited(_openDesktop());
    } else {
      unawaited(_initController());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _auth?.removeListener(_primaryAccountChanged);
    _tpAuth?.removeListener(_bindingChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(notifyBhMobileSdkResume());
    }
  }

  void _bindingChanged() {
    if (_owner == _tpAuth!.campusWebSession.owner) return;
    if (mounted) Navigator.of(context).pop();
  }

  bool get _authorized =>
      _auth!.isLoggedIn && _auth!.session?.userId == _primaryUserId;

  void _primaryAccountChanged() {
    if (_authorized || !mounted) return;
    setState(() => _error = '请先登录 TechPie');
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  // -- Desktop path (desktop_webview_window popup) --

  Future<void> _openDesktop() async {
    final auth = _auth!;
    final bindings = _tpAuth!;
    final user = _primaryUserId;
    final owner = _owner;
    final needsCampusBinding = widget.cookieType != null;
    final account = DesktopWebviewAccount(
      Listenable.merge([auth, bindings]),
      () =>
          auth.isLoggedIn &&
          auth.session?.userId == user &&
          (!needsCampusBinding ||
              (bindings.hasIdsBinding &&
                  bindings.campusWebSession.owner == owner)),
    );
    try {
      await prepareHostSession();
      if (!mounted) return;
      final webview = await openDesktopWebview(
        title: widget.title,
        url: widget.url,
        cookies: hostCookies,
        session: hostSession,
        account: account,
        initialScripts: <String>[
          for (final script in widget.initialUserScripts) script.source,
        ],
      );
      if (webview != null) {
        _desktopWebview = webview;
        if (mounted) Navigator.of(context).pop();
        return;
      }
    } catch (_) {
      // Native browser runtimes may fail to initialize on this device.
    }
    if (mounted) setState(() => _error = '无法打开内置浏览器');
  }

  // -- Mobile / webview_flutter in-app widget --

  Future<void> _initController() async {
    try {
      await Future<void>.microtask(() {});
      if (!mounted || !_authorized) return;
      // Keep the E云课堂 scanner preview inside the page on iPhone.
      final controller = isIos() && widget.cookieType == CookieType.ecourse
          ? WebViewController.fromPlatformCreationParams(
              WebKitWebViewControllerCreationParams(
                allowsInlineMediaPlayback: true,
              ),
            )
          : WebViewController();
      _controller = controller;
      final platform = controller.platform;
      if (widget.useWideViewport && platform is AndroidWebViewController) {
        await platform.setUseWideViewPort(true);
      }
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) => _authorized
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onPageFinished: (_) {
            if (mounted && _error != null) {
              setState(() => _error = null);
            }
          },
          onWebResourceError: widget.allowExternalBrowser
              ? (error) {
                  if (!mounted || error.isForMainFrame != true) return;
                  if (GenericWebViewPage.shouldIgnoreMainFrameError(
                    errorCode: error.errorCode,
                    isApple: isApplePlatform(),
                  )) {
                    return;
                  }
                  setState(() => _error = '内置浏览器无法加载校园网页');
                }
              : null,
        ),
      );

      installBhMobileSdkBridge();
      await controller.addJavaScriptChannel(
        'TechPieBridge',
        onMessageReceived: (JavaScriptMessage message) {
          unawaited(handleBhMobileSdkMessage(message.message));
        },
      );

      await controller.addUserScripts(<WebViewUserScript>[
        ...widget.initialUserScripts,
        const WebViewUserScript(source: techPieDocumentStartScript),
      ]);

      // The campus pages share one cookie store, whose reset on an account
      // change [CampusWebSession] owns: that wipe runs first (along with the
      // feature's scheduled renew), then this page writes the cookies of the
      // session it authenticates against — ecourse on the IDS/CASTGC session
      // directly, egate on its own MOD_AUTH_CAS/_WEU session derived from it.
      // Nothing is injected before the wipe, so nothing is collateral.
      await prepareHostSession();
      final session = _tpAuth!.campusWebSession;
      await session.clearLocalStorageIfDue(controller);
      if (!mounted || !_authorized || _owner != session.owner) {
        return;
      }

      final cookieManager = WebViewCookieManager();
      for (final c in hostCookies) {
        await cookieManager.setCookie(c);
      }

      await controller.loadRequest(Uri.parse(widget.url));
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) setState(() => _error = '校园网页加载失败，请稍后重试');
    }
  }

  void _retry() {
    if (!_authorized) return;
    setState(() {
      _error = null;
      _controller = null;
    });
    if (isDesktopWebView) {
      unawaited(_openDesktop());
    } else {
      unawaited(_initController());
    }
  }

  Future<void> _openExternalBrowser() async {
    final uri = Uri.tryParse(widget.url);
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          return;
        }
      } catch (_) {
        // The OS may have no handler for HTTPS URLs.
      }
    }
    if (!mounted) return;
    showAdaptiveFeedback(
      context: context,
      message: '无法打开系统浏览器',
      style: AdaptiveFeedbackStyle.error,
    );
  }

  Widget _errorView(String message) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(TpTokens.space4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message, textAlign: TextAlign.center),
          if (_authorized) ...[
            const SizedBox(height: TpTokens.space2),
            TextButton(
              onPressed: _retry,
              child: const Text('重试'),
            ),
          ],
          if (widget.allowExternalBrowser && _authorized) ...[
            const Text('系统浏览器可能需要重新登录校园账号。'),
            TextButton(
              onPressed: _openExternalBrowser,
              child: const Text('用系统浏览器打开'),
            ),
          ],
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final appBar = buildHostNavigationBar(widget.title);
    if (isDesktopWebView) {
      return Scaffold(
        appBar: appBar,
        body: _error == null
            ? const Center(child: CircularProgressIndicator())
            : _errorView(_error!),
      );
    }

    final controller = _controller;
    return Scaffold(
      appBar: appBar,
      // Bottom only: inside a tab the page sits above the tab bar.
      body: SafeArea(
        top: false,
        left: false,
        right: false,
        child: _error != null
            ? _errorView(_error!)
            : controller == null
                ? const Center(child: CircularProgressIndicator())
                : WebViewWidget(controller: controller),
      ),
    );
  }
}
