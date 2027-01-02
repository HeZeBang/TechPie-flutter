part of 'home_page.dart';

extension _HomePaymentAndShortcuts on _HomePageState {
  Widget _buildCampusCardStrip(
    CampusCardService campusCard,
    StorageService storage, {
    required bool expandedCard,
  }) {
    return ListenableBuilder(
      listenable: campusCard,
      builder: (context, _) {
        final balance = campusCard.cachedBalance;
        final balanceText = balance == null ? null : '¥ ${balance.toYuanFixed()}';
        const id = HomeWidgetId.campusCard;
        final status = _homeRefresh.statusOf(id);
        final isInitialLoading = campusCard.configured &&
            balance == null &&
            (status == HomeRefreshStatus.idle ||
                status == HomeRefreshStatus.loading);
        return TpCampusCardStrip(
          configured: campusCard.configured,
          loading: isInitialLoading,
          balanceText: balanceText,
          balanceStatus: switch (status) {
            HomeRefreshStatus.idle => null,
            HomeRefreshStatus.loading => null,
            HomeRefreshStatus.succeeded => '暂无余额',
            HomeRefreshStatus.failed => '余额暂不可用',
          },
          onRetryBalance: status == HomeRefreshStatus.failed ? () => _retryHomeWidget(id) : null,
          hideBalance: storage.hideCampusCardBalance,
          onToggleHideBalance: () {
            unawaited(AppHaptics.play(AppHaptics.selection));
            unawaited(
              storage.setHideCampusCardBalance(!storage.hideCampusCardBalance),
            );
            _onAuthChanged();
          },
          expandedCard: expandedCard,
          onOpenPayCode: () {
            unawaited(AppHaptics.play(AppHaptics.lightImpact));
            unawaited(
              pushAdaptivePage<void>(
                context,
                builder: (_) => const CampusCardPage(
                  entry: CampusCardEntry.paymentCode,
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildQuickActions(HomeWidgetSize size) {
    final storage = ServiceProvider.of(context).storageService;
    return TpCard(
      key: const ValueKey('home.quick-actions'),
      title: '快捷功能',
      trailing: TpButton(
        key: const ValueKey('home.quick-actions-all'),
        label: '全部服务',
        variant: TpButtonVariant.text,
        size: TpButtonSize.small,
        onPressed: () => unawaited(_openMoreCampusServices(storage)),
      ),
      child: AppCard(
        features: homeQuickFeatures(storage.pinnedQuickFeatureIds),
        maxItems: switch (size) {
          HomeWidgetSize.small => 2,
          HomeWidgetSize.medium => 3,
          HomeWidgetSize.large => null,
        },
        onFeatureTap: (feature) => unawaited(openCampusFeature(context, feature)),
      ),
    );
  }
}
