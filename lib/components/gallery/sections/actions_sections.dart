import 'package:flutter/material.dart';

import '../../../theme/tp_icons.dart';
import '../../../theme/tp_tokens.dart';
import '../../components.dart';
import '../gallery_models.dart';

List<GallerySection> actionSections(BuildContext context) => <GallerySection>[
  GallerySection(
    title: '按钮 TpButton',
    description: 'Telegram 12.4+ 动作按钮：五种变体（含 Liquid Glass）、三档尺寸、胶囊形、图标与加载态。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '变体',
        note: 'primary / secondary / text / destructive / glass',
        child: Wrap(
          spacing: TpTokens.space2,
          runSpacing: TpTokens.space2,
          alignment: WrapAlignment.center,
          children: <Widget>[
            TpButton(label: '保存', onPressed: () {}),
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
            TpButton(
              label: '玻璃',
              variant: TpButtonVariant.glass,
              pill: true,
              icon: TpIcons.sparkles,
              onPressed: () {},
            ),
          ],
        ),
      ),
      GalleryExample(
        title: '尺寸',
        child: Wrap(
          spacing: TpTokens.space2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            TpButton(
              label: '小',
              size: TpButtonSize.small,
              onPressed: () {},
            ),
            TpButton(label: '中', onPressed: () {}),
            TpButton(
              label: '大',
              size: TpButtonSize.large,
              onPressed: () {},
            ),
          ],
        ),
      ),
      GalleryExample(
        title: '图标 / 加载 / 二次确认',
        child: Wrap(
          spacing: TpTokens.space2,
          runSpacing: TpTokens.space2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            TpButton(label: '添加', icon: TpIcons.add, onPressed: () {}),
            const TpButton(label: '提交中', loading: true, onPressed: null),
            TpButton.confirm(
              label: '解绑账号',
              icon: TpIcons.delete,
              confirmTitle: '确认解绑统一身份认证？',
              confirmMessage: '解绑后本地课表和校园卡缓存将被清除。',
              confirmLabel: '确认解绑',
              onConfirmed: () => TpToast.show(
                context,
                '已确认解绑',
                tone: TpToastTone.danger,
              ),
            ),
          ],
        ),
      ),
      GalleryExample(
        title: '整行 / 禁用',
        child: Wrapper(
          child: Column(
            children: <Widget>[
              TpButton(
                label: '整行按钮',
                expand: true,
                icon: TpIcons.send,
                onPressed: () {},
              ),
              const SizedBox(height: TpTokens.space2),
              const TpButton(label: '禁用'),
            ],
          ),
        ),
      ),
    ],
  ),
  GallerySection(
    title: '图标按钮与悬浮按钮 TpIconButton / TpFab',
    examples: <GalleryExample>[
      GalleryExample(
        title: '图标按钮变体',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TpIconButton(
              icon: TpIcons.bell,
              tooltip: '通知',
              onPressed: () {},
            ),
            const SizedBox(width: TpTokens.space2),
            TpIconButton(
              icon: TpIcons.star,
              tooltip: '已收藏',
              selected: true,
              onPressed: () {},
            ),
            const SizedBox(width: TpTokens.space2),
            TpIconButton(
              icon: TpIcons.sparkles,
              variant: TpIconButtonVariant.glass,
              tooltip: 'Liquid Glass',
              onPressed: () {},
            ),
            const SizedBox(width: TpTokens.space2),
            const TpIconButton(icon: TpIcons.share, tooltip: '禁用'),
          ],
        ),
      ),
      GalleryExample(
        title: '悬浮按钮 TpFab',
        child: Wrap(
          spacing: TpTokens.space3,
          runSpacing: TpTokens.space2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            TpFab(icon: TpIcons.add, tooltip: '添加 Deadline', onPressed: () {}),
            TpFab(
              icon: TpIcons.add,
              label: '添加 Deadline',
              onPressed: () {},
            ),
            TpFab(
              icon: TpIcons.sparkles,
              label: '玻璃胶囊',
              variant: TpFabVariant.glass,
              onPressed: () {},
            ),
          ],
        ),
      ),
    ],
  ),
  GallerySection(
    title: '列表单元 TpCell',
    description: '统一列表行：普通行、TpCell.toggle 开关行、TpCell.checkbox 勾选行与危险操作。',
    examples: <GalleryExample>[
      const GalleryExample(
        title: '基础 / 副标题 / 危险',
        child: Wrapper(
          child: Column(
            children: <Widget>[
              TpCell(
                title: '账号与安全',
                subtitle: '登录态、密码、二次验证',
                icon: TpIcons.lock,
                showChevron: true,
                showDivider: true,
              ),
              TpCell(
                title: '通知',
                value: '已开启',
                icon: TpIcons.bell,
                showDivider: true,
              ),
              TpCell(
                title: '删除账号',
                icon: TpIcons.delete,
                destructive: true,
              ),
            ],
          ),
        ),
      ),
      GalleryExample(
        title: '行内开关与勾选（TpCell.toggle / TpCell.checkbox）',
        child: GalleryValue<bool>(
          initial: true,
          builder: (
            BuildContext context,
            bool darkOn,
            ValueChanged<bool> setDarkOn,
          ) {
            return GalleryValue<bool>(
              initial: false,
              builder: (
                BuildContext context,
                bool checked,
                ValueChanged<bool> setChecked,
              ) {
                return Wrapper(
                  child: Column(
                    children: <Widget>[
                      TpCell.toggle(
                        title: '夜间模式',
                        subtitle: '跟随系统时可关闭',
                        icon: TpIcons.moon,
                        value: darkOn,
                        onChanged: setDarkOn,
                        showDivider: true,
                      ),
                      TpCell.checkbox(
                        title: '同步 Deadline 提醒',
                        subtitle: '开启后自动写入本地日历',
                        icon: TpIcons.bell,
                        value: checked,
                        onChanged: setChecked,
                        showDivider: true,
                      ),
                      const TpCell.copyable(
                        title: '学号',
                        value: '2026533001',
                        icon: TpIcons.profile,
                        showDivider: true,
                      ),
                      TpCell.toggle(
                        title: '禁用开关行',
                        value: false,
                        enabled: false,
                        onChanged: (_) {},
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    ],
  ),
  GallerySection(
    title: '分组标题 TpSectionHeader / TpSectionFooter',
    examples: <GalleryExample>[
      GalleryExample(
        title: '标题 + 说明 + 底部动作',
        child: Wrapper(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const TpSectionHeader(
                title: '更多操作',
                subtitle: '这些设置影响账号安全与登录',
              ),
              const TpCell(
                title: '登录设备',
                icon: TpIcons.smartphone,
                value: '3 台',
                showDivider: true,
              ),
              TpSectionFooter(label: '全部', onTap: () {}),
            ],
          ),
        ),
      ),
    ],
  ),
  const GallerySection(
    title: '可展开组 TpExpansionTile',
    examples: <GalleryExample>[
      GalleryExample(
        title: '折叠与展开',
        child: Wrapper(
          child: Column(
            children: <Widget>[
              TpExpansionTile(
                title: '高级设置',
                subtitle: '默认折叠',
                children: <Widget>[
                  TpCell(title: '缓存', value: '12 MB'),
                  TpCell(title: '日志', value: '关闭'),
                ],
              ),
              TpExpansionTile(
                title: '更多信息',
                initiallyExpanded: true,
                children: <Widget>[
                  TpCell(title: '版本', value: '1.1.1+35'),
                ],
              ),
            ],
          ),
        ),
      ),
    ],
  ),
  GallerySection(
    title: '滑动操作 TpDismissible',
    description: 'Telegram 橡皮筋阻尼 + 阈值触觉回弹 + 左滑折叠删除 / 右滑快捷标记。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '右滑标记 / 左滑删除（两段变色 + 不透底）',
        note: '前段浅色提示，滑过阈值变深色并伴随触觉提示',
        child: GalleryValue<bool>(
          initial: true,
          builder: (
            BuildContext context,
            bool visible,
            ValueChanged<bool> update,
          ) {
            return Wrapper(
              child: visible
                  ? TpDismissible(
                      itemKey: 'demo',
                      startAction: const TpSwipeAction(
                        icon: TpIcons.check,
                        label: '完成',
                        foreground: Color(0xFF15803D),
                        activeBackground: Color(0xFF15803D),
                      ),
                      onStartSwipe: () => TpToast.show(
                        context,
                        '已标记完成',
                        tone: TpToastTone.success,
                      ),
                      onDismissed: () => update(false),
                      child: const TpCell(
                        title: '滑动操作我',
                        subtitle: '右滑标记完成，左滑删除',
                        showDivider: true,
                      ),
                    )
                  : const TpCell(
                      title: '已删除',
                      subtitle: '重新运行画廊可复位',
                    ),
            );
          },
        ),
      ),
    ],
  ),
];

/// Constrains samples that need a fixed width inside the example frame.
class Wrapper extends StatelessWidget {
  const Wrapper({super.key, required this.child, this.width = 360});

  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(width: width, child: child);
}
