import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../services/github_contributors_service.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/design_system/design_system.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';

class ContributorsPage extends StatefulWidget {
  const ContributorsPage({super.key, this.service});

  final GitHubContributorsService? service;

  @override
  State<ContributorsPage> createState() => _ContributorsPageState();
}

class _ContributorsPageState extends State<ContributorsPage> {
  http.Client? _ownedClient;
  late GitHubContributorsService _service;
  late Future<List<GitHubContributor>> _contributors;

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
          onItemPressed: (id) {
            if (id == 'back') unawaited(maybePopAdaptivePage<void>(context));
          },
        ),
        material: () => const BlurredAppBar(title: Text('贡献者')),
      ),
      body: ColoredBox(
        color: colors.canvas,
        child: SafeArea(
          top: false,
          bottom: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final horizontalPadding = math.max(
                density.pageHorizontalPadding,
                (constraints.maxWidth - TpTokens.singleColumnMaxWidth) / 2,
              );
              return FutureBuilder<List<GitHubContributor>>(
                future: _contributors,
                builder: (context, snapshot) {
                  final contributors = snapshot.data ?? const [];
                  final Widget? status;
                  if (snapshot.connectionState != ConnectionState.done) {
                    status = const TpSkeletonList(
                      lineCount: 0,
                      showLeadingAvatar: true,
                    );
                  } else if (snapshot.hasError) {
                    status = TpStateCard.error(
                      title: '暂时无法加载贡献者',
                      message: _errorMessage(snapshot.error),
                      onPrimaryAction: _retry,
                    );
                  } else if (contributors.isEmpty) {
                    status = const TpStateCard.empty(title: '暂无贡献者');
                  } else {
                    status = null;
                  }
                  return ListView.separated(
                    primary: AdaptiveNavigationScaffold.coordinatesPrimaryScroll() ? true : null,
                    padding: EdgeInsets.fromLTRB(
                      horizontalPadding,
                      AdaptiveNavigationScaffold.contentTopInsetOf(
                        context,
                        extra: TpTokens.space4,
                      ),
                      horizontalPadding,
                      AppShellMetrics.bottomContentPaddingOf(context),
                    ),
                    separatorBuilder: (_, index) => SizedBox(height: density.sectionGap),
                    itemCount: 1 + (status == null ? contributors.length : 1),
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return TpCard(
                          child: TpListRow(
                            title: '在 GitHub 查看',
                            icon: TpIcons.gitBranch,
                            trailing: Icon(
                              TpIcons.externalLink,
                              size: TpTokens.iconS,
                              color: colors.textMuted,
                            ),
                            onTap: () => unawaited(
                              _openGitHub(GitHubContributorsService.webPage),
                            ),
                          ),
                        );
                      }
                      if (status != null) return status;
                      final contributor = contributors[index - 1];
                      return _ContributorRow(
                        contributor: contributor,
                        onTap: () => unawaited(
                          _openGitHub(contributor.profileUrl),
                        ),
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ContributorRow extends StatelessWidget {
  const _ContributorRow({required this.contributor, required this.onTap});

  final GitHubContributor contributor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final density = context.tpDensity;
    const avatarSize = TpTokens.space6 + TpTokens.space1;
    final decodePx = (avatarSize * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(48, 256);
    final placeholder = ColoredBox(
      color: colors.surfaceSubtle,
      child: Icon(
        TpIcons.profile,
        color: colors.textMuted,
        size: TpTokens.iconM,
      ),
    );
    final avatarUrl = contributor.avatarUrl;
    return TpCard(
      onTap: onTap,
      padding: EdgeInsets.symmetric(
        horizontal: density.cardPaddingHorizontal,
        vertical: TpTokens.space2,
      ),
      child: Row(
        children: [
          SizedBox.square(
            dimension: avatarSize,
            child: ClipOval(
              child: avatarUrl == null
                  ? placeholder
                  : Image.network(
                      avatarUrl.toString(),
                      fit: BoxFit.cover,
                      cacheWidth: decodePx,
                      cacheHeight: decodePx,
                      excludeFromSemantics: true,
                      frameBuilder: (_, child, frame, wasSynchronouslyLoaded) =>
                          wasSynchronouslyLoaded || frame != null
                              ? child
                              : placeholder,
                      errorBuilder: (_, error, stackTrace) => placeholder,
                    ),
            ),
          ),
          const SizedBox(width: TpTokens.space3),
          Expanded(
            child: Text(
              contributor.login,
              style: TpTypography.itemTitle(colors),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: TpTokens.space2),
          Icon(
            TpIcons.externalLink,
            size: TpTokens.iconS,
            color: colors.textMuted,
          ),
        ],
      ),
    );
  }
}
