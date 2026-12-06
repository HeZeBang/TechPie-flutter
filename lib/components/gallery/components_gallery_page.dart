import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../theme/tp_colors.dart';
import '../../theme/tp_icons.dart';
import '../../theme/tp_tokens.dart';
import '../../theme/tp_typography.dart';
import '../components.dart';

/// Debug-only catalog for the components atoms.
///
/// Deliberately not registered in any router or navigation shell: it exists so
/// the atoms can be exercised by hand and by `flutter test` without changing
/// the shipped UI.
class ComponentsGalleryPage extends StatefulWidget {
  const ComponentsGalleryPage({super.key})
    : assert(kDebugMode, 'ComponentsGalleryPage is a debug-only surface');

  @override
  State<ComponentsGalleryPage> createState() => _ComponentsGalleryPageState();
}

class _ComponentsGalleryPageState extends State<ComponentsGalleryPage> {
  bool _switchValue = true;
  bool _checkboxValue = true;
  bool _radioValue = true;
  bool _online = true;
  int _segment = 0;
  int _tabIndex = 0;
  Set<int> _tabFilter = <int>{0};
  int _rippleTaps = 0;
  final TextEditingController _textController = TextEditingController(
    text: '张三',
  );

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: AppBar(
        backgroundColor: colors.canvas,
        surfaceTintColor: Colors.transparent,
        title: const Text('组件库'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(TpTokens.pageHorizontalPadding),
        children: [
          _block(
            context,
            '按钮 TpButton / TpIconButton',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: TpTokens.space2,
                  runSpacing: TpTokens.space2,
                  children: [
                    TpButton(label: '主要', onPressed: () {}),
                    TpButton(
                      label: '次要',
                      variant: TpButtonVariant.secondary,
                      onPressed: () {},
                    ),
                    TpButton(
                      label: '文字',
                      variant: TpButtonVariant.text,
                      onPressed: () {},
                    ),
                    TpButton(
                      label: '删除',
                      variant: TpButtonVariant.destructive,
                      onPressed: () {},
                    ),
                    const TpButton(label: '禁用'),
                  ],
                ),
                const SizedBox(height: TpTokens.space3),
                Row(
                  children: [
                    TpIconButton(
                      icon: TpIcons.settings,
                      tooltip: '设置',
                      onPressed: () {},
                    ),
                    const SizedBox(width: TpTokens.space2),
                    TpIconButton(
                      icon: TpIcons.star,
                      tooltip: '已选中',
                      selected: true,
                      onPressed: () {},
                    ),
                    const SizedBox(width: TpTokens.space2),
                    const TpIconButton(icon: TpIcons.share, tooltip: '禁用'),
                  ],
                ),
                const SizedBox(height: TpTokens.space3),
                TpButton(
                  label: '整行按钮',
                  expand: true,
                  icon: TpIcons.add,
                  onPressed: () {},
                ),
              ],
            ),
          ),
          _block(
            context,
            '列表单元 TpCell / 分组标题 TpSectionHeader',
            Column(
              children: [
                TpCell(
                  title: '账号与安全',
                  subtitle: '登录态、密码、二次验证',
                  icon: TpIcons.lock,
                  showChevron: true,
                  showDivider: true,
                  onTap: () {},
                ),
                const TpCell(
                  title: '通知',
                  value: '已开启',
                  icon: TpIcons.bell,
                  trailing: TpBadge(
                    label: '新',
                    tone: TpBadgeTone.brand,
                  ),
                  showDivider: true,
                ),
                TpSectionFooter(label: '全部', onTap: () {}),
              ],
            ),
            padded: false,
            subtitle: '这些设置影响账号安全与登录',
          ),
          _block(
            context,
            '开关 TpSwitch / 复选框 TpCheckbox / 单选 TpRadio',
            Row(
              children: [
                TpSwitch(
                  value: _switchValue,
                  onChanged: (bool value) =>
                      setState(() => _switchValue = value),
                ),
                const SizedBox(width: TpTokens.space5),
                TpCheckbox(
                  value: _checkboxValue,
                  onChanged: (bool value) =>
                      setState(() => _checkboxValue = value),
                ),
                const SizedBox(width: TpTokens.space5),
                TpRadio(
                  value: _radioValue,
                  onChanged: (bool value) =>
                      setState(() => _radioValue = value),
                ),
              ],
            ),
          ),
          _block(
            context,
            '输入 TpTextField',
            Column(
              children: [
                TpTextField(
                  controller: _textController,
                  label: '昵称',
                  hintText: '输入昵称',
                  prefixIcon: TpIcons.userCheck,
                ),
                const SizedBox(height: TpTokens.space3),
                const TpTextField(
                  hintText: '禁用状态',
                  enabled: false,
                ),
              ],
            ),
          ),
          _block(
            context,
            '头像 TpAvatar / 徽标 TpBadge / 计数 TpCountBadge',
            Wrap(
              spacing: TpTokens.space4,
              runSpacing: TpTokens.space3,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TpAvatar(
                  name: '张三',
                  online: _online,
                  onTap: () => setState(() => _online = !_online),
                ),
                const TpAvatar(name: 'Ada Lovelace', size: 48),
                const TpCountBadge(
                  count: 12,
                  semanticLabel: '12 条未读',
                  child: TpAvatar(name: '李四', size: 40),
                ),
                const TpCountBadge(
                  dot: true,
                  child: TpAvatar(name: '王五', size: 40),
                ),
                const TpBadge(label: '进行中', tone: TpBadgeTone.success),
              ],
            ),
          ),
          _block(
            context,
            '按压反馈 TpRipple',
            TpRipple(
              onTap: () => setState(() => _rippleTaps++),
              borderRadius: BorderRadius.circular(TpTokens.radiusS),
              pressedScale: 0.98,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(TpTokens.space4),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(TpTokens.radiusS),
                ),
                child: Text(
                  '点击计数：$_rippleTaps',
                  style: TpTypography.itemTitle(colors),
                ),
              ),
            ),
          ),
          _block(
            context,
            '弹层 TpPopupMenuButton / TpDialog',
            Row(
              children: [
                const TpPopupMenuButton(
                  icon: TpIcons.more,
                  tooltip: '更多',
                  items: <TpPopupMenuItem>[
                    TpPopupMenuItem.section(label: '操作'),
                    TpPopupMenuItem(label: '新建群组', icon: TpIcons.add),
                    TpPopupMenuItem(
                      label: '新建频道',
                      icon: TpIcons.messageCircle,
                    ),
                    TpPopupMenuItem.gap(),
                    TpPopupMenuItem(label: '通讯录', icon: TpIcons.userCheck),
                    TpPopupMenuItem.gap(),
                    TpPopupMenuItem(label: '设置', icon: TpIcons.settings),
                    TpPopupMenuItem(
                      label: '日间模式',
                      icon: TpIcons.sun,
                      selected: true,
                    ),
                  ],
                ),
                const SizedBox(width: TpTokens.space4),
                TpButton(
                  label: '打开对话框',
                  variant: TpButtonVariant.secondary,
                  onPressed: () => unawaited(
                    TpDialog.show<void>(
                      context: context,
                      title: '删除会话',
                      message: '删除后聊天记录将从本设备移除，且无法恢复。',
                      actions: <TpDialogAction>[
                        TpDialogAction(label: '取消', onPressed: () {}),
                        TpDialogAction(
                          label: '删除',
                          destructive: true,
                          onPressed: () {},
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          _block(
            context,
            '标签 TpTabStrip（单选 / 多选）',
            Column(
              children: [
                TpTabStrip(
                  tabs: const <TpTabItem>[
                    TpTabItem(label: '全部'),
                    TpTabItem(label: '未读', count: 3),
                    TpTabItem(label: '群组'),
                  ],
                  selected: <int>{_tabIndex},
                  onChanged: (Set<int> next) =>
                      setState(() => _tabIndex = next.first),
                ),
                const SizedBox(height: TpTokens.space4),
                TpTabStrip(
                  allowMultiple: true,
                  tabs: const <TpTabItem>[
                    TpTabItem(label: '全部'),
                    TpTabItem(label: '未读', count: 12),
                    TpTabItem(label: '群组'),
                    TpTabItem(label: '频道'),
                  ],
                  selected: _tabFilter,
                  onChanged: (Set<int> next) =>
                      setState(() => _tabFilter = next),
                ),
              ],
            ),
          ),
          _block(
            context,
            '分段 TpSegmentedControl',
            TpSegmentedControl(
              value: _segment,
              segments: const <String>['全部', '进行中', '已结束'],
              onChanged: (int index) => setState(() => _segment = index),
            ),
          ),
        ],
      ),
    );
  }

  Widget _block(
    BuildContext context,
    String title,
    Widget child, {
    bool padded = true,
    String? subtitle,
  }) {
    final colors = context.tpColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TpSectionHeader(title: title, subtitle: subtitle),
        Container(
          width: double.infinity,
          padding: padded
              ? const EdgeInsets.all(TpTokens.space4)
              : EdgeInsets.zero,
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(TpTokens.radiusM),
          ),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
        const SizedBox(height: TpTokens.space4),
      ],
    );
  }
}
