import 'package:flutter/material.dart';

import '../../../components/tp_command_palette.dart';

/// Whether a [DesktopCommandPalette] dialog is currently open.
bool get isDesktopCommandPaletteOpen => isTpCommandPaletteOpen;

/// Closes the active command palette if open; returns `true` if closed.
bool closeDesktopCommandPaletteIfOpen() => closeTpCommandPaletteIfOpen();

/// Entry shown inside [showDesktopCommandPalette].
@immutable
class DesktopCommandItem {
  const DesktopCommandItem({
    required this.id,
    required this.title,
    required this.group,
    required this.icon,
    required this.onExecute,
    this.subtitle = '',
    this.shortcutLabel,
    this.aliases = const <String>[],
    this.keywords = const <String>[],
    this.requiresQuery = false,
    this.alternatives = const <DesktopCommandItem>[],
  });

  final String id;
  final String title;
  final String subtitle;
  final String group;
  final IconData icon;
  final String? shortcutLabel;
  final List<String> aliases;
  final List<String> keywords;
  final VoidCallback onExecute;
  final bool requiresQuery;
  final List<DesktopCommandItem> alternatives;

  TpCommandItem toTpCommandItem() => TpCommandItem(
    id: id,
    title: title,
    subtitle: subtitle.isEmpty ? null : subtitle,
    section: group,
    icon: icon,
    shortcutHint: shortcutLabel,
    aliases: aliases,
    keywords: keywords,
    requiresQuery: requiresQuery,
    alternatives: <TpCommandItem>[
      for (final DesktopCommandItem alt in alternatives) alt.toTpCommandItem(),
    ],
    onSelected: onExecute,
  );

  bool matches(String normalizedQuery) =>
      toTpCommandItem().matches(normalizedQuery);
}

/// Shows the desktop Raycast/Linear-style Liquid Glass command launcher dialog
/// backed by PieUI's [showTpCommandPalette].
///
/// If a palette is already open, toggles it closed instead of stacking a
/// duplicate modal.
Future<void> showDesktopCommandPalette({
  required BuildContext context,
  required List<DesktopCommandItem> items,
}) {
  return showTpCommandPalette(
    context: context,
    hintText: '搜索课程、待办、校园服务或快捷操作…',
    emptyText: '没有找到匹配的命令或服务',
    paletteKey: const ValueKey('desktop.command-palette'),
    inputKey: const ValueKey('desktop.command-palette-input'),
    items: <TpCommandItem>[
      for (final DesktopCommandItem item in items) item.toTpCommandItem(),
    ],
  );
}
