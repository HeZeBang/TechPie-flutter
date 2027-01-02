import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
import 'tp_divider.dart';
import 'tp_icon_button.dart';

/// Unified PieUI text input aligned with Telegram Android
/// (`OutlineTextContainerView`) and Material 3 OutlinedTextField:
///
/// - **Zero layout shift on focus**: the border is painted strictly *inward*
///   via a foreground [CustomPaint] (`1 dp → 2 dp` inner visual compensation)
///   so focusing or showing an error never changes the widget's outer bounds.
/// - **Floating cutout label**: when [label] is provided, it rests inside the
///   field when empty and glides smoothly up into a clean cutout in the top
///   border when focused or populated.
/// - **Built-in presets**: [TpTextField.password], [TpTextField.search]
///   (filled capsule search bar), and [TpTextField.area] (multi-line).
class TpTextField extends StatefulWidget {
  const TpTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.initialValue,
    this.label,
    this.hintText,
    this.helperText,
    this.errorText,
    this.prefixIcon,
    this.prefixText,
    this.suffixText,
    this.suffix,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.obscureText = false,
    this.enabled = true,
    this.readOnly = false,
    this.autofocus = false,
    this.minLines,
    this.maxLines = 1,
    this.maxLength,
    this.textInputAction,
    this.keyboardType,
    this.autofillHints,
    this.inputFormatters,
    this.autocorrect,
    this.enableSuggestions,
    this.smartDashesType,
    this.smartQuotesType,
    this.hintFadeDuration,
    this.showClearButton = true,
    this.semanticLabel,
  }) : elevated = false,
       _isPassword = false,
       _isSearch = false;

  /// Password field with visibility toggle and forwarded [autofillHints].
  const TpTextField.password({
    super.key,
    this.controller,
    this.focusNode,
    this.initialValue,
    this.label,
    this.hintText = '输入密码',
    this.helperText,
    this.errorText,
    this.onChanged,
    this.onSubmitted,
    this.enabled = true,
    this.autofocus = false,
    this.obscureText = true,
    this.maxLength,
    this.textInputAction = TextInputAction.done,
    this.autofillHints = const <String>[AutofillHints.password],
    this.inputFormatters,
    this.semanticLabel,
  }) : prefixIcon = TpIcons.lock,
       prefixText = null,
       suffixText = null,
       suffix = null,
       onClear = null,
       readOnly = false,
       minLines = 1,
       maxLines = 1,
       keyboardType = TextInputType.visiblePassword,
       autocorrect = false,
       enableSuggestions = false,
       smartDashesType = null,
       smartQuotesType = null,
       hintFadeDuration = null,
       showClearButton = false,
       elevated = false,
       _isPassword = true,
       _isSearch = false;

  /// Telegram / Material 3 filled capsule search bar.
  ///
  /// When [elevated] is `true`, renders an elevated floating capsule pill with
  /// soft drop shadow suited for [TpFloatingSearchHost] overlays above
  /// scrolling content.
  const TpTextField.search({
    super.key,
    this.controller,
    this.focusNode,
    this.initialValue,
    this.hintText = '搜索',
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.suffix,
    this.elevated = false,
    this.autofocus = false,
    this.enabled = true,
    this.autocorrect,
    this.enableSuggestions,
    this.showClearButton = true,
    this.textInputAction = TextInputAction.search,
    this.semanticLabel,
  }) : label = null,
       helperText = null,
       errorText = null,
       prefixIcon = TpIcons.search,
       prefixText = null,
       suffixText = null,
       obscureText = false,
       readOnly = false,
       minLines = 1,
       maxLines = 1,
       maxLength = null,
       keyboardType = TextInputType.text,
       autofillHints = null,
       inputFormatters = null,
       smartDashesType = null,
       smartQuotesType = null,
       hintFadeDuration = null,
       _isPassword = false,
       _isSearch = true;

  /// Multi-line outlined text area preset (e.g. feedback, leave reasons).
  const TpTextField.area({
    super.key,
    this.controller,
    this.focusNode,
    this.initialValue,
    this.label,
    this.hintText,
    this.helperText,
    this.errorText,
    this.onChanged,
    this.onSubmitted,
    this.enabled = true,
    this.readOnly = false,
    this.autofocus = false,
    this.minLines = 4,
    this.maxLines = 8,
    this.maxLength,
    this.textInputAction = TextInputAction.newline,
    this.inputFormatters,
    this.semanticLabel,
  }) : prefixIcon = null,
       prefixText = null,
       suffixText = null,
       suffix = null,
       onClear = null,
       obscureText = false,
       keyboardType = TextInputType.multiline,
       autofillHints = null,
       autocorrect = null,
       enableSuggestions = null,
       smartDashesType = null,
       smartQuotesType = null,
       hintFadeDuration = null,
       showClearButton = false,
       elevated = false,
       _isPassword = false,
       _isSearch = false;

  final TextEditingController? controller;
  final FocusNode? focusNode;

  /// Initial text used only when [controller] is null.
  final String? initialValue;
  final String? label;
  final String? hintText;
  final String? helperText;
  final String? errorText;
  final IconData? prefixIcon;
  final String? prefixText;
  final String? suffixText;

  /// Trailing control before the clear button (units, action icon…).
  final Widget? suffix;

  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final bool obscureText;
  final bool enabled;
  final bool readOnly;
  final bool autofocus;
  final int? minLines;
  final int? maxLines;
  final int? maxLength;
  final TextInputAction? textInputAction;
  final TextInputType? keyboardType;
  final Iterable<String>? autofillHints;
  final List<TextInputFormatter>? inputFormatters;
  final bool? autocorrect;
  final bool? enableSuggestions;
  final SmartDashesType? smartDashesType;
  final SmartQuotesType? smartQuotesType;
  final Duration? hintFadeDuration;

  /// Shows a clear button while the field holds text (hidden for passwords).
  final bool showClearButton;

  /// Renders the search capsule with an elevated floating surface and soft
  /// drop shadow (used by [TpFloatingSearchHost] overlays).
  final bool elevated;

  final String? semanticLabel;
  final bool _isPassword;
  final bool _isSearch;

  static const Key clearButtonKey = ValueKey<String>('tp-text-field-clear');

  @override
  State<TpTextField> createState() => _TpTextFieldState();
}

class _TpTextFieldState extends State<TpTextField>
    with TickerProviderStateMixin {
  TextEditingController? _ownedController;
  FocusNode? _ownedFocusNode;
  TextEditingController? _attachedController;
  FocusNode? _attachedFocusNode;
  bool _hovered = false;
  late bool _obscure = widget.obscureText;

  late final AnimationController _focusAnim = AnimationController(
    vsync: this,
    duration: TgMotion.fast,
  );
  late final AnimationController _floatAnim = AnimationController(
    vsync: this,
    duration: TgMotion.fast,
  );

  TextEditingController get _controller =>
      widget.controller ?? _ownedController!;

  FocusNode get _focusNode => widget.focusNode ?? _ownedFocusNode!;

  bool get _shouldFloat =>
      _focusNode.hasFocus ||
      _controller.text.isNotEmpty ||
      (widget.prefixText != null && widget.prefixText!.isNotEmpty);

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void initState() {
    super.initState();
    _attach();
    _focusAnim.value = _focusNode.hasFocus ? 1 : 0;
    _floatAnim.value = _shouldFloat ? 1 : 0;
  }

  void _attach() {
    if (widget.controller == null) {
      _ownedController ??= TextEditingController(text: widget.initialValue);
    }
    if (widget.focusNode == null) {
      _ownedFocusNode ??= FocusNode();
    }
    _attachedController = _controller..addListener(_handleTextChanged);
    _attachedFocusNode = _focusNode..addListener(_handleFocusChanged);
  }

  void _detach({required bool disposeOwned}) {
    _attachedController?.removeListener(_handleTextChanged);
    _attachedFocusNode?.removeListener(_handleFocusChanged);
    _attachedController = null;
    _attachedFocusNode = null;

    if (disposeOwned || widget.controller != null) {
      _ownedController?.dispose();
      _ownedController = null;
    }
    if (disposeOwned || widget.focusNode != null) {
      _ownedFocusNode?.dispose();
      _ownedFocusNode = null;
    }
  }

  @override
  void didUpdateWidget(covariant TpTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.focusNode != widget.focusNode) {
      _detach(disposeOwned: false);
      _attach();
    }
    if (!widget._isPassword && oldWidget.obscureText != widget.obscureText) {
      _obscure = widget.obscureText;
    }
    _syncAnimations();
  }

  @override
  void dispose() {
    _detach(disposeOwned: true);
    _focusAnim.dispose();
    _floatAnim.dispose();
    super.dispose();
  }

  void _syncAnimations() {
    if (!mounted) return;
    final double focusTarget = _focusNode.hasFocus ? 1 : 0;
    final double floatTarget = _shouldFloat ? 1 : 0;
    if (_reduceMotion) {
      _focusAnim.value = focusTarget;
      _floatAnim.value = floatTarget;
    } else {
      unawaited(
        _focusAnim.animateTo(focusTarget, curve: TgMotion.easeOutQuint),
      );
      unawaited(
        _floatAnim.animateTo(floatTarget, curve: TgMotion.easeOutQuint),
      );
    }
  }

  void _handleTextChanged() {
    if (!mounted) return;
    _syncAnimations();
    setState(() {});
  }

  void _handleFocusChanged() {
    if (!mounted) return;
    _syncAnimations();
    setState(() {});
  }

  void _setHovered(bool hovered) {
    if (!widget.enabled || _hovered == hovered) return;
    setState(() => _hovered = hovered);
  }

  void _clear() {
    _controller.clear();
    widget.onChanged?.call('');
    widget.onClear?.call();
    _syncAnimations();
    setState(() {});
  }

  double _measureFloatingLabelWidth(BuildContext context, String text) {
    final TextPainter painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
          fontFamilyFallback: TpTypography.fontFamilyFallback,
        ),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final double width = painter.width;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final Duration animDuration = appAnimationDuration(context, TgMotion.fast);
    final bool focused = _focusNode.hasFocus;
    final bool hasError = widget.errorText != null;
    final bool hasHelper = !hasError && widget.helperText != null;
    final bool hasLabel = widget.label != null && widget.label!.isNotEmpty;
    final bool hasText = _controller.text.isNotEmpty;
    final bool effectiveObscure =
        widget._isPassword ? _obscure : widget.obscureText;
    final bool showClear = widget.showClearButton &&
        hasText &&
        widget.enabled &&
        !widget.readOnly &&
        !effectiveObscure &&
        !widget._isPassword;
    final bool isMultiline = (widget.minLines ?? 1) > 1 ||
        (widget.maxLines != null && widget.maxLines! > 1);
    final double cornerRadius =
        widget._isSearch ? TpTokens.radiusPill : 12.0;

    final double restStrokeWidth = widget._isSearch
        ? (widget.elevated
              ? (colors.isAmoled ? 1.0 : 0.75)
              : (colors.isAmoled
                    ? 0.75
                    : (!colors.isDark
                          ? 0.75
                          : (_hovered ? 0.75 : 0.0))))
        : 1.0;
    final Color restStroke = widget._isSearch
        ? (widget.elevated
              ? (colors.isDark
                    ? colors.divider
                    : colors.textPrimary.withValues(
                        alpha: _hovered ? 0.14 : 0.08,
                      ))
              : (colors.isDark
                    ? (colors.isAmoled || _hovered
                          ? colors.divider
                          : Colors.transparent)
                    : colors.textPrimary.withValues(
                        alpha: _hovered ? 0.12 : 0.06,
                      )))
        : colors.textPrimary.withValues(
            alpha: colors.isDark
                ? (_hovered ? 0.36 : 0.22)
                : (_hovered ? 0.32 : 0.18),
          );
    final Color activeStroke = hasError ? colors.dangerRed : colors.brand;
    final Color baseFill = widget._isSearch
        ? (widget.elevated
              ? (colors.isDark ? colors.surfaceSubtle : colors.surface)
              : (colors.isDark
                    ? colors.surfaceSubtle
                    : Color.alphaBlend(
                        colors.textPrimary.withValues(alpha: 0.065),
                        colors.surfaceSubtle,
                      )))
        : (widget.enabled
              ? colors.surface
              : colors.surfaceSubtle.withValues(alpha: 0.7));
    final Color fillColor = _hovered && widget.enabled
        ? Color.alphaBlend(
            colors.textPrimary.withValues(alpha: colors.isDark ? 0.06 : 0.035),
            baseFill,
          )
        : baseFill;
    final List<BoxShadow>? searchShadows = widget._isSearch && widget.elevated
        ? <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(
                alpha: colors.isDark ? 0.42 : 0.11,
              ),
              blurRadius: colors.isDark ? 20 : 18,
              spreadRadius: -2,
              offset: const Offset(0, 6),
            ),
            BoxShadow(
              color: Colors.black.withValues(
                alpha: colors.isDark ? 0.24 : 0.05,
              ),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ]
        : null;

    final Widget? trailing = widget._isPassword
        ? TpIconButton(
            icon: _obscure ? TpIcons.eye : TpIcons.eyeOff,
            size: 32,
            iconSize: 18,
            tooltip: _obscure ? '显示密码' : '隐藏密码',
            semanticLabel: _obscure ? '显示密码' : '隐藏密码',
            onPressed: widget.enabled
                ? () => setState(() => _obscure = !_obscure)
                : null,
          )
        : widget.suffix;

    final List<TextInputFormatter>? formatters = widget.maxLength == null
        ? widget.inputFormatters
        : <TextInputFormatter>[
            ...?widget.inputFormatters,
            LengthLimitingTextInputFormatter(widget.maxLength),
          ];

    // Hide hint while the floating label rests inside the empty field so the
    // two never overlap.
    final String? effectiveHint =
        hasLabel && !_shouldFloat ? null : widget.hintText;

    final double labelCutoutWidth = hasLabel
        ? _measureFloatingLabelWidth(context, widget.label!)
        : 0;
    final double restingLabelLeft =
        widget.prefixIcon != null ? 44.0 : 14.0;
    const double floatedLabelLeft = 16.0;
    final double minFieldHeight = widget._isSearch
        ? 44.0
        : (isMultiline ? 104.0 : 50.0);

    final Widget innerRow = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minFieldHeight),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: widget._isSearch ? TpTokens.space3 + 2 : 14,
        ),
        child: Row(
          crossAxisAlignment: isMultiline
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: <Widget>[
            if (widget.prefixIcon != null) ...<Widget>[
              Padding(
                padding: EdgeInsets.only(top: isMultiline ? 14 : 0),
                child: Icon(
                  widget.prefixIcon,
                  size: widget._isSearch ? TpTokens.iconM - 2 : TpTokens.iconS + 2,
                  color: hasError
                      ? colors.dangerRed
                      : focused
                      ? colors.brandInk
                      : colors.textMuted,
                ),
              ),
              const SizedBox(width: TpTokens.space2 + 2),
            ],
            if (widget.prefixText != null) ...<Widget>[
              Padding(
                padding: EdgeInsets.only(top: isMultiline ? 13 : 0),
                child: Text(
                  widget.prefixText!,
                  style: TpTypography.itemTitle(colors).copyWith(
                    color: colors.textMuted,
                  ),
                ),
              ),
              const SizedBox(width: TpTokens.space1),
            ],
            Expanded(
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                enabled: widget.enabled,
                readOnly: widget.readOnly,
                autofocus: widget.autofocus,
                obscureText: effectiveObscure,
                autocorrect:
                    widget.autocorrect ??
                    (!effectiveObscure && !widget._isPassword),
                enableSuggestions:
                    widget.enableSuggestions ??
                    (!effectiveObscure && !widget._isPassword),
                smartDashesType: widget.smartDashesType,
                smartQuotesType: widget.smartQuotesType,
                enableIMEPersonalizedLearning:
                    !effectiveObscure && !widget._isPassword,
                minLines: widget.minLines,
                maxLines: effectiveObscure ? 1 : widget.maxLines,
                textInputAction: widget.textInputAction,
                keyboardType: widget.keyboardType,
                autofillHints: widget.autofillHints,
                inputFormatters: formatters,
                cursorColor: hasError ? colors.dangerRed : colors.brand,
                style: TpTypography.itemTitle(colors).copyWith(
                  color: widget.enabled ? colors.textPrimary : colors.textMuted,
                ),
                onChanged: widget.onChanged,
                onSubmitted: widget.onSubmitted,
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: effectiveHint,
                  hintFadeDuration: widget.hintFadeDuration,
                  hintStyle: TpTypography.itemMeta(colors).copyWith(
                    fontSize: 15,
                  ),
                  contentPadding: EdgeInsets.symmetric(
                    vertical: widget._isSearch ? 11 : 14,
                  ),
                ),
              ),
            ),
            if (widget.suffixText != null) ...<Widget>[
              const SizedBox(width: TpTokens.space1),
              Text(
                widget.suffixText!,
                style: TpTypography.itemMeta(colors),
              ),
            ],
            if (!widget._isSearch && trailing != null) ...<Widget>[
              const SizedBox(width: TpTokens.space1),
              trailing,
            ],
            if (!isMultiline && widget.showClearButton && !widget._isPassword)
              AnimatedSwitcher(
                duration: animDuration,
                switchInCurve: TgMotion.easeOutQuint,
                switchOutCurve: TgMotion.easeOutQuint,
                child: showClear
                    ? TpIconButton(
                        key: TpTextField.clearButtonKey,
                        icon: TpIcons.close,
                        size: 28,
                        iconSize: TpTokens.iconS - 2,
                        onPressed: _clear,
                        tooltip: widget._isSearch ? '清除搜索' : '清除',
                        semanticLabel: widget._isSearch ? '清除搜索' : '清除',
                      )
                    : SizedBox(width: widget._isSearch && trailing != null ? 0 : 4),
              ),
            if (widget._isSearch && trailing != null) ...<Widget>[
              if (showClear) const SizedBox(width: TpTokens.space1),
              trailing,
            ],
          ],
        ),
      ),
    );

    final Widget decoratedField = AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[_focusAnim, _floatAnim]),
      builder: (BuildContext context, Widget? child) {
        final double focusT = _focusAnim.value;
        final double floatT = _floatAnim.value;
        final double strokeWidth = widget._isSearch
            ? lerpDouble(restStrokeWidth, 1.5, focusT)!
            : lerpDouble(1.0, 2.0, hasError ? math.max(focusT, 0.7) : focusT)!;
        final Color strokeColor = hasError
            ? colors.dangerRed
            : Color.lerp(restStroke, activeStroke, focusT)!;
        final Color labelColor = hasError
            ? colors.dangerRed
            : Color.lerp(colors.textMuted, colors.brandInk, focusT)!;

        return Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            // Border is painted strictly inside the outer box (CustomPaint),
            // so changing focus stroke 1dp -> 2dp causes 0 px layout shift.
            CustomPaint(
              foregroundPainter: _TpFieldOutlinePainter(
                radius: cornerRadius,
                strokeWidth: strokeWidth,
                color: strokeColor,
                gapStart: hasLabel ? floatedLabelLeft - 4 : 0,
                gapWidth: hasLabel ? (labelCutoutWidth + 8) * floatT : 0,
              ),
              child: AnimatedContainer(
                duration: animDuration,
                curve: TgMotion.easeOutQuint,
                decoration: BoxDecoration(
                  color: fillColor,
                  borderRadius: BorderRadius.circular(cornerRadius),
                  boxShadow: searchShadows,
                ),
                child: child,
              ),
            ),
            if (hasLabel)
              Positioned(
                left: lerpDouble(restingLabelLeft, floatedLabelLeft, floatT),
                top: lerpDouble(isMultiline ? 15.0 : 15.5, -8.0, floatT),
                child: IgnorePointer(
                  child: Text(
                    widget.label!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: lerpDouble(15, 12, floatT),
                      fontWeight: floatT > 0.5 ? FontWeight.w500 : FontWeight.w400,
                      height: 1.2,
                      color: widget.enabled
                          ? labelColor
                          : colors.textMuted.withValues(alpha: 0.65),
                      fontFamilyFallback: TpTypography.fontFamilyFallback,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
      child: innerRow,
    );

    final Widget interactiveField = MouseRegion(
      cursor: widget.enabled ? SystemMouseCursors.text : MouseCursor.defer,
      onEnter: (_) => _setHovered(true),
      onExit: (_) => _setHovered(false),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: widget.enabled ? () => _focusNode.requestFocus() : null,
        child: Padding(
          // Reserve top headroom for the floating cutout label so it never
          // clips against sibling widgets.
          padding: EdgeInsets.only(top: hasLabel ? 8 : 0),
          child: decoratedField,
        ),
      ),
    );

    final bool showFooter = hasError || hasHelper || widget.maxLength != null;
    final int charCount = _controller.text.characters.length;
    final bool overLimit =
        widget.maxLength != null && charCount >= widget.maxLength!;

    final Widget footer = showFooter
        ? Padding(
            padding: const EdgeInsets.fromLTRB(12, 5, 12, 0),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: hasError
                      ? Text(
                          widget.errorText!,
                          style: TpTypography.itemMeta(colors).copyWith(
                            color: colors.dangerRed,
                            fontSize: 12,
                          ),
                        )
                      : hasHelper
                      ? Text(
                          widget.helperText!,
                          style: TpTypography.itemMeta(colors).copyWith(
                            fontSize: 12,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                if (widget.maxLength != null)
                  Text(
                    '$charCount/${widget.maxLength}',
                    style: TpTypography.itemMeta(colors).copyWith(
                      fontSize: 12,
                      color: overLimit
                          ? colors.dangerRed
                          : colors.textMuted,
                      fontFeatures: TpTypography.tabularFigures,
                    ),
                  ),
              ],
            ),
          )
        : const SizedBox.shrink();

    return Semantics(
      label: widget.semanticLabel ?? widget.label,
      textField: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          interactiveField,
          if (animDuration == Duration.zero)
            footer
          else
            AnimatedSize(
              duration: animDuration,
              curve: TgMotion.easeOutQuint,
              alignment: Alignment.topLeft,
              child: footer,
            ),
        ],
      ),
    );
  }
}

/// Paints a rounded outline strictly *inside* the box bounds (deflated by
/// `strokeWidth / 2`) with an optional cutout gap along the top edge for a
/// floating Material 3 / Telegram label.
class _TpFieldOutlinePainter extends CustomPainter {
  const _TpFieldOutlinePainter({
    required this.radius,
    required this.strokeWidth,
    required this.color,
    required this.gapStart,
    required this.gapWidth,
  });

  final double radius;
  final double strokeWidth;
  final Color color;
  final double gapStart;
  final double gapWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || strokeWidth <= 0 || color.a <= 0) return;

    final Rect rect = (Offset.zero & size).deflate(strokeWidth / 2);
    final double r = math.min(radius, math.min(rect.width, rect.height) / 2);
    final Paint paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = color;

    if (gapWidth <= 1) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(r)),
        paint,
      );
      return;
    }

    final double left = rect.left;
    final double top = rect.top;
    final double right = rect.right;
    final double bottom = rect.bottom;
    final double clampedGapStart = gapStart.clamp(left + r, right - r);
    final double clampedGapEnd =
        (clampedGapStart + gapWidth).clamp(clampedGapStart, right - r);

    final Path path = Path()
      ..moveTo(clampedGapEnd, top)
      ..lineTo(right - r, top)
      ..arcToPoint(
        Offset(right, top + r),
        radius: Radius.circular(r),
      )
      ..lineTo(right, bottom - r)
      ..arcToPoint(
        Offset(right - r, bottom),
        radius: Radius.circular(r),
      )
      ..lineTo(left + r, bottom)
      ..arcToPoint(
        Offset(left, bottom - r),
        radius: Radius.circular(r),
      )
      ..lineTo(left, top + r)
      ..arcToPoint(
        Offset(left + r, top),
        radius: Radius.circular(r),
      )
      ..lineTo(clampedGapStart, top);

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _TpFieldOutlinePainter old) =>
      old.radius != radius ||
      old.strokeWidth != strokeWidth ||
      old.color != color ||
      old.gapStart != gapStart ||
      old.gapWidth != gapWidth;
}

/// One row inside a [TpTextFieldGroup].
@immutable
class TpTextFieldGroupItem {
  const TpTextFieldGroupItem({
    this.controller,
    this.focusNode,
    this.hintText,
    this.prefixIcon,
    this.obscureText = false,
    this.enabled = true,
    this.keyboardType,
    this.textInputAction,
    this.autofillHints,
    this.onChanged,
    this.onSubmitted,
    this.suffix,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? hintText;
  final IconData? prefixIcon;
  final bool obscureText;
  final bool enabled;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Widget? suffix;
}

/// Telegram / Material grouped text-field stack: multiple borderless inputs
/// inside one rounded container separated by hairline [TpDivider]s.
class TpTextFieldGroup extends StatelessWidget {
  const TpTextFieldGroup({
    super.key,
    required this.items,
    this.label,
    this.footer,
  });

  final List<TpTextFieldGroupItem> items;
  final String? label;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (label != null) ...<Widget>[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text(
              label!,
              style: TpTypography.itemMeta(colors).copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
        CustomPaint(
          foregroundPainter: _TpFieldOutlinePainter(
            radius: 12,
            strokeWidth: 1,
            color: colors.textPrimary.withValues(
              alpha: colors.isDark ? 0.20 : 0.16,
            ),
            gapStart: 0,
            gapWidth: 0,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ColoredBox(
              color: colors.surface,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  for (var i = 0; i < items.length; i++) ...<Widget>[
                    _groupRow(colors, items[i]),
                    if (i < items.length - 1)
                      TpDivider(
                        indent: items[i].prefixIcon != null ? 44 : 14,
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (footer != null) ...<Widget>[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              footer!,
              style: TpTypography.itemMeta(colors).copyWith(fontSize: 12),
            ),
          ),
        ],
      ],
    );
  }

  Widget _groupRow(TpColors colors, TpTextFieldGroupItem item) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: <Widget>[
          if (item.prefixIcon != null) ...<Widget>[
            Icon(
              item.prefixIcon,
              size: TpTokens.iconS + 2,
              color: colors.textMuted,
            ),
            const SizedBox(width: TpTokens.space2 + 2),
          ],
          Expanded(
            child: TextField(
              controller: item.controller,
              focusNode: item.focusNode,
              enabled: item.enabled,
              obscureText: item.obscureText,
              keyboardType: item.keyboardType,
              textInputAction: item.textInputAction,
              autofillHints: item.autofillHints,
              cursorColor: colors.brand,
              onChanged: item.onChanged,
              onSubmitted: item.onSubmitted,
              style: TpTypography.itemTitle(colors),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: item.hintText,
                hintStyle: TpTypography.itemMeta(colors).copyWith(fontSize: 15),
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
          if (item.suffix != null) item.suffix!,
        ],
      ),
    );
  }
}
