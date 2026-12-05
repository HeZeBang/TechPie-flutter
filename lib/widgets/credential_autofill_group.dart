import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../utils/platform.dart' show isAndroid, isIos;

/// Offers existing credentials during third-party sign-in and verification.
class CredentialAutofillGroup extends AutofillGroup {
  const CredentialAutofillGroup({super.key, required super.child})
      : super(onDisposeAction: AutofillContextAction.cancel);

  static void finish({required bool shouldSave}) {
    if (isAndroid() || isIos()) {
      TextInput.finishAutofillContext(shouldSave: shouldSave);
    }
  }

  @override
  AutofillGroupState createState() => _CredentialAutofillGroupState();
}

class _CredentialAutofillGroupState extends AutofillGroupState {
  @override
  TextInputConnection attach(TextInputClient trigger, TextInputConfiguration configuration) {
    if (!isAndroid() || configuration.enableIMEPersonalizedLearning) {
      return super.attach(trigger, configuration);
    }
    // Flutter 3.41.9 drops Android's IME privacy flag when grouping fields.
    return TextInput.attach(trigger, _GroupedInputConfiguration(configuration, autofillClients));
  }
}

class _GroupedInputConfiguration extends TextInputConfiguration {
  _GroupedInputConfiguration(TextInputConfiguration active, this.clients)
      : super(
          viewId: active.viewId,
          inputType: active.inputType,
          readOnly: active.readOnly,
          obscureText: active.obscureText,
          autocorrect: active.autocorrect,
          smartDashesType: active.smartDashesType,
          smartQuotesType: active.smartQuotesType,
          enableSuggestions: active.enableSuggestions,
          enableInteractiveSelection: active.enableInteractiveSelection,
          actionLabel: active.actionLabel,
          inputAction: active.inputAction,
          keyboardAppearance: active.keyboardAppearance,
          textCapitalization: active.textCapitalization,
          autofillConfiguration: active.autofillConfiguration,
          enableIMEPersonalizedLearning: active.enableIMEPersonalizedLearning,
          allowedMimeTypes: active.allowedMimeTypes,
          enableDeltaModel: active.enableDeltaModel,
          hintLocales: active.hintLocales,
        );

  final Iterable<AutofillClient> clients;

  @override
  Map<String, dynamic> toJson() => super.toJson()
    ..['fields'] = [for (final client in clients) client.textInputConfiguration.toJson()];
}
