import 'package:flutter/material.dart';

import '../services/elrc_settings.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import 'design_system/design_system.dart';

Future<void> showElrcSettings(BuildContext context, ElrcSettings settings) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (context) => FractionallySizedBox(heightFactor: .87, child: _SettingsView(settings)),
    );

class _SettingsView extends StatelessWidget {
  const _SettingsView(this.s);
  final ElrcSettings s;
  Future<void> _action(BuildContext context, bool reset) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(reset ? '恢复默认设置？' : '清除学习资料缓存？'),
        content: Text(reset ? '将重置本机录播偏好，保留学习资料、书签和观看记录。' : '再次查看时会重新加载资料。观看历史和书签会保留。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(reset ? '恢复' : '清除'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    var message = reset ? '已恢复默认设置' : '已清除缓存';
    try {
      if (reset) {
        s.reset();
      } else {
        await s.clearCache?.call();
      }
    } catch (_) {
      message = '未能完成操作，请稍后重试';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    const inset = EdgeInsets.symmetric(horizontal: 16);
    const cameras = {'': '自动', '屏幕画面': '屏幕画面', '全景画面': '全景画面', '教师画面': '教师画面'};
    Widget group(String title, List<Widget> children) => Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: TpCard(
            title: title,
            headerPadding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(children: children),
          ),
        );
    Widget setting(String label, Widget Function(bool) buildControl, {String? help}) =>
        LayoutBuilder(
          builder: (context, bounds) {
            final stacked = bounds.maxWidth < 80 + MediaQuery.textScalerOf(context).scale(16) * 14;
            final control = buildControl(stacked);
            return ListTile(
              contentPadding: inset,
              title: Text(label),
              subtitle: stacked
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [if (help != null) Text(help), control],
                    )
                  : help == null
                      ? null
                      : Text(help),
              trailing: stacked ? null : control,
            );
          },
        );
    Widget option<T extends Object>(
      String label,
      T value,
      Map<T, String> choices,
      ValueChanged<T> changed,
    ) =>
        setting(
          label,
          (stacked) => DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              isExpanded: stacked,
              itemHeight: null,
              value: choices.containsKey(value) ? value : null,
              hint: Text(value.toString(), overflow: TextOverflow.ellipsis),
              items: [
                for (final e in choices.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) {
                if (v != null) changed(v);
              },
            ),
          ),
        );
    Widget toggle(String title, bool value, ValueChanged<bool> onChanged, {String? help}) =>
        SwitchListTile.adaptive(
          contentPadding: inset,
          title: Text(title),
          subtitle: help == null ? null : Text(help),
          value: value,
          onChanged: onChanged,
        );
    const rates = <double>[.5, .75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3];
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(child: Text('课程录播设置', style: Theme.of(context).textTheme.titleLarge)),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Expanded(
            child: ColoredBox(
              color: colors.canvas,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  group('播放', [
                    option(
                      '播放速度',
                      s.speed,
                      {for (final r in rates) r: '$r×'},
                      (v) => s.speed = v,
                    ),
                    option(
                      '长按临时速度',
                      s.holdSpeed,
                      {
                        for (final r in <double>[1.5, 2, 2.5, 3, 4, 5]) r: '$r×',
                      },
                      (v) => s.holdSpeed = v,
                    ),
                    option(
                      '快进和快退',
                      s.step,
                      {
                        for (final n in [5, 10, 15, 20, 30, 60]) n: '$n 秒',
                      },
                      (v) => s.step = v,
                    ),
                    option('默认主画面', s.camera, cameras, (v) => s.camera = v),
                    option(
                      '画面布局',
                      s.layout,
                      const {
                        'auto': '自动',
                        'single': '仅主画面',
                        'dual': '双画面',
                        'focus': '主画面与预览',
                        'grid': '同步平铺',
                      },
                      (v) => s.layout = v,
                    ),
                    option('音源', s.audio, cameras, (v) => s.audio = v),
                    toggle('铺满画面', s.fitCover, (v) => s.fitCover = v, help: '可能裁切课件边缘'),
                    if (!isDesktop()) ...[
                      option<bool>(
                        '竖屏点击全屏后',
                        s.fullscreenLandscape,
                        const {true: '自动横屏', false: '保持竖屏'},
                        (v) => s.fullscreenLandscape = v,
                      ),
                      toggle(
                        '退出横屏全屏后自动回归竖屏',
                        s.exitFullscreenPortrait,
                        (v) => s.exitFullscreenPortrait = v,
                      ),
                    ],
                    TextButton(
                      onPressed: () {
                        s.mainRatio = 2 / 3;
                        s.topRatio = .5;
                      },
                      child: const Text('重置画面比例'),
                    ),
                  ]),
                  group('字幕与资料', [
                    option(
                      '字幕',
                      s.captions,
                      const {'off': '关闭', 'source': '原文', 'en': '英文', 'both': '双语'},
                      (v) => s.captions = v,
                    ),
                    option(
                      '字幕字号',
                      s.subtitleSize,
                      {
                        for (final n in <double>[12, 14, 16, 18, 20, 24, 28, 32]) n: '${n.toInt()}',
                      },
                      (v) => s.subtitleSize = v,
                    ),
                    setting(
                      '字幕偏移',
                      (_) => Wrap(
                        children: [
                          IconButton(
                            tooltip: '提前 0.5 秒',
                            onPressed: () => s.subtitleOffset = s.subtitleOffset - .5,
                            icon: const Icon(Icons.remove),
                          ),
                          IconButton(
                            tooltip: '重置偏移',
                            onPressed: () => s.subtitleOffset = 0,
                            icon: const Icon(Icons.restart_alt),
                          ),
                          IconButton(
                            tooltip: '延后 0.5 秒',
                            onPressed: () => s.subtitleOffset = s.subtitleOffset + .5,
                            icon: const Icon(Icons.add),
                          ),
                        ],
                      ),
                      help: '${s.subtitleOffset.toStringAsFixed(1)} 秒，正值延后',
                    ),
                    option('资料来源', s.source, cameras, (v) => s.source = v),
                    toggle('跟随播放', s.follow, (v) => s.follow = v),
                    toggle('进度条知识点', s.showMarks, (v) => s.showMarks = v),
                  ]),
                  group('操作与提醒', [
                    toggle(
                      '首页续播提醒',
                      s.reminders,
                      (v) => s.reminders = v,
                      help: '仅在录播意外中断后提示',
                    ),
                    if (!isDesktop()) ...[
                      toggle('启用视频手势', s.gestures, (v) => s.gestures = v),
                      toggle(
                        '滑动分区提示',
                        s.scrubHints,
                        (v) => s.scrubHints = v,
                        help: '横滑时标出慢速、快速和取消区域',
                      ),
                      option(
                        '滑动灵敏度',
                        s.sensitivity,
                        <double, String>{.5: '低', 1: '标准', 1.5: '高'},
                        (v) => s.sensitivity = v,
                      ),
                    ],
                    ListTile(
                      contentPadding: inset,
                      title: Text(isDesktop() ? '快捷键说明' : '手势说明'),
                      trailing: const Icon(Icons.help_outline),
                      onTap: () => showElrcHelp(context, s, mobile: !isDesktop()),
                    ),
                  ]),
                  if (s.clearCache != null)
                    ListTile(
                      title: const Text('清除学习资料缓存'),
                      leading: const Icon(Icons.cleaning_services_outlined),
                      onTap: () => _action(context, false),
                    ),
                  ListTile(
                    title: const Text('恢复默认设置'),
                    leading: const Icon(Icons.restart_alt),
                    onTap: () => _action(context, true),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showElrcHelp(BuildContext context, ElrcSettings settings, {required bool mobile}) {
  final step = settings.step;
  final rate = settings.holdSpeed.toStringAsFixed(settings.holdSpeed % 1 == 0 ? 0 : 1);
  final items = mobile
      ? <(IconData, String, String)>[
          (Icons.replay_rounded, '左侧双击', '后退 $step 秒'),
          (Icons.play_arrow_rounded, '中间双击', '播放 / 暂停'),
          (Icons.forward_rounded, '右侧双击', '前进 $step 秒'),
          (Icons.brightness_6_outlined, '左侧上下滑', '调节亮度'),
          (Icons.swipe_rounded, '左右滑动', '上慢下快'),
          (Icons.volume_up_outlined, '右侧上下滑', '调节音量'),
        ]
      : <(IconData, String, String)>[
          (Icons.space_bar, '空格', '播放 / 暂停'),
          (Icons.swap_horiz, '← / →', '前后 $step 秒'),
          (Icons.volume_up_outlined, '↑ / ↓', '调节音量'),
          (Icons.fullscreen, 'F / Enter', '切换全屏'),
          (Icons.volume_off_outlined, 'M', '静音'),
          (Icons.closed_caption_outlined, 'S', '开关字幕'),
        ];
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      scrollable: true,
      title: Text(mobile ? '视频手势' : '快捷键说明'),
      content: SizedBox(
        width: 410,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final row in [0, 3])
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final item in items.skip(row).take(3))
                      Expanded(
                        child: Column(
                          children: [
                            Icon(item.$1, color: context.tpColors.brandInk),
                            const SizedBox(height: 6),
                            Text(
                              item.$2,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            Text(
                              item.$3,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            if (mobile) ...[
              const Text('横滑调整进度，滑到左右边缘松手取消，滑回画面可继续。用另一根手指点两次隐藏提示，可在录播设置中重新开启。'),
              const SizedBox(height: 12),
            ],
            Text('长按${mobile ? "画面" : " → "}临时 $rate×，松开恢复原速', textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text('可在录播设置中再次查看', style: TpTypography.itemMeta(context.tpColors)),
          ],
        ),
      ),
      actions: [
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('知道了')),
      ],
    ),
  );
}
