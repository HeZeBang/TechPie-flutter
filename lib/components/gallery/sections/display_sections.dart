import 'package:flutter/material.dart';

import '../../../theme/tp_colors.dart';
import '../../../theme/tp_icons.dart';
import '../../../theme/tp_tokens.dart';
import '../../../widgets/design_system/tp_campus_card_strip.dart';
import '../../components.dart';
import '../gallery_models.dart';
import 'actions_sections.dart' show Wrapper;

List<GallerySection> displaySections(BuildContext context) => <GallerySection>[
  GallerySection(
    title: '液态玻璃与分割线 TpGlassSurface / TpDivider',
    description: 'Telegram 12.4.0+ 统一的 blur3 + 3× 饱和度 + 0.4 dp 顶部斜角高光玻璃材质。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '玻璃胶囊与卡片',
        child: Wrapper(
          child: Container(
            padding: const EdgeInsets.all(TpTokens.space4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(TpTokens.radiusM),
              gradient: LinearGradient(
                colors: <Color>[
                  context.tpColors.brand.withValues(alpha: 0.25),
                  context.tpColors.infoBlue.withValues(alpha: 0.22),
                ],
              ),
            ),
            child: const TpGlassSurface(
              padding: EdgeInsets.all(TpTokens.space4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Liquid Glass Surface',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: TpTokens.space2),
                  TpDivider(),
                  SizedBox(height: TpTokens.space2),
                  Text('共享背景模糊、逆向透明解算与微光斜角描边。'),
                ],
              ),
            ),
          ),
        ),
      ),
    ],
  ),
  GallerySection(
    title: '横幅提示 TpBanner',
    description: '行内上下文提示条：多语义色调、可选动作按钮与关闭按钮。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '信息 / 警告 / 品牌',
        child: Wrapper(
          child: Column(
            children: <Widget>[
              TpBanner(
                title: '登录态即将过期',
                message: '重新绑定统一身份认证后可继续同步课表与 Deadline。',
                tone: TpBannerTone.warning,
                actionLabel: '重新绑定',
                onAction: () {},
              ),
              const SizedBox(height: TpTokens.space2),
              TpBanner(
                message: '已开启离线校园卡凭据保护。',
                tone: TpBannerTone.success,
                onDismiss: () {},
              ),
            ],
          ),
        ),
      ),
    ],
  ),
  GallerySection(
    title: '头像 TpAvatar / TpAvatarGroup',
    examples: <GalleryExample>[
      const GalleryExample(
        title: '尺寸与在线状态',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TpAvatar(name: '张三', size: 32),
            SizedBox(width: TpTokens.space2),
            TpAvatar(name: '李四', size: 40, online: true),
            SizedBox(width: TpTokens.space2),
            TpAvatar(name: 'Ada Lovelace', size: 48),
          ],
        ),
      ),
      GalleryExample(
        title: '群组头像',
        child: TpAvatarGroup(
          names: const <String>['张三', '李四', '王五', '赵六', '孙七'],
          size: 36,
          onTap: () {},
        ),
      ),
    ],
  ),
  const GallerySection(
    title: '徽标 TpBadge / TpCountBadge',
    examples: <GalleryExample>[
      GalleryExample(
        title: '标签与计数',
        child: Wrap(
          spacing: TpTokens.space3,
          runSpacing: TpTokens.space2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            TpBadge(label: '进行中', tone: TpBadgeTone.brand),
            TpBadge(label: '成功', tone: TpBadgeTone.success),
            TpBadge(label: '警告', tone: TpBadgeTone.warning),
            TpBadge(label: '错误', tone: TpBadgeTone.danger),
            TpCountBadge(
              count: 12,
              child: TpAvatar(name: '李四', size: 40),
            ),
            TpCountBadge(
              count: 150,
              child: TpAvatar(name: '王五', size: 40),
            ),
            TpCountBadge(dot: true, child: TpAvatar(name: '赵六', size: 40)),
          ],
        ),
      ),
    ],
  ),
  GallerySection(
    title: '提示 TpTooltip',
    examples: <GalleryExample>[
      GalleryExample(
        title: '悬停查看',
        child: TpTooltip(
          message: '保存当前修改',
          child: TpButton(label: '保存', onPressed: () {}),
        ),
      ),
    ],
  ),
  GallerySection(
    title: '进度 TpCircularProgress / TpProgressBar / TpProgressRow',
    examples: <GalleryExample>[
      GalleryExample(
        title: '确定与不定进度',
        child: Wrapper(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Row(
                children: <Widget>[
                  TpCircularProgress(size: 16),
                  SizedBox(width: TpTokens.space3),
                  TpCircularProgress(size: 24, strokeWidth: 2.5),
                  SizedBox(width: TpTokens.space3),
                  TpCircularProgress(label: '同步中…'),
                ],
              ),
              const SizedBox(height: TpTokens.space4),
              TpProgressBar(progress: 0.62, color: context.tpColors.brand),
              const SizedBox(height: TpTokens.space3),
              const TpProgressBar(progress: null),
              const SizedBox(height: TpTokens.space3),
              TpProgressRow(
                title: '本学期学分',
                trailingLabel: '62%',
                progress: 0.62,
                color: context.tpColors.brand,
              ),
            ],
          ),
        ),
      ),
    ],
  ),
  const GallerySection(
    title: '骨架屏 TpSkeleton',
    description: '各展示组件均拥有 1:1 同构骨架，禁止用统一通用模板强行套用不同 UI 结构。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '组件级 1:1 骨架切换对照（无布局跳动）',
        child: Wrapper(child: _SkeletonTransitionDemo()),
      ),
    ],
  ),
  GallerySection(
    title: '卡片 TpCard / TpSectionCard',
    examples: <GalleryExample>[
      GalleryExample(
        title: '带标题与尾部动作',
        child: Wrapper(
          child: TpCard(
            title: '本周概览',
            leadingIcon: TpIcons.activity,
            trailing: const TpBadge(label: '新', tone: TpBadgeTone.brand),
            onTap: () {},
            child: const Text('4 个 Deadline · 2 场活动'),
          ),
        ),
      ),
      const GalleryExample(
        title: '分组卡片',
        child: Wrapper(
          child: TpSectionCard(
            title: '账号',
            children: <Widget>[
              TpCell(title: '个人资料', showDivider: true),
              TpCell(title: '登录设备', value: '3 台'),
            ],
          ),
        ),
      ),
    ],
  ),
  GallerySection(
    title: '状态卡 TpStateCard',
    examples: <GalleryExample>[
      GalleryExample(
        title: '空态 / 错误态',
        child: Wrapper(
          child: Column(
            children: <Widget>[
              TpStateCard.empty(
                title: '还没有内容',
                message: '发布后会显示在这里',
                primaryActionLabel: '刷新',
                onPrimaryAction: () {},
                compact: true,
              ),
              const SizedBox(height: TpTokens.space3),
              TpStateCard.error(
                title: '加载失败',
                message: '请检查网络后重试',
                onPrimaryAction: () {},
                compact: true,
              ),
            ],
          ),
        ),
      ),
    ],
  ),
  GallerySection(
    title: '强调行 TpAccentRow / 快捷宫格 TpFeatureGrid',
    examples: <GalleryExample>[
      GalleryExample(
        title: '强调行',
        child: Wrapper(
          child: TpAccentRow(
            accentColor: context.tpColors.dangerRed,
            title: '高优先级 Deadline',
            subtitle: '明天 23:59 截止',
            onTap: () {},
          ),
        ),
      ),
      GalleryExample(
        title: '快捷宫格',
        child: Wrapper(
          child: TpFeatureGrid(
            items: <TpFeatureGridItem>[
              TpFeatureGridItem(
                id: 'card',
                label: '校园卡',
                icon: TpIcons.campusCard,
                onTap: () {},
              ),
              TpFeatureGridItem(
                id: 'qr',
                label: '二维码',
                icon: TpIcons.qrCode,
                onTap: () {},
              ),
              TpFeatureGridItem(
                id: 'gym',
                label: '健身房',
                icon: TpIcons.gym,
                onTap: () {},
              ),
              TpFeatureGridItem(
                id: 'more',
                label: '全部',
                icon: TpIcons.more,
                onTap: () {},
              ),
            ],
          ),
        ),
      ),
    ],
  ),
  const GallerySection(
    title: '页头与品牌标 TpPageHeader / TpBrandMark',
    examples: <GalleryExample>[
      GalleryExample(
        title: '页头与完整锁标',
        child: Wrapper(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              TpPageHeader(
                title: '校园服务',
                subtitle: '统一身份认证已连接',
              ),
              SizedBox(height: TpTokens.space3),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TpBrandMark(size: 36),
                  SizedBox(width: TpTokens.space3),
                  TpBrandWordmark(),
                ],
              ),
            ],
          ),
        ),
      ),
    ],
  ),
];

class _SkeletonTransitionDemo extends StatefulWidget {
  const _SkeletonTransitionDemo();

  @override
  State<_SkeletonTransitionDemo> createState() =>
      _SkeletonTransitionDemoState();
}

class _SkeletonTransitionDemoState extends State<_SkeletonTransitionDemo> {
  bool _loading = true;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpSkeletonScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TpCell.toggle(
            title: '模拟首次加载态',
            subtitle: '各展示组件均拥有 1:1 同构骨架，切换时保持像素级布局对齐',
            value: _loading,
            onChanged: (bool value) => setState(() => _loading = value),
          ),
          const SizedBox(height: TpTokens.space3),
          TpSkeletonTransition(
            loading: _loading,
            skeleton: const TpSectionCardSkeleton(
              headerWidth: 72,
              children: <Widget>[
                TpCellSkeleton(
                  hasLeading: true,
                  hasSubtitle: true,
                  hasTrailing: true,
                  trailingWidth: 46,
                  showDivider: true,
                  titleWidthFactor: 0.46,
                  subtitleWidthFactor: 0.72,
                ),
                TpCellSkeleton.toggle(
                  hasLeading: true,
                  hasSubtitle: true,
                  titleWidthFactor: 0.40,
                  subtitleWidthFactor: 0.62,
                ),
              ],
            ),
            child: TpSectionCard(
              title: 'TpCell 列表项',
              children: <Widget>[
                TpCell(
                  icon: TpIcons.course,
                  title: '计算机体系结构',
                  subtitle: '08:15 – 09:55 · 信息学院 1A-204',
                  trailing: const TpBadge(label: '进行中', tone: TpBadgeTone.brand),
                  showDivider: true,
                  onTap: () {},
                ),
                TpCell.toggle(
                  icon: TpIcons.bell,
                  title: '课前提醒',
                  subtitle: '提前 15 分钟发送系统通知',
                  value: true,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
          const SizedBox(height: TpTokens.space3),
          TpSkeletonTransition(
            loading: _loading,
            skeleton: const TpCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TpAccentRowSkeleton(
                    hasSubtitle: true,
                    hasTrailing: true,
                    showDivider: true,
                  ),
                  TpProgressRowSkeleton(
                    hasSubtitle: true,
                  ),
                ],
              ),
            ),
            child: TpCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TpAccentRow(
                    accentColor: colors.infoBlue,
                    title: '计算机体系结构',
                    subtitle: '08:15 – 09:55 · 信息学院 1A-204',
                    trailing: const TpBadge(label: '第 1-2 节'),
                    showDivider: true,
                    onTap: () {},
                  ),
                  TpProgressRow(
                    title: 'Lab 3: RISC-V 流水线',
                    subtitle: 'CS110 · Gradescope',
                    trailingLabel: '剩 5 小时',
                    progress: 0.82,
                    color: colors.dangerRed,
                    highlightTrailing: true,
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: TpTokens.space3),
          TpSkeletonTransition(
            loading: _loading,
            skeleton: const TpCampusCardStripSkeleton(expandedCard: false),
            child: TpCampusCardStrip(
              configured: true,
              balanceText: '¥128.50',
              onOpenPayCode: () {},
            ),
          ),
          const SizedBox(height: TpTokens.space3),
          TpSkeletonTransition(
            loading: _loading,
            skeleton: const TpBannerSkeleton(hasTitle: true, messageLines: 1),
            child: const TpBanner(
              title: '系统状态',
              message: '统一身份认证与校园服务均已就绪',
              tone: TpBannerTone.info,
            ),
          ),
        ],
      ),
    );
  }
}
