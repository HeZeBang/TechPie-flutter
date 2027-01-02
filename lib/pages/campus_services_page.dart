import 'dart:async';

import 'package:flutter/material.dart';

import '../components/components.dart';
import '../models/feature.dart';
import '../models/quick_shortcuts.dart';
import '../services/service_provider.dart';
import '../services/storage_service.dart';
import '../theme/theme.dart';
import '../utils/haptics.dart';
import '../widgets/adaptive_checkbox.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import 'campus_feature_navigation.dart';

class CampusServicesPage extends StatefulWidget {
  const CampusServicesPage({
    super.key,
    this.storage,
    this.isRootDestination = false,
  });

  final StorageService? storage;
  final bool isRootDestination;

  @override
  State<CampusServicesPage> createState() => _CampusServicesPageState();
}

class _CampusServicesPageState extends State<CampusServicesPage> {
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

  void _clear() {
    _search.clear();
    setState(() => _query = '');
  }

  StorageService _resolveStorage(BuildContext context) =>
      widget.storage ?? ServiceProvider.of(context).storageService;

  void _openShortcutEditor(BuildContext context) {
    final storage = _resolveStorage(context);
    unawaited(
      pushAdaptivePage<void>(
        context,
        builder: (_) => HomeShortcutEditorPage(storage: storage),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final query = _query.trim().toLowerCase();
    final compactQuery = query.replaceAll(RegExp(r"[\s'\u2019\u3000]+"), '');
    final results = featureEntries
        .where(
          (f) => [f.description, f.subtitle, ...f.keywords].any((text) {
            final lower = text.toLowerCase();
            return lower.contains(query) ||
                (compactQuery.isNotEmpty &&
                    lower
                        .replaceAll(RegExp(r"[\s'\u2019\u3000]+"), '')
                        .contains(compactQuery));
          }),
        )
        .toList();

    final nonRootBar = widget.isRootDestination
        ? null
        : AdaptiveNavigationScaffold.adaptiveBar(
            ios: () => IosNativeNavigationBar(
              title: '校园服务中心',
              leadingItems: const [
                IosNativeNavigationBarItem(
                  id: 'back',
                  title: '首页',
                  sfSymbol: 'chevron.left',
                  accessibilityLabel: '返回首页',
                  placementGroup: 'leading-main',
                ),
              ],
              trailingItems: [
                IosNativeNavigationBarItem(
                  id: 'search',
                  sfSymbol: 'magnifyingglass',
                  accessibilityLabel: '搜索服务',
                  hidden: !_search.showAppBarAction,
                  placementGroup: 'trailing-main',
                ),
                const IosNativeNavigationBarItem(
                  id: 'shortcuts',
                  sfSymbol: 'slider.horizontal.3',
                  accessibilityLabel: '编辑首页快捷',
                  placementGroup: 'trailing-main',
                ),
              ],
              onItemPressed: (id) {
                if (id == 'back') {
                  unawaited(maybePopAdaptivePage<void>(context));
                } else if (id == 'search') {
                  _search.openFloating();
                } else if (id == 'shortcuts') {
                  _openShortcutEditor(context);
                }
              },
            ),
            material: () => BlurredAppBar(
              title: const Text('校园服务中心'),
              actions: [
                TpFloatingSearchAction(
                  controller: _search,
                  tooltip: '搜索服务',
                ),
                TpIconButton(
                  tooltip: '编辑首页快捷',
                  icon: TpIcons.sliders,
                  onPressed: () => _openShortcutEditor(context),
                ),
              ],
            ),
          );

    final topInset = widget.isRootDestination
        ? 0.0
        : AdaptiveNavigationScaffold.contentTopInsetOf(context);

    return AdaptiveNavigationScaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar: !widget.isRootDestination &&
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: nonRootBar,
      body: SafeArea(
        top: widget.isRootDestination,
        bottom: false,
        child: TpPageBody(
          maxWidth: 1120,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final gutter = constraints.maxWidth < 600
                  ? TpTokens.space4
                  : TpTokens.space5;
              final columns = constraints.maxWidth < 600
                  ? 1
                  : constraints.maxWidth < 960
                      ? 2
                      : 3;
              final width = (constraints.maxWidth -
                      2 * gutter -
                      (columns - 1) * TpTokens.space3) /
                  columns;
              final visibleCategories = [
                for (final category in CampusServiceCategory.values)
                  if (results.any((f) => f.category == category)) category,
              ];
              final listTopPadding = (widget.isRootDestination
                      ? TpTokens.space2
                      : topInset + TpTokens.space2) +
                  TpFloatingSearchHost.floatingClearance;
              final listView = ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  listTopPadding,
                  gutter,
                  AppShellMetrics.bottomContentPaddingOf(context),
                ),
                children: [
                  if (results.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: TpTokens.space4),
                      child: TpStateCard.empty(
                        icon: TpIcons.search,
                        title: '没有找到相关服务',
                        message: '尝试更换关键词或拼音，或清除搜索查看全部校园服务。',
                        primaryActionLabel: '清除搜索',
                        primaryActionIcon: TpIcons.close,
                        primaryActionSfSymbol: 'xmark.circle',
                        onPrimaryAction: _clear,
                      ),
                    ),
                  for (var ci = 0; ci < visibleCategories.length; ci++) ...[
                    Padding(
                      padding: EdgeInsets.only(
                        top: ci == 0 ? TpTokens.space2 : TpTokens.space5,
                        bottom: TpTokens.space2,
                      ),
                      child: Row(
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              visibleCategories[ci].label,
                              style: TpTypography.cardTitle(colors),
                            ),
                          ),
                          const SizedBox(width: TpTokens.space2),
                          TpBadge(
                            label:
                                '${results.where((f) => f.category == visibleCategories[ci]).length}',
                            tone: TpBadgeTone.muted,
                          ),
                        ],
                      ),
                    ),
                    Wrap(
                      spacing: TpTokens.space3,
                      runSpacing: TpTokens.space3,
                      children: [
                        for (final f in results
                            .where((f) => f.category == visibleCategories[ci]))
                          SizedBox(
                            width: width,
                            child: TpCard(
                              onTap: () => openCampusFeature(context, f),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: TpTokens.space4,
                                  vertical: TpTokens.space3,
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 38,
                                      height: 38,
                                      decoration: BoxDecoration(
                                        color: colors.brandSoft,
                                        borderRadius: BorderRadius.circular(
                                          TpTokens.radiusS,
                                        ),
                                      ),
                                      alignment: Alignment.center,
                                      child: Icon(
                                        f.icon.icon ?? TpIcons.activities,
                                        size: TpTokens.iconM,
                                        color: colors.brandInk,
                                      ),
                                      ),
                                      const SizedBox(width: TpTokens.space3),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              f.description,
                                              style:
                                                  TpTypography.itemTitle(colors),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              f.subtitle,
                                              style:
                                                  TpTypography.itemMeta(colors),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: TpTokens.space2),
                                      Icon(
                                        TpIcons.chevronRight,
                                        size: TpTokens.iconS,
                                        color: colors.textMuted,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                ],
              );

              final searchHost = TpFloatingSearchHost(
                controller: _search,
                maxWidth: 1120,
                horizontalPadding: gutter,
                topOffset: widget.isRootDestination ? 0.0 : null,
                hintText: '搜索服务（输入服务名、拼音或关键词）',
                onChanged: (text) => setState(() => _query = text),
                onClear: () => setState(() => _query = ''),
                child: listView,
              );

              if (!widget.isRootDestination) return searchHost;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      gutter,
                      constraints.maxWidth >= 600
                          ? TpTokens.space5
                          : TpTokens.space4,
                      gutter,
                      TpTokens.space2,
                    ),
                    child: TpPageHeader(
                      key: const ValueKey('campus_services.header'),
                      padding: EdgeInsets.zero,
                      subtitle: '全部校内应用与快捷入口',
                      title: '校园服务',
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: TpTokens.space2,
                        children: [
                          TpFloatingSearchAction(
                            controller: _search,
                            tooltip: '搜索服务',
                          ),
                          TpTooltip(
                            message: '编辑首页快捷',
                            child: TpButton(
                              key: const ValueKey(
                                'campus_services.edit-shortcuts',
                              ),
                              variant: TpButtonVariant.secondary,
                              size: TpButtonSize.small,
                              pill: true,
                              icon: TpIcons.sliders,
                              label: '首页快捷',
                              semanticLabel: '编辑首页快捷',
                              onPressed: () => _openShortcutEditor(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(child: searchHost),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class HomeShortcutEditorPage extends StatefulWidget {
  const HomeShortcutEditorPage({super.key, required this.storage});
  final StorageService storage;

  @override
  State<HomeShortcutEditorPage> createState() => _HomeShortcutEditorPageState();
}

class _HomeShortcutEditorPageState extends State<HomeShortcutEditorPage> {
  late final _available = {
    for (final f in featureEntries)
      if (f.id != 'campus_card') f.id: f,
  };
  late final List<String> _selected;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final saved = widget.storage.pinnedQuickFeatureIds;
    _selected = saved == null
        ? homeQuickFeatures(null).map((f) => f.id).toList()
        : pinnedShortcutIds(saved.where(_available.containsKey));
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.storage.setPinnedQuickFeatureIds(_selected);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAdaptiveFeedback(
        context: context,
        message: '快捷入口保存失败，请重试',
        style: AdaptiveFeedbackStyle.error,
      );
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _move(int index, int by) {
    unawaited(AppHaptics.play(AppHaptics.selection));
    setState(() {
      final id = _selected.removeAt(index);
      _selected.insert(index + by, id);
    });
  }

  void _resetDefaults() {
    unawaited(AppHaptics.play(AppHaptics.selection));
    setState(() {
      _selected
        ..clear()
        ..addAll(homeQuickFeatures(null).map((f) => f.id));
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return PopScope(
      canPop: !_saving,
      child: AdaptiveNavigationScaffold(
        backgroundColor: colors.canvas,
        extendBodyBehindAppBar:
            AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
        insetBodyTop: true,
        appBar: AdaptiveNavigationScaffold.adaptiveBar(
          ios: () => IosNativeNavigationBar(
            title: '编辑首页快捷',
            leadingItems: [
              IosNativeNavigationBarItem(
                id: 'cancel',
                title: '取消',
                sfSymbol: 'xmark',
                accessibilityLabel: '取消',
                enabled: !_saving,
                placementGroup: 'leading-main',
              ),
            ],
            trailingItems: [
              IosNativeNavigationBarItem(
                id: 'reset',
                title: '恢复默认',
                enabled: !_saving,
                placementGroup: 'trailing-main',
              ),
              IosNativeNavigationBarItem(
                id: 'save',
                title: '保存',
                role: IosNativeNavigationBarItemRole.done,
                enabled: !_saving,
                placementGroup: 'trailing-main',
              ),
            ],
            onItemPressed: (id) {
              if (_saving) return;
              switch (id) {
                case 'cancel':
                  Navigator.of(context).pop();
                case 'reset':
                  _resetDefaults();
                case 'save':
                  unawaited(_save());
              }
            },
          ),
          material: () => BlurredAppBar(
            leading: TpIconButton(
              tooltip: '取消',
              icon: TpIcons.close,
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
            ),
            title: const Text('编辑首页快捷'),
            actions: [
              TpButton(
                variant: TpButtonVariant.text,
                size: TpButtonSize.small,
                onPressed: _saving ? null : _resetDefaults,
                label: '恢复默认',
              ),
              TpButton(
                variant: TpButtonVariant.text,
                size: TpButtonSize.small,
                onPressed: _saving ? null : _save,
                label: '保存',
              ),
            ],
          ),
        ),
        body: TpPageBody(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              TpTokens.space4,
              TpTokens.space4,
              TpTokens.space4,
              AppShellMetrics.bottomContentPaddingOf(context),
            ),
            children: [
              TpCard(
                leadingIcon: TpIcons.sliders,
                title: '已选 ${_selected.length}/$maxPinnedQuickFeatures',
                child: Column(
                  children: [
                    for (var i = 0; i < _selected.length; i++)
                      TpCell(
                        key: ValueKey('pin-${_selected[i]}'),
                        icon: _available[_selected[i]]!.icon.icon ??
                            TpIcons.activities,
                        iconColor: colors.brandInk,
                        title: _available[_selected[i]]!.description,
                        subtitle: _available[_selected[i]]!.subtitle,
                        subtitleMaxLines: 1,
                        showDivider: i < _selected.length - 1,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: TpTokens.space1,
                          children: [
                            TpIconButton(
                              tooltip: '上移',
                              size: 36,
                              iconSize: TpTokens.iconS + 2,
                              onPressed: i == 0 || _saving
                                  ? null
                                  : () => _move(i, -1),
                              icon: TpIcons.arrowUp,
                            ),
                            TpIconButton(
                              tooltip: '下移',
                              size: 36,
                              iconSize: TpTokens.iconS + 2,
                              onPressed:
                                  i == _selected.length - 1 || _saving
                                      ? null
                                      : () => _move(i, 1),
                              icon: TpIcons.arrowDown,
                            ),
                          ],
                        ),
                      ),
                    if (_selected.length < maxPinnedQuickFeatures)
                      Padding(
                        padding: const EdgeInsets.all(TpTokens.space3),
                        child: Text(
                          '首页的空位会按默认顺序补齐。',
                          style: TpTypography.itemMeta(colors),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: TpTokens.space4),
              TpCard(
                leadingIcon: TpIcons.activities,
                title: '选择服务',
                child: Column(
                  children: [
                    for (var i = 0; i < _available.length; i++)
                      Builder(
                        builder: (context) {
                          final f = _available.values.elementAt(i);
                          final disabled = _saving ||
                              (!_selected.contains(f.id) &&
                                  _selected.length == maxPinnedQuickFeatures);
                          return AdaptiveCheckboxRow(
                            title: f.description,
                            subtitle: f.subtitle,
                            trailing: Icon(
                              f.icon.icon ?? TpIcons.activities,
                              color: colors.brandInk,
                            ),
                            showDivider: i < _available.length - 1,
                            value: _selected.contains(f.id),
                            onChanged: disabled
                                ? null
                                : (checked) {
                                    unawaited(
                                      AppHaptics.play(AppHaptics.selection),
                                    );
                                    setState(() {
                                      if (checked == true) {
                                        _selected.add(f.id);
                                      } else {
                                        _selected.remove(f.id);
                                      }
                                    });
                                  },
                          );
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
