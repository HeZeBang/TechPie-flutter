import 'package:flutter/widgets.dart';

enum LoginField {
  username([AutofillHints.username]),
  password([AutofillHints.password]);

  const LoginField(this.autofillHints);
  final List<String> autofillHints;
}

/// Opt-in input settings for third-party account and campus card binding.
class LinkedAccountInput {
  const LinkedAccountInput({this.label, this.loginField, this.enableSuggestions = true});

  final String? label;
  final LoginField? loginField;
  final bool enableSuggestions;

  /// Ordinary text fields use Flutter's default empty list. Binding codes and
  /// other exact identifiers opt out of autofill with null.
  static List<String>? textFieldHints(LinkedAccountInput? input) =>
      input == null ? const <String>[] : input.loginField?.autofillHints;

  // Only skip the hint fade when the placeholder and the accessible name
  // would otherwise be announced together as the user starts typing.
  Duration? hintFadeDuration(String placeholder) =>
      (label ?? placeholder) == placeholder ? Duration.zero : null;

  Widget labelField(TextEditingController controller, String placeholder, Widget field) {
    final name = label ?? placeholder;
    if (name != placeholder) return Semantics(label: name, child: field);
    // An empty field already exposes its placeholder to screen readers.
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      child: field,
      builder: (_, value, child) =>
          Semantics(label: value.text.isEmpty ? null : name, child: child),
    );
  }
}
