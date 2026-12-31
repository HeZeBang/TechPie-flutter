import Foundation
#if os(watchOS) || os(macOS)
import TechPieEcardAuth
#endif

struct WatchIssuedSession: Sendable {
  let cookie: String
  let idSerial: String
  let cardID: String
}

typealias WatchSessionIssuer = @Sendable (String, String) async throws -> WatchIssuedSession

enum WatchNativeEcardLogin {
  private struct LoginResponse: Decodable {
    struct Raw: Decodable {
      let cookies: String
      let orgid: String
      let idserial: String
      let cardid: String
    }
    let sid: String
    let token: String
    let raw: Raw
  }

  private static let loginQueue = OperationQueue()

  static let issue: WatchSessionIssuer = { openID, method in
    try Task.checkCancellation()
    guard !openID.utf8.contains(0), !method.utf8.contains(0) else {
      throw WatchOnlineFailure.invalidAccount
    }
    #if os(watchOS) || os(macOS)
    return try await runBlockingLogin {
      guard tp_ecard_abi_version() == 2 else { throw WatchOnlineFailure.invalidResponse }
      var output: UnsafeMutablePointer<CChar>?
      let status = tp_ecard_login_openid(method, openID, "SYSTEM", &output)
      defer { tp_ecard_free(output) }
      switch status {
      case Int32(TP_ECARD_OK.rawValue): break
      case Int32(TP_ECARD_AUTH_REJECTED.rawValue): throw WatchOnlineFailure.authentication
      case Int32(TP_ECARD_TLS.rawValue): throw WatchOnlineFailure.certificate
      case Int32(TP_ECARD_NETWORK.rawValue), Int32(TP_ECARD_TIMEOUT.rawValue):
        throw WatchOnlineFailure.network
      case Int32(TP_ECARD_UNAVAILABLE.rawValue): throw WatchOnlineFailure.server
      case Int32(TP_ECARD_INVALID_INPUT.rawValue): throw WatchOnlineFailure.invalidAccount
      default: throw WatchOnlineFailure.invalidResponse
      }
      guard let output else { throw WatchOnlineFailure.invalidResponse }
      let data = Data(bytes: output, count: strlen(output))
      guard let value = try? JSONDecoder().decode(LoginResponse.self, from: data),
        value.raw.cookies == value.token, value.raw.idserial == value.sid,
        value.raw.orgid == "2" else {
        throw WatchOnlineFailure.invalidResponse
      }
      return WatchIssuedSession(cookie: value.token, idSerial: value.sid, cardID: value.raw.cardid)
    }
    #else
    throw WatchOnlineFailure.invalidAccount
    #endif
  }

  static func runBlockingLogin(
    _ login: @escaping @Sendable () throws -> WatchIssuedSession
  ) async throws -> WatchIssuedSession {
    try Task.checkCancellation()
    // The C call can block until its network timeout. Cancelling the consumer
    // stops waiting immediately while a started call retains ownership of its buffer.
    let results = AsyncStream<Result<WatchIssuedSession, Error>> { continuation in
      let work = BlockOperation {
        continuation.yield(Result(catching: login))
        continuation.finish()
      }
      work.qualityOfService = .utility
      continuation.onTermination = { _ in work.cancel() }
      loginQueue.addOperation(work)
    }
    var iterator = results.makeAsyncIterator()
    guard let result = await iterator.next() else { throw CancellationError() }
    try Task.checkCancellation()
    return try result.get()
  }
}
