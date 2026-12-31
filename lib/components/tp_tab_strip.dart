import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
import 'tp_ripple.dart';

/// One entry of a [TpTabStrip] / [TpTabs] bar.
@immutable
class TpTabItem {
  const TpTabItem({required this.label, this.count, this.icon});

  final String label;

  /// Unread / result counter rendered after the label.
  final int? count;

  final IconData? icon;
}

/// Telegram 12.4+ capsule text tab strip, ported from
/// `ScrollSlidingTextTabStrip`:
///
/// - 36 dp strip, 15 sp bold labels, 16 dp horizontal tab padding, scrollable.
/// - Single-select mode glides a shared brand-tinted stadium capsule
///   ([TpTokens.radiusPill]) over [TgMotion.short] (200 ms `easeOutQuint`).
/// - With [allowMultiple], each selected tab fades in its own brand-tinted
///   capsule pill (filter strip mode).
class TpTabStrip extends StatefulWidget {
  const TpTabStrip({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onChanged,
    this.allowMultiple = false,
    this.height = 36,
    this.enabled = true,
    this.semanticLabel,
  });

  final List<TpTabItem> tabs;

  /// Selected indexes. Single-select strips keep exactly one entry (or none).
  final Set<int> selected;

  final ValueChanged<Set<int>> onChanged;

  final bool allowMultiple;
  final double height;
  final bool enabled;
  final String? semanticLabel;

  /// Key of the sliding pill (single-select only).
  static const Key indicatorKey = ValueKey<String>('tp-tab-indicator');

  /// Key of a per-tab pill in multi-select mode.
  static Key pillKey(int index) => ValueKey<String>('tp-tab-pill-$index');

  @override
  State<TpTabStrip> createState() => _TpTabStripState();
}

class _TpTabStripState extends State<TpTabStrip>
    with SingleTickerProviderStateMixin {
  final GlobalKey _stackKey = GlobalKey();
  final ScrollController _scroll = ScrollController();
  List<GlobalKey> _tabKeys = <GlobalKey>[];

  late final AnimationController _slide;

  Rect? _startRect;
  Rect? _targetRect;
  Rect? _pillRect;

  int? get _primaryIndex {
    if (widget.allowMultiple) return null;
    if (widget.selected.isEmpty) return null;
    return widget.selected.reduce(math.min);
  }

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void initState() {
    super.initState();
    _slide = AnimationController(vsync: this, duration: TgMotion.short)
      ..addListener(_onSlideTick);
    _resetKeys();
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync(animate: false));
  }

  @override
  void didUpdateWidget(covariant TpTabStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabs.length != widget.tabs.length) {
      _resetKeys();
      _pillRect = null;
    }
    if (!_sameSelection(oldWidget.selected, widget.selected) ||
        oldWidget.tabs.length != widget.tabs.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _sync(animate: true);
        _ensureVisible(widget.selected.toList()..sort());
      });
    }
  }

  @override
  void dispose() {
    _slide.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _sameSelection(Set<int> a, Set<int> b) =>
      a.length == b.length && a.containsAll(b);

  void _resetKeys() {
    _tabKeys = List<GlobalKey>.generate(
      widget.tabs.length,
      (_) => GlobalKey(),
      growable: false,
    );
  }

  void _onSlideTick() {
    final Rect? from = _startRect;
    final Rect? to = _targetRect;
    if (from == null || to == null) return;
    final double t = TgMotion.easeOutQuint.transform(_slide.value);
    setState(() {
      _pillRect = Rect.lerp(from, to, t);
    });
  }

  void _sync({required bool animate}) {
    if (!mounted) return;
    final int? index = _primaryIndex;

    if (widget.allowMultiple) return;
    if (index == null) {
      if (_pillRect != null) setState(() => _pillRect = null);
      return;
    }

    final Rect? target = _measurePill(index);
    if (target == null) return;

    final Rect? current = _pillRect;
    if (!animate || current == null || _reduceMotion) {
      _slide.value = 1;
      setState(() => _pillRect = target);
    } else if (current != target) {
      _startRect = current;
      _targetRect = target;
      unawaited(_slide.forward(from: 0));
    }
  }

  Rect? _measurePill(int index) {
    if (index < 0 || index >= _tabKeys.length) return null;
    final RenderObject? stripObject = _stackKey.currentContext?.findRenderObject();
    final RenderObject? tabObject = _tabKeys[index].currentContext
        ?.findRenderObject();
    if (stripObject is! RenderBox || tabObject is! RenderBox) return null;
    if (!stripObject.hasSize || !tabObject.hasSize) return null;

    final Offset topLeft = tabObject.localToGlobal(
      Offset.zero,
      ancestor: stripObject,
    );
    final Rect rect = topLeft & tabObject.size;
    return Rect.fromLTRB(
      rect.left + 4,
      rect.top + 4,
      rect.right - 4,
      rect.bottom - 4,
    );
  }

  void _ensureVisible(List<int> indexes) {
    if (indexes.isEmpty || !_scroll.hasClients) return;
    final BuildContext? context = _tabKeys[indexes.first].currentContext;
    if (context == null) return;
    unawaited(
      Scrollable.ensureVisible(
        context,
        duration: _reduceMotion ? Duration.zero : TgMotion.base,
        curve: TgMotion.easeOutQuint,
        alignment: 0.5,
      ),
    );
  }

  void _toggle(int index) {
    if (!widget.enabled) return;
    if (widget.allowMultiple) {
      final Set<int> next = <int>{...widget.selected};
      if (!next.remove(index)) next.add(index);
      widget.onChanged(next);
      return;
    }
    if (widget.selected.length == 1 && widget.selected.first == index) return;
    widget.onChanged(<int>{index});
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final Rect? pill = _pillRect;
    final BorderRadius pillRadius = BorderRadius.circular(TpTokens.radiusPill);

    return Semantics(
      container: true,
      label: widget.semanticLabel,
      child: Opacity(
        opacity: widget.enabled ? 1 : 0.45,
        child: SizedBox(
          height: widget.height,
          child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            child: Stack(
              key: _stackKey,
              children: <Widget>[
                if (!widget.allowMultiple && pill != null)
                  Positioned(
                    left: pill.left,
                    top: pill.top,
                    width: pill.width,
                    height: pill.height,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        key: TpTabStrip.indicatorKey,
                        decoration: BoxDecoration(
                          color: colors.brandSoft,
                          borderRadius: pillRadius,
                        ),
                      ),
                    ),
                  ),
                Row(
                  children: <Widget>[
                    for (var index = 0; index < widget.tabs.length; index++)
                      KeyedSubtree(
                        key: _tabKeys[index],
                        child: _tab(context, index),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, int index) {
    final TpColors colors = context.tpColors;
    final Duration duration = appAnimationDuration(context, TgMotion.short);
    final TpTabItem item = widget.tabs[index];
    final bool selected = widget.selected.contains(index);
    final Color textColor = selected ? colors.brandInk : colors.textMuted;
    final BorderRadius pillRadius = BorderRadius.circular(TpTokens.radiusPill);

    final Widget content = SizedBox(
      height: widget.height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: TpTokens.space4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            if (item.icon != null) ...<Widget>[
              Icon(
                item.icon,
                size: TpTokens.iconS,
                color: selected ? textColor : colors.textMuted,
              ),
              const SizedBox(width: 6),
            ],
            AnimatedDefaultTextStyle(
              duration: duration,
              curve: TgMotion.easeOutQuint,
              style: DefaultTextStyle.of(context).style.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                height: 1.0,
                leadingDistribution: TextLeadingDistribution.even,
                letterSpacing: -0.2,
                color: textColor,
                fontFamilyFallback: TpTypography.fontFamilyFallback,
              ),
              child: Text(
                item.label,
                maxLines: 1,
                softWrap: false,
                strutStyle: const StrutStyle(
                  fontSize: 15,
                  height: 1.0,
                  leading: 0,
                  forceStrutHeight: true,
                  leadingDistribution: TextLeadingDistribution.even,
                ),
              ),
            ),
            if (item.count != null && item.count! > 0) ...<Widget>[
              const SizedBox(width: 6),
              _TabCounter(
                count: item.count!,
                selected: selected,
                colors: colors,
                duration: duration,
              ),
            ],
          ],
        ),
      ),
    );

    final Widget tab = TpRipple(
      onTap: widget.enabled ? () => _toggle(index) : null,
      color: colors.brand,
      borderRadius: pillRadius,
      rippleAlpha: 0.10,
      enabled: widget.enabled,
      child: content,
    );

    if (!widget.allowMultiple) return tab;

    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedOpacity(
              key: TpTabStrip.pillKey(index),
              opacity: selected ? 1 : 0,
              duration: duration,
              curve: TgMotion.easeOutQuint,
              child: Padding(
                padding: const EdgeInsets.all(TpTokens.space1),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.brandSoft,
                    borderRadius: pillRadius,
                  ),
                ),
              ),
            ),
          ),
        ),
        tab,
      ],
    );
  }
}

class _TabCounter extends StatelessWidget {
  const _TabCounter({
    required this.count,
    required this.selected,
    required this.colors,
    required this.duration,
  });

  final int count;
  final bool selected;
  final TpColors colors;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final Color background = selected
        ? colors.brand
        : colors.textPrimary.withValues(alpha: colors.isDark ? 0.22 : 0.10);
    final Color foreground = selected ? colors.onBrand : colors.textMuted;

    return AnimatedContainer(
      duration: duration,
      curve: TgMotion.easeOutQuint,
      constraints: const BoxConstraints(minWidth: 18),
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(TpTokens.radiusPill),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        maxLines: 1,
        textAlign: TextAlign.center,
        strutStyle: const StrutStyle(
          fontSize: 11,
          height: 1.0,
          leading: 0,
          forceStrutHeight: true,
          leadingDistribution: TextLeadingDistribution.even,
        ),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1.0,
          leadingDistribution: TextLeadingDistribution.even,
          color: foreground,
          fontFeatures: TpTypography.tabularFigures,
          fontFamilyFallback: TpTypography.fontFamilyFallback,
        ),
      ),
    );
  }
}

/// [TpTabStrip] wired to a [PageView] so tapping a tab or swiping the body
/// moves both in lockstep over [TgMotion.tabsPageSwitch] (320 ms `easeOutQuint`).
class TpTabs extends StatefulWidget {
  const TpTabs({
    super.key,
    required this.tabs,
    required this.children,
    this.initialIndex = 0,
    this.onChanged,
    this.pageHeight,
    this.expand = false,
  });

  final List<TpTabItem> tabs;
  final List<Widget> children;
  final int initialIndex;
  final ValueChanged<int>? onChanged;

  /// Fixed viewport height for scroll-embedded demos. Ignored when [expand] is true.
  final double? pageHeight;

  /// Expands the [PageView] to fill remaining vertical space (e.g. inside a Column).
  final bool expand;

  @override
  State<TpTabs> createState() => _TpTabsState();
}

class _TpTabsState extends State<TpTabs> {
  late int _index = widget.initialIndex.clamp(
    0,
    math.max(0, widget.tabs.length - 1),
  );
  late final PageController _controller = PageController(initialPage: _index);

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void initState() {
    super.initState();
    assert(widget.tabs.length == widget.children.length);
  }

  @override
  void didUpdateWidget(covariant TpTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    assert(widget.tabs.length == widget.children.length);
    if (widget.tabs.isNotEmpty && _index >= widget.tabs.length) {
      _index = widget.tabs.length - 1;
      if (_controller.hasClients) _controller.jumpToPage(_index);
    } else if (oldWidget.initialIndex != widget.initialIndex) {
      final int next = widget.initialIndex.clamp(
        0,
        math.max(0, widget.tabs.length - 1),
      );
      if (next != _index) {
        _select(next);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _select(int next) {
    if (next == _index) return;
    setState(() => _index = next);
    widget.onChanged?.call(next);
    if (!_controller.hasClients) return;
    if (_reduceMotion) {
      _controller.jumpToPage(next);
    } else {
      unawaited(
        _controller.animateToPage(
          next,
          duration: TgMotion.tabsPageSwitch,
          curve: TgMotion.easeOutQuint,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final Widget pager = PageView(
      controller: _controller,
      onPageChanged: (int value) {
        if (value == _index) return;
        setState(() => _index = value);
        widget.onChanged?.call(value);
      },
      children: widget.children,
    );

    return Column(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TpTabStrip(
          tabs: widget.tabs,
          selected: <int>{_index},
          onChanged: (Set<int> next) {
            if (next.isNotEmpty) _select(next.first);
          },
        ),
        const SizedBox(height: TpTokens.space3),
        if (widget.expand)
          Expanded(child: pager)
        else
          SizedBox(height: widget.pageHeight ?? 240, child: pager),
      ],
    );
  }
}
