import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/github_contributors_service.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/design_system/design_system.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';

class ContributorsPage extends StatefulWidget {
  const ContributorsPage({
    super.key,
    this.service = const GitHubContributorsService(),
  });

  final GitHubContributorsService service;

  @override
  State<ContributorsPage> createState() => _ContributorsPageState();
}

class _ContributorsPageState extends State<ContributorsPage> {
  late Future<List<GitHubContributor>> _contributors;

  @override
  void initState() {
    super.initState();
    _contributors = widget.service.fetch();
  }

  void _retry() {
    final request = widget.service.fetch();
    setState(() {
      _contributors = request;
    });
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
        ios: () => const IosNativeNavigationBar(
          title: '贡献者',
          largeTitleMode: true,
        ),
        material: () => const BlurredAppBar(title: Text('贡献者')),
      ),
      body: ColoredBox(
        color: colors.canvas,
        child: SafeArea(
          top: false,
          bottom: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: TpTokens.singleColumnMaxWidth,
              child: FutureBuilder<List<GitHubContributor>>(
                future: _contributors,
                builder: (context, snapshot) {
                  final contributors = snapshot.data ?? const [];
                  final Widget? status;
                  if (snapshot.connectionState != ConnectionState.done) {
                    status = const TpSkeletonList(
                      lineCount: 1,
                      showLeadingAvatar: true,
                    );
                  } else if (snapshot.hasError) {
                    status = TpStateCard.error(
                      title: '暂时无法加载贡献者',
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
                      density.pageHorizontalPadding,
                      AdaptiveNavigationScaffold.contentTopInsetOf(
                        context,
                        extra: TpTokens.space4,
                      ),
                      density.pageHorizontalPadding,
                      AppShellMetrics.bottomContentPaddingOf(context),
                    ),
                    separatorBuilder: (_, index) => SizedBox(height: density.sectionGap),
                    itemCount: 1 + (status == null ? contributors.length : 1),
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return TpCard(
                          child: TpListRow(
                            title: '在 GitHub 查看',
                            icon: TpIcons.externalLink,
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
              ),
            ),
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
                      excludeFromSemantics: true,
                      frameBuilder: (_, child, frame, wasSynchronouslyLoaded) =>
                          frame == null ? placeholder : child,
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
