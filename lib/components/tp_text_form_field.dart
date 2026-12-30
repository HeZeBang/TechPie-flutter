import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tp_text_field.dart';

/// [TpTextField] bound to a [Form], with validator/onSaved support.
///
/// Properly forwards [initialValue] when [controller] is omitted and keeps
/// `FormFieldState` in sync when the clear button is tapped.
class TpTextFormField extends StatelessWidget {
  const TpTextFormField({
    super.key,
    this.initialValue,
    this.controller,
    this.focusNode,
    this.label,
    this.hintText,
    this.helperText,
    this.prefixIcon,
    this.prefixText,
    this.suffixText,
    this.suffix,
    this.validator,
    this.onSaved,
    this.onChanged,
    this.onSubmitted,
    this.autovalidateMode = AutovalidateMode.disabled,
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
    this.showClearButton = true,
    this.forceErrorText,
  });

  final String? initialValue;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? label;
  final String? hintText;
  final String? helperText;
  final IconData? prefixIcon;
  final String? prefixText;
  final String? suffixText;
  final Widget? suffix;
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onSaved;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final AutovalidateMode autovalidateMode;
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
  final bool showClearButton;
  final String? forceErrorText;

  @override
  Widget build(BuildContext context) {
    final String? effectiveInitial = controller?.text ?? initialValue;
    return FormField<String>(
      initialValue: effectiveInitial,
      validator: validator,
      onSaved: onSaved == null ? null : (String? value) => onSaved!(value ?? ''),
      autovalidateMode: autovalidateMode,
      forceErrorText: forceErrorText,
      builder: (FormFieldState<String> field) {
        return TpTextField(
          controller: controller,
          focusNode: focusNode,
          initialValue: controller == null ? initialValue : null,
          label: label,
          hintText: hintText,
          helperText: helperText,
          prefixIcon: prefixIcon,
          prefixText: prefixText,
          suffixText: suffixText,
          suffix: suffix,
          errorText: field.errorText,
          obscureText: obscureText,
          enabled: enabled,
          readOnly: readOnly,
          autofocus: autofocus,
          minLines: minLines,
          maxLines: maxLines,
          maxLength: maxLength,
          textInputAction: textInputAction,
          keyboardType: keyboardType,
          autofillHints: autofillHints,
          inputFormatters: inputFormatters,
          showClearButton: showClearButton,
          onChanged: (String value) {
            field.didChange(value);
            onChanged?.call(value);
          },
          onSubmitted: onSubmitted,
        );
      },
    );
  }
}
