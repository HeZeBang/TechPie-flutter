import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_typography.dart';
import '../utils/motion.dart';
import 'tp_icon_button.dart';
import 'tp_ripple.dart';

enum TpPopupMenuItemKind { item, gap, section }

/// One entry of a [TpPopupMenuButton] menu.
///
/// Styled from Telegram's `ActionBarMenuSubItem`:
/// - 48 dp row, 18 dp side padding inside the panel, 16 sp **regular** label.
/// - Leading 24 dp slot: the item icon, or a check mark when [selected]
///   (Telegram's `CheckBox2` at the left).
/// - The press selector is a full-width rectangle whose corners are rounded
///   6 dp only on the first/last row (Telegram `setupRadialSelectors`).
///
/// Two non-tappable helpers are allowed on top of the Telegram menu, matching
/// Telegram's own `addColoredGap` and header rows:
/// - [TpPopupMenuItem.gap]
/// - [TpPopupMenuItem.section]
@immutable
class TpPopupMenuItem {
  const TpPopupMenuItem({
    required this.label,
    this.icon,
    this.onTap,
    this.selected = false,
    this.destructive = false,
    this.enabled = true,
  }) : kind = TpPopupMenuItemKind.item;

  const TpPopupMenuItem.gap()
    : kind = TpPopupMenuItemKind.gap,
      label = '',
      icon = null,
      onTap = null,
      selected = false,
      destructive = false,
      enabled = false;

  const TpPopupMenuItem.section({required this.label})
    : kind = TpPopupMenuItemKind.section,
      icon = null,
      onTap = null,
      selected = false,
      destructive = false,
      enabled = false;

  final TpPopupMenuItemKind kind;
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool selected;
  final bool destructive;
  final bool enabled;

  static const Key gapKey = ValueKey<String>('tp-popup-gap');
  static const Key sectionKey = ValueKey<String>('tp-popup-section');
}

/// Top-bar overflow button that opens Telegram's anchored popup menu.
///
/// Panel geometry follows `ActionBarPopupWindowLayout`: 8 dp panel padding,
/// 48 dp rows, wrap-content width clamped to 196–280 dp, flip above the anchor
/// when there is no room below. Entrance scales the panel from the anchor edge
/// and cascades the rows (`translationY -6 → 0`, staggered), like
/// `ActionBarPopupWindow.startAnimation`.
class TpPopupMenuButton extends StatelessWidget {
  const TpPopupMenuButton({
    super.key,
    required this.icon,
    required this.items,
    this.tooltip,
    this.size = 40,
    this.iconSize,
    this.semanticLabel,
  });

  final IconData icon;
  final List<TpPopupMenuItem> items;
  final String? tooltip;
  final double size;
  final double? iconSize;
  final String? semanticLabel;

  /// Key of the open panel, for tests and anchors.
  static const Key menuKey = ValueKey<String>('tp-popup-menu');

  @override
  Widget build(BuildContext context) {
    return TpIconButton(
      icon: icon,
      tooltip: tooltip,
      size: size,
      iconSize: iconSize,
      semanticLabel: semanticLabel,
      onPressed: items.isEmpty
          ? null
          : () {
              unawaited(_open(context));
            },
    );
  }

  Future<void> _open(BuildContext context) {
    final RenderObject? renderObject = context.findRenderObject();
    final Rect anchor = renderObject is RenderBox
        ? renderObject.localToGlobal(Offset.zero) & renderObject.size
        : Rect.zero;
    return showTpPopupMenu(context: context, anchor: anchor, items: items);
  }
}

/// Shows a Telegram-style anchored popup menu below [anchor].
Future<void> showTpPopupMenu({
  required BuildContext context,
  required Rect anchor,
  required List<TpPopupMenuItem> items,
}) {
  if (items.isEmpty) return Future<void>.value();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭菜单',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 150),
    pageBuilder: (dialogContext, animation, secondaryAnimation) =>
        _TpPopupMenu(anchor: anchor, items: items),
    transitionBuilder: (context, animation, secondaryAnimation, child) =>
        child,
  );
}

class _TpPopupMenu extends StatefulWidget {
  const _TpPopupMenu({required this.anchor, required this.items});

  final Rect anchor;
  final List<TpPopupMenuItem> items;

  @override
  State<_TpPopupMenu> createState() => _TpPopupMenuState();
}

class _TpPopupMenuState extends State<_TpPopupMenu>
    with SingleTickerProviderStateMixin {
  static const double _rowHeight = 48;
  static const double _sectionHeight = 34;
  static const double _gapHeight = 8;
  static const double _rowPadding = 18;
  static const double _leadingSlot = 24;
  static const double _textOffset = 43;
  static const double _minWidth = 196;
  static const double _maxWidth = 280;

  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 150 + 16 * widget.items.length),
  )..forward();

  bool _closing = false;
  bool _openUp = false;

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduceMotion) {
      _reveal.value = 1;
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  double _heightOf(TpPopupMenuItem item) {
    return switch (item.kind) {
      TpPopupMenuItemKind.item => _rowHeight,
      TpPopupMenuItemKind.section => _sectionHeight,
      TpPopupMenuItemKind.gap => _gapHeight,
    };
  }

  void _select(TpPopupMenuItem item) {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop();
    item.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        // Position against the overlay's real box, not the window: split view,
        // embedded dialogs and widget tests can all differ from MediaQuery.
        child: LayoutBuilder(
          builder: (context, constraints) =>
              _panelAt(context, constraints.biggest),
        ),
      ),
    );
  }

  Widget _panelAt(BuildContext context, Size screen) {
    final colors = context.tpColors;

    final double panelWidth = math.min(
      _naturalWidth(context).clamp(_minWidth, _maxWidth),
      math.max(0, screen.width - 16),
    );
    final double panelHeight = widget.items.fold<double>(
      0,
      (double sum, TpPopupMenuItem item) => sum + _heightOf(item),
    );
    final bool openUp = widget.anchor.bottom + panelHeight + 8 > screen.height;
    _openUp = openUp;
    final double left = (widget.anchor.right - panelWidth).clamp(
      8,
      math.max(8, screen.width - panelWidth - 8),
    );
    final double top = openUp
        ? math.max(8, widget.anchor.top - panelHeight - 6)
        : widget.anchor.bottom + 6;
    final double bottomInset = math.max(0, screen.height - top - panelHeight);

    final Animation<double>? routeAnimation =
        ModalRoute.of(context)?.animation;

    // Telegram's entrance: the panel's background grows out of the edge that
    // touches the anchor (`backScaleY 0 -> 1`) while the rows cascade. This is
    // a clip reveal rather than a vertical scale, so labels are never squashed
    // and the last frame does not snap.
    final Widget panel = AnimatedBuilder(
      animation: _reveal,
      builder: (context, child) {
        final double t = TgMotion.easeOutQuint.transform(_reveal.value);
        return ClipRect(
          child: Align(
            alignment: openUp ? Alignment.bottomCenter : Alignment.topCenter,
            heightFactor: t,
            child: child,
          ),
        );
      },
      child: _glassPanel(
        colors,
        key: TpPopupMenuButton.menuKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < widget.items.length; index++)
              _revealRow(index),
          ],
        ),
      ),
    );

    final Widget animatedPanel = routeAnimation == null
        ? panel
        : AnimatedBuilder(
            animation: routeAnimation,
            builder: (context, child) {
              // Telegram's dismiss: translate 5 dp away from the anchor and
              // fade over 150 ms, driven by the route's reverse animation.
              final double v =
                  routeAnimation.status == AnimationStatus.reverse
                  ? routeAnimation.value
                  : 1.0;
              return Opacity(
                opacity: v,
                child: Transform.translate(
                  offset: Offset(0, (1 - v) * (openUp ? 5 : -5)),
                  child: child,
                ),
              );
            },
            child: panel,
          );

    return Stack(
      children: [
        Positioned(
          left: left,
          width: panelWidth,
          // Pin the anchor-side edge so the reveal grows away from it.
          top: openUp ? null : top,
          bottom: openUp ? bottomInset : null,
          child: animatedPanel,
        ),
      ],
    );
  }

  /// Telegram's `BlurredBackgroundProviderImpl.messageMenuBackground`:
  /// submenu surface at 0.825 (light) / 0.85 (dark) over a blurred backdrop,
  /// white hairlines top/bottom in light, soft `0x38000000` shadow in light,
  /// 12 dp corners and 8 dp padding (`ActionBarMenuItem.setBlurredBackgroundFactory`).
  Widget _glassPanel(
    TpColors colors, {
    required Key key,
    required Widget child,
  }) {
    final BorderRadius radius = BorderRadius.circular(12);
    final Widget surface = Container(
      key: key,
      decoration: BoxDecoration(
        color: colors.surface.withValues(
          alpha: colors.isDark ? 0.85 : 0.825,
        ),
        borderRadius: radius,
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
    // The blurred layer is clipped on its own and the fill is drawn on top of
    // it, so the panel's antialiased edge blends into the blur instead of
    // leaving a bright 1 px seam where both the filter and the fill are clipped.
    final Widget glass = Stack(
      children: <Widget>[
        Positioned.fill(
          child: ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
              child: const SizedBox.expand(),
            ),
          ),
        ),
        surface,
      ],
    );
    // A transparent Material is required here: the menu lives in an overlay
    // route with no Material ancestor, and Flutter would otherwise render every
    // label with the debug text style (yellow double underline).
    final Widget materialized = Material(
      type: MaterialType.transparency,
      child: glass,
    );
    if (colors.isDark) return materialized;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: const [
          BoxShadow(color: Color(0x38000000), blurRadius: 7),
        ],
      ),
      child: materialized,
    );
  }

  /// Telegram's `key_actionBarDefaultSubmenuSeparator`: the submenu surface
  /// with 10 subtracted from each RGB channel, at the panel's own alpha.
  Color _separatorColor(TpColors colors) {
    final double alpha = colors.isDark ? 0.85 : 0.825;
    int darker(double channel) => math.max(0, (channel * 255).round() - 10);
    return Color.fromARGB(
      (alpha * 255).round(),
      darker(colors.surface.r),
      darker(colors.surface.g),
      darker(colors.surface.b),
    );
  }

  double _naturalWidth(BuildContext context) {
    const TextStyle itemStyle = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w400,
      fontFamilyFallback: TpTypography.fontFamilyFallback,
    );
    const TextStyle sectionStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      fontFamilyFallback: TpTypography.fontFamilyFallback,
    );
    final TextDirection direction = Directionality.of(context);
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    var labelWidth = 0.0;
    var sectionWidth = 0.0;
    var hasLeading = false;
    for (final TpPopupMenuItem item in widget.items) {
      if (item.label.isEmpty) continue;
      final bool isSection = item.kind == TpPopupMenuItemKind.section;
      final TextPainter painter = TextPainter(
        text: TextSpan(
          text: item.label,
          style: isSection ? sectionStyle : itemStyle,
        ),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      if (isSection) {
        sectionWidth = math.max(sectionWidth, painter.width);
      } else {
        labelWidth = math.max(labelWidth, painter.width);
        hasLeading = hasLeading || item.icon != null || item.selected;
      }
      painter.dispose();
    }
    final double leading = hasLeading ? _textOffset : 0;
    final double itemsWidth = labelWidth + leading;
    final double contentWidth = math.max(itemsWidth, sectionWidth);
    return contentWidth + _rowPadding * 2;
  }

  Widget _revealRow(int index) {
    final TpPopupMenuItem item = widget.items[index];
    final int count = widget.items.length;
    final double start = count <= 1 ? 0 : (index / count) * 0.35;
    final double end = math.min(1, start + 0.55);
    final Animation<double> reveal = CurvedAnimation(
      parent: _reveal,
      curve: Interval(start, end, curve: TgMotion.easeOutQuint),
    );

    final Widget row = _row(context, item, index);

    if (_reduceMotion) return row;
    return AnimatedBuilder(
      animation: reveal,
      builder: (context, child) {
        final double t = reveal.value;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * (_openUp ? 6 : -6)),
            child: child,
          ),
        );
      },
      child: row,
    );
  }

  Widget _row(BuildContext context, TpPopupMenuItem item, int index) {
    final TpColors colors = context.tpColors;

    switch (item.kind) {
      case TpPopupMenuItemKind.section:
        return SizedBox(
          key: TpPopupMenuItem.sectionKey,
          height: _sectionHeight,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: _rowPadding),
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: colors.textMuted,
                  fontFamilyFallback: TpTypography.fontFamilyFallback,
                ),
              ),
            ),
          ),
        );
      case TpPopupMenuItemKind.gap:
        return SizedBox(
          key: TpPopupMenuItem.gapKey,
          width: double.infinity,
          height: _gapHeight,
          child: ColoredBox(color: _separatorColor(colors)),
        );
      case TpPopupMenuItemKind.item:
        break;
    }

    // Rounded only at the panel's own top/bottom edge: a section header or a
    // separator above the row means the row is not at the edge.
    final bool first = index == 0;
    final bool last = index == widget.items.length - 1;
    final Color textColor = !item.enabled
        ? colors.textMuted
        : item.destructive
        ? colors.dangerRed
        : colors.textPrimary;
    final bool leadingCheck = item.selected;
    final bool hasLeading = leadingCheck || item.icon != null;

    return Opacity(
      opacity: item.enabled ? 1 : 0.45,
      child: TpRipple(
        onTap: item.enabled ? () => _select(item) : null,
        color: colors.textPrimary,
        rippleAlpha: colors.isDark ? 0.08 : 0.06,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(first ? 6 : 0),
          bottom: Radius.circular(last ? 6 : 0),
        ),
        child: SizedBox(
          width: double.infinity,
          height: _rowHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: _rowPadding),
            child: Row(
              children: [
                if (hasLeading)
                  Padding(
                    padding: const EdgeInsets.only(
                      right: _textOffset - _leadingSlot,
                    ),
                    child: SizedBox(
                      width: _leadingSlot,
                      height: _leadingSlot,
                      child: leadingCheck
                          ? Icon(
                              TpIcons.check,
                              size: 22,
                              color: textColor,
                            )
                          : Icon(
                              item.icon,
                              size: 24,
                              color: textColor,
                            ),
                    ),
                  ),
                Flexible(child: _label(item.label, textColor)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String text, Color color) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w400,
        color: color,
        fontFamilyFallback: TpTypography.fontFamilyFallback,
      ),
    );
  }
}

