import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../components/tp_divider.dart';
import '../../../components/tp_icon_button.dart';
import '../../../models/feature.dart';
import '../../../theme/theme.dart';
import '../app_destination.dart';
import 'desktop_sidebar.dart';
import 'desktop_sidebar_tokens.dart';

/// Presents a destination's contextual content beside its main view.
class DesktopInspectorController extends ChangeNotifier {
  String? _title;
  WidgetBuilder? _builder;
  Listenable? _owner;
  bool Function()? _isCurrent;

  void show({
    required String title,
    required WidgetBuilder builder,
    required Listenable owner,
    required bool Function() isCurrent,
  }) {
    if (!isCurrent()) return;
    _clear();
    _title = title;
    _builder = builder;
    _owner = owner..addListener(_checkOwner);
    _isCurrent = isCurrent;
    notifyListeners();
  }

  void _checkOwner() {
    if (_isCurrent?.call() == false) close();
  }

  void _clear() {
    _owner?.removeListener(_checkOwner);
    _owner = null;
    _isCurrent = null;
    _title = null;
    _builder = null;
  }

  void close() {
    if (_builder == null) return;
    _clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }
}

class DesktopInspectorScope extends InheritedWidget {
  const DesktopInspectorScope({
    super.key,
    required this.controller,
    required this.canShowInline,
    required super.child,
  });

  final DesktopInspectorController controller;
  final bool canShowInline;

  static DesktopInspectorController? maybeOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<DesktopInspectorScope>();
    return scope?.canShowInline == true ? scope?.controller : null;
  }

  @override
  bool updateShouldNotify(DesktopInspectorScope oldWidget) =>
      canShowInline != oldWidget.canShowInline || controller != oldWidget.controller;
}

class DesktopShell extends StatefulWidget {
  final List<AppDestination> destinations;
  final int selectedIndex;
  final bool sidebarCollapsed;
  final bool showToggleButton;
  final Map<int, SidebarBadgeData> badges;
  final ValueChanged<int> onDestinationSelected;
  final VoidCallback onToggleSidebarCollapsed;
  final VoidCallback? onOpenCommandPalette;
  final VoidCallback? onBrandTap;
  final DesktopSidebarAccountSummary? accountSummary;
  final int? accountDestinationIndex;
  final VoidCallback? onOpenAccount;
  final List<Feature> pinnedFeatures;
  final ValueChanged<Feature>? onPinnedFeatureSelected;
  final Widget child;

  const DesktopShell({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.sidebarCollapsed,
    this.showToggleButton = true,
    this.badges = const <int, SidebarBadgeData>{},
    required this.onDestinationSelected,
    required this.onToggleSidebarCollapsed,
    this.onOpenCommandPalette,
    this.onBrandTap,
    this.accountSummary,
    this.accountDestinationIndex,
    this.onOpenAccount,
    this.pinnedFeatures = const <Feature>[],
    this.onPinnedFeatureSelected,
    required this.child,
  });

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  final _inspector = DesktopInspectorController();

  @override
  void didUpdateWidget(covariant DesktopShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      _inspector._clear();
    }
  }

  @override
  void dispose() {
    _inspector.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return Scaffold(
      backgroundColor: colors.canvas,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final expandedSidebarWidth = math.min(
            constraints.maxWidth * DesktopSidebarTokens.expandedWidthFactor,
            DesktopSidebarTokens.maxExpandedWidth,
          );
          final canShowInspector = constraints.maxWidth >= 1040;
          return Row(
            children: [
              RepaintBoundary(
                child: DesktopSidebar(
                  destinations: widget.destinations,
                  selectedIndex: widget.selectedIndex,
                  collapsed: widget.sidebarCollapsed,
                  showToggleButton: widget.showToggleButton,
                  expandedWidth: expandedSidebarWidth,
                  badges: widget.badges,
                  onSelected: widget.onDestinationSelected,
                  onToggleCollapsed: widget.onToggleSidebarCollapsed,
                  onOpenCommandPalette: widget.onOpenCommandPalette,
                  onBrandTap: widget.onBrandTap,
                  accountSummary: widget.accountSummary,
                  accountDestinationIndex: widget.accountDestinationIndex,
                  onOpenAccount: widget.onOpenAccount,
                  pinnedFeatures: widget.pinnedFeatures,
                  onPinnedFeatureSelected: widget.onPinnedFeatureSelected,
                ),
              ),
              VerticalDivider(width: 1, thickness: 0.5, color: colors.divider),
              Expanded(
                child: DesktopInspectorScope(
                  controller: _inspector,
                  canShowInline: canShowInspector,
                  child: RepaintBoundary(child: SizedBox.expand(child: widget.child)),
                ),
              ),
              if (canShowInspector)
                ListenableBuilder(
                  listenable: _inspector,
                  builder: (context, _) {
                    final builder = _inspector._builder;
                    if (builder == null) return const SizedBox.shrink();
                    return Row(
                      children: [
                        VerticalDivider(width: 1, color: colors.divider),
                        SizedBox(
                          key: const ValueKey('desktop.inspector'),
                          width: 328,
                          child: ColoredBox(
                            color: colors.surface,
                            child: SafeArea(
                              left: false,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      TpTokens.space4,
                                      TpTokens.space3,
                                      TpTokens.space2,
                                      TpTokens.space3,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            _inspector._title ?? '',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TpTypography.cardTitle(
                                              colors,
                                            ),
                                          ),
                                        ),
                                        TpIconButton(
                                          icon: TpIcons.close,
                                          size: 34,
                                          iconSize: TpTokens.iconS,
                                          tooltip: '关闭详情',
                                          onPressed: _inspector.close,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const TpDivider(),
                                  Expanded(child: Builder(builder: builder)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
            ],
          );
        },
      ),
    );
  }
}
