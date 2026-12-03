import 'package:flutter/widgets.dart';

import '../../models/coursebench_models.dart';
import '../../services/coursebench_service.dart';
import '../adaptive_alert_dialog.dart';
import '../adaptive_feedback.dart';
import '../uni_auth_login.dart';

/// Prompts the user to consent to linking/creating their CourseBench account
/// using their active GeekPie SSO identity.
Future<bool> showCourseBenchEnsureDialog(
  BuildContext context,
  CourseBenchService service,
) async {
  final confirmed = await showAdaptiveAlertDialog<bool>(
    context: context,
    title: '关联 CourseBench 账号',
    message:
        '发表评教、点赞或回复前，将使用你当前的 GeekPie 统一身份账号在 CourseBench（coursebench.org）'
        '绑定或创建一个评教账号。仅浏览评教内容不会自动创建账号。',
    actions: const [
      AdaptiveAlertAction<bool>(label: '取消', value: false, isCancel: true),
      AdaptiveAlertAction<bool>(
        label: '同意并关联',
        value: true,
        isDefault: true,
      ),
    ],
  );
  if (confirmed != true || !context.mounted) return false;

  try {
    await service.ensureCasdoorAccount();
    if (context.mounted) {
      showAdaptiveFeedback(
        context: context,
        message: '已关联 CourseBench 账号',
        style: AdaptiveFeedbackStyle.success,
      );
    }
    return true;
  } catch (error) {
    if (context.mounted) {
      showAdaptiveFeedback(
        context: context,
        message: '关联失败：$error',
        style: AdaptiveFeedbackStyle.error,
      );
    }
    return false;
  }
}

/// Ensures the user is signed into GeekPie SSO and linked to CourseBench
/// before executing an interactive write action.
Future<bool> ensureCourseBenchWriteReady(
  BuildContext context,
  CourseBenchService service,
) async {
  if (!service.isLoggedIn) {
    final goLogin = await showAdaptiveAlertDialog<bool>(
      context: context,
      title: '需要登录 GeekPie 账号',
      message: '发表评教、回复或点赞需要先登录 GeekPie 统一身份认证账号。',
      actions: const [
        AdaptiveAlertAction<bool>(label: '取消', value: false, isCancel: true),
        AdaptiveAlertAction<bool>(label: '去登录', value: true, isDefault: true),
      ],
    );
    if (goLogin != true || !context.mounted) return false;
    await startUniAuthLogin(context);
    if (!context.mounted || !service.isLoggedIn) return false;
  }

  try {
    final uid = await service.getMyUserId();
    if (uid > 0) return true;
  } catch (error) {
    if (context.mounted) {
      showAdaptiveFeedback(
        context: context,
        message: '$error',
        style: AdaptiveFeedbackStyle.error,
      );
    }
    return false;
  }

  if (!context.mounted) return false;
  return showCourseBenchEnsureDialog(context, service);
}

/// Executes a CourseBench write action with login/linking preflight and automatic
/// single-retry recovery if the server responds with `AccountNotLinked` (`403` / `35`).
Future<T?> runCourseBenchWrite<T>(
  BuildContext context,
  CourseBenchService service,
  Future<T> Function() action, {
  String? errorPrefix,
}) async {
  final ready = await ensureCourseBenchWriteReady(context, service);
  if (!ready || !context.mounted) return null;

  try {
    return await action();
  } on CourseBenchAccountNotLinkedException {
    if (!context.mounted) return null;
    final linked = await showCourseBenchEnsureDialog(context, service);
    if (!linked || !context.mounted) return null;
    try {
      return await action();
    } catch (retryError) {
      if (context.mounted) {
        showAdaptiveFeedback(
          context: context,
          message: errorPrefix != null ? '$errorPrefix：$retryError' : '$retryError',
          style: AdaptiveFeedbackStyle.error,
        );
      }
      return null;
    }
  } catch (error) {
    if (context.mounted) {
      showAdaptiveFeedback(
        context: context,
        message: errorPrefix != null ? '$errorPrefix：$error' : '$error',
        style: AdaptiveFeedbackStyle.error,
      );
    }
    return null;
  }
}
