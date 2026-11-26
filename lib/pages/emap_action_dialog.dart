import 'package:flutter/material.dart';

import '../widgets/adaptive_alert_dialog.dart';

Future<bool> confirmEmapAction(
  BuildContext context,
  String action,
  String summary,
) async =>
    await showAdaptiveAlertDialog<bool>(
      context: context,
      title: '确认$action？',
      message: summary,
      actions: [
        const AdaptiveAlertAction<bool>(label: '取消', value: false),
        AdaptiveAlertAction<bool>(
          label: action,
          value: true,
          isDefault: true,
        ),
      ],
    ) ??
    false;
