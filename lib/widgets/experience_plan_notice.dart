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
                '仅收集匿名基础统计',
                '加入后，仅上传本机随机生成的匿名标识、版本号、系统平台，以及功能打开次数、录播加载耗时与反馈送达状态，用于改进功能与排查异常。不含姓名、学号、密码、课表、成绩、账单或反馈正文等任何个人与校园隐私。',
              ),
              const _Section(
                '用途与服务说明',
                '匿名统计通过加密连接发往 GeekPie 维护的统计服务（techpie.services.geekpie.club），仅用于团队内部优化体验与定位问题，不用于商业用途或个人画像，也不会出售或提供给第三方。',
              ),
              const _Section(
                '随时自由退出',
                '可随时在「我的 → 支持与关于 → 用户体验计划」中一键关闭，立即停止记录并自动清除本机匿名标识与待发缓存。',
              ),
              const _Section(
                '开源公益与免责说明',
                'TechPie 由学生社团免费开源维护，按「现状」提供服务。本计划不采集可识别个人身份的信息，团队亦会采取合理措施保障安全；在法律允许范围内，开发团队不对因网络环境、第三方服务故障、不可抗力或非故意原因导致的风险承担额外担保或赔偿责任。',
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
