import 'package:flutter/material.dart';

import '../../components/tp_bottom_nav_bar.dart';
import 'app_destination.dart';

/// AppShell adapter backed directly by PieUI's [TpBottomNavBar].
class TgBottomNavBar extends StatelessWidget {
  const TgBottomNavBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final List<AppDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  static const double barHeight = TpBottomNavBar.barHeight;
  static const double margin = TpBottomNavBar.margin;
  static const double maxWidth = TpBottomNavBar.maxWidth;

  @override
  Widget build(BuildContext context) {
    return TpBottomNavBar(
      selectedIndex: selectedIndex,
      onSelected: onDestinationSelected,
      destinations: <TpNavDestination>[
        for (final AppDestination d in destinations)
          TpNavDestination(
            icon: d.icon,
            activeIcon: d.selectedIcon,
            label: d.label,
            shortLabel: d.shortLabel,
          ),
      ],
    );
  }
}
