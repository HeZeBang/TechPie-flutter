import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

import '../components/components.dart';
import '../models/assignment.dart';
import '../models/campus_identity.dart';
import '../models/course.dart';
import '../models/course_table.dart';
import '../models/custom_course.dart';
import '../models/exam_course.dart';
import '../services/assignment_service.dart';
import '../services/auth_service.dart';
import '../services/calendar/calendar_importer.dart';
import '../services/ics/ics_export_service.dart';
import '../services/ics/ics_file_saver.dart';
import '../services/schedule_service.dart';
import '../services/service_provider.dart';
import '../services/storage_service.dart';
import '../services/third_party_auth_service.dart';
import '../theme/theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/adaptive_motion.dart';
import '../utils/haptics.dart';
import '../utils/motion.dart';
import '../utils/platform.dart';
import '../widgets/adaptive_alert_dialog.dart';
import '../widgets/adaptive_button.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_option_sheet.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_popup_menu_button.dart';
import '../widgets/adaptive_progress_indicator.dart';
import '../widgets/adaptive_select.dart';
import '../widgets/adaptive_text_input_dialog.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/app_shell/desktop/desktop_shell.dart';
import '../widgets/app_shell/desktop/desktop_workbench_chrome.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/course_block_label.dart';
import '../widgets/course_detail_panel.dart';
import '../widgets/desktop_popup.dart';
import '../widgets/desktop_select_popover.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import '../widgets/page_refresh.dart';
import '../widgets/schedule_picker_sheet.dart';
import '../widgets/tg_context_menu.dart';
import '../widgets/uni_auth_login.dart';
import 'custom_course_editor_page.dart';
import 'deadline_detail_sheet.dart';
import 'third_party_accounts_page.dart';

/// What an empty week actually is, given what the timetable knows about itself.
///
/// Split out and kept pure so it can be tested without building the app: these
/// three states are the difference between a page that is working and a page that
/// looks broken, and the wrong answer reads as a fact the app invented.
enum EmptyWeekState {
  /// Nothing fetched yet — a fresh login, or a binding whose fetch is in flight.
  loading,

  /// A fetch ran and failed. Refreshing lets the user retry.
  failed,

  /// The timetable is in hand, and this week is genuinely empty.
  noClasses,
}

EmptyWeekState emptyWeekStateOf({
  required bool hasSemester,
  required bool hasError,
}) {
  if (hasError) return EmptyWeekState.failed;
  if (!hasSemester) return EmptyWeekState.loading;
  return EmptyWeekState.noClasses;
}

class SchedulePage extends StatefulWidget {
  const SchedulePage({super.key});

  @override
  State<SchedulePage> createState() => _SchedulePageState();
}

enum _ScheduleViewMode { week, agenda }

class _SchedulePageState extends State<SchedulePage> {
  static const _returnToTodaySize = 48.0;

  final IcsExportService _icsExport = IcsExportService();
  late ScheduleService _schedule;
  late AssignmentService _assignments;
  late AuthService _auth;
  late ThirdPartyAuthService _tpAuth;
  late StorageService _storage;
  List<Course> _courses = [];
  List<Period> _periods = defaultPeriods.toList();
  int _currentWeek = 1;
  bool _initialized = false;
  bool _exportingCalendar = false;
  bool _hasBuiltCourses = false;
  bool _userChangedWeek = false;
  String? _displayedSemesterId;
  DateTime? _displayedTermBegin;
  _ScheduleViewMode _viewMode = _ScheduleViewMode.week;
  int _agendaAnchorWeek = 1;
  final _agendaController = ScrollController(keepScrollOffset: false);
  final _agendaWeekStarts = <int, GlobalKey>{};
  final _agendaTodayStart = GlobalKey();
  int? _agendaTodayWeek;
  bool _agendaUpdateScheduled = false;
  bool _agendaAwayFromToday = false;
  bool _agendaTodayIsAbove = false;

  CourseTable? _displayTable;
  List<CustomCourse> _displayCustomCourses = const [];
  List<ExamAssignment> _semesterExams = const [];
  bool _assignmentsLoading = false;
  final _weekCourses = <(int, bool), List<Course>>{};
  final _agendaDays = <(int, bool), Map<int, List<Course>>>{};

  // Settings (persisted via StorageService; null weekend override uses
  // smart auto-visibility based on whether the active semester has classes
  // or exams on that day).
  bool? _showSaturdayOverride;
  bool? _showSundayOverride;
  bool _showGhostCourses = false;

  bool get _showSaturday => _showSaturdayOverride ?? _semesterHasCoursesOnDay(6);
  bool get _showSunday => _showSundayOverride ?? _semesterHasCoursesOnDay(7);

  bool _semesterHasCoursesOnDay(int dayOfWeek) {
    final table = _schedule.courseTable;
    if (table != null) {
      for (final course in table.courses) {
        if (course.times.containsKey(dayOfWeek)) return true;
        final dates = course.dates;
        if (dates != null && dates.any((d) => d.weekday == dayOfWeek)) {
          return true;
        }
      }
    }
    for (final custom in _displayCustomCourses) {
      if (custom.effectiveWeekdays.contains(dayOfWeek)) return true;
    }
    for (final exam in _semesterExams) {
      if (exam.due.weekday == dayOfWeek) return true;
    }
    return false;
  }

  // Animation: track slide direction for week transitions
  // 1 = forward (next week), -1 = backward (previous week), 0 = no slide
  int _slideDirection = 0;

  /// Created once the week to show is known: a controller that starts on page
  /// 0 draws week 1 for the first frames of the first visit, before the jump
  /// to the current week lands — most visibly at the weekend, which week 1
  /// and the current week rarely share.
  late final PageController _weekPageController;

  /// The week an in-flight [animateToPage] is heading for; see
  /// [_onWeekPageChanged].
  int? _pagerTargetWeek;
  final GlobalKey _viewSettingsAnchorKey = GlobalKey();
  final _shortcutFocus = FocusNode(debugLabel: 'Schedule shortcuts');
  final _clock = ValueNotifier(DateTime.now());
  Timer? _clockTimer;
  bool _tabActive = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      final services = ServiceProvider.of(context);
      _schedule = services.scheduleService;
      _assignments = services.assignmentService;
      _auth = services.authService;
      _tpAuth = services.thirdPartyAuthService;
      _storage = services.storageService;
      _viewMode =
          _storage.scheduleViewMode == 'agenda' ? _ScheduleViewMode.agenda : _ScheduleViewMode.week;
      _showSaturdayOverride = _storage.scheduleShowSaturday;
      _showSundayOverride = _storage.scheduleShowSunday;
      _showGhostCourses = _storage.scheduleShowGhostCourses;
      _agendaController.addListener(_scheduleAgendaWeekUpdate);
      _schedule.addListener(_onScheduleChanged);
      _assignments.addListener(_onAssignmentsChanged);
      _auth.addListener(_onAuthChanged);
      _tpAuth.addListener(_onAuthChanged);
      _loadData();
      _weekPageController = PageController(initialPage: _currentWeek - 1);
    }
    final tabActive = TickerMode.valuesOf(context).enabled;
    if (tabActive != _tabActive) {
      _tabActive = tabActive;
      if (tabActive) {
        _updateClock();
        if (isDesktop()) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _tabActive && (ModalRoute.of(context)?.isCurrent ?? true)) {
              _shortcutFocus.requestFocus();
            }
          });
        }
      } else {
        _clockTimer?.cancel();
      }
    }
  }

  void _updateClock() {
    final now = DateTime.now();
    _clock.value = now;
    final untilNextMinute = Duration(
      milliseconds: 60000 - now.second * 1000 - now.millisecond,
    );
    _clockTimer = Timer(untilNextMinute, () {
      final previous = _clock.value;
      _updateClock();
      if (!DateUtils.isSameDay(previous, _clock.value)) setState(() {});
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _clock.dispose();
    _shortcutFocus.dispose();
    _weekPageController.dispose();
    _agendaController.dispose();
    _schedule.removeListener(_onScheduleChanged);
    _assignments.removeListener(_onAssignmentsChanged);
    _auth.removeListener(_onAuthChanged);
    _tpAuth.removeListener(_onAuthChanged);
    super.dispose();
  }

  void _onAuthChanged() {
    if (mounted) setState(() {});
  }

  void _onScheduleChanged() {
    _rebuildCourses();
  }

  void _onAssignmentsChanged() {
    final exams = _readSemesterExams();
    final loading = _assignments.loading;
    if (!listEquals(exams, _semesterExams)) {
      _rebuildCourses(exams: exams);
    } else if (loading != _assignmentsLoading && mounted) {
      setState(() => _assignmentsLoading = loading);
    }
  }

  void _loadData() {
    _rebuildCourses();
  }

  Future<void> _refresh() async {
    final auth = ServiceProvider.of(context).authService;
    if (!auth.isLoggedIn) return;
    await _schedule.fetchAll();
    await _assignments.fetchPlatform('exam');
    if (!mounted) return;
    final hasError = _schedule.error != null || _assignments.platformErrors.containsKey('exam');
    showAdaptiveFeedback(
      context: context,
      message: hasError ? '刷新失败' : '已刷新',
      style: hasError ? AdaptiveFeedbackStyle.error : AdaptiveFeedbackStyle.success,
      duration: const Duration(seconds: 2),
    );
  }

  /// The fetched timetable with the user's own sessions folded in, through the
  /// same week filter and ghost toggle as any other course.
  List<Course> _coursesForWeek(int week) => _weekCourses.putIfAbsent(
    (week, _showGhostCourses),
    () => _prepareWeekCourses(week),
  );

  List<Course> _prepareWeekCourses(int week) {
    final table = _displayTable;
    final fetched = table == null
        ? const <Course>[]
        : eamsToDisplayCourses(
            table.courses,
            week,
            includeGhosts: _showGhostCourses,
            timetablePeriods: _periods,
            colorScope: table.courses,
          );
    final withCustom = withCustomCourses(
      fetched,
      _displayCustomCourses,
      week,
      _schedule.termBegin,
      includeGhosts: _showGhostCourses,
      periods: _periods,
    );
    return withExamCourses(
      withCustom,
      _semesterExams,
      week,
      _schedule.termBegin,
      includeGhosts: _showGhostCourses,
      periods: _periods,
    );
  }

  Map<int, List<Course>> _agendaDaysForWeek(int week) => _agendaDays.putIfAbsent(
    (week, _showGhostCourses),
    () {
      final days = <int, List<Course>>{};
      for (final course in _coursesForWeek(week)) {
        (days[course.dayOfWeek] ??= []).add(course);
      }
      for (final courses in days.values) {
        courses.sort((a, b) => a.gridStart.compareTo(b.gridStart));
      }
      return days;
    },
  );

  List<ExamAssignment> _readSemesterExams() => examsForSemester(
        _assignments.visibleAssignments,
        _schedule.selectedSemesterId,
      );

  void _rebuildCourses({List<ExamAssignment>? exams}) {
    if (!mounted) return;
    final previousWeek = _currentWeek;
    setState(() {
      if (exams == null) {
        _displayTable = _schedule.fullCourseTable ?? _schedule.courseTable;
        _displayCustomCourses = _schedule.customCourses;
      }
      _semesterExams = exams ?? _readSemesterExams();
      _assignmentsLoading = _assignments.loading;
      _weekCourses.clear();
      _agendaDays.clear();
      final sameSemester = _hasBuiltCourses && _displayedSemesterId == _schedule.selectedSemesterId;
      if (!sameSemester) _userChangedWeek = false;
      final preserveWeek =
          sameSemester && (_userChangedWeek || _displayedTermBegin == _schedule.termBegin);
      final initialWeek = !_schedule.isTodayInTerm ? 1 : _schedule.currentWeek();
      _currentWeek =
          (preserveWeek ? _currentWeek : initialWeek).clamp(1, _schedule.totalWeeks).toInt();
      if (!preserveWeek) {
        _agendaAnchorWeek = _currentWeek;
        _agendaAwayFromToday = false;
      }
      _hasBuiltCourses = true;
      _displayedSemesterId = _schedule.selectedSemesterId;
      _displayedTermBegin = _schedule.termBegin;
      final table = _displayTable;
      _periods = table != null && table.periods.isNotEmpty
          ? table.periods.map((p) => p.toPeriod()).toList()
          : defaultPeriods.toList();
      _courses = _coursesForWeek(_currentWeek);
    });
    if (_currentWeek != previousWeek) {
      final targetPage = _currentWeek - 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_weekPageController.hasClients || _currentWeek - 1 != targetPage) {
          return;
        }
        if (_weekPageController.page != targetPage) _weekPageController.jumpToPage(targetPage);
      });
    }
  }

  void _previousWeek() {
    _setWeek(_currentWeek - 1);
  }

  void _nextWeek() {
    _setWeek(_currentWeek + 1);
  }

  void _goToCurrentWeek() {
    final computedWeek = _schedule.currentWeek().clamp(1, _schedule.totalWeeks).toInt();

    _setWeek(computedWeek);
    _userChangedWeek = false;
  }

  void _setWeek(int week) {
    final target = week.clamp(1, _schedule.totalWeeks).toInt();
    if (target != _currentWeek) _userChangedWeek = true;
    if (_viewMode == _ScheduleViewMode.agenda) {
      _jumpToAgendaWeek(target);
      return;
    }
    _setCurrentWeek(target);
    if (!_weekPageController.hasClients) return;
    _pagerTargetWeek = target;
    unawaited(
      _weekPageController
          .animateToPage(
        target - 1,
        duration: appAnimationDuration(
          context,
          const Duration(milliseconds: 280),
        ),
        curve: appAnimationCurve(Curves.easeOutCubic),
      )
          .whenComplete(() {
        if (_pagerTargetWeek == target) _pagerTargetWeek = null;
      }),
    );
  }

  /// The pager reports every page it passes, including the ones an
  /// [animateToPage] only flies over. The week is already set to where that
  /// animation is going, so those intermediate pages must not overwrite it —
  /// otherwise the title (and the 回到本周 button) lands on the target, jumps
  /// back to the next page the animation crosses, and counts down to the
  /// target again. A drag that takes over ends the animation, which clears
  /// the target, so the pager drives the week again from then on.
  void _onWeekPageChanged(int index) {
    final target = _pagerTargetWeek;
    if (target != null && index + 1 != target) return;
    if (index + 1 == _currentWeek) return;
    _userChangedWeek = true;
    _setCurrentWeek(index + 1);
  }

  void _setCurrentWeek(int week, {bool playHaptics = true}) {
    final old = _currentWeek;
    final next = week.clamp(1, _schedule.totalWeeks).toInt();
    if (playHaptics && next != old) {
      unawaited(AppHaptics.play(AppHaptics.selection));
    }
    setState(() {
      _currentWeek = next;
      _slideDirection = _currentWeek > old ? 1 : (_currentWeek < old ? -1 : 0);
      _filterCoursesForWeek();
    });
  }

  void _filterCoursesForWeek() {
    _courses = _coursesForWeek(_currentWeek);
  }

  DateTime? _weekStartForWeek(int week) {
    final termBegin = _schedule.termBegin;
    if (termBegin == null) return null;
    return termBegin.add(Duration(days: (week - 1) * 7 - (termBegin.weekday - 1)));
  }

  double? _agendaOffset(GlobalKey? key) {
    final target = key?.currentContext?.findRenderObject();
    if (target == null || !target.attached) return null;
    return RenderAbstractViewport.maybeOf(target)?.getOffsetToReveal(target, 0).offset;
  }

  ScrollPosition? get _agendaScrollPosition {
    if (!AdaptiveNavigationScaffold.coordinatesPrimaryScroll()) {
      return _agendaController.hasClients ? _agendaController.position : null;
    }
    final ctx = _agendaTodayStart.currentContext ??
        _agendaWeekStarts[_agendaAnchorWeek]?.currentContext ??
        _agendaWeekStarts.values
            .map((k) => k.currentContext)
            .firstWhere((c) => c != null, orElse: () => null);
    return ctx == null ? null : Scrollable.maybeOf(ctx)?.position;
  }

  void _jumpToAgendaWeek(int week) {
    final position = _agendaScrollPosition;
    if (position == null) return;
    final start = week == _agendaTodayWeek ? _agendaTodayStart : _agendaWeekStarts[week];
    final offset = _agendaOffset(start);
    if (offset == null) _agendaAnchorWeek = week;
    _setCurrentWeek(week);
    if (offset == null) return;
    position.jumpTo(offset.clamp(position.minScrollExtent, position.maxScrollExtent).toDouble());
  }

  void _scheduleAgendaWeekUpdate() {
    if (_agendaUpdateScheduled) return;
    _agendaUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _agendaUpdateScheduled = false;
      if (!mounted || _viewMode != _ScheduleViewMode.agenda) return;
      final position = _agendaScrollPosition;
      if (position == null || !position.hasContentDimensions) return;
      final actualCurrentWeek = _schedule.currentWeek().clamp(1, _schedule.totalWeeks).toInt();
      var visibleWeek = _currentWeek;
      int? firstWeek;
      double? firstOffset;
      for (var week = _schedule.totalWeeks; week >= 1; week--) {
        final offset = _agendaOffset(_agendaWeekStarts[week]);
        if (offset == null) continue;
        firstWeek = week;
        firstOffset = offset;
        if (offset <= position.pixels + 0.5) {
          visibleWeek = week;
          break;
        }
      }
      if (firstWeek != null && firstOffset != null && position.pixels < firstOffset) {
        visibleWeek = firstWeek;
      }
      final todayOffset = _agendaOffset(_agendaTodayStart);
      final awayFromToday = todayOffset != null
          ? (position.pixels - todayOffset).abs() >= _returnToTodaySize
          : visibleWeek != actualCurrentWeek;
      final todayIsAbove = todayOffset != null
          ? todayOffset < position.pixels
          : actualCurrentWeek < visibleWeek;
      final nextWeek = visibleWeek.clamp(1, _schedule.totalWeeks).toInt();
      final weekChanged = nextWeek != _currentWeek;
      if (awayFromToday != _agendaAwayFromToday ||
          todayIsAbove != _agendaTodayIsAbove ||
          weekChanged) {
        setState(() {
          _agendaAwayFromToday = awayFromToday;
          _agendaTodayIsAbove = todayIsAbove;
          if (weekChanged) {
            final old = _currentWeek;
            _currentWeek = nextWeek;
            _slideDirection = nextWeek > old ? 1 : -1;
            _filterCoursesForWeek();
          }
        });
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _showSemesterPicker() {
    final info = _schedule.semesterInfo;
    if (info == null || info.semesters.isEmpty) return;

    unawaited(() async {
      final value = await showSemesterPickerSheet(
        context: context,
        info: info,
        initialSemesterId: _schedule.selectedSemesterId,
      );
      if (value != null && mounted) await _schedule.selectSemester(value);
    }());
  }

  void _showWeekPicker({bool showAdjacentWeeks = false}) {
    // Desktop is handled directly by _DesktopWeekTitleMenu.
    if (usesSidebarLayout(context) && _viewMode != _ScheduleViewMode.agenda) return;

    final computedWeek = _schedule.currentWeek().clamp(1, _schedule.totalWeeks).toInt();
    final isInTerm = _schedule.isTodayInTerm;
    unawaited(
      AdaptiveNavigationScaffold.showSheet<void>(
        context: context,
        useRootNavigator: true,
        expandable: true,
        scrollBuilder: (context, scrollController, contentPadding) {
          final sheetTheme = Theme.of(context);
          final colors = context.tpColors;

          return StatefulBuilder(
            builder: (context, setModalState) {
              final isViewingCurrentWeek = isInTerm && _currentWeek == computedWeek;

              void selectWeek(int week) {
                _setWeek(week);
                setModalState(() {});
                Navigator.pop(context);
              }

              void goToCurrentWeek() {
                _setWeek(computedWeek);
                setModalState(() {});
                Navigator.pop(context);
              }

              return Padding(
                padding: EdgeInsets.fromLTRB(
                  contentPadding.left,
                  contentPadding.top,
                  contentPadding.right,
                  0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '选择周数',
                            style: sheetTheme.textTheme.titleLarge,
                          ),
                        ),
                        if (!showAdjacentWeeks && !isViewingCurrentWeek) ...[
                          const SizedBox(width: 8),
                          TpButton(
                            variant: TpButtonVariant.secondary,
                            size: TpButtonSize.small,
                            onPressed: goToCurrentWeek,
                            icon: TpIcons.calendarCheck,
                            label: '回到本周',
                          ),
                        ],
                      ],
                    ),
                    if (showAdjacentWeeks)
                      Wrap(
                        spacing: TpTokens.space2,
                        children: [
                          TpButton(
                            variant: TpButtonVariant.text,
                            size: TpButtonSize.small,
                            onPressed:
                                _currentWeek > 1 ? () => selectWeek(_currentWeek - 1) : null,
                            label: '上一周',
                          ),
                          TpButton(
                            variant: TpButtonVariant.text,
                            size: TpButtonSize.small,
                            onPressed: _currentWeek < _schedule.totalWeeks
                                ? () => selectWeek(_currentWeek + 1)
                                : null,
                            label: '下一周',
                          ),
                        ],
                      ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.builder(
                        controller: scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.only(bottom: contentPadding.bottom),
                        itemCount: _schedule.totalWeeks,
                        itemBuilder: (context, index) {
                          final week = index + 1;
                          final selected = week == _currentWeek;
                          final isActualCurrentWeek = isInTerm && week == computedWeek;

                          return TpCell(
                            leading: selected
                                ? Icon(
                                    TpIcons.check,
                                    size: TpTokens.iconM,
                                    color: colors.brandInk,
                                  )
                                : const SizedBox(width: TpTokens.iconM),
                            title: '第 $week 周',
                            subtitle: isActualCurrentWeek ? '本周' : null,
                            onTap: () => selectWeek(week),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  List<int> get _visibleDayIndices {
    final days = <int>[1, 2, 3, 4, 5];
    if (_showSaturday) days.add(6);
    if (_showSunday) days.add(7);
    return days;
  }

  String get _semesterLabel {
    final info = _schedule.semesterInfo;
    final id = _schedule.selectedSemesterId;
    if (info != null && id != null) {
      return info.findSemesterLabel(id) ?? '';
    }
    return '';
  }

  String get _icsFileName {
    final semesterId = _schedule.selectedSemesterId ?? 'schedule';
    final safe = semesterId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return 'course_table_$safe.ics';
  }

  String get _defaultCalendarName => _semesterLabel.isEmpty ? '课程表' : _semesterLabel;

  void _startExportCalendar() {
    if (_exportingCalendar) return;
    unawaited(_exportCalendar());
  }

  Future<void> _exportCalendar() async {
    final table = _schedule.fullCourseTable;
    final termBegin = _schedule.termBegin;
    if (table == null || _exportingCalendar) return;
    final customCourses = _schedule.customCourses;
    final exams = _semesterExams;
    if (termBegin == null &&
        !table.courses.any((course) => course.dates?.isNotEmpty == true) &&
        !customCourses.any((course) => course.isOneOff) &&
        exams.isEmpty) {
      showAdaptiveFeedback(
        context: context,
        message: '缺少学期日历和上课日期，无法导出课表',
        style: AdaptiveFeedbackStyle.info,
      );
      return;
    }

    final fileName = _icsFileName;
    final calendarName = supportsDirectCalendarImport()
        ? await _promptCalendarName(initialValue: _defaultCalendarName)
        : _defaultCalendarName;
    if (!mounted || calendarName == null || calendarName.trim().isEmpty) return;

    Future<SavedIcsFile> saveCalendarFile(IcsSaveLocation location) => _icsExport.saveCalendar(
          table: table,
          termBegin: termBegin,
          fileName: fileName,
          location: location,
          calendarName: calendarName,
          customCourses: customCourses,
          exams: exams,
        );

    final missingDates = termBegin == null &&
        (table.courses.any((course) => course.dates == null) ||
            customCourses.any((course) => !course.isOneOff));
    final exportNote = missingDates ? '（仅含日期已知的课程）' : '';

    setState(() {
      _exportingCalendar = true;
    });
    await WidgetsBinding.instance.endOfFrame;

    try {
      if (supportsDirectCalendarImport()) {
        try {
          final events = await _icsExport.buildCalendarEventPayloads(
            table: table,
            termBegin: termBegin,
            customCourses: customCourses,
            exams: exams,
          );
          final imported = await CalendarImporter.importCalendarEvents(
            events,
            calendarName: calendarName,
          );
          if (!mounted) return;
          showAdaptiveFeedback(
            context: context,
            message: imported > 0 ? '日历“$calendarName”已包含 $imported 个日程$exportNote' : '没有可导入的日程',
            style: imported > 0 ? AdaptiveFeedbackStyle.success : AdaptiveFeedbackStyle.info,
          );
          return;
        } catch (_) {
          final fallbackFile = await saveCalendarFile(IcsSaveLocation.downloads);
          if (!mounted) return;
          showAdaptiveFeedback(
            context: context,
            message: fallbackFile.filePath != null
                ? '导入失败，已导出到下载目录$exportNote\n${fallbackFile.filePath}'
                : '导入失败，ICS 文件已创建$exportNote',
            style: AdaptiveFeedbackStyle.info,
          );
          return;
        }
      }

      final saved = await saveCalendarFile(IcsSaveLocation.temporary);

      bool launched = false;
      if (saved.filePath != null) {
        try {
          final result = await OpenFilex.open(
            saved.filePath!,
            type: 'text/calendar',
          );
          launched = result.type == ResultType.done;
        } catch (e) {
          launched = false;
        }
      }

      if (!launched && saved.launchUri != null) {
        try {
          launched = await launchUrl(
            saved.launchUri!,
            mode: LaunchMode.externalApplication,
          );
        } catch (e) {
          launched = false;
        }
      }

      if (!launched && mounted) {
        SavedIcsFile fallbackFile = saved;
        try {
          fallbackFile = await saveCalendarFile(IcsSaveLocation.downloads);
        } catch (_) {
          fallbackFile = saved;
        }
        if (!mounted) return;

        showAdaptiveFeedback(
          context: context,
          message: fallbackFile.filePath != null
              ? '已导出到下载目录$exportNote\n${fallbackFile.filePath}'
              : 'ICS 文件已创建$exportNote',
          style: AdaptiveFeedbackStyle.info,
        );
        return;
      }

      if (!mounted) return;
      showAdaptiveFeedback(
        context: context,
        message: '课表导出操作成功$exportNote',
        style: AdaptiveFeedbackStyle.success,
      );
    } catch (_) {
      if (!mounted) return;
      showAdaptiveFeedback(
        context: context,
        message: '导出课表失败',
        style: AdaptiveFeedbackStyle.error,
      );
    } finally {
      if (mounted) {
        setState(() {
          _exportingCalendar = false;
        });
      }
    }
  }

  Future<String?> _promptCalendarName({required String initialValue}) async {
    return showAdaptiveTextInputDialog(
      context: context,
      title: '请输入日历名称',
      fieldLabel: '日历名',
      hintText: '例如：2025-2026 春季学期',
      initialValue: initialValue,
      confirmLabel: '导入',
      trimResult: true,
    );
  }

  KeyEventResult _handleWeekShortcut(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        !_auth.isLoggedIn ||
        !_tpAuth.hasIdsBinding ||
        hasDesktopPopover(context) ||
        DesktopWorkbenchChrome.isTextInputFocused()) {
      return KeyEventResult.ignored;
    }

    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed || keyboard.isShiftPressed) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (!keyboard.isMetaPressed && !keyboard.isControlPressed) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        _previousWeek();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        _nextWeek();
        return KeyEventResult.handled;
      }
    }
    final returnModifier = isMacOs()
        ? keyboard.isMetaPressed && !keyboard.isControlPressed
        : keyboard.isControlPressed && !keyboard.isMetaPressed;
    if (returnModifier && key == LogicalKeyboardKey.keyT && _schedule.isTodayInTerm) {
      _goToCurrentWeek();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final page = _buildPage(context);
    if (!isDesktop()) return page;
    return Focus(
      focusNode: _shortcutFocus,
      onKeyEvent: _handleWeekShortcut,
      child: page,
    );
  }

  Widget _buildPage(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.tpColors;
    final today = _clock.value;
    final sp = ServiceProvider.of(context);
    final auth = sp.authService;
    final tpAuth = sp.thirdPartyAuthService;
    final isInTerm = _schedule.isTodayInTerm;
    final actualCurrentWeek = _schedule.currentWeek().clamp(1, _schedule.totalWeeks).toInt();
    final isViewingCurrentWeek = isInTerm && _currentWeek == actualCurrentWeek;
    final isAgenda = _viewMode == _ScheduleViewMode.agenda;
    final showToday = isAgenda &&
        isInTerm &&
        auth.isLoggedIn &&
        tpAuth.hasIdsBinding &&
        (!isViewingCurrentWeek || _agendaAwayFromToday);
    final todayIsAbove =
        _agendaAwayFromToday ? _agendaTodayIsAbove : actualCurrentWeek < _currentWeek;

    return AdaptiveNavigationScaffold(
      extendBodyBehindAppBar: AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      insetBodyTop: true,
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: '第 $_currentWeek 周',
          subtitle: _semesterLabel.isEmpty ? null : _semesterLabel,
          largeTitleMode: true,
          onTitlePressed: () => _showWeekPicker(showAdjacentWeeks: true),
          trailingItems: [
            IosNativeNavigationBarItem(
              id: 'currentWeek',
              sfSymbol: 'calendar.badge.clock',
              hidden: isAgenda || !isInTerm || isViewingCurrentWeek,
              accessibilityLabel: '回到本周',
              placementGroup: 'week-actions',
            ),
            IosNativeNavigationBarItem(
              id: 'settings',
              sfSymbol: 'ellipsis',
              accessibilityLabel: '视图设置',
              menuItems: [
                if (isAgenda && auth.isLoggedIn && tpAuth.hasIdsBinding)
                  const IosNativeNavigationBarMenuItem(
                    value: 'refresh',
                    title: '刷新课表',
                    sfSymbol: 'arrow.clockwise',
                  ),
                const IosNativeNavigationBarMenuItem(
                  value: 'semester',
                  title: '切换学期',
                  sfSymbol: 'calendar',
                ),
                const IosNativeNavigationBarMenuItem(
                  value: 'source',
                  title: '课表来源',
                  sfSymbol: 'tray.2',
                ),
                IosNativeNavigationBarMenuItem(
                  value: 'saturday',
                  title: '显示周六',
                  sfSymbol: _showSaturday ? 'checkmark.circle.fill' : 'circle',
                  checked: _showSaturday,
                ),
                IosNativeNavigationBarMenuItem(
                  value: 'sunday',
                  title: '显示周日',
                  sfSymbol: _showSunday ? 'checkmark.circle.fill' : 'circle',
                  checked: _showSunday,
                ),
                IosNativeNavigationBarMenuItem(
                  value: 'ghost',
                  title: '显示非本周课程',
                  sfSymbol: _showGhostCourses ? 'eye' : 'eye.slash',
                  checked: _showGhostCourses,
                ),
                IosNativeNavigationBarMenuItem(
                  value: '__export_section__',
                  title: '',
                  displayInline: true,
                  children: [
                    if (_canAddCustomCourses)
                      const IosNativeNavigationBarMenuItem(
                        value: 'addCustom',
                        title: '添加课程',
                        sfSymbol: 'plus.rectangle.on.rectangle',
                      ),
                    IosNativeNavigationBarMenuItem(
                      value: 'exportCalendar',
                      title: _exportingCalendar ? '正在导出…' : '导出课表',
                      sfSymbol: _exportingCalendar
                          ? 'arrow.triangle.2.circlepath'
                          : 'square.and.arrow.up',
                    ),
                  ],
                ),
              ],
            ),
          ],
          onItemPressed: (id) {
            if (id == 'currentWeek') {
              _goToCurrentWeek();
            }
          },
          onMenuSelected: (_, value) => _onMenuSelected(value),
        ),
        material: () => BlurredAppBar(
          flat: true,
          titleSpacing: 16,
          title: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(
                child: usesSidebarLayout(context)
                    ? _DesktopWeekTitleMenu(
                        currentWeek: _currentWeek,
                        semesterLabel: _semesterLabel,
                        slideDirection: _slideDirection,
                        totalWeeks: _schedule.totalWeeks,
                        onWeekChanged: _setWeek,
                      )
                    : TpRipple(
                        borderRadius: BorderRadius.circular(TpTokens.radiusS),
                        rippleAlpha: 0.08,
                        onTap: () => _showWeekPicker(showAdjacentWeeks: isAgenda),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: TpTokens.space1,
                            vertical: TpTokens.space1,
                          ),
                          child: _WeekTitleContent(
                            currentWeek: _currentWeek,
                            semesterLabel: _semesterLabel,
                            slideDirection: _slideDirection,
                            trailingIcon: TpIcons.unfoldMore,
                          ),
                        ),
                      ),
              ),
              if (usesSidebarLayout(context) && !isAgenda && isInTerm && !isViewingCurrentWeek) ...[
                const SizedBox(width: 8),
                TpButton(
                  variant: TpButtonVariant.text,
                  size: TpButtonSize.small,
                  onPressed: _goToCurrentWeek,
                  icon: TpIcons.calendarCheck,
                  label: '回到本周',
                ),
              ],
            ],
          ),
          actions: [
            if (isDesktop()) ...[
              PageRefreshButton(
                onRefresh: _refresh,
                enabled: auth.isLoggedIn && tpAuth.hasIdsBinding,
                refreshing: _schedule.loading || _assignments.loading,
              ),
              const SizedBox(width: TpTokens.space1),
            ],
            if (!isAgenda) ...[
              TpIconButton(
                icon: TpIcons.chevronLeft,
                tooltip: '上一周',
                onPressed: _currentWeek > 1 ? _previousWeek : null,
              ),
              const SizedBox(width: TpTokens.space1),
              TpIconButton(
                icon: TpIcons.chevronRight,
                tooltip: '下一周',
                onPressed: _currentWeek < _schedule.totalWeeks ? _nextWeek : null,
              ),
              const SizedBox(width: TpTokens.space1),
              if (_exportingCalendar)
                TpTooltip(
                  message: '正在导出课表',
                  child: TpGlassSurface(
                    borderRadius: BorderRadius.circular(TpTokens.radiusPill),
                    elevated: false,
                    child: const SizedBox(
                      width: 40,
                      height: 40,
                      child: Center(
                        child: TpCircularProgress(size: 18, strokeWidth: 2),
                      ),
                    ),
                  ),
                )
              else
                TpIconButton(
                  tooltip: '导出课表',
                  onPressed: _startExportCalendar,
                  icon: TpIcons.download,
                ),
              const SizedBox(width: TpTokens.space1),
            ],
            if (usesSidebarLayout(context))
              TpIconButton(
                key: _viewSettingsAnchorKey,
                icon: TpIcons.more,
                tooltip: '视图设置',
                onPressed: _showViewSettingsMenu,
              )
            else
              AdaptivePopupMenuButton<String>(
                key: _viewSettingsAnchorKey,
                icon: TpIcons.more,
                sfSymbol: 'ellipsis',
                tooltip: '视图设置',
                onSelected: _onMenuSelected,
                items: [
                  if (isAgenda) ...[
                    if (!isDesktop())
                      AdaptivePopupMenuItem<String>(
                        value: 'refresh',
                        label: '刷新',
                        icon: TpIcons.refresh,
                        sfSymbol: 'arrow.clockwise',
                        enabled: auth.isLoggedIn &&
                            tpAuth.hasIdsBinding &&
                            !_schedule.loading &&
                            !_assignments.loading,
                      ),
                    AdaptivePopupMenuItem<String>(
                      value: 'exportCalendar',
                      label: _exportingCalendar ? '正在导出课表' : '导出课表',
                      icon: TpIcons.download,
                      sfSymbol: 'square.and.arrow.up',
                      enabled: !_exportingCalendar,
                    ),
                    const AdaptivePopupMenuItem<String>.divider(),
                  ],
                  const AdaptivePopupMenuItem<String>(
                    value: 'semester',
                    label: '切换学期',
                    icon: TpIcons.calendar,
                    sfSymbol: 'calendar',
                  ),
                  const AdaptivePopupMenuItem<String>(
                    value: 'source',
                    label: '课表来源',
                    icon: TpIcons.graduation,
                    sfSymbol: 'tray.2',
                  ),
                  AdaptivePopupMenuItem<String>(
                    value: 'saturday',
                    label: '显示周六',
                    icon: _showSaturday ? TpIcons.checkCircle : TpIcons.circle,
                    sfSymbol: _showSaturday ? 'checkmark.circle.fill' : 'circle',
                    checked: _showSaturday,
                  ),
                  AdaptivePopupMenuItem<String>(
                    value: 'sunday',
                    label: '显示周日',
                    icon: _showSunday ? TpIcons.checkCircle : TpIcons.circle,
                    sfSymbol: _showSunday ? 'checkmark.circle.fill' : 'circle',
                    checked: _showSunday,
                  ),
                  AdaptivePopupMenuItem<String>(
                    value: 'ghost',
                    label: '显示非本周课程',
                    icon: _showGhostCourses ? TpIcons.eye : TpIcons.eyeOff,
                    sfSymbol: _showGhostCourses ? 'eye' : 'eye.slash',
                    checked: _showGhostCourses,
                  ),
                  const AdaptivePopupMenuItem<String>.divider(),
                  AdaptivePopupMenuItem<String>(
                    value: 'addCustom',
                    label: '添加课程',
                    icon: TpIcons.add,
                    sfSymbol: 'plus',
                    enabled: _canAddCustomCourses,
                  ),
                ],
              ),
          ],
        ),
      ),
      body: ColoredBox(
        color: colors.canvas,
        child: !auth.isLoggedIn || !tpAuth.hasIdsBinding
              ? Center(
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
                                borderRadius: BorderRadius.circular(
                                  TpTokens.radiusM,
                                ),
                              ),
                              alignment: Alignment.center,
                              child: Icon(
                                TpIcons.schedule,
                                size: TpTokens.iconL + 4,
                                color: colors.brandInk,
                              ),
                            ),
                            const SizedBox(height: TpTokens.space4),
                            Text(
                              auth.isLoggedIn ? '绑定 IDS 以查看课表' : '登录以查看课表',
                              style: TpTypography.cardTitle(colors).copyWith(fontSize: 16),
                            ),
                            const SizedBox(height: TpTokens.space2),
                            Text(
                              auth.isLoggedIn ? '绑定统一身份认证后即可自动同步学期课表与考试安排' : '登录后可同步课表、自定义课程及日历导出',
                              style: TpTypography.itemMeta(colors),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: TpTokens.space4),
                            AdaptiveButton(
                              label: auth.isLoggedIn ? '去绑定 IDS' : '登录',
                              icon: auth.isLoggedIn ? TpIcons.linkedAccounts : TpIcons.login,
                              sfSymbol: auth.isLoggedIn
                                  ? 'person.crop.circle.badge.plus'
                                  : 'person.crop.circle.badge.checkmark',
                              role: AdaptiveButtonRole.prominent,
                              width: 220,
                              height: 44,
                              onPressed: () {
                                if (auth.isLoggedIn) {
                                  unawaited(
                                    pushAdaptivePage<void>(
                                      context,
                                      builder: (_) => const ThirdPartyAccountsPage(),
                                    ),
                                  );
                                } else {
                                  unawaited(startUniAuthLogin(context));
                                }
                              },
                              accessibilityLabel: auth.isLoggedIn ? '绑定 IDS 账号' : '登录 TechPie',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                )
              : Column(
                  children: [
                    _ScheduleViewBar(
                      viewMode: _viewMode,
                      onChanged: (mode) {
                        if (_viewMode == mode) return;
                        setState(() {
                          _viewMode = mode;
                          if (mode == _ScheduleViewMode.agenda) {
                            _agendaAnchorWeek = _currentWeek;
                            _agendaAwayFromToday = false;
                            _agendaTodayIsAbove =
                                _schedule.currentWeek().clamp(1, _schedule.totalWeeks).toInt() <
                                    _currentWeek;
                          }
                        });
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted && mode == _ScheduleViewMode.agenda) {
                            _scheduleAgendaWeekUpdate();
                          }
                        });
                        unawaited(_storage.setScheduleViewMode(mode.name));
                        if (mode == _ScheduleViewMode.week) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (!mounted || !_weekPageController.hasClients) {
                              return;
                            }
                            _weekPageController.jumpToPage(_currentWeek - 1);
                          });
                        }
                      },
                    ),
                    if (_viewMode == _ScheduleViewMode.agenda) ...[
                      if (_schedule.isGraduate) _buildGraduateControls(theme),
                      if (_schedule.error != null && _schedule.courseTable != null)
                        TpButton(
                          variant: TpButtonVariant.text,
                          size: TpButtonSize.small,
                          icon: TpIcons.info,
                          label: '刷新失败，正在显示上次课表 · 查看原因',
                          onPressed: _showScheduleError,
                        ),
                    ],
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          PageRefreshIndicator(
                            onRefresh: _refresh,
                            notificationPredicate: (notification) =>
                                notification.metrics.axis == Axis.vertical &&
                                notification.depth <= 1,
                            child: _viewMode == _ScheduleViewMode.agenda
                                ? _buildAgendaView(
                                    context,
                                    colors,
                                    today,
                                    todayWeek: isInTerm ? actualCurrentWeek : null,
                                    showToday: showToday,
                                  )
                                : usesHorizontalWeekPaging()
                                    ? ScrollConfiguration(
                                        behavior: ScrollConfiguration.of(context).copyWith(
                                          dragDevices: {
                                            ...ScrollConfiguration.of(context).dragDevices,
                                            PointerDeviceKind.mouse,
                                          },
                                        ),
                                        child: PageView.builder(
                                          controller: _weekPageController,
                                          itemCount: _schedule.totalWeeks,
                                          onPageChanged: _onWeekPageChanged,
                                          itemBuilder: (context, index) {
                                            final week = index + 1;
                                            return _buildScheduleWeek(
                                              context,
                                              theme,
                                              today,
                                              week,
                                              _coursesForWeek(week),
                                            );
                                          },
                                        ),
                                      )
                                    : _buildScheduleWeek(
                                        context,
                                        theme,
                                        today,
                                        _currentWeek,
                                        _courses,
                                        animated: true,
                                      ),
                          ),
                          if (showToday)
                            PositionedDirectional(
                              end: TpTokens.pageHorizontalPadding,
                              bottom: AppShellMetrics.bottomContentPaddingOf(context),
                              child: TpFab(
                                size: _returnToTodaySize,
                                tooltip: '回到今天',
                                icon: todayIsAbove
                                    ? TpIcons.expandLess
                                    : TpIcons.expandMore,
                                onPressed: _goToCurrentWeek,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
      ),
    );
  }

  Widget _buildAgendaView(
    BuildContext context,
    TpColors colors,
    DateTime today, {
    required int? todayWeek,
    required bool showToday,
  }) {
    final todayStart = DateUtils.dateOnly(today);
    final visibleDays = _visibleDayIndices;
    final upcomingExams = _semesterExams
        .where((exam) => !exam.isExpiredAt(today))
        .toList()
      ..sort((a, b) => a.due.compareTo(b.due));
    final hasTimetable = _schedule.semesterInfo != null || _schedule.courseTable != null;
    final emptyState = emptyWeekStateOf(
      hasSemester: hasTimetable,
      hasError: _schedule.error != null,
    );
    final anchorWeek = _agendaAnchorWeek.clamp(1, _schedule.totalWeeks).toInt();
    final weeks =
        hasTimetable ? List.generate(_schedule.totalWeeks, (index) => index + 1) : [anchorWeek];
    final todayWeekStart = todayWeek == null ? null : _weekStartForWeek(todayWeek);
    _agendaTodayWeek = todayWeekStart != null &&
            weeks.contains(todayWeek) &&
            DateUtils.isSameDay(DateUtils.addDaysToDate(todayWeekStart, today.weekday - 1), today)
        ? todayWeek
        : null;
    const todaySection = ValueKey('schedule.agenda.today');
    final bottomPadding = AppShellMetrics.bottomContentPaddingOf(context);

    Widget section(
      Key key,
      GlobalKey start,
      List<Widget> children, {
      required bool last,
    }) {
      final body = Padding(
        key: start,
        padding: EdgeInsets.fromLTRB(
          TpTokens.pageHorizontalPadding,
          TpTokens.space3,
          TpTokens.pageHorizontalPadding,
          last
              ? bottomPadding + (showToday ? _returnToTodaySize + TpTokens.space2 : 0)
              : TpTokens.space3,
        ),
        child: TpPageBody(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      );
      if (!last) return SliverToBoxAdapter(key: key, child: body);
      // Leave enough scroll range for even a short final week to reach the top.
      return SliverLayoutBuilder(
        key: key,
        builder: (context, constraints) => SliverToBoxAdapter(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.viewportMainAxisExtent),
            child: body,
          ),
        ),
      );
    }

    final slivers = <Widget>[];
    for (final week in weeks) {
      final start = _agendaWeekStarts.putIfAbsent(week, GlobalKey.new);
      final weekStart = _weekStartForWeek(week);
      final coursesByDay = _agendaDaysForWeek(week);
      final dayCards = <int, Widget>{
        for (final day in visibleDays)
          if (coursesByDay[day] case final courses?)
            day: _buildAgendaDay(weekStart, today, day, courses),
      };
      final isTodayWeek = week == _agendaTodayWeek;
      final exams = <Widget>[
        if (week == (_agendaTodayWeek ?? anchorWeek) && upcomingExams.isNotEmpty)
          TpCard(
            key: const ValueKey('schedule.upcoming-exams'),
            leadingIcon: TpIcons.graduation,
            title: '近期考试',
            trailing: Text('${upcomingExams.length} 场'),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < upcomingExams.length; i++)
                  _buildUpcomingExamRow(
                    colors,
                    upcomingExams[i],
                    now: today,
                    todayStart: todayStart,
                    showDivider: i < upcomingExams.length - 1,
                  ),
              ],
            ),
          ),
      ];

      slivers.add(
        section(
          ValueKey(week),
          start,
          [
            Semantics(
              header: true,
              child: Padding(
                padding: const EdgeInsets.only(bottom: TpTokens.space3),
                child: Text('第 $week 周', style: TpTypography.cardTitle(colors)),
              ),
            ),
            if (isTodayWeek)
              for (final entry in dayCards.entries)
                if (entry.key < today.weekday) entry.value,
            if (!isTodayWeek) ...[
              ...dayCards.values,
              if (dayCards.isEmpty) _buildAgendaEmptyWeek(colors, emptyState),
              ...exams,
            ],
          ],
          last: !isTodayWeek && week == weeks.last,
        ),
      );
      if (isTodayWeek) {
        final remaining = dayCards.entries.where((entry) => entry.key >= today.weekday);
        slivers.add(
          section(
            todaySection,
            _agendaTodayStart,
            [
              ...remaining.map((entry) => entry.value),
              if (remaining.isEmpty)
                _buildAgendaEmptyWeek(colors, emptyState, hasPastClasses: dayCards.isNotEmpty),
              ...exams,
            ],
            last: week == weeks.last,
          ),
        );
      }
    }

    final agenda = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth == 0 && notification is ScrollUpdateNotification) {
          _scheduleAgendaWeekUpdate();
        }
        return false;
      },
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          if (notification.depth == 0) _scheduleAgendaWeekUpdate();
          return false;
        },
        child: CustomScrollView(
          key: ValueKey(
            (
              _schedule.selectedSemesterId,
              _schedule.termBegin,
              anchorWeek,
              anchorWeek == _agendaTodayWeek,
            ),
          ),
          primary: AdaptiveNavigationScaffold.coordinatesPrimaryScroll(),
          controller: AdaptiveNavigationScaffold.coordinatesPrimaryScroll()
              ? null
              : _agendaController,
          physics: const AlwaysScrollableScrollPhysics(),
          center: anchorWeek == _agendaTodayWeek ? todaySection : ValueKey(anchorWeek),
          slivers: slivers,
        ),
      ),
    );
    return agenda;
  }

  Widget _buildAgendaDay(DateTime? weekStart, DateTime today, int day, List<Course> courses) {
    const dayLabels = ['一', '二', '三', '四', '五', '六', '日'];
    return Builder(
      builder: (context) {
        final colors = context.tpColors;
        final date = weekStart == null ? null : DateUtils.addDaysToDate(weekStart, day - 1);
        final label = '周${dayLabels[day - 1]}';
        return Padding(
          padding: const EdgeInsets.only(bottom: TpTokens.sectionGap),
          child: TpCard(
            title: date == null ? label : '$label · ${date.month}月${date.day}日',
            trailing: DateUtils.isSameDay(date, today)
                ? const TpBadge(label: '今天', tone: TpBadgeTone.brand)
                : Text('${courses.length} 节'),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < courses.length; i++)
                  _buildAgendaCourseRow(
                    context,
                    colors,
                    courses[i],
                    showDivider: i < courses.length - 1,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAgendaEmptyWeek(
    TpColors colors,
    EmptyWeekState state, {
    bool hasPastClasses = false,
  }) {
    if (state == EmptyWeekState.loading) {
      return Semantics(
        label: '正在获取课表',
        child: const ExcludeSemantics(
          child: _ScheduleAgendaSkeleton(),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: TpTokens.sectionGap),
      child: TpCard(
        padding: const EdgeInsets.symmetric(
          horizontal: TpTokens.space5,
          vertical: TpTokens.space6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(TpIcons.schedule, size: TpTokens.iconL + 4, color: colors.textMuted),
            const SizedBox(height: TpTokens.space3),
            Text(
              switch (state) {
                EmptyWeekState.loading => '正在获取课表…',
                EmptyWeekState.failed => '课表加载失败，点击重试',
                EmptyWeekState.noClasses => hasPastClasses ? '本周剩余时间没有课程' : '本周没有课程',
              },
              style: TpTypography.itemTitle(colors),
            ),
            if (state == EmptyWeekState.failed) ...[
              const SizedBox(height: TpTokens.space3),
              TpButton(
                variant: TpButtonVariant.text,
                size: TpButtonSize.small,
                onPressed: _schedule.loading ? null : _refresh,
                icon: TpIcons.refresh,
                label: '重试',
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAgendaCourseRow(
    BuildContext context,
    TpColors colors,
    Course course, {
    required bool showDivider,
  }) {
    final subtitleParts = <String>[
      '${course.startTime}–${course.endTime}',
      if (course.location.isNotEmpty) course.location,
      if (course.teachers != null && course.teachers!.isNotEmpty) course.teachers!,
    ];

    final Widget trailing;
    if (course.source is ExamCourseSource) {
      trailing = const TpBadge(label: '考试', tone: TpBadgeTone.danger);
    } else if (course.isGhost) {
      trailing = const TpBadge(label: '非本周', tone: TpBadgeTone.muted);
    } else if (course.isCustom) {
      trailing = const TpBadge(label: '自定义', tone: TpBadgeTone.info);
    } else {
      final periodLabel = course.startPeriod == course.endPeriod
          ? '第${course.startPeriod}节'
          : '第${course.startPeriod}-${course.endPeriod}节';
      trailing = TpBadge(label: periodLabel, tone: TpBadgeTone.muted);
    }

    return TpAccentRow(
      accentColor: course.source is ExamCourseSource
          ? colors.dangerRed
          : course.color.accentColor(colors.brightness),
      title: course.name,
      subtitle: subtitleParts.join(' · '),
      trailing: trailing,
      opacity: course.isGhost ? 0.45 : 1.0,
      showDivider: showDivider,
      onTap: () => _showCourseDetailSheet(
        context,
        course: course,
        onEditCustomCourse: _editCustomCourse,
      ),
    );
  }

  Widget _buildUpcomingExamRow(
    TpColors colors,
    ExamAssignment exam, {
    required DateTime now,
    required DateTime todayStart,
    required bool showDivider,
  }) {
    final inProgress = exam.isInProgressAt(now);
    final examDay = DateTime(exam.due.year, exam.due.month, exam.due.day);
    final daysLeft = examDay.difference(todayStart).inDays;
    final dateStr = DateFormat('MM/dd HH:mm').format(exam.due);
    final subtitle = [
      dateStr,
      if (exam.location.trim().isNotEmpty) exam.location.trim(),
    ].join(' · ');

    return TpAccentRow(
      accentColor: colors.dangerRed,
      title: exam.title,
      subtitle: subtitle,
      showDivider: showDivider,
      onTap: () => unawaited(openDeadlineDetails(context, exam)),
      trailing: TpBadge(
        label: inProgress
            ? '考试中'
            : (daysLeft <= 0 ? '今天' : '$daysLeft 天后'),
        tone: (inProgress || daysLeft <= 3)
            ? TpBadgeTone.danger
            : TpBadgeTone.warning,
      ),
    );
  }

  /// The week area when there is nothing to draw, which is three different
  /// situations rather than one: a fetch in flight, a fetch that failed, and a
  /// week that is genuinely free. They are worth distinguishing — the first two
  /// look like a broken page if they are reported as the third.
  Widget _buildEmptyWeek(ThemeData theme, int week) {
    final state = emptyWeekStateOf(
      hasSemester: _schedule.semesterInfo != null,
      hasError: _schedule.error != null,
    );

    if (state == EmptyWeekState.loading) {
      return SingleChildScrollView(
        key: ValueKey<String>('empty-$week'),
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.only(
          bottom: AppShellMetrics.bottomContentPaddingOf(context),
        ),
        child: Semantics(
          label: '正在获取课表',
          child: ExcludeSemantics(
            child: _ScheduleWeekGridSkeleton(
              dayCount: _visibleDayIndices.length,
              periodCount: math.min(_periods.length, 8),
            ),
          ),
        ),
      );
    }

    return ListView(
      key: ValueKey<String>('empty-$week'),
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 300),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  switch (state) {
                    EmptyWeekState.loading => '正在获取课表…',
                    EmptyWeekState.failed => isDesktop() ? '课表加载失败，点击右上角刷新重试' : '课表加载失败，下拉刷新重试',
                    EmptyWeekState.noClasses => '本周没有课程',
                  },
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (state == EmptyWeekState.failed) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 600),
                      child: SelectableText(
                        (_schedule.error ?? '').replaceFirst(RegExp(r'^FormatException:\s*'), ''),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    children: [
                      TpButton(
                        variant: TpButtonVariant.text,
                        size: TpButtonSize.small,
                        onPressed: _schedule.loading ? null : _refresh,
                        icon: TpIcons.refresh,
                        label: '重试',
                      ),
                      TpButton(
                        variant: TpButtonVariant.text,
                        size: TpButtonSize.small,
                        onPressed: _schedule.loading ? null : _showScheduleSource,
                        icon: TpIcons.graduation,
                        label: '课表来源',
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildScheduleWeek(
    BuildContext context,
    ThemeData theme,
    DateTime today,
    int week,
    List<Course> courses, {
    bool animated = false,
  }) {
    final visibleDays = _visibleDayIndices;
    final visibleCourses =
        courses.where((course) => visibleDays.contains(course.dayOfWeek)).toList();

    final content = visibleCourses.isEmpty
        ? _buildEmptyWeek(theme, week)
        : _TimetableGrid(
            key: ValueKey<int>(week),
            courses: courses,
            periods: _periods,
            weekStart: _weekStartForWeek(week),
            clock: _clock,
            visibleDays: visibleDays,
            onEditCustomCourse: _editCustomCourse,
          );

    final isInitialLoading = visibleCourses.isEmpty &&
        emptyWeekStateOf(
          hasSemester: _schedule.semesterInfo != null,
          hasError: _schedule.error != null,
        ) ==
            EmptyWeekState.loading;

    return Column(
      children: [
        if (_schedule.isGraduate) _buildGraduateControls(theme),
        if (_schedule.error != null && visibleCourses.isNotEmpty)
          TpButton(
            variant: TpButtonVariant.text,
            size: TpButtonSize.small,
            icon: TpIcons.info,
            label: '刷新失败，正在显示上次课表 · 查看原因',
            onPressed: _showScheduleError,
          ),
        _DayHeader(
          weekStart: _weekStartForWeek(week),
          today: today,
          visibleDays: visibleDays,
          loading: isInitialLoading,
        ),
        const TpDivider(height: 1),
        Expanded(
          child: animated
              ? AnimatedSwitcher(
                  duration: appAnimationDuration(
                    context,
                    const Duration(milliseconds: 300),
                  ),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  child: content,
                )
              : content,
        ),
      ],
    );
  }

  Widget _buildGraduateControls(ThemeData theme) {
    final schemes = _schedule.graduateSchemes;
    final extraCount = _schedule.graduateUnarranged.length + _schedule.graduateCancelled.length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Wrap(
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('研究生课表', style: theme.textTheme.labelLarge),
          if (_schedule.identityWarning != null) Text(_schedule.identityWarning!),
          if (schemes.length > 1)
            AdaptiveSelect(
              width: 240,
              value: _schedule.graduateScheme,
              placeholder: '选择培养方案',
              options: [
                for (final e in schemes.entries)
                  AdaptiveSelectOption(value: e.key, label: e.value),
              ],
              onChanged: (value) async {
                try {
                  await _schedule.selectGraduateScheme(value);
                } catch (e) {
                  if (mounted) {
                    showAdaptiveFeedback(
                      context: context,
                      message: '$e',
                      style: AdaptiveFeedbackStyle.error,
                    );
                  }
                }
              },
            ),
          if (extraCount > 0)
            TpButton(
              variant: TpButtonVariant.text,
              size: TpButtonSize.small,
              onPressed: _showGraduateExtraCourses,
              label:
                  '未排课 ${_schedule.graduateUnarranged.length} · 停开 ${_schedule.graduateCancelled.length}',
            ),
        ],
      ),
    );
  }

  Future<void> _showScheduleSource() async {
    final extraLines = [
      if (_schedule.identityLabel != null) _schedule.identityLabel!,
      if (_schedule.identityWarning != null) _schedule.identityWarning!,
    ];
    final source = await showAdaptiveOptionSheet<CampusScheduleSource>(
      context: context,
      title: '课表来源',
      message: extraLines.isEmpty ? null : extraLines.join('\n'),
      selectedValue: _schedule.scheduleSource,
      options: const [
        AdaptiveOptionItem(
          value: CampusScheduleSource.automatic,
          label: '自动识别（IDS 身份）',
        ),
        AdaptiveOptionItem(
          value: CampusScheduleSource.undergraduate,
          label: '本科教务课表',
        ),
        AdaptiveOptionItem(
          value: CampusScheduleSource.graduate,
          label: '研究生课表',
        ),
      ],
    );
    if (source == null || !mounted) return;
    try {
      await _schedule.selectScheduleSource(source);
    } catch (error) {
      if (mounted) {
        showAdaptiveFeedback(
          context: context,
          message: '$error',
          style: AdaptiveFeedbackStyle.error,
        );
      }
    }
  }

  Future<void> _showScheduleError() => showAdaptiveAlertDialog<void>(
        context: context,
        title: '课表刷新失败',
        message: (_schedule.error ?? '')
            .replaceFirst(RegExp(r'^(?:FormatException|Exception):\s*'), ''),
        actions: const [
          AdaptiveAlertAction<void>(label: '关闭', isDefault: true),
        ],
      );

  Future<void> _showGraduateExtraCourses() async {
    await TpDialog.show<void>(
      context: context,
      title: '研究生课程信息',
      maxWidth: 480,
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final section in [
            ('已选但未排课', _schedule.graduateUnarranged),
            ('已停开', _schedule.graduateCancelled),
          ]) ...[
            Text(section.$1, style: TpTypography.cardTitle(context.tpColors)),
            const SizedBox(height: TpTokens.space1),
            for (var i = 0; i < section.$2.length; i++)
              TpCell(
                title: '${section.$2[i]['KCMC'] ?? ''}',
                showDivider: i < section.$2.length - 1,
                subtitle: [
                  section.$2[i]['BJMC'],
                  section.$2[i]['RKJS'] ?? section.$2[i]['JSXM'],
                  section.$2[i]['PKSJDDMS'] ?? section.$2[i]['PKSJDD'],
                ]
                    .whereType<Object>()
                    .map((v) => '$v'.replaceAll(RegExp(r'<[^>]*>'), ''))
                    .where((v) => v.isNotEmpty)
                    .join(' · '),
              ),
            const SizedBox(height: TpTokens.space3),
          ],
        ],
      ),
      actions: const <TpDialogAction>[
        TpDialogAction(label: '关闭', isDefault: true),
      ],
    );
  }

  void _onMenuSelected(String value) {
    switch (value) {
      case 'refresh':
        unawaited(_refresh());
      case 'currentWeek':
        _goToCurrentWeek();
      case 'semester':
        if (usesSidebarLayout(context)) {
          _showDesktopSemesterPopover();
        } else {
          _showSemesterPicker();
        }
      case 'source':
        unawaited(_showScheduleSource());
      case 'saturday':
        final nextSat = !_showSaturday;
        setState(() => _showSaturdayOverride = nextSat);
        unawaited(_storage.setScheduleShowSaturday(nextSat));
      case 'sunday':
        final nextSun = !_showSunday;
        setState(() => _showSundayOverride = nextSun);
        unawaited(_storage.setScheduleShowSunday(nextSun));
      case 'ghost':
        final nextGhost = !_showGhostCourses;
        setState(() {
          _showGhostCourses = nextGhost;
          _filterCoursesForWeek();
        });
        unawaited(_storage.setScheduleShowGhostCourses(nextGhost));
      case 'addCustom':
        if (_canAddCustomCourses) _addCustomCourse();
      case 'exportCalendar':
        _startExportCalendar();
    }
  }

  /// Adding needs a semester and a period table, so not before a fetch.
  bool get _canAddCustomCourses =>
      _schedule.selectedSemesterId != null && _schedule.courseTable != null;

  void _addCustomCourse() {
    unawaited(
      pushAdaptivePage<void>(
        context,
        builder: (_) => const CustomCourseEditorPage(),
      ),
    );
  }

  /// Editing starts from a block on the grid — the menu only adds.
  void _editCustomCourse(Course course) {
    final source = course.source;
    if (source is! CustomCourseSource) return;
    final id = source.id;
    final existing = _schedule.findCustomCourse(id);
    if (existing == null) return;
    unawaited(
      pushAdaptivePage<void>(
        context,
        builder: (_) => CustomCourseEditorPage(course: existing),
      ),
    );
  }

  void _showDesktopSemesterPopover() {
    final anchorContext = _viewSettingsAnchorKey.currentContext;
    final info = _schedule.semesterInfo;
    if (anchorContext == null || info == null || info.semesters.isEmpty) {
      return;
    }

    final years = info.semesters.keys.where((year) => info.semesters[year]!.isNotEmpty).toList()
      ..sort((a, b) => b.compareTo(a));
    final entries = <({String id, String label})>[];
    for (final year in years) {
      final terms = info.semesters[year]!.entries.toList()
        ..sort(
          (a, b) => semesterTermRank(b.key).compareTo(semesterTermRank(a.key)),
        );
      for (final term in terms) {
        entries.add((id: term.value, label: '$year ${semesterTermDisplayName(term.key)}学期'));
      }
    }
    if (entries.isEmpty) return;

    final currentId = _schedule.selectedSemesterId;

    showDesktopPopover(
      anchorContext: anchorContext,
      width: 240,
      placement: DesktopPopoverPlacement.belowEnd,
      offset: const Offset(-12, 8),
      builder: (context, close) {
        final theme = Theme.of(context);
        final maxVisible = math.min(entries.length, 8);
        return DesktopPopoverSurface(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                child: Text(
                  '切换学期',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const TpDivider(height: 1),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxVisible * 44.0 + 8),
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final item = entries[index];
                    final selected = item.id == currentId;
                    return DesktopMenuRow(
                      selected: selected,
                      leading: selected
                          ? Icon(
                              TpIcons.check,
                              size: 18,
                              color: theme.colorScheme.primary,
                            )
                          : const SizedBox(width: 18),
                      title: Text(
                        item.label,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 13.5,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                          color: selected ? theme.colorScheme.primary : theme.colorScheme.onSurface,
                        ),
                      ),
                      onTap: () {
                        close();
                        if (!selected) {
                          unawaited(_schedule.selectSemester(item.id));
                        }
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showViewSettingsMenu() {
    final anchorContext = _viewSettingsAnchorKey.currentContext;
    if (anchorContext == null) return;

    showDesktopPopover(
      anchorContext: anchorContext,
      width: 260,
      placement: DesktopPopoverPlacement.belowEnd,
      offset: const Offset(-12, 8),
      builder: (context, close) {
        final theme = Theme.of(context);
        return DesktopPopoverSurface(
          child: StatefulBuilder(
            builder: (context, setPopoverState) {
              void toggle(String value) {
                _onMenuSelected(value);
                setPopoverState(() {});
              }

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                    child: Text('视图设置', style: theme.textTheme.titleSmall),
                  ),
                  const TpDivider(height: 1),
                  _DesktopSemesterSelectButton(
                    hasSemesters: _schedule.semesterInfo?.semesters.isNotEmpty ?? false,
                    onTap: () {
                      close();
                      _showDesktopSemesterPopover();
                    },
                  ),
                  DesktopMenuRow(
                    leading: const Icon(TpIcons.graduation, size: 18),
                    title: Text('课表来源', style: theme.textTheme.bodyMedium),
                    onTap: () {
                      close();
                      unawaited(_showScheduleSource());
                    },
                  ),
                  const TpDivider(height: 1),
                  DesktopMenuRow(
                    selected: _showSaturday,
                    leading: Icon(
                      _showSaturday ? TpIcons.checkCircle : TpIcons.circle,
                      size: 18,
                    ),
                    title: Text('显示周六', style: theme.textTheme.bodyMedium),
                    onTap: () => toggle('saturday'),
                  ),
                  DesktopMenuRow(
                    selected: _showSunday,
                    leading: Icon(
                      _showSunday ? TpIcons.checkCircle : TpIcons.circle,
                      size: 18,
                    ),
                    title: Text('显示周日', style: theme.textTheme.bodyMedium),
                    onTap: () => toggle('sunday'),
                  ),
                  DesktopMenuRow(
                    selected: _showGhostCourses,
                    leading: Icon(
                      _showGhostCourses ? TpIcons.eye : TpIcons.eyeOff,
                      size: 18,
                    ),
                    title: Text('显示非本周课程', style: theme.textTheme.bodyMedium),
                    onTap: () => toggle('ghost'),
                  ),
                  const TpDivider(height: 1),
                  DesktopMenuRow(
                    leading: const Icon(TpIcons.add, size: 18),
                    title: Text('添加课程', style: theme.textTheme.bodyMedium),
                    onTap: _canAddCustomCourses
                        ? () {
                            close();
                            _addCustomCourse();
                          }
                        : null,
                  ),
                  const TpDivider(height: 1),
                  DesktopMenuRow(
                    leading: _exportingCalendar
                        ? const AdaptiveActivityIndicator(
                            size: 18,
                            strokeWidth: 2,
                          )
                        : const Icon(TpIcons.download, size: 18),
                    title: Text('导出课表', style: theme.textTheme.bodyMedium),
                    onTap: _exportingCalendar
                        ? null
                        : () {
                            close();
                            _startExportCalendar();
                          },
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _ScheduleViewBar extends StatelessWidget {
  const _ScheduleViewBar({
    required this.viewMode,
    required this.onChanged,
  });

  final _ScheduleViewMode viewMode;
  final ValueChanged<_ScheduleViewMode> onChanged;

  void _select(_ScheduleViewMode mode) {
    if (mode == viewMode) return;
    unawaited(AppHaptics.play(AppHaptics.selection));
    onChanged(mode);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final selectedIndex = viewMode == _ScheduleViewMode.week ? 0 : 1;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.canvas,
        border: Border(
          bottom: BorderSide(color: colors.divider, width: 0.5),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: TpTokens.pageHorizontalPadding,
          vertical: TpTokens.space2,
        ),
        child: Center(
          child: Stack(
            key: const ValueKey('schedule.view-mode-switch'),
            children: [
              TpTabStrip(
                semanticLabel: '课表视图模式',
                tabs: const [
                  TpTabItem(label: '周课表'),
                  TpTabItem(label: '日程'),
                ],
                selected: {selectedIndex},
                onChanged: (next) {
                  if (next.isEmpty) return;
                  _select(
                    next.first == 0
                        ? _ScheduleViewMode.week
                        : _ScheduleViewMode.agenda,
                  );
                },
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedAlign(
                    duration: appAnimationDuration(context, TgMotion.short),
                    curve: TgMotion.easeOutQuint,
                    alignment: selectedIndex == 0
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    child: const FractionallySizedBox(
                      widthFactor: 0.5,
                      heightFactor: 1,
                      child: SizedBox.expand(
                        key: ValueKey('schedule.view-mode-thumb'),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopSemesterSelectButton extends StatelessWidget {
  final bool hasSemesters;
  final VoidCallback onTap;

  const _DesktopSemesterSelectButton({
    required this.hasSemesters,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return DesktopMenuRow(
      leading: const Icon(TpIcons.calendar, size: 18),
      title: Text('切换学期', style: Theme.of(context).textTheme.bodyMedium),
      onTap: hasSemesters ? onTap : null,
    );
  }
}

class _DesktopWeekTitleMenu extends StatelessWidget {
  final int currentWeek;
  final String semesterLabel;
  final int slideDirection;
  final int totalWeeks;
  final ValueChanged<int> onWeekChanged;

  const _DesktopWeekTitleMenu({
    required this.currentWeek,
    required this.semesterLabel,
    required this.slideDirection,
    required this.totalWeeks,
    required this.onWeekChanged,
  });

  @override
  Widget build(BuildContext context) {
    return DesktopSelectPopover<int>(
      items: List<int>.generate(totalWeeks, (index) => index + 1),
      value: currentWeek,
      onChanged: onWeekChanged,
      labelBuilder: (week) => '第 $week 周',
      width: 200,
      itemHeight: 56,
      visibleItemCount: 5,
      anchorBuilder: (context, isOpen, toggle) {
        return TpRipple(
          borderRadius: BorderRadius.circular(TpTokens.radiusS),
          rippleAlpha: 0.08,
          onTap: toggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: _WeekTitleContent(
              currentWeek: currentWeek,
              semesterLabel: semesterLabel,
              slideDirection: slideDirection,
              trailingIcon: isOpen ? TpIcons.expandLess : TpIcons.expandMore,
            ),
          ),
        );
      },
    );
  }
}

class _WeekTitleContent extends StatelessWidget {
  final int currentWeek;
  final String semesterLabel;
  final int slideDirection;
  final IconData trailingIcon;

  const _WeekTitleContent({
    required this.currentWeek,
    required this.semesterLabel,
    required this.slideDirection,
    required this.trailingIcon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedSwitcher(
                duration: appAnimationDuration(
                  context,
                  const Duration(milliseconds: 200),
                ),
                transitionBuilder: (child, animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: Offset(0, slideDirection >= 0 ? 0.3 : -0.3),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: Text(
                  '第 $currentWeek 周',
                  key: ValueKey<int>(currentWeek),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              if (semesterLabel.isNotEmpty)
                Text(
                  semesterLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Icon(trailingIcon, size: 20, color: theme.colorScheme.onSurfaceVariant),
      ],
    );
  }
}

class _DayHeader extends StatelessWidget {
  final DateTime? weekStart;
  final DateTime today;
  final List<int> visibleDays;
  final bool loading;

  const _DayHeader({
    required this.weekStart,
    required this.today,
    required this.visibleDays,
    this.loading = false,
  });

  static const _dayLabels = ['一', '二', '三', '四', '五', '六', '日'];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final monday = weekStart;

    final row = Row(
      children: [
        SizedBox(
          width: _kPeriodLabelWidth,
          child: Center(
            child: AnimatedSwitcher(
              duration: appAnimationDuration(
                context,
                const Duration(milliseconds: 250),
              ),
              child: monday != null
                  ? Text(
                      '${monday.month}\n月',
                      key: ValueKey<String>('${monday.year}-${monday.month}'),
                      textAlign: TextAlign.center,
                      style: TpTypography.cardMeta(colors).copyWith(
                        fontSize: 11,
                        height: 1.3,
                      ),
                    )
                  : loading
                      ? const ExcludeSemantics(
                          key: ValueKey<String>('month-loading'),
                          child: TpSkeleton(
                            width: 18,
                            height: 24,
                            borderRadius: TpTokens.radiusXs,
                          ),
                        )
                      : null,
            ),
          ),
        ),
        TpDivider.vertical(
          width: _kTimetableLeadingDividerWidth,
          thickness: 0.5,
          color: colors.divider,
        ),
        for (final day in visibleDays)
          Expanded(
            child: _DayHeaderCell(
              dayLabel: _dayLabels[day - 1],
              date: monday?.add(Duration(days: day - 1)),
              today: today,
              loading: loading,
            ),
          ),
      ],
    );

    return ColoredBox(
      color: colors.surface,
      child: SizedBox(
        height: 64,
        child: loading ? TpEnsureSkeletonScope(child: row) : row,
      ),
    );
  }
}

class _DayHeaderCell extends StatelessWidget {
  final String dayLabel;
  final DateTime? date;
  final DateTime today;
  final bool loading;

  const _DayHeaderCell({
    required this.dayLabel,
    required this.date,
    required this.today,
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final date = this.date;
    final isToday = DateUtils.isSameDay(date, today);

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          dayLabel,
          style: TpTypography.cardMeta(colors).copyWith(
            fontSize: 11,
            color: isToday ? colors.brandInk : colors.textMuted,
            fontWeight: isToday ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
        if (date != null) ...[
          const SizedBox(height: 2),
          AnimatedSwitcher(
            duration: appAnimationDuration(
              context,
              const Duration(milliseconds: 250),
            ),
            child: Container(
              key: ValueKey<String>('${date.year}-${date.month}-${date.day}'),
              width: 28,
              height: 28,
              decoration: isToday
                  ? BoxDecoration(
                      color: colors.brand,
                      shape: BoxShape.circle,
                    )
                  : null,
              alignment: Alignment.center,
              child: Text(
                '${date.day}',
                style: TpTypography.cardMeta(colors).copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isToday ? colors.onBrand : colors.textPrimary,
                ),
              ),
            ),
          ),
        ] else if (loading) ...[
          const SizedBox(height: 2),
          const SizedBox(
            width: 28,
            height: 28,
            child: Center(
              child: ExcludeSemantics(
                child: TpSkeleton.circle(size: 20),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _TimetableGrid extends StatelessWidget {
  final List<Course> courses;
  final List<Period> periods;
  final DateTime? weekStart;
  final ValueNotifier<DateTime> clock;
  final List<int> visibleDays;
  final ValueChanged<Course> onEditCustomCourse;

  const _TimetableGrid({
    super.key,
    required this.courses,
    required this.periods,
    required this.weekStart,
    required this.clock,
    required this.visibleDays,
    required this.onEditCustomCourse,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final today = clock.value;
    final todayColumn = visibleDays.indexWhere(
      (day) => DateUtils.isSameDay(weekStart?.add(Duration(days: day - 1)), today),
    );
    final todayTint = colors.brand.withValues(alpha: colors.isDark ? 0.07 : 0.04);
    final todayBackdrop = Color.alphaBlend(todayTint, colors.canvas);
    final byDay = <int, List<Course>>{};
    for (final course in courses) {
      (byDay[course.dayOfWeek] ??= []).add(course);
    }
    final placements = [
      for (final day in visibleDays) _layoutOverlappingCourses(byDay[day] ?? const []),
    ];

    return SingleChildScrollView(
      padding: EdgeInsets.only(
        bottom: AppShellMetrics.bottomContentPaddingOf(context),
      ),
      child: SizedBox(
        height: periods.length * _kPeriodHeight,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: _kPeriodLabelWidth + _kTimetableLeadingDividerWidth,
              child: Column(
                children: [
                  for (final period in periods) _PeriodLabel(period: period),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final columnWidth = constraints.maxWidth / visibleDays.length;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: _TimetableGridPainter(
                            periodCount: periods.length,
                            dayCount: visibleDays.length,
                            todayColumn: todayColumn,
                            divider: colors.divider,
                            todayTint: todayTint,
                          ),
                        ),
                      ),
                      for (var column = 0; column < placements.length; column++)
                        for (final course in placements[column])
                          _positionedCourse(
                            course,
                            column * columnWidth,
                            columnWidth,
                            column == todayColumn ? todayBackdrop : colors.canvas,
                          ),
                      if (todayColumn >= 0)
                        Positioned(
                          left: todayColumn * columnWidth,
                          width: columnWidth,
                          top: 0,
                          bottom: 0,
                          child: IgnorePointer(
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: _NowIndicatorPainter(
                                  periods: periods,
                                  clock: clock,
                                  date: today,
                                  color: colors.brand,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _positionedCourse(
    _PlacedDayCourse placed,
    double columnLeft,
    double columnWidth,
    Color backdrop,
  ) {
    final inset = math.min(2.0, columnWidth / 2);
    final usableWidth = columnWidth - 2 * inset;
    final gap = math.min(2.0, usableWidth / (2 * placed.laneCount));
    final width = (usableWidth - gap * (placed.laneCount - 1)) / placed.laneCount;

    return Positioned(
      top: placed.top,
      left: columnLeft + inset + placed.lane * (width + gap),
      width: width,
      height: placed.height,
      child: _CourseBlock(
        course: placed.course,
        backdrop: backdrop,
        onEditCustomCourse: onEditCustomCourse,
      ),
    );
  }
}

class _TimetableGridPainter extends CustomPainter {
  const _TimetableGridPainter({
    required this.periodCount,
    required this.dayCount,
    required this.todayColumn,
    required this.divider,
    required this.todayTint,
  });

  final int periodCount;
  final int dayCount;
  final int todayColumn;
  final Color divider;
  final Color todayTint;

  @override
  void paint(Canvas canvas, Size size) {
    final columnWidth = size.width / dayCount;
    if (todayColumn >= 0) {
      canvas.drawRect(
        Rect.fromLTWH(todayColumn * columnWidth, 0, columnWidth, size.height),
        Paint()..color = todayTint,
      );
    }

    final path = Path();
    for (var column = 0; column < dayCount; column++) {
      final x = columnWidth * column;
      path
        ..moveTo(x, 0)
        ..lineTo(x, size.height);
    }
    for (var row = 1; row <= periodCount; row++) {
      final y = row * _kPeriodHeight - 0.25;
      path
        ..moveTo(0, y)
        ..lineTo(size.width, y);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = divider
        ..strokeWidth = 0.5
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _TimetableGridPainter oldDelegate) =>
      periodCount != oldDelegate.periodCount ||
      dayCount != oldDelegate.dayCount ||
      todayColumn != oldDelegate.todayColumn ||
      divider != oldDelegate.divider ||
      todayTint != oldDelegate.todayTint;
}

class _NowIndicatorPainter extends CustomPainter {
  _NowIndicatorPainter({
    required this.periods,
    required this.clock,
    required this.date,
    required this.color,
  }) : super(repaint: clock);

  final List<Period> periods;
  final ValueNotifier<DateTime> clock;
  final DateTime date;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final now = clock.value;
    if (!DateUtils.isSameDay(now, date) || size.width < 8 || size.height < 8) return;
    final row = timetableGridPositionForTime(periods, now);
    if (row == null) return;
    final y = (row * _kPeriodHeight).clamp(4.0, size.height - 4);
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    final start = Offset(4, y);
    canvas.drawCircle(start, 3, paint);
    canvas.drawLine(start, Offset(size.width - 1, y), paint);
  }

  @override
  bool shouldRepaint(covariant _NowIndicatorPainter oldDelegate) =>
      periods != oldDelegate.periods ||
      clock != oldDelegate.clock ||
      date != oldDelegate.date ||
      color != oldDelegate.color;
}

class _PeriodLabel extends StatelessWidget {
  final Period period;

  const _PeriodLabel({required this.period});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SizedBox(
      height: _kPeriodHeight,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '${period.number}',
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            period.startTime,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 9,
            ),
          ),
          Text(
            period.endTime,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 9,
            ),
          ),
        ],
      ),
    );
  }
}

const double _kPeriodHeight = 100.0;
const double _kPeriodLabelWidth = 48.0;
const double _kTimetableLeadingDividerWidth = 1.0;

List<_PlacedDayCourse> _layoutOverlappingCourses(
  List<Course> courses,
) {
  if (courses.isEmpty) return const [];
  final entries = <({Course course, double top, double height, double bottom})>[
    for (final course in courses)
      () {
        final exactHeight = (course.gridEnd - course.gridStart) * _kPeriodHeight - 4;
        final minimumHeight = course.usesCustomTime ? 36.0 : 12.0;
        final height = exactHeight < minimumHeight ? minimumHeight : exactHeight;
        final top = course.gridStart * _kPeriodHeight + 2;
        return (
          course: course,
          top: top,
          height: height,
          bottom: top + height,
        );
      }(),
  ]..sort((a, b) {
      final byTop = a.top.compareTo(b.top);
      if (byTop != 0) return byTop;
      if (a.course.isGhost != b.course.isGhost) {
        return a.course.isGhost ? 1 : -1;
      }
      return b.height.compareTo(a.height);
    });

  final placed = <_PlacedDayCourse>[];
  var i = 0;
  while (i < entries.length) {
    var clusterEnd = entries[i].bottom;
    var j = i + 1;
    while (j < entries.length && entries[j].top < clusterEnd - 0.5) {
      clusterEnd = math.max(clusterEnd, entries[j].bottom);
      j++;
    }
    final laneEnds = <double>[];
    final clusterLanes = <int>[];
    for (var k = i; k < j; k++) {
      final item = entries[k];
      var assigned = -1;
      for (var lane = 0; lane < laneEnds.length; lane++) {
        if (laneEnds[lane] <= item.top + 0.5) {
          assigned = lane;
          laneEnds[lane] = item.bottom;
          break;
        }
      }
      if (assigned < 0) {
        assigned = laneEnds.length;
        laneEnds.add(item.bottom);
      }
      clusterLanes.add(assigned);
    }
    final laneCount = laneEnds.length;
    for (var k = i; k < j; k++) {
      final item = entries[k];
      placed.add(
        _PlacedDayCourse(
          course: item.course,
          top: item.top,
          height: item.height,
          lane: clusterLanes[k - i],
          laneCount: laneCount,
        ),
      );
    }
    i = j;
  }

  // Paint ghosts behind active blocks while keeping side-by-side lanes.
  placed.sort((a, b) {
    if (a.course.isGhost != b.course.isGhost) {
      return a.course.isGhost ? -1 : 1;
    }
    return a.lane.compareTo(b.lane);
  });
  return placed;
}

class _PlacedDayCourse {
  const _PlacedDayCourse({
    required this.course,
    required this.top,
    required this.height,
    required this.lane,
    required this.laneCount,
  });

  final Course course;
  final double top;
  final double height;
  final int lane;
  final int laneCount;
}

class _CourseBlock extends StatelessWidget {
  final Course course;
  final Color backdrop;
  final ValueChanged<Course> onEditCustomCourse;

  const _CourseBlock({
    required this.course,
    required this.backdrop,
    required this.onEditCustomCourse,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final brightness = colorScheme.brightness;
    final background = course.color.containerColor(colorScheme);
    Color blendGhost(Color color) =>
        Color.alphaBlend(color.withValues(alpha: color.a * 0.3), backdrop);
    Color foreground(Color color) =>
        course.isGhost ? blendGhost(Color.alphaBlend(color, background)) : color;
    final containerColor = course.isGhost ? blendGhost(background) : background;
    final textColor = foreground(course.color.onContainerColor(colorScheme));
    final accentColor = foreground(course.color.accentColor(brightness));
    final border = course.color.borderColor(brightness);
    final borderColor = course.isGhost ? blendGhost(border) : border;

    final radius = BorderRadius.circular(TpTokens.radiusS);
    final Widget block = TpRipple(
      borderRadius: radius,
      pressedScale: 0.965,
      color: accentColor,
      rippleAlpha: 0.14,
      onTap: () {
        unawaited(AppHaptics.play(AppHaptics.lightImpact));
        _showDetails(context);
      },
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: containerColor,
          borderRadius: radius,
          border: Border.all(color: borderColor, width: 0.75),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              width: 2.5,
              child: ColoredBox(color: accentColor),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 2.5),
              child: CourseBlockLabel(
                name: ServiceProvider.of(context).scheduleService.gridTitle(course),
                color: textColor,
                time: course.usesCustomTime ? '${course.startTime}–${course.endTime}' : null,
                teachers: course.teachers,
                location: course.location,
              ),
            ),
          ],
        ),
      ),
    );

    if (!isDesktop()) return block;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapUp: (details) => _showContextMenu(context, details.globalPosition),
      child: block,
    );
  }

  void _showDetails(BuildContext context) {
    _showCourseDetailSheet(
      context,
      course: course,
      onEditCustomCourse: onEditCustomCourse,
      preferInspector: true,
    );
  }

  void _showContextMenu(BuildContext context, Offset position) {
    final schedule = ServiceProvider.of(context).scheduleService;
    final accountRevision = schedule.campusAccountRevision;
    final inspector = DesktopInspectorScope.maybeOf(context);

    Future<void> copy(String value, String message) async {
      if (!context.mounted) return;
      try {
        await Clipboard.setData(ClipboardData(text: value));
        if (!context.mounted) return;
        showAdaptiveFeedback(
          context: context,
          message: message,
          style: AdaptiveFeedbackStyle.success,
        );
      } catch (_) {
        if (!context.mounted) return;
        showAdaptiveFeedback(
          context: context,
          message: '复制失败，请重试',
          style: AdaptiveFeedbackStyle.error,
        );
      }
    }

    unawaited(
      showTgContextMenu(
        context: context,
        globalPosition: position,
        items: [
          TgContextMenuItem(
            label: '查看课程详情',
            icon: TpIcons.info,
            onSelected: () {
              if (context.mounted && accountRevision == schedule.campusAccountRevision) {
                _showDetails(context);
              }
            },
          ),
          TgContextMenuItem(
            label: '复制课程名称',
            icon: TpIcons.copy,
            onSelected: () => unawaited(copy(course.name, '已复制课程名称')),
          ),
          if (course.location.isNotEmpty)
            TgContextMenuItem(
              label: '复制上课地点',
              icon: TpIcons.location,
              onSelected: () => unawaited(copy(course.location, '已复制上课地点')),
            ),
          if (course.isCustom) ...[
            const TgContextMenuItem.divider(),
            TgContextMenuItem(
              label: '编辑自定义课程',
              icon: TpIcons.edit,
              onSelected: () {
                if (context.mounted && accountRevision == schedule.campusAccountRevision) {
                  onEditCustomCourse(course);
                }
              },
            ),
            TgContextMenuItem(
              label: '删除自定义课程',
              icon: TpIcons.delete,
              isDestructive: true,
              onSelected: () async {
                if (!context.mounted || accountRevision != schedule.campusAccountRevision) return;
                final deleted = await _confirmDeleteCustomCourse(context, course, schedule);
                if (deleted) inspector?.close();
              },
            ),
          ],
        ],
      ),
    );
  }
}

Future<bool> _confirmDeleteCustomCourse(
  BuildContext context,
  Course course,
  ScheduleService schedule,
) async {
  final revision = schedule.campusAccountRevision;
  try {
    final confirmed = await showAdaptiveAlertDialog<bool>(
      context: context,
      title: '删除这节课？',
      message: '将删除自定义课程“${course.name}”及其所有重复安排。',
      actions: const [
        AdaptiveAlertAction(label: '取消', value: false),
        AdaptiveAlertAction(label: '删除', value: true, isDestructive: true),
      ],
    );
    if (confirmed != true || !context.mounted || revision != schedule.campusAccountRevision) {
      return false;
    }
    final existing = schedule.findCustomCourse(course.customId!);
    if (existing != null) {
      final semesterId =
          existing.semesterId.isEmpty ? schedule.selectedSemesterId : existing.semesterId;
      if (semesterId == null) return false;
      await schedule.deleteCustomCourse(semesterId, existing.id);
    }
    return revision == schedule.campusAccountRevision;
  } catch (_) {
    if (context.mounted) {
      showAdaptiveFeedback(
        context: context,
        message: '删除失败，请重试',
        style: AdaptiveFeedbackStyle.error,
      );
    }
    return false;
  }
}

Widget _buildCourseDetailContent(
  BuildContext context, {
  required Course course,
  required ValueChanged<Course> onEditCustomCourse,
  required ScheduleService schedule,
  required VoidCallback close,
  required VoidCallback editGridTitle,
  required EdgeInsets padding,
  bool compact = false,
}) {
  final details = CourseDetailContent(
    course: course,
    compact: compact,
    padding: course.isCustom ? EdgeInsets.zero : padding,
    gridTitle: course.shortNameKey == null ? null : schedule.gridTitle(course),
    onEditGridTitle: () {
      close();
      editGridTitle();
    },
  );
  if (!course.isCustom) return details;
  var deleting = false;
  return StatefulBuilder(
    builder: (context, setPreviewState) => Padding(
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          details,
          const SizedBox(height: 12),
          Builder(
            builder: (context) {
              void edit() {
                close();
                onEditCustomCourse(course);
              }

              Future<void> delete() async {
                setPreviewState(() => deleting = true);
                try {
                  final deleted = await _confirmDeleteCustomCourse(context, course, schedule);
                  if (deleted && context.mounted) close();
                } finally {
                  if (context.mounted) setPreviewState(() => deleting = false);
                }
              }

              return AdaptiveNavigationScaffold.adaptiveChrome(
                ios: () {
                  final red = CupertinoColors.systemRed.resolveFrom(context);
                  return Row(
                    children: [
                      CupertinoButton(
                        padding: const EdgeInsetsDirectional.only(end: 20),
                        onPressed: deleting ? null : edit,
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(CupertinoIcons.pencil, size: 20),
                            SizedBox(width: 6),
                            Text('编辑'),
                          ],
                        ),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: deleting ? null : delete,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(CupertinoIcons.delete, size: 20, color: red),
                            const SizedBox(width: 6),
                            Text('删除', style: TextStyle(color: red)),
                          ],
                        ),
                      ),
                    ],
                  );
                },
                material: () => Wrap(
                  spacing: TpTokens.space2,
                  children: [
                    TpButton(
                      variant: TpButtonVariant.text,
                      size: TpButtonSize.small,
                      onPressed: deleting ? null : edit,
                      icon: TpIcons.edit,
                      label: '编辑',
                    ),
                    TpButton(
                      variant: TpButtonVariant.text,
                      size: TpButtonSize.small,
                      foregroundColor: context.tpColors.dangerRed,
                      onPressed: deleting ? null : delete,
                      icon: TpIcons.delete,
                      label: '删除',
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    ),
  );
}

void _showCourseDetailSheet(
  BuildContext context, {
  required Course course,
  required ValueChanged<Course> onEditCustomCourse,
  bool preferInspector = false,
}) {
  final schedule = ServiceProvider.of(context).scheduleService;
  final revision = schedule.campusAccountRevision;
  Future<void> editGridTitle() async {
    if (revision != schedule.campusAccountRevision) return;
    final title = await showAdaptiveTextInputDialog(
      context: context,
      title: '编辑课表简称',
      fieldLabel: '周课表显示名称',
      message: '清空后保存可恢复默认名称。',
      hintText: course.defaultShortName,
      initialValue: schedule.gridTitle(course),
      confirmLabel: '保存',
      trimResult: true,
      allowEmpty: true,
    );
    if (title == null || !context.mounted || revision != schedule.campusAccountRevision) return;
    try {
      await schedule.setGridTitle(course, title);
    } catch (_) {
      if (context.mounted) {
        showAdaptiveFeedback(
          context: context,
          message: '简称保存失败，请重试',
          style: AdaptiveFeedbackStyle.error,
        );
      }
    }
  }

  final inspector = preferInspector ? DesktopInspectorScope.maybeOf(context) : null;
  if (inspector != null) {
    inspector.show(
      title: course.name,
      owner: schedule,
      isCurrent: () => revision == schedule.campusAccountRevision,
      builder: (panelContext) => _buildCourseDetailContent(
        panelContext,
        course: course,
        onEditCustomCourse: onEditCustomCourse,
        schedule: schedule,
        close: inspector.close,
        editGridTitle: editGridTitle,
        compact: true,
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      ),
    );
    return;
  }

  if (usesSidebarLayout(context)) {
    showDesktopPopover(
      anchorContext: context,
      width: 360,
      scrollable: true,
      placement: DesktopPopoverPlacement.rightTop,
      offset: const Offset(12, 0),
      builder: (context, close) {
        return DesktopPopoverSurface(
          padding: EdgeInsets.zero,
          child: _buildCourseDetailContent(
            context,
            course: course,
            onEditCustomCourse: onEditCustomCourse,
            schedule: schedule,
            close: close,
            editGridTitle: editGridTitle,
            compact: true,
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          ),
        );
      },
    );
    return;
  }

  unawaited(
    AdaptiveNavigationScaffold.showSheet<void>(
      context: context,
      builder: (sheetContext, padding) {
        return _buildCourseDetailContent(
          sheetContext,
          course: course,
          onEditCustomCourse: onEditCustomCourse,
          schedule: schedule,
          close: () => Navigator.pop(sheetContext),
          editGridTitle: editGridTitle,
          padding: padding,
        );
      },
    ),
  );
}

/// 1:1 skeleton mirroring [_TimetableGrid] during initial timetable loading:
/// exact [_kPeriodLabelWidth] + [_kTimetableLeadingDividerWidth] time gutter,
/// [_TimetableGridPainter] hairlines, and [_CourseBlock]-shaped course cards
/// (left 2.5dp accent strip, 2 title lines + bottom location line) placed on
/// exact [_kPeriodHeight] coordinates.
class _ScheduleWeekGridSkeleton extends StatelessWidget {
  const _ScheduleWeekGridSkeleton({
    required this.dayCount,
    this.periodCount = 8,
  });

  final int dayCount;
  final int periodCount;

  // (columnIndex, startPeriodIndex, spanPeriods, titleWidthFactor, locationWidthFactor)
  static const List<(int, int, int, double, double)> _sampleBlocks = [
    (0, 0, 2, 0.82, 0.60),
    (1, 2, 2, 0.74, 0.56),
    (2, 0, 2, 0.78, 0.64),
    (3, 1, 2, 0.84, 0.52),
    (4, 2, 2, 0.70, 0.58),
    (0, 4, 2, 0.76, 0.62),
    (2, 5, 2, 0.80, 0.54),
    (4, 4, 2, 0.72, 0.60),
    (5, 1, 2, 0.76, 0.56),
    (6, 4, 2, 0.72, 0.58),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final visibleDays = math.max(1, dayCount);
    final rows = math.max(1, periodCount);

    return TpEnsureSkeletonScope(
      child: SizedBox(
        height: rows * _kPeriodHeight,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: _kPeriodLabelWidth + _kTimetableLeadingDividerWidth,
              child: Column(
                children: [
                  for (var i = 0; i < rows; i++)
                    const SizedBox(
                      height: _kPeriodHeight,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          TpSkeleton(
                            width: 14,
                            height: 14,
                            borderRadius: TpTokens.radiusXs,
                          ),
                          SizedBox(height: 4),
                          TpSkeleton(
                            width: 28,
                            height: 8,
                            borderRadius: TpTokens.radiusXs,
                          ),
                          SizedBox(height: 3),
                          TpSkeleton(
                            width: 28,
                            height: 8,
                            borderRadius: TpTokens.radiusXs,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final columnWidth = constraints.maxWidth / visibleDays;
                  final inset = math.min(2.0, columnWidth / 2);
                  final blockWidth = math.max(0.0, columnWidth - 2 * inset);
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: _TimetableGridPainter(
                            periodCount: rows,
                            dayCount: visibleDays,
                            todayColumn: -1,
                            divider: colors.divider,
                            todayTint: Colors.transparent,
                          ),
                        ),
                      ),
                      for (final (col, start, span, titleFactor, locFactor)
                          in _sampleBlocks)
                        if (col < visibleDays && start + span <= rows)
                          Positioned(
                            top: start * _kPeriodHeight + 2,
                            left: col * columnWidth + inset,
                            width: blockWidth,
                            height: span * _kPeriodHeight - 4,
                            child: _ScheduleCourseBlockSkeleton(
                              titleWidthFactor: titleFactor,
                              locationWidthFactor: locFactor,
                            ),
                          ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScheduleCourseBlockSkeleton extends StatelessWidget {
  const _ScheduleCourseBlockSkeleton({
    required this.titleWidthFactor,
    required this.locationWidthFactor,
  });

  final double titleWidthFactor;
  final double locationWidthFactor;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final radius = BorderRadius.circular(TpTokens.radiusS);
    final borderColor = colors.border == Colors.transparent
        ? colors.divider
        : colors.border;

    return ClipRRect(
      borderRadius: radius,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceSubtle,
          borderRadius: radius,
          border: Border.all(color: borderColor, width: 0.75),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              width: 2.5,
              child: TpSkeleton(
                width: 2.5,
                height: double.infinity,
                borderRadius: 0,
              ),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(6.5, 4, 4, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: TpSkeletonText(
                      fontSize: 12,
                      lineHeight: 1.2,
                      lines: 2,
                      widthFactor: titleWidthFactor,
                      lastLineWidthFactor:
                          (titleWidthFactor - 0.18).clamp(0.42, 0.85),
                    ),
                  ),
                  const SizedBox(height: 4),
                  TpSkeletonText(
                    fontSize: 10,
                    lineHeight: 1.2,
                    widthFactor: locationWidthFactor,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 1:1 skeleton mirroring [_buildAgendaDay] + [_buildAgendaCourseRow]:
/// grouped [TpCard] day sections with card title + count/today badge header
/// and [TpAccentRowSkeleton] course rows (3dp accent bar, title, time/location
/// metadata, trailing period pill, and inset dividers).
class _ScheduleAgendaSkeleton extends StatelessWidget {
  const _ScheduleAgendaSkeleton();

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final density = context.tpDensity;

    Widget buildDayCard({
      required double headerWidth,
      required bool trailingIsBadge,
      required List<(double title, double subtitle, double badge)> rows,
    }) {
      return Padding(
        padding: const EdgeInsets.only(bottom: TpTokens.sectionGap),
        child: TpCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: density.cardHeaderPadding,
                child: Row(
                  children: [
                    Expanded(
                      child: TpSkeletonText(
                        style: TpTypography.cardTitle(colors),
                        width: headerWidth,
                      ),
                    ),
                    const SizedBox(width: TpTokens.space2),
                    if (trailingIsBadge)
                      const TpSkeleton.pill(width: 40, height: 20)
                    else
                      TpSkeletonText(
                        style: TpTypography.cardMeta(colors),
                        width: 28,
                        alignment: Alignment.centerRight,
                      ),
                  ],
                ),
              ),
              for (var i = 0; i < rows.length; i++)
                TpAccentRowSkeleton(
                  hasSubtitle: true,
                  hasTrailing: true,
                  trailingWidth: rows[i].$3,
                  showDivider: i < rows.length - 1,
                  titleWidthFactor: rows[i].$1,
                  subtitleWidthFactor: rows[i].$2,
                ),
            ],
          ),
        ),
      );
    }

    return TpEnsureSkeletonScope(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildDayCard(
            headerWidth: 96,
            trailingIsBadge: true,
            rows: const [
              (0.56, 0.78, 52),
              (0.48, 0.70, 52),
            ],
          ),
          buildDayCard(
            headerWidth: 104,
            trailingIsBadge: false,
            rows: const [
              (0.64, 0.74, 52),
              (0.44, 0.66, 44),
            ],
          ),
        ],
      ),
    );
  }
}
