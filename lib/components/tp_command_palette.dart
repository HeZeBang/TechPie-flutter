import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/tg_springs.dart';
import 'tp_divider.dart';
import 'tp_glass_surface.dart';
import 'tp_ripple.dart';
import 'tp_text_field.dart';

/// One searchable action inside [showTpCommandPalette].
@immutable
class TpCommandItem {
  const TpCommandItem({
    required this.id,
    required this.title,
    required this.onSelected,
    this.subtitle,
    this.section,
    this.icon,
    this.shortcutHint,
    this.keywords = const <String>[],
  });

  final String id;
  final String title;
  final String? subtitle;
  final String? section;
  final IconData? icon;
  final String? shortcutHint;
  final List<String> keywords;
  final VoidCallback onSelected;

  bool matches(String query) {
    final String q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (title.toLowerCase().contains(q)) return true;
    if (subtitle != null && subtitle!.toLowerCase().contains(q)) return true;
    if (section != null && section!.toLowerCase().contains(q)) return true;
    for (final String kw in keywords) {
      if (kw.toLowerCase().contains(q)) return true;
    }
    return false;
  }
}

/// Opens a Telegram / macOS-style Liquid Glass searchable command palette
/// (`⌘K`) with live filtering and full keyboard navigation
/// (`ArrowUp` / `ArrowDown` / `Enter` / `Escape`).
Future<void> showTpCommandPalette({
  required BuildContext context,
  required List<TpCommandItem> items,
  String hintText = '搜索命令、页面或功能…',
  String emptyText = '没有找到匹配的命令',
}) {
  return showTgMorphDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭命令面板',
    barrierColor: Colors.black.withValues(alpha: 0.36),
    builder: (BuildContext dialogContext) => _TpCommandPaletteDialog(
      items: items,
      hintText: hintText,
      emptyText: emptyText,
    ),
  );
}

class _TpCommandPaletteDialog extends StatefulWidget {
  const _TpCommandPaletteDialog({
    required this.items,
    required this.hintText,
    required this.emptyText,
  });

  final List<TpCommandItem> items;
  final String hintText;
  final String emptyText;

  static const Key paletteKey = ValueKey<String>('tp-command-palette');

  @override
  State<_TpCommandPaletteDialog> createState() =>
      _TpCommandPaletteDialogState();
}

class _TpCommandPaletteDialogState extends State<_TpCommandPaletteDialog> {
  final TextEditingController _queryController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String _query = '';
  int _highlightedIndex = 0;

  List<TpCommandItem> get _filtered => widget.items
      .where((TpCommandItem item) => item.matches(_query))
      .toList(growable: false);

  @override
  void dispose() {
    _queryController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _moveHighlight(int delta, int count) {
    if (count <= 0) return;
    setState(() {
      _highlightedIndex = (_highlightedIndex + delta + count) % count;
    });
  }

  void _execute(TpCommandItem item) {
    Navigator.of(context).pop();
    item.onSelected();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    final List<TpCommandItem> results = _filtered;
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveHighlight(1, results.length);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveHighlight(-1, results.length);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (results.isNotEmpty) {
        final int idx = _highlightedIndex.clamp(0, results.length - 1);
        _execute(results[idx]);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final List<TpCommandItem> results = _filtered;
    final int safeHighlight =
        results.isEmpty ? -1 : _highlightedIndex.clamp(0, results.length - 1);

    return Focus(
      onKeyEvent: _handleKey,
      child: Align(
        alignment: const Alignment(0, -0.35),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: TpTokens.space4),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 460),
            child: TpGlassSurface(
              key: _TpCommandPaletteDialog.paletteKey,
              borderRadius: BorderRadius.circular(TpTokens.radiusL),
              alpha: colors.isDark ? 0.86 : 0.92,
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.all(TpTokens.space3),
                      child: TpTextField.search(
                        controller: _queryController,
                        focusNode: _searchFocus,
                        autofocus: true,
                        hintText: widget.hintText,
                        onChanged: (String value) {
                          setState(() {
                            _query = value;
                            _highlightedIndex = 0;
                          });
                        },
                        onSubmitted: (_) {
                          if (results.isNotEmpty && safeHighlight >= 0) {
                            _execute(results[safeHighlight]);
                          }
                        },
                      ),
                    ),
                    const TpDivider(),
                    if (results.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: TpTokens.space6,
                          horizontal: TpTokens.space4,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              TpIcons.search,
                              size: 28,
                              color: colors.textMuted,
                            ),
                            const SizedBox(height: TpTokens.space2),
                            Text(
                              widget.emptyText,
                              style: TpTypography.itemMeta(colors),
                            ),
                          ],
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.builder(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(
                            TpTokens.space2,
                            TpTokens.space1,
                            TpTokens.space2,
                            TpTokens.space3,
                          ),
                          itemCount: results.length,
                          itemBuilder: (BuildContext context, int index) {
                            final TpCommandItem item = results[index];
                            final bool showSection = item.section != null &&
                                (index == 0 ||
                                    results[index - 1].section != item.section);
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                if (showSection)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      TpTokens.space2 + 2,
                                      TpTokens.space2,
                                      TpTokens.space2,
                                      TpTokens.space1,
                                    ),
                                    child: Text(
                                      item.section!,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: colors.textMuted,
                                        fontFamilyFallback:
                                            TpTypography.fontFamilyFallback,
                                      ),
                                    ),
                                  ),
                                _commandRow(
                                  colors,
                                  item,
                                  highlighted: index == safeHighlight,
                                  onHover: () {
                                    if (_highlightedIndex != index) {
                                      setState(() => _highlightedIndex = index);
                                    }
                                  },
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _commandRow(
    TpColors colors,
    TpCommandItem item, {
    required bool highlighted,
    required VoidCallback onHover,
  }) {
    final BorderRadius radius = BorderRadius.circular(TpTokens.radiusS);
    return MouseRegion(
      onEnter: (_) => onHover(),
      child: TpRipple(
        onTap: () => _execute(item),
        borderRadius: radius,
        pressedScale: 1,
        rippleAlpha: 0.08,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: TpTokens.space3,
            vertical: TpTokens.space2 + 2,
          ),
          decoration: BoxDecoration(
            color: highlighted
                ? colors.opaqueBrandContainer
                : Colors.transparent,
            borderRadius: radius,
          ),
          child: Row(
            children: <Widget>[
              if (item.icon != null) ...<Widget>[
                Icon(
                  item.icon,
                  size: 18,
                  color: highlighted ? colors.brandInk : colors.textSecondary,
                ),
                const SizedBox(width: TpTokens.space3),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TpTypography.itemTitle(colors).copyWith(
                        fontWeight: FontWeight.w500,
                        color: highlighted
                            ? colors.brandInk
                            : colors.textPrimary,
                      ),
                    ),
                    if (item.subtitle != null)
                      Text(
                        item.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TpTypography.itemMeta(colors),
                      ),
                  ],
                ),
              ),
              if (item.shortcutHint != null) ...<Widget>[
                const SizedBox(width: TpTokens.space2),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceSubtle,
                    border: Border.all(
                      color: colors.textPrimary.withValues(
                        alpha: colors.isDark ? 0.14 : 0.10,
                      ),
                      width: 0.5,
                    ),
                    borderRadius: BorderRadius.circular(TpTokens.radiusXs),
                  ),
                  child: Text(
                    item.shortcutHint!,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: colors.textMuted,
                      fontFamilyFallback: TpTypography.fontFamilyFallback,
                    ),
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
