import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../components/components.dart';
import '../services/elrc_settings.dart';
import '../theme/theme.dart';
import '../utils/motion.dart';
import '../utils/platform.dart';
import 'adaptive_feedback.dart';
import 'adaptive_navigation_scaffold.dart';
import 'adaptive_select.dart';
import 'elrc_speed_sheet.dart';

Future<void> showElrcSettings(BuildContext context, ElrcSettings settings) {
  if (isDesktop()) {
    unawaited(probeDesktopTouchScreen());
    final colors = context.tpColors;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭录播设置',
      barrierColor: Colors.black.withValues(alpha: colors.isDark ? 0.28 : 0.16),
      transitionDuration: reduced ? Duration.zero : TgMotion.base,
      pageBuilder: (dialogContext, _, __) => _DesktopSettingsDrawer(settings),
      transitionBuilder: (_, animation, __, child) {
        if (reduced) return child;
        final slide = Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(
          CurvedAnimation(parent: animation, curve: TgMotion.easeOutQuint),
        );
        return SlideTransition(position: slide, child: child);
      },
    );
  }
  return AdaptiveNavigationScaffold.showSheet<void>(
    context: context,
    title: '课程录播设置',
    showCloseButton: true,
    scrollBuilder: (context, controller, padding) => _SettingsView(settings, controller, padding),
  );
}

class _DesktopSettingsDrawer extends StatefulWidget {
  const _DesktopSettingsDrawer(this.settings);
  final ElrcSettings settings;

  @override
  State<_DesktopSettingsDrawer> createState() => _DesktopSettingsDrawerState();
}

class _DesktopSettingsDrawerState extends State<_DesktopSettingsDrawer> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final drawerWidth = (screenWidth * 0.34).clamp(360.0, 440.0).clamp(0.0, screenWidth);
    void close() => Navigator.of(context).pop();
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): close,
      },
      child: Focus(
        autofocus: true,
        child: Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            key: const ValueKey('elrc-settings-drawer'),
            width: drawerWidth,
            height: double.infinity,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.canvas,
                border: Border(left: BorderSide(color: colors.divider, width: 0.75)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: colors.isDark ? 0.42 : 0.14),
                    blurRadius: 28,
                    offset: const Offset(-6, 0),
                  ),
                ],
              ),
              child: Material(
                color: colors.canvas,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '课程录播设置',
                              style: TpTypography.cardTitle(colors),
                            ),
                          ),
                          TpIconButton(
                            tooltip: '关闭',
                            onPressed: close,
                            icon: TpIcons.close,
                          ),
                        ],
                      ),
                    ),
                    const TpDivider(height: 1),
                    Expanded(
                      child: _SettingsView(
                        widget.settings,
                        _scrollController,
                        const EdgeInsets.fromLTRB(16, 12, 16, 24),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsView extends StatelessWidget {
  const _SettingsView(this.s, this.controller, this.padding);
  final ElrcSettings s;
  final ScrollController controller;
  final EdgeInsets padding;

  Future<void> _action(BuildContext context, bool reset) async {
    final ok = await TpDialog.show<bool>(
      context: context,
      title: reset ? '恢复默认设置？' : '清除学习资料缓存？',
      message: reset ? '将重置本机录播偏好，保留学习资料、书签和观看记录。' : '再次查看时会重新加载资料。观看历史和书签会保留。',
      scrollable: true,
      actions: [
        const TpDialogAction(label: '取消'),
        TpDialogAction(label: reset ? '恢复' : '清除', destructive: true, result: true),
      ],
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
      showAdaptiveFeedback(context: context, message: message);
    }
  }

  @override
  Widget build(BuildContext context) {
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
    Widget setting(
      String label,
      Widget Function(bool) buildControl, {
      String? help,
      bool enabled = true,
    }) =>
        LayoutBuilder(
          builder: (context, bounds) {
            final stacked = bounds.maxWidth < 80 + MediaQuery.textScalerOf(context).scale(16) * 14;
            final control = buildControl(stacked);
            final cell = TpCell(
              enabled: enabled,
              title: label,
              subtitle: help,
              titleMaxLines: null,
              subtitleMaxLines: null,
              trailing: stacked ? null : control,
            );
            if (!stacked) return cell;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [cell, Padding(padding: inset, child: control)],
            );
          },
        );
    Widget option<T extends Object>(
      String label,
      T value,
      Map<T, String> choices,
      ValueChanged<T> changed, {
      String? help,
      bool enabled = true,
    }) =>
        setting(
          label,
          help: help,
          enabled: enabled,
          (stacked) => AdaptiveSelect(
            enabled: enabled,
            accessibilityLabel: label,
            width: stacked ? double.infinity : 144,
            value: value.toString(),
            placeholder: value.toString(),
            options: [
              for (final entry in choices.entries)
                AdaptiveSelectOption(value: entry.key.toString(), label: entry.value),
            ],
            onChanged: (key) {
              if (enabled) changed(choices.keys.firstWhere((v) => v.toString() == key));
            },
          ),
        );
    Widget toggle(
      String title,
      bool value,
      ValueChanged<bool> onChanged, {
      String? help,
      bool enabled = true,
    }) =>
        TpCell.toggle(
          title: title,
          subtitle: help,
          titleMaxLines: null,
          subtitleMaxLines: null,
          value: value,
          enabled: enabled,
          onChanged: onChanged,
        );
    Widget sensitivity(bool enabled) => option(
          '滑动灵敏度',
          s.sensitivity,
          <double, String>{.5: '低', 1: '标准', 1.5: '高'},
          (v) => s.sensitivity = v,
          help: '仅调整画面上半区横滑的跳转距离，标准档滑动四分之一屏约跳转 20 秒。',
          enabled: enabled,
        );
    Widget step() => option(
          isDesktop() ? '快进和快退' : '双击快进 / 后退步长',
          s.step,
          {
            for (final n in [5, 10, 15, 20, 30, 60]) n: '$n 秒',
          },
          (v) => s.step = v,
          enabled: isDesktop() || s.gestures,
        );
    Widget hold() => option(
          '长按临时速度',
          s.holdSpeed,
          {
            for (final r in <double>[1.5, 2, 2.5, 3, 4, 5]) r: '$r×',
          },
          (v) => s.holdSpeed = v,
          enabled: isDesktop() || s.gestures,
        );
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => Column(
        children: [
          if (isIos())
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: Text('课程录播设置', style: TpTypography.pageTitle(context.tpColors)),
                  ),
                  TpIconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(context),
                    icon: TpIcons.close,
                  ),
                ],
              ),
            ),
          Expanded(
            child: TpPageBody(
              maxWidth: 560,
              child: ListView(
                controller: controller,
                padding: padding,
                children: [
                  group('播放', [
                    setting(
                      '播放速度',
                      (_) => TpButton(
                        variant: TpButtonVariant.text,
                        onPressed: () => showElrcSpeed(context, s),
                        label: '${s.speed.toStringAsFixed(2)}×',
                      ),
                    ),
                    if (isDesktop()) ...[hold(), step()],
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
                      toggle(
                        '手动全屏后仍响应旋转',
                        s.followRotation,
                        (v) => s.followRotation = v,
                        help: '转动手机可自然切换横竖屏',
                      ),
                    ],
                    TpCell(
                      title: '重置画面比例',
                      leading: const Icon(TpIcons.reset),
                      onTap: () {
                        s.mainRatio = 2 / 3;
                        s.topRatio = .5;
                        s.playerHeightRatio = null;
                      },
                    ),
                  ]),
                  if (!isDesktop())
                    group('手势与触感', [
                      toggle('启用视频手势', s.gestures, (v) => s.gestures = v),
                      toggle(
                        '横滑分区虚线',
                        s.scrubHints,
                        (v) => s.scrubHints = v,
                        help: '横滑时用虚线分隔慢速和快速区域',
                        enabled: s.gestures,
                      ),
                      toggle(
                        '播放器触觉反馈',
                        s.haptics,
                        (v) => s.haptics = v,
                        help: '划过子要点时轻震，跨章节时稍强，连续点按、长按倍速和调整倍速时也有触感。',
                        enabled: s.gestures,
                      ),
                      step(),
                      hold(),
                      sensitivity(s.gestures),
                    ])
                  else
                    ValueListenableBuilder<bool>(
                      valueListenable: desktopTouchAvailable,
                      builder: (context, hasTouch, _) {
                        final active = s.forceTouchGestures || (hasTouch && s.gestures);
                        return group('手势与滚轮', [
                          if (hasTouch)
                            toggle(
                              '启用触屏手势',
                              s.forceTouchGestures || s.gestures,
                              (v) => s.gestures = v,
                              help: '已检测到触屏并默认开启：左右滑调进度，左侧上下滑调亮度，右侧上下滑调音量',
                              enabled: !s.forceTouchGestures,
                            ),
                          toggle(
                            '强制启用触屏手势',
                            s.forceTouchGestures,
                            (v) => s.forceTouchGestures = v,
                            help: '开启后鼠标按住画面拖动也能调进度、亮度和音量（触屏设备默认已自动启用手势）',
                          ),
                          toggle(
                            '横滑分区虚线',
                            s.scrubHints,
                            (v) => s.scrubHints = v,
                            help: '横滑时用虚线分隔慢速和快速区域',
                            enabled: active,
                          ),
                          sensitivity(active),
                        ]);
                      },
                    ),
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
                        spacing: TpTokens.space1,
                        runSpacing: TpTokens.space1,
                        children: [
                          TpIconButton(
                            tooltip: '提前 0.5 秒',
                            onPressed: () => s.subtitleOffset = s.subtitleOffset - .5,
                            icon: TpIcons.minus,
                          ),
                          TpIconButton(
                            tooltip: '重置偏移',
                            onPressed: () => s.subtitleOffset = 0,
                            icon: TpIcons.reset,
                          ),
                          TpIconButton(
                            tooltip: '延后 0.5 秒',
                            onPressed: () => s.subtitleOffset = s.subtitleOffset + .5,
                            icon: TpIcons.add,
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
                    TpCell(
                      titleMaxLines: null,
                      title: isDesktop() ? '快捷键说明' : '重新查看手势教学',
                      trailing: const Icon(TpIcons.help),
                      onTap: () => showElrcHelp(context, s, mobile: !isDesktop()),
                    ),
                  ]),
                  TpCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        if (s.clearCache != null) ...[
                          TpCell(
                            titleMaxLines: null,
                            title: '清除学习资料缓存',
                            leading: const Icon(TpIcons.delete),
                            onTap: () => _action(context, false),
                          ),
                          const TpDivider(height: 1),
                        ],
                        TpCell(
                          titleMaxLines: null,
                          title: '恢复默认设置',
                          leading: const Icon(TpIcons.reset),
                          onTap: () => _action(context, true),
                        ),
                      ],
                    ),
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
  final reduced = MediaQuery.disableAnimationsOf(context);
  if (!mobile) {
    return TpDialog.show<void>(
      context: context,
      scrollable: true,
      title: '快捷键说明',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in [
            ('空格', '播放 / 暂停'),
            ('← / →', '前后 $step 秒'),
            ('↑ / ↓', '调节音量'),
            ('全屏滚轮', '上下滚动调节音量'),
            ('F / Enter', '切换全屏'),
            ('M', '静音'),
            ('S', '开关字幕'),
            ('长按 →', '临时 $rate×，松开恢复原速'),
            if (desktopHasTouchScreen() || settings.forceTouchGestures)
              ('画面滑动', '左右滑调进度，左竖滑调亮度，右竖滑调音量'),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(item.$1, style: TextStyle(color: context.tpColors.brandInk)),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      item.$2,
                      style: const TextStyle(fontFeatures: TpTypography.tabularFigures),
                    ),
                  ),
                ],
              ),
            ),
          Text('可在录播设置中再次查看', style: TpTypography.itemMeta(context.tpColors)),
        ],
      ),
      actions: const [TpDialogAction(label: '知道了', isDefault: true)],
    );
  }

  final dark = TpColors.dark();
  return showGeneralDialog<void>(
    context: context,
    barrierColor: Colors.transparent,
    transitionDuration: reduced ? Duration.zero : TgMotion.short,
    pageBuilder: (context, _, __) => BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
      child: Material(
        color: dark.canvas.withValues(alpha: .9),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        '快捷播放手势',
                        style: TpTypography.pageTitle(dark),
                      ),
                    ),
                    const SizedBox(height: 16),
                    for (final item in [
                      (TpIcons.swapColumns, '上慢下快', '横滑调进度。上半区慢速微调，下半区快速跳转，滑到左右边缘松手取消。'),
                      (TpIcons.reset, '双击连点', '左侧双击后退 $step 秒，右侧双击前进 $step 秒，连续点按可累加。中间双击播放或暂停。'),
                      (TpIcons.sortAsc, '左右上下滑', '左侧上下滑调亮度，右侧上下滑调系统音量。'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TpCard(
                          color: dark.surface,
                          borderColor: Colors.white24,
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Icon(item.$1, color: dark.textPrimary, size: 20),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      item.$2,
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: dark.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                item.$3,
                                style: TextStyle(
                                  color: dark.textSecondary,
                                  fontFeatures: TpTypography.tabularFigures,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    Text(
                      '长按画面临时 $rate×，松开恢复原速。可在录播设置中再次查看。',
                      style: TextStyle(
                        color: dark.textSecondary,
                        fontFeatures: TpTypography.tabularFigures,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TpButton(
                      label: '知道了',
                      onPressed: () {
                        settings.phoneHelpSeen = true;
                        Navigator.pop(context);
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
