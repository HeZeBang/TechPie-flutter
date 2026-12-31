import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
import 'tp_ripple.dart';

/// Collapsible group: header row with ripple/hover, single-eased chevron
/// rotation and an animated body (`TgMotion.short` `easeOutQuint`), fully
/// respecting reduced-motion settings.
class TpExpansionTile extends StatefulWidget {
  const TpExpansionTile({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.children = const <Widget>[],
    this.childrenPadding,
    this.initiallyExpanded = false,
    this.onExpansionChanged,
    this.titleMaxLines = 1,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final List<Widget> children;
  final EdgeInsetsGeometry? childrenPadding;
  final bool initiallyExpanded;
  final ValueChanged<bool>? onExpansionChanged;
  final int? titleMaxLines;

  @override
  State<TpExpansionTile> createState() => _TpExpansionTileState();
}

class _TpExpansionTileState extends State<TpExpansionTile>
    with SingleTickerProviderStateMixin {
  late bool _expanded;
  late final AnimationController _chevron;

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void initState() {
    super.initState();
    final Object? stored = widget.key is PageStorageKey<dynamic>
        ? PageStorage.maybeOf(context)?.readState(context)
        : null;
    _expanded = stored is bool ? stored : widget.initiallyExpanded;
    _chevron = AnimationController(
      vsync: this,
      duration: TgMotion.short,
      value: _expanded ? 1 : 0,
    );
  }

  @override
  void dispose() {
    _chevron.dispose();
    super.dispose();
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    if (widget.key is PageStorageKey<dynamic>) {
      PageStorage.maybeOf(context)?.writeState(context, _expanded);
    }
    if (_reduceMotion) {
      _chevron.value = _expanded ? 1 : 0;
    } else {
      unawaited(
        _chevron.animateTo(_expanded ? 1 : 0, curve: TgMotion.easeOutQuint),
      );
    }
    widget.onExpansionChanged?.call(_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final Duration sizeDuration = appAnimationDuration(context, TgMotion.short);

    Widget buildChildrenColumn() {
      final Widget column = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: widget.children,
      );
      if (widget.childrenPadding == null) return column;
      return Padding(padding: widget.childrenPadding!, child: column);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        TpRipple(
          onTap: _toggle,
          pressedScale: 1,
          rippleAlpha: 0.08,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: TpTokens.space4,
              vertical: TpTokens.space3,
            ),
            child: Row(
              children: <Widget>[
                if (widget.leading != null) ...<Widget>[
                  widget.leading!,
                  const SizedBox(width: TpTokens.space3),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        widget.title,
                        maxLines: widget.titleMaxLines,
                        overflow: widget.titleMaxLines == null
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                        style: TpTypography.itemTitle(colors),
                      ),
                      if (widget.subtitle != null)
                        Text(
                          widget.subtitle!,
                          style: TpTypography.itemMeta(colors),
                        ),
                    ],
                  ),
                ),
                if (widget.trailing != null) ...<Widget>[
                  widget.trailing!,
                  const SizedBox(width: TpTokens.space2),
                ],
                // `_chevron` is already driven with `TgMotion.easeOutQuint`,
                // so map it linearly to 0..0.5 turns (no double easing).
                RotationTransition(
                  turns: Tween<double>(begin: 0, end: 0.5).animate(_chevron),
                  child: Icon(
                    TpIcons.expandMore,
                    size: TpTokens.iconM,
                    color: colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (sizeDuration == Duration.zero)
          if (_expanded)
            buildChildrenColumn()
          else
            const SizedBox.shrink()
        else
          AnimatedSize(
            duration: sizeDuration,
            curve: TgMotion.easeOutQuint,
            alignment: Alignment.topCenter,
            child: _expanded
                ? buildChildrenColumn()
                : const SizedBox.shrink(),
          ),
      ],
    );
  }
}
