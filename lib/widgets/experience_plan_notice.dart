import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/usage_telemetry.dart';
import 'design_system/tp_brand_mark.dart';

Future<void> changeExperiencePlan(BuildContext context, UsageTelemetry metrics, bool allow) async {
  if (!allow) {
    await metrics.setEnabled(false);
    return;
  }
  final choice = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => ExperiencePlanNotice(
      onDecision: (value) => Navigator.pop(dialogContext, value),
    ),
  );
  if (choice != null) await metrics.setEnabled(choice);
}

class ExperiencePlanNotice extends StatelessWidget {
  const ExperiencePlanNotice({super.key, this.onDecision});

  final ValueChanged<bool>? onDecision;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final decision = onDecision;
    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 536),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      title: const Row(
        children: [
          ExcludeSemantics(child: TpBrandMark(size: 28)),
          SizedBox(width: 10),
          Expanded(child: Text('用户体验计划')),
        ],
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
      content: SizedBox(
        width: 488,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '欢迎参与 TechPie 用户体验计划，帮助我们持续改进校园功能与稳定性。本计划完全自愿，暂不参与也可正常使用全部功能。',
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
              ),
              const _Section(
                '记录哪些数据',
                '加入后，TechPie 会发送启动、首次登录、功能访问、反馈提交结果及部分功能的运行记录。'
                    '记录包括事件类型、时间、App 版本、平台和随机编号，部分记录包含功能名称或用时。'
                    '体验计划不记录键盘输入、表单内容或发送的正文。',
              ),
              const _Section(
                '用途与服务说明',
                '数据发送至 GeekPie 的统计服务，用于改进功能和排查问题。',
              ),
              const _Section(
                '随时自由退出',
                '可随时在「我的 → 支持与关于 → 用户体验计划」中关闭。关闭后停止记录与发送，并清除本机安装编号及待发记录。已发送的数据可联系团队咨询处理方式。',
              ),
              const _Section(
                '开源可查',
                'TechPie 源码开源。会上报哪些数据，都可以在源码里核对。',
              ),
              TextButton(
                onPressed: () => launchUrl(
                  Uri.parse(
                    'https://github.com/HeZeBang/TechPie-flutter/blob/master/lib/services/usage_telemetry.dart',
                  ),
                  mode: LaunchMode.externalApplication,
                ),
                child: const Text('查看遥测源码'),
              ),
              TextButton(
                onPressed: () => launchUrl(
                  Uri.parse('https://techpie.geekpie.club/privacy#support'),
                  mode: LaunchMode.externalApplication,
                ),
                child: const Text('查看隐私说明与联系方式'),
              ),
            ],
          ),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 12, 24, 18),
      actions: [
        if (decision == null)
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭'))
        else
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => decision(false),
                  child: const Text('暂不参与'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () => decision(true),
                  child: const Text('加入计划'),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.body);
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 3),
            Text(body, style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.45)),
          ],
        ),
      );
}
