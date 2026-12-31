import '../../core/errors/app_failure.dart';
import '../../domain/models/auth_models.dart';

final class IssuedEcardSession {
  const IssuedEcardSession({
    required this.cookie,
    required this.orgId,
    required this.idSerial,
    required this.cardId,
  });
  final String cookie;
  final String orgId;
  final String idSerial;
  final String cardId;
}

typedef EcardSessionIssuer = Future<IssuedEcardSession> Function(
  String openId,
  EcardOpenIdChannel channel,
);

// Selected on targets without Dart FFI.
Future<IssuedEcardSession> issueEcardSession(String openId, EcardOpenIdChannel channel) async {
  throw const AppFailure(
    FailureKind.unavailable,
    '网页版无法使用校园卡原生登录，请在 TechPie 客户端登录。',
    code: 'AUTH_NATIVE_LOGIN_UNAVAILABLE',
  );
}
