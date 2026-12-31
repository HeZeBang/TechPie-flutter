import 'dart:async';

import 'package:flutter/material.dart';

import '../../../theme/tp_colors.dart';
import '../../../theme/tp_icons.dart';
import '../../../theme/tp_tokens.dart';
import '../../components.dart';
import '../gallery_models.dart';
import 'actions_sections.dart' show Wrapper;

List<GallerySection> overlaySections(BuildContext context) => <GallerySection>[
  const GallerySection(
    title: '弹出菜单 TpPopupMenuButton',
    description: 'Telegram 12.4 Liquid Glass 菜单：分组、快捷键提示、键盘导航与危险项。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '右上角菜单',
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            TpPopupMenuButton(
              icon: TpIcons.more,
              variant: TpIconButtonVariant.glass,
              tooltip: '更多',
              items: <TpPopupMenuItem>[
                TpPopupMenuItem.section(label: '会话'),
                TpPopupMenuItem(
                  label: '置顶',
                  icon: TpIcons.star,
                  shortcutHint: '⌘P',
                ),
                TpPopupMenuItem(
                  label: '全部标记为已读',
                  icon: TpIcons.check,
                  selected: true,
                ),
                TpPopupMenuItem(label: '静音', icon: TpIcons.bell),
                TpPopupMenuItem.gap(),
                TpPopupMenuItem(
                  label: '删除会话',
                  icon: TpIcons.delete,
                  destructive: true,
                ),
              ],
            ),
          ],
        ),
      ),
    ],
  ),
  GallerySection(
    title: '锚点浮层 TpPopoverButton',
    description: 'Liquid Glass 弹簧锚点浮层，承载任意筛选/检查器内容。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '自定义内容浮层',
        child: TpPopoverButton<void>(
          anchorBuilder: (BuildContext context, VoidCallback open) => TpButton(
            label: '打开玻璃浮层',
            variant: TpButtonVariant.glass,
            pill: true,
            onPressed: open,
          ),
          popoverBuilder: (BuildContext context, void Function([void]) close) =>
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const TpSectionHeader(title: '快捷筛选'),
                  TpCell.toggle(
                    title: '仅看未完成 Deadline',
                    value: true,
                    onChanged: (_) {},
                  ),
                  const SizedBox(height: TpTokens.space2),
                  TpButton(
                    label: '完成',
                    size: TpButtonSize.small,
                    expand: true,
                    onPressed: close,
                  ),
                ],
              ),
        ),
      ),
    ],
  ),
  GallerySection(
    title: '底部弹层与动作面板 TpBottomSheet / TpActionSheet',
    description: '支持紧凑抽屉与上滑无痕过渡至全屏子页面并继续滚动浏览。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '紧凑弹层 / 上滑全屏抽屉 / 动作面板',
        child: Wrap(
          spacing: TpTokens.space2,
          runSpacing: TpTokens.space2,
          alignment: WrapAlignment.center,
          children: <Widget>[
            TpButton(
              label: '紧凑弹层',
              variant: TpButtonVariant.secondary,
              onPressed: () {
                unawaited(
                  TpBottomSheet.show<void>(
                    context: context,
                    title: '添加 Deadline',
                    subtitle: '支持自定义任意内容与头部关闭按钮',
                    showCloseButton: true,
                    builder: (BuildContext sheetContext) => Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        const TpTextField(label: '任务标题', hintText: '输入任务标题'),
                        const SizedBox(height: TpTokens.space3),
                        TpButton(
                          label: '保存',
                          expand: true,
                          onPressed: () => Navigator.of(sheetContext).pop(),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            TpButton(
              label: '上滑全屏抽屉',
              variant: TpButtonVariant.secondary,
              onPressed: () {
                unawaited(
                  TpBottomSheet.show<void>(
                    context: context,
                    title: '全部课程通知',
                    subtitle: '向上滑动平滑展开至全屏并继续浏览',
                    expandable: true,
                    showCloseButton: true,
                    scrollBuilder: (
                      BuildContext sheetContext,
                      ScrollController scrollController,
                    ) {
                      return ListView.builder(
                        controller: scrollController,
                        itemCount: 20,
                        itemBuilder: (BuildContext context, int index) => TpCell(
                          title: '通知 #${index + 1}',
                          subtitle: '示例长列表内容，展开全屏后可继续流畅滚动',
                          icon: TpIcons.bell,
                          showDivider: index < 19,
                          onTap: () {},
                        ),
                      );
                    },
                  ),
                );
              },
            ),
            TpButton(
              label: '动作面板',
              variant: TpButtonVariant.secondary,
              onPressed: () {
                unawaited(
                  TpActionSheet.show(
                    context: context,
                    title: '对话操作',
                    message: '选择一个动作',
                    items: <TpActionSheetItem>[
                      TpActionSheetItem(
                        label: '置顶对话',
                        icon: TpIcons.star,
                        onTap: () {},
                      ),
                      TpActionSheetItem(
                        label: '标记为已读',
                        icon: TpIcons.check,
                        onTap: () {},
                      ),
                      TpActionSheetItem(
                        label: '删除对话',
                        icon: TpIcons.delete,
                        destructive: true,
                        onTap: () {},
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    ],
  ),
  GallerySection(
    title: '上下文菜单 TpContextMenuRegion',
    examples: <GalleryExample>[
      GalleryExample(
        title: '右键 / 长按',
        child: TpContextMenuRegion(
          items: const <TpPopupMenuItem>[
            TpPopupMenuItem(label: '复制', icon: TpIcons.copy, shortcutHint: '⌘C'),
            TpPopupMenuItem(label: '转发', icon: TpIcons.share),
            TpPopupMenuItem.gap(),
            TpPopupMenuItem(
              label: '删除',
              icon: TpIcons.delete,
              destructive: true,
            ),
          ],
          child: Container(
            width: 240,
            height: 90,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: context.tpColors.surfaceSubtle,
              borderRadius: BorderRadius.circular(TpTokens.radiusS),
            ),
            child: Text(
              '在这里右键或长按',
              style: TextStyle(color: context.tpColors.textSecondary),
            ),
          ),
        ),
      ),
    ],
  ),
  GallerySection(
    title: '命令面板 showTpCommandPalette',
    description: '桌面端 ⌘K 玻璃搜索命令面板，支持关键词实时过滤与上下方向键 / 回车执行。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '搜索与快捷跳转',
        child: TpButton(
          label: '打开命令面板 (⌘K)',
          variant: TpButtonVariant.secondary,
          icon: TpIcons.search,
          onPressed: () {
            unawaited(
              showTpCommandPalette(
                context: context,
                items: <TpCommandItem>[
                  TpCommandItem(
                    id: 'schedule',
                    title: '打开本周课表',
                    subtitle: '跳转到日程与课程视图',
                    section: '导航',
                    icon: TpIcons.schedule,
                    shortcutHint: '⌘1',
                    keywords: const <String>['timetable', 'course'],
                    onSelected: () =>
                        TpToast.show(context, '已打开课表', tone: TpToastTone.brand),
                  ),
                  TpCommandItem(
                    id: 'deadline',
                    title: '添加 Deadline',
                    subtitle: '新建作业或实验提醒',
                    section: '快捷操作',
                    icon: TpIcons.add,
                    shortcutHint: '⌘N',
                    keywords: const <String>['ddl', 'task'],
                    onSelected: () => TpToast.show(
                      context,
                      '新建 Deadline',
                      tone: TpToastTone.success,
                    ),
                  ),
                  TpCommandItem(
                    id: 'card',
                    title: '展示校园卡付款码',
                    section: '校园服务',
                    icon: TpIcons.qrCode,
                    shortcutHint: '⌘P',
                    onSelected: () => TpToast.show(context, '已打开付款码'),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ],
  ),
  GallerySection(
    title: '对话框 TpDialog',
    description: 'Telegram 12.4 Liquid Glass 24 dp 弹簧形态对话框 + 快捷输入弹窗。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '提示 / 危险确认 / 输入弹窗 / 自定义内容',
        child: Wrap(
          spacing: TpTokens.space2,
          runSpacing: TpTokens.space2,
          alignment: WrapAlignment.center,
          children: <Widget>[
            TpButton(
              label: '普通提示',
              variant: TpButtonVariant.secondary,
              onPressed: () {
                unawaited(
                  TpDialog.show<void>(
                    context: context,
                    title: '提示',
                    message: '这是一条普通提示信息。',
                    actions: const <TpDialogAction>[
                      TpDialogAction(label: '知道了'),
                    ],
                  ),
                );
              },
            ),
            TpButton(
              label: '危险确认',
              variant: TpButtonVariant.destructive,
              onPressed: () {
                unawaited(
                  TpDialog.show<void>(
                    context: context,
                    title: '删除会话',
                    message: '删除后聊天记录将从本设备移除，且无法恢复。',
                    actions: <TpDialogAction>[
                      const TpDialogAction(label: '取消'),
                      TpDialogAction(
                        label: '删除',
                        destructive: true,
                        onPressed: () {},
                      ),
                    ],
                  ),
                );
              },
            ),
            TpButton(
              label: '输入弹窗',
              variant: TpButtonVariant.secondary,
              onPressed: () {
                unawaited(
                  TpDialog.showInput(
                    context: context,
                    title: '重命名分组',
                    hintText: '输入新名称',
                    validator: (String value) =>
                        value.trim().isEmpty ? '名称不能为空' : null,
                  ),
                );
              },
            ),
            TpButton(
              label: '带内容',
              variant: TpButtonVariant.secondary,
              onPressed: () {
                unawaited(
                  TpDialog.show<void>(
                    context: context,
                    title: '选择语言',
                    content: Wrapper(
                      width: 280,
                      child: TpRadioGroup<String>(
                        value: '中文',
                        onChanged: (_) {},
                        options: const <TpRadioOption<String>>[
                          TpRadioOption(value: '中文', label: '简体中文'),
                          TpRadioOption(value: 'en', label: 'English'),
                        ],
                      ),
                    ),
                    actions: const <TpDialogAction>[
                      TpDialogAction(label: '取消'),
                      TpDialogAction(label: '确定'),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    ],
  ),
  GallerySection(
    title: '轻提示 TpToast',
    description: '浮动 Liquid Glass 胶囊轻提示，支持安全区适配与撤销操作。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '四种语气 + 撤销动作',
        child: Wrap(
          spacing: TpTokens.space2,
          runSpacing: TpTokens.space2,
          alignment: WrapAlignment.center,
          children: <Widget>[
            TpButton(
              label: '默认',
              variant: TpButtonVariant.secondary,
              onPressed: () => TpToast.show(context, '已复制到剪贴板'),
            ),
            TpButton(
              label: '成功',
              variant: TpButtonVariant.secondary,
              onPressed: () => TpToast.show(
                context,
                '保存成功',
                tone: TpToastTone.success,
              ),
            ),
            TpButton(
              label: '错误',
              variant: TpButtonVariant.secondary,
              onPressed: () => TpToast.show(
                context,
                '网络不可用',
                tone: TpToastTone.danger,
              ),
            ),
            TpButton(
              label: '带撤销',
              variant: TpButtonVariant.secondary,
              onPressed: () => TpToast.show(
                context,
                '已删除 Deadline',
                tone: TpToastTone.brand,
                actionLabel: '撤销',
                onAction: () {},
              ),
            ),
          ],
        ),
      ),
    ],
  ),
  GallerySection(
    title: '悬停与按压 TpRipple / TpHover',
    examples: <GalleryExample>[
      GalleryExample(
        title: '按压计数',
        child: GalleryValue<int>(
          initial: 0,
          builder: (BuildContext context, int count, ValueChanged<int> update) {
            return TpRipple(
              onTap: () => update(count + 1),
              borderRadius: BorderRadius.circular(TpTokens.radiusS),
              pressedScale: 0.98,
              child: Container(
                width: 240,
                padding: const EdgeInsets.all(TpTokens.space4),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.tpColors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(TpTokens.radiusS),
                ),
                child: Text('点击计数：$count'),
              ),
            );
          },
        ),
      ),
      GalleryExample(
        title: '纯 hover 区域',
        child: TpHover(
          borderRadius: BorderRadius.circular(TpTokens.radiusS),
          alpha: 0.08,
          child: Container(
            width: 240,
            padding: const EdgeInsets.all(TpTokens.space4),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: context.tpColors.surfaceSubtle,
              borderRadius: BorderRadius.circular(TpTokens.radiusS),
            ),
            child: const Text('悬停看反馈'),
          ),
        ),
      ),
    ],
  ),
];
