import 'package:techpie/services/http_client.dart';
import 'package:techpie/utils/platform.dart';
import 'package:techpie_native_plugin/techpie_native_plugin.dart';

import '../../core/errors/app_failure.dart';
import '../../domain/models/auth_models.dart';
import 'ecard_session_issuer.dart' show IssuedEcardSession;

export 'ecard_session_issuer.dart' show EcardSessionIssuer;

Future<IssuedEcardSession> issueEcardSession(
  String openId,
  EcardOpenIdChannel channel,
) async {
  try {
    final result = await loginEcardViaOpenId(
      openId: openId,
      method: switch (channel) {
        EcardOpenIdChannel.wechat => EcardLoginMethod.wechatOpenId,
        EcardOpenIdChannel.alipay => EcardLoginMethod.alipayOpenId,
      },
      proxy: supportsInAppProxy()
          ? resolveAppProxy(Uri.https('ecard.shanghaitech.edu.cn', '/'))
          : 'SYSTEM',
    );
    return IssuedEcardSession(
      cookie: result.cookie,
      orgId: result.orgId,
      idSerial: result.idSerial,
      cardId: result.cardId,
    );
  } on EcardLoginException catch (error) {
    throw switch (error.error) {
      EcardLoginError.invalidInput => const AppFailure(
          FailureKind.invalidInput,
          '校园卡登录参数无效，请检查 OPENID。',
          code: 'ECARD_LOGIN_INPUT_INVALID',
        ),
      EcardLoginError.authRejected => const AppFailure(
          FailureKind.authenticationExpired,
          '校园卡登录被拒绝，请检查 OPENID。',
          code: 'ECARD_AUTH_REJECTED',
        ),
      EcardLoginError.tls => const AppFailure(
          FailureKind.permissionDenied,
          '校园卡服务器证书校验失败，请检查网络或代理。',
          code: 'AUTH_CERTIFICATE_REJECTED',
        ),
      EcardLoginError.network => const AppFailure(
          FailureKind.network,
          '无法连接校园卡服务器，请检查网络或代理。',
          code: 'AUTH_NETWORK_UNREACHABLE',
          retryable: true,
        ),
      EcardLoginError.timeout => const AppFailure(
          FailureKind.timeout,
          '校园卡登录超时，请重试。',
          code: 'AUTH_NETWORK_TIMEOUT',
          retryable: true,
        ),
      EcardLoginError.unavailable => const AppFailure(
          FailureKind.server,
          '校园卡服务器暂不可用。',
          code: 'AUTH_UPSTREAM_UNAVAILABLE',
          retryable: true,
        ),
      EcardLoginError.protocol ||
      EcardLoginError.internal =>
        const AppFailure(FailureKind.protocol, '校园卡登录响应无效。', code: 'AUTH_RESPONSE_INVALID'),
    };
  } catch (_) {
    throw const AppFailure(
      FailureKind.unavailable,
      '无法加载校园卡登录组件。',
      code: 'AUTH_NATIVE_LOGIN_UNAVAILABLE',
    );
  }
}
