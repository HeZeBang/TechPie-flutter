import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/motion.dart';
import 'tp_ripple.dart';

/// One entry of a [TpTabStrip]/[TpFilterChips] strip.
@immutable
class TpTabItem {
  const TpTabItem({required this.label, this.count, this.icon});

  final String label;

  /// Unread / result counter rendered after the label (Telegram's 11 sp chip).
  final int? count;

  final IconData? icon;
}

/// Telegram text tab strip, ported from `ScrollSlidingTextTabStrip`:
///
/// - 36 dp strip, 15 sp bold labels, 16 dp tab padding, horizontally scrollable.
/// - The selection pill is one shared layer inset 4 dp inside the tab bounds,
///   14 dp corners, `activeText` at 15% opacity.
/// - Sliding to the new tab runs **200 ms `easeOutQuint`** (Telegram's
///   `animationDuration = 200` + `CubicBezierInterpolator.EASE_OUT_QUINT`);
///   label colours cross-fade on the same curve. Nothing springs.
/// - Taps ripple with a 14 dp-radius mask and do **not** bounce.
///
/// With [allowMultiple] the strip becomes a multi-select filter bar (Telegram's
/// search/filter chips): every selected tab carries its own pill that fades in
/// over 200 ms `easeOutQuint` instead of the sliding single pill.
class TpTabStrip extends StatefulWidget {
  const TpTabStrip({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onChanged,
    this.allowMultiple = false,
    this.height = 36,
    this.semanticLabel,
  });

  final List<TpTabItem> tabs;

  /// Selected indexes. Single-select strips keep exactly one entry (or none).
  final Set<int> selected;

  final ValueChanged<Set<int>> onChanged;

  final bool allowMultiple;
  final double height;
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
  static const Duration _slideDuration = Duration(milliseconds: 200);
  static const Duration _scrollDuration = Duration(milliseconds: 250);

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
    _slide = AnimationController(vsync: this, duration: _slideDuration)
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
        duration: _reduceMotion ? Duration.zero : _scrollDuration,
        curve: TgMotion.easeOutQuint,
        alignment: 0.5,
      ),
    );
  }

  void _toggle(int index) {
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
    final colors = context.tpColors;
    final Rect? pill = _pillRect;

    return Semantics(
      container: true,
      label: widget.semanticLabel,
      child: SizedBox(
        height: widget.height,
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          child: Stack(
            key: _stackKey,
            children: [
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
                        color: colors.textPrimary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              Row(
                children: [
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
    );
  }

  Widget _tab(BuildContext context, int index) {
    final colors = context.tpColors;
    final TpTabItem item = widget.tabs[index];
    final bool selected = widget.selected.contains(index);
    final Color textColor = selected
        ? (widget.allowMultiple ? colors.brandInk : colors.textPrimary)
        : colors.textMuted;

    final Widget content = SizedBox(
      height: widget.height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (item.icon != null) ...[
              Icon(
                item.icon,
                size: TpTokens.iconS,
                color: selected ? textColor : colors.textMuted,
              ),
              const SizedBox(width: TpTokens.space1 + 2),
            ],
            AnimatedDefaultTextStyle(
              duration: _slideDuration,
              curve: TgMotion.easeOutQuint,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
                color: textColor,
                fontFamilyFallback: TpTypography.fontFamilyFallback,
              ),
              child: Text(item.label, maxLines: 1, softWrap: false),
            ),
            if (item.count != null && item.count! > 0) ...[
              const SizedBox(width: 6),
              _TabCounter(
                count: item.count!,
                selected: selected,
                colors: colors,
              ),
            ],
          ],
        ),
      ),
    );

    Widget tab = TpRipple(
      onTap: () => _toggle(index),
      borderRadius: BorderRadius.circular(14),
      rippleAlpha: 0.10,
      child: content,
    );

    if (!widget.allowMultiple) return tab;

    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedOpacity(
              key: TpTabStrip.pillKey(index),
              opacity: selected ? 1 : 0,
              duration: _slideDuration,
              curve: TgMotion.easeOutQuint,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 4,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.brandSoft,
                    borderRadius: BorderRadius.circular(14),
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
  });

  final int count;
  final bool selected;
  final TpColors colors;

  @override
  Widget build(BuildContext context) {
    final Color background = selected
        ? colors.brand
        : colors.textPrimary.withValues(alpha: colors.isDark ? 0.22 : 0.10);
    final Color foreground = selected && colors.brand.computeLuminance() <= 0.5
        ? Colors.white
        : selected
        ? colors.textPrimary
        : colors.textMuted;

    return Container(
      constraints: const BoxConstraints(minWidth: 18),
      height: 17.33,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(11.5),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        maxLines: 1,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1,
          color: foreground,
          fontFeatures: TpTypography.tabularFigures,
          fontFamilyFallback: TpTypography.fontFamilyFallback,
        ),
      ),
    );
  }
}
