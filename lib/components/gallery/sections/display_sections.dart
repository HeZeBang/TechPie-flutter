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
    title: '个人资料顶栏 TpProfileHeader',
    description: 'Telegram Profile 居中大头像 + 按挖孔/灵动岛/平屏自动识别的实时液态融合（Metaball）磁吸动效，含 1:1 骨架。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '挖孔 / 灵动岛 / 顶边磁吸与骨架对照',
        child: Wrapper(child: _ProfileHeaderGalleryDemo()),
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

class _ProfileHeaderGalleryDemo extends StatefulWidget {
  const _ProfileHeaderGalleryDemo();

  @override
  State<_ProfileHeaderGalleryDemo> createState() =>
      _ProfileHeaderGalleryDemoState();
}

class _ProfileHeaderGalleryDemoState extends State<_ProfileHeaderGalleryDemo> {
  final ValueNotifier<double> _scroll = ValueNotifier<double>(0.0);
  int _cutoutMode = 0; // 0: punch-hole, 1: dynamic island, 2: flat top edge
  bool _skeleton = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  TpCutoutTarget _targetFor(double width) => switch (_cutoutMode) {
        0 => TpCutoutTarget(
            kind: TpCutoutKind.punchHole,
            anchor: Offset(width / 2, 16),
            width: 22,
            height: 22,
          ),
        1 => TpCutoutTarget(
            kind: TpCutoutKind.dynamicIsland,
            anchor: Offset(width / 2, 20),
            width: 96,
            height: 26,
          ),
        _ => TpCutoutTarget(
            kind: TpCutoutKind.topEdge,
            anchor: Offset(width / 2, 0),
            width: 44,
            height: 0,
          ),
      };

  double get _statusTop => switch (_cutoutMode) {
        0 => 32.0,
        1 => 42.0,
        _ => 0.0,
      };

  double get _restAvatarTop => switch (_cutoutMode) {
        0 => 56.0,
        1 => 66.0,
        _ => 42.0,
      };

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TpTabStrip(
          tabs: const <TpTabItem>[
            TpTabItem(label: '挖孔屏'),
            TpTabItem(label: '灵动岛'),
            TpTabItem(label: '无挖孔顶边'),
          ],
          selected: <int>{_cutoutMode},
          onChanged: (Set<int> next) {
            if (next.isNotEmpty) setState(() => _cutoutMode = next.first);
          },
        ),
        const SizedBox(height: TpTokens.space2),
        TpCell.toggle(
          title: '切换 1:1 骨架态',
          value: _skeleton,
          onChanged: (bool v) => setState(() => _skeleton = v),
        ),
        const SizedBox(height: TpTokens.space2),
        TpSlider(
          value: _scroll.value,
          min: 0,
          max: 150,
          onChanged: (double v) {
            setState(() => _scroll.value = v);
          },
        ),
        const SizedBox(height: TpTokens.space2),
        ClipRRect(
          borderRadius: BorderRadius.circular(TpTokens.radiusM),
          child: Container(
            height: 296,
            color: colors.canvas,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final target = _targetFor(constraints.maxWidth);
                final double statusTop = _statusTop;
                final double restTop = _restAvatarTop;
                final double appBarHeight = statusTop + 52.0;
                final double dockedCenterY = statusTop + 26.0;
                return ValueListenableBuilder<double>(
                  valueListenable: _scroll,
                  builder: (context, scrollVal, _) {
                    final double frostProgress =
                        ((scrollVal - 112.0) / 32.0).clamp(0.0, 1.0);
                    return Stack(
                      children: <Widget>[
                        Positioned.fill(
                          child: SingleChildScrollView(
                            physics: const NeverScrollableScrollPhysics(),
                            child: Transform.translate(
                              offset: Offset(0, -scrollVal),
                              child: Padding(
                                padding: EdgeInsets.only(top: restTop),
                                child: Column(
                                  children: <Widget>[
                                    TpSkeletonTransition(
                                      loading: _skeleton,
                                      skeleton: const TpProfileHeaderSkeleton(),
                                      child: TpProfileHeader(
                                        title: '张同学',
                                        avatarName: '张同学',
                                        online: true,
                                        subtitle: 'GeekPie Uni-Auth',
                                        badge: const TpBadge(
                                          label: '在线',
                                          tone: TpBadgeTone.success,
                                        ),
                                        hideAvatarForOverlay: !_skeleton,
                                        hideTitleForOverlay: !_skeleton,
                                        scrollOffsetListenable: _scroll,
                                      ),
                                    ),
                                    const Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: TpTokens.space3,
                                      ),
                                      child: TpCard(
                                        padding: EdgeInsets.zero,
                                        child: TpCell(
                                          icon: TpIcons.linkedAccounts,
                                          title: '第三方账号',
                                          subtitle: '卡片接近顶栏时才触发底色渐变',
                                          showChevron: true,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Delayed frosted AppBar mock with top-right '...' button
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          height: appBarHeight,
                          child: TpFrostedBarSurface(
                            progress: frostProgress,
                            tintColor: colors.surface,
                            child: Padding(
                              padding: EdgeInsets.only(
                                top: statusTop,
                                right: TpTokens.space2,
                              ),
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: TpIconButton(
                                  icon: TpIcons.more,
                                  variant: TpIconButtonVariant.standard,
                                  tooltip: '更多操作',
                                  onPressed: () {},
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (!_skeleton)
                          Positioned.fill(
                            child: TpProfileAbsorptionOverlay(
                              scrollOffset: _scroll,
                              restAvatarTop: restTop,
                              avatarName: '张同学',
                              title: '张同学',
                              subtitle: 'GeekPie Uni-Auth',
                              badge: const TpBadge(
                                label: '在线',
                                tone: TpBadgeTone.success,
                              ),
                              dockedTitleCenterY: dockedCenterY,
                              dockedTitleLeft: TpTokens.pageHorizontalPadding,
                              dockedTitleRight: 56,
                              online: true,
                              cutoutOverride: target,
                            ),
                          ),
                        // Simulated hardware cutout indicator in Gallery preview.
                        if (target.hasCameraCutout)
                          Positioned(
                            left: target.anchor.dx - target.width / 2,
                            top: target.anchor.dy - target.height / 2,
                            child: Container(
                              width: target.width,
                              height: target.height,
                              decoration: BoxDecoration(
                                color: Colors.black,
                                borderRadius: BorderRadius.circular(
                                  target.height / 2,
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
