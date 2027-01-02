import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../components/components.dart';
import '../services/github_contributors_service.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';

class ContributorsPage extends StatefulWidget {
  const ContributorsPage({super.key, this.service});

  final GitHubContributorsService? service;

  @override
  State<ContributorsPage> createState() => _ContributorsPageState();
}

class _ContributorsPageState extends State<ContributorsPage> {
  late final TpFloatingSearchController _search = TpFloatingSearchController()
    ..addListener(_onSearchStateChanged);
  http.Client? _ownedClient;
  late GitHubContributorsService _service;
  late Future<List<GitHubContributor>> _contributors;

  void _onSearchStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _initService();
    _contributors = _service.fetch();
  }

  void _initService() {
    final external = widget.service;
    if (external != null) {
      _service = external;
    } else {
      _ownedClient = http.Client();
      _service = GitHubContributorsService(client: _ownedClient, useCache: true);
    }
  }

  @override
  void didUpdateWidget(covariant ContributorsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      _ownedClient?.close();
      _ownedClient = null;
      _initService();
      _contributors = _service.fetch();
    }
  }

  @override
  void dispose() {
    _search
      ..removeListener(_onSearchStateChanged)
      ..dispose();
    _ownedClient?.close();
    super.dispose();
  }

  void _retry() {
    final request = _service.fetch(forceRefresh: true);
    setState(() {
      _contributors = request;
    });
  }

  String _errorMessage(Object? error) {
    if (error is GitHubContributorsException) {
      if (error.statusCode == 202) {
        return 'GitHub 正在生成贡献统计，请稍后重试。';
      }
      if (error.statusCode == 403 || error.statusCode == 429) {
        return 'GitHub 请求过于频繁，请稍后重试或点击上方链接查看。';
      }
      if (error.isTimeout) {
        return '连接 GitHub 超时，请检查网络或代理设置后重试。';
      }
    }
    return '请检查网络连接后重试，或直接点击上方「在 GitHub 查看」。';
  }

  Future<void> _openGitHub(Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Use the same feedback when an external browser is unavailable.
    }
    if (!mounted) return;
    showAdaptiveFeedback(
      context: context,
      message: '无法打开 GitHub 链接',
      style: AdaptiveFeedbackStyle.error,
    );
  }

  List<Widget> _contributorSlivers(
    BuildContext context,
    AsyncSnapshot<List<GitHubContributor>> snapshot,
  ) {
    if (snapshot.connectionState != ConnectionState.done) {
      return [
        SliverToBoxAdapter(
          child: Semantics(
            label: '正在加载贡献者',
            liveRegion: true,
            child: const TpSkeletonList(lineCount: 0, showLeadingAvatar: true),
          ),
        ),
      ];
    }
    if (snapshot.hasError) {
      return [
        SliverToBoxAdapter(
          child: TpStateCard.error(
            title: '暂时无法加载贡献者',
            message: _errorMessage(snapshot.error),
            onPrimaryAction: _retry,
          ),
        ),
      ];
    }

    final contributors = snapshot.requireData;
    if (contributors.isEmpty) {
      return const [
        SliverToBoxAdapter(child: TpStateCard.empty(title: '暂无贡献者')),
      ];
    }

    final input = _search.text.trim().toLowerCase();
    final query = input.startsWith('@') ? input.substring(1) : input;
    final matches = query.isEmpty
        ? contributors
        : contributors.where((item) => item.login.toLowerCase().contains(query)).toList();
    final colors = context.tpColors;
    final density = context.tpDensity;
    return [
      if (matches.isEmpty)
        SliverToBoxAdapter(
          child: Semantics(
            liveRegion: true,
            child: const TpStateCard.empty(
              icon: TpIcons.search,
              title: '没有匹配的贡献者',
              message: '请尝试其他 GitHub 用户名。',
              compact: true,
            ),
          ),
        )
      else ...[
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              TpTokens.space2,
              0,
              TpTokens.space2,
              TpTokens.space2,
            ),
            child: Semantics(
              header: true,
              liveRegion: true,
              child: Text(
                query.isEmpty ? '共 ${contributors.length} 位贡献者' : '找到 ${matches.length} 位贡献者',
                style: TpTypography.cardMeta(colors),
              ),
            ),
          ),
        ),
        DecoratedSliver(
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: colors.border, width: 0.75),
            borderRadius: BorderRadius.circular(TpTokens.radiusM),
          ),
          sliver: SliverList.separated(
            itemCount: matches.length,
            separatorBuilder: (_, index) => Padding(
              padding: EdgeInsets.only(
                left: density.cardPaddingHorizontal + _ContributorRow.avatarSize + TpTokens.space3,
                right: density.cardPaddingHorizontal,
              ),
              child: const TpDivider(height: 1),
            ),
            itemBuilder: (context, index) {
              final contributor = matches[index];
              return _ContributorRow(
                contributor: contributor,
                isFirst: index == 0,
                isLast: index == matches.length - 1,
                onTap: () => unawaited(_openGitHub(contributor.profileUrl)),
              );
            },
          ),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final density = context.tpDensity;
    return AdaptiveNavigationScaffold(
      extendBodyBehindAppBar: AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: '贡献者',
          leadingItems: const [
            IosNativeNavigationBarItem(
              id: 'back',
              title: '我的',
              sfSymbol: 'chevron.left',
              accessibilityLabel: '返回我的',
              placementGroup: 'leading-main',
            ),
          ],
          trailingItems: [
            IosNativeNavigationBarItem(
              id: 'search',
              sfSymbol: 'magnifyingglass',
              accessibilityLabel: '搜索贡献者',
              hidden: !_search.showAppBarAction,
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'search') {
              _search.openFloating();
            }
          },
        ),
        material: () => BlurredAppBar(
          title: const Text('贡献者'),
          actions: [
            TpFloatingSearchAction(
              controller: _search,
              tooltip: '搜索贡献者',
            ),
          ],
        ),
      ),
      body: ColoredBox(
        color: colors.canvas,
        child: SafeArea(
          top: false,
          bottom: false,
          child: FutureBuilder<List<GitHubContributor>>(
            future: _contributors,
            builder: (context, snapshot) {
              final hasContributors =
                  snapshot.connectionState == ConnectionState.done &&
                  !snapshot.hasError &&
                  (snapshot.data?.isNotEmpty ?? false);
              return TpFloatingSearchHost(
                controller: _search,
                suppressOverlay: !hasContributors,
                maxWidth: TpTokens.singleColumnMaxWidth,
                hintText: '搜索 GitHub 用户名',
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) => setState(() {}),
                onClear: () => setState(() {}),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final horizontalPadding = math.max(
                      density.pageHorizontalPadding,
                      (constraints.maxWidth - TpTokens.singleColumnMaxWidth) /
                          2,
                    );
                    return CustomScrollView(
                      primary:
                          AdaptiveNavigationScaffold.coordinatesPrimaryScroll()
                              ? true
                              : null,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            horizontalPadding,
                            AdaptiveNavigationScaffold.contentTopInsetOf(
                              context,
                              extra: TpTokens.space4 +
                                  (hasContributors
                                      ? TpFloatingSearchHost.floatingClearance
                                      : 0.0),
                            ),
                            horizontalPadding,
                            AppShellMetrics.bottomContentPaddingOf(context),
                          ),
                          sliver: SliverMainAxisGroup(
                            slivers: [
                              SliverToBoxAdapter(
                                child: TpCard(
                                  child: TpCell(
                                    title: '在 GitHub 查看',
                                    subtitle: '查看提交记录和贡献统计',
                                    subtitleMaxLines: null,
                                    icon: TpIcons.gitBranch,
                                    trailing: const _ExternalLinkIcon(),
                                    onTap: () => unawaited(
                                      _openGitHub(
                                        GitHubContributorsService.webPage,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              SliverToBoxAdapter(
                                child: SizedBox(height: density.sectionGap),
                              ),
                              ..._contributorSlivers(context, snapshot),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ContributorRow extends StatelessWidget {
  const _ContributorRow({
    required this.contributor,
    required this.isFirst,
    required this.isLast,
    required this.onTap,
  });

  static const avatarSize = TpTokens.space6 + TpTokens.space2;
  final GitHubContributor contributor;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final density = context.tpDensity;
    const radius = Radius.circular(TpTokens.radiusM);
    final decodePx = (avatarSize * MediaQuery.devicePixelRatioOf(context)).round().clamp(48, 256);
    final placeholder = ColoredBox(
      color: colors.surfaceSubtle,
      child: Icon(
        TpIcons.profile,
        color: colors.textMuted,
        size: TpTokens.iconM,
      ),
    );
    final avatarUrl = contributor.avatarUrl;
    return TpRipple(
      onTap: onTap,
      pressedScale: 1,
      rippleAlpha: 0.08,
      borderRadius: BorderRadius.vertical(
        top: isFirst ? radius : Radius.zero,
        bottom: isLast ? radius : Radius.zero,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: density.cardPaddingHorizontal,
          vertical: TpTokens.space2,
        ),
        child: Row(
          children: [
            ExcludeSemantics(
              child: SizedBox.square(
                dimension: avatarSize,
                child: ClipOval(
                  child: avatarUrl == null
                      ? placeholder
                      : Image.network(
                          avatarUrl.toString(),
                          fit: BoxFit.cover,
                          cacheWidth: decodePx,
                          cacheHeight: decodePx,
                          frameBuilder: (_, child, frame, synchronous) =>
                              synchronous || frame != null ? child : placeholder,
                          errorBuilder: (_, error, stackTrace) => placeholder,
                        ),
                ),
              ),
            ),
            const SizedBox(width: TpTokens.space3),
            Expanded(
              child: Text(
                contributor.login,
                style: TpTypography.itemTitle(colors),
              ),
            ),
            const SizedBox(width: TpTokens.space2),
            const _ExternalLinkIcon(),
          ],
        ),
      ),
    );
  }
}

class _ExternalLinkIcon extends StatelessWidget {
  const _ExternalLinkIcon();

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Icon(
        TpIcons.externalLink,
        size: TpTokens.iconS,
        color: context.tpColors.textMuted,
      ),
    );
  }
}
