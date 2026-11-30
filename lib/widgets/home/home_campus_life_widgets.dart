part of 'home_campus_service_widgets.dart';

DateTime? _campusRecordDate(String? value) =>
    value == null ? null : DateTime.tryParse(value.trim().replaceAll('/', '-'));

List<T> _recentCampusRecords<T>(
  Iterable<T> records,
  DateTime? Function(T) dateOf,
) {
  final dated = [
    for (final (index, record) in records.indexed)
      (index: index, record: record, date: dateOf(record)),
  ]..sort((a, b) {
      final first = a.date;
      final second = b.date;
      final byDate = first == null
          ? (second == null ? 0 : 1)
          : (second == null ? -1 : second.compareTo(first));
      return byDate == 0 ? a.index.compareTo(b.index) : byDate;
    });
  return [for (final item in dated) item.record];
}

class _OaGymHomeWidget extends StatelessWidget {
  const _OaGymHomeWidget();

  @override
  Widget build(BuildContext context) {
    final sp = ServiceProvider.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([sp.authService, sp.thirdPartyAuthService]),
      builder: (context, _) {
        final ready = sp.authService.isLoggedIn && sp.thirdPartyAuthService.hasIdsBinding;
        final limit = _CampusWidgetSize.previewLimit(context, 3);
        final sports = OaSport.values.take(limit).toList();
        return _CampusServiceCard(
          id: HomeWidgetId.campusOaGym,
          child: !ready
              ? _CompactPromptBody(
                  icon: TpIcons.gym,
                  title: '查询场地',
                  subtitle: _compactNoticeText(sp),
                )
              : Column(
                  children: [
                    for (final (index, sport) in sports.indexed)
                      TpListRow(
                        title: sport.label,
                        showChevron: true,
                        showDivider: index < sports.length - 1,
                        onTap: () => unawaited(
                          pushAdaptivePage<void>(
                            context,
                            builder: (_) => OaGymPage(initialSearchSport: sport),
                          ),
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _StudentLeaveHomeWidget extends StatefulWidget {
  const _StudentLeaveHomeWidget();

  @override
  State<_StudentLeaveHomeWidget> createState() => _StudentLeaveHomeWidgetState();
}

class _StudentLeaveHomeWidgetState extends State<_StudentLeaveHomeWidget> {
  bool _loading = false;
  String? _error;

  Future<void> _refresh() async {
    final service = ServiceProvider.of(context).studentLeaveService;
    if (_loading || service == null) return;
    final rev = service.revision;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await service.refresh();
    } catch (e) {
      if (mounted && rev == service.revision) {
        setState(() => _error = _friendlyError(e));
      }
      rethrow;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _subtitleFor(StudentLeave record) {
    final period =
        [record['QJKSRQ'], record['QJJSRQ']].where((v) => v.isNotEmpty).toSet().join(' 至 ');
    if (period.isNotEmpty) return period;
    return record['SQRQ'];
  }

  @override
  Widget build(BuildContext context) {
    final sp = ServiceProvider.of(context);
    final service = sp.studentLeaveService;
    return ListenableBuilder(
      listenable: Listenable.merge([
        sp.authService,
        sp.thirdPartyAuthService,
        if (service != null) service,
      ]),
      builder: (context, _) {
        final ready = service != null && service.ready;
        final history = ready ? service.history : const <StudentLeave>[];
        final preview = _recentCampusRecords(
          history,
          (record) => _campusRecordDate(record['SQRQ']) ?? _campusRecordDate(record['QJKSRQ']),
        ).take(_CampusWidgetSize.previewLimit(context, 3)).toList();

        return _CampusServiceCard(
          id: HomeWidgetId.campusStudentLeave,
          emptyLabel: '暂无请假记录',
          loading: _loading,
          errorText: _error,
          onRefresh: ready ? () => _refresh() : null,
          badge: history.isEmpty
              ? null
              : TpBadge(
                  label: '${history.length} 条',
                  tone: TpBadgeTone.brand,
                ),
          child: preview.isEmpty
              ? _CompactPromptBody(
                  icon: TpIcons.building,
                  title: ready ? '尚未查询请假记录' : '需要绑定校园 IDS',
                  subtitle: _compactNoticeText(sp),
                )
              : Padding(
                  padding: const EdgeInsets.only(bottom: TpTokens.space2),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < preview.length; i++)
                        TpListRow(
                          title: preview[i].type.isEmpty ? '请假申请' : preview[i].type,
                          subtitle: _subtitleFor(preview[i]),
                          trailing: preview[i].status.isEmpty
                              ? null
                              : TpBadge(
                                  label: preview[i].status,
                                  tone: _statusBadgeTone(preview[i].status),
                                ),
                          showDivider: i < preview.length - 1,
                        ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

class _HolidayTravelHomeWidget extends StatefulWidget {
  const _HolidayTravelHomeWidget();

  @override
  State<_HolidayTravelHomeWidget> createState() => _HolidayTravelHomeWidgetState();
}

class _HolidayTravelHomeWidgetState extends State<_HolidayTravelHomeWidget> {
  bool _loading = false;
  String? _error;

  Future<void> _refresh() async {
    final service = ServiceProvider.of(context).holidayTravelService;
    if (_loading || service == null) return;
    final rev = service.revision;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await service.refresh();
    } catch (e) {
      if (mounted && rev == service.revision) {
        setState(() => _error = _friendlyError(e));
      }
      rethrow;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _subtitleFor(HolidayTravel record) {
    final date = record.registrationDate ??
        _campusRecordDate(record['DJRQ']) ??
        _campusRecordDate(record['LXRQ']);
    final dateText = date == null
        ? ''
        : '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    return [record.region, dateText].where((s) => s.isNotEmpty).join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final sp = ServiceProvider.of(context);
    final service = sp.holidayTravelService;
    return ListenableBuilder(
      listenable: Listenable.merge([
        sp.authService,
        sp.thirdPartyAuthService,
        if (service != null) service,
      ]),
      builder: (context, _) {
        final ready = service != null && service.ready;
        final history = ready ? service.history : const <HolidayTravel>[];
        final preview = _recentCampusRecords(
          history,
          (record) =>
              record.registrationDate ??
              _campusRecordDate(record['DJRQ']) ??
              _campusRecordDate(record['LXRQ']),
        ).take(_CampusWidgetSize.previewLimit(context, 3)).toList();

        return _CampusServiceCard(
          id: HomeWidgetId.campusHolidayTravel,
          emptyLabel: '暂无离返校登记',
          loading: _loading,
          errorText: _error,
          onRefresh: ready ? () => _refresh() : null,
          badge: history.isEmpty
              ? null
              : TpBadge(
                  label: '${history.length} 条',
                  tone: TpBadgeTone.info,
                ),
          child: preview.isEmpty
              ? _CompactPromptBody(
                  icon: TpIcons.luggage,
                  title: ready ? '尚未查询离返校登记' : '需要绑定校园 IDS',
                  subtitle: _compactNoticeText(sp),
                )
              : Padding(
                  padding: const EdgeInsets.only(bottom: TpTokens.space2),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < preview.length; i++)
                        TpListRow(
                          title: preview[i].holiday.isEmpty ? '节假日离返校' : preview[i].holiday,
                          subtitle: _subtitleFor(preview[i]),
                          trailing: preview[i].status.isEmpty
                              ? null
                              : TpBadge(
                                  label: preview[i].status,
                                  tone: _statusBadgeTone(preview[i].status),
                                ),
                          showDivider: i < preview.length - 1,
                        ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

class _ActivitiesHomeWidget extends StatefulWidget {
  const _ActivitiesHomeWidget();

  @override
  State<_ActivitiesHomeWidget> createState() => _ActivitiesHomeWidgetState();
}

class _ActivityHistorySnapshot {
  const _ActivityHistorySnapshot(this.owner, this.records);

  final String owner;
  final List<EgateAppSignRecord> records;
}

class _ActivitiesHomeWidgetState extends State<_ActivitiesHomeWidget> {
  static const _id = HomeWidgetId.campusActivities;
  String? _ownerKey;
  bool _loading = false;
  String? _error;
  _ActivityHistorySnapshot? _localHistory;

  String _identityOf(ServiceProvider sp) {
    final user = sp.authService.session?.userId ?? '';
    final ids = sp.thirdPartyAuthService.idsAccount;
    return '$user|${ids?.account}|${ids?.boundAt}|${sp.assignmentService.identityEpoch}';
  }

  void _syncIdentity(String identity) {
    if (identity == _ownerKey) return;
    _ownerKey = identity;
    _error = null;
    _localHistory = null;
  }

  _ActivityHistorySnapshot? _snapshotOf(HomeRefreshCoordinator? coordinator) =>
      coordinator?.snapshotOf<_ActivityHistorySnapshot>(_id) ?? _localHistory;

  Future<void> _refresh(
    ServiceProvider sp,
    HomeRefreshCoordinator? coordinator,
  ) async {
    if (!mounted || _loading) return;
    final identity = _identityOf(sp);
    final generation = coordinator?.generation;
    final before = _snapshotOf(coordinator);
    bool isCurrent() =>
        _identityOf(sp) == identity &&
        coordinator?.generation == generation &&
        identical(_snapshotOf(coordinator), before);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await sp.egateAppService.fetchSignHistory();
      if (isCurrent()) _applyHistory(coordinator, generation, identity, rows);
    } catch (e) {
      if (isCurrent()) {
        if (mounted) setState(() => _error = _friendlyError(e));
        rethrow;
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _applyHistory(
    HomeRefreshCoordinator? coordinator,
    int? generation,
    String identity,
    List<EgateAppSignRecord> rows,
  ) {
    final history = _ActivityHistorySnapshot(
      identity,
      _recentCampusRecords(
        rows.where((record) => record.activityName.trim().isNotEmpty),
        (record) => _campusRecordDate(record.date),
      ),
    );
    if (coordinator != null) {
      coordinator.saveSnapshot(_id, history, generation: generation!);
    }
    if (!mounted) return;
    setState(() {
      if (coordinator == null) _localHistory = history;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final sp = ServiceProvider.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        sp.authService,
        sp.thirdPartyAuthService,
        sp.egateAppService,
      ]),
      builder: (context, _) {
        final identity = _identityOf(sp);
        _syncIdentity(identity);
        final ready = sp.authService.isLoggedIn && sp.thirdPartyAuthService.hasIdsBinding;
        final size = _CampusWidgetSize.of(context);
        final coordinator = HomeRefreshScope.maybeOf(context);
        final generation = coordinator?.generation;
        final snapshot = _snapshotOf(coordinator);
        final records = snapshot?.owner == identity ? snapshot!.records : null;
        final preview = records?.take(_CampusWidgetSize.previewLimit(context, 3)).toList() ??
            const <EgateAppSignRecord>[];
        final status = coordinator?.statusOf(_id);
        final busy = _loading || status == HomeRefreshStatus.loading;
        final canScan = ScannerPage.supportsCamera;

        return _CampusServiceCard(
          id: _id,
          loading: _loading,
          errorText: _error,
          onRefresh: ready ? () => _refresh(sp, coordinator) : null,
          child: !ready
              ? _CompactPromptBody(
                  icon: TpIcons.scan,
                  title: '查看签到记录',
                  subtitle: _compactNoticeText(sp),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        TpTokens.cardPaddingHorizontal,
                        TpTokens.space1,
                        TpTokens.cardPaddingHorizontal,
                        TpTokens.space2,
                      ),
                      child: AdaptiveButton(
                        icon: canScan ? TpIcons.qrCode : TpIcons.edit,
                        sfSymbol: canScan ? 'qrcode.viewfinder' : 'keyboard',
                        label: canScan ? '扫码签到' : '手动签到',
                        role: AdaptiveButtonRole.prominent,
                        onPressed: () => unawaited(
                          pushAdaptivePage<void>(
                            context,
                            builder: (_) => EgateAppPage(
                              initialEntry: canScan ? EgateAppEntry.camera : EgateAppEntry.manual,
                              onSignHistoryLoaded: (rows) {
                                if (_identityOf(sp) == identity &&
                                    coordinator?.generation == generation) {
                                  _applyHistory(coordinator, generation, identity, rows);
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (preview.isEmpty && (busy || records != null) && _error == null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          TpTokens.cardPaddingHorizontal,
                          0,
                          TpTokens.cardPaddingHorizontal,
                          TpTokens.space2,
                        ),
                        child: Text(
                          busy ? '正在查询签到记录' : '暂无签到记录',
                          style: TpTypography.itemMeta(context.tpColors),
                        ),
                      ),
                    for (final (index, record) in preview.indexed)
                      TpListRow(
                        title: record.activityName,
                        subtitle: [
                          if (record.date?.isNotEmpty ?? false) record.date!,
                          if (size == HomeWidgetSize.large && record.typeDisplay.isNotEmpty)
                            record.typeDisplay,
                        ].join(' · '),
                        trailing: record.statusDisplay.isEmpty
                            ? null
                            : TpBadge(
                                label: record.statusDisplay,
                                tone: _statusBadgeTone(record.statusDisplay),
                              ),
                        showDivider: index < preview.length - 1,
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _CounselingHomeWidget extends StatelessWidget {
  const _CounselingHomeWidget();

  @override
  Widget build(BuildContext context) => const _CampusServiceCard(
        id: HomeWidgetId.campusCounseling,
        child: SizedBox.shrink(),
      );
}

class _LibraryReservationHomeWidget extends StatelessWidget {
  const _LibraryReservationHomeWidget();

  @override
  Widget build(BuildContext context) {
    final sp = ServiceProvider.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([sp.authService, sp.thirdPartyAuthService]),
      builder: (context, _) {
        final ready =
            sp.authService.isLoggedIn && sp.thirdPartyAuthService.hasIdsBinding;
        final limit = _CampusWidgetSize.previewLimit(context, 3);
        final spaces = LibrarySpaceType.values.take(limit).toList();
        return _CampusServiceCard(
          id: HomeWidgetId.campusLibrary,
          child: !ready
              ? _CompactPromptBody(
                  icon: TpIcons.library,
                  title: '预约空间',
                  subtitle: _compactNoticeText(sp),
                )
              : Column(
                  children: [
                    for (final (index, space) in spaces.indexed)
                      TpListRow(
                        title: space.label,
                        showChevron: true,
                        showDivider: index < spaces.length - 1,
                        onTap: () => unawaited(
                          pushAdaptivePage<void>(
                            context,
                            builder: (_) =>
                                LibraryReservationPage(initialType: space),
                          ),
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }
}
