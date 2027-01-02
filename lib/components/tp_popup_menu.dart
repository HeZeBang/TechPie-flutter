import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/motion.dart';
import 'tp_glass_surface.dart';
import 'tp_icon_button.dart';
import 'tp_ripple.dart';

enum TpPopupMenuItemKind { item, gap, section }

/// One entry of a [TpPopupMenuButton] or [TpContextMenuRegion] menu.
///
/// Styled from Telegram 12.4's `ActionBarMenuSubItem` + `ItemOptions`:
/// - 48 dp row, 18 dp side padding inside the Liquid Glass panel, 16 sp label.
/// - Leading 24 dp slot:
///   - When [checked] is non-null, always renders an ON/OFF icon state: the
///     caller's [icon] (tinted [TpColors.brandInk] when ON, [TpColors.textMuted]
///     when OFF) or [TpIcons.checkCircle] / [TpIcons.circle] when [icon] is null.
///   - Otherwise shows [TpIcons.check] when [selected] is true, or [icon].
///   - If any item in a menu has a leading icon, [selected], or [checked], all
///     items reserve the same leading slot width so labels never shift left.
/// - Optional trailing [shortcutHint] for desktop keyboard power users.
/// - Full-width press selector whose corners round 6 dp (`TpTokens.radiusXs`)
///   only on the first/last row.
@immutable
class TpPopupMenuItem {
  const TpPopupMenuItem({
    this.key,
    required this.label,
    this.icon,
    this.checked,
    this.shortcutHint,
    this.onTap,
    this.selected = false,
    this.destructive = false,
    this.enabled = true,
  }) : kind = TpPopupMenuItemKind.item;

  const TpPopupMenuItem.gap({this.key})
    : kind = TpPopupMenuItemKind.gap,
      label = '',
      icon = null,
      checked = null,
      shortcutHint = null,
      onTap = null,
      selected = false,
      destructive = false,
      enabled = false;

  const TpPopupMenuItem.section({this.key, required this.label})
    : kind = TpPopupMenuItemKind.section,
      icon = null,
      checked = null,
      shortcutHint = null,
      onTap = null,
      selected = false,
      destructive = false,
      enabled = false;

  final Key? key;
  final TpPopupMenuItemKind kind;
  final String label;
  final IconData? icon;
  final bool? checked;
  final String? shortcutHint;
  final VoidCallback? onTap;
  final bool selected;
  final bool destructive;
  final bool enabled;

  static const Key gapKey = ValueKey<String>('tp-popup-gap');
  static const Key sectionKey = ValueKey<String>('tp-popup-section');
}

/// Top-bar overflow button that opens Telegram 12.4's Liquid Glass popup menu.
class TpPopupMenuButton extends StatelessWidget {
  const TpPopupMenuButton({
    super.key,
    required this.icon,
    required this.items,
    this.tooltip,
    this.size = 40,
    this.iconSize,
    this.variant,
    this.semanticLabel,
  });

  final IconData icon;
  final List<TpPopupMenuItem> items;
  final String? tooltip;
  final double size;
  final double? iconSize;
  final TpIconButtonVariant? variant;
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
      variant: variant,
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

/// Shows a Telegram 12.4 Liquid Glass anchored popup menu below (or flipped
/// above) [anchor], supporting mouse hover, touch ripple, and full keyboard
/// navigation (ArrowUp/ArrowDown/Tab/Enter/Space/Escape).
///
/// When [preferRight] is true (default for context menus and select fields),
/// the panel opens to the right of `anchor.left` and flips to the left only
/// when the right side lacks space.
Future<void> showTpPopupMenu({
  required BuildContext context,
  required Rect anchor,
  required List<TpPopupMenuItem> items,
  double? minWidth,
  bool preferRight = false,
}) {
  if (items.isEmpty) return Future<void>.value();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭菜单',
    barrierColor: Colors.transparent,
    transitionDuration: TgMotion.fast,
    pageBuilder: (dialogContext, animation, secondaryAnimation) => _TpPopupMenu(
      anchor: anchor,
      items: items,
      minWidth: minWidth,
      preferRight: preferRight,
    ),
    transitionBuilder: (context, animation, secondaryAnimation, child) => child,
  );
}

/// Opens the Liquid Glass popup menu anchored to a pointer [globalPosition]
/// (right-click on desktop or long-press on mobile). Opens to the right of
/// [globalPosition] by default and flips left only if right space is insufficient.
Future<void> showTpContextMenu({
  required BuildContext context,
  required Offset globalPosition,
  required List<TpPopupMenuItem> items,
}) {
  return showTpPopupMenu(
    context: context,
    anchor: Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
    items: items,
    preferRight: true,
  );
}

/// Wraps [child] so long-press (touch) and secondary click (mouse) open a
/// Liquid Glass context menu at the pointer position.
class TpContextMenuRegion extends StatelessWidget {
  const TpContextMenuRegion({
    super.key,
    required this.items,
    required this.child,
    this.enabled = true,
  });

  final List<TpPopupMenuItem> items;
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled || items.isEmpty) return child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapDown: (TapDownDetails details) {
        unawaited(
          showTpContextMenu(
            context: context,
            globalPosition: details.globalPosition,
            items: items,
          ),
        );
      },
      onLongPressStart: (LongPressStartDetails details) {
        unawaited(
          showTpContextMenu(
            context: context,
            globalPosition: details.globalPosition,
            items: items,
          ),
        );
      },
      child: child,
    );
  }
}

class _TpPopupMenu extends StatefulWidget {
  const _TpPopupMenu({
    required this.anchor,
    required this.items,
    this.minWidth,
    this.preferRight = false,
  });

  final Rect anchor;
  final List<TpPopupMenuItem> items;
  final double? minWidth;
  final bool preferRight;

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
  static const double _defaultMinWidth = 196;
  static const double _maxWidth = 300;

  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: Duration(
      milliseconds: TgMotion.fast.inMilliseconds + 16 * widget.items.length,
    ),
  )..forward();

  final FocusNode _focusNode = FocusNode();
  int _highlightedIndex = -1;
  bool _closing = false;
  bool _openUp = false;

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduceMotion) {
      _reveal.value = 1;
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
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

  bool _isSelectable(int index) =>
      index >= 0 &&
      index < widget.items.length &&
      widget.items[index].kind == TpPopupMenuItemKind.item &&
      widget.items[index].enabled;

  void _moveHighlight(int delta) {
    final int n = widget.items.length;
    if (n == 0) return;
    int idx = _highlightedIndex < 0
        ? (delta > 0 ? -1 : 0)
        : _highlightedIndex;
    for (var step = 0; step < n; step++) {
      idx = (idx + delta + n) % n;
      if (_isSelectable(idx)) {
        setState(() => _highlightedIndex = idx);
        return;
      }
    }
  }

  void _select(TpPopupMenuItem item) {
    if (_closing || !item.enabled) return;
    _closing = true;
    Navigator.of(context).pop();
    item.onTap?.call();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      unawaited(Navigator.of(context).maybePop());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.tab) {
      _moveHighlight(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveHighlight(-1);
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.space) &&
        _isSelectable(_highlightedIndex)) {
      _select(widget.items[_highlightedIndex]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) =>
            _panelAt(context, constraints.biggest),
      ),
    );
  }

  Widget _panelAt(BuildContext context, Size screen) {
    final TpColors colors = context.tpColors;
    final double minWidth = math.max(
      _defaultMinWidth,
      math.min(widget.minWidth ?? _defaultMinWidth, _maxWidth),
    );

    final double panelWidth = math.min(
      _naturalWidth(context).clamp(minWidth, _maxWidth),
      math.max(0, screen.width - 16),
    );
    final double panelHeight = widget.items.fold<double>(
      0,
      (double sum, TpPopupMenuItem item) => sum + _heightOf(item),
    );
    final bool openUp = widget.anchor.bottom + panelHeight + 8 > screen.height;
    _openUp = openUp;
    final double rawLeft;
    if (widget.preferRight) {
      final bool fitsRight = widget.anchor.left + panelWidth + 8 <= screen.width;
      rawLeft = fitsRight
          ? widget.anchor.left
          : widget.anchor.right - panelWidth;
    } else {
      final bool fitsLeft = widget.anchor.right - panelWidth >= 8;
      rawLeft = fitsLeft
          ? widget.anchor.right - panelWidth
          : widget.anchor.left;
    }
    final double left = rawLeft.clamp(
      8.0,
      math.max(8.0, screen.width - panelWidth - 8.0),
    );
    final double top = openUp
        ? math.max(8, widget.anchor.top - panelHeight - 6)
        : widget.anchor.bottom + 6;
    final double bottomInset = math.max(0, screen.height - top - panelHeight);

    final Animation<double>? routeAnimation = ModalRoute.of(context)?.animation;
    final double alignX = panelWidth <= 0
        ? 0.0
        : (((widget.anchor.center.dx - left) / panelWidth) * 2 - 1).clamp(
            -1.0,
            1.0,
          );
    final Alignment origin = Alignment(alignX, openUp ? 1.0 : -1.0);

    final Widget rowsColumn = Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var index = 0; index < widget.items.length; index++)
          _revealRow(index),
      ],
    );

    // Grow height inside TpGlassSurface so its rounded interior clips the
    // unfolding rows while its outer drop shadow paints completely unclipped
    // throughout the entire open/close animation.
    final Widget revealContent = _reduceMotion
        ? rowsColumn
        : AnimatedBuilder(
            animation: _reveal,
            builder: (BuildContext context, Widget? child) {
              final double t = TgMotion.easeOutQuint.transform(_reveal.value);
              if (t >= 0.999) return child!;
              final double heightFactor = (0.25 + 0.75 * t).clamp(0.0, 1.0);
              return Align(
                alignment: openUp
                    ? Alignment.bottomCenter
                    : Alignment.topCenter,
                heightFactor: heightFactor,
                child: child,
              );
            },
            child: rowsColumn,
          );

    final Widget panel = _glassPanel(
      colors,
      key: TpPopupMenuButton.menuKey,
      child: revealContent,
    );

    final Listenable panelAnimation = routeAnimation == null
        ? _reveal
        : Listenable.merge(<Listenable>[_reveal, routeAnimation]);

    final Widget animatedPanel = AnimatedBuilder(
      animation: panelAnimation,
      builder: (BuildContext context, Widget? child) {
        final bool reversing =
            routeAnimation?.status == AnimationStatus.reverse;
        if (reversing) {
          final double v = routeAnimation!.value;
          final double closeScale = 0.95 + 0.05 * v;
          return Opacity(
            opacity: v.clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0, (1 - v) * (openUp ? 5 : -5)),
              child: Transform.scale(
                scale: closeScale,
                alignment: origin,
                child: child,
              ),
            ),
          );
        }
        if (_reduceMotion) return child!;
        final double t = TgMotion.easeOutQuint.transform(_reveal.value);
        if (t >= 0.999) return child!;
        final double openOpacity = (_reveal.value / 0.3).clamp(0.0, 1.0);
        final double openScale = 0.94 + 0.06 * t;
        return Opacity(
          opacity: openOpacity,
          child: Transform.scale(
            scale: openScale,
            alignment: origin,
            child: child,
          ),
        );
      },
      child: panel,
    );

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Positioned(
          left: left,
          width: panelWidth,
          top: openUp ? null : top,
          bottom: openUp ? bottomInset : null,
          child: animatedPanel,
        ),
      ],
    );
  }

  Widget _glassPanel(
    TpColors colors, {
    required Key key,
    required Widget child,
  }) {
    return TpGlassSurface(
      key: key,
      borderRadius: BorderRadius.circular(TpTokens.radiusM),
      alpha: colors.isDark ? 0.85 : 0.825,
      blurSigma: 24,
      child: Material(type: MaterialType.transparency, child: child),
    );
  }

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

  bool get _hasLeadingColumn => widget.items.any(
    (TpPopupMenuItem item) =>
        item.kind == TpPopupMenuItemKind.item &&
        (item.icon != null || item.selected || item.checked != null),
  );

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
    const TextStyle shortcutStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      fontFamilyFallback: TpTypography.fontFamilyFallback,
    );
    final TextDirection direction = Directionality.of(context);
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    var labelWidth = 0.0;
    var shortcutWidth = 0.0;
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
        hasLeading =
            hasLeading ||
            item.icon != null ||
            item.selected ||
            item.checked != null;
        if (item.shortcutHint != null) {
          final TextPainter shortcutPainter = TextPainter(
            text: TextSpan(text: item.shortcutHint, style: shortcutStyle),
            textDirection: direction,
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          shortcutWidth = math.max(shortcutWidth, shortcutPainter.width + 12);
          shortcutPainter.dispose();
        }
      }
      painter.dispose();
    }
    final double leading = hasLeading ? _textOffset : 0;
    final double itemsWidth = labelWidth + leading + shortcutWidth;
    final double contentWidth = math.max(itemsWidth, sectionWidth);
    return contentWidth + _rowPadding * 2;
  }

  Widget _revealRow(int index) {
    final TpPopupMenuItem item = widget.items[index];
    final int count = widget.items.length;
    final int orderIndex = _openUp ? (count - 1 - index) : index;
    final double start = count <= 1 ? 0 : (orderIndex / count) * 0.35;
    final double end = math.min(1, start + 0.55);
    final Animation<double> reveal = CurvedAnimation(
      parent: _reveal,
      curve: Interval(start, end, curve: TgMotion.easeOutQuint),
    );

    final Widget row = _row(context, item, index);

    if (_reduceMotion) return row;
    return AnimatedBuilder(
      animation: reveal,
      builder: (BuildContext context, Widget? child) {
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

    final bool first = index == 0;
    final bool last = index == widget.items.length - 1;
    final bool highlighted = index == _highlightedIndex && item.enabled;
    final Color textColor = !item.enabled
        ? colors.textMuted
        : item.destructive
        ? colors.dangerRed
        : colors.textPrimary;

    final Widget? leadingIcon;
    if (item.checked != null) {
      final bool isChecked = item.checked!;
      final IconData resolvedIcon =
          item.icon ?? (isChecked ? TpIcons.checkCircle : TpIcons.circle);
      final Color iconColor = !item.enabled
          ? colors.textMuted
          : item.destructive
          ? colors.dangerRed
          : isChecked
          ? colors.brandInk
          : colors.textMuted;
      leadingIcon = Icon(resolvedIcon, size: 22, color: iconColor);
    } else if (item.selected) {
      final Color iconColor = !item.enabled
          ? colors.textMuted
          : item.destructive
          ? colors.dangerRed
          : colors.brandInk;
      leadingIcon = Icon(TpIcons.check, size: 22, color: iconColor);
    } else if (item.icon != null) {
      leadingIcon = Icon(item.icon, size: 22, color: textColor);
    } else {
      leadingIcon = null;
    }

    final bool reserveLeading = _hasLeadingColumn;

    final Widget rowContent = Opacity(
      key: item.key,
      opacity: item.enabled ? 1 : 0.45,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: highlighted
              ? colors.textPrimary.withValues(alpha: colors.isDark ? 0.10 : 0.06)
              : Colors.transparent,
        ),
        child: TpRipple(
          onTap: item.enabled ? () => _select(item) : null,
          color: colors.textPrimary,
          rippleAlpha: colors.isDark ? 0.08 : 0.06,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(first ? TpTokens.radiusXs : 0),
            bottom: Radius.circular(last ? TpTokens.radiusXs : 0),
          ),
          child: SizedBox(
            width: double.infinity,
            height: _rowHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: _rowPadding),
              child: Row(
                children: <Widget>[
                  if (reserveLeading)
                    Padding(
                      padding: const EdgeInsets.only(
                        right: _textOffset - _leadingSlot,
                      ),
                      child: SizedBox(
                        width: _leadingSlot,
                        height: _leadingSlot,
                        child: leadingIcon == null
                            ? null
                            : Center(child: leadingIcon),
                      ),
                    ),
                  Expanded(child: _label(item.label, textColor)),
                  if (item.shortcutHint != null) ...<Widget>[
                    const SizedBox(width: TpTokens.space2),
                    Text(
                      item.shortcutHint!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: colors.textMuted,
                        fontFamilyFallback: TpTypography.fontFamilyFallback,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (item.checked == null) return rowContent;
    return Semantics(
      checked: item.checked,
      enabled: item.enabled,
      child: rowContent,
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
