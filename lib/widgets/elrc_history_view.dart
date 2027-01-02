import 'dart:async';

import 'package:flutter/material.dart';

import '../components/components.dart';
import '../pages/elrc_recordings_page.dart';
import '../services/elrc_history.dart';
import '../services/service_provider.dart';
import '../theme/theme.dart';
import 'adaptive_navigation_scaffold.dart';
import 'adaptive_page_navigation.dart';
import 'blurred_app_bar.dart';
import 'design_system/tp_list_row.dart';
import 'design_system/tp_tap_surface.dart';
import 'ios/ios_native_navigation_bar.dart';

class ElrcContinueBanner extends StatelessWidget {
  const ElrcContinueBanner({super.key});
  @override
  Widget build(BuildContext context) {
    final services = ServiceProvider.of(context);
    final auth = services.authService;
    final campus = services.thirdPartyAuthService;
    return ListenableBuilder(
      listenable: Listenable.merge([auth, campus]),
      builder: (context, child) {
        final user = auth.session?.userId;
        if (!auth.isLoggedIn || user == null) return const SizedBox.shrink();
        final key = elrcAccount(user, campus.idsAccount?.account);
        return FutureBuilder<ElrcHistory>(
          key: ValueKey(key),
          future: ElrcHistory.open(key),
          builder: (context, snapshot) {
            final history = snapshot.data;
            if (history == null) return const SizedBox.shrink();
            return ListenableBuilder(
              listenable: history,
              builder: (context, child) {
                final w = history.interrupted;
                if (w == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: TpTokens.space3),
                  child: TpDismissible(
                    itemKey: w.id,
                    borderRadius: BorderRadius.circular(TpTokens.radiusM),
                    label: '关闭续播提醒',
                    startAction: const TpSwipeAction(icon: TpIcons.close, label: '关闭续播提醒'),
                    endAction: const TpSwipeAction(icon: TpIcons.close, label: '关闭续播提醒'),
                    onStartSwipe: history.dismiss,
                    key: ValueKey(w.id),
                    onDismissed: history.dismiss,
                    child: TpCard(
                      padding: EdgeInsets.zero,
                      child: TpListRow(
                        title: '继续观看 · ${w.name}',
                        subtitle: '${w.title}  ·  停在 ${elrcTime(w.position)}',
                        icon: TpIcons.play,
                        trailing: TpIconButton(
                          tooltip: '关闭续播提醒',
                          onPressed: history.dismiss,
                          icon: TpIcons.close,
                          iconSize: TpTokens.iconS,
                        ),
                        onTap: () async {
                          await pushAdaptivePage<void>(
                            context,
                            builder: (_) => ElrcRecordingsPage(resume: w, resumeAccount: key),
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class ElrcHistoryView extends StatelessWidget {
  const ElrcHistoryView({super.key, required this.history, required this.allowed});
  final ElrcHistory history;
  final Set<String> allowed;
  Future<void> _delete(BuildContext context, [ElrcWatch? watch]) async {
    final ok = await TpDialog.show<bool>(
      context: context,
      title: watch == null ? '清空全部观看历史？' : '删除该观看记录？',
      message: '本机的进度和已看区间将一并清除，收藏、书签和学习资料会保留。',
      scrollable: true,
      actions: const [
        TpDialogAction(label: '取消'),
        TpDialogAction(label: '删除', destructive: true, result: true),
      ],
    );
    if (ok == true) history.remove(watch?.id);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return ListenableBuilder(
      listenable: history,
      builder: (context, _) {
        final groups = <String, List<ElrcWatch>>{};
        var total = 0, completed = 0;
        final items = history.items;
        for (final w in items) {
          (groups[w.course] ??= []).add(w);
          total += w.elapsed;
          if (w.completed) completed++;
        }
        final byCourse = groups.values.toList();
        return AdaptiveNavigationScaffold(
          extendBodyBehindAppBar: AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
          backgroundColor: colors.canvas,
          appBar: _libraryBar(
            context,
            '观看历史',
            clear: groups.isEmpty ? null : () => unawaited(_delete(context)),
          ),
          body: SafeArea(
            top: false,
            child: TpPageBody(
              child: Builder(
                builder: (context) => ListView.separated(
                  padding: const EdgeInsets.all(TpTokens.space4).copyWith(
                    top: AdaptiveNavigationScaffold.contentTopInsetOf(
                      context,
                      extra: TpTokens.space4,
                    ),
                  ),
                  itemCount: groups.isEmpty ? 2 : byCourse.length + 1,
                  separatorBuilder: (_, __) => const SizedBox(height: TpTokens.space3),
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return TpCard(
                        padding: context.tpDensity.cardPadding,
                        child: Row(
                          children: [
                            _stat(colors, elrcTime(total), '实际学习', colors.brandInk),
                            const SizedBox(
                              height: 36,
                              child: TpDivider.vertical(width: TpTokens.space4),
                            ),
                            _stat(colors, '${items.length} 节', '已看课次', colors.textPrimary),
                            const SizedBox(
                              height: 36,
                              child: TpDivider.vertical(width: TpTokens.space4),
                            ),
                            _stat(colors, '$completed 节', '已播完', colors.successGreen),
                          ],
                        ),
                      );
                    }
                    if (groups.isEmpty) {
                      return const TpStateCard.empty(title: '还没有观看记录', icon: TpIcons.clock);
                    }
                    final rows = byCourse[index - 1];
                    final available = allowed.contains(rows.first.course);
                    final time = rows.fold<int>(0, (t, w) => t + w.elapsed);
                    return TpCard(
                      title: rows.first.name,
                      trailing: ConstrainedBox(
                        constraints:
                            BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .42),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '累计 ${elrcTime(time)}',
                            style: TpTypography.cardMeta(colors),
                          ),
                        ),
                      ),
                      child: Column(
                        children: [
                          for (final w in rows) ...[
                            const TpDivider(height: 1),
                            _watchRow(context, w, available),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _stat(TpColors colors, String value, String label, Color ink) => Expanded(
        child: Column(
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: TpTypography.numericDisplay(colors).copyWith(fontSize: 17, color: ink),
              ),
            ),
            const SizedBox(height: TpTokens.space1),
            Text(label, style: TpTypography.cardMeta(colors), textAlign: TextAlign.center),
          ],
        ),
      );

  Widget _watchRow(BuildContext context, ElrcWatch w, bool available) {
    final colors = context.tpColors;
    final d = DateTime.fromMillisecondsSinceEpoch(w.at);
    final stamp =
        '${d.year}/${d.month}/${d.day} ${d.hour.toString().padLeft(2, "0")}:${d.minute.toString().padLeft(2, "0")}';
    final time = w.completed ? '已播完' : '停在 ${elrcTime(w.position)}';
    final viewed =
        '已看 ${(w.progress * 100).round()}% · ${elrcTime(w.covered)} / ${elrcTime(w.duration)}';
    final number = history.numberOf(w);
    return TpTapSurface(
      onTap: available ? () => Navigator.pop(context, w) : null,
      child: Padding(
        padding: context.tpDensity.cardPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: TpTokens.space2,
                    runSpacing: TpTokens.space1,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        [if (number != null) '第 $number 讲', w.title].join(' · '),
                        style: TpTypography.itemTitle(colors)
                            .copyWith(fontFeatures: TpTypography.tabularFigures),
                      ),
                      Semantics(
                        label: time,
                        excludeSemantics: true,
                        child: TpBadge(
                          label: time,
                          tone: w.completed ? TpBadgeTone.success : TpBadgeTone.brand,
                          icon: w.completed ? TpIcons.check : TpIcons.clock,
                        ),
                      ),
                      if (!available)
                        const TpBadge(label: '课程已不可用', icon: TpIcons.lock, tone: TpBadgeTone.muted),
                    ],
                  ),
                ),
                TpIconButton(
                  tooltip: '删除记录',
                  onPressed: () => _delete(context, w),
                  icon: TpIcons.close,
                  color: colors.textMuted,
                  iconSize: TpTokens.iconS,
                ),
              ],
            ),
            const SizedBox(height: TpTokens.space2),
            Semantics(
              label: '已看区间',
              value: '${(w.progress * 100).round()}%',
              child: TpProgressBar(
                progress: w.progress,
                color: w.completed ? colors.successGreen : colors.brand,
                height: TpTokens.progressBarHeight,
              ),
            ),
            const SizedBox(height: TpTokens.space2),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: TpTokens.space2,
              runSpacing: TpTokens.space1,
              children: [
                Text(stamp, style: TpTypography.cardMeta(colors)),
                Text(viewed, style: TpTypography.cardMeta(colors)),
                Text('实际学习 ${elrcTime(w.elapsed)}', style: TpTypography.cardMeta(colors)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class ElrcFavoritesView extends StatefulWidget {
  const ElrcFavoritesView({
    super.key,
    required this.history,
    required this.allowed,
    this.summary,
  });
  final ElrcHistory history;
  final Set<String> allowed;
  final Future<String?> Function(ElrcFavorite item)? summary;

  @override
  State<ElrcFavoritesView> createState() => _ElrcFavoritesViewState();
}

class _ElrcFavoritesViewState extends State<ElrcFavoritesView> {
  late final TpFloatingSearchController _search = TpFloatingSearchController()
    ..addListener(_onSearchStateChanged);
  String _query = '';

  void _onSearchStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _search
      ..removeListener(_onSearchStateChanged)
      ..dispose();
    super.dispose();
  }

  void _setQuery(String value) {
    final normalized = value.trim().toLowerCase();
    if (normalized == _query) return;
    setState(() => _query = normalized);
  }

  final _summaries = <String, Future<String?>>{};

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final history = widget.history;
    return AdaptiveNavigationScaffold(
      extendBodyBehindAppBar: AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      backgroundColor: colors.canvas,
      appBar: _libraryBar(
        context,
        '收藏课次',
        search: _search,
        searchTooltip: '搜索收藏课次',
      ),
      body: SafeArea(
        top: false,
        child: TpFloatingSearchHost(
          controller: _search,
          hintText: '搜索课程名称或编号',
          onChanged: _setQuery,
          onClear: () => _setQuery(''),
          child: TpPageBody(
            child: ListenableBuilder(
              listenable: history,
              builder: (context, _) {
                final items = history.favorites
                    .where((entry) => '${entry.name} ${entry.code}'.toLowerCase().contains(_query))
                    .toList();
                return ListView.separated(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.all(TpTokens.space4).copyWith(
                    top: AdaptiveNavigationScaffold.contentTopInsetOf(
                      context,
                      extra: TpTokens.space4,
                    ),
                  ),
                  itemCount: items.isEmpty ? 2 : items.length + 1,
                  separatorBuilder: (_, __) => const SizedBox(height: TpTokens.space3),
                  itemBuilder: (context, i) {
                    if (i == 0) {
                      return TpFloatingSearchInline(
                        controller: _search,
                        hintText: '搜索课程名称或编号',
                        onChanged: _setQuery,
                        onClear: () => _setQuery(''),
                      );
                    }
                  if (items.isEmpty) {
                    return TpStateCard.empty(
                      icon: TpIcons.star,
                      title: _query.isEmpty ? '暂未收藏单节课' : '没有匹配的收藏课次',
                      message: _query.isEmpty ? '在课程列表中向右滑动课次，或右键点击课次即可收藏。' : null,
                    );
                  }
                  final item = items[i - 1];
                  final available = widget.allowed.contains(item.course);
                  final w = history.lookup(item.id);
                  final progress = w == null
                      ? '未看'
                      : w.completed
                          ? '已播完'
                          : '已看 ${(w.progress * 100).round()}% · 停在 ${elrcTime(w.position)}';
                  return TpCard(
                    key: ValueKey(item.id),
                    onTap: available ? () => Navigator.pop(context, item) : null,
                    enablePressScale: !MediaQuery.disableAnimationsOf(context),
                    padding: context.tpDensity.cardPadding,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: TpTokens.space2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  TpBadge(label: item.name),
                                  Text(item.code, style: TpTypography.cardMeta(colors)),
                                ],
                              ),
                            ),
                            TpButton(
                              variant: TpButtonVariant.text,
                              size: TpButtonSize.small,
                              onPressed: () => history.removeFavorite(item.id),
                              label: '取消收藏',
                            ),
                          ],
                        ),
                        Text(
                          '第 ${history.numberOf(item)} 讲 · ${item.title}',
                          style: TpTypography.itemTitle(colors)
                              .copyWith(fontFeatures: TpTypography.tabularFigures),
                        ),
                        const SizedBox(height: TpTokens.space2),
                        Row(
                          children: [
                            if (available) ...[
                              Icon(TpIcons.play, color: colors.brandInk, size: TpTokens.iconXs),
                              const SizedBox(width: TpTokens.space1),
                            ],
                            Expanded(
                              child: Text(
                                available ? progress : '课程已不可用',
                                style: TpTypography.cardMeta(colors),
                              ),
                            ),
                          ],
                        ),
                        if (available && widget.summary != null)
                          FutureBuilder<String?>(
                            future: _summaries.putIfAbsent(item.id, () => widget.summary!(item)),
                            builder: (context, snapshot) {
                              final text = snapshot.data?.trim();
                              if (text == null || text.isEmpty) return const SizedBox.shrink();
                              return Padding(
                                padding: const EdgeInsets.only(top: TpTokens.space2),
                                child: Text(
                                  text,
                                  style: TpTypography.itemMeta(colors).copyWith(
                                    height: 1.55,
                                    color: colors.textSecondary,
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  );
                },
              );
              },
            ),
          ),
        ),
      ),
    );
  }
}

PreferredSizeWidget _libraryBar(
  BuildContext context,
  String title, {
  VoidCallback? clear,
  TpFloatingSearchController? search,
  String searchTooltip = '搜索',
}) =>
    AdaptiveNavigationScaffold.adaptiveBar(
      ios: () => IosNativeNavigationBar(
        title: title,
        leadingItems: const [
          IosNativeNavigationBarItem(
            id: 'back',
            sfSymbol: 'chevron.left',
            accessibilityLabel: '返回',
          ),
        ],
        trailingItems: [
          if (search != null)
            IosNativeNavigationBarItem(
              id: 'search',
              sfSymbol: 'magnifyingglass',
              accessibilityLabel: searchTooltip,
              hidden: !search.showAppBarAction,
            ),
          if (clear != null)
            const IosNativeNavigationBarItem(
              id: 'clear',
              sfSymbol: 'trash',
              accessibilityLabel: '清空观看历史',
            ),
        ],
        onItemPressed: (id) {
          if (id == 'back') unawaited(Navigator.of(context).maybePop());
          if (id == 'search') search?.openFloating();
          if (id == 'clear') clear?.call();
        },
      ),
      material: () => BlurredAppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (search != null)
            TpFloatingSearchAction(
              controller: search,
              tooltip: searchTooltip,
            ),
          if (clear != null)
            TpIconButton(tooltip: '清空观看历史', onPressed: clear, icon: TpIcons.delete),
        ],
      ),
    );
