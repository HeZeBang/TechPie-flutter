import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../components/tp_dialog.dart';
import '../utils/platform.dart';
import 'macos/macos_native_controls.dart';

class AdaptiveAlertAction<T> {
  const AdaptiveAlertAction({
    required this.label,
    this.value,
    this.isDestructive = false,
    this.isDefault = false,
    this.isCancel = false,
  });

  final String label;
  final T? value;
  final bool isDestructive;
  final bool isDefault;
  final bool isCancel;
}

Future<T?> showAdaptiveAlertDialog<T>({
  required BuildContext context,
  required String title,
  required String message,
  required List<AdaptiveAlertAction<T>> actions,
  bool useRootNavigator = true,
  bool centerContent = false,
  bool useNativeDialog = true,
}) {
  final normalizedActions = _normalizeActions(actions);

  if (useNativeDialog && usesMacOsNativeUiModals()) {
    return _showNativeMacOsAlert<T>(
      context: context,
      title: title,
      message: message,
      actions: normalizedActions,
      useRootNavigator: useRootNavigator,
      centerContent: centerContent,
    );
  }

  final usesIosDialog = useNativeDialog && !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  if (usesIosDialog) {
    return _showNativeIosAlert<T>(
      title: title,
      message: message,
      actions: normalizedActions,
      fallbackContext: context,
    );
  }

  return _showFlutterAlertDialog<T>(
    context: context,
    title: title,
    message: message,
    actions: normalizedActions,
    useRootNavigator: useRootNavigator,
    centerContent: centerContent,
  );
}

List<AdaptiveAlertAction<T>> _normalizeActions<T>(
  List<AdaptiveAlertAction<T>> actions,
) {
  final normalized = [
    for (final action in actions)
      if (action.label.trim().isNotEmpty)
        AdaptiveAlertAction<T>(
          label: action.label.trim(),
          value: action.value,
          isDestructive: action.isDestructive,
          isDefault: action.isDefault,
          isCancel: action.isCancel ||
              (!action.isDefault &&
                  !action.isDestructive &&
                  action.label.trim() == '取消'),
        ),
  ];

  if (normalized.isNotEmpty) return normalized;

  return [AdaptiveAlertAction<T>(label: 'OK', isDefault: true)];
}

Future<T?> _showNativeMacOsAlert<T>({
  required BuildContext context,
  required String title,
  required String message,
  required List<AdaptiveAlertAction<T>> actions,
  bool useRootNavigator = true,
  required bool centerContent,
}) async {
  try {
    final index = await MacosNativeUi.showAlert(
      title: title,
      message: message,
      actions: [
        for (final action in actions)
          <String, Object?>{
            'label': action.label,
            'isDefault': action.isDefault,
            'isCancel': action.isCancel,
            'isDestructive': action.isDestructive,
          },
      ],
    );
    if (index == null || index < 0 || index >= actions.length) return null;
    return actions[index].value;
  } on MissingPluginException {
    if (!context.mounted) return null;
    return _showFlutterAlertDialog<T>(
      context: context,
      title: title,
      message: message,
      actions: actions,
      useRootNavigator: useRootNavigator,
      centerContent: centerContent,
    );
  }
}

Future<T?> _showNativeIosAlert<T>({
  required String title,
  required String message,
  required List<AdaptiveAlertAction<T>> actions,
  required BuildContext fallbackContext,
}) async {
  final result = await CNAlert.show<T>(
    context: fallbackContext,
    title: title,
    message: message,
    actions: [
      for (var i = 0; i < actions.length; i++)
        CNAlertAction<T>(
          label: actions[i].label,
          value: actions[i].value,
          isDestructive: actions[i].isDestructive,
          isCancel: actions[i].isCancel &&
              !actions[i].isDestructive &&
              !actions.take(i).any((action) => action.isCancel),
          isDefault: actions[i].isDefault && !actions.take(i).any((action) => action.isDefault),
        ),
    ],
  );
  return result?.value;
}

Future<T?> _showFlutterAlertDialog<T>({
  required BuildContext context,
  required String title,
  required String message,
  required List<AdaptiveAlertAction<T>> actions,
  bool useRootNavigator = true,
  required bool centerContent,
}) {
  return TpDialog.show<T>(
    context: context,
    title: title,
    message: message.trim().isEmpty ? null : message,
    useRootNavigator: useRootNavigator,
    centerContent: centerContent,
    scrollable: true,
    actions: <TpDialogAction>[
      for (final AdaptiveAlertAction<T> action in actions)
        TpDialogAction(
          label: action.label,
          result: action.value,
          destructive: action.isDestructive,
          isDefault: action.isDefault && !action.isDestructive,
        ),
    ],
  );
}
