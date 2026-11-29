part of 'home_campus_service_widgets.dart';

const _academicOverviewPadding = EdgeInsets.fromLTRB(
  TpTokens.cardPaddingHorizontal,
  TpTokens.space1,
  TpTokens.cardPaddingHorizontal,
  TpTokens.space2,
);

String? _firstAcademicField(Map<String, String> fields, List<String> keys) {
  for (final key in keys) {
    final value = fields[key]?.trim();
    if (value != null && value.isNotEmpty && value != '--' && value != '—') {
      return value;
    }
  }
  return null;
}

String? _applicationDate(Map<String, String> fields) =>
    _firstAcademicField(fields, ['申请时间', '申请日期', '报名时间', '退选时间']);

String? _applicationStatus(Map<String, String> fields) => _firstAcademicField(fields, [
      '审核结果',
      '审核状态',
      '申请结果',
      '申请状态',
      '状态',
      '打印状态',
    ]);

final _academicDatePattern = RegExp(
  r'^(\d{4})[-/.年](\d{1,2})[-/.月](\d{1,2})(?:日)?(?=\D|$)',
);

DateTime? _academicDate(String? value) {
  if (value == null) return null;
  final date = _academicDatePattern.firstMatch(value);
  if (date == null) return null;
  return DateTime.tryParse(
    '${date[1]}-${date[2]!.padLeft(2, '0')}-${date[3]!.padLeft(2, '0')}'
    '${value.substring(date.end).trimRight()}',
  );
}

String? _academicTerm(Map<String, String> fields) =>
    _firstAcademicField(fields, ['学年学期', '学期', '修读学期']);

int _compareAcademicRecords(Map<String, String> a, Map<String, String> b) {
  final dateA = _academicDate(_applicationDate(a));
  final dateB = _academicDate(_applicationDate(b));
  if (dateA != null && dateB != null) {
    final dateOrder = dateB.compareTo(dateA);
    if (dateOrder != 0) return dateOrder;
  } else if (dateA != null || dateB != null) {
    return dateA != null ? -1 : 1;
  }
  return compareBlackboardTermNames(_academicTerm(a) ?? '', _academicTerm(b) ?? '');
}

Future<void> _refreshAcademicSections<T>(
  Iterable<T> sections, {
  required bool Function() isCurrent,
  required Future<void> Function(T) refresh,
}) async {
  Object? error;
  StackTrace? stack;
  for (final section in sections) {
    if (!isCurrent()) return;
    try {
      await refresh(section);
    } catch (failure, trace) {
      error ??= failure;
      stack ??= trace;
    }
  }
  if (isCurrent() && error != null) Error.throwWithStackTrace(error, stack!);
}

class _GradesHomeWidget extends StatelessWidget {
  const _GradesHomeWidget();

  @override
  Widget build(BuildContext context) {
    final sp = ServiceProvider.of(context);
    final service = sp.gradeService;
    final colors = context.tpColors;
    final size = _CampusWidgetSize.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([sp.authService, sp.thirdPartyAuthService, service]),
      builder: (context, _) {
        const id = HomeWidgetId.campusGrades;
        final ready = service != null && service.ready;
        final all = ready ? service.courses(GradeScope.all) : const <CourseGrade>[];
        final useMajor = ready &&
            all.isEmpty &&
            service.updated(GradeScope.all) == null &&
            service.courses(GradeScope.major).isNotEmpty;
        final courses = useMajor ? service.courses(GradeScope.major) : all;
        final summary = GradeSummary.of(courses);
        final rows = courses.where((grade) => grade.scoreText.isNotEmpty).indexed.toList()
          ..sort((a, b) {
            final termOrder = compareBlackboardTermNames(a.$2.semester, b.$2.semester);
            return termOrder == 0 ? a.$1.compareTo(b.$1) : termOrder;
          });
        final preview = rows.take(_CampusWidgetSize.previewLimit(context, 3)).toList();
        return _CampusServiceCard(
          id: id,
          onRefresh: ready ? () => service.refresh(GradeScope.all) : null,
          emptyLabel: '暂无课程成绩',
          badge: summary.gpa == null
              ? null
              : TpBadge(
                  label: '${useMajor ? '主修 ' : ''}GPA ${summary.gpa!.toStringAsFixed(2)}',
                  tone: TpBadgeTone.brand,
                ),
          child: courses.isEmpty
              ? _CompactPromptBody(
                  icon: TpIcons.trophy,
                  title: !ready
                      ? '连接教务账号'
                      : service.updated(GradeScope.all) == null
                          ? '成绩待查询'
                          : '暂无课程成绩',
                  subtitle: !ready ? _compactNoticeText(sp) : null,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: _academicOverviewPadding,
                      child: Text(
                        [
                          if (useMajor) '主修',
                          '已获 ${_formatCredit(summary.earnedCredits)} 学分',
                          if (size == HomeWidgetSize.large) '${summary.courseCount} 门课程',
                        ].join(' · '),
                        style: TpTypography.itemMeta(colors),
                      ),
                    ),
                    for (final (index, (_, grade)) in preview.indexed)
                      TpListRow(
                        title: grade.courseName,
                        subtitle: [
                          grade.semester,
                          if (size == HomeWidgetSize.large && grade.credits > 0)
                            '${_formatCredit(grade.credits)} 学分',
                        ].where((value) => value.isNotEmpty).join(' · '),
                        trailing: TpBadge(
                          label: grade.scoreText,
                          tone: switch (grade.passed) {
                            true => TpBadgeTone.success,
                            false => TpBadgeTone.danger,
                            null => TpBadgeTone.muted,
                          },
                        ),
                        showDivider: index < preview.length - 1,
                        onTap: () => _openCampusWidgetFeature(context, id),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

bool? _studyPlanCategoryMet(PlanCategoryProgress category) {
  if (category.met != null) return category.met;
  final required = category.requiredCredits;
  final completed = category.completed;
  return required == null || completed == null ? null : completed >= required;
}

int _studyPlanCategoryPriority(PlanCategoryProgress category) =>
    switch (_studyPlanCategoryMet(category)) {
      false => 0,
      null => 1,
      true => 2,
    };

String? _studyPlanCredits(
  double? completed,
  double? required, {
  required bool showRemaining,
}) {
  if (completed == null || required == null) return null;
  final progress = '${_formatCredit(completed)} / ${_formatCredit(required)} 学分';
  final remaining = required - completed;
  if (!showRemaining || remaining <= 0) return progress;
  return '$progress · 还差 ${_formatCredit(remaining)} 学分';
}

class _StudyPlanHomeWidget extends StatelessWidget {
  const _StudyPlanHomeWidget();

  @override
  Widget build(BuildContext context) {
    final sp = ServiceProvider.of(context);
    final service = sp.studyPlanService;
    final colors = context.tpColors;
    final size = _CampusWidgetSize.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([sp.authService, sp.thirdPartyAuthService, service]),
      builder: (context, _) {
        const id = HomeWidgetId.campusStudyPlan;
        final ready =
            service != null && sp.authService.isLoggedIn && sp.thirdPartyAuthService.hasIdsBinding;
        final snapshot = ready ? service.cached(full: false) ?? service.cached(full: true) : null;
        final percentage = snapshot?.completionPercent;
        final categories = (snapshot?.categories ?? const <PlanCategoryProgress>[]).indexed.toList()
          ..sort((a, b) {
            final priority =
                _studyPlanCategoryPriority(a.$2).compareTo(_studyPlanCategoryPriority(b.$2));
            return priority == 0 ? a.$1.compareTo(b.$1) : priority;
          });
        final preview = categories.take(_CampusWidgetSize.previewLimit(context, 3)).toList();
        final total = _studyPlanCredits(
          snapshot?.completed,
          snapshot?.requiredCredits,
          showRemaining: size == HomeWidgetSize.large,
        );
        return _CampusServiceCard(
          id: id,
          onRefresh: ready
              ? () async {
                  await service.load(full: false, refresh: true);
                }
              : null,
          emptyLabel: '暂无培养计划',
          badge: percentage == null
              ? null
              : TpBadge(
                  label: '${percentage.toStringAsFixed(0)}%',
                  tone: percentage >= 100 ? TpBadgeTone.success : TpBadgeTone.brand,
                ),
          child: total == null && preview.isEmpty
              ? _CompactPromptBody(
                  icon: TpIcons.studyPlan,
                  title: !ready
                      ? '连接教务账号'
                      : snapshot == null
                          ? '培养计划待查询'
                          : '暂无培养计划',
                  subtitle: !ready ? _compactNoticeText(sp) : null,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (total != null)
                      Padding(
                        padding: _academicOverviewPadding,
                        child: Text('已修 $total', style: TpTypography.itemMeta(colors)),
                      ),
                    for (final (index, (_, category)) in preview.indexed)
                      TpListRow(
                        title: category.name,
                        subtitle: _studyPlanCredits(
                          category.completed,
                          category.requiredCredits,
                          showRemaining: size != HomeWidgetSize.small &&
                              _studyPlanCategoryMet(category) == false,
                        ),
                        trailing: switch (_studyPlanCategoryMet(category)) {
                          true => const TpBadge(label: '已达标', tone: TpBadgeTone.success),
                          false => const TpBadge(label: '未达标', tone: TpBadgeTone.warning),
                          null => null,
                        },
                        showDivider: index < preview.length - 1,
                        onTap: () => _openCampusWidgetFeature(context, id),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _CertificatesHomeWidget extends StatelessWidget {
  const _CertificatesHomeWidget();

  Future<void> _refresh(AcademicCertificateService service) {
    final generation = service.generation;
    return _refreshAcademicSections(
      CertificateKind.values,
      isCurrent: () => service.ready && generation == service.generation,
      refresh: service.refresh,
    );
  }

  @override
  Widget build(BuildContext context) {
    final sp = ServiceProvider.of(context);
    final service = sp.certificates;
    final size = _CampusWidgetSize.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([sp.authService, sp.thirdPartyAuthService, service]),
      builder: (context, _) {
        final ready = service != null && service.ready;
        final items = <(CertificateKind, AcademicCertificate)>[
          if (ready)
            for (final kind in CertificateKind.values)
              for (final record in service.records[kind] ?? const []) (kind, record),
        ];
        final ordered = items.indexed.toList()
          ..sort((a, b) {
            final recency = _compareAcademicRecords(a.$2.$2.fields, b.$2.$2.fields);
            return recency == 0 ? a.$1.compareTo(b.$1) : recency;
          });
        final preview = ordered.take(_CampusWidgetSize.previewLimit(context, 3)).toList();

        return _CampusServiceCard(
          id: HomeWidgetId.campusCertificates,
          onRefresh: ready ? () => _refresh(service) : null,
          emptyLabel: '暂无证明申请',
          child: items.isEmpty
              ? _CompactPromptBody(
                  icon: TpIcons.document,
                  title: !ready
                      ? '连接教务账号'
                      : CertificateKind.values.every(service.records.containsKey)
                          ? '暂无证明申请'
                          : '证明申请待查询',
                  subtitle: !ready ? _compactNoticeText(sp) : null,
                )
              : Column(
                  children: [
                    for (final (index, (_, (kind, record))) in preview.indexed)
                      TpListRow(
                        title: kind.label,
                        subtitle: [
                          _applicationStatus(record.fields),
                          _applicationDate(record.fields),
                          if (size == HomeWidgetSize.large) _academicTerm(record.fields),
                        ].whereType<String>().toSet().join(' · '),
                        trailing: record.downloads.isEmpty
                            ? null
                            : const TpBadge(label: 'PDF 可用', tone: TpBadgeTone.success),
                        showDivider: index < preview.length - 1,
                        onTap: () => unawaited(pushAdaptivePage<void>(
                          context,
                          builder: (_) => AcademicCertificatesPage(initialKind: kind),
                        ),),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _PnpMinorHomeWidget extends StatelessWidget {
  const _PnpMinorHomeWidget();

  Future<void> _refresh(PnpMinorService service) {
    final generation = service.generation;
    return _refreshAcademicSections(
      AcademicApplicationTab.values,
      isCurrent: () => service.ready && generation == service.generation,
      refresh: service.refresh,
    );
  }

  @override
  Widget build(BuildContext context) {
    final sp = ServiceProvider.of(context);
    final service = sp.pnpMinor;
    final size = _CampusWidgetSize.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([sp.authService, sp.thirdPartyAuthService, service]),
      builder: (context, _) {
        final ready = service != null && service.ready;
        final pnp = ready ? service.windows[AcademicApplicationTab.pnp] : null;
        final minor = ready ? service.windows[AcademicApplicationTab.minor] : null;
        const sections = <String, AcademicApplicationTab>{
          '本学期申请': AcademicApplicationTab.pnp,
          'P/NP 历史申请': AcademicApplicationTab.pnp,
          '我的辅修申请': AcademicApplicationTab.minor,
          '已退选': AcademicApplicationTab.minor,
        };
        final records = [
          if (ready)
            for (final entry in sections.entries)
              for (final row in service.sections[entry.key] ?? const <AcademicApplicationRow>[])
                (section: entry.key, tab: entry.value, row: row),
        ];
        final ordered = records.indexed.toList()
          ..sort((a, b) {
            final recency = _compareAcademicRecords(a.$2.row.fields, b.$2.row.fields);
            return recency == 0 ? a.$1.compareTo(b.$1) : recency;
          });
        final preview = ordered.take(_CampusWidgetSize.previewLimit(context, 3)).toList();

        return _CampusServiceCard(
          id: HomeWidgetId.campusPnpMinor,
          onRefresh: ready ? () => _refresh(service) : null,
          emptyLabel: '暂无申请记录',
          errorText: ready && service.sectionErrors.isNotEmpty ? '部分申请记录更新失败' : null,
          child: !ready || (pnp == null && minor == null && preview.isEmpty)
              ? _CompactPromptBody(
                  icon: TpIcons.pnpMinor,
                  title: ready ? '申请状态待查询' : '连接教务账号',
                  subtitle: !ready ? _compactNoticeText(sp) : null,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: _academicOverviewPadding,
                      child: Wrap(
                        spacing: TpTokens.space2,
                        runSpacing: TpTokens.space1,
                        children: [
                          _windowBadge('P/NP', pnp),
                          _windowBadge('辅修', minor),
                        ],
                      ),
                    ),
                    for (final (index, (_, entry)) in preview.indexed)
                      TpListRow(
                        title: entry.row.title,
                        subtitle: [
                          entry.section == '已退选'
                              ? '辅修已退选'
                              : entry.tab == AcademicApplicationTab.pnp
                                  ? 'P/NP'
                                  : '辅修',
                          _applicationStatus(entry.row.fields),
                          _applicationDate(entry.row.fields),
                          if (size == HomeWidgetSize.large) _academicTerm(entry.row.fields),
                        ].whereType<String>().toSet().join(' · '),
                        showDivider: index < preview.length - 1,
                        onTap: () => unawaited(pushAdaptivePage<void>(
                          context,
                          builder: (_) => PnpMinorPage(initialTab: entry.tab),
                        ),),
                      ),
                  ],
                ),
        );
      },
    );
  }

  static Widget _windowBadge(String label, ApplicationWindow? window) => TpBadge(
        label: '$label ${window?.label ?? '待查询'}',
        tone: window == ApplicationWindow.open ? TpBadgeTone.success : TpBadgeTone.muted,
      );
}
