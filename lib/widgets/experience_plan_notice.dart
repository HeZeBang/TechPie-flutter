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
              Text('是否允许 TechPie 将使用统计发送到日本东京？拒绝后仍可正常使用全部功能。', style: theme.textTheme.titleSmall),
              const _Section(
                '收集哪些数据',
                '允许后，TechPie 会发送随机安装、事件和访问编号，应用版本、系统平台、事件时间及功能名称。记录的事件包括启动、首次登录、反馈提交结果及录播加载、报错、退出和耗时。不含姓名、学号、登录凭据、课表或反馈内容。',
              ),
              const _Section(
                '谁可以使用',
                'GeekPie Club 的 TechPie 开发团队通过 techpie.services.geekpie.club 加密接收数据，保存在团队管理的日本东京 Oracle Cloud 服务器，仅供团队内部统计使用情况、排查故障。团队绝不出售、公开或向第三方提供数据供其使用。受托服务商仅按委托提供网络和托管服务；依法必须披露时，仅提供法定范围内的数据。',
              ),
              const _Section(
                '保存与撤回',
                '数据仅在完成上述统计与故障分析所需的最短期间内保存，目的实现后删除或匿名化。你可在「我的 → 支持与关于 → 用户体验计划」撤回。撤回后停止采集和发送，并清除本机标识及待发记录；已发送的数据可联系团队申请处理。',
              ),
              const _Section(
                '泄露责任与联系',
                '本计划数据发生泄露，由 TechPie 开发团队承担全部责任。团队将立即采取补救措施，依法通知受影响用户和主管部门。你可通过官网申请查阅、更正、删除数据或投诉。',
              ),
              TextButton(
                onPressed: () => launchUrl(
                  Uri.parse('https://techpie.geekpie.club/privacy#support'),
                  mode: LaunchMode.externalApplication,
                ),
                child: const Text('联系开发团队'),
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
                child: OutlinedButton(onPressed: () => decision(false), child: const Text('拒绝')),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(onPressed: () => decision(true), child: const Text('允许')),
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
