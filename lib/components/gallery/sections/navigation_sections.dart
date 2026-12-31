import 'package:flutter/material.dart';

import '../../../theme/tp_colors.dart';
import '../../../theme/tp_icons.dart';
import '../../../theme/tp_tokens.dart';
import '../../components.dart';
import '../gallery_models.dart';
import 'actions_sections.dart' show Wrapper;

List<GallerySection> navigationSections(BuildContext context) =>
    <GallerySection>[
      GallerySection(
        title: '顶栏 TpAppBar',
        description: 'Telegram 12.4+ 磨砂玻璃顶栏：滚动激活毛玻璃与微光分隔线、长标题省略与悬停提示。',
        examples: <GalleryExample>[
          GalleryExample(
            title: '标准顶栏（返回 / 副标题 / 动作）',
            child: Wrapper(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(TpTokens.radiusM),
                child: TpAppBar(
                  title: '设置',
                  subtitle: '账号与隐私',
                  showBack: true,
                  onBack: () {},
                  actions: <Widget>[
                    TpIconButton(
                      icon: TpIcons.search,
                      variant: TpIconButtonVariant.glass,
                      tooltip: '搜索',
                      onPressed: () {},
                    ),
                    TpIconButton(
                      icon: TpIcons.more,
                      variant: TpIconButtonVariant.glass,
                      tooltip: '更多',
                      onPressed: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
          GalleryExample(
            title: '长标题与多动作自动省略',
            note: '保持左右安全间距，悬停可查看完整标题',
            child: Wrapper(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(TpTokens.radiusM),
                child: TpAppBar(
                  title: '2026 春季学期计算机体系结构与操作系统综合实验',
                  subtitle: '信息科学与技术学院 · 每周二/四 10:00 教学中心 302',
                  showBack: true,
                  onBack: () {},
                  actions: <Widget>[
                    TpIconButton(
                      icon: TpIcons.share,
                      variant: TpIconButtonVariant.glass,
                      tooltip: '分享',
                      onPressed: () {},
                    ),
                    TpIconButton(
                      icon: TpIcons.more,
                      variant: TpIconButtonVariant.glass,
                      tooltip: '更多',
                      onPressed: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      GallerySection(
        title: '页面骨架 TpNavScaffold',
        description: '统一长内容页面模板：自动注入顶栏/底栏安全间距、大标题上滑折叠、正文穿透磨砂玻璃滚动。',
        examples: <GalleryExample>[
          GalleryExample(
            title: '长内容滚动穿透磨砂顶栏与浮动底栏（可在此上下滚动）',
            note: '使用 TpNavScaffold.scrollable，无需手动计算顶部与底部 padding',
            child: GalleryValue<int>(
              initial: 1,
              builder: (
                BuildContext context,
                int tabIndex,
                ValueChanged<int> setTabIndex,
              ) {
                return Wrapper(
                  child: SizedBox(
                    height: 400,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(TpTokens.radiusM),
                      child: TpNavScaffold.scrollable(
                        title: '本周课程与 Deadline 概览',
                        subtitle: '向下滚动查看大标题折叠与磨砂顶栏效果',
                        showBack: true,
                        onBack: () {},
                        actions: <Widget>[
                          TpIconButton(
                            icon: TpIcons.search,
                            tooltip: '搜索',
                            onPressed: () {},
                          ),
                        ],
                        destinations: const <TpNavDestination>[
                          TpNavDestination(icon: TpIcons.home, label: '首页'),
                          TpNavDestination(
                            icon: TpIcons.schedule,
                            label: '日程',
                            badgeCount: 4,
                          ),
                          TpNavDestination(icon: TpIcons.profile, label: '我的'),
                        ],
                        selectedIndex: tabIndex,
                        onDestinationSelected: setTabIndex,
                        scrollChildren: <Widget>[
                          for (var i = 0; i < 10; i++) ...<Widget>[
                            TpCard(
                              child: TpCell(
                                title: '任务 #${i + 1} · 系统实验报告',
                                subtitle: '内容自然滚入磨砂顶栏与浮动底栏下方，首尾项自动留白',
                                icon: TpIcons.schedule,
                                value: '${i + 1} 天后',
                                onTap: () {},
                              ),
                            ),
                            if (i < 9) const SizedBox(height: TpTokens.space2),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
      GallerySection(
        title: '底部导航 TpBottomNavBar',
        description: 'Telegram 12.4.0 浮动液态玻璃胶囊，支持长按脱离弹簧滑动切页。',
        examples: <GalleryExample>[
          GalleryExample(
            title: '三栏 + 徽标（长按拖动可滑动胶囊）',
            child: GalleryValue<int>(
              initial: 0,
              builder: (
                BuildContext context,
                int index,
                ValueChanged<int> setIndex,
              ) {
                return Wrapper(
                  child: TpBottomNavBar(
                    selectedIndex: index,
                    onSelected: setIndex,
                    respectSafeArea: false,
                    destinations: const <TpNavDestination>[
                      TpNavDestination(
                        icon: TpIcons.home,
                        label: '首页',
                      ),
                      TpNavDestination(
                        icon: TpIcons.schedule,
                        label: '日程',
                        badgeCount: 3,
                      ),
                      TpNavDestination(
                        icon: TpIcons.profile,
                        label: '我的',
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
        title: '侧边导航 TpSidebar',
        description: '桌面与平板端可折叠侧边导航栏，支持分组标题、未读角标与收起态悬浮提示。',
        examples: <GalleryExample>[
          GalleryExample(
            title: '展开 / 收起切换',
            child: GalleryValue<String>(
              initial: 'schedule',
              builder: (
                BuildContext context,
                String selectedId,
                ValueChanged<String> setSelectedId,
              ) {
                return GalleryValue<bool>(
                  initial: false,
                  builder: (
                    BuildContext context,
                    bool collapsed,
                    ValueChanged<bool> setCollapsed,
                  ) {
                    return Wrapper(
                      child: SizedBox(
                        height: 360,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(TpTokens.radiusM),
                          child: Row(
                            children: <Widget>[
                              TpSidebar(
                                collapsed: collapsed,
                                onCollapsedChanged: setCollapsed,
                                selectedId: selectedId,
                                onSelected: setSelectedId,
                                logo: const TpBrandMark(size: 24),
                                header: const TpBrandWordmark(fontSize: 15.5),
                                account: TpSidebarAccount(
                                  name: '张同学',
                                  subtitle: '已绑定校园账号',
                                  selected: selectedId == 'profile',
                                  onTap: () => setSelectedId('profile'),
                                ),
                                items: const <TpSidebarItem>[
                                  TpSidebarItem(
                                    id: 'home',
                                    label: '首页',
                                    icon: TpIcons.home,
                                    section: '主导航',
                                  ),
                                  TpSidebarItem(
                                    id: 'schedule',
                                    label: '日程与 Deadline',
                                    icon: TpIcons.schedule,
                                    badgeCount: 4,
                                    section: '主导航',
                                  ),
                                  TpSidebarItem(
                                    id: 'card',
                                    label: '校园卡',
                                    icon: TpIcons.campusCard,
                                    section: '校园服务',
                                  ),
                                ],
                              ),
                              Expanded(
                                child: ColoredBox(
                                  color: context.tpColors.canvas,
                                  child: Center(
                                    child: Text('当前页：$selectedId'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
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
        title: '标签条 TpTabStrip / TpTabs',
        description: '统一单选胶囊标签、多选过滤与联动翻页，替代独立分段控件。',
        examples: <GalleryExample>[
          GalleryExample(
            title: '单选（带计数）',
            child: GalleryValue<int>(
              initial: 0,
              builder: (
                BuildContext context,
                int index,
                ValueChanged<int> setIndex,
              ) {
                return Wrapper(
                  child: TpTabStrip(
                    tabs: const <TpTabItem>[
                      TpTabItem(label: '全部'),
                      TpTabItem(label: '未读', count: 5),
                      TpTabItem(label: '群组'),
                    ],
                    selected: <int>{index},
                    onChanged: (Set<int> next) => setIndex(next.first),
                  ),
                );
              },
            ),
          ),
          GalleryExample(
            title: '多选过滤',
            child: GalleryValue<Set<int>>(
              initial: const <int>{0, 2},
              builder: (
                BuildContext context,
                Set<int> selected,
                ValueChanged<Set<int>> update,
              ) {
                return Wrapper(
                  child: TpTabStrip(
                    allowMultiple: true,
                    tabs: const <TpTabItem>[
                      TpTabItem(label: '课程'),
                      TpTabItem(label: 'Deadline'),
                      TpTabItem(label: '活动'),
                      TpTabItem(label: '校园卡'),
                    ],
                    selected: selected,
                    onChanged: update,
                  ),
                );
              },
            ),
          ),
          const GalleryExample(
            title: '标签 + 页面',
            child: Wrapper(
              child: TpTabs(
                pageHeight: 120,
                tabs: <TpTabItem>[
                  TpTabItem(label: '概览'),
                  TpTabItem(label: '详情'),
                  TpTabItem(label: '记录'),
                ],
                children: <Widget>[
                  _PageBox(label: '概览页'),
                  _PageBox(label: '详情页'),
                  _PageBox(label: '记录页'),
                ],
              ),
            ),
          ),
        ],
      ),
      GallerySection(
        title: '下拉刷新与刷新按钮 TpRefreshIndicator / TpRefreshButton',
        examples: <GalleryExample>[
          GalleryExample(
            title: '下拉触发 + 桌面刷新按钮',
            child: Wrapper(
              child: Column(
                children: <Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      TpRefreshButton(
                        variant: TpIconButtonVariant.glass,
                        onRefresh: () {},
                      ),
                    ],
                  ),
                  const SizedBox(height: TpTokens.space2),
                  SizedBox(
                    height: 160,
                    child: TpRefreshIndicator(
                      onRefresh: () async {
                        await Future<void>.delayed(
                          const Duration(milliseconds: 500),
                        );
                      },
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: const <Widget>[
                          TpCell(title: '下拉我试试', showDivider: true),
                          TpCell(title: '第二行', showDivider: true),
                          TpCell(title: '第三行'),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ];

class _PageBox extends StatelessWidget {
  const _PageBox({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.surfaceSubtle,
        borderRadius: BorderRadius.circular(TpTokens.radiusS),
      ),
      child: Text(
        label,
        style: TextStyle(color: colors.textSecondary, fontSize: 14),
      ),
    );
  }
}
