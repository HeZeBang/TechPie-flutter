import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../components/components.dart';
import '../../models/academic_certificate.dart';
import '../../models/assignment.dart';
import '../../models/campus_job.dart';
import '../../models/coursebench_models.dart';
import '../../models/elearning_models.dart';
import '../../models/feature.dart';
import '../../models/grade_record.dart';
import '../../models/holiday_travel.dart';
import '../../models/home_layout.dart';
import '../../models/oa_gym.dart';
import '../../models/pnp_and_minor.dart';
import '../../models/student_allowance.dart';
import '../../models/student_leave.dart';
import '../../models/study_plan.dart';
import '../../pages/academic_certificates_page.dart';
import '../../pages/campus_feature_navigation.dart';
import '../../pages/campus_jobs_page.dart';
import '../../pages/course_catalog_search_page.dart';
import '../../pages/coursebench/coursebench_course_detail_page.dart';
import '../../pages/deadline_detail_sheet.dart';
import '../../pages/egate_app_page.dart';
import '../../pages/elearning_hub_page.dart';
import '../../pages/library_reservation_page.dart';
import '../../pages/oa_gym_page.dart';
import '../../pages/pnp_minor_page.dart';
import '../../services/academic_certificate_service.dart';
import '../../services/campus/campus_errors.dart';
import '../../services/campus_job_service.dart';
import '../../services/egate_app_service.dart';
import '../../services/grade_service.dart';
import '../../services/library_reservation_service.dart';
import '../../services/oa_gym_service.dart';
import '../../services/pnp_minor_service.dart';
import '../../services/service_provider.dart';
import '../../services/student_allowance_service.dart';
import '../../theme/theme.dart';
import '../adaptive_button.dart';
import '../adaptive_page_navigation.dart';
import '../adaptive_progress_indicator.dart';
import '../scanner/scan_page.dart';
import 'home_refresh_coordinator.dart';
import 'home_widget_chrome.dart';

part 'home_academic_widgets.dart';
part 'home_learning_widgets.dart';
part 'home_campus_life_widgets.dart';
part 'home_employment_widgets.dart';

/// Renders the Home dashboard widget for any customizable Campus Service [id].
///
/// Widgets display existing data while Home coordinates eligible refreshes.
Widget buildCampusServiceHomeWidget(
  BuildContext context,
  HomeWidgetId id, {
  HomeWidgetSize size = HomeWidgetSize.medium,
}) {
  final services = ServiceProvider.of(context);
  final account = services.thirdPartyAuthService.idsAccount;
  return _CampusWidgetSize(
    key: ValueKey((
      id,
      services.authService.session?.userId,
      account?.account,
      account?.boundAt,
    ),),
    size: size,
    child: switch (id) {
      HomeWidgetId.campusGrades => const _GradesHomeWidget(),
      HomeWidgetId.campusStudyPlan => const _StudyPlanHomeWidget(),
      HomeWidgetId.campusBlackboard => const _BlackboardHomeWidget(),
      HomeWidgetId.campusElrcRecordings => const _ElrcRecordingsHomeWidget(),
      HomeWidgetId.campusEcourse => const _EcourseHomeWidget(),
      HomeWidgetId.campusCourseCatalog => const _CourseCatalogHomeWidget(),
      HomeWidgetId.campusCourseBench => const _CourseBenchHomeWidget(),
      HomeWidgetId.campusCertificates => const _CertificatesHomeWidget(),
      HomeWidgetId.campusOaGym => const _OaGymHomeWidget(),
      HomeWidgetId.campusStudentLeave => const _StudentLeaveHomeWidget(),
      HomeWidgetId.campusHolidayTravel => const _HolidayTravelHomeWidget(),
      HomeWidgetId.campusCounseling => const _CounselingHomeWidget(),
      HomeWidgetId.campusLibrary => const _LibraryReservationHomeWidget(),
      HomeWidgetId.campusActivities => const _ActivitiesHomeWidget(),
      HomeWidgetId.campusActivityVenues => const _CampusServiceCard(
          id: HomeWidgetId.campusActivityVenues,
          child: SizedBox.shrink(),
        ),
      HomeWidgetId.campusJobs => const _JobsHomeWidget(),
      HomeWidgetId.campusStudentAllowance => const _StudentAllowanceHomeWidget(),
      HomeWidgetId.campusPnpMinor => const _PnpMinorHomeWidget(),
      _ => const SizedBox.shrink(),
    },
  );
}

class _CampusWidgetSize extends InheritedWidget {
  const _CampusWidgetSize({super.key, required this.size, required super.child});

  final HomeWidgetSize size;

  static HomeWidgetSize of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_CampusWidgetSize>()?.size ??
      HomeWidgetSize.medium;

  static int previewLimit(BuildContext context, int standard) => switch (of(context)) {
        HomeWidgetSize.small => 1,
        HomeWidgetSize.medium => standard,
        HomeWidgetSize.large => standard + 2,
      };

  @override
  bool updateShouldNotify(_CampusWidgetSize oldWidget) => size != oldWidget.size;
}

Feature? _findFeatureById(String featureId) {
  for (final feature in featureEntries) {
    if (feature.id == featureId) return feature;
  }
  return null;
}

void _openCampusWidgetFeature(BuildContext context, HomeWidgetId id) {
  final featureId = homeWidgetMetaFor(id).featureId;
  if (featureId == null) return;
  final feature = _findFeatureById(featureId);
  if (feature == null) return;
  unawaited(openCampusFeature(context, feature));
}

String _friendlyError(Object error) => switch (error) {
      CampusRequestException(:final message) => message,
      StudentAllowanceException(:final message) => message,
      OaGymException(:final message) => message,
      FormatException(:final message) when message.trim().isNotEmpty => message,
      _ => '刷新失败，点击进入查看详情',
    };

String _formatCredit(double? value) {
  if (value == null) return '—';
  return value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toStringAsFixed(1);
}

TpBadgeTone _statusBadgeTone(String status) {
  if (status.contains('驳回') ||
      status.contains('拒绝') ||
      status.contains('不通过') ||
      status.contains('未通过') ||
      status.contains('退回') ||
      status.contains('关闭')) {
    return TpBadgeTone.danger;
  }
  if (status.contains('通过') ||
      status.contains('同意') ||
      status.contains('已确认') ||
      status.contains('完成') ||
      status.contains('可用') ||
      status.contains('开放')) {
    return TpBadgeTone.success;
  }
  if (status.contains('待') || status.contains('审核') || status.contains('草稿')) {
    return TpBadgeTone.warning;
  }
  return TpBadgeTone.info;
}

String _compactNoticeText(ServiceProvider sp) {
  if (!sp.authService.isLoggedIn) return '登录 TechPie 后可查看实时数据';
  if (!sp.thirdPartyAuthService.hasIdsBinding) return '绑定校园 IDS 账号后可查看';
  return '暂未缓存数据，点击进入查看或刷新';
}

class _CampusServiceCard extends StatefulWidget {
  const _CampusServiceCard({
    required this.id,
    required this.child,
    this.badge,
    this.loading = false,
    this.errorText,
    this.onRefresh,
    this.refreshWith,
    this.sharedFailure,
    this.autoRefresh = true,
    this.emptyLabel = '暂无记录',
  });

  final HomeWidgetId id;
  final Widget child;
  final Widget? badge;
  final bool loading;
  final String? errorText;
  final Future<void> Function()? onRefresh;
  final HomeWidgetId? refreshWith;
  final bool? sharedFailure;
  final bool autoRefresh;
  final String emptyLabel;

  @override
  State<_CampusServiceCard> createState() => _CampusServiceCardState();
}

class _CampusServiceCardState extends State<_CampusServiceCard> {
  HomeRefreshCoordinator? _coordinator;
  HomeRefreshStatus _localStatus = HomeRefreshStatus.idle;
  String? _localError;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = HomeRefreshScope.maybeOf(context);
    if (next != _coordinator) {
      _coordinator?.unregister(widget.id, this);
      _coordinator = next;
    }
    _register();
  }

  @override
  void didUpdateWidget(covariant _CampusServiceCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.id != oldWidget.id) {
      _coordinator?.unregister(oldWidget.id, this);
    }
    _register();
  }

  void _register() {
    final action = widget.onRefresh;
    if (action != null && widget.autoRefresh) {
      _coordinator?.register(widget.id, this, action);
    } else {
      _coordinator?.unregister(widget.id, this);
    }
  }

  @override
  void dispose() {
    _coordinator?.unregister(widget.id, this);
    super.dispose();
  }

  Future<void> _refresh() async {
    final coordinator = _coordinator;
    if (coordinator != null && widget.autoRefresh) {
      await coordinator.refresh([widget.refreshWith ?? widget.id]);
      return;
    }
    final action = widget.onRefresh;
    if (action == null || _localStatus == HomeRefreshStatus.loading) return;
    setState(() {
      _localStatus = HomeRefreshStatus.loading;
      _localError = null;
    });
    try {
      await action();
      if (mounted) setState(() => _localStatus = HomeRefreshStatus.succeeded);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _localStatus = HomeRefreshStatus.failed;
        _localError = _friendlyError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final id = widget.id;
    final meta = homeWidgetMetaFor(id);
    final refreshId = widget.refreshWith ?? id;
    final sharedStatus = _coordinator?.statusOf(refreshId);
    final status = widget.autoRefresh && sharedStatus != null
        ? (sharedStatus == HomeRefreshStatus.failed && widget.sharedFailure == false
            ? HomeRefreshStatus.succeeded
            : sharedStatus)
        : _localStatus;
    final canRefresh = widget.onRefresh != null ||
        (widget.refreshWith != null && (_coordinator?.canRefresh(refreshId) ?? false));
    final busy = widget.loading || status == HomeRefreshStatus.loading;
    final error =
        widget.errorText ?? _localError ?? (status == HomeRefreshStatus.failed ? '更新失败，请重试' : null);
    final original = widget.child;
    final primary = ServiceProvider.of(context).authService;
    final accounts = ServiceProvider.of(context).thirdPartyAuthService;
    final size = _CampusWidgetSize.of(context);
    final skeleton = _campusServiceSkeletonFor(context, id, size);
    final showInitialSkeleton =
        original is _CompactPromptBody && busy && error == null && skeleton != null;
    final resolvedBody = !widget.autoRefresh || original is! _CompactPromptBody
        ? original
        : switch (status) {
            HomeRefreshStatus.loading => original,
            HomeRefreshStatus.succeeded => _CompactPromptBody(
                icon: original.icon,
                title: widget.emptyLabel,
              ),
            HomeRefreshStatus.failed => const SizedBox.shrink(),
            HomeRefreshStatus.idle when !primary.isLoggedIn =>
              _CompactPromptBody(icon: original.icon, title: '登录后查看'),
            HomeRefreshStatus.idle when !accounts.hasIdsBinding =>
              _CompactPromptBody(icon: original.icon, title: '绑定校园账号后查看'),
            HomeRefreshStatus.idle => original,
          };
    final body = skeleton == null
        ? resolvedBody
        : TpSkeletonTransition(
            loading: showInitialSkeleton,
            semanticLabel: '正在查询${meta.title}',
            skeleton: skeleton,
            child: resolvedBody,
          );

    return LayoutBuilder(
      builder: (context, constraints) => TpCard(
        key: ValueKey('home.widget-${id.key}'),
        title: meta.title,
        leadingIcon: homeWidgetIcon(id),
        trailing: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: constraints.maxWidth * .48),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.badge != null) Flexible(child: widget.badge!),
              if (canRefresh)
                SizedBox(
                  width: 44,
                  height: 44,
                  child: busy
                      ? const Center(child: AdaptiveActivityIndicator(size: 16))
                      : TpIconButton(
                          key: ValueKey('home.widget-refresh-${id.key}'),
                          tooltip: '刷新${meta.title}',
                          icon: TpIcons.refresh,
                          size: 40,
                          iconSize: TpTokens.iconXs,
                          color: colors.textSecondary,
                          onPressed: _refresh,
                        ),
                )
              else
                Icon(
                  TpIcons.chevronRight,
                  size: TpTokens.iconS,
                  color: colors.textMuted,
                ),
            ],
          ),
        ),
        onTap: () => _openCampusWidgetFeature(context, id),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  TpTokens.cardPaddingHorizontal,
                  0,
                  TpTokens.cardPaddingHorizontal,
                  TpTokens.space2,
                ),
                child: Text(
                  error,
                  style: TpTypography.itemMeta(colors).copyWith(
                    color: colors.dangerRed,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            body,
          ],
        ),
      ),
    );
  }
}

class _CompactPromptBody extends StatelessWidget {
  const _CompactPromptBody({
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        TpTokens.cardPaddingHorizontal,
        TpTokens.space1,
        TpTokens.cardPaddingHorizontal,
        TpTokens.space4,
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: colors.surfaceSubtle,
              borderRadius: BorderRadius.circular(TpTokens.radiusS),
            ),
            child: Icon(icon, size: TpTokens.iconS, color: colors.textMuted),
          ),
          const SizedBox(width: TpTokens.space3),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TpTypography.itemTitle(colors).copyWith(fontSize: 13.5),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: TpTypography.itemMeta(colors),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Returns a dedicated 1:1 skeleton matching the exact loaded layout of [id],
/// or `null` when [id] does not have a predictable initial-loading card layout.
Widget? _campusServiceSkeletonFor(
  BuildContext context,
  HomeWidgetId id,
  HomeWidgetSize size,
) {
  final colors = context.tpColors;
  final standardLimit = switch (size) {
    HomeWidgetSize.small => 1,
    HomeWidgetSize.medium => 3,
    HomeWidgetSize.large => 5,
  };
  final compactLimit = switch (size) {
    HomeWidgetSize.small => 1,
    HomeWidgetSize.medium => 2,
    HomeWidgetSize.large => 3,
  };

  const titleFactors = [0.60, 0.48, 0.66, 0.52, 0.58];
  const subtitleFactors = [0.50, 0.42, 0.56, 0.46, 0.52];

  return switch (id) {
    // Matches _GradesHomeWidget: _academicOverviewPadding meta line + TpCell
    // rows with semester/credits subtitle and score TpBadge trailing.
    HomeWidgetId.campusGrades => TpEnsureSkeletonScope(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: _academicOverviewPadding,
              child: TpSkeletonText(
                style: TpTypography.itemMeta(colors),
                widthFactor: size == HomeWidgetSize.large ? 0.56 : 0.36,
              ),
            ),
            for (var i = 0; i < standardLimit; i++)
              TpCellSkeleton(
                hasSubtitle: true,
                hasTrailing: true,
                trailingWidth: 36,
                trailingHeight: 20,
                showDivider: i < standardLimit - 1,
                titleWidthFactor: titleFactors[i % titleFactors.length],
                subtitleWidthFactor: size == HomeWidgetSize.large
                    ? (subtitleFactors[i % subtitleFactors.length] + 0.14)
                    : subtitleFactors[i % subtitleFactors.length],
              ),
          ],
        ),
      ),

    // Matches _StudyPlanHomeWidget: _academicOverviewPadding total-credits line
    // + TpCell category rows with credit progress subtitle and status TpBadge.
    HomeWidgetId.campusStudyPlan => TpEnsureSkeletonScope(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: _academicOverviewPadding,
              child: TpSkeletonText(
                style: TpTypography.itemMeta(colors),
                widthFactor: size == HomeWidgetSize.large ? 0.62 : 0.44,
              ),
            ),
            for (var i = 0; i < standardLimit; i++)
              TpCellSkeleton(
                hasSubtitle: true,
                hasTrailing: true,
                trailingWidth: 48,
                trailingHeight: 20,
                showDivider: i < standardLimit - 1,
                titleWidthFactor: titleFactors[i % titleFactors.length],
                subtitleWidthFactor: size == HomeWidgetSize.small ? 0.42 : 0.68,
              ),
          ],
        ),
      ),

    // Matches _CertificatesHomeWidget: TpCell rows with status/date subtitle
    // and optional "PDF 可用" TpBadge trailing.
    HomeWidgetId.campusCertificates => TpEnsureSkeletonScope(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < compactLimit; i++)
              TpCellSkeleton(
                hasSubtitle: true,
                hasTrailing: i == 0,
                trailingWidth: 58,
                trailingHeight: 20,
                showDivider: i < compactLimit - 1,
                titleWidthFactor: titleFactors[i % titleFactors.length],
                subtitleWidthFactor: size == HomeWidgetSize.large ? 0.72 : 0.56,
              ),
          ],
        ),
      ),

    // Matches _PnpMinorHomeWidget: _academicOverviewPadding Wrap of P/NP & 辅修
    // window badges + plain TpCell rows (no trailing badge or chevron).
    HomeWidgetId.campusPnpMinor => TpEnsureSkeletonScope(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: _academicOverviewPadding,
              child: Wrap(
                spacing: TpTokens.space2,
                runSpacing: TpTokens.space1,
                children: [
                  TpSkeleton.pill(width: 74, height: 22),
                  TpSkeleton.pill(width: 68, height: 22),
                ],
              ),
            ),
            for (var i = 0; i < compactLimit; i++)
              TpCellSkeleton(
                hasSubtitle: true,
                showDivider: i < compactLimit - 1,
                titleWidthFactor: titleFactors[i % titleFactors.length],
                subtitleWidthFactor: size == HomeWidgetSize.large ? 0.78 : 0.62,
              ),
          ],
        ),
      ),

    // Matches _BlackboardHomeWidget: announcement TpCell (subtitle on large) +
    // course TpCell rows (course code subtitle on medium/large) with chevrons.
    HomeWidgetId.campusBlackboard => TpEnsureSkeletonScope(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TpCellSkeleton(
              hasSubtitle: size == HomeWidgetSize.large,
              showChevron: true,
              showDivider: standardLimit > 1,
              titleWidthFactor: 0.76,
              subtitleWidthFactor: 0.86,
            ),
            for (var i = 1; i < standardLimit; i++)
              TpCellSkeleton(
                hasSubtitle: size != HomeWidgetSize.small,
                showChevron: true,
                showDivider: i < standardLimit - 1,
                titleWidthFactor: titleFactors[i % titleFactors.length],
                subtitleWidthFactor: 0.34,
              ),
          ],
        ),
      ),

    // Matches _EcourseHomeWidget: pending assignment TpCell rows with chevrons
    // and dividers, followed by the single-line "查看全部" TpCell footer.
    HomeWidgetId.campusEcourse => TpEnsureSkeletonScope(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < compactLimit; i++)
              TpCellSkeleton(
                hasSubtitle: true,
                showChevron: true,
                showDivider: true,
                titleWidthFactor: titleFactors[i % titleFactors.length],
                subtitleWidthFactor: 0.66,
              ),
            const TpCellSkeleton(
              hasSubtitle: false,
              showChevron: true,
              showDivider: false,
              titleWidthFactor: 0.28,
            ),
          ],
        ),
      ),

    // Matches _StudentLeaveHomeWidget: bottom TpTokens.space2 padding + TpCell
    // rows with date-range subtitle and approval-status TpBadge trailing.
    HomeWidgetId.campusStudentLeave => TpEnsureSkeletonScope(
        child: Padding(
          padding: const EdgeInsets.only(bottom: TpTokens.space2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < compactLimit; i++)
                TpCellSkeleton(
                  hasSubtitle: true,
                  hasTrailing: true,
                  trailingWidth: 56,
                  trailingHeight: 20,
                  showDivider: i < compactLimit - 1,
                  titleWidthFactor: 0.32 + (i % 2) * 0.10,
                  subtitleWidthFactor: 0.64,
                ),
            ],
          ),
        ),
      ),

    // Matches _HolidayTravelHomeWidget: bottom TpTokens.space2 padding + TpCell
    // rows with region/date subtitle and registration-status TpBadge trailing.
    HomeWidgetId.campusHolidayTravel => TpEnsureSkeletonScope(
        child: Padding(
          padding: const EdgeInsets.only(bottom: TpTokens.space2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < compactLimit; i++)
                TpCellSkeleton(
                  hasSubtitle: true,
                  hasTrailing: true,
                  trailingWidth: 48,
                  trailingHeight: 20,
                  showDivider: i < compactLimit - 1,
                  titleWidthFactor: 0.36 + (i % 2) * 0.10,
                  subtitleWidthFactor: 0.68,
                ),
            ],
          ),
        ),
      ),

    // Matches _JobsHomeWidget: single compact summary TpCell on small, or two
    // program summary TpCells + opening preview TpCells on medium/large.
    HomeWidgetId.campusJobs => TpEnsureSkeletonScope(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (size == HomeWidgetSize.small)
              const TpCellSkeleton(
                hasSubtitle: true,
                showChevron: true,
                titleWidthFactor: 0.32,
                subtitleWidthFactor: 0.78,
              )
            else ...[
              const TpCellSkeleton(
                hasSubtitle: true,
                showChevron: true,
                showDivider: true,
                titleWidthFactor: 0.26,
                subtitleWidthFactor: 0.34,
              ),
              const TpCellSkeleton(
                hasSubtitle: true,
                showChevron: true,
                showDivider: true,
                titleWidthFactor: 0.32,
                subtitleWidthFactor: 0.34,
              ),
              for (var i = 0; i < compactLimit; i++)
                TpCellSkeleton(
                  hasSubtitle: true,
                  showChevron: true,
                  showDivider: i < compactLimit - 1,
                  titleWidthFactor: titleFactors[i % titleFactors.length],
                  subtitleWidthFactor: subtitleFactors[i % subtitleFactors.length],
                ),
            ],
          ],
        ),
      ),

    _ => null,
  };
}
