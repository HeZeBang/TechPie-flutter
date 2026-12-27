import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'adaptive_navigation_scaffold.dart';
import 'blurred_app_bar.dart';
import 'ios/ios_native_navigation_bar.dart';

PreferredSizeWidget elrcRecordingsToolbar(
  BuildContext context, {
  required String title,
  required bool ready,
  required bool busy,
  required VoidCallback onStudy,
  required VoidCallback onHistory,
  required VoidCallback onSettings,
  required VoidCallback? onRefresh,
}) {
  final actions = {
    if (ready) ...{
      'study': (label: '检索学习资料', icon: TpIcons.search, symbol: 'magnifyingglass', run: onStudy),
      'history': (
        label: '观看历史',
        icon: TpIcons.clock,
        symbol: 'clock.arrow.circlepath',
        run: onHistory
      ),
      'settings': (label: '录播设置', icon: TpIcons.settings, symbol: 'gearshape', run: onSettings),
    },
    if (onRefresh != null)
      'refresh': (label: '刷新', icon: TpIcons.refresh, symbol: 'arrow.clockwise', run: onRefresh),
  };
  void select(String id) {
    if (!busy && context.mounted) actions[id]?.run();
  }

  final width = MediaQuery.sizeOf(context).width - MediaQuery.paddingOf(context).horizontal;
  // iOS caps each side at 40% of the viewport. Keep only search and More
  // visible, moving search into the menu too on very narrow surfaces.
  final direct = ready && width < 260 ? 0 : 1;
  return AdaptiveNavigationScaffold.adaptiveBar(
    ios: () => IosNativeNavigationBar(
      title: title,
      leadingItems: const [
        IosNativeNavigationBarItem(id: 'back', sfSymbol: 'chevron.left', accessibilityLabel: '返回'),
      ],
      trailingItems: [
        for (final item in actions.entries.take(direct))
          IosNativeNavigationBarItem(
            id: item.key,
            sfSymbol: item.value.symbol,
            accessibilityLabel: item.value.label,
            enabled: !busy,
          ),
        if (ready)
          IosNativeNavigationBarItem(
            id: 'more',
            sfSymbol: 'ellipsis',
            accessibilityLabel: '更多操作',
            enabled: !busy,
            menuItems: [
              for (final item in actions.entries.skip(direct))
                IosNativeNavigationBarMenuItem(
                  value: item.key,
                  title: item.value.label,
                  sfSymbol: item.value.symbol,
                ),
            ],
          ),
      ],
      onItemPressed: (id) {
        if (id == 'back') {
          unawaited(Navigator.of(context).maybePop());
        } else {
          select(id);
        }
      },
      onMenuSelected: (_, value) => select(value),
    ),
    material: () {
      final count = width < 400 ? direct : actions.length;
      return BlurredAppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          for (final action in actions.values.take(count))
            IconButton(
              tooltip: action.label,
              icon: Icon(action.icon),
              onPressed: busy ? null : action.run,
            ),
          if (actions.length > count)
            PopupMenuButton<String>(
              tooltip: '更多操作',
              icon: const Icon(TpIcons.more),
              enabled: !busy,
              onSelected: select,
              itemBuilder: (_) => [
                for (final item in actions.entries.skip(count))
                  PopupMenuItem(value: item.key, child: Text(item.value.label)),
              ],
            ),
        ],
      );
    },
  );
}
