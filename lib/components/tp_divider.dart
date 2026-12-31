import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';

/// Hairline horizontal or vertical separator themed with [TpColors.divider].
///
/// Keeps divider thickness (`0.5 dp`) and color uniform across cards, sheets,
/// menus and grouped lists without repeating bare `Divider(...)` literals.
class TpDivider extends StatelessWidget {
  const TpDivider({
    super.key,
    this.indent = 0,
    this.endIndent = 0,
    this.thickness = 0.5,
    this.height,
    this.color,
  }) : _vertical = false,
       width = null;

  const TpDivider.vertical({
    super.key,
    this.indent = 0,
    this.endIndent = 0,
    this.thickness = 0.5,
    this.width,
    this.color,
  }) : _vertical = true,
       height = null;

  final double indent;
  final double endIndent;
  final double thickness;
  final double? height;
  final double? width;
  final Color? color;
  final bool _vertical;

  @override
  Widget build(BuildContext context) {
    final Color resolvedColor = color ?? context.tpColors.divider;
    if (_vertical) {
      return VerticalDivider(
        width: width ?? thickness,
        thickness: thickness,
        indent: indent,
        endIndent: endIndent,
        color: resolvedColor,
      );
    }
    return Divider(
      height: height ?? thickness,
      thickness: thickness,
      indent: indent,
      endIndent: endIndent,
      color: resolvedColor,
    );
  }
}
