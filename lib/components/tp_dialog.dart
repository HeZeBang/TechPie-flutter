import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/motion.dart';
import '../utils/tg_springs.dart';
import 'tp_glass_surface.dart';
import 'tp_ripple.dart';
import 'tp_text_field.dart';

/// One footer action of a [TpDialog].
@immutable
class TpDialogAction {
  const TpDialogAction({
    required this.label,
    this.onPressed,
    this.destructive = false,
    this.isDefault = false,
    this.enabled = true,
    this.result,
    this.resultBuilder,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool destructive;

  /// Renders this action with a filled accent capsule for primary confirmation.
  final bool isDefault;

  /// Controls whether this action can be tapped. Defaults to `true` so cancel
  /// actions (`const TpDialogAction(label: '取消')`) and result-returning actions
  /// (`TpDialogAction(label: '完成', result: draft)`) work without dummy
  /// callbacks.
  final bool enabled;

  /// Static value handed back by `Navigator.pop` when this action is chosen.
  final Object? result;

  /// Lazy value evaluated at tap time (preferred when reading live controller
  /// state so rapid input + tap never returns a stale value).
  final Object? Function()? resultBuilder;
}

/// Telegram 12.4.0+ Liquid Glass alert dialog: 24 dp (`TpTokens.radiusL`)
/// frosted glass surface in both light and dark modes, 20 dp content padding,
/// left-aligned 19 sp title, 14.5 sp body, right-aligned capsule action pills.
///
/// Opens with Telegram's [TgSprings.modalOpen] underdamped spring morph and
/// dismisses with [TgSprings.modalClose] critically-damped decay, respecting
/// reduced-motion settings.
class TpDialog extends StatelessWidget {
  const TpDialog({
    super.key,
    this.title,
    this.message,
    this.content,
    required this.actions,
    this.centerContent = false,
    this.scrollable = false,
    this.maxWidth = 380,
    this.semanticLabel,
  });

  final String? title;
  final String? message;
  final Widget? content;
  final List<TpDialogAction> actions;
  final bool centerContent;
  final bool scrollable;
  final double maxWidth;
  final String? semanticLabel;

  static Future<T?> show<T>({
    required BuildContext context,
    String? title,
    String? message,
    Widget? content,
    required List<TpDialogAction> actions,
    bool barrierDismissible = true,
    bool useRootNavigator = true,
    bool centerContent = false,
    bool scrollable = false,
    double maxWidth = 380,
    Rect? sourceRect,
    String? semanticLabel,
  }) {
    return showTgMorphDialog<T>(
      context: context,
      sourceRect: sourceRect,
      barrierDismissible: barrierDismissible,
      useRootNavigator: useRootNavigator,
      barrierLabel: '关闭',
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder: (BuildContext dialogContext) => TpDialog(
        title: title,
        message: message,
        content: content,
        actions: actions,
        centerContent: centerContent,
        scrollable: scrollable,
        maxWidth: maxWidth,
        semanticLabel: semanticLabel,
      ),
    );
  }

  /// Shows a prompt dialog with an inline [TpTextField], validation and submit
  /// handling, returning the trimmed text or `null` when cancelled.
  static Future<String?> showInput({
    required BuildContext context,
    required String title,
    String? message,
    String? initialValue,
    String? hintText,
    String confirmLabel = '确定',
    String cancelLabel = '取消',
    bool obscureText = false,
    TextInputType? keyboardType,
    String? Function(String value)? validator,
    bool barrierDismissible = true,
  }) {
    return show<String>(
      context: context,
      barrierDismissible: barrierDismissible,
      title: title,
      message: message,
      scrollable: true,
      content: _TpDialogInputBody(
        initialValue: initialValue,
        hintText: hintText,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        obscureText: obscureText,
        keyboardType: keyboardType,
        validator: validator,
      ),
      actions: const <TpDialogAction>[],
    );
  }

  void _handle(BuildContext context, TpDialogAction action) {
    if (!action.enabled) return;
    final Object? value = action.resultBuilder != null
        ? action.resultBuilder!()
        : action.result;
    Navigator.of(context).pop(value);
    action.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final TextAlign align = centerContent ? TextAlign.center : TextAlign.start;
    final bool equalTwoButtons = centerContent && actions.length == 2;

    Widget bodyColumn = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: centerContent
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.start,
      children: <Widget>[
        if (title != null)
          Text(
            title!,
            textAlign: align,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w600,
              height: 1.25,
              letterSpacing: -0.3,
              color: colors.textPrimary,
              fontFamilyFallback: TpTypography.fontFamilyFallback,
            ),
          ),
        if (title != null && (message != null || content != null))
          const SizedBox(height: TpTokens.space3),
        if (message != null)
          Text(
            message!,
            textAlign: align,
            style: TpTypography.itemTitle(colors).copyWith(
              fontSize: 14.5,
              fontWeight: FontWeight.w400,
              height: 1.45,
              letterSpacing: 0,
              color: colors.textSecondary,
            ),
          ),
        if (content != null) ...<Widget>[
          const SizedBox(height: TpTokens.space3),
          if (scrollable) content! else Flexible(child: content!),
        ],
      ],
    );

    bodyColumn = Flexible(
      child: scrollable ? SingleChildScrollView(child: bodyColumn) : bodyColumn,
    );

    final EdgeInsets viewInsets = MediaQuery.viewInsetsOf(context);
    final EdgeInsets safePadding = MediaQuery.paddingOf(context);
    final Duration insetDuration = appAnimationDuration(
      context,
      TgMotion.fast,
    );
    final double topMargin = math.max(safePadding.top, TpTokens.space4);
    final double bottomMargin = viewInsets.bottom > 0
        ? viewInsets.bottom + TpTokens.space3
        : math.max(safePadding.bottom, TpTokens.space4);

    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      label: semanticLabel ?? title,
      child: AnimatedPadding(
        padding: EdgeInsets.fromLTRB(
          TpTokens.space5 + viewInsets.left,
          topMargin,
          TpTokens.space5 + viewInsets.right,
          bottomMargin,
        ),
        duration: insetDuration,
        curve: TgMotion.keyboard,
        child: MediaQuery.removeViewInsets(
          context: context,
          removeLeft: true,
          removeTop: true,
          removeRight: true,
          removeBottom: true,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: TpGlassSurface(
                borderRadius: BorderRadius.circular(TpTokens.radiusL),
                alpha: colors.isDark ? 0.82 : 0.88,
                child: Material(
                  type: MaterialType.transparency,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      20,
                      20,
                      20,
                      actions.isEmpty ? 12 : 16,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        bodyColumn,
                        if (actions.isNotEmpty) ...<Widget>[
                          const SizedBox(height: TpTokens.space4),
                          if (equalTwoButtons)
                            Table(
                              columnWidths: const <int, TableColumnWidth>{
                                0: FlexColumnWidth(),
                                1: FixedColumnWidth(TpTokens.space2),
                                2: FlexColumnWidth(),
                              },
                              children: <TableRow>[
                                TableRow(
                                  children: <Widget>[
                                    _TpDialogActionButton(
                                      action: actions[0],
                                      expand: true,
                                      onPressed: () =>
                                          _handle(context, actions[0]),
                                    ),
                                    const SizedBox.shrink(),
                                    _TpDialogActionButton(
                                      action: actions[1],
                                      expand: true,
                                      onPressed: () =>
                                          _handle(context, actions[1]),
                                    ),
                                  ],
                                ),
                              ],
                            )
                          else
                            Align(
                              alignment: Alignment.centerRight,
                              child: Wrap(
                                spacing: TpTokens.space2,
                                runSpacing: TpTokens.space1,
                                alignment: WrapAlignment.end,
                                children: <Widget>[
                                  for (final TpDialogAction action in actions)
                                    _TpDialogActionButton(
                                      action: action,
                                      onPressed: () => _handle(context, action),
                                    ),
                                ],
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
      ),
    );
  }
}

class _TpDialogInputBody extends StatefulWidget {
  const _TpDialogInputBody({
    this.initialValue,
    this.hintText,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.obscureText,
    this.keyboardType,
    this.validator,
  });

  final String? initialValue;
  final String? hintText;
  final String confirmLabel;
  final String cancelLabel;
  final bool obscureText;
  final TextInputType? keyboardType;
  final String? Function(String value)? validator;

  @override
  State<_TpDialogInputBody> createState() => _TpDialogInputBodyState();
}

class _TpDialogInputBodyState extends State<_TpDialogInputBody> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String value = _controller.text;
    final String? error = widget.validator?.call(value);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TpTextField(
          controller: _controller,
          hintText: widget.hintText,
          errorText: _error,
          autofocus: true,
          obscureText: widget.obscureText,
          keyboardType: widget.keyboardType,
          textInputAction: TextInputAction.done,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: TpTokens.space3),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            _TpDialogActionButton(
              action: TpDialogAction(label: widget.cancelLabel),
              onPressed: () => Navigator.of(context).pop(),
            ),
            const SizedBox(width: TpTokens.space1),
            _TpDialogActionButton(
              action: TpDialogAction(label: widget.confirmLabel),
              onPressed: _submit,
            ),
          ],
        ),
      ],
    );
  }
}

class _TpDialogActionButton extends StatelessWidget {
  const _TpDialogActionButton({
    required this.action,
    required this.onPressed,
    this.expand = false,
  });

  final TpDialogAction action;
  final VoidCallback onPressed;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final bool filled = action.isDefault && action.enabled;
    final Color bg = !filled
        ? Colors.transparent
        : action.destructive
        ? colors.dangerRed
        : colors.brand;
    final Color fg = !action.enabled
        ? colors.textMuted
        : filled
        ? colors.onBrand
        : action.destructive
        ? colors.dangerRed
        : colors.brandInk;

    return TpRipple(
      onTap: action.enabled ? onPressed : null,
      color: filled ? colors.onBrand : fg,
      rippleAlpha: 0.12,
      pressedScale: 0.985,
      borderRadius: BorderRadius.circular(TpTokens.radiusPill),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(TpTokens.radiusPill),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 64, minHeight: 40),
          child: Center(
            widthFactor: expand ? null : 1,
            heightFactor: 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: TpTokens.space3 + 2),
              child: Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.1,
                  color: fg,
                  fontFamilyFallback: TpTypography.fontFamilyFallback,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
