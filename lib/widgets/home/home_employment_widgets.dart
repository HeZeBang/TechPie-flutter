part of 'home_campus_service_widgets.dart';

typedef _JobsHomeSnapshot = ({
  Object owner,
  Map<CampusJobProgram, List<CampusJobOpening>> openings,
  Set<CampusJobProgram> failed,
  String? error,
});

class _JobsHomeWidget extends StatefulWidget {
  const _JobsHomeWidget();

  @override
  State<_JobsHomeWidget> createState() => _JobsHomeWidgetState();
}

class _JobsHomeWidgetState extends State<_JobsHomeWidget> {
  static const _programs = [
    CampusJobProgram.teachingAssistant,
    CampusJobProgram.workStudy,
  ];

  Object? _owner;
  Object? _request;
  _JobsHomeSnapshot? _snapshot;

  Object _identityOf(ServiceProvider services) => (
        services.campusClients?.emap,
        services.authService.session?.userId,
        services.assignmentService.identityEpoch,
        services.thirdPartyAuthService.idsBinding?.credential?.credentialId,
        services.thirdPartyAuthService.idsAccount?.boundAt,
      );

  void _syncIdentity(ServiceProvider services) {
    final owner = _identityOf(services);
    if (owner == _owner) return;
    _owner = owner;
    _request = null;
    _snapshot = null;
  }

  _JobsHomeSnapshot? _results(HomeRefreshCoordinator? coordinator, Object owner) {
    final result = coordinator == null
        ? _snapshot
        : coordinator.snapshotOf<_JobsHomeSnapshot>(HomeWidgetId.campusJobs);
    return result?.owner == owner ? result : null;
  }

  Future<void> _refresh(
    ServiceProvider services,
    HomeRefreshCoordinator? coordinator,
  ) async {
    final client = services.campusClients?.emap;
    final accounts = services.thirdPartyAuthService;
    if (!mounted ||
        _request != null ||
        client == null ||
        !services.authService.isLoggedIn ||
        !accounts.hasIdsBinding) {
      return;
    }
    final owner = _identityOf(services);
    final generation = coordinator?.generation;
    final previous = _results(coordinator, owner);
    final request = Object();
    final jobs = CampusJobService(client, accounts.idsStudentId);
    bool current() =>
        (mounted || coordinator != null) &&
        identical(_request, request) &&
        _identityOf(services) == owner &&
        coordinator?.generation == generation;

    setState(() => _request = request);
    final successes = <CampusJobProgram, List<CampusJobOpening>>{};
    final failures = <CampusJobProgram>{};
    (Object, StackTrace)? firstFailure;
    try {
      for (final program in _programs) {
        if (!current()) return;
        try {
          successes[program] = await jobs.openings(program);
        } catch (error, stackTrace) {
          failures.add(program);
          firstFailure ??= (error, stackTrace);
        }
      }
      if (!current()) return;
      final failure = firstFailure;
      final snapshot = (
        owner: owner,
        openings: Map<CampusJobProgram, List<CampusJobOpening>>.unmodifiable({
          ...?previous?.openings,
          ...successes,
        }),
        failed: Set<CampusJobProgram>.unmodifiable(failures),
        error: failure == null
            ? null
            : failures.length == _programs.length
                ? _friendlyError(failure.$1)
                : '部分岗位更新失败，可重试',
      );
      coordinator?.saveSnapshot(HomeWidgetId.campusJobs, snapshot, generation: generation);
      if (mounted && coordinator == null) setState(() => _snapshot = snapshot);
      if (failure != null) Error.throwWithStackTrace(failure.$1, failure.$2);
    } finally {
      jobs.dispose();
      if (mounted && identical(_request, request)) {
        setState(() => _request = null);
      }
    }
  }

  void _openProgram(BuildContext context, CampusJobProgram program) {
    unawaited(
      pushAdaptivePage<void>(
        context,
        builder: (_) => CampusJobsPage(initialProgram: program),
      ),
    );
  }

  String _programStatus(CampusJobProgram program, _JobsHomeSnapshot? result) {
    final count = result?.openings[program]?.length;
    if (result?.failed.contains(program) ?? false) {
      return count == null ? '查询失败' : '上次查询 $count 项';
    }
    return count == null ? '待查询' : '在招 $count 项';
  }

  @override
  Widget build(BuildContext context) {
    final services = ServiceProvider.of(context);
    final coordinator = HomeRefreshScope.maybeOf(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        services.authService,
        services.thirdPartyAuthService,
      ]),
      builder: (context, _) {
        _syncIdentity(services);
        final ready = services.campusClients?.emap != null &&
            services.authService.isLoggedIn &&
            services.thirdPartyAuthService.hasIdsBinding;
        final size = _CampusWidgetSize.of(context);
        final results = _results(coordinator, _owner!);
        final openings = results?.openings ?? const {};
        final preview = [
          for (final program in _programs)
            for (final job in openings[program] ?? const <CampusJobOpening>[]) (program, job),
        ].take(_CampusWidgetSize.previewLimit(context, 3)).toList();
        final compact = size == HomeWidgetSize.small;

        return _CampusServiceCard(
          id: HomeWidgetId.campusJobs,
          loading: _request != null,
          errorText: _request == null ? results?.error : null,
          emptyLabel: '暂无在招岗位',
          onRefresh: ready ? () => _refresh(services, coordinator) : null,
          child: !ready || results == null
              ? _CompactPromptBody(
                  icon: TpIcons.briefcase,
                  title: ready ? '查询可申请岗位' : '需要绑定校园账号',
                  subtitle: ready ? null : _compactNoticeText(services),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (compact)
                      TpListRow(
                        title: '查看岗位',
                        subtitle: [
                          for (final program in _programs)
                            '${program.label} ${_programStatus(program, results)}',
                        ].join(' · '),
                        showChevron: true,
                        onTap: () => _openProgram(
                          context,
                          _programs.firstWhere(
                            (program) => openings[program]?.isNotEmpty ?? false,
                            orElse: () => CampusJobProgram.workStudy,
                          ),
                        ),
                      )
                    else ...[
                      for (final program in _programs)
                        TpListRow(
                          title: program.label,
                          subtitle: _programStatus(program, results),
                          showChevron: true,
                          showDivider: program != _programs.last || preview.isNotEmpty,
                          onTap: () => _openProgram(context, program),
                        ),
                      for (final (index, (program, job)) in preview.indexed)
                        TpListRow(
                          title: job.title,
                          subtitle: job.unit.isEmpty ? program.label : job.unit,
                          showChevron: true,
                          showDivider: index < preview.length - 1,
                          onTap: () => _openProgram(context, program),
                        ),
                    ],
                  ],
                ),
        );
      },
    );
  }
}

class _StudentAllowanceHomeWidget extends StatefulWidget {
  const _StudentAllowanceHomeWidget();

  @override
  State<_StudentAllowanceHomeWidget> createState() => _StudentAllowanceHomeWidgetState();
}

class _StudentAllowanceHomeWidgetState extends State<_StudentAllowanceHomeWidget> {
  int? _revision;
  Object? _request;
  String? _error;
  StudentAllowanceReport? _report;

  void _syncRevision(StudentAllowanceService service) {
    if (_revision == service.accountRevision && service.access == StudentAllowanceAccess.ready) {
      return;
    }
    _revision = service.accountRevision;
    _request = null;
    _report = null;
    _error = null;
  }

  Future<void> _query(StudentAllowanceService service) async {
    if (_request != null || service.access != StudentAllowanceAccess.ready) {
      return;
    }
    final revision = service.accountRevision;
    final request = Object();
    final now = DateTime.now().toUtc().add(const Duration(hours: 8));
    final period = StudentAllowancePeriod(
      DateTime.utc(now.year, now.month - 2),
      DateTime.utc(now.year, now.month),
    );
    bool current() =>
        mounted && identical(_request, request) && revision == service.accountRevision;

    setState(() {
      _request = request;
      _error = null;
    });
    try {
      final report = await service.query(period);
      if (current()) setState(() => _report = report);
    } catch (error) {
      if (current()) setState(() => _error = _friendlyError(error));
    } finally {
      if (current()) setState(() => _request = null);
    }
  }

  static final _amountFormatter = NumberFormat.decimalPattern('en_US');

  static String _formatFen(int? fen) {
    if (fen == null) return '暂无金额';
    final amount = fen.abs();
    final whole = _amountFormatter.format(amount ~/ 100);
    final decimal = (amount % 100).toString().padLeft(2, '0');
    return '${fen < 0 ? '−' : ''}¥$whole.$decimal';
  }

  int? _totalNet(StudentAllowanceReport report) {
    final total = report.total?.netFen;
    if (total != null) return total;
    final months = report.months;
    if (months.isEmpty || months.any((month) => month.netFen == null)) {
      return null;
    }
    return months.fold<int>(0, (sum, month) => sum + month.netFen!);
  }

  @override
  Widget build(BuildContext context) {
    final service = ServiceProvider.of(context).studentAllowanceService;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        _syncRevision(service);
        final access = service.access;
        final ready = access == StudentAllowanceAccess.ready;
        final report = _report;
        final size = _CampusWidgetSize.of(context);
        final months = [
          for (final month in report?.months ?? const <StudentAllowanceEntry>[])
            if (month.month != null) month,
        ]..sort((a, b) => b.month!.compareTo(a.month!));
        final limit = switch (size) {
          HomeWidgetSize.small => 0,
          HomeWidgetSize.medium => 1,
          HomeWidgetSize.large => 3,
        };
        final preview = months.take(limit).toList();

        return _CampusServiceCard(
          id: HomeWidgetId.campusStudentAllowance,
          autoRefresh: false,
          errorText: _error,
          child: !ready
              ? _CompactPromptBody(
                  icon: TpIcons.allowance,
                  title: access == StudentAllowanceAccess.signIn ? '登录后查看' : '绑定校园账号后查看',
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (report != null && (months.isNotEmpty || report.total != null)) ...[
                      TpListRow(
                        title: '近三个月实发合计',
                        subtitle: size == HomeWidgetSize.small ? null : '${months.length} 个月有发放记录',
                        value: _formatFen(_totalNet(report)),
                        showDivider: preview.isNotEmpty,
                      ),
                      for (final (index, month) in preview.indexed)
                        TpListRow(
                          title: '${month.month!.year}年${month.month!.month}月',
                          subtitle: size == HomeWidgetSize.large
                              ? '${month.categories.length} 个津贴项目'
                              : null,
                          value: _formatFen(month.netFen),
                          showDivider: index < preview.length - 1,
                        ),
                    ] else if (report != null)
                      const _CompactPromptBody(
                        icon: TpIcons.allowance,
                        title: '近三个月无发放记录',
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        TpTokens.cardPaddingHorizontal,
                        0,
                        TpTokens.cardPaddingHorizontal,
                        TpTokens.space3,
                      ),
                      child: AdaptiveButton(
                        key: const ValueKey('home.allowance-query'),
                        icon: TpIcons.search,
                        sfSymbol: 'magnifyingglass',
                        label: report == null ? '查询近三个月津贴' : '重新查询',
                        loading: _request != null,
                        height: 44,
                        onPressed: () => unawaited(_query(service)),
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}
