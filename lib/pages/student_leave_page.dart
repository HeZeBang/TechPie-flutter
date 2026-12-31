import 'package:flutter/material.dart';

import '../components/components.dart';
import '../models/feature.dart';
import '../models/student_leave.dart';
import '../services/campus/campus_errors.dart';
import '../services/service_provider.dart';
import '../services/student_leave_management.dart';
import '../services/student_leave_service.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_alert_dialog.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_page_navigation.dart';
import 'emap_history_page.dart';
import 'generic_webview_page.dart';
import 'student_leave_application.dart';

class StudentLeavePage extends StatelessWidget {
  const StudentLeavePage({super.key, this.service});
  final StudentLeaveService? service;

  @override
  Widget build(BuildContext context) {
    final data = service ?? ServiceProvider.of(context).studentLeaveService!;
    return EmapHistoryPage(
      title: '学生请假',
      service: data,
      refresh: data.refresh,
      webUrl: 'https://egate.shanghaitech.edu.cn/xsfw/sys/ydxsqjxs/index.html#/',
      primaryAction: (button) => StudentLeaveApplication(service: data, schoolFormButton: button),
      webLabel: '到学校网页提交材料或管理申请',
      loadingSkeleton: const _StudentLeaveListSkeleton(),
      content: (loaded) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SchoolApprovals(service: data),
          const SizedBox(height: TpTokens.space4),
          if (loaded && data.history.isEmpty) const Text('暂无请假记录'),
          for (final (i, record) in data.history.indexed)
            _LeaveCard(key: ValueKey((i, record.id, record.status)), record: record, service: data),
        ],
      ),
    );
  }
}

class _LeaveCard extends StatefulWidget {
  const _LeaveCard({super.key, required this.record, required this.service});
  final StudentLeave record;
  final StudentLeaveService service;
  @override
  State<_LeaveCard> createState() => _LeaveCardState();
}

class _LeaveCardState extends State<_LeaveCard> {
  Future<StudentLeave>? detail;
  Future<Set<LeaveRecordAction>>? actions;
  bool busy = false;

  void load(bool expanded) => setState(() {
        final service = widget.service;
        detail = expanded ? service.detail(widget.record, service.revision) : null;
        actions = expanded ? service.availableActions(widget.record, service.revision) : null;
      });

  Future<void> perform(LeaveRecordAction action) async {
    if (busy) return;
    final service = widget.service;
    final record = widget.record;
    final revision = service.revision;
    setState(() => busy = true);
    var acknowledged = false;
    try {
      switch (action) {
        case LeaveRecordAction.edit:
          final saved = await openStudentLeaveEditor(context, service, editing: record);
          if (mounted && saved == true) load(true);
          return;
        case LeaveRecordAction.print:
          final url = await service.officialPrintForm(record, revision);
          if (!mounted || revision != service.revision) return;
          await pushAdaptivePage<void>(
            context,
            builder: (_) => GenericWebViewPage(
              title: '官方请假单',
              url: url.toString(),
              cookieType: CookieType.egateApp,
            ),
          );
          return;
        case LeaveRecordAction.withdraw:
        case LeaveRecordAction.delete:
          final deleting = action == LeaveRecordAction.delete;
          final label = deleting ? '删除草稿' : '撤回申请';
          final period =
              [record['QJKSRQ'], record['QJJSRQ']].where((d) => d.isNotEmpty).toSet().join(' 至 ');
          final summary = [record.type, period].where((s) => s.isNotEmpty).join(' · ');
          final confirmed = await showAdaptiveAlertDialog<bool>(
            context: context,
            title: '$label？',
            message:
                '$summary\n${deleting ? '删除后无法恢复这条记录。' : '撤回后，申请会回到草稿，可编辑或删除。'}',
            actions: [
              const AdaptiveAlertAction<bool>(label: '取消', value: false),
              AdaptiveAlertAction<bool>(
                label: label,
                value: true,
                isDestructive: deleting,
                isDefault: !deleting,
              ),
            ],
          );
          if (confirmed != true || !mounted || revision != service.revision) return;
          await service.changeLeaveState(record, action, revision);
          acknowledged = true;
          await service.refresh();
          if (revision != service.revision || !mounted) return;
          showAdaptiveFeedback(
            context: context,
            message: deleting ? '草稿已删除' : '申请已撤回',
            style: AdaptiveFeedbackStyle.success,
          );
      }
    } catch (e) {
      if (!mounted || revision != service.revision) return;
      final message = acknowledged
          ? '学校已确认操作，历史记录刷新失败，请手动刷新'
          : e is CampusRequestException
              ? e.message
              : '操作结果待核对，请刷新历史记录';
      showAdaptiveFeedback(
        context: context,
        message: message,
        style: AdaptiveFeedbackStyle.error,
      );
      load(true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget management() => FutureBuilder<Set<LeaveRecordAction>>(
        future: actions,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Padding(
              padding: const EdgeInsets.all(TpTokens.space2),
              child: TpButton(
                variant: TpButtonVariant.text,
                size: TpButtonSize.small,
                onPressed: busy ? null : () => load(true),
                label: '重新读取可用操作',
              ),
            );
          }
          final allowed = snapshot.data ?? const <LeaveRecordAction>{};
          if (allowed.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.all(12),
            child: OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                if (allowed.contains(LeaveRecordAction.delete))
                  TpButton(
                    variant: TpButtonVariant.text,
                    size: TpButtonSize.small,
                    foregroundColor: context.tpColors.dangerRed,
                    onPressed: busy ? null : () => perform(LeaveRecordAction.delete),
                    label: '删除草稿',
                  ),
                if (allowed.contains(LeaveRecordAction.edit))
                  TpButton(
                    variant: TpButtonVariant.primary,
                    size: TpButtonSize.small,
                    onPressed: busy ? null : () => perform(LeaveRecordAction.edit),
                    label: '编辑申请',
                  ),
                if (allowed.contains(LeaveRecordAction.withdraw))
                  TpButton(
                    variant: TpButtonVariant.secondary,
                    size: TpButtonSize.small,
                    onPressed: busy ? null : () => perform(LeaveRecordAction.withdraw),
                    label: '撤回申请',
                  ),
                if (allowed.contains(LeaveRecordAction.print))
                  TpButton(
                    variant: TpButtonVariant.secondary,
                    size: TpButtonSize.small,
                    onPressed: busy ? null : () => perform(LeaveRecordAction.print),
                    icon: TpIcons.print,
                    label: '打印官方请假单',
                  ),
              ],
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final r = widget.record;
    final dates = [r['QJKSRQ'], r['QJJSRQ']].where((v) => v.isNotEmpty).join(' 至 ');
    final description = [
      if (dates.isNotEmpty) dates,
      if (r['QJTS'].isNotEmpty) '${r['QJTS']} 天',
      if (r.status.isNotEmpty) r.status,
      if (r['XJZT_DISPLAY'].isNotEmpty) r['XJZT_DISPLAY'],
    ].join(' · ');
    final titleText = r.type.isEmpty ? '请假申请' : r.type;
    return Padding(
      padding: const EdgeInsets.only(top: TpTokens.space2),
      child: TpCard(
        child: r.id.isEmpty
            ? TpCell(
                title: titleText,
                subtitle: description.isEmpty ? null : description,
                subtitleMaxLines: null,
              )
            : TpExpansionTile(
                title: titleText,
                subtitle: description.isEmpty ? null : description,
                onExpansionChanged: load,
                children: [
                  if (detail != null)
                    FutureBuilder<StudentLeave>(
                      future: detail,
                      builder: (_, snapshot) {
                        final loading = !snapshot.hasError && snapshot.data == null;
                        final Widget content;
                        if (loading) {
                          content = const SizedBox.shrink();
                        } else if (snapshot.hasError) {
                          final error = snapshot.error;
                          content = TpCell(
                            title: error is CampusRequestException ? error.message : '读取请假详情失败',
                            trailing: TpButton(
                              variant: TpButtonVariant.text,
                              size: TpButtonSize.small,
                              onPressed: () => setState(
                                () => detail = widget.service.detail(r, widget.service.revision),
                              ),
                              label: '重试',
                            ),
                          );
                        } else {
                          final d = snapshot.data!;
                          final rows = {
                            '申请编号': d.id,
                            '审批状态': d.status,
                            '申请日期': d['SQRQ'],
                            '请假性质': d['QJXZ_DISPLAY'],
                            '请假事由': d['QJSY'],
                            '申请说明': d['SQSM'],
                            '请假去向': d['DZ_QJQX'],
                            '详细地址': d['DZ_XXDZ'],
                            '涉及课程': d['DZ_KCMC'],
                          };
                          content = Column(
                            children: [
                              for (final e in rows.entries.where((e) => e.value.isNotEmpty))
                                TpCell(
                                  title: e.key,
                                  subtitle: e.value,
                                  subtitleMaxLines: null,
                                ),
                            ],
                          );
                        }
                        return TpSkeletonTransition(
                          loading: loading,
                          skeleton: const TpSkeletonScope(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TpCellSkeleton(
                                  hasSubtitle: true,
                                  titleWidthFactor: 0.24,
                                  subtitleWidthFactor: 0.56,
                                ),
                                TpCellSkeleton(
                                  hasSubtitle: true,
                                  titleWidthFactor: 0.24,
                                  subtitleWidthFactor: 0.38,
                                ),
                                TpCellSkeleton(
                                  hasSubtitle: true,
                                  titleWidthFactor: 0.24,
                                  subtitleWidthFactor: 0.68,
                                ),
                                TpCellSkeleton(
                                  hasSubtitle: true,
                                  titleWidthFactor: 0.24,
                                  subtitleWidthFactor: 0.48,
                                ),
                              ],
                            ),
                          ),
                          child: content,
                        );
                      },
                    ),
                  if (actions != null) management(),
                ],
              ),
      ),
    );
  }
}

class _SchoolApprovals extends StatefulWidget {
  const _SchoolApprovals({required this.service});
  final StudentLeaveService service;
  @override
  State<_SchoolApprovals> createState() => _SchoolApprovalsState();
}

class _SchoolApprovalsState extends State<_SchoolApprovals> {
  Future<List<LeaveApprovalRecord>>? history;
  LeaveApprovalRecord? selected;
  Future<LeaveApprovalDetail>? detail;
  late final revision = widget.service.revision;

  void reload() {
    setState(() {
      history = widget.service.approvalHistory(revision);
      selected = null;
      detail = null;
    });
  }

  void select(LeaveApprovalRecord record) {
    setState(() {
      selected = record;
      detail = widget.service.approvalDetail(record, revision);
    });
  }

  @override
  Widget build(BuildContext context) => TpCard(
        child: TpExpansionTile(
          title: '学校审批意见',
          onExpansionChanged: (open) {
            if (open) {
              reload();
            } else {
              setState(() {
                history = null;
                selected = null;
                detail = null;
              });
            }
          },
          children: [
            if (history != null)
              FutureBuilder<List<LeaveApprovalRecord>>(
                future: history,
                builder: (context, snapshot) {
                  final loading = snapshot.connectionState != ConnectionState.done;
                  final Widget content;
                  if (loading) {
                    content = const SizedBox.shrink();
                  } else if (snapshot.hasError) {
                    content = _readError(snapshot.error, reload);
                  } else if (snapshot.requireData.isEmpty) {
                    content = const TpCell(title: '暂无请假申请');
                  } else {
                    content = Column(
                      children: [
                        for (final record in snapshot.requireData) ...[
                          TpCell(
                            title: record.title,
                            subtitle: record.period.isEmpty ? null : record.period,
                            showChevron: true,
                            onTap: () => select(record),
                          ),
                          if (record == selected)
                            FutureBuilder<LeaveApprovalDetail>(
                              future: detail,
                              builder: (_, result) {
                                final detailLoading =
                                    result.connectionState != ConnectionState.done;
                                final Widget detailContent;
                                if (detailLoading) {
                                  detailContent = const SizedBox.shrink();
                                } else if (result.hasError) {
                                  detailContent =
                                      _readError(result.error, () => select(record));
                                } else {
                                  final item = result.requireData;
                                  detailContent = Column(
                                    children: [
                                      if (item.status.isNotEmpty)
                                        TpCell(
                                          title: '审批状态',
                                          subtitle: item.status,
                                          subtitleMaxLines: null,
                                        ),
                                      if (item.reason.isNotEmpty)
                                        TpCell(
                                          title: '请假事由',
                                          subtitle: item.reason,
                                          subtitleMaxLines: null,
                                        ),
                                      TpCell(
                                        title: '审批意见',
                                        subtitle: item.comment.isEmpty
                                            ? '暂无审批意见'
                                            : item.comment,
                                        subtitleMaxLines: null,
                                      ),
                                    ],
                                  );
                                }
                                return TpSkeletonTransition(
                                  loading: detailLoading,
                                  skeleton: const TpSkeletonScope(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        TpCellSkeleton(
                                          hasSubtitle: true,
                                          titleWidthFactor: 0.24,
                                          subtitleWidthFactor: 0.32,
                                        ),
                                        TpCellSkeleton(
                                          hasSubtitle: true,
                                          titleWidthFactor: 0.24,
                                          subtitleWidthFactor: 0.64,
                                        ),
                                        TpCellSkeleton(
                                          hasSubtitle: true,
                                          titleWidthFactor: 0.24,
                                          subtitleWidthFactor: 0.52,
                                        ),
                                      ],
                                    ),
                                  ),
                                  child: detailContent,
                                );
                              },
                            ),
                        ],
                      ],
                    );
                  }
                  return TpSkeletonTransition(
                    loading: loading,
                    skeleton: const TpSkeletonScope(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TpCellSkeleton(
                            hasSubtitle: true,
                            showChevron: true,
                            titleWidthFactor: 0.42,
                            subtitleWidthFactor: 0.62,
                          ),
                          TpCellSkeleton(
                            hasSubtitle: true,
                            showChevron: true,
                            titleWidthFactor: 0.36,
                            subtitleWidthFactor: 0.54,
                          ),
                        ],
                      ),
                    ),
                    child: content,
                  );
                },
              ),
          ],
        ),
      );

  Widget _readError(Object? error, VoidCallback retry) => TpCell(
        title: error is CampusRequestException ? error.message : '读取学校审批记录失败',
        trailing: TpButton(
          variant: TpButtonVariant.text,
          size: TpButtonSize.small,
          onPressed: retry,
          label: '重试',
        ),
      );
}

class _StudentLeaveListSkeleton extends StatelessWidget {
  const _StudentLeaveListSkeleton();

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    const cards = [
      (title: 0.26, meta: 0.74),
      (title: 0.32, meta: 0.66),
      (title: 0.24, meta: 0.70),
    ];

    return TpSkeletonScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpCard(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: TpTokens.space4,
                vertical: TpTokens.space3,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TpSkeletonText(
                      style: TpTypography.itemTitle(colors),
                      widthFactor: 0.34,
                    ),
                  ),
                  const SizedBox(width: TpTokens.space2),
                  const TpSkeleton(
                    width: TpTokens.iconM,
                    height: TpTokens.iconM,
                    borderRadius: TpTokens.radiusXs,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: TpTokens.space4),
          for (final card in cards)
            Padding(
              padding: const EdgeInsets.only(top: TpTokens.space2),
              child: TpCard(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: TpTokens.space4,
                    vertical: TpTokens.space3,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TpSkeletonText(
                              style: TpTypography.itemTitle(colors),
                              widthFactor: card.title,
                            ),
                            TpSkeletonText(
                              style: TpTypography.itemMeta(colors),
                              widthFactor: card.meta,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: TpTokens.space2),
                      const TpSkeleton(
                        width: TpTokens.iconM,
                        height: TpTokens.iconM,
                        borderRadius: TpTokens.radiusXs,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
