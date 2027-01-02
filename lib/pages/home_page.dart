import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../components/components.dart';
import '../features/campus_card/app/app_providers.dart';
import '../features/campus_card/domain/ports/card_ports.dart';
import '../models/assignment.dart';
import '../models/course.dart';
import '../models/custom_course.dart';
import '../models/feature.dart';
import '../models/home_layout.dart';
import '../services/assignment_service.dart';
import '../services/auth_service.dart';
import '../services/campus_card_service.dart';
import '../services/schedule_service.dart';
import '../services/service_provider.dart';
import '../services/storage_service.dart';
import '../services/third_party_auth_service.dart';
import '../theme/deadline_urgency.dart';
import '../theme/theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/adaptive_motion.dart';
import '../utils/haptics.dart';
import '../utils/motion.dart';
import '../utils/reactive_projections.dart';
import '../utils/today_courses.dart';
import '../utils/user_display_name.dart';
import '../widgets/adaptive_button.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_slider.dart';
import '../widgets/app_card.dart';
import '../widgets/app_shell/app_shell.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/app_shell/desktop/desktop_shell.dart';
import '../widgets/course_detail_panel.dart';
import '../widgets/design_system/design_system.dart';
import '../widgets/elrc_history_view.dart';
import '../widgets/home/home_bento_editor.dart';
import '../widgets/home/home_campus_service_widgets.dart';
import '../widgets/home/home_mobile_reorder_list.dart';
import '../widgets/home/home_refresh_coordinator.dart';
import '../widgets/home/home_widget_chrome.dart';
import '../widgets/home/home_widget_gallery_sheet.dart';
import '../widgets/page_refresh.dart';
import '../widgets/privacy_consent.dart';
import '../widgets/uni_auth_login.dart';
import 'campus_card_page.dart';
import 'campus_feature_navigation.dart';
import 'campus_services_page.dart';
import 'deadline_detail_sheet.dart';
import 'third_party_accounts_page.dart';

part 'home_course_and_deadline_previews.dart';
part 'home_payment_and_shortcuts.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.refreshCoordinator});

  /// Scroll offset where the large greeting header has fully faded out and the
  /// frosted AppBar compact title has reached 100% opacity. Used as the
  /// magnetic scroll-snap extent so users never rest on half-faded header text.
  static const double headerSnapExtent = 56.0;

  final HomeRefreshCoordinator? refreshCoordinator;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with TickerProviderStateMixin {
  late ScheduleService _schedule;
  late AssignmentService _assignments;
  late AuthService _auth;
  late ThirdPartyAuthService _tpAuth;
  late CampusCardService _campusCard;
  List<Course> _todayCourses = [];
  int? _coursePreviewRevision;
  ({DateTime date, List<Course> courses})? _nextCourseDay;
  bool _initialized = false;
  bool _animationsEnabled = true;

  // Refresh every minute to update course now/past state and day changes.
  Timer? _refreshTimer;
  final _windowActivity = WindowActivityTracker.instance;
  final _clockTick = ValueNotifier(0);
  var _lastClockDay = DateUtils.dateOnly(DateTime.now());
  bool _tabActive = false;
  bool _rebuildScheduled = false;

  // Debug time override (only active when debugMode is on).
  DateTime? _debugNow;
  bool _debugPanelExpanded = false;
  double _scrollOffset = 0;

  bool _onHomeScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final double next = notification.metrics.pixels.clamp(0.0, 400.0);
    final bool wasScrolled = _scrollOffset > 2;
    final bool isScrolled = next > 2;
    final bool settledEdge =
        notification is ScrollEndNotification ||
        (next <= 0.05 && _scrollOffset > 0.0) ||
        (next >= HomePage.headerSnapExtent &&
            _scrollOffset < HomePage.headerSnapExtent);
    final bool morphChanged =
        ((next - _scrollOffset).abs() >= 1.5 ||
            (settledEdge && (next - _scrollOffset).abs() > 0.01)) &&
        (next <= 96 || _scrollOffset <= 96);
    if (wasScrolled != isScrolled || morphChanged) {
      setState(() => _scrollOffset = next);
    }
    return false;
  }

  // Staggered entrance animation for course items.
  AnimationController? _staggerController;
  List<Animation<double>> _itemSlides = [];
  List<Animation<double>> _itemFades = [];

  // Customizable dashboard layout state (mobile & desktop stored independently).
  late StorageService _storage;
  HomeMobileLayout _mobileLayout = HomeMobileLayout.defaults();
  HomeDesktopLayout _desktopLayout = HomeDesktopLayout.defaults();
  bool _isEditing = false;
  late final HomeRefreshCoordinator _homeRefresh =
      widget.refreshCoordinator ?? HomeRefreshCoordinator();
  final Set<HomeWidgetId> _autoRequested = {};
  bool _refreshSyncScheduled = false;
  bool _homeActive = false;
  Object? _refreshIdentity;
  int _campusCardBindingRevision = 0;
  List<HomeWidgetId> _refreshIds = [];
  bool _pendingEditAfterMobileDrag = false;
  bool _mobileDragEndedNaturally = false;
  final ValueNotifier<HomeGalleryState> _galleryState = ValueNotifier(
    const HomeGalleryState(
      visibleIds: {
        HomeWidgetId.campusCard,
        HomeWidgetId.todayCourses,
        HomeWidgetId.deadlines,
        HomeWidgetId.quickActions,
      },
      campusCardStyle: HomeCampusCardStyle.compact,
    ),
  );

  /// Returns the debug-overridden time or real time.
  DateTime get _now => _debugNow ?? DateTime.now();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Subscribe here so tab changes update the clock and refresh coordinator.
    // ignore: deprecated_member_use
    _tabActive = TickerMode.of(context);
    final animationsEnabled = appAnimationsEnabled(context);
    if (_animationsEnabled != animationsEnabled) {
      _animationsEnabled = animationsEnabled;
      if (!animationsEnabled) {
        _staggerController?.dispose();
        _staggerController = null;
        _itemSlides = [];
        _itemFades = [];
      }
    }
    if (!_initialized) {
      _initialized = true;
      final sp = ServiceProvider.of(context);
      _schedule = sp.scheduleService;
      _assignments = sp.assignmentService;
      _auth = sp.authService;
      _tpAuth = sp.thirdPartyAuthService;
      _campusCard = sp.campusCardService;
      _storage = sp.storageService;
      _mobileLayout = _storage.homeMobileLayout;
      _desktopLayout = _storage.homeDesktopLayout;
      _homeRefresh.addListener(_onHomeRefreshChanged);
      _schedule.addListener(_rebuild);
      _assignments.addListener(_rebuild);
      _auth.addListener(_onAuthChanged);
      _tpAuth.addListener(_onAuthChanged);
      _campusCard.addListener(_onAuthChanged);
      _storage.pinnedQuickFeaturesVersion.addListener(_onQuickShortcutsChanged);
      appShellPendingHomeEdit.addListener(_onPendingHomeEdit);
      HardwareKeyboard.instance.addHandler(_handleHardwareKey);
      _windowActivity.ensureAttached();
      _windowActivity.isActive.addListener(_syncRefreshTimer);
      _doRebuild();
    }
    _syncRefreshTimer();
    _consumePendingHomeEdit();
  }

  @override
  void dispose() {
    _homeRefresh.removeListener(_onHomeRefreshChanged);
    for (final id in const [
      HomeWidgetId.todayCourses,
      HomeWidgetId.deadlines,
      HomeWidgetId.campusCard,
    ]) {
      _homeRefresh.unregister(id, this);
    }
    if (widget.refreshCoordinator == null) _homeRefresh.dispose();
    _windowActivity.isActive.removeListener(_syncRefreshTimer);
    _refreshTimer?.cancel();
    _clockTick.dispose();
    _schedule.removeListener(_rebuild);
    _assignments.removeListener(_rebuild);
    _auth.removeListener(_onAuthChanged);
    _tpAuth.removeListener(_onAuthChanged);
    _campusCard.removeListener(_onAuthChanged);
    _storage.pinnedQuickFeaturesVersion.removeListener(_onQuickShortcutsChanged);
    appShellPendingHomeEdit.removeListener(_onPendingHomeEdit);
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    _galleryState.dispose();
    _staggerController?.dispose();
    super.dispose();
  }

  bool _handleHardwareKey(KeyEvent event) {
    if (!mounted || !_isEditing) return false;
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed) {
      return false;
    }
    if (!TickerMode.valuesOf(context).enabled ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return false;
    }
    _exitEditMode();
    return true;
  }

  void _onPendingHomeEdit() {
    _consumePendingHomeEdit();
  }

  void _consumePendingHomeEdit() {
    if (!appShellPendingHomeEdit.value) return;
    appShellPendingHomeEdit.value = false;
    if (!mounted || _isEditing) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isEditing) return;
      final isBento = MediaQuery.sizeOf(context).width >= TpTokens.bentoBreakpoint;
      _enterEditMode(isBento);
    });
  }

  void _syncGalleryNotifier(bool isBento) {
    _galleryState.value = isBento
        ? HomeGalleryState(
            visibleIds: {
              ..._desktopLayout.primary,
              ..._desktopLayout.secondary,
            },
            campusCardStyle: _desktopLayout.campusCardStyle,
          )
        : HomeGalleryState(
            visibleIds: _mobileLayout.order.toSet(),
            campusCardStyle: _mobileLayout.campusCardStyle,
          );
  }

  void _enterEditMode(bool isBento) {
    _syncGalleryNotifier(isBento);
    if (mounted) {
      setState(() => _isEditing = true);
    }
  }

  void _exitEditMode() {
    if (!mounted || !_isEditing) return;
    setState(() => _isEditing = false);
  }

  void _updateMobileLayout(HomeMobileLayout next) {
    if (next == _mobileLayout) return;
    setState(() => _mobileLayout = next);
    _syncGalleryNotifier(false);
    unawaited(_storage.setHomeMobileLayout(next));
  }

  void _updateDesktopLayout(HomeDesktopLayout next) {
    if (next == _desktopLayout) return;
    setState(() => _desktopLayout = next);
    _syncGalleryNotifier(true);
    unawaited(_storage.setHomeDesktopLayout(next));
  }

  void _setWidgetSize(
    HomeWidgetId id,
    HomeWidgetSize size, {
    required bool isBento,
  }) {
    if (isBento) {
      _updateDesktopLayout(_desktopLayout.withWidgetSize(id, size));
    } else {
      _updateMobileLayout(_mobileLayout.withWidgetSize(id, size));
    }
  }

  void _onMobileReorderStart(int index) {
    unawaited(AppHaptics.play(AppHaptics.tabHold));
    // Defer entering Edit Mode until the overlay proxy unmounts after drop so
    // the pinned edit bar & card chrome never jump the list mid-gesture.
    _pendingEditAfterMobileDrag = !_isEditing;
    _mobileDragEndedNaturally = false;
  }

  void _onMobileReorderEnd(int index) {
    _mobileDragEndedNaturally = true;
  }

  void _handleMobileDragProxyDisposed() {
    final shouldEnterEdit = _pendingEditAfterMobileDrag && _mobileDragEndedNaturally;
    _pendingEditAfterMobileDrag = false;
    _mobileDragEndedNaturally = false;
    if (!shouldEnterEdit || !mounted || _isEditing) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isEditing) return;
      final isBento = MediaQuery.sizeOf(context).width >= TpTokens.bentoBreakpoint;
      if (!isBento) {
        _enterEditMode(false);
      }
    });
  }

  Widget _buildMobileReorderProxy(
    Widget child,
    int index,
    Animation<double> animation,
  ) {
    final id =
        (index >= 0 && index < _mobileLayout.order.length) ? _mobileLayout.order[index] : null;
    return HomeMobileDragProxy(
      key: id == null ? null : ValueKey('home.mobile-drag-proxy-${id.key}'),
      animation: animation,
      onDisposed: _handleMobileDragProxyDisposed,
      child: child,
    );
  }

  void _onMobileReorder(int oldIndex, int newIndex) {
    final next = _mobileLayout.reorder(oldIndex, newIndex);
    if (next == _mobileLayout) return;
    unawaited(AppHaptics.play(AppHaptics.selection));
    _updateMobileLayout(next);
  }

  void _setCampusCardStyle(
    HomeCampusCardStyle style, {
    required bool isBento,
  }) {
    if (isBento) {
      _updateDesktopLayout(_desktopLayout.copyWith(campusCardStyle: style));
    } else {
      _updateMobileLayout(_mobileLayout.copyWith(campusCardStyle: style));
    }
  }

  void _removeWidget(
    HomeWidgetId id, {
    required bool isBento,
    bool showFeedback = true,
  }) {
    final previousMobile = _mobileLayout;
    final previousDesktop = _desktopLayout;
    if (isBento) {
      final next = _desktopLayout.removeWidget(id);
      if (next == _desktopLayout) return;
      _updateDesktopLayout(next);
    } else {
      final next = _mobileLayout.removeWidget(id);
      if (next == _mobileLayout) return;
      _updateMobileLayout(next);
    }
    if (!showFeedback) return;
    showAdaptiveFeedback(
      context: context,
      message: '已移除「${homeWidgetMetaFor(id).title}」',
      actionLabel: '撤销',
      onAction: () {
        if (!mounted) return;
        if (isBento) {
          _updateDesktopLayout(previousDesktop);
        } else {
          _updateMobileLayout(previousMobile);
        }
      },
    );
  }

  void _addWidget(HomeWidgetId id, {required bool isBento}) {
    if (isBento) {
      _updateDesktopLayout(_desktopLayout.addWidget(id));
    } else {
      _updateMobileLayout(_mobileLayout.addWidget(id));
    }
  }

  void _resetLayout(bool isBento) {
    final previousMobile = _mobileLayout;
    final previousDesktop = _desktopLayout;
    if (isBento) {
      final defaults = HomeDesktopLayout.defaults();
      if (defaults == _desktopLayout) return;
      _updateDesktopLayout(defaults);
    } else {
      final defaults = HomeMobileLayout.defaults();
      if (defaults == _mobileLayout) return;
      _updateMobileLayout(defaults);
    }
    showAdaptiveFeedback(
      context: context,
      message: '已恢复默认主页布局',
      actionLabel: '撤销',
      onAction: () {
        if (!mounted) return;
        if (isBento) {
          _updateDesktopLayout(previousDesktop);
        } else {
          _updateMobileLayout(previousMobile);
        }
      },
    );
  }

  void _openWidgetGallery(bool isBento) {
    _syncGalleryNotifier(isBento);
    unawaited(
      showHomeWidgetGallery(
        context: context,
        stateListenable: _galleryState,
        onAddWidget: (id) => _addWidget(id, isBento: isBento),
        onRemoveWidget: (id) => _removeWidget(id, isBento: isBento, showFeedback: false),
        onChangeCampusCardStyle: (style) => _setCampusCardStyle(style, isBento: isBento),
        onResetDefaults: () => _resetLayout(isBento),
      ),
    );
  }

  Future<void> _openMoreCampusServices(StorageService storage) async {
    final inDesktopShell = usesDesktopSidebarShell(context) &&
        context.findAncestorWidgetOfExactType<DesktopShell>() != null;
    if (inDesktopShell) {
      appShellPendingTab.value = AppShell.campusServicesTabIndex;
      return;
    }
    context
        .getInheritedWidgetOfExactType<ServiceProvider>()
        ?.telemetry
        ?.featureOpened('campus_services');
    await pushAdaptivePage<void>(
      context,
      builder: (_) => CampusServicesPage(storage: storage),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openQuickActionsEditor(StorageService storage) async {
    await pushAdaptivePage<void>(
      context,
      builder: (_) => HomeShortcutEditorPage(storage: storage),
    );
    if (mounted) setState(() {});
  }

  void _onQuickShortcutsChanged() {
    if (mounted) setState(() {});
  }

  void _onAuthChanged() {
    if (mounted) setState(() {});
  }

  void _rebuild() {
    if (!mounted || _rebuildScheduled) return;
    _rebuildScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rebuildScheduled = false;
      if (mounted) _doRebuild();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _syncRefreshTimer() {
    if (!_tabActive || !_windowActivity.value || _debugNow != null) {
      _refreshTimer?.cancel();
      _refreshTimer = null;
      return;
    }
    if (_refreshTimer != null) return;
    final timer = Timer.periodic(const Duration(minutes: 1), _onTimerTick);
    _refreshTimer = timer;
    // Recompute immediately when the window or tab becomes visible again.
    WidgetsBinding.instance.addPostFrameCallback((_) => _onTimerTick(timer));
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onTimerTick(Timer timer) {
    if (!mounted || _refreshTimer != timer) return;
    final today = DateUtils.dateOnly(DateTime.now());
    if (today != _lastClockDay) {
      _lastClockDay = today;
      _doRebuild();
    } else if (_homeActive) {
      _clockTick.value++;
    }
  }

  int _resolvedWeek(DateTime now) {
    final termBegin = _schedule.termBegin;
    if (_schedule.isGraduate) {
      return teachingWeekOf(now, termBegin) ?? 0;
    }
    return _schedule.currentWeek();
  }

  void _doRebuild() {
    final now = _now;
    final newCourses = coursesOnDay(_schedule, _assignments, now);
    final nextCourseDay = _findNextCourseDay(now);

    final previousCount = _todayCourses.length;
    setState(() {
      _coursePreviewRevision = _schedule.campusAccountRevision;
      _todayCourses = newCourses;
      _nextCourseDay = nextCourseDay;
    });

    if (previousCount == 0 && newCourses.isNotEmpty) {
      _runStaggerAnimation(newCourses.length);
    }
  }

  ({DateTime date, List<Course> courses})? _findNextCourseDay(DateTime now) {
    // Cover alternating teaching weeks while keeping this preview bounded.
    for (var offset = 1; offset <= 14; offset++) {
      final date = DateUtils.addDaysToDate(now, offset);
      final courses = coursesOnDay(_schedule, _assignments, date);
      if (courses.isNotEmpty) return (date: date, courses: courses);
    }
    return null;
  }

  void _runStaggerAnimation(int count) {
    _staggerController?.dispose();
    if (!_animationsEnabled) {
      _staggerController = null;
      _itemSlides = [];
      _itemFades = [];
      return;
    }
    _staggerController = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: 300 + count * 60),
    );

    _itemSlides = [];
    _itemFades = [];
    for (int i = 0; i < count; i++) {
      final start = (i * 0.12).clamp(0.0, 0.6);
      final end = (start + 0.5).clamp(start + 0.1, 1.0);
      final interval = Interval(
        start,
        end,
        curve: appAnimationCurve(Curves.easeOutCubic),
      );
      _itemSlides.add(
        Tween<double>(begin: 20.0, end: 0.0).animate(
          CurvedAnimation(parent: _staggerController!, curve: interval),
        ),
      );
      _itemFades.add(
        Tween<double>(begin: 0.0, end: 1.0).animate(
          CurvedAnimation(parent: _staggerController!, curve: interval),
        ),
      );
    }

    unawaited(_staggerController!.forward());
  }

  _CourseStatus _courseStatus(Course course) {
    final nowMinutes = _now.hour * 60 + _now.minute;
    final start = _parseMinutes(course.startTime);
    final end = _parseMinutes(course.endTime);
    if (start != null && end != null) {
      if (nowMinutes >= end) return _CourseStatus.past;
      if (nowMinutes >= start) {
        return _CourseStatus.ongoing;
      }
      final diff = start - nowMinutes;
      return diff > 0 && diff <= 15 ? _CourseStatus.soon : _CourseStatus.upcoming;
    }
    return _CourseStatus.upcoming;
  }

  static int? _parseMinutes(String time) {
    final parts = time.split(':');
    if (parts.length != 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return null;
    return h * 60 + m;
  }

  static String _greeting(DateTime now) {
    final hour = now.hour;
    if (hour < 6) return '夜深了';
    if (hour < 11) return '早上好';
    if (hour < 14) return '中午好';
    if (hour < 18) return '下午好';
    return '晚上好';
  }

  static String _resolvedName(
    AuthService auth,
    ThirdPartyAuthService tpAuth,
    CampusCardService campusCard,
  ) {
    if (!auth.isLoggedIn || auth.session == null) return '';
    return resolveUserDisplayName(
      session: auth.session,
      idsRealName: tpAuth.idsAccount?.name,
      campusCardOwnerName: campusCard.cachedOwnerName,
    );
  }

  static String _greetingTitle(
    DateTime now,
    AuthService auth,
    ThirdPartyAuthService tpAuth,
    CampusCardService campusCard,
  ) {
    final base = _greeting(now);
    final name = _resolvedName(auth, tpAuth, campusCard);
    if (name.isEmpty) return base;
    return '$base，$name';
  }

  static String _avatarLabel(
    AuthService auth,
    ThirdPartyAuthService tpAuth,
    CampusCardService campusCard,
  ) {
    final name = _resolvedName(auth, tpAuth, campusCard);
    return userAvatarLabel(name);
  }

  // ── Debug controls ──

  void _debugSetTime(double minuteOfDay) {
    final base = _debugNow ?? DateTime.now();
    setState(() {
      _debugNow = DateTime(
        base.year,
        base.month,
        base.day,
        minuteOfDay ~/ 60,
        minuteOfDay.toInt() % 60,
      );
    });
    _syncRefreshTimer();
  }

  void _debugShiftDay(int delta) {
    final base = _debugNow ?? DateTime.now();
    final newDay = base.add(Duration(days: delta));
    setState(() {
      _debugNow = newDay;
    });
    _syncRefreshTimer();
    _doRebuild();
  }

  void _debugReset() {
    setState(() {
      _debugNow = null;
      _debugPanelExpanded = false;
      _lastClockDay = DateUtils.dateOnly(DateTime.now());
    });
    _syncRefreshTimer();
    _doRebuild();
  }

  void _debugReplayStagger() {
    if (_todayCourses.isNotEmpty) {
      _runStaggerAnimation(_todayCourses.length);
    }
  }

  void _onHomeRefreshChanged() {
    if (mounted) setState(() {});
  }

  void _scheduleHomeRefreshSync({required bool isBento, required bool active}) {
    if (_refreshSyncScheduled) return;
    _refreshSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshSyncScheduled = false;
      if (!mounted) return;
      _syncHomeRefresh(isBento: isBento, active: active);
    });
  }

  void _syncHomeRefresh({required bool isBento, required bool active}) {
    final ids = isBento
        ? {..._desktopLayout.primary, ..._desktopLayout.secondary}
        : _mobileLayout.order.toSet();
    final identity = (
      user: _auth.session?.userId,
      assignmentIdentity: _assignments.identityEpoch,
      idsAccount: _tpAuth.idsAccount?.account,
      idsBoundAt: _tpAuth.idsAccount?.boundAt,
      sources: _tpAuth.accounts
          .map((account) => '${account.platform.id}:${account.account}:${account.boundAt}')
          .join('|'),
    );
    final cardBindingRevision = _campusCard.bindingRevision;
    if (_refreshIdentity != identity) {
      _refreshIdentity = identity;
      _autoRequested.clear();
      _homeRefresh.setIdentity(identity);
    } else if (_campusCardBindingRevision != cardBindingRevision) {
      _autoRequested.remove(HomeWidgetId.campusCard);
      _homeRefresh.invalidate(HomeWidgetId.campusCard);
    }
    _campusCardBindingRevision = cardBindingRevision;
    if (!active || !_homeActive) _autoRequested.clear();
    _homeActive = active;

    final needsDeadlines = ids.contains(HomeWidgetId.deadlines) ||
        (_assignments.supportsEcourseSync &&
            _tpAuth.hasIdsBinding &&
            ids.contains(HomeWidgetId.campusEcourse));
    final refreshers = <HomeWidgetId, Future<void> Function()>{
      if (_auth.isLoggedIn && _tpAuth.hasIdsBinding)
        HomeWidgetId.todayCourses: () async {
          await _schedule.fetchAll();
          if (_schedule.error != null) throw StateError(_schedule.error!);
        },
      if (_auth.isLoggedIn && _tpAuth.boundPlatforms.isNotEmpty && needsDeadlines)
        HomeWidgetId.deadlines: () async {
          await _assignments.fetchAssignments();
          if (_assignments.error != null || _assignments.platformErrors.isNotEmpty) {
            throw StateError('待办同步失败');
          }
        },
      if (_campusCard.configured)
        HomeWidgetId.campusCard: () async {
          final cards = _campusCard.runtime.cards;
          if (cards is CacheFirstCardRepository) {
            await cards.refreshCard();
          } else {
            await cards.currentCard();
          }
        },
    };
    final core = [
      HomeWidgetId.todayCourses,
      HomeWidgetId.deadlines,
      HomeWidgetId.campusCard,
    ];
    for (final id in core) {
      final action = refreshers[id];
      if (action != null && (ids.contains(id) || id == HomeWidgetId.deadlines)) {
        _homeRefresh.register(id, this, action);
      } else {
        _homeRefresh.unregister(id, this);
      }
    }

    _refreshIds = [
      ...core.where((id) => id == HomeWidgetId.deadlines ? needsDeadlines : ids.contains(id)),
      ...ids.where((id) => !core.contains(id)),
    ];
    _autoRequested.removeWhere((id) => !_refreshIds.contains(id));
    if (!active) return;
    final newRequests = [
      for (final id in _refreshIds)
        if (_homeRefresh.canRefresh(id) && _autoRequested.add(id)) id,
    ];
    if (newRequests.isNotEmpty) unawaited(_homeRefresh.refresh(newRequests));
  }

  Future<void> _refreshHome() => _homeRefresh.refresh(_refreshIds);

  void _retryHomeWidget(HomeWidgetId id) {
    unawaited(_homeRefresh.refresh([id]));
  }

  // ── Build ──

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final sp = ServiceProvider.of(context);
    final auth = sp.authService;
    final tpAuth = sp.thirdPartyAuthService;
    final storage = sp.storageService;
    final campusCard = sp.campusCardService;
    final isDebug = storage.debugMode;
    final isBento = MediaQuery.sizeOf(context).width >= TpTokens.bentoBreakpoint;
    _scheduleHomeRefreshSync(isBento: isBento, active: _tabActive);
    final horizontalPadding =
        isBento ? TpTokens.pageHorizontalPaddingWide : TpTokens.pageHorizontalPadding;

    final showHeaderAvatar = !(usesDesktopSidebarShell(context) &&
        context.findAncestorWidgetOfExactType<DesktopShell>() != null);

    Widget buildHeader() {
      final now = _now;
      final week = _resolvedWeek(now);
      final dateSubtitle = '${now.month}月${now.day}日 星期${_dayLabels[now.weekday - 1]}'
          '${week > 0 ? ' · 第 $week 周' : ''}';
      final double headerFade = (1.0 - _scrollOffset / 52).clamp(0.0, 1.0);
      return Opacity(
        opacity: headerFade,
        child: TpPageHeader(
          key: const ValueKey('home.greeting-header'),
          subtitle: dateSubtitle,
          title: _greetingTitle(now, auth, tpAuth, campusCard),
        ),
      );
    }

    Widget timeSensitive(Widget Function() builder) => ListenableBuilder(
      listenable: _clockTick,
      builder: (context, _) => builder(),
    );

    final header = timeSensitive(buildHeader);
    final effectiveCardStyle =
        isBento ? _desktopLayout.campusCardStyle : _mobileLayout.campusCardStyle;

    HomeWidgetSize sizeOf(HomeWidgetId id) =>
        isBento ? _desktopLayout.sizeOf(id) : _mobileLayout.sizeOf(id);

    Widget buildWidgetCard(HomeWidgetId id) => switch (id) {
          HomeWidgetId.campusCard => _buildCampusCardStrip(
              campusCard,
              storage,
              expandedCard: effectiveCardStyle == HomeCampusCardStyle.full,
            ),
          HomeWidgetId.todayCourses =>
            timeSensitive(() => _buildTodayClasses(colors, auth.isLoggedIn, sizeOf(id))),
          HomeWidgetId.deadlines =>
            timeSensitive(() => _buildPendingAssignments(colors, sizeOf(id))),
          HomeWidgetId.quickActions => _buildQuickActions(sizeOf(id)),
          _ => buildCampusServiceHomeWidget(
              context,
              id,
              size: sizeOf(id),
            ),
        };

    final debugPanel = isDebug ? timeSensitive(() => _buildDebugPanel(colors)) : null;
    final maxBodyWidth = isBento ? 1120.0 : TpTokens.singleColumnMaxWidth;
    final isLayoutEmpty = isBento ? _desktopLayout.isEmpty : _mobileLayout.isEmpty;
    final media = MediaQuery.of(context);
    final double statusTop = math.max(media.padding.top, media.viewPadding.top);
    final double barClearance = statusTop + TpAppBar.toolbarHeight;
    final bool scrolledUnder = _scrollOffset > 2;
    final double scrollProgress = (_scrollOffset / 56).clamp(0.0, 1.0);
    final double compactTitleOpacity =
        ((_scrollOffset - 16) / 38).clamp(0.0, 1.0);
    final String greetingTitle = _greetingTitle(_now, auth, tpAuth, campusCard);
    final Widget? mobileTopBrand = showHeaderAvatar
        ? const Row(
            key: ValueKey('home.brand-bar'),
            mainAxisSize: MainAxisSize.min,
            children: [
              TpBrandMark(size: 20, semanticLabel: 'TechPie'),
              SizedBox(width: 7),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: TpBrandWordmark(fontSize: 16.5),
                ),
              ),
            ],
          )
        : null;

    return HomeRefreshScope(
      coordinator: _homeRefresh,
      child: PopScope(
        canPop: !_isEditing,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _isEditing) {
            _exitEditMode();
          }
        },
        child: Scaffold(
          backgroundColor: colors.canvas,
          extendBodyBehindAppBar: true,
          appBar: TpAppBar(
            title: greetingTitle,
            unscrolledTitle: mobileTopBrand,
            glass: true,
            scrolledUnder: scrolledUnder,
            scrollProgress: scrollProgress,
            titleOpacity: compactTitleOpacity,
            actions: _isEditing
                ? const <Widget>[]
                : <Widget>[
                    TpIconButton(
                      key: const ValueKey('home.edit-toggle'),
                      icon: TpIcons.dashboard,
                      tooltip: '定制主页',
                      size: 38,
                      iconSize: TpTokens.iconS,
                      onPressed: () => _enterEditMode(isBento),
                    ),
                    if (showHeaderAvatar)
                      TpTooltip(
                        message: auth.isLoggedIn ? '我的' : '登录',
                        child: TpAvatar(
                          key: const ValueKey('home.avatar'),
                          name: _avatarLabel(auth, tpAuth, campusCard),
                          size: 36,
                          onTap: () {
                            if (auth.isLoggedIn) {
                              appShellPendingTab.value = 3;
                            } else {
                              unawaited(startUniAuthLogin(context));
                            }
                          },
                        ),
                      ),
                  ],
          ),
          body: TpChromeInsetsScope(
            insets: TpChromeInsets(
              top: barClearance,
              bottom: media.padding.bottom,
            ),
            child: NotificationListener<ScrollNotification>(
              onNotification: _onHomeScroll,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final sidePad = math.max(
                  horizontalPadding,
                  (constraints.maxWidth - maxBodyWidth) / 2,
                );
                final topPad = barClearance + TpTokens.space1;
                final bottomPad = AppShellMetrics.bottomContentPaddingOf(context);

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _AnimatedEditBarSlot(
                      visible: _isEditing,
                      sidePad: sidePad,
                      topPad: topPad,
                      child: _HomeEditBar(
                        isBento: isBento,
                        onOpenGallery: () => _openWidgetGallery(isBento),
                        onDone: _exitEditMode,
                      ),
                    ),
                    Expanded(
                      key: const ValueKey('home.scroll-body'),
                      child: PageRefreshIndicator(
                        onRefresh: _refreshHome,
                        edgeOffset: _isEditing ? 0 : barClearance,
                        child: CustomScrollView(
                          physics: const TpProfileSnapScrollPhysics(
                            snapExtent: HomePage.headerSnapExtent,
                            parent: AlwaysScrollableScrollPhysics(),
                          ),
                          slivers: [
                            SliverToBoxAdapter(
                              child: AnimatedPadding(
                                duration: appAnimationDuration(
                                  context,
                                  const Duration(milliseconds: 260),
                                ),
                                curve: TgMotion.easeOutQuint,
                                padding: EdgeInsets.fromLTRB(
                                  sidePad,
                                  _isEditing ? TpTokens.space1 : topPad,
                                  sidePad,
                                  0,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    if (!_isEditing) const ElrcContinueBanner(),
                                    header,
                                    SizedBox(
                                      height: isBento ? TpTokens.space4 : TpTokens.sectionGap,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (isLayoutEmpty)
                              SliverPadding(
                                padding: EdgeInsets.fromLTRB(
                                  sidePad,
                                  0,
                                  sidePad,
                                  debugPanel != null ? TpTokens.sectionGap : bottomPad,
                                ),
                                sliver: SliverToBoxAdapter(
                                  child: TpStateCard.empty(
                                    key: const ValueKey('home.empty-widgets'),
                                    icon: TpIcons.dashboard,
                                    title: '主页暂无组件',
                                    message: '可从组件库重新添加所需模块，或一键恢复默认布局。',
                                    primaryActionLabel: '添加组件',
                                    primaryActionIcon: TpIcons.add,
                                    primaryActionSfSymbol: 'plus',
                                    onPrimaryAction: () => _openWidgetGallery(isBento),
                                    secondaryActionLabel: '恢复默认',
                                    secondaryActionIcon: TpIcons.reset,
                                    secondaryActionSfSymbol: 'arrow.counterclockwise',
                                    onSecondaryAction: () => _resetLayout(isBento),
                                  ),
                                ),
                              )
                            else if (isBento)
                              SliverPadding(
                                padding: EdgeInsets.fromLTRB(
                                  sidePad,
                                  0,
                                  sidePad,
                                  bottomPad,
                                ),
                                sliver: SliverToBoxAdapter(
                                  child: HomeBentoEditor(
                                    layout: _desktopLayout,
                                    isEditing: _isEditing,
                                    cardBuilder: buildWidgetCard,
                                    onMoveToSlot: (id, col, slot) => _updateDesktopLayout(
                                      _desktopLayout.moveToSlot(id, col, slot),
                                    ),
                                    onMoveBy: (id, delta) => _updateDesktopLayout(
                                      _desktopLayout.moveBy(id, delta),
                                    ),
                                    onSwapColumn: (id) => _updateDesktopLayout(
                                      _desktopLayout.swapColumn(id),
                                    ),
                                    onRemove: (id) => _removeWidget(id, isBento: true),
                                    onEnterEditMode: () => _enterEditMode(true),
                                    onCampusCardStyleChanged: (style) =>
                                        _setCampusCardStyle(style, isBento: true),
                                    onWidgetSizeChanged: (id, size) =>
                                        _setWidgetSize(id, size, isBento: true),
                                    onConfigureQuickActions: () => _openQuickActionsEditor(storage),
                                    footerWidget: debugPanel,
                                  ),
                                ),
                              )
                            else
                              SliverPadding(
                                padding: EdgeInsets.fromLTRB(
                                  sidePad,
                                  0,
                                  sidePad,
                                  debugPanel != null ? 0 : bottomPad,
                                ),
                                sliver: SliverToBoxAdapter(
                                  child: HomeMobileReorderList(
                                    itemCount: _mobileLayout.order.length,
                                    onReorder: _onMobileReorder,
                                    onReorderStart: _onMobileReorderStart,
                                    onReorderEnd: _onMobileReorderEnd,
                                    proxyDecorator: _buildMobileReorderProxy,
                                    itemBuilder: (context, index) {
                                      final id = _mobileLayout.order[index];
                                      final isLast = index == _mobileLayout.order.length - 1;
                                      return Padding(
                                        key: ValueKey('home.mobile-item-${id.key}'),
                                        padding: EdgeInsets.only(
                                          bottom: isLast ? 0 : TpTokens.sectionGap,
                                        ),
                                        child: HomeEditableCardFrame(
                                          id: id,
                                          index: index,
                                          itemCount: _mobileLayout.order.length,
                                          isEditing: _isEditing,
                                          isDesktopMode: false,
                                          enableReorderDragHandle: _isEditing,
                                          campusCardStyle: id == HomeWidgetId.campusCard
                                              ? _mobileLayout.campusCardStyle
                                              : null,
                                          onCampusCardStyleChanged: (style) => _setCampusCardStyle(
                                            style,
                                            isBento: false,
                                          ),
                                          widgetSize: sizeOf(id),
                                          onSizeChanged: (size) =>
                                              _setWidgetSize(id, size, isBento: false),
                                          onConfigureQuickActions: id == HomeWidgetId.quickActions
                                              ? () => _openQuickActionsEditor(storage)
                                              : null,
                                          onEnterEditMode: () => _enterEditMode(false),
                                          onRemove: () => _removeWidget(id, isBento: false),
                                          child: buildWidgetCard(id),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            if (debugPanel != null && (!isBento || isLayoutEmpty))
                              SliverPadding(
                                padding: EdgeInsets.fromLTRB(
                                  sidePad,
                                  TpTokens.sectionGap,
                                  sidePad,
                                  bottomPad,
                                ),
                                sliver: SliverToBoxAdapter(child: debugPanel),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          ),
        ),
      ),
    );
  }

  static const _dayLabels = ['一', '二', '三', '四', '五', '六', '日'];

  Widget _buildDebugPanel(TpColors colors) {
    final now = _now;
    final minutes = now.hour * 60.0 + now.minute;
    final isOverriding = _debugNow != null;
    final timeFormatted = '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
        '${(minutes.toInt() % 60).toString().padLeft(2, '0')}';

    return TpCard(
      borderColor: colors.dangerRed.withValues(alpha: 0.35),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TpCell(
            icon: TpIcons.bug,
            iconColor: colors.dangerRed,
            title: 'Debug: Time Override',
            subtitle: isOverriding ? '周${_dayLabels[now.weekday - 1]} $timeFormatted' : 'Real time',
            trailing: Icon(
              _debugPanelExpanded ? TpIcons.close : TpIcons.sliders,
              size: TpTokens.iconS,
              color: colors.textMuted,
            ),
            onTap: () => setState(() {
              _debugPanelExpanded = !_debugPanelExpanded;
            }),
          ),
          AnimatedCrossFade(
            duration: appAnimationDuration(context, TpTokens.durationNormal),
            crossFadeState:
                _debugPanelExpanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Padding(
              padding: const EdgeInsets.fromLTRB(
                TpTokens.cardPaddingHorizontal,
                0,
                TpTokens.cardPaddingHorizontal,
                TpTokens.cardPaddingHorizontal,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const TpDivider(),
                  const SizedBox(height: TpTokens.space3),
                  Text('Time of day', style: TpTypography.cardMeta(colors)),
                  Row(
                    children: [
                      Text(
                        timeFormatted,
                        style: TpTypography.itemTitle(colors).copyWith(
                          fontFeatures: TpTypography.tabularFigures,
                        ),
                      ),
                      const SizedBox(width: TpTokens.space2),
                      Expanded(
                        child: AdaptiveSlider(
                          value: minutes,
                          min: 0,
                          max: 1439,
                          divisions: 1439,
                          semanticLabel: 'Time of day',
                          onChanged: _debugSetTime,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: TpTokens.space2),
                  Text(
                    'Day (周${_dayLabels[now.weekday - 1]} ${DateFormat('MM/dd').format(now)})',
                    style: TpTypography.cardMeta(colors),
                  ),
                  const SizedBox(height: TpTokens.space2),
                  Wrap(
                    spacing: TpTokens.space2,
                    runSpacing: TpTokens.space2,
                    children: [
                      _DebugChip(
                        label: '- Day',
                        icon: TpIcons.chevronLeft,
                        onPressed: () => _debugShiftDay(-1),
                      ),
                      _DebugChip(
                        label: '+ Day',
                        icon: TpIcons.chevronRight,
                        onPressed: () => _debugShiftDay(1),
                      ),
                      _DebugChip(
                        label: 'Replay',
                        icon: TpIcons.refresh,
                        onPressed: _debugReplayStagger,
                      ),
                      _DebugChip(
                        label: 'Reset',
                        icon: TpIcons.close,
                        onPressed: _debugReset,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _CourseStatus { upcoming, soon, ongoing, past }

class _DebugChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  const _DebugChip({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return TpChip(
      label: label,
      icon: icon,
      onTap: onPressed,
    );
  }
}

class _AnimatedEditBarSlot extends StatefulWidget {
  const _AnimatedEditBarSlot({
    required this.visible,
    required this.sidePad,
    required this.topPad,
    required this.child,
  });

  final bool visible;
  final double sidePad;
  final double topPad;
  final Widget child;

  @override
  State<_AnimatedEditBarSlot> createState() => _AnimatedEditBarSlotState();
}

class _AnimatedEditBarSlotState extends State<_AnimatedEditBarSlot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      value: widget.visible ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 200),
    );
  }

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void didUpdateWidget(covariant _AnimatedEditBarSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) {
      if (_reduceMotion) {
        _ctrl.value = widget.visible ? 1.0 : 0.0;
      } else if (widget.visible) {
        unawaited(_ctrl.forward());
      } else {
        unawaited(_ctrl.reverse());
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        final raw = _ctrl.value;
        if (!widget.visible && raw <= 0.001) {
          return const SizedBox.shrink();
        }
        final t = _ctrl.status == AnimationStatus.reverse
            ? Curves.easeOutCubic.transform(raw)
            : TgMotion.easeOutQuint.transform(raw);
        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: t.clamp(0.0, 1.0),
            child: Opacity(
              opacity: Curves.easeOut.transform(raw).clamp(0.0, 1.0),
              child: Transform.translate(
                offset: Offset(0, (1.0 - t) * -8.0),
                child: Transform.scale(
                  scale: lerpDouble(0.96, 1.0, t)!,
                  alignment: Alignment.topCenter,
                  child: Padding(
                    key: const ValueKey('home.edit-bar-slot'),
                    padding: EdgeInsets.fromLTRB(
                      widget.sidePad,
                      widget.topPad,
                      widget.sidePad,
                      TpTokens.space2,
                    ),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}

class _HomeEditBar extends StatelessWidget {
  const _HomeEditBar({
    required this.isBento,
    required this.onOpenGallery,
    required this.onDone,
  });

  final bool isBento;
  final VoidCallback onOpenGallery;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpCard(
      key: const ValueKey('home.edit-bar'),
      padding: const EdgeInsets.symmetric(
        horizontal: TpTokens.space3,
        vertical: TpTokens.space2,
      ),
      child: Row(
        children: [
          Icon(TpIcons.dashboard, size: TpTokens.iconS, color: colors.brandInk),
          const SizedBox(width: TpTokens.space2),
          Expanded(
            child: isBento
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '编辑主页',
                        style: TpTypography.itemTitle(colors).copyWith(fontSize: 13.5),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '拖动卡片调整栏位与顺序',
                        style: TpTypography.itemMeta(colors),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  )
                : Text(
                    '编辑主页',
                    style: TpTypography.itemTitle(colors).copyWith(fontSize: 14),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
          const SizedBox(width: TpTokens.space2),
          TpButton(
            key: const ValueKey('home.open-gallery'),
            label: '组件',
            icon: TpIcons.add,
            variant: TpButtonVariant.secondary,
            size: TpButtonSize.small,
            pill: true,
            onPressed: () {
              unawaited(AppHaptics.play(AppHaptics.lightImpact));
              onOpenGallery();
            },
          ),
          const SizedBox(width: TpTokens.space2),
          TpButton(
            key: const ValueKey('home.edit-done'),
            label: '完成',
            variant: TpButtonVariant.primary,
            size: TpButtonSize.small,
            pill: true,
            onPressed: () {
              unawaited(AppHaptics.play(AppHaptics.lightImpact));
              onDone();
            },
          ),
        ],
      ),
    );
  }
}
