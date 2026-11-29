import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/assignment.dart';
import '../services/service_provider.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_button.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/design_system/design_system.dart';
import 'custom_deadline_editor_page.dart';
import 'elearning_course_detail_page.dart';

Future<void> openDeadlineDetails(
  BuildContext context,
  Assignment assignment,
) async {
  if (assignment is CustomDeadline) {
    await CustomDeadlineEditorPage.open(context, deadline: assignment);
    return;
  }

  final services = ServiceProvider.of(context);
  final service = services.assignmentService;
  final blackboard = services.campusClients?.blackboard;
  final blackboardContent = blackboard?.assignmentContent(assignment);
  final epoch = service.identityEpoch;
  final uri = Uri.tryParse(assignment.url ?? '');
  final source =
      uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty
          ? uri
          : null;
  final timeFormat = DateFormat('yyyy年M月d日 HH:mm');
  String time(DateTime value) => timeFormat.format(value.toLocal());
  final fields = <(String, String)>[
    if (assignment.course.trim().isNotEmpty) ('课程', assignment.course),
    if (assignment case final ExamAssignment exam) ...[
      ('开始时间', time(exam.due)),
      if (exam.endTime.isAfter(exam.due)) ('结束时间', time(exam.endTime)),
      if (exam.location.trim().isNotEmpty) ('考试地点', exam.location),
      if (exam.batchName.trim().isNotEmpty) ('考试批次', exam.batchName),
    ] else ...[
      ('截止时间', time(assignment.due)),
      if (assignment.effectiveLateDue case final DateTime lateDue)
        if (lateDue.isAfter(assignment.due)) ('迟交截止时间', time(lateDue)),
    ],
  ];

  await AdaptiveNavigationScaffold.showSheet<void>(
    context: context,
    builder: (_, padding) => ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        if (service.identityEpoch != epoch) {
          return const Padding(
            padding: EdgeInsets.all(TpTokens.space5),
            child: Text('账号已切换，请重新打开详情'),
          );
        }
        return SingleChildScrollView(
          padding: padding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  assignment.title,
                  style: TpTypography.cardTitle(context.tpColors).copyWith(fontSize: 20),
                ),
              ),
              const SizedBox(height: TpTokens.space3),
              for (final (label, value) in fields) TpListRow(title: label, subtitle: value),
              if (assignment.kind == DeadlineKind.assignment)
                TpListRow(
                  title: '状态',
                  subtitle: service.isCompleted(assignment) ? '已完成' : '待完成',
                ),
              if (blackboardContent != null) ...[
                const SizedBox(height: TpTokens.space3),
                BlackboardAssignmentContent(
                  service: blackboard!,
                  reference: blackboardContent,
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
          ),
        );
      },
    ),
  );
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
