part of 'home_campus_service_widgets.dart';

class _BlackboardHomeWidget extends StatefulWidget {
  const _BlackboardHomeWidget();

  @override
  State<_BlackboardHomeWidget> createState() => _BlackboardHomeWidgetState();
}

class _BlackboardHomeWidgetState extends State<_BlackboardHomeWidget> {
  bool _loading = false;
  String? _error;

  Future<void> _refresh(ServiceProvider sp) async {
    final blackboard = sp.campusClients?.blackboard;
    if (_loading || blackboard == null) return;
    final identity = blackboard.client.session.identity();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      Object? failure;
      try {
        await blackboard.courses(refresh: true);
      } catch (error) {
        failure = error;
      }
      if (!mounted || blackboard.client.session.identity() != identity) return;
      await blackboard.announcements();
      if (failure != null) throw failure;
    } catch (error) {
      if (mounted && blackboard.client.session.identity() == identity) {
        setState(() => _error = _friendlyError(error));
      }
      rethrow;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sp = ServiceProvider.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([sp.authService, sp.thirdPartyAuthService]),
      builder: (context, _) {
        final blackboard = sp.campusClients?.blackboard;
        final ready = blackboard != null &&
            sp.authService.isLoggedIn &&
            sp.thirdPartyAuthService.hasIdsBinding;
        final courses = ready ? blackboard.cachedCourses : const <BlackboardCourse>[];
        // Blackboard returns its announcement list with newest entries first.
        final notice = ready
            ? blackboard.cachedAnnouncements
                .where((entry) => entry.title.trim().isNotEmpty)
                .firstOrNull
            : null;
        final topTerm = courses.firstOrNull?.term.trim();
        final termOrder = topTerm == null ? null : parseBlackboardTermSortKey(topTerm);
        final size = _CampusWidgetSize.of(context);
        final limit = _CampusWidgetSize.previewLimit(context, 3);
        final preview = courses
            .where(
              (course) =>
                  topTerm == null ||
                  topTerm.isEmpty ||
                  course.term.trim() == topTerm ||
                  (termOrder != null && parseBlackboardTermSortKey(course.term) == termOrder),
            )
            .take(notice == null ? limit : limit - 1)
            .toList();

        return _CampusServiceCard(
          id: HomeWidgetId.campusBlackboard,
          loading: _loading,
          errorText: _error,
          onRefresh: ready ? () => _refresh(sp) : null,
          emptyLabel: '暂无课程或公告',
          badge: topTerm != null && topTerm.isNotEmpty && size != HomeWidgetSize.small
              ? TpBadge(label: topTerm, tone: TpBadgeTone.info)
              : null,
          child: notice == null && preview.isEmpty
              ? _CompactPromptBody(
                  icon: TpIcons.graduation,
                  title: ready ? '尚未查询 Blackboard' : '绑定校园账号后查看',
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (notice != null)
                      TpListRow(
                        title: '最新公告：${notice.title}',
                        subtitle: size == HomeWidgetSize.large && notice.text.isNotEmpty
                            ? notice.text
                            : null,
                        showDivider: preview.isNotEmpty,
                        showChevron: true,
                        onTap: () {
                          final owner = blackboard!.client.session.identity();
                          unawaited(
                            pushAdaptivePage<void>(
                              context,
                              builder: (_) => ElearningHubPage(
                                initialAnnouncement: notice,
                                owner: owner,
                              ),
                            ),
                          );
                        },
                      ),
                    for (var i = 0; i < preview.length; i++)
                      TpListRow(
                        title: preview[i].name,
                        subtitle: size != HomeWidgetSize.small && preview[i].code.isNotEmpty
                            ? preview[i].code
                            : null,
                        showChevron: true,
                        showDivider: i < preview.length - 1,
                        onTap: () => unawaited(
                          openBlackboardCourse(context, blackboard!, preview[i]),
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _ElrcRecordingsHomeWidget extends StatelessWidget {
  const _ElrcRecordingsHomeWidget();

  @override
  Widget build(BuildContext context) => const _CampusServiceCard(
        id: HomeWidgetId.campusElrcRecordings,
        child: SizedBox.shrink(),
      );
}

class _EcourseHomeWidget extends StatelessWidget {
  const _EcourseHomeWidget();

  @override
  Widget build(BuildContext context) {
    final sp = ServiceProvider.of(context);
    final service = sp.assignmentService;
    return ListenableBuilder(
      listenable: Listenable.merge([
        sp.authService,
        sp.thirdPartyAuthService,
        service,
      ]),
      builder: (context, _) {
        final ready = sp.authService.isLoggedIn && sp.thirdPartyAuthService.hasIdsBinding;
        final records = ready
            ? service.visibleAssignments.where((item) => item.platform == 'ecourse').toList()
            : const <Assignment>[];
        final supported = service.supportsEcourseSync;
        if (!ready || (!supported && records.isEmpty)) {
          return const _CampusServiceCard(
            id: HomeWidgetId.campusEcourse,
            child: SizedBox.shrink(),
          );
        }

        final now = DateTime.now();
        final pending = records.where((item) => !service.isCompleted(item)).toList();
        final upcoming = pending.where((item) => !item.effectiveDue.isBefore(now)).toList()
          ..sort((a, b) => a.effectiveDue.compareTo(b.effectiveDue));
        final overdue = pending.where((item) => item.effectiveDue.isBefore(now)).toList()
          ..sort((a, b) => b.effectiveDue.compareTo(a.effectiveDue));
        final preview =
            [...upcoming, ...overdue].take(_CampusWidgetSize.previewLimit(context, 3)).toList();
        final status = HomeRefreshScope.maybeOf(context)?.statusOf(HomeWidgetId.deadlines);
        final hasError = service.error != null || service.platformErrors.containsKey('ecourse');
        final hasResult = records.isNotEmpty ||
            status == HomeRefreshStatus.succeeded ||
            status == HomeRefreshStatus.failed && !hasError;
        return _CampusServiceCard(
          id: HomeWidgetId.campusEcourse,
          refreshWith: supported ? HomeWidgetId.deadlines : null,
          sharedFailure: hasError,
          emptyLabel: '暂无未交作业',
          errorText: hasError ? 'E 云课堂作业更新失败' : null,
          badge: hasResult ? TpBadge(label: '${pending.length} 项未交') : null,
          child: preview.isEmpty && !hasResult
              ? const _CompactPromptBody(
                  icon: TpIcons.classroom,
                  title: '尚未同步 E 云课堂作业',
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final item in preview)
                      TpListRow(
                        title: item.title,
                        subtitle: [
                          if (item.course.isNotEmpty) item.course,
                          DateFormat('MM/dd HH:mm').format(item.effectiveDue),
                          if (item.effectiveDue.isBefore(now)) '已逾期',
                        ].join(' · '),
                        showChevron: true,
                        showDivider: true,
                        onTap: () => unawaited(openDeadlineDetails(context, item)),
                      ),
                    TpListRow(
                      title: '查看全部',
                      showChevron: true,
                      onTap: () => _openCampusWidgetFeature(context, HomeWidgetId.campusEcourse),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

class _CourseCatalogHomeWidget extends StatelessWidget {
  const _CourseCatalogHomeWidget();

  @override
  Widget build(BuildContext context) {
    final sp = ServiceProvider.of(context);
    final service = sp.courseCatalog;
    return ListenableBuilder(
      listenable: Listenable.merge([
        sp.authService,
        sp.thirdPartyAuthService,
        if (service != null) service,
      ]),
      builder: (context, _) {
        final ready = service != null && service.owner != null;
        final history = ready ? service.history : const <String>[];
        final recent = history.take(_CampusWidgetSize.previewLimit(context, 3)).toList();

        return _CampusServiceCard(
          id: HomeWidgetId.campusCourseCatalog,
          child: recent.isEmpty
              ? const SizedBox.shrink()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < recent.length; i++)
                      TpListRow(
                        title: recent[i],
                        icon: TpIcons.search,
                        showChevron: true,
                        showDivider: i < recent.length - 1,
                        onTap: () {
                          final owner = service!.owner;
                          final generation = service.generation;
                          unawaited(
                            pushAdaptivePage<void>(
                              context,
                              builder: (_) => CourseCatalogSearchPage(
                                service: service,
                                initialKeyword:
                                    owner == service.owner && generation == service.generation
                                        ? recent[i]
                                        : null,
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _CourseBenchHomeWidget extends StatelessWidget {
  const _CourseBenchHomeWidget();

  @override
  Widget build(BuildContext context) {
    final service = ServiceProvider.of(context).courseBenchService;
    if (service == null) {
      return const _CampusServiceCard(
        id: HomeWidgetId.campusCourseBench,
        autoRefresh: false,
        child: SizedBox.shrink(),
      );
    }

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final limit = _CampusWidgetSize.previewLimit(context, 3);
        final recent = service.cachedRecentComments.take(limit).toList();
        if (recent.isNotEmpty) {
          return _CampusServiceCard(
            id: HomeWidgetId.campusCourseBench,
            autoRefresh: false,
            onRefresh: () async {
              await Future.wait<void>([
                service.loadCourses(forceRefresh: true),
                service.loadRecentComments(page: 1),
              ]);
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < recent.length; i++)
                  TpListRow(
                    title: recent[i].displayTitle.isNotEmpty
                        ? recent[i].displayTitle
                        : (recent[i].course?.name ?? '课程评教'),
                    subtitle: [
                      if (recent[i].course != null) recent[i].course!.name,
                      if (recent[i].semester > 0) recent[i].semesterLabel,
                    ].join(' · '),
                    trailing: recent[i].scores.any((s) => s > 0)
                        ? TpBadge(
                            label: CourseBenchScore.formatScore(recent[i].averageScore),
                            tone: TpBadgeTone.brand,
                          )
                        : null,
                    showChevron: recent[i].course != null,
                    showDivider: i < recent.length - 1,
                    onTap: recent[i].course == null
                        ? null
                        : () => unawaited(
                              pushAdaptivePage<void>(
                                context,
                                builder: (_) => CourseBenchCourseDetailPage(
                                  courseId: recent[i].course!.id,
                                ),
                              ),
                            ),
                  ),
              ],
            ),
          );
        }

        final topCourses = service.courses
            .where((c) => c.commentNum > 0)
            .take(limit)
            .toList();

        return _CampusServiceCard(
          id: HomeWidgetId.campusCourseBench,
          autoRefresh: false,
          onRefresh: () async {
            await Future.wait<void>([
              service.loadCourses(forceRefresh: true),
              service.loadRecentComments(page: 1),
            ]);
          },
          child: topCourses.isEmpty
              ? const SizedBox.shrink()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < topCourses.length; i++)
                      TpListRow(
                        title: topCourses[i].name,
                        subtitle: '${topCourses[i].code} · ${topCourses[i].commentNum} 条评教',
                        trailing: TpBadge(
                          label: topCourses[i].tier.hasEnoughData
                              ? CourseBenchScore.formatScore(topCourses[i].averageScore)
                              : '评教',
                          tone: TpBadgeTone.brand,
                        ),
                        showChevron: true,
                        showDivider: i < topCourses.length - 1,
                        onTap: () => unawaited(
                          pushAdaptivePage<void>(
                            context,
                            builder: (_) => CourseBenchCourseDetailPage(
                              courseId: topCourses[i].id,
                              initialCourse: topCourses[i],
                            ),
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
