import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../components/components.dart';
import '../services/auth_service.dart';
import '../services/debug_logger.dart';
import '../services/elrc_client.dart';
import '../services/elrc_directory_cache.dart';
import '../services/elrc_history.dart';
import '../services/elrc_material_source.dart';
import '../services/elrc_media_relay.dart';
import '../services/elrc_study.dart';
import '../services/elrc_timing.dart';
import '../services/service_provider.dart';
import '../services/storage_service.dart';
import '../services/third_party_auth_service.dart';
import '../services/usage_telemetry.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/elrc_directory.dart';
import '../widgets/elrc_history_view.dart';
import '../widgets/elrc_player_route.dart';
import '../widgets/elrc_recordings_toolbar.dart';
import '../widgets/elrc_settings_sheet.dart';
import '../widgets/elrc_study_search.dart';
import '../widgets/page_refresh.dart';
import 'campus_session_handle.dart';
import 'elrc_player_page.dart';
import 'elrc_webview.dart';

enum _LinuxElrcSso { unavailable, ready, inProgress }

class ElrcRecordingsPage extends StatefulWidget {
  const ElrcRecordingsPage({super.key, this.visit, this.resume, this.resumeAccount});
  final ElrcWatch? resume;
  final String? resumeAccount;
  final UsageVisit? visit;

  @override
  State<ElrcRecordingsPage> createState() => _ElrcRecordingsPageState();
}

class _ElrcRecordingsPageState extends State<ElrcRecordingsPage> with WidgetsBindingObserver {
  static final _reviewUri = Uri.parse(
    'https://elrc.shanghaitech.edu.cn/learn/videoreview?type=1',
  );
  static final _loginUri = Uri.https(
    'elrc.shanghaitech.edu.cn',
    '/unifiedlogin/v1/loginmanage/login/direction',
    {'redirect_url': _reviewUri.toString()},
  );

  ElrcDirectoryCache? _directoryCache;
  StorageService? _storage;
  String? _snapshotOwner;
  bool _showingSnapshot = false;
  ElrcHistory? _history;
  ElrcStudyStore? _study;
  final _studyGeneration = ValueNotifier<int>(0);
  late final TpFloatingSearchController _search = TpFloatingSearchController();
  void _resetSource() {
    final history = _history;
    final study = _study;
    if (history == null || study == null || study.source == history.settings.source) return;
    study.source = history.settings.source;
    _studyGeneration.value++;
  }

  void _disconnectStudy() {
    _history?.settings.removeListener(_resetSource);
    _history?.settings.clearCache = null;
    _study?.dispose();
    _study = null;
  }

  void _connectStudy(ElrcHistory history, ElrcClient client) {
    _disconnectStudy();
    final source = ElrcMaterialSource(client);
    final study =
        ElrcStudyStore(account: history.account, fetch: source.fetch, image: client.readSlide)
          ..settings = history.settings
          ..source = history.settings.source;
    _study = study;
    history.settings.addListener(_resetSource);
    history.settings.clearCache = () async {
      await study.clearCache();
      if (identical(_study, study)) _studyGeneration.value++;
    };
  }

  PageRoute<Object?>? _auxiliary;

  Future<T?> _showPrivatePage<T>(WidgetBuilder builder) async {
    if (_auxiliary != null) return null;
    final route = adaptivePageRoute<T>(builder: builder);
    _auxiliary = route;
    try {
      return await Navigator.of(context, rootNavigator: true).push(route);
    } finally {
      if (identical(_auxiliary, route)) _auxiliary = null;
    }
  }

  Future<void> _studySearch() async {
    final store = _study;
    if (store == null || _busy) return;
    final courses = _courses!;
    final result = await _showPrivatePage<(ElrcCourse, ElrcLesson, Duration)>(
      (_) => ElrcStudySearchPage(
        store: store,
        courses: courses,
        selected: _selectedCourse,
        lessons: _lessonsFor,
      ),
    );
    if (result != null && mounted && _study == store && !store.closed) {
      await _openLesson(result.$1, result.$2, result.$3);
    }
  }

  bool _resumed = false;
  final _lessonCache = <String, Future<ElrcCourseLessons>>{};
  ElrcCourse? _selectedCourse;
  WebViewController? _controller;
  ElrcClient? _client;
  late DebugLogger _logger;
  ElrcTiming? _sessionTiming;
  PageRoute<void>? _playerRoute;
  List<ElrcCourse>? _courses;
  UsageVisit? _visit;
  UsageTelemetry? _telemetry;
  bool _backgrounded = false;
  bool _routeVisible = true;
  bool? _visitVisible;
  String? _visibleError;
  String? get _error => _visibleError;
  set _error(String? value) {
    if (value != null) _visit?.recordingError();
    _visibleError = value;
  }

  Uri? _activeUri;
  int _request = 0;
  bool _starting = true;
  bool _busy = false;
  bool _webVisible = false;
  bool _reviewFinished = false;
  Timer? _pageDeadline;
  Timer? _loginRevealTimer;
  bool _sessionReloadRequired = false;
  bool _loginPresented = false;
  bool _linuxLoginOpen = false;
  _LinuxElrcSso _linuxSso = _LinuxElrcSso.unavailable;
  var _expectedMainFrameCancellations = 0;
  ThirdPartyAuthService? _tpAuth;
  AuthService? _auth;
  String? _primaryUserId;
  // The shared web session intentionally treats legacy campus bindings as
  // unbound. Their local history and learning materials still belong to the
  // particular campus account, even while the user is migrating to passkeys.
  String? _bindingOwner;
  String get _currentBinding =>
      elrcAccount(_tpAuth!.campusWebSession.owner, _tpAuth!.idsAccount?.account);
  bool _campusAttempted = false;

  bool get _supportsEmbeddedPlayback => isDesktop() || isApplePlatform() || isAndroid() || isOhos();

  bool get _hasBoundCampusAccount => (_tpAuth?.idsAccount?.account.trim() ?? '').isNotEmpty;
  bool get _expectSilentSso => _hasBoundCampusAccount && !_loginPresented;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final services = ServiceProvider.of(context);
    _logger = services.debugLogger;
    _telemetry = services.telemetry;
    _storage = services.storageService;
    _routeVisible =
        (ModalRoute.isCurrentOf(context) ?? true) && TickerMode.valuesOf(context).enabled;
    _updateVisit();
    if (_tpAuth != null) return;
    WidgetsBinding.instance.addObserver(this);
    _tpAuth = services.thirdPartyAuthService;
    _auth = services.authService;
    _primaryUserId = _auth!.session?.userId;
    _auth!.addListener(_primaryAccountChanged);
    if (!_auth!.isLoggedIn) {
      _starting = false;
      _error = '请先登录 TechPie';
      return;
    }
    _bindingOwner = _currentBinding;
    _tpAuth!.addListener(_bindingChanged);
    if (_supportsEmbeddedPlayback) _startSession();
  }

  bool get _authorized => _auth!.isLoggedIn && _auth!.session?.userId == _primaryUserId;

  void _startSession() {
    final binding = _tpAuth!.idsAccount;
    final boundAccount = binding?.account.trim() ?? '';
    final primaryUserId = _primaryUserId;
    final storage = _storage;
    // Cache snapshots for any determined bound campus identity, strictly
    // isolated by (primaryUserId, bindingAccount). Never cache unbound browsers.
    if (storage != null && primaryUserId != null && boundAccount.isNotEmpty) {
      final account = elrcAccount(primaryUserId, boundAccount);
      _snapshotOwner = account;
      final cache = _directoryCache = ElrcDirectoryCache(storage, account);
      final memory = ElrcSessionMemoryCache.read(storage, account);
      unawaited(_restoreDirectory(cache, account, memoryCourses: memory?.courses));
    }
    unawaited(_prepare());
  }

  Future<void> _restoreDirectory(
    ElrcDirectoryCache cache,
    String account, {
    List<ElrcCourse>? memoryCourses,
  }) async {
    final courses = memoryCourses ?? cache.read();
    if (courses == null) return;
    try {
      final history = await ElrcHistory.open(account);
      if (!mounted ||
          !_authorized ||
          !identical(cache, _directoryCache) ||
          _courses != null ||
          _loginPresented ||
          _webVisible) {
        return;
      }
      setState(() {
        _showingSnapshot = true;
        _history = history;
        _courses = courses;
      });
    } catch (_) {
      // Keep the normal login and live directory load independent of storage.
    }
  }

  void _primaryAccountChanged() {
    if (_authorized || !mounted) return;
    if (_storage case final storage?) ElrcSessionMemoryCache.clear(storage);
    _request++;
    _search.closeFloating(clearQuery: true);
    _search.resetScroll();
    _releaseWebView();
    setState(() {
      _courses = null;
      _selectedCourse = null;
      _starting = false;
      _webVisible = false;
      _error = '请先登录 TechPie';
    });
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void _bindingChanged() {
    final generation = _currentBinding;
    if (generation == _bindingOwner || !mounted) return;
    if (!_authorized) return;
    if (_storage case final storage?) ElrcSessionMemoryCache.clear(storage);
    _bindingOwner = generation;
    _request++;
    _campusAttempted = false;
    _loginPresented = false;
    _linuxSso = _LinuxElrcSso.unavailable;
    _search.closeFloating(clearQuery: true);
    _search.resetScroll();
    _releaseWebView();
    setState(() {
      _courses = null;
      _selectedCourse = null;
      _error = null;
      _busy = false;
      _starting = true;
      _webVisible = false;
    });
    if (_supportsEmbeddedPlayback) _startSession();
  }

  void _releaseWebView() {
    _pageDeadline?.cancel();
    _loginRevealTimer?.cancel();
    _loginRevealTimer = null;
    if (_linuxLoginOpen) unawaited(dismissLinuxElrcLogin());
    // These pages sit above the tab navigator. A campus account change must
    // close them along with any transient dialog sitting on top of them.
    void closePage<T>(PageRoute<T>? route) {
      if (route == null) return;
      scheduleMicrotask(() {
        if (!route.isActive) return;
        while (route.isActive && !route.isCurrent) {
          // Remove transient controls immediately. A reverse animation can
          // leave their owner visible while the new session is initializing.
          Route<dynamic>? overlay;
          route.navigator?.popUntil((top) {
            if (top is PopupRoute) overlay = top;
            return true;
          });
          if (overlay == null) break;
          route.navigator!.removeRoute(overlay!);
        }
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }

    closePage(_playerRoute);
    closePage(_auxiliary);
    _auxiliary = null;
    _directoryCache = null;
    _snapshotOwner = null;
    _showingSnapshot = false;
    _activeUri = null;
    _reviewFinished = false;
    _expectedMainFrameCancellations = 0;
    _sessionReloadRequired = false;
    _lessonCache.clear();
    _disconnectStudy();
    _history = null;
    _client?.dispose();
    _client = null;
    unawaited(disposeElrcWebView(_controller));
    _controller = null;
  }

  Future<void> _writeCampusSession(WebViewController controller) async {
    final owner = _currentBinding;
    try {
      final session = CampusSessionHandle(_tpAuth!, _tpAuth!.idsNode);
      await session.prepare();
      if (isLinux()) {
        bool isCurrent() => mounted && _authorized && _currentBinding == owner;
        final ssoAvailable = await prepareLinuxElrcSession(
          owner: owner,
          cookies: session.cookies,
          isCurrent: isCurrent,
        );
        if (isCurrent()) {
          _linuxSso = ssoAvailable ? _LinuxElrcSso.ready : _LinuxElrcSso.unavailable;
        }
        return;
      }
      if (isDesktopElrcWebView(controller)) {
        prepareWindowsElrcSession(
          controller,
          owner: owner,
          cookies: session.cookies,
          isCurrent: () =>
              mounted &&
              _authorized &&
              _currentBinding == owner &&
              identical(_controller, controller),
        );
        return;
      }
      await _tpAuth!.campusWebSession.clearLocalStorageIfDue(controller);
      final cookieManager = WebViewCookieManager();
      for (final cookie in session.cookies) {
        await cookieManager.setCookie(cookie);
      }
    } catch (error) {
      // A failed reset must not let Linux load the previous account's session.
      if (isLinux()) rethrow;
      _trace('campus session pre-flight failed: ${error.runtimeType}');
    }
  }

  Future<void> _prepare() async {
    final generation = _bindingOwner;
    final controller = createElrcWebViewController();
    _sessionTiming = ElrcStage.session.start(_logger);
    final client = ElrcClient(controller, logger: _logger);
    try {
      await _writeCampusSession(controller);
      await checkElrcWebViewRuntime(controller);
      if (!mounted || !_authorized || generation != _bindingOwner) {
        client.dispose();
        await disposeElrcWebView(controller);
        return;
      }
      _campusAttempted = true;
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await client.initialize();
      await controller.setNavigationDelegate(
        elrcNavigationDelegate(
          controller,
          onNavigationRequest: (request) {
            if (!_authorized || !identical(_controller, controller)) {
              return NavigationDecision.prevent;
            }
            final uri = Uri.tryParse(request.url);
            _trace('navigation request ${_safeUri(uri)}');
            if (request.url == 'about:blank') {
              return NavigationDecision.navigate;
            }
            if (_isHttpElrc(uri)) {
              final target = uri!.replace(scheme: 'https', port: 443);
              _expectedMainFrameCancellations++;
              _trace('upgrade navigation to ${_safeUri(target)}');
              unawaited(controller.loadRequest(target));
              return NavigationDecision.prevent;
            }
            if (_isLogin(uri) && !_campusAttempted && _tpAuth!.hasIdsBinding) {
              _expectedMainFrameCancellations++;
              unawaited(_openLogin());
              return NavigationDecision.prevent;
            }
            if (_isHttpsElrc(uri) || _isLogin(uri)) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
          onPageStarted: (url) {
            if (!identical(_controller, controller)) return;
            _trace('page started ${_safeUri(Uri.tryParse(url))}');
            _activate(url, pageStarted: true);
          },
          onUrlChange: (change) {
            if (!identical(_controller, controller)) return;
            _trace('URL changed ${_safeUri(Uri.tryParse(change.url ?? ''))}');
            _activate(change.url);
          },
          onPageFinished: (url) {
            if (!identical(_controller, controller)) return;
            _trace('page finished ${_safeUri(Uri.tryParse(url))}');
            _navigationFinished(url);
          },
          onWebResourceError: (error) {
            if (identical(_controller, controller)) _webResourceFailed(error);
          },
        ),
      );
      if (!mounted || !_authorized || generation != _bindingOwner) {
        client.dispose();
        await disposeElrcWebView(controller);
        return;
      }
      _controller = controller;
      _client = client;
      setState(() {});
      await _loadPage(controller, _reviewUri);
    } catch (_) {
      client.dispose();
      await disposeElrcWebView(controller);
      if (!mounted || generation != _bindingOwner) return;
      if (identical(_client, client)) {
        _client = null;
        _controller = null;
      }
      setState(() {
        _starting = false;
        _busy = false;
        _webVisible = false;
        _sessionReloadRequired = true;
        _error = 'ELRC 页面加载失败';
      });
    }
  }

  bool _isHttpElrc(Uri? uri) =>
      uri?.scheme == 'http' &&
      uri?.host == 'elrc.shanghaitech.edu.cn' &&
      uri?.port == 80 &&
      uri?.userInfo.isEmpty == true;

  bool _isHttpsElrc(Uri? uri) =>
      uri?.scheme == 'https' &&
      uri?.host == 'elrc.shanghaitech.edu.cn' &&
      uri?.port == 443 &&
      uri?.userInfo.isEmpty == true;

  bool _isReview(Uri? uri) =>
      _isHttpsElrc(uri) &&
      (uri?.path == '/learn/videoreview' || uri?.path == '/learn/videoreview/');

  bool _isAppSide(Uri? uri) =>
      _isHttpsElrc(uri) && (uri?.path == '/appside' || uri?.path == '/appside/');

  bool _isSessionPage(Uri? uri) => _isReview(uri) || _isAppSide(uri);

  bool _isLogin(Uri? uri) =>
      uri?.scheme == 'https' &&
      uri?.host == 'ids.shanghaitech.edu.cn' &&
      uri?.port == 443 &&
      uri?.userInfo.isEmpty == true;

  void _trace(String message) {
    if (kDebugMode) debugPrint('[ELRC] $message');
  }

  String _safeUri(Uri? uri) {
    if (uri == null || uri.host.isEmpty || !(uri.isScheme('https') || uri.isScheme('http'))) {
      return '<no HTTP origin>';
    }
    return uri.origin;
  }

  Future<void> _loadPage(WebViewController controller, Uri uri) async {
    _watchPage(controller);
    try {
      await controller.loadRequest(uri);
    } catch (_) {
      if (identical(_controller, controller)) _pageDeadline?.cancel();
      rethrow;
    }
  }

  void _watchPage(WebViewController controller) {
    _pageDeadline?.cancel();
    _pageDeadline = Timer(const Duration(seconds: 30), () {
      if (mounted && identical(_controller, controller) && !_webVisible) {
        _pageLoadFailed(ElrcConnectionIssue.pageTimeout);
      }
    });
  }

  void _revealInteractiveLogin() {
    _loginRevealTimer?.cancel();
    _loginRevealTimer = null;
    if (!mounted || !_isLogin(_activeUri) || isLinux()) return;
    _search.resetScroll();
    setState(() {
      _webVisible = true;
      _loginPresented = true;
      _starting = false;
      _busy = false;
    });
  }

  void _scheduleInteractiveLoginReveal(Duration delay) {
    _loginRevealTimer?.cancel();
    _loginRevealTimer = Timer(delay, _revealInteractiveLogin);
  }

  void _activate(String? url, {bool pageStarted = false}) {
    final uri = Uri.tryParse(url ?? '');
    if (uri == null) return;
    final wasSessionPage = _isSessionPage(_activeUri);
    _activeUri = uri;
    if (_isSessionPage(uri) && (pageStarted || !wasSessionPage)) {
      _reviewFinished = false;
    }
    if (!mounted) return;

    final login = _isLogin(uri) && !isLinux();
    if (login) {
      // The user may need time to complete interactive sign-in.
      _pageDeadline?.cancel();
      if (_expectSilentSso) {
        // Keep the snapshot/skeleton visible during silent SSO redirects so
        // users do not see an IDS login flash. Reveal only if SSO stalls.
        _scheduleInteractiveLoginReveal(const Duration(seconds: 6));
        return;
      }
      _loginRevealTimer?.cancel();
      _loginRevealTimer = null;
    } else {
      _loginRevealTimer?.cancel();
      _loginRevealTimer = null;
      if (pageStarted && _isSessionPage(uri) && _controller != null) {
        _watchPage(_controller!);
      }
    }
    if (login) _search.resetScroll();
    setState(() {
      _webVisible = login;
      if (login) {
        _loginPresented = true;
        _starting = false;
        _busy = false;
      } else if (_isHttpsElrc(uri)) {
        _starting = _courses == null;
        if (_isSessionPage(uri)) {
          _error = null;
          _sessionReloadRequired = false;
        }
      }
    });
  }

  void _navigationFinished(String url) {
    final uri = Uri.tryParse(url);
    if (_isSessionPage(uri) && _isSessionPage(_activeUri)) {
      if (_reviewFinished) return;
      _reviewFinished = true;
      _pageDeadline?.cancel();
      _loginRevealTimer?.cancel();
      _loginRevealTimer = null;
      _expectedMainFrameCancellations = 0;
      _sessionTiming?.finish();
      _client?.pageReady();
      _study?.pageIssue = null;
      // A background navigation must not replace the store or invalidate
      // the current relay while the player or material search owns it.
      if (_playerRoute != null || _auxiliary != null) return;
      if (mounted) {
        setState(() => _webVisible = false);
        unawaited(_loadCourses());
      }
      return;
    }
    if (_isLogin(uri) && _isLogin(_activeUri) && mounted) {
      _pageDeadline?.cancel();
      if (isLinux()) {
        if (_linuxLoginOpen) return;
        if (!_loginPresented) {
          unawaited(_openLogin());
        } else {
          setState(() {
            _starting = false;
            _sessionReloadRequired = true;
            _error = '请重新登录课程录播';
          });
        }
        return;
      }
      if (_expectSilentSso) {
        // Give JS-based SSO redirects a brief grace window before exposing IDS.
        _scheduleInteractiveLoginReveal(const Duration(milliseconds: 900));
        return;
      }
      _revealInteractiveLogin();
    }
  }

  void _webResourceFailed(WebResourceError error) {
    _trace(
      'resource error main=${error.isForMainFrame} '
      'code=${error.errorCode} type=${error.errorType?.name} '
      '${_safeUri(Uri.tryParse(error.url ?? ''))}',
    );
    if (error.isForMainFrame != true) return;
    final cancelled = error.errorCode == 102 || (isApplePlatform() && error.errorCode == -999);
    if (cancelled && _expectedMainFrameCancellations > 0) {
      _expectedMainFrameCancellations--;
      _trace('ignored expected replacement-navigation cancellation');
      return;
    }
    final timeout = error.errorType == WebResourceErrorType.timeout ||
        (isApplePlatform() && error.errorCode == -1001) ||
        error.errorCode == 408 ||
        error.errorCode == 504;
    _pageLoadFailed(timeout ? ElrcConnectionIssue.pageTimeout : ElrcConnectionIssue.page);
  }

  void _pageLoadFailed(ElrcConnectionIssue issue) {
    if (!mounted) return;
    _pageDeadline?.cancel();
    _reviewFinished = false;
    final notify = _study?.pageIssue == null &&
        (_playerRoute?.isCurrent == true || _auxiliary?.isCurrent == true);
    _sessionTiming?.finish(failed: true);
    _client?.pageFailed(issue);
    _study?.pageIssue = issue;
    setState(() {
      _starting = false;
      _busy = false;
      _sessionReloadRequired = true;
      _error = issue.message;
      _webVisible = false;
    });
    if (notify) {
      showAdaptiveFeedback(
        context: context,
        message: issue.guidance,
        style: AdaptiveFeedbackStyle.error,
      );
    }
  }

  Future<void> _reloadReview() async {
    final controller = _controller;
    if (controller == null) {
      await _prepare();
      return;
    }
    final request = ++_request;
    _reviewFinished = false;
    _search.resetScroll();
    setState(() {
      _courses = null;
      _selectedCourse = null;
      _error = null;
      _starting = true;
      _busy = false;
      _webVisible = false;
      _sessionReloadRequired = false;
    });
    try {
      await _loadPage(controller, _reviewUri);
    } catch (_) {
      if (!mounted || !_authorized || request != _request) return;
      _pageLoadFailed(ElrcConnectionIssue.page);
    }
  }

  Future<void> _openLogin() async {
    if (_linuxLoginOpen) return;
    final controller = _controller;
    if (controller == null) {
      if (_starting || !_authorized) return;
      setState(() {
        _starting = true;
        _error = null;
      });
      await _prepare();
      return;
    }
    final silentSso = _linuxSso == _LinuxElrcSso.ready && !_isLogin(_activeUri);
    _linuxSso = silentSso ? _LinuxElrcSso.inProgress : _LinuxElrcSso.unavailable;
    _reviewFinished = false;
    _search.resetScroll();
    setState(() {
      if (!silentSso) _loginPresented = true;
      _linuxLoginOpen = isLinux() && !silentSso;
      _error = null;
      _starting = true;
      _busy = false;
      _webVisible = false;
      _sessionReloadRequired = true;
    });
    _trace('opening fixed ELRC login entry');
    final request = ++_request;
    try {
      if (!_campusAttempted) {
        _campusAttempted = true;
        await _writeCampusSession(controller);
        _trace('IDS cookie written; awaiting official SSO');
      }
      if (!mounted || request != _request) return;
      if (_linuxLoginOpen) {
        final signedIn = await openLinuxElrcLogin(_loginUri);
        if (!mounted || request != _request) return;
        if (signedIn) {
          await _reloadReview();
        } else {
          setState(() {
            _starting = false;
            _error = '已取消课程录播登录';
          });
        }
      } else {
        await _loadPage(controller, _loginUri);
      }
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _starting = false;
        _error = 'ELRC 登录页面加载失败';
      });
    } finally {
      _linuxLoginOpen = false;
    }
  }

  Future<void> _loadCourses({bool freshLessons = false}) async {
    final client = _client;
    if (client == null || _busy || !_isSessionPage(_activeUri)) return;
    final request = ++_request;
    _trace('course request started from ${_safeUri(_activeUri)}');
    setState(() {
      _busy = true;
      _starting = false;
      _error = null;
      _sessionReloadRequired = false;
    });
    try {
      final courses = await client.courses();
      if (!mounted || request != _request) return;
      _trace('course request completed with ${courses.length} courses');
      if (_linuxSso == _LinuxElrcSso.inProgress) {
        _linuxSso = _LinuxElrcSso.unavailable;
        _loginPresented = true;
      }
      final storage = _storage;
      final snapshotOwner = _snapshotOwner;
      if (courses.isEmpty) {
        // An empty result can be a signed-out response. Never leave the
        // previous directory visible behind a sign-in challenge.
        _search.resetScroll();
        unawaited(_directoryCache?.replace(const []));
        if (storage != null && snapshotOwner != null) {
          ElrcSessionMemoryCache.remove(storage, snapshotOwner);
        }
        if (_showingSnapshot) {
          setState(() {
            _courses = null;
            _showingSnapshot = false;
            _selectedCourse = null;
          });
        }
      }
      if (courses.isEmpty && !_loginPresented) {
        _trace('empty initial course list; opening login');
        await _openLogin();
        return;
      }
      final history =
          await ElrcHistory.open(elrcAccount(_primaryUserId!, _tpAuth!.idsAccount?.account));
      if (!mounted || request != _request) return;
      _connectStudy(history, client);
      if (courses.isNotEmpty) {
        unawaited(_directoryCache?.replace(courses));
        if (storage != null && snapshotOwner != null) {
          ElrcSessionMemoryCache.saveCourses(
            storage,
            snapshotOwner,
            courses,
            keepLessons: !freshLessons,
          );
        }
      }
      final cachedLessons = !freshLessons && storage != null && snapshotOwner != null
          ? ElrcSessionMemoryCache.read(storage, snapshotOwner)?.lessons
          : null;
      final selected = _selectedCourse;
      setState(() {
        _showingSnapshot = false;
        _lessonCache.clear();
        if (cachedLessons != null) {
          for (final entry in cachedLessons.entries) {
            _lessonCache[entry.key] = Future<ElrcCourseLessons>.value(entry.value);
          }
        }
        _history = history;
        _courses = courses;
        if (courses.isNotEmpty) _visit?.recordingReady();
        _selectedCourse = selected == null
            ? null
            : courses.where((c) => courseKey(c) == courseKey(selected)).firstOrNull;
      });
      if (!_resumed && widget.resumeAccount == history.account && widget.resume != null) {
        _resumed = true;
        scheduleMicrotask(() => _resume(widget.resume!));
      }
    } on ElrcException catch (error) {
      if (!mounted || request != _request) return;
      _trace('course request failed; needsLogin=${error.needsLogin}');
      if (error.needsLogin && (!isLinux() || !_loginPresented)) {
        await _openLogin();
        return;
      }
      setState(() {
        _error = error.message;
        _sessionReloadRequired = error.needsLogin || error.issue?.needsPageReload == true;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() => _error = '课程列表加载失败');
    } finally {
      if (mounted && request == _request) setState(() => _busy = false);
    }
  }

  Future<ElrcCourseLessons> _lessonsFor(ElrcCourse course) {
    final key = courseKey(course);
    final client = _client;
    final history = _history;
    final courses = _courses;
    final storage = _storage;
    final snapshotOwner = _snapshotOwner;
    if (_showingSnapshot || client == null || history == null || courses == null) {
      return Future.error(const ElrcException('请重新登录课程录播', needsLogin: true));
    }
    return _lessonCache.putIfAbsent(key, () async {
      try {
        final rows = await client.lessons(course);
        if (!mounted || !identical(client, _client) || !identical(courses, _courses)) {
          throw const ElrcException('录播会话已结束');
        }
        final catalogue = history.catalogue(course, rows);
        if (storage != null && snapshotOwner != null) {
          ElrcSessionMemoryCache.saveLesson(storage, snapshotOwner, key, catalogue);
        }
        return catalogue;
      } catch (_) {
        if (identical(client, _client) && identical(courses, _courses)) {
          unawaited(_lessonCache.remove(key));
        }
        rethrow;
      }
    });
  }

  Future<void> _resume(ElrcRecordingRef w) async {
    if (!mounted || _showingSnapshot || _busy || !_authorized) return;
    final request = ++_request;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final course = _courses?.where((c) => courseKey(c) == w.course).firstOrNull;
      if (course == null) throw const ElrcException('该课程已不在当前账号的课程列表中');
      final list = await _lessonsFor(course);
      if (!mounted || request != _request) return;
      final l = list.byId[w.id];
      if (l == null) throw const ElrcException('该课次已不在当前课程列表中');
      _busy = false;
      await _openLesson(course, l, null);
    } catch (e) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = e is ElrcException ? e.message : '无法加载观看记录，请稍后重试';
        _sessionReloadRequired = e is ElrcException && e.needsLogin;
      });
    } finally {
      if (mounted && request == _request) setState(() => _busy = false);
    }
  }

  Future<void> _showHistory() async {
    final h = _history;
    if (h == null || _busy) return;
    final allowed = _courses!.map(courseKey).toSet();
    final entry = await _showPrivatePage<ElrcWatch>(
      (_) => ElrcHistoryView(history: h, allowed: allowed),
    );
    if (mounted && entry != null && identical(h, _history)) await _resume(entry);
  }

  Future<void> _showFavorites() async {
    final history = _history;
    if (history == null || _busy || _courses == null) return;
    final courses = {for (final course in _courses!) courseKey(course): course};
    final study = _study;
    // Summaries belong to the study cache and its selected camera. Resolve
    // them lazily rather than copying private study text into preferences.
    Future<String?> summary(ElrcFavorite item) async {
      final course = courses[item.course];
      if (course == null || study == null || study.closed || !identical(_study, study)) return null;
      final lesson = (await _lessonsFor(course)).byId[item.id];
      if (lesson == null || study.closed || !identical(_study, study)) return null;
      await study.preload(course, lesson);
      return study.summary(course, lesson);
    }

    final item = await _showPrivatePage<ElrcFavorite>(
      (_) => ElrcFavoritesView(history: history, allowed: courses.keys.toSet(), summary: summary),
    );
    if (mounted && item != null && identical(history, _history)) await _resume(item);
  }

  Future<void> _showSettings() async {
    final settings = _history?.settings;
    if (settings == null) return;
    await showElrcSettings(context, settings);
  }

  Future<ElrcMediaRelay> _relay(
    ElrcClient client,
    ElrcCourse course,
    ElrcLesson lesson, {
    required bool Function() isActive,
  }) async {
    final sources = await client.sources(course, lesson, isActive: isActive);
    if (!mounted || !identical(client, _client) || !isActive()) {
      throw const ElrcException('录播会话已结束');
    }
    return ElrcMediaRelay.start(
      logger: _logger,
      sources: sources,
      referer: course.referer,
      cookiesForUrl: (uri) => elrcCookiesForUrl(client.webView, uri),
    );
  }

  Future<void> _openLesson(ElrcCourse course, ElrcLesson lesson, Duration? target) async {
    final client = _client;
    final history = _history;
    final courses = _courses;
    if (_showingSnapshot ||
        history == null ||
        client == null ||
        courses == null ||
        _busy ||
        _playerRoute != null) {
      return;
    }
    final request = ++_request;
    setState(() {
      _selectedCourse = course;
      _busy = true;
      _error = null;
      _sessionReloadRequired = false;
    });
    ElrcMediaRelay? relay;
    PageRoute<void>? playerRoute;
    final logger = _logger;
    final current = ValueNotifier<Widget?>(null);
    final switching = ValueNotifier<bool>(false);
    var closed = false, relogin = false;
    bool valid() =>
        !closed && !relogin && mounted && request == _request && playerRoute?.isActive == true;
    void requestLogin() {
      final route = playerRoute;
      if (!valid() || route == null || !route.isActive) return;
      final navigator = route.navigator!;
      navigator.popUntil((top) => top == route || top is! PopupRoute);
      if (!route.isCurrent) return;
      relogin = true;
      navigator.pop();
    }

    late final ElrcOpenLesson switchLesson;
    Widget player(
      ElrcCourse c,
      ElrcLesson l,
      Duration? offset,
      ElrcMediaRelay media,
      ElrcTiming? opening,
    ) {
      final id = lessonKey(c, l);
      return ElrcPlayerPage(
        key: ValueKey(id),
        session: history.start(c, l, target: offset),
        study: _study,
        settings: history.settings,
        course: c,
        lesson: l,
        onRelogin: requestLogin,
        directory: ElrcDirectory(
          login: requestLogin,
          materials: _study,
          summary: _study?.summary,
          preload: _study?.preload,
          generation: _studyGeneration,
          compact: true,
          initial: c,
          active: id,
          courses: courses,
          history: history,
          lessons: _lessonsFor,
          open: switchLesson,
        ),
        logger: logger,
        opening: opening,
        takeFailureStatus: media.takeFailureStatus,
        onPlaybackError: () => _visit?.recordingError(),
        courseName: c.name,
        lessonTitle: elrcDate(l),
        sources: media.sources,
      );
    }

    var playing = lessonKey(course, lesson);
    switchLesson = (nextCourse, nextLesson, position) async {
      final id = lessonKey(nextCourse, nextLesson);
      if (!valid() || switching.value || playing == id || playerRoute?.isCurrent != true) return;
      switching.value = true;
      final opening = ElrcStage.ready.start(logger);
      ElrcMediaRelay? next;
      try {
        // Keep the previous recording running until a new source is available.
        next = await _relay(client, nextCourse, nextLesson, isActive: valid);
        if (!valid() || playerRoute?.isCurrent != true) return;
        final previous = relay;
        current.value = null;
        // Native window and input channels are owned by a single player.
        await WidgetsBinding.instance.endOfFrame;
        if (!valid() || playerRoute?.isActive != true) return;
        current.value = player(nextCourse, nextLesson, position, next, opening);
        playing = id;
        _selectedCourse = nextCourse;
        relay = next;
        next = null;
        await previous?.close();
      } catch (_) {
        if (mounted && valid()) {
          logger.log(method: 'PLAYER', operation: '切换课次', tag: 'ELRC', error: '录播切换失败');
          showAdaptiveFeedback(
            context: context,
            message: '无法切换课次，请稍后重试',
            style: AdaptiveFeedbackStyle.error,
          );
        }
      } finally {
        if (valid()) switching.value = false;
        await next?.close();
      }
    };

    // The route owns loading as well as playback. Popping it must finish the
    // interaction immediately, even if a WebView request is still pending.
    Future<void> loadInitial(PageRoute<void> route) async {
      final opening = ElrcStage.ready.start(logger);
      ElrcMediaRelay? initial;
      try {
        initial = await _relay(client, course, lesson, isActive: valid);
        if (!valid()) return;
        current.value = player(course, lesson, target, initial, opening);
        relay = initial;
        initial = null;
        setState(() => _busy = false);
      } catch (error) {
        if (!valid()) return;
        final failure = error is ElrcException ? error : null;
        logger.log(
          method: 'PLAYER',
          operation: '打开录播',
          tag: 'ELRC',
          error: failure == null ? '播放失败' : '获取视频信息失败',
        );
        setState(() {
          final message = failure?.message ?? '打开录播失败，请重试。';
          _error = '$message\n${ElrcPlayerPage.diagnosticHint}';
          _sessionReloadRequired = _sessionReloadRequired || (failure?.needsLogin ?? false);
        });
        route.navigator!.removeRoute(route);
      } finally {
        await initial?.close();
      }
    }

    try {
      final route = elrcPlayerRoute<void>(
        builder: (_) => Stack(
          fit: StackFit.expand,
          children: [
            ValueListenableBuilder<Widget?>(
              valueListenable: current,
              builder: (context, body, _) {
                if (body != null) return body;
                if (switching.value) return const ColoredBox(color: Colors.black);
                return Scaffold(
                  body: SafeArea(
                    child: Center(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const TpCircularProgress(label: '正在获取视频信息'),
                            const SizedBox(height: TpTokens.space4),
                            TpButton(
                              label: '取消加载',
                              variant: TpButtonVariant.text,
                              onPressed: () {
                                if (playerRoute?.isCurrent == true) Navigator.of(context).pop();
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            ValueListenableBuilder<bool>(
              valueListenable: switching,
              builder: (_, active, __) => active
                  ? const Align(alignment: Alignment.topCenter, child: TpProgressBar())
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      );
      playerRoute = route;
      _playerRoute = route;
      final popped = Navigator.of(context, rootNavigator: true).push(route);
      unawaited(loadInitial(route));
      await popped;
      closed = true;
      await route.completed;
    } finally {
      closed = true;
      current.dispose();
      switching.dispose();
      await relay?.close();
      if (identical(_playerRoute, playerRoute)) _playerRoute = null;
      if (mounted && request == _request) setState(() => _busy = false);
      if (relogin && mounted && request == _request && _authorized) await _openLogin();
    }
  }

  Future<void> _refreshCourses() async {
    if (_busy || _starting || !_authorized) return;
    if (_sessionReloadRequired) return _openLogin();
    if (_courses == null) return _reloadReview();
    if (_reviewFinished) await _loadCourses(freshLessons: true);
  }

  void _retryCourses() => unawaited(_refreshCourses());

  Widget _stateCard(Widget card) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(TpTokens.pageHorizontalPadding),
          child: TpPageBody(child: card),
        ),
      );

  Widget _errorCard({bool compact = false, bool windowsFallback = false}) => TpStateCard.error(
        title: _error ?? '课程列表加载失败',
        compact: compact,
        message: windowsFallback ? '请检查 WebView2 运行时，或通过浏览器观看录播。' : null,
        primaryActionLabel: compact ? '重试加载' : '重新加载',
        onPrimaryAction: _busy ? null : _retryCourses,
        secondaryActionLabel: _authorized && !windowsFallback ? '重新登录' : null,
        secondaryActionIcon: TpIcons.login,
        secondaryActionSfSymbol: 'person.crop.circle',
        onSecondaryAction: _busy ? null : _openLogin,
        footer: windowsFallback
            ? TpButton(
                variant: TpButtonVariant.text,
                onPressed: _openInBrowser,
                icon: TpIcons.externalLink,
                label: '前往课程录播网站',
              )
            : null,
      );

  Future<void> _openInBrowser() async {
    try {
      if (await launchUrl(_reviewUri, mode: LaunchMode.externalApplication)) return;
    } on Exception catch (error) {
      _trace('could not launch the browser: ${error.runtimeType}');
    }
    if (!mounted) return;
    showAdaptiveFeedback(
      context: context,
      message: '无法启动浏览器，请重试',
      style: AdaptiveFeedbackStyle.error,
    );
  }

  Widget _content() {
    if (!_supportsEmbeddedPlayback) {
      return _stateCard(
        const TpStateCard.empty(
          icon: TpIcons.recordings,
          title: '当前平台暂不支持课程录播',
        ),
      );
    }
    if (_error != null && _courses == null && !_webVisible) {
      final windowsFallback = _authorized && _controller == null && usesWindowsWebView2();
      return _stateCard(_errorCard(windowsFallback: windowsFallback));
    }
    final loading = (_starting || _busy) && _courses == null;
    return TpSkeletonTransition(
      // Never cross-fade the previous account's courses into a new session.
      key: ValueKey(_bindingOwner),
      loading: loading,
      semanticLabel: _linuxLoginOpen ? '请在登录窗口完成校园认证' : '正在连接课程录播…',
      skeleton: ElrcDirectorySkeleton(loginOpen: _linuxLoginOpen),
      child: loading ? const SizedBox.shrink() : _directory(),
    );
  }

  Widget _directory() {
    final courses = _courses;
    if (courses == null) return _stateCard(_errorCard());
    if (courses.isEmpty) {
      return _stateCard(
        TpStateCard.empty(
          icon: TpIcons.recordings,
          title: '当前账号暂无课程录播',
          message: '如果切换过校园账号或登录已失效，请刷新列表或重新登录。',
          primaryActionLabel: '刷新列表',
          onPrimaryAction: _busy ? null : _retryCourses,
          secondaryActionLabel: '重新登录',
          secondaryActionIcon: TpIcons.login,
          secondaryActionSfSymbol: 'person.crop.circle',
          onSecondaryAction: _openLogin,
        ),
      );
    }

    return Column(
      children: [
        if (_error != null)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .4),
            child: _stateCard(_errorCard(compact: true)),
          ),
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1440),
              child: PageRefreshIndicator(
                onRefresh: _refreshCourses,
                // Suppress deferred row requests as soon as playback opens,
                // including the transition before the root route is opaque.
                child: TickerMode(
                  enabled: _playerRoute == null && !_backgrounded && _routeVisible,
                  child: ElrcDirectory(
                    materials: _study,
                    summary: _study?.summary,
                    preload: _study?.preload,
                    generation: _studyGeneration,
                    key: ValueKey(_bindingOwner),
                    connected: !_showingSnapshot,
                    courses: courses,
                    history: _history!,
                    lessons: _lessonsFor,
                    open: _openLesson,
                    resume: _resume,
                    initial: _selectedCourse,
                    onSelected: (c) => _selectedCourse = c,
                    login: _openLogin,
                    floatingSearch: _search,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _updateVisit() {
    final visible = (_routeVisible || _playerRoute != null) && !_backgrounded;
    if (visible == _visitVisible) return;
    final first = _visitVisible == null;
    _visitVisible = visible;
    if (first) _visit = widget.visit;
    if (visible) {
      _visit ??= _telemetry?.beginRecording();
      if (!_showingSnapshot && _courses?.isNotEmpty == true) _visit?.recordingReady();
      if (_error != null) _visit?.recordingError();
    } else {
      _visit?.recordingExit();
      _visit = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    final backgrounded = state != AppLifecycleState.resumed;
    if (!mounted || _backgrounded == backgrounded) return;
    setState(() => _backgrounded = backgrounded);
    _updateVisit();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _visit?.recordingExit();
    _auth?.removeListener(_primaryAccountChanged);
    _request++;
    _tpAuth?.removeListener(_bindingChanged);
    _releaseWebView();
    _search.dispose();
    _studyGeneration.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final title = _webVisible ? '登录课程录播' : '课程录播';
    final ready = _history != null && !_webVisible && !_starting && !_showingSnapshot;
    final history = _history;
    PreferredSizeWidget toolbar() => elrcRecordingsToolbar(
          context,
          title: title,
          ready: ready && _courses != null,
          busy: _busy || (_showingSnapshot && _error == null),
          onStudy: _studySearch,
          onFavorites: _showFavorites,
          favoriteCount: history?.favoriteCount ?? 0,
          onHistory: _showHistory,
          onSettings: _showSettings,
          onRefresh: _supportsEmbeddedPlayback && !_webVisible && !_starting ? _retryCourses : null,
          search: _search,
        );
    // Pass the actual navigation bar to the scaffold so the native iOS
    // coordinator can recognize it. Keep the authenticated WebView mounted.
    return ListenableBuilder(
      listenable: Listenable.merge([history, _search]),
      builder: (_, child) => AdaptiveNavigationScaffold(
        backgroundColor: colors.canvas,
        extendBodyBehindAppBar: AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
        insetBodyTop: true,
        appBar: toolbar(),
        body: child!,
      ),
      child: SafeArea(
        top: false,
        bottom: false,
        child: Stack(
          children: [
            if (_controller case final controller?)
              Positioned.fill(
                // Keep WKWebView attached behind the opaque directory on both
                // Apple platforms while the authenticated bridge is in use.
                child: Offstage(
                  offstage: !_webVisible && !isApplePlatform(),
                  child: ExcludeFocus(
                    excluding: !_webVisible,
                    child: IgnorePointer(
                      ignoring: !_webVisible,
                      child: ExcludeSemantics(
                        excluding: !_webVisible,
                        child: buildElrcWebView(controller),
                      ),
                    ),
                  ),
                ),
              ),
            if (!_webVisible || _controller == null)
              Positioned.fill(
                child: ColoredBox(color: colors.canvas, child: _content()),
              ),
            if ((_busy || (_showingSnapshot && _error == null)) && _courses != null && !_webVisible)
              const Align(
                alignment: Alignment.topCenter,
                child: TpProgressBar(),
              ),
          ],
        ),
      ),
    );
  }
}
