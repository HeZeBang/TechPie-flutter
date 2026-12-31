import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../components/components.dart';
import '../services/usage_telemetry.dart';
import '../theme/theme.dart';
import '../utils/tg_springs.dart';

Future<void> changeExperiencePlan(BuildContext context, UsageTelemetry metrics, bool allow) async {
  if (!allow) {
    await metrics.setEnabled(false);
    return;
  }
  final choice = await showTgMorphDialog<bool>(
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
    final colors = context.tpColors;
    final decision = onDecision;
    final maxScrollHeight =
        (MediaQuery.sizeOf(context).height * 0.48).clamp(160.0, 440.0);
    return TpDialog(
      maxWidth: 536,
      semanticLabel: '用户体验计划',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const ExcludeSemantics(child: TpBrandMark(size: 28)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '用户体验计划',
                  style: TpTypography.cardTitle(colors).copyWith(fontSize: 19),
                ),
              ),
            ],
          ),
          const SizedBox(height: TpTokens.space3),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxScrollHeight),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '欢迎参与 TechPie 用户体验计划，帮助我们持续改进校园功能与稳定性。本计划完全自愿，暂不参与也可正常使用全部功能。',
                    style: TpTypography.itemTitle(colors).copyWith(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w400,
                      height: 1.45,
                      color: colors.textSecondary,
                    ),
                  ),
                  const _Section(
                    '记录哪些数据',
                    '加入后，TechPie 会逐条发送启动、首次登录、功能访问、反馈提交及结果、录播加载、报错与退出事件。'
                        '每条记录含事件类型、毫秒级时间、版本号、系统平台及随机事件编号。功能访问含功能名称，部分录播事件含耗时。'
                        '随机安装编号关联同一安装的事件，随机访问编号关联同一次反馈或录播访问的事件。'
                        '记录范围限于这些字段。',
                  ),
                  const _Section(
                    '用途与服务说明',
                    '数据通过加密连接发送至 GeekPie 维护的统计服务（techpie.services.geekpie.club），由团队管理的日本东京服务器保存，用于统计功能使用情况和排查故障。',
                  ),
                  const _Section(
                    '随时自由退出',
                    '可随时在「我的 → 支持与关于 → 用户体验计划」中关闭。关闭后停止记录和发送。'
                        'App 会在连网后自动申请删除已发送的记录。',
                  ),
                  const _Section(
                    '开源公益与免责说明',
                    'TechPie 由学生社团免费开源维护，按「现状」提供服务。团队会采取合理措施保护统计记录；在法律允许范围内，开发团队不对因网络环境、第三方服务故障、不可抗力或非故意原因导致的风险承担额外担保或赔偿责任。',
                  ),
                  const SizedBox(height: TpTokens.space2),
                  TpButton(
                    label: '查看隐私说明与联系方式',
                    variant: TpButtonVariant.text,
                    size: TpButtonSize.small,
                    onPressed: () => launchUrl(
                      Uri.parse('https://techpie.geekpie.club/privacy#support'),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: TpTokens.space4),
          if (decision == null)
            Align(
              alignment: Alignment.centerRight,
              child: TpButton(
                label: '关闭',
                variant: TpButtonVariant.text,
                size: TpButtonSize.small,
                onPressed: () => Navigator.pop(context),
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: TpButton(
                    label: '暂不参与',
                    variant: TpButtonVariant.secondary,
                    expand: true,
                    onPressed: () => decision(false),
                  ),
                ),
                const SizedBox(width: TpTokens.space3),
                Expanded(
                  child: TpButton(
                    label: '加入计划',
                    variant: TpButtonVariant.primary,
                    expand: true,
                    onPressed: () => decision(true),
                  ),
                ),
              ],
            ),
        ],
      ),
      actions: const <TpDialogAction>[],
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
