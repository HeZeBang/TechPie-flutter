import 'dart:async';

import 'package:casdoor_flutter_sdk/casdoor_flutter_sdk.dart';
import 'package:flutter/widgets.dart';

import '../pages/sync_settings_page.dart';
import '../services/service_provider.dart';
import '../services/sync_service.dart';
import '../services/uni_auth_service.dart';
import 'adaptive_alert_dialog.dart';
import 'adaptive_feedback.dart';
import 'privacy_consent.dart';

final _pendingLogins = Expando<Future<void>>();

/// Opens authentication directly and shares an in-flight login across entries.
Future<void> startUniAuthLogin(BuildContext context) {
  if (!context.mounted) return Future<void>.value();
  final services = ServiceProvider.of(context);
  final auth = services.uniAuthService;
  final pending = _pendingLogins[auth];
  if (pending != null) return pending;
  final operation = _login(context, services, auth).whenComplete(() {
    _pendingLogins[auth] = null;
  });
  _pendingLogins[auth] = operation;
  return operation;
}

Future<void> _login(BuildContext context, ServiceProvider services, UniAuthService auth) async {
  // The policy is accepted before an account is touched: a store review asks for
  // it on the sign-in screen, and every sign-in entry runs through here.
  if (!await ensurePrivacyAccepted(context)) return;
  if (!context.mounted) return;
  final navigator = Navigator.of(context, rootNavigator: true);
  try {
    final tokens = await auth.login(context);
    await services.authService.geekpieLogin(tokens);
    services.scheduleService.requestFetch(force: true);
    unawaited(_offerCloudRestore(navigator, services.syncService));
  } catch (error) {
    // The desktop SDK throws the exception Type; mobile throws an instance.
    if (error is CasdoorAuthCancelledException || error == CasdoorAuthCancelledException) return;
    showAdaptiveFeedback(message: '登录失败：$error', style: AdaptiveFeedbackStyle.error);
  }
}

Future<void> _offerCloudRestore(NavigatorState navigator, SyncService sync) async {
  final generation = sync.sessionGeneration;
  try {
    final needsPassword = sync.enabled
        ? (await sync.pull()).needMasterPassword
        : await sync.probeRemoteBackup();
    if (!needsPassword || !navigator.mounted || sync.sessionGeneration != generation) return;

    final restore = await showAdaptiveAlertDialog<bool>(
      context: navigator.context,
      title: '发现云端备份',
      message: '恢复校园账号绑定后，这台设备会开启云同步。',
      actions: const [
        AdaptiveAlertAction<bool>(label: '稍后', value: false, isCancel: true),
        AdaptiveAlertAction<bool>(label: '恢复', value: true, isDefault: true),
      ],
    );
    if (restore != true || !navigator.mounted || sync.sessionGeneration != generation) return;
    await restoreCloudBackup(navigator.context, sync);
  } catch (_) {
    if (navigator.mounted && sync.sessionGeneration == generation) {
      showAdaptiveFeedback(
        context: navigator.context,
        message: '云同步失败，请在云同步设置中重试。',
        style: AdaptiveFeedbackStyle.error,
      );
    }
  }
}
