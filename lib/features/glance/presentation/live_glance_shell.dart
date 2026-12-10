import 'dart:async';

import 'package:flutter/material.dart';

import '../../../models/custom_course.dart';
import '../../../models/screen_form_factor.dart';
import '../../../services/assignment_service.dart';
import '../../../services/auth_service.dart';
import '../../../services/glance_settings_service.dart';
import '../../../services/schedule_service.dart';
import '../../../utils/today_courses.dart';
import '../../../widgets/app_shell/app_entry_notifier.dart';
import '../application/glance_snapshot_builder.dart';
import 'glance_shell.dart';

/// Wires the live services into the presentation-only [GlanceShell].
class LiveGlanceShell extends StatefulWidget {
  const LiveGlanceShell({
    super.key,
    required this.active,
    required this.surface,
    required this.settings,
    required this.scheduleService,
    required this.assignmentService,
    required this.authService,
    this.paymentBuilder,
    this.consumeEntry = true,
  });

  final GlanceSurface surface;
  final bool active;
  final GlanceSettings settings;
  final ScheduleService scheduleService;
  final AssignmentService assignmentService;
  final AuthService authService;
  final WidgetBuilder? paymentBuilder;
  final bool consumeEntry;

  @override
  State<LiveGlanceShell> createState() => _LiveGlanceShellState();
}

class _LiveGlanceShellState extends State<LiveGlanceShell> with WidgetsBindingObserver {
  Timer? _ticker;
  bool _foreground = true;
  bool _listeningToServices = false;
  GlanceSection? _requested;
  int _requestRevision = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    appShellPendingEcardEntry.addListener(_consumeEntry);
    _syncActivity();
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumeEntry());
  }

  @override
  void didUpdateWidget(covariant LiveGlanceShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _syncActivity();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncActivity();
  }

  void _syncActivity() {
    final shouldRun = widget.active && _foreground;
    if (shouldRun && !_listeningToServices) {
      widget.scheduleService.addListener(_onServicesChanged);
      widget.assignmentService.addListener(_onServicesChanged);
      widget.authService.addListener(_onServicesChanged);
      _listeningToServices = true;
    } else if (!shouldRun && _listeningToServices) {
      widget.scheduleService.removeListener(_onServicesChanged);
      widget.assignmentService.removeListener(_onServicesChanged);
      widget.authService.removeListener(_onServicesChanged);
      _listeningToServices = false;
    }
    if (!shouldRun) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    _ticker ??= Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && widget.active && _foreground) setState(() {});
    });
  }

  void _onServicesChanged() {
    if (mounted && widget.active && _foreground) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_listeningToServices) {
      widget.scheduleService.removeListener(_onServicesChanged);
      widget.assignmentService.removeListener(_onServicesChanged);
      widget.authService.removeListener(_onServicesChanged);
    }
    appShellPendingEcardEntry.removeListener(_consumeEntry);
    _ticker?.cancel();
    super.dispose();
  }

  void _consumeEntry() {
    if (!widget.consumeEntry || !mounted) return;
    final entry = appShellPendingEcardEntry.value;
    if (entry == null) return;
    appShellPendingEcardEntry.value = null;
    if (widget.paymentBuilder == null || !widget.settings.isEnabled(GlanceSection.payment)) {
      return;
    }
    setState(() {
      _requested = GlanceSection.payment;
      _requestRevision++;
    });
  }

  void _refresh() {
    widget.scheduleService.requestFetch(force: true);
    unawaited(widget.assignmentService.fetchAssignments());
  }

  @override
  Widget build(BuildContext context) {
    final schedule = widget.scheduleService;
    final assignments = widget.assignmentService;
    final now = DateTime.now();
    final inTerm = schedule.isTodayInTerm;
    final week = inTerm ? teachingWeekOf(now, schedule.termBegin) ?? schedule.currentWeek() : null;
    final pending = assignments.visibleAssignments
        .where(
          (item) => !assignments.isCompleted(item) && item.effectiveDue.isAfter(now),
        )
        .toList();
    final snapshot = GlanceSnapshotBuilder.build(
      courses: inTerm ? coursesOnDay(schedule, assignments, now) : const [],
      week: week,
      pendingAssignments: pending,
      now: now,
      loggedIn: widget.authService.isLoggedIn,
      inTerm: inTerm,
      scheduleLoading: schedule.loading,
      scheduleError: schedule.error,
      assignmentsLoading: assignments.loading,
      assignmentsError: assignments.error,
    );
    return GlanceShell(
      surface: widget.surface,
      snapshot: snapshot,
      sections: widget.settings.sections,
      paymentBuilder: widget.paymentBuilder,
      requestedSection: _requested,
      requestRevision: _requestRevision,
      onRefresh: _refresh,
    );
  }
}
