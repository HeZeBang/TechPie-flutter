import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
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
    this.enabled = true,
    this.result,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool destructive;

  /// Controls whether this action can be tapped. Defaults to `true` so cancel
  /// actions (`const TpDialogAction(label: '取消')`) and result-returning actions
  /// (`TpDialogAction(label: '完成', result: draft)`) work without dummy
  /// callbacks.
  final bool enabled;

  /// Value handed back by `Navigator.pop` when this action is chosen.
  final Object? result;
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
    this.semanticLabel,
  });

  final String? title;
  final String? message;
  final Widget? content;
  final List<TpDialogAction> actions;
  final String? semanticLabel;

  static Future<T?> show<T>({
    required BuildContext context,
    String? title,
    String? message,
    Widget? content,
    required List<TpDialogAction> actions,
    bool barrierDismissible = true,
    Rect? sourceRect,
    String? semanticLabel,
  }) {
    return showTgMorphDialog<T>(
      context: context,
      sourceRect: sourceRect,
      barrierDismissible: barrierDismissible,
      barrierLabel: '关闭',
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder: (BuildContext dialogContext) => TpDialog(
        title: title,
        message: message,
        content: content,
        actions: actions,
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
    Navigator.of(context).pop(action.result);
    action.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;

    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      label: semanticLabel ?? title,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: TpTokens.space5),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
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
                    actions.isEmpty ? 12 : 12,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (title != null)
                        Text(
                          title!,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                            height: 1.25,
                            letterSpacing: -0.3,
                            color: colors.textPrimary,
                            fontFamilyFallback: TpTypography.fontFamilyFallback,
                          ),
                        ),
                      if (title != null &&
                          (message != null || content != null))
                        const SizedBox(height: TpTokens.space3),
                      if (message != null)
                        Text(
                          message!,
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
                        content!,
                      ],
                      if (actions.isNotEmpty) ...<Widget>[
                        const SizedBox(height: TpTokens.space3),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Wrap(
                            spacing: TpTokens.space1,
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
  const _TpDialogActionButton({required this.action, required this.onPressed});

  final TpDialogAction action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final Color color = !action.enabled
        ? colors.textMuted
        : action.destructive
        ? colors.dangerRed
        : colors.brandInk;

    return TpRipple(
      onTap: action.enabled ? onPressed : null,
      color: color,
      rippleAlpha: 0.12,
      pressedScale: 0.985,
      borderRadius: BorderRadius.circular(TpTokens.radiusPill),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 64, minHeight: 40),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: TpTokens.space3),
            child: Text(
              action.label,
              maxLines: 1,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.1,
                color: color,
                fontFamilyFallback: TpTypography.fontFamilyFallback,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
