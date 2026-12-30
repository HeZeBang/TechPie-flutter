import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
import '../utils/platform.dart';
import '../utils/tg_springs.dart';
import 'tp_button.dart';
import 'tp_divider.dart';
import 'tp_glass_surface.dart';
import 'tp_icon_button.dart';
import 'tp_ripple.dart';

bool _tpPaletteOpen = false;
BuildContext? _tpActivePaletteContext;

/// Whether a [showTpCommandPalette] modal is currently open.
bool get isTpCommandPaletteOpen => _tpPaletteOpen;

/// Closes the active command palette if open and current; returns `true` when
/// dismissed.
bool closeTpCommandPaletteIfOpen() {
  final BuildContext? ctx = _tpActivePaletteContext;
  if (!_tpPaletteOpen ||
      ctx == null ||
      !ctx.mounted ||
      ModalRoute.of(ctx)?.isCurrent != true) {
    return false;
  }
  _tpActivePaletteContext = null;
  Navigator.of(ctx).pop();
  return true;
}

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
    this.aliases = const <String>[],
    this.keywords = const <String>[],
    this.requiresQuery = false,
    this.alternatives = const <TpCommandItem>[],
  });

  final String id;
  final String title;
  final String? subtitle;
  final String? section;
  final IconData? icon;
  final String? shortcutHint;
  final List<String> aliases;
  final List<String> keywords;

  /// When true, this entry is hidden until the user types a non-empty query
  /// (useful for private schedules, deadlines, or deep items).
  final bool requiresQuery;

  /// Optional sub-actions revealed via `Tab` on the highlighted row.
  final List<TpCommandItem> alternatives;

  final VoidCallback onSelected;

  static final RegExp _imeSeparators = RegExp(r"[\s'\u2019\u3000]+");

  static bool _fieldMatches(
    String field,
    String normalizedQuery,
    String compactQuery,
  ) {
    final String lower = field.toLowerCase();
    if (lower.contains(normalizedQuery)) return true;
    if (compactQuery.isNotEmpty &&
        lower.replaceAll(_imeSeparators, '').contains(compactQuery)) {
      return true;
    }
    return false;
  }

  bool matches(String query) {
    final String q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final String compact = q.replaceAll(_imeSeparators, '');
    if (_fieldMatches(title, q, compact)) return true;
    if (subtitle != null && _fieldMatches(subtitle!, q, compact)) return true;
    if (section != null && _fieldMatches(section!, q, compact)) return true;
    for (final String alias in aliases) {
      if (_fieldMatches(alias, q, compact)) return true;
    }
    for (final String kw in keywords) {
      if (_fieldMatches(kw, q, compact)) return true;
    }
    return false;
  }
}

/// Opens a Telegram / macOS-style Liquid Glass searchable command palette
/// (`⌘K` / `Ctrl+K`) with live IME-aware filtering, grouped results, `Tab`
/// sub-actions, `Cmd/Ctrl+1..9` quick execution, and full keyboard navigation
/// (`ArrowUp` / `ArrowDown` / `Enter` / `Escape`).
///
/// Calling while already open toggles the active palette closed instead of
/// stacking a second modal.
Future<void> showTpCommandPalette({
  required BuildContext context,
  required List<TpCommandItem> items,
  String hintText = '搜索命令、页面或功能…',
  String emptyText = '没有找到匹配的命令',
  bool showFooterHints = true,
  Key? paletteKey,
  Key? inputKey,
}) async {
  if (_tpPaletteOpen) {
    closeTpCommandPaletteIfOpen();
    return;
  }
  _tpPaletteOpen = true;
  try {
    await showTgMorphDialog<void>(
      context: context,
      barrierDismissible: true,
      useRootNavigator: true,
      barrierLabel: '关闭命令面板',
      barrierColor: Colors.black.withValues(alpha: 0.36),
      builder: (BuildContext dialogContext) {
        _tpActivePaletteContext = dialogContext;
        return _TpCommandPaletteDialog(
          items: items,
          hintText: hintText,
          emptyText: emptyText,
          showFooterHints: showFooterHints,
          paletteKey: paletteKey ?? _TpCommandPaletteDialog.defaultPaletteKey,
          inputKey: inputKey,
        );
      },
    );
  } finally {
    _tpPaletteOpen = false;
    _tpActivePaletteContext = null;
  }
}

class _TpCommandPaletteDialog extends StatefulWidget {
  const _TpCommandPaletteDialog({
    required this.items,
    required this.hintText,
    required this.emptyText,
    required this.showFooterHints,
    required this.paletteKey,
    this.inputKey,
  });

  final List<TpCommandItem> items;
  final String hintText;
  final String emptyText;
  final bool showFooterHints;
  final Key paletteKey;
  final Key? inputKey;

  static const Key defaultPaletteKey = ValueKey<String>('tp-command-palette');

  @override
  State<_TpCommandPaletteDialog> createState() =>
      _TpCommandPaletteDialogState();
}

class _TpCommandPaletteDialogState extends State<_TpCommandPaletteDialog> {
  final TextEditingController _queryController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final Map<int, GlobalKey> _rowKeys = <int, GlobalKey>{};
  String _query = '';
  int _highlightedIndex = 0;
  int _originalHighlight = 0;
  TpCommandItem? _actionParent;

  List<TpCommandItem> get _filtered {
    final TpCommandItem? parent = _actionParent;
    if (parent != null) return parent.alternatives;
    final String q = _query.trim().toLowerCase();
    return widget.items
        .where(
          (TpCommandItem item) =>
              q.isEmpty ? !item.requiresQuery : item.matches(q),
        )
        .toList(growable: false);
  }

  @override
  void dispose() {
    _queryController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _back() {
    if (_actionParent == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _actionParent = null;
      _highlightedIndex = _originalHighlight;
    });
  }

  void _openAlternatives(TpCommandItem item) {
    if (item.alternatives.isEmpty) return;
    setState(() {
      _actionParent = item;
      _originalHighlight = _highlightedIndex;
      _highlightedIndex = 0;
    });
  }

  void _moveHighlight(int delta, int count) {
    if (count <= 0) return;
    setState(() {
      _highlightedIndex = (_highlightedIndex + delta + count) % count;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final BuildContext? rowCtx = _rowKeys[_highlightedIndex]?.currentContext;
      if (rowCtx != null) {
        unawaited(Scrollable.ensureVisible(rowCtx, alignment: 0.5));
      }
    });
  }

  void _execute(TpCommandItem item) {
    if (!mounted) return;
    Navigator.of(context).pop();
    item.onSelected();
  }

  void _executeHighlighted(List<TpCommandItem> results) {
    if (results.isEmpty) return;
    final int idx = _highlightedIndex.clamp(0, results.length - 1);
    _execute(results[idx]);
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final List<TpCommandItem> results = _filtered;
    final int safeHighlight =
        results.isEmpty ? -1 : _highlightedIndex.clamp(0, results.length - 1);
    final bool isMac = isMacOs();

    // Group matching items while preserving order of first appearance.
    final Map<String?, List<(int, TpCommandItem)>> grouped =
        <String?, List<(int, TpCommandItem)>>{};
    for (int i = 0; i < results.length; i++) {
      final TpCommandItem item = results[i];
      grouped
          .putIfAbsent(item.section, () => <(int, TpCommandItem)>[])
          .add((i, item));
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _back,
        if (_actionParent == null &&
            safeHighlight >= 0 &&
            results[safeHighlight].alternatives.isNotEmpty)
          const SingleActivator(LogicalKeyboardKey.tab): () =>
              _openAlternatives(results[safeHighlight]),
        if (_actionParent == null && _query.trim().isEmpty)
          for (final (int i, LogicalKeyboardKey key) in const <LogicalKeyboardKey>[
            LogicalKeyboardKey.digit1,
            LogicalKeyboardKey.digit2,
            LogicalKeyboardKey.digit3,
            LogicalKeyboardKey.digit4,
            LogicalKeyboardKey.digit5,
            LogicalKeyboardKey.digit6,
            LogicalKeyboardKey.digit7,
            LogicalKeyboardKey.digit8,
            LogicalKeyboardKey.digit9,
          ].indexed)
            if (i < results.length)
              SingleActivator(key, meta: isMac, control: !isMac): () =>
                  _execute(results[i]),
        SingleActivator(
          LogicalKeyboardKey.keyK,
          meta: isMac,
          control: !isMac,
        ): () => Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            _moveHighlight(1, results.length),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            _moveHighlight(-1, results.length),
        const SingleActivator(LogicalKeyboardKey.enter): () =>
            _executeHighlighted(results),
        const SingleActivator(LogicalKeyboardKey.numpadEnter): () =>
            _executeHighlighted(results),
      },
      child: AnimatedPadding(
        padding: EdgeInsets.fromLTRB(
          TpTokens.space4 + MediaQuery.viewInsetsOf(context).left,
          math.max(MediaQuery.paddingOf(context).top, TpTokens.space5),
          TpTokens.space4 + MediaQuery.viewInsetsOf(context).right,
          MediaQuery.viewInsetsOf(context).bottom > 0
              ? MediaQuery.viewInsetsOf(context).bottom + TpTokens.space3
              : math.max(MediaQuery.paddingOf(context).bottom, TpTokens.space5),
        ),
        duration: appAnimationDuration(context, TgMotion.fast),
        curve: TgMotion.keyboard,
        child: MediaQuery.removeViewInsets(
          context: context,
          removeLeft: true,
          removeTop: true,
          removeRight: true,
          removeBottom: true,
          child: Align(
            alignment: const Alignment(0, -0.35),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560, maxHeight: 460),
            child: TpGlassSurface(
              key: widget.paletteKey,
              borderRadius: BorderRadius.circular(TpTokens.radiusL),
              alpha: colors.isDark ? 0.86 : 0.92,
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        TpTokens.space4,
                        TpTokens.space3,
                        TpTokens.space3,
                        TpTokens.space3,
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            TpIcons.search,
                            size: 18,
                            color: colors.textMuted,
                          ),
                          const SizedBox(width: TpTokens.space3),
                          Expanded(
                            child: TextField(
                              key: widget.inputKey,
                              controller: _queryController,
                              focusNode: _searchFocus,
                              autofocus: true,
                              readOnly: _actionParent != null,
                              onChanged: (String value) {
                                setState(() {
                                  _query = value;
                                  _highlightedIndex = 0;
                                });
                              },
                              onSubmitted: (_) => _executeHighlighted(results),
                              style: TpTypography.itemTitle(colors).copyWith(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                              ),
                              decoration: InputDecoration(
                                hintText: widget.hintText,
                                hintStyle: TpTypography.itemTitle(colors)
                                    .copyWith(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w400,
                                      color: colors.textMuted,
                                    ),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: TpTokens.space1,
                                ),
                              ),
                            ),
                          ),
                          if (_actionParent != null)
                            TpButton(
                              label: '返回',
                              variant: TpButtonVariant.text,
                              size: TpButtonSize.small,
                              onPressed: _back,
                            ),
                          if (_query.isNotEmpty && _actionParent == null)
                            TpIconButton(
                              icon: TpIcons.close,
                              size: 28,
                              iconSize: 15,
                              tooltip: '清除搜索',
                              onPressed: () {
                                _queryController.clear();
                                setState(() {
                                  _query = '';
                                  _highlightedIndex = 0;
                                });
                              },
                            ),
                          const SizedBox(width: TpTokens.space1),
                          _keycap(colors, 'Esc'),
                        ],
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
                              TpIcons.inbox,
                              size: TpTokens.iconL,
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
                        child: ListView(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(
                            TpTokens.space2,
                            TpTokens.space1,
                            TpTokens.space2,
                            TpTokens.space2,
                          ),
                          children: <Widget>[
                            for (final MapEntry<
                                  String?,
                                  List<(int, TpCommandItem)>
                                >
                                entry
                                in grouped.entries) ...<Widget>[
                              if (entry.key != null && entry.key!.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    TpTokens.space2 + 2,
                                    TpTokens.space2,
                                    TpTokens.space2,
                                    TpTokens.space1,
                                  ),
                                  child: Text(
                                    entry.key!,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: colors.textMuted,
                                      fontFamilyFallback:
                                          TpTypography.fontFamilyFallback,
                                    ),
                                  ),
                                ),
                              for (final (int flatIndex, TpCommandItem item)
                                  in entry.value)
                                _commandRow(
                                  key: _rowKeys.putIfAbsent(
                                    flatIndex,
                                    GlobalKey.new,
                                  ),
                                  colors: colors,
                                  item: item,
                                  highlighted: flatIndex == safeHighlight,
                                  onHover: () {
                                    if (_highlightedIndex != flatIndex) {
                                      setState(
                                        () => _highlightedIndex = flatIndex,
                                      );
                                    }
                                  },
                                ),
                            ],
                          ],
                        ),
                      ),
                    if (widget.showFooterHints) ...<Widget>[
                      const TpDivider(),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: TpTokens.space4,
                          vertical: TpTokens.space2,
                        ),
                        child: Text(
                          _actionParent != null
                              ? '↑↓ 选择  ·  Enter 执行  ·  Esc 返回'
                              : safeHighlight >= 0 &&
                                    results[safeHighlight]
                                        .alternatives
                                        .isNotEmpty
                              ? '↑↓ 选择  ·  Enter 打开  ·  Tab 更多操作'
                              : '↑↓ 选择  ·  Enter 打开  ·  Esc 关闭',
                          style: TpTypography.cardMeta(colors),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }

  Widget _keycap(TpColors colors, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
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
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: colors.textMuted,
          fontFamilyFallback: TpTypography.fontFamilyFallback,
        ),
      ),
    );
  }

  Widget _commandRow({
    required Key key,
    required TpColors colors,
    required TpCommandItem item,
    required bool highlighted,
    required VoidCallback onHover,
  }) {
    final BorderRadius radius = BorderRadius.circular(TpTokens.radiusS);
    return MouseRegion(
      key: key,
      onEnter: (_) => onHover(),
      child: TpRipple(
        onTap: () => _execute(item),
        borderRadius: radius,
        pressedScale: 1,
        rippleAlpha: 0.08,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: TpTokens.space3,
            vertical: TpTokens.space2 + 1,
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
                        fontSize: 14,
                        fontWeight: highlighted
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: highlighted
                            ? colors.brandInk
                            : colors.textPrimary,
                      ),
                    ),
                    if (item.subtitle != null && item.subtitle!.isNotEmpty)
                      Text(
                        item.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TpTypography.cardMeta(colors),
                      ),
                  ],
                ),
              ),
              if (item.shortcutHint != null &&
                  item.shortcutHint!.isNotEmpty) ...<Widget>[
                const SizedBox(width: TpTokens.space2),
                _keycap(colors, item.shortcutHint!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
