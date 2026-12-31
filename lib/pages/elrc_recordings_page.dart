import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../components/components.dart';
import '../services/auth_service.dart';
import '../services/elrc_client.dart';
import '../services/elrc_media_relay.dart';
import '../services/service_provider.dart';
import '../services/third_party_auth_service.dart';
import '../services/usage_telemetry.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import '../widgets/adaptive_button.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import '../widgets/page_refresh.dart';
import 'campus_session_handle.dart';
import 'elrc_player_page.dart';
import 'elrc_webview.dart';

enum _LinuxElrcSso { unavailable, ready, inProgress }

class ElrcRecordingsPage extends StatefulWidget {
  const ElrcRecordingsPage({super.key, this.visit});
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

  final _searchCtrl = TextEditingController();
  WebViewController? _controller;
  ElrcClient? _client;
  PageRoute<void>? _playerRoute;
  List<ElrcCourse>? _courses;
  ElrcCourse? _selectedCourse;
  List<ElrcLesson>? _lessons;
  String _searchQuery = '';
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
  bool _sessionReloadRequired = false;
  bool _loginPresented = false;
  bool _linuxLoginOpen = false;
  _LinuxElrcSso _linuxSso = _LinuxElrcSso.unavailable;
  var _expectedMainFrameCancellations = 0;
  ThirdPartyAuthService? _tpAuth;
  AuthService? _auth;
  String? _primaryUserId;
  String? _bindingOwner;
  bool _campusAttempted = false;

  bool get _supportsEmbeddedPlayback =>
      isDesktop() || isApplePlatform() || isAndroid() || isOhos();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final services = ServiceProvider.of(context);
    _telemetry = services.telemetry;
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
    _bindingOwner = _tpAuth!.campusWebSession.owner;
    _tpAuth!.addListener(_bindingChanged);
    if (_supportsEmbeddedPlayback) unawaited(_prepare());
  }

  bool get _authorized =>
      _auth!.isLoggedIn && _auth!.session?.userId == _primaryUserId;

  void _primaryAccountChanged() {
    if (_authorized || !mounted) return;
    _request++;
    _releaseWebView();
    setState(() {
      _courses = null;
      _lessons = null;
      _selectedCourse = null;
      _starting = false;
      _webVisible = false;
      _error = '请先登录 TechPie';
    });
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void _bindingChanged() {
    final generation = _tpAuth!.campusWebSession.owner;
    if (generation == _bindingOwner || !mounted) return;
    _bindingOwner = generation;
    _request++;
    _campusAttempted = false;
    _loginPresented = false;
    _linuxSso = _LinuxElrcSso.unavailable;
    _releaseWebView();
    setState(() {
      _courses = null;
      _lessons = null;
      _selectedCourse = null;
      _busy = false;
      _starting = true;
      _webVisible = false;
    });
    if (_supportsEmbeddedPlayback) unawaited(_prepare());
  }

  void _releaseWebView() {
    if (_linuxLoginOpen) unawaited(dismissLinuxElrcLogin());
    if (_playerRoute case final route?) {
      // The player is pushed above the tabs and can outlive this page.
      scheduleMicrotask(() {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
    _client?.dispose();
    _client = null;
    unawaited(disposeElrcWebView(_controller));
    _controller = null;
  }

  Future<void> _writeCampusSession(WebViewController controller) async {
    final owner = _tpAuth!.campusWebSession.owner;
    try {
      final session = CampusSessionHandle(_tpAuth!, _tpAuth!.idsNode);
      await session.prepare();
      if (isLinux()) {
        bool isCurrent() =>
            mounted && _authorized && _tpAuth!.campusWebSession.owner == owner;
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
              _tpAuth!.campusWebSession.owner == owner &&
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
    final client = ElrcClient(controller);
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
      await controller.loadRequest(_reviewUri);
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
      _isHttpsElrc(uri) &&
      (uri?.path == '/appside' || uri?.path == '/appside/');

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
      if (mounted) {
        setState(() => _webVisible = false);
        unawaited(_loadCourses());
      }
      return;
    }
    if (_isLogin(uri) && _isLogin(_activeUri) && mounted) {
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
      setState(() {
        _starting = false;
        _webVisible = true;
      });
    }
  }

  void _webResourceFailed(WebResourceError error) {
    _trace(
      'resource error main=${error.isForMainFrame} '
      'code=${error.errorCode} type=${error.errorType?.name} '
      '${_safeUri(Uri.tryParse(error.url ?? ''))}',
    );
    if (error.isForMainFrame != true) return;
    if (error.errorCode == 102 && _expectedMainFrameCancellations > 0) {
      _expectedMainFrameCancellations--;
      _trace('ignored expected replacement-navigation cancellation');
      return;
    }
    _pageLoadFailed();
  }

  void _pageLoadFailed() {
    if (!mounted) return;
    setState(() {
      _starting = false;
      _busy = false;
      _sessionReloadRequired = true;
      _error = 'ELRC 页面加载失败';
      if (!_isLogin(_activeUri)) _webVisible = false;
    });
  }

  Future<void> _reloadReview() async {
    final controller = _controller;
    if (controller == null) {
      await _prepare();
      return;
    }
    final request = ++_request;
    _reviewFinished = false;
    setState(() {
      _courses = null;
      _selectedCourse = null;
      _lessons = null;
      _error = null;
      _starting = true;
      _busy = false;
      _webVisible = false;
      _sessionReloadRequired = false;
    });
    try {
      await controller.loadRequest(_reviewUri);
    } catch (_) {
      if (!mounted || !_authorized || request != _request) return;
      setState(() {
        _starting = false;
        _sessionReloadRequired = true;
        _error = 'ELRC 页面加载失败';
      });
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
        await controller.loadRequest(_loginUri);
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

  Future<void> _loadCourses() async {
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
      if (courses.isEmpty && !_loginPresented) {
        _trace('empty initial course list; opening login');
        await _openLogin();
        return;
      }
      setState(() {
        _courses = courses;
        if (courses.isNotEmpty) _visit?.recordingReady();
        _selectedCourse = null;
        _lessons = null;
      });
    } on ElrcException catch (error) {
      if (!mounted || request != _request) return;
      _trace('course request failed; needsLogin=${error.needsLogin}');
      if (error.needsLogin && (!isLinux() || !_loginPresented)) {
        await _openLogin();
        return;
      }
      setState(() {
        _error = error.message;
        _sessionReloadRequired = error.needsLogin;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() => _error = '课程列表加载失败');
    } finally {
      if (mounted && request == _request) setState(() => _busy = false);
    }
  }

  Future<void> _loadLessons(ElrcCourse course) async {
    final client = _client;
    if (client == null || _busy || !_isSessionPage(_activeUri)) return;
    final request = ++_request;
    setState(() {
      _selectedCourse = course;
      _lessons = null;
      _error = null;
      _busy = true;
      _sessionReloadRequired = false;
    });
    try {
      final lessons = await client.lessons(course);
      if (!mounted || request != _request) return;
      setState(() => _lessons = lessons);
    } on ElrcException catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = error.message;
        _sessionReloadRequired = error.needsLogin;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() => _error = '录播课次加载失败');
    } finally {
      if (mounted && request == _request) setState(() => _busy = false);
    }
  }

  Future<void> _openLesson(ElrcLesson lesson) async {
    final course = _selectedCourse;
    final client = _client;
    if (course == null || client == null || _busy || _playerRoute != null) return;
    final request = ++_request;
    setState(() {
      _busy = true;
      _error = null;
      _sessionReloadRequired = false;
    });
    ElrcMediaRelay? relay;
    PageRoute<void>? playerRoute;
    final logger = ServiceProvider.of(context).debugLogger;
    var stage = '获取播放地址';
    try {
      final sources = await client.sources(course, lesson);
      if (!mounted || request != _request) return;
      stage = '启动视频转发';
      relay = await ElrcMediaRelay.start(
        sources: sources,
        referer: course.referer,
        cookiesForUrl: (uri) => elrcCookiesForUrl(client.webView, uri),
      );
      if (!mounted || request != _request) return;
      final playbackSources = relay.sources;
      final takeFailureStatus = relay.takeFailureStatus;
      stage = '打开播放器';
      setState(() => _busy = false);
      // The player covers the tab bar but belongs to the same recording visit.
      final route = adaptivePageRoute<void>(
        builder: (_) => ElrcPlayerPage(
          logger: logger,
          takeFailureStatus: takeFailureStatus,
          onPlaybackError: () => _visit?.recordingError(),
          courseName: course.name,
          lessonTitle: lesson.title,
          sources: playbackSources,
        ),
      );
      playerRoute = route;
      _playerRoute = route;
      unawaited(Navigator.of(context, rootNavigator: true).push(route));
      await route.completed;
    } on ElrcException catch (error) {
      if (!mounted || request != _request) return;
      logger.log(method: 'PLAYER', operation: stage, tag: 'ELRC', error: '获取视频信息失败');
      setState(() {
        _error = '${error.message}\n${ElrcPlayerPage.diagnosticHint}';
        _sessionReloadRequired = error.needsLogin;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      logger.log(method: 'PLAYER', operation: stage, tag: 'ELRC', error: '$stage失败');
      setState(() => _error = '$stage失败，请重试。\n${ElrcPlayerPage.diagnosticHint}');
    } finally {
      await relay?.close();
      if (identical(_playerRoute, playerRoute)) _playerRoute = null;
      if (mounted && request == _request) setState(() => _busy = false);
    }
  }

  void _showCourses() {
    if (_busy) return;
    setState(() {
      _selectedCourse = null;
      _lessons = null;
      _error = null;
      _sessionReloadRequired = false;
    });
  }

  Future<void> _refreshCourses() => _sessionReloadRequired
      ? _openLogin()
      : _courses == null
          ? _reloadReview()
          : _loadCourses();

  Future<void> _refreshLessons(ElrcCourse course) =>
      _sessionReloadRequired ? _openLogin() : _loadLessons(course);

  void _retryCourses() {
    unawaited(_refreshCourses());
  }

  void _retryLessons(ElrcCourse course) {
    unawaited(_refreshLessons(course));
  }

  String _courseSubtitle(ElrcCourse course) {
    final descriptionParts = [
      for (final raw in course.description.split('·'))
        if (raw.trim().isNotEmpty) raw.trim(),
    ];
    final seen = <String>{};
    final parts = <String>[];
    void addUnique(String? value) {
      final trimmed = value?.trim() ?? '';
      if (trimmed.isEmpty || !seen.add(trimmed)) return;
      parts.add(trimmed);
    }

    addUnique(course.courseNo);
    for (final part in descriptionParts) {
      addUnique(part);
    }
    final year = course.schoolYear?.trim() ?? '';
    final sem = course.semester?.trim() ?? '';
    final hasYearInDesc = year.isNotEmpty &&
        descriptionParts.any((part) => part.contains(year));
    if (!hasYearInDesc) {
      if (year.isNotEmpty) addUnique(year);
      if (sem.isNotEmpty) addUnique(sem);
    }
    return parts.join(' · ');
  }

  Widget _coursesLoadingSkeleton(TpColors colors) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontalPadding = math.max(
          TpTokens.pageHorizontalPadding,
          (constraints.maxWidth - TpTokens.singleColumnMaxWidth) / 2,
        );
        return ListView(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            TpTokens.space3,
            horizontalPadding,
            AppShellMetrics.bottomContentPaddingOf(context),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: TpTokens.space3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '正在连接课程录播…',
                    style: TpTypography.cardTitle(colors),
                  ),
                  const SizedBox(height: TpTokens.space1),
                  Text(
                    _linuxLoginOpen
                        ? '请在登录窗口完成校园认证'
                        : '正在自动同步校园认证会话',
                    style: TpTypography.itemMeta(colors),
                  ),
                ],
              ),
            ),
            const ExcludeSemantics(
              child: _ElrcCoursesGroupSkeleton(),
            ),
          ],
        );
      },
    );
  }

  Widget _lessonsLoadingSkeleton(TpColors colors, ElrcCourse course) {
    final meta = _courseSubtitle(course);
    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontalPadding = math.max(
          TpTokens.pageHorizontalPadding,
          (constraints.maxWidth - TpTokens.singleColumnMaxWidth) / 2,
        );
        return TpSkeletonScope(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              TpTokens.space3,
              horizontalPadding,
              AppShellMetrics.bottomContentPaddingOf(context),
            ),
            children: [
              TpCard(
                padding: const EdgeInsets.all(TpTokens.space4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            course.name,
                            style: TpTypography.cardTitle(colors)
                                .copyWith(fontSize: 17),
                          ),
                        ),
                        const SizedBox(width: TpTokens.space2),
                        const ExcludeSemantics(
                          child: TpSkeleton.pill(width: 68, height: 22),
                        ),
                      ],
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: TpTokens.space2),
                      Text(meta, style: TpTypography.itemMeta(colors)),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: TpTokens.sectionGap),
              Semantics(
                label: '正在加载录播课次',
                child: const ExcludeSemantics(
                  child: _ElrcLessonsGroupSkeleton(),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _stateCard(
    TpColors colors, {
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? action,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: TpTokens.pageHorizontalPadding,
        ),
        child: TpPageBody(
          child: TpCard(
            padding: const EdgeInsets.symmetric(
              horizontal: TpTokens.space5,
              vertical: TpTokens.space6,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: colors.brandSoft,
                    borderRadius: BorderRadius.circular(TpTokens.radiusM),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    icon,
                    size: TpTokens.iconL + 4,
                    color: colors.brandInk,
                  ),
                ),
                const SizedBox(height: TpTokens.space4),
                Text(
                  title,
                  style: TpTypography.cardTitle(colors).copyWith(fontSize: 16),
                  textAlign: TextAlign.center,
                ),
                if (subtitle != null && subtitle.isNotEmpty) ...[
                  const SizedBox(height: TpTokens.space2),
                  Text(
                    subtitle,
                    style: TpTypography.itemMeta(colors),
                    textAlign: TextAlign.center,
                  ),
                ],
                if (action != null) ...[
                  const SizedBox(height: TpTokens.space4),
                  action,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _errorCard(TpColors colors, VoidCallback retry) => TpCard(
        color: colors.opaqueDangerContainer,
        borderColor: colors.dangerRed.withValues(alpha: 0.30),
        borderRadius: TpTokens.radiusS,
        padding: const EdgeInsets.fromLTRB(
          TpTokens.space4,
          TpTokens.space3,
          TpTokens.space2,
          TpTokens.space3,
        ),
        child: Row(
          children: [
            Icon(TpIcons.info, size: TpTokens.iconS, color: colors.dangerRed),
            const SizedBox(width: TpTokens.space2),
            Expanded(
              child: Text(
                _error!,
                style: TpTypography.itemMeta(colors).copyWith(
                  color: colors.dangerRed,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            TpButton(
              variant: TpButtonVariant.text,
              size: TpButtonSize.small,
              onPressed: _busy ? null : retry,
              label: '重试',
            ),
          ],
        ),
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

  Widget _content(TpColors colors) {
    if (!_supportsEmbeddedPlayback) {
      return _stateCard(
        colors,
        icon: TpIcons.recordings,
        title: '当前平台暂不支持课程录播',
      );
    }
    if (_error != null && _courses == null && !_webVisible) {
      final windowsFallback = _authorized && _controller == null &&
          !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
      return _stateCard(
        colors,
        icon: TpIcons.info,
        title: _error!,
        subtitle: windowsFallback ? '请检查 WebView2 运行时，或通过浏览器观看录播。' : null,
        action: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AdaptiveButton(
              onPressed: _busy ? null : _retryCourses,
              icon: TpIcons.refresh,
              sfSymbol: 'arrow.clockwise',
              label: '重新加载',
              role: AdaptiveButtonRole.prominent,
              height: 44,
              width: 200,
            ),
            if (windowsFallback) ...[
              const SizedBox(height: TpTokens.space2),
              TpButton(
                variant: TpButtonVariant.text,
                onPressed: _openInBrowser,
                icon: TpIcons.externalLink,
                label: '前往课程录播网站',
              ),
            ],
          ],
        ),
      );
    }
    if ((_starting || _busy) && _courses == null) {
      return _coursesLoadingSkeleton(colors);
    }

    final selectedCourse = _selectedCourse;
    if (selectedCourse != null) {
      final lessons = _lessons;
      if (_busy && lessons == null) {
        return _lessonsLoadingSkeleton(colors, selectedCourse);
      }
      if (lessons == null) {
        return _stateCard(
          colors,
          icon: TpIcons.info,
          title: _error ?? '录播课次加载失败',
          action: AdaptiveButton(
            onPressed: _busy ? null : () => _retryLessons(selectedCourse),
            icon: TpIcons.refresh,
            sfSymbol: 'arrow.clockwise',
            label: '重新加载',
            role: AdaptiveButtonRole.prominent,
            height: 44,
            width: 200,
          ),
        );
      }

      final meta = _courseSubtitle(selectedCourse);
      return _recordingsList(
        onRefresh: () => _refreshLessons(selectedCourse),
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TpCard(
                  padding: const EdgeInsets.all(TpTokens.space4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              selectedCourse.name,
                              style: TpTypography.cardTitle(colors).copyWith(fontSize: 17),
                            ),
                          ),
                          const SizedBox(width: TpTokens.space2),
                          TpBadge(label: '${lessons.length} 节录播', tone: TpBadgeTone.brand),
                        ],
                      ),
                      if (meta.isNotEmpty) ...[
                        const SizedBox(height: TpTokens.space2),
                        Text(meta, style: TpTypography.itemMeta(colors)),
                      ],
                    ],
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: TpTokens.sectionGap),
                  _errorCard(colors, () => _retryLessons(selectedCourse)),
                ],
                const SizedBox(height: TpTokens.sectionGap),
              ],
            ),
          ),
          if (lessons.isEmpty)
            SliverToBoxAdapter(
              child: TpCard(
                padding: const EdgeInsets.all(TpTokens.space5),
                child: Center(
                  child: Text('该课程暂无可观看录播', style: TpTypography.itemMeta(colors)),
                ),
              ),
            )
          else
            _recordingGroup(
              colors: colors,
              title: '录播课次',
              countLabel: '共 ${lessons.length} 节',
              rows: lessons,
              keyFor: (lesson) => ValueKey(
                (
                  lesson.courseId,
                  lesson.courseNo,
                  lesson.week,
                  lesson.weekDay,
                  lesson.section,
                  jsonEncode(lesson.scheduleIds),
                ),
              ),
              buildRow: (lesson, isLast) => TpAccentRow(
                accentColor: colors.brand,
                title: lesson.title,
                subtitle: lesson.weekDate.isEmpty ? null : lesson.weekDate,
                showDivider: !isLast,
                trailing: const TpBadge(
                  label: '播放',
                  icon: TpIcons.recordings,
                  tone: TpBadgeTone.brand,
                ),
                onTap: _busy ? null : () => unawaited(_openLesson(lesson)),
              ),
            ),
        ],
      );
    }

    final courses = _courses;
    if (courses == null) {
      return _stateCard(
        colors,
        icon: TpIcons.info,
        title: _error ?? '课程列表加载失败',
        action: AdaptiveButton(
          onPressed: _busy ? null : _retryCourses,
          icon: TpIcons.refresh,
          sfSymbol: 'arrow.clockwise',
          label: '重新加载',
          role: AdaptiveButtonRole.prominent,
          height: 44,
          width: 200,
        ),
      );
    }
    if (courses.isEmpty) {
      return _stateCard(
        colors,
        icon: TpIcons.recordings,
        title: '当前账号暂无课程录播',
        subtitle: '如果切换过校园账号或登录已失效，请刷新列表或重新登录。',
        action: Wrap(
          spacing: TpTokens.space3,
          runSpacing: TpTokens.space2,
          alignment: WrapAlignment.center,
          children: [
            AdaptiveButton(
              onPressed: _busy ? null : _retryCourses,
              icon: TpIcons.refresh,
              sfSymbol: 'arrow.clockwise',
              label: '刷新列表',
              role: AdaptiveButtonRole.standard,
              height: 44,
              width: 140,
            ),
            AdaptiveButton(
              onPressed: _openLogin,
              icon: TpIcons.login,
              sfSymbol: 'person.crop.circle',
              label: '重新登录',
              role: AdaptiveButtonRole.prominent,
              height: 44,
              width: 140,
            ),
          ],
        ),
      );
    }

    final q = _searchQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? courses
        : courses.where((course) {
            return course.name.toLowerCase().contains(q) ||
                course.description.toLowerCase().contains(q) ||
                (course.courseNo?.toLowerCase().contains(q) ?? false);
          }).toList();

    return _recordingsList(
      onRefresh: _refreshCourses,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TpTextField.search(
                controller: _searchCtrl,
                hintText: '搜索课程名称或编号',
                onChanged: (value) => setState(() => _searchQuery = value),
                onClear: () => setState(() => _searchQuery = ''),
              ),
              if (_error != null) ...[
                const SizedBox(height: TpTokens.sectionGap),
                _errorCard(colors, _retryCourses),
              ],
              const SizedBox(height: TpTokens.sectionGap),
            ],
          ),
        ),
        if (filtered.isEmpty)
          SliverToBoxAdapter(
            child: TpCard(
              padding: const EdgeInsets.all(TpTokens.space5),
              child: Center(
                child: Text('没有匹配「$_searchQuery」的课程', style: TpTypography.itemMeta(colors)),
              ),
            ),
          )
        else
          _recordingGroup(
            colors: colors,
            title: '课程列表',
            countLabel: '${filtered.length} 门',
            rows: filtered,
            keyFor: (course) => ValueKey(
              (course.courseId, course.reviewId, course.schoolYear, course.semester),
            ),
            buildRow: (course, isLast) {
              final subtitle = _courseSubtitle(course);
              return TpCell(
                icon: TpIcons.recordings,
                iconColor: colors.brandInk,
                title: course.name,
                subtitle: subtitle.isEmpty ? null : subtitle,
                showChevron: true,
                showDivider: !isLast,
                onTap: _busy ? null : () => unawaited(_loadLessons(course)),
              );
            },
          ),
      ],
    );
  }

  Widget _recordingsList({
    required Future<void> Function() onRefresh,
    required List<Widget> slivers,
    ScrollViewKeyboardDismissBehavior keyboardDismissBehavior =
        ScrollViewKeyboardDismissBehavior.manual,
  }) =>
      LayoutBuilder(
        builder: (context, constraints) {
          final horizontalPadding = math.max(
            TpTokens.pageHorizontalPadding,
            (constraints.maxWidth - TpTokens.singleColumnMaxWidth) / 2,
          );
          return PageRefreshIndicator(
            onRefresh: onRefresh,
            child: CustomScrollView(
              keyboardDismissBehavior: keyboardDismissBehavior,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    TpTokens.space3,
                    horizontalPadding,
                    AppShellMetrics.bottomContentPaddingOf(context),
                  ),
                  sliver: SliverMainAxisGroup(slivers: slivers),
                ),
              ],
            ),
          );
        },
      );

  Widget _recordingGroup<T>({
    required TpColors colors,
    required String title,
    required String countLabel,
    required List<T> rows,
    required Key Function(T) keyFor,
    required Widget Function(T, bool isLast) buildRow,
  }) {
    final keys = rows.map(keyFor).toList(growable: false);
    final indexes = {for (var i = 0; i < keys.length; i++) keys[i]: i};
    return DecoratedSliver(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(TpTokens.radiusM),
        border: colors.border == Colors.transparent
            ? null
            : Border.all(color: colors.border, width: 0.75),
      ),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: TpCard(
              color: Colors.transparent,
              borderColor: Colors.transparent,
              leadingIcon: TpIcons.recordings,
              title: title,
              trailing: Text(countLabel),
              child: const SizedBox.shrink(),
            ),
          ),
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final isLast = index == rows.length - 1;
                return Material(
                  key: keys[index],
                  type: MaterialType.transparency,
                  shape: isLast
                      ? const RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.vertical(bottom: Radius.circular(TpTokens.radiusM)),
                        )
                      : null,
                  clipBehavior: isLast ? Clip.antiAlias : Clip.none,
                  child: buildRow(rows[index], isLast),
                );
              },
              childCount: rows.length,
              findChildIndexCallback: (key) => indexes[key],
            ),
          ),
        ],
      ),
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
      if (_courses?.isNotEmpty == true) _visit?.recordingReady();
      if (_error != null) _visit?.recordingError();
    } else {
      _visit?.recordingExit();
      _visit = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    _backgrounded = state != AppLifecycleState.resumed;
    _updateVisit();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _visit?.recordingExit();
    _searchCtrl.dispose();
    _auth?.removeListener(_primaryAccountChanged);
    _request++;
    _tpAuth?.removeListener(_bindingChanged);
    _releaseWebView();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final title = _webVisible
        ? '登录课程录播'
        : _selectedCourse != null
            ? _selectedCourse!.name
            : '课程录播';

    return PopScope(
      canPop: _selectedCourse == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _showCourses();
      },
      child: AdaptiveNavigationScaffold(
        backgroundColor: colors.canvas,
        extendBodyBehindAppBar:
            AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
        insetBodyTop: true,
        appBar: AdaptiveNavigationScaffold.adaptiveBar(
          ios: () => IosNativeNavigationBar(
            title: title,
            leadingItems: [
              IosNativeNavigationBarItem(
                id: 'back',
                sfSymbol: 'chevron.left',
                accessibilityLabel: '返回',
                enabled: _selectedCourse == null || !_busy,
              ),
            ],
            trailingItems: [
              if (_supportsEmbeddedPlayback && !_webVisible && !_starting)
                IosNativeNavigationBarItem(
                  id: 'refresh',
                  sfSymbol: 'arrow.clockwise',
                  accessibilityLabel: '刷新',
                  enabled: !_busy,
                ),
            ],
            onItemPressed: (id) {
              if (id == 'back') {
                if (_selectedCourse != null) {
                  _showCourses();
                } else {
                  unawaited(Navigator.of(context).maybePop());
                }
              } else if (id == 'refresh') {
                if (_selectedCourse == null) {
                  _retryCourses();
                } else {
                  _retryLessons(_selectedCourse!);
                }
              }
            },
          ),
          material: () => BlurredAppBar(
            automaticallyImplyLeading: _selectedCourse == null,
            leading: _selectedCourse == null
                ? null
                : TpIconButton(
                    onPressed: _busy ? null : _showCourses,
                    icon: TpIcons.chevronLeft,
                    tooltip: '返回课程列表',
                  ),
            title: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              if (_supportsEmbeddedPlayback && !_webVisible && !_starting)
                TpIconButton(
                  tooltip: '刷新',
                  onPressed: _busy
                      ? null
                      : _selectedCourse == null
                          ? _retryCourses
                          : () => _retryLessons(_selectedCourse!),
                  icon: TpIcons.refresh,
                  iconSize: TpTokens.iconM,
                ),
            ],
          ),
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Stack(
            children: [
              if (_controller case final controller?)
                Positioned.fill(
                  // macOS may suspend an offstage WKWebView during async fetches.
                  child: Offstage(
                    offstage: !_webVisible && !isMacOs(),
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
                  child: ColoredBox(color: colors.canvas, child: _content(colors)),
                ),
              if (_busy && (_courses != null || _lessons != null) && !_webVisible)
                const Align(
                  alignment: Alignment.topCenter,
                  child: TpProgressBar(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ElrcCoursesGroupSkeleton extends StatelessWidget {
  const _ElrcCoursesGroupSkeleton();

  static const _titleFactors = <double>[0.58, 0.46, 0.68, 0.52, 0.62];
  static const _subtitleFactors = <double>[0.74, 0.62, 0.80, 0.68, 0.72];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final density = context.tpDensity;
    return TpSkeletonScope(
      child: TpCard(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: density.cardHeaderPadding,
              child: Row(
                children: [
                  const TpSkeleton(
                    width: TpTokens.iconS,
                    height: TpTokens.iconS,
                    borderRadius: TpTokens.radiusXs,
                  ),
                  const SizedBox(width: TpTokens.space2),
                  TpSkeletonText(
                    style: TpTypography.cardTitle(colors),
                    width: 68,
                  ),
                  const Spacer(),
                  TpSkeletonText(
                    style: TpTypography.cardMeta(colors),
                    width: 34,
                    alignment: Alignment.centerRight,
                  ),
                ],
              ),
            ),
            for (var i = 0; i < _titleFactors.length; i++)
              TpCellSkeleton(
                hasLeading: true,
                hasSubtitle: true,
                showChevron: true,
                showDivider: i < _titleFactors.length - 1,
                titleWidthFactor: _titleFactors[i],
                subtitleWidthFactor: _subtitleFactors[i],
              ),
          ],
        ),
      ),
    );
  }
}

class _ElrcLessonsGroupSkeleton extends StatelessWidget {
  const _ElrcLessonsGroupSkeleton();

  static const _titleFactors = <double>[0.56, 0.64, 0.50, 0.60, 0.54];
  static const _dateFactors = <double>[0.32, 0.28, 0.36, 0.30, 0.34];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final density = context.tpDensity;
    return TpEnsureSkeletonScope(
      child: TpCard(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: density.cardHeaderPadding,
              child: Row(
                children: [
                  Icon(
                    TpIcons.recordings,
                    size: TpTokens.iconS,
                    color: colors.brandInk,
                  ),
                  const SizedBox(width: TpTokens.space2),
                  Text('录播课次', style: TpTypography.cardTitle(colors)),
                  const Spacer(),
                  TpSkeletonText(
                    style: TpTypography.cardMeta(colors),
                    width: 44,
                    alignment: Alignment.centerRight,
                  ),
                ],
              ),
            ),
            for (var i = 0; i < _titleFactors.length; i++)
              TpAccentRowSkeleton(
                hasSubtitle: true,
                hasTrailing: true,
                trailingWidth: 56,
                showDivider: i < _titleFactors.length - 1,
                titleWidthFactor: _titleFactors[i],
                subtitleWidthFactor: _dateFactors[i],
              ),
          ],
        ),
      ),
    );
  }
}
