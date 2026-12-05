import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/motion.dart';

class TgContextMenuItem {
  const TgContextMenuItem({
    required this.label,
    required this.onSelected,
    this.icon,
    this.shortcutHint,
    this.isDestructive = false,
    this.enabled = true,
  }) : isDivider = false;

  const TgContextMenuItem.divider()
      : label = '',
        icon = null,
        shortcutHint = null,
        isDestructive = false,
        enabled = false,
        isDivider = true,
        onSelected = _noop;

  static void _noop() {}

  final String label;
  final IconData? icon;
  final String? shortcutHint;
  final bool isDestructive;
  final bool enabled;
  final bool isDivider;
  final VoidCallback onSelected;
}

/// Shows a Telegram-macOS-inspired translucent glass context menu (`AppMenu.swift`)
/// anchored to [globalPosition], supporting hover highlight, keyboard arrows,
/// Return activation, and Escape dismissal.
Future<void> showTgContextMenu({
  required BuildContext context,
  required Offset globalPosition,
  required List<TgContextMenuItem> items,
  double width = 216,
}) {
  if (items.isEmpty) return Future<void>.value();
  final completer = Completer<void>();
  final overlay = Overlay.of(context, rootOverlay: true);
  final theme = Theme.of(context);

  OverlayEntry? entry;
  void close() {
    if (entry != null) {
      entry!.remove();
      entry = null;
    }
    if (!completer.isCompleted) completer.complete();
  }

  entry = OverlayEntry(
    builder: (overlayContext) => Theme(
      data: theme,
      child: _TgContextMenuOverlay(
        anchor: globalPosition,
        width: width,
        items: items,
        onClose: close,
      ),
    ),
  );
  overlay.insert(entry!);
  return completer.future;
}

class _TgContextMenuOverlay extends StatefulWidget {
  const _TgContextMenuOverlay({
    required this.anchor,
    required this.width,
    required this.items,
    required this.onClose,
  });

  final Offset anchor;
  final double width;
  final List<TgContextMenuItem> items;
  final VoidCallback onClose;

  @override
  State<_TgContextMenuOverlay> createState() => _TgContextMenuOverlayState();
}

class _TgContextMenuOverlayState extends State<_TgContextMenuOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
  )..forward();
  final FocusNode _focusNode = FocusNode();
  int _highlightedIndex = -1;

  @override
  void initState() {
    super.initState();
    _highlightedIndex = widget.items.indexWhere((item) => item.enabled);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _moveHighlight(int delta) {
    final n = widget.items.length;
    if (n == 0) return;
    var idx = _highlightedIndex < 0 ? (delta > 0 ? -1 : 0) : _highlightedIndex;
    for (var step = 0; step < n; step++) {
      idx = (idx + delta + n) % n;
      if (widget.items[idx].enabled) {
        setState(() => _highlightedIndex = idx);
        return;
      }
    }
  }

  void _activateHighlighted() {
    if (_highlightedIndex < 0 || _highlightedIndex >= widget.items.length) {
      return;
    }
    final item = widget.items[_highlightedIndex];
    if (!item.enabled) return;
    widget.onClose();
    item.onSelected();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      widget.onClose();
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
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      _activateHighlighted();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final estimatedHeight = widget.items.length * 34.0 + 12.0;

    final left =
        widget.anchor.dx.clamp(12.0, math.max(12.0, screen.width - widget.width - 12.0)).toDouble();
    final top = widget.anchor.dy
        .clamp(12.0, math.max(12.0, screen.height - estimatedHeight - 12.0))
        .toDouble();

    final curved = CurvedAnimation(
      parent: _ctrl,
      curve: TgMotion.easeOutQuint,
    );

    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _onKeyEvent,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onClose,
              onSecondaryTap: widget.onClose,
              child: const SizedBox.expand(),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            width: widget.width,
            child: FadeTransition(
              opacity: curved,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
                alignment: Alignment.topLeft,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.36 : 0.16,
                        ),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHigh.withValues(
                            alpha: isDark ? 0.78 : 0.86,
                          ),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: scheme.outlineVariant.withValues(alpha: 0.35),
                            width: 0.6,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 5,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < widget.items.length; i++)
                                if (widget.items[i].isDivider)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 4,
                                    ),
                                    child: Divider(
                                      height: 1,
                                      thickness: 0.6,
                                      color: scheme.outlineVariant.withValues(alpha: 0.4),
                                    ),
                                  )
                                else
                                  _TgContextMenuRow(
                                    item: widget.items[i],
                                    highlighted: i == _highlightedIndex,
                                    onHover: () {
                                      if (widget.items[i].enabled && _highlightedIndex != i) {
                                        setState(() => _highlightedIndex = i);
                                      }
                                    },
                                    onTap: () {
                                      if (!widget.items[i].enabled) return;
                                      widget.onClose();
                                      widget.items[i].onSelected();
                                    },
                                  ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TgContextMenuRow extends StatelessWidget {
  const _TgContextMenuRow({
    required this.item,
    required this.highlighted,
    required this.onHover,
    required this.onTap,
  });

  final TgContextMenuItem item;
  final bool highlighted;
  final VoidCallback onHover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = !item.enabled
        ? scheme.onSurface.withValues(alpha: 0.38)
        : item.isDestructive
            ? (highlighted ? scheme.onError : scheme.error)
            : (highlighted ? scheme.onPrimary : scheme.onSurface);
    final bg = highlighted && item.enabled
        ? (item.isDestructive ? scheme.error : scheme.primary)
        : Colors.transparent;

    return MouseRegion(
      onEnter: (_) => onHover(),
      cursor: item.enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: item.enabled ? onTap : null,
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            children: [
              if (item.icon != null) ...[
                Icon(item.icon, size: 16, color: fg),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: fg,
                  ),
                ),
              ),
              if (item.shortcutHint != null) ...[
                const SizedBox(width: 8),
                Text(
                  item.shortcutHint!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: fg.withValues(alpha: 0.72),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
