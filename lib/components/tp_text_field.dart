import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/motion.dart';
import 'tp_icon_button.dart';

/// Single-line text input with the Telegram field treatment: a rounded filled
/// box whose outline animates from a hairline to a brand focus ring, plus a
/// clear affordance that fades in only while there is text.
class TpTextField extends StatefulWidget {
  const TpTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.label,
    this.hintText,
    this.errorText,
    this.prefixIcon,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.obscureText = false,
    this.enabled = true,
    this.maxLines = 1,
    this.textInputAction,
    this.keyboardType,
    this.showClearButton = true,
    this.semanticLabel,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? label;
  final String? hintText;
  final String? errorText;
  final IconData? prefixIcon;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final bool obscureText;
  final bool enabled;
  final int maxLines;
  final TextInputAction? textInputAction;
  final TextInputType? keyboardType;

  /// Shows a clear button while the field holds text (hidden for passwords).
  final bool showClearButton;
  final String? semanticLabel;

  static const Key clearButtonKey = ValueKey<String>('tp-text-field-clear');

  @override
  State<TpTextField> createState() => _TpTextFieldState();
}

class _TpTextFieldState extends State<TpTextField> {
  TextEditingController? _ownedController;
  FocusNode? _ownedFocusNode;
  bool _hovered = false;

  TextEditingController get _controller =>
      widget.controller ?? _ownedController!;

  FocusNode get _focusNode => widget.focusNode ?? _ownedFocusNode!;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    if (widget.controller == null) {
      _ownedController = TextEditingController();
    }
    if (widget.focusNode == null) {
      _ownedFocusNode = FocusNode();
    }
    _controller.addListener(_handleTextChanged);
    _focusNode.addListener(_handleFocusChanged);
  }

  void _detach() {
    _ownedController?.removeListener(_handleTextChanged);
    _ownedFocusNode?.removeListener(_handleFocusChanged);
    if (widget.controller == null) {
      _ownedController?.dispose();
      _ownedController = null;
    }
    if (widget.focusNode == null) {
      _ownedFocusNode?.dispose();
      _ownedFocusNode = null;
    }
  }

  @override
  void didUpdateWidget(covariant TpTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.focusNode != widget.focusNode) {
      _detach();
      _attach();
    }
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  void _handleTextChanged() {
    if (mounted) setState(() {});
  }

  void _handleFocusChanged() {
    if (mounted) setState(() {});
  }

  void _setHovered(bool hovered) {
    if (!widget.enabled || _hovered == hovered) return;
    setState(() => _hovered = hovered);
  }

  void _clear() {
    _controller.clear();
    widget.onClear?.call();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final bool focused = _focusNode.hasFocus;
    final bool hasError = widget.errorText != null;
    final bool hasText = _controller.text.isNotEmpty;
    final bool showClear = widget.showClearButton &&
        hasText &&
        widget.enabled &&
        !widget.obscureText;

    final Color borderColor = hasError
        ? colors.dangerRed
        : focused
        ? colors.brand
        : colors.textPrimary.withValues(
            alpha: colors.isDark
                ? (_hovered ? 0.34 : 0.20)
                : (_hovered ? 0.24 : 0.12),
          );
    final Color fillColor = _hovered && widget.enabled
        ? Color.alphaBlend(
            colors.textPrimary.withValues(alpha: colors.isDark ? 0.06 : 0.04),
            colors.surfaceSubtle,
          )
        : colors.surfaceSubtle;

    final Widget fieldContent = AnimatedContainer(
      duration: TgMotion.fast,
      curve: TgMotion.easeOutQuint,
      padding: const EdgeInsets.symmetric(horizontal: TpTokens.space3),
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(TpTokens.radiusS),
        border: Border.all(color: borderColor, width: focused ? 1.5 : 1),
      ),
      child: Row(
        children: [
          if (widget.prefixIcon != null) ...[
            Icon(
              widget.prefixIcon,
              size: TpTokens.iconS,
              color: focused ? colors.brandInk : colors.textMuted,
            ),
            const SizedBox(width: TpTokens.space2),
          ],
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              enabled: widget.enabled,
              obscureText: widget.obscureText,
              maxLines: widget.maxLines,
              textInputAction: widget.textInputAction,
              keyboardType: widget.keyboardType,
              style: TpTypography.itemTitle(colors),
              onChanged: widget.onChanged,
              onSubmitted: widget.onSubmitted,
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: widget.hintText,
                hintStyle: TpTypography.itemMeta(colors),
                contentPadding: const EdgeInsets.symmetric(
                  vertical: TpTokens.space3 + 1,
                ),
              ),
            ),
          ),
          AnimatedSwitcher(
            duration: TgMotion.fast,
            switchInCurve: TgMotion.easeOutQuint,
            switchOutCurve: TgMotion.easeOutQuint,
            child: showClear
                ? TpIconButton(
                    key: TpTextField.clearButtonKey,
                    icon: TpIcons.close,
                    size: 28,
                    iconSize: TpTokens.iconS - 2,
                    onPressed: _clear,
                    semanticLabel: '清除',
                  )
                : const SizedBox(width: TpTokens.space1),
          ),
        ],
      ),
    );

    final Widget field = MouseRegion(
      cursor: widget.enabled ? SystemMouseCursors.text : MouseCursor.defer,
      onEnter: (_) => _setHovered(true),
      onExit: (_) => _setHovered(false),
      child: fieldContent,
    );

    return Semantics(
      label: widget.semanticLabel ?? widget.label,
      textField: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.label != null) ...[
            Text(widget.label!, style: TpTypography.itemMeta(colors)),
            const SizedBox(height: TpTokens.space1),
          ],
          field,
          AnimatedSize(
            duration: TgMotion.fast,
            curve: TgMotion.easeOutQuint,
            alignment: Alignment.topLeft,
            child: hasError
                ? Padding(
                    padding: const EdgeInsets.only(
                      top: TpTokens.space1,
                      left: TpTokens.space1,
                    ),
                    child: Text(
                      widget.errorText!,
                      style: TpTypography.itemMeta(
                        colors,
                      ).copyWith(color: colors.dangerRed),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}
