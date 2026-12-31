import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../components/components.dart';
import '../models/assignment.dart';
import '../services/service_provider.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_button.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import 'deadline_editor_page.dart';
import 'elearning_course_detail_page.dart';

Future<void> openDeadlineDetails(
  BuildContext context,
  Assignment assignment,
) async {
  final epoch = ServiceProvider.of(context).assignmentService.identityEpoch;
  await AdaptiveNavigationScaffold.showSheet<void>(
    context: context,
    expandable: true,
    scrollBuilder: (_, scrollController, padding) => DeadlineDetailsContent(
      assignment: assignment,
      identityEpoch: epoch,
      padding: padding,
      scrollController: scrollController,
    ),
  );
}

/// Shared content for the modal sheet and the desktop detail pane.
class DeadlineDetailsContent extends StatelessWidget {
  const DeadlineDetailsContent({
    super.key,
    required this.assignment,
    required this.identityEpoch,
    required this.padding,
    this.stackActions = false,
    this.scrollController,
  });

  final Assignment assignment;
  final int identityEpoch;
  final EdgeInsets padding;
  final bool stackActions;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    final services = ServiceProvider.of(context);
    final service = services.assignmentService;
    final blackboard = services.campusClients?.blackboard;
    final epoch = identityEpoch;
    final timeFormat = DateFormat('yyyy年M月d日 HH:mm');
    String time(DateTime value) => timeFormat.format(value.toLocal());

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        if (service.identityEpoch != epoch) {
          return const Padding(
            padding: EdgeInsets.all(TpTokens.space5),
            child: Text('账号已切换，请重新打开详情'),
          );
        }
        final current = switch (assignment) {
          CustomDeadline(:final id) => service.findCustomDeadline(id),
          Assignment(kind: DeadlineKind.assignment) =>
            service.findImportedDeadline(assignment) ?? assignment,
          _ => assignment,
        };
        if (current == null) {
          return const Padding(
            padding: EdgeInsets.all(TpTokens.space5),
            child: Text('此 Deadline 已不存在'),
          );
        }
        final blackboardContent = blackboard?.assignmentContent(current);
        final uri = Uri.tryParse(current.url ?? '');
        final source =
            uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty
                ? uri
                : null;
        final canEdit = current.kind != DeadlineKind.exam;
        final fields = <(String, String)>[
          if (current.course.trim().isNotEmpty) ('课程', current.course),
          if (current case CustomDeadline(:final location) when location.trim().isNotEmpty)
            ('地点', location.trim()),
          if (current case final ExamAssignment exam) ...[
            ('开始时间', time(exam.due)),
            if (exam.endTime.isAfter(exam.due)) ('结束时间', time(exam.endTime)),
            if (exam.location.trim().isNotEmpty) ('考试地点', exam.location),
            if (exam.batchName.trim().isNotEmpty) ('考试批次', exam.batchName),
          ] else ...[
            ('截止时间', time(current.due)),
            if (current.effectiveLateDue case final DateTime lateDue)
              if (lateDue.isAfter(current.due)) ('迟交截止时间', time(lateDue)),
          ],
          if (current.notes.trim().isNotEmpty) ('备注', current.notes.trim()),
        ];
        return SingleChildScrollView(
          controller: scrollController,
          physics: scrollController != null
              ? const AlwaysScrollableScrollPhysics()
              : null,
          padding: padding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  current.title,
                  style: TpTypography.cardTitle(context.tpColors).copyWith(fontSize: 20),
                ),
              ),
              const SizedBox(height: TpTokens.space3),
              for (final (label, value) in fields) TpCell(title: label, subtitle: value),
              if (canEdit)
                TpCell(
                  title: '状态',
                  subtitle: service.isCompleted(current) ? '已完成' : '待完成',
                ),
              if (current.graded && current.score != null)
                TpCell(title: '成绩', subtitle: current.score, subtitleMaxLines: null),
              if (blackboardContent != null) ...[
                const SizedBox(height: TpTokens.space3),
                BlackboardAssignmentContent(
                  service: blackboard!,
                  reference: blackboardContent,
                ),
              ],
              if (canEdit && source != null && !stackActions) ...[
                const SizedBox(height: TpTokens.space3),
                Row(
                  children: [
                    Expanded(
                      child: AdaptiveButton(
                        icon: TpIcons.edit,
                        sfSymbol: 'pencil',
                        label: '编辑 Deadline',
                        height: 48,
                        onPressed: () {
                          if (service.identityEpoch == epoch) {
                            unawaited(DeadlineEditorPage.open(context, deadline: current));
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: TpTokens.space3),
                    Expanded(
                      child: AdaptiveButton(
                        icon: TpIcons.externalLink,
                        sfSymbol: 'arrow.up.right.square',
                        label: '打开原网页',
                        height: 48,
                        onPressed: () {
                          if (service.identityEpoch == epoch) {
                            unawaited(_openSource(context, source));
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ] else ...[
                if (canEdit) ...[
                  const SizedBox(height: TpTokens.space3),
                  AdaptiveButton(
                    icon: TpIcons.edit,
                    sfSymbol: 'pencil',
                    label: '编辑 Deadline',
                    height: 48,
                    onPressed: () {
                      if (service.identityEpoch == epoch) {
                        unawaited(DeadlineEditorPage.open(context, deadline: current));
                      }
                    },
                  ),
                ],
                if (source != null) ...[
                  const SizedBox(height: TpTokens.space3),
                  AdaptiveButton(
                    icon: TpIcons.externalLink,
                    sfSymbol: 'arrow.up.right.square',
                    label: '打开原网页',
                    height: 48,
                    onPressed: () {
                      if (service.identityEpoch == epoch) {
                        unawaited(_openSource(context, source));
                      }
                    },
                  ),
                ],
              ],
            ],
          ),
        );
      },
    );
  }
}

Future<void> _openSource(BuildContext context, Uri uri) async {
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
  } on PlatformException {
    // The details remain available when the system cannot open the source.
  }
  if (!context.mounted) return;
  showAdaptiveFeedback(
    context: context,
    message: '无法打开原网页，请重试',
    style: AdaptiveFeedbackStyle.error,
  );
}
