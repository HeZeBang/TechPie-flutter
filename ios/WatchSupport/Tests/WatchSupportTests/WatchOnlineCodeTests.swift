import XCTest
@testable import WatchSupport

final class WatchOnlineCodeTests: XCTestCase {
  private func account(method: String = "wechat_openid") -> WatchOnlineAccount {
    WatchOnlineAccount(openID: "SYNTHETIC_OPENID_0123456789", method: method,
      idSerial: "SYNTHETIC-CARD", cardID: "SYNTHETIC-CARD-ID")
  }

  private func fixture() throws -> WatchSnapshot {
    let url = Bundle.module.url(forResource: "dart-grant", withExtension: "json", subdirectory: "Fixtures")!
    return try JSONDecoder().decode(WatchSnapshot.self, from: Data(contentsOf: url))
  }

  func testCipherMatchesExistingDartAndOpenSSLVector() throws {
    let json = Data("{\"code\":\"abc\",\"n\":1}".utf8)
    let envelope = try WatchEcardCipher.encodeJSON(json, key: "AbCdEfGhIjKlMnOp")
    XCTAssertEqual(envelope, "jIhGfEdCbApOnMlKxon/WjfDlQ4cQy8wUg4Iz8a71vR0PtdnPN+VpQ3WT3k=")
    let decoded = try WatchEcardCipher.decodeEnvelope(envelope)
    XCTAssertEqual(decoded["code"] as? String, "abc")
    XCTAssertEqual(decoded["n"] as? Int, 1)
    for invalid in ["short", "jIhGfEdCbApOnMlK***", "jIhGfEdCbApOnMlKAAAA", "****************AAAA"] {
      XCTAssertThrowsError(try WatchEcardCipher.decodeEnvelope(invalid))
    }
  }

  func testSnapshotPersistsOnlineAccountAndRejectsMismatchedOrRevokedParameters() throws {
    var snapshot = try fixture()
    XCTAssertNil(snapshot.onlineAccount)
    snapshot.onlineAccount = account()
    snapshot.subject = account().subject
    try snapshot.validate()
    let encoded = try JSONEncoder().encode(snapshot)
    let restored = try JSONDecoder().decode(WatchSnapshot.self, from: encoded)
    XCTAssertEqual(restored.onlineAccount, account())
    var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    XCTAssertNil(legacy["onlineAccount"], "An older companion must be able to decode the card without native login")
    var oldAccount = try XCTUnwrap(legacy.removeValue(forKey: "nativeOnlineAccount") as? [String: Any])
    oldAccount["sessionEndpoint"] = "https://legacy.invalid"
    legacy["onlineAccount"] = oldAccount
    let migrated = try JSONDecoder().decode(WatchSnapshot.self, from: JSONSerialization.data(withJSONObject: legacy))
    XCTAssertEqual(migrated, restored)
    snapshot.onlineAccount?.idSerial = "ANOTHER-STUDENT"
    XCTAssertThrowsError(try snapshot.validate())
    snapshot.onlineAccount = account()
    snapshot.subject = "OTHER"
    XCTAssertThrowsError(try snapshot.validate())
    snapshot.enabled = false; snapshot.card = nil; snapshot.credential = nil; snapshot.subject = nil
    XCTAssertThrowsError(try snapshot.validate())
    snapshot.onlineAccount = nil
    try snapshot.validate()
  }

  func testCancellingNativeLoginReturnsBeforeTheBlockingCallFinishes() async {
    let started = expectation(description: "Native call started")
    let cancelled = expectation(description: "Caller received cancellation")
    let release = DispatchSemaphore(value: 0)
    let task = Task {
      do {
        _ = try await WatchNativeEcardLogin.runBlockingLogin {
          started.fulfill()
          release.wait()
          throw WatchOnlineFailure.network
        }
        XCTFail("Cancelled login returned a session")
      } catch is CancellationError { cancelled.fulfill() }
      catch { XCTFail("Unexpected error: \(error)") }
    }
    await fulfillment(of: [started], timeout: 5)
    task.cancel()
    await fulfillment(of: [cancelled], timeout: 5)
    release.signal()
    await task.value
  }

  func testRejectedOpenIDIsNotRetried() async throws {
    let rejected = Reply.login(.failure(.authentication))
    let transport = ScriptedTransport([rejected, rejected])
    do {
      _ = try await transport.client(for: account()).fetchCard()
      XCTFail("Expected login failure")
    } catch let error as WatchOnlineFailure { XCTAssertEqual(error, .authentication) }
    let calls = await transport.callCount
    XCTAssertEqual(calls, 1)
  }

  func testWatchAcquiresOwnSessionAndRequestsEncryptedCodeWithoutPhoneCookie() async throws {
    for (method, userType, subject) in [
      ("wechat_openid", "8", "cc64076d7631233ac425307f95e1fa9752723c78efdc9632e2adf7465b229d96"),
      ("alipay_openid", "18", "4bd16fe8924f3ef8971b92b18e7286541b10b33b3e61947178b5066a300d1bc2")
    ] {
      XCTAssertEqual(account(method: method).subject, subject)
      let transport = ScriptedTransport([.session(), .quota(), .code()])
      let client = transport.client(for: account(method: method))
      let frame = try await client.generate()
      XCTAssertEqual(frame.balanceFen, 12860)
      XCTAssertEqual(frame.matrix.modules, try OfflineCode.qr(Data(strictHex: "5638A1B2C3D4")).modules)
      let requests = await transport.requests
      let logins = await transport.logins
      XCTAssertEqual(logins.map { $0.openID }, [account().openID])
      XCTAssertEqual(logins.map { $0.method }, [method])
      XCTAssertEqual(requests.map { $0.url!.path }, ["/virtualcard/openQrcodeQuotaModify", "/offlineCode/openVirtualcard"])
      let code = try XCTUnwrap(requests.last)
      XCTAssertEqual(code.value(forHTTPHeaderField: "Cookie"), "JSESSIONID=watch-only")
      XCTAssertEqual(code.value(forHTTPHeaderField: "orgid"), "2")
      let envelope = try JSONSerialization.jsonObject(with: code.httpBody!) as! [String: String]
      let payload = try WatchEcardCipher.decodeEnvelope(envelope["datajson"]!)
      XCTAssertEqual(payload["openid"] as? String, account().openID)
      XCTAssertEqual(payload["usertype"] as? String, userType)
    }
  }

  func testSessionIsReusedThenRenewedAfterThirtyMinutesIdle() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .code(), .code(), .session(), .quota(), .code()])
    let client = transport.client(for: account())
    let now = Date()
    _ = try await client.generate(now: now)
    _ = try await client.generate(now: now.addingTimeInterval(60))
    _ = try await client.generate(now: now.addingTimeInterval(1860))
    let logins = await transport.logins
    let requests = await transport.requests
    XCTAssertEqual(logins.count, 2)
    XCTAssertEqual(requests.count, 5)
  }

  func testCardRefreshUsesOwnSessionAndSharesItWithCodeGeneration() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .card(), .code(),
      .card(name: "更新后的姓名", balance: "92.07", status: "挂失")])
    let client = transport.client(for: account())
    let card = try await client.fetchCard()
    XCTAssertEqual(card.name, "合成用户")
    XCTAssertEqual(card.studentID, "SYNTHETIC-CARD")
    XCTAssertEqual(card.balanceFen, 12860)
    XCTAssertTrue(card.permitsPayment)
    XCTAssertNotNil(card.updatedAt)
    let initialRequests = await transport.requests
    XCTAssertEqual(initialRequests.map { $0.url!.path }, ["/virtualcard/openQrcodeQuotaModify", "/myaccount/openMyAccountApp"])

    _ = try await client.generate()
    let updated = try await client.fetchCard()
    XCTAssertEqual(updated.name, "更新后的姓名")
    XCTAssertEqual(updated.balanceFen, 9207)
    XCTAssertFalse(updated.permitsPayment)
    let requests = await transport.requests
    let logins = await transport.logins
    XCTAssertEqual(logins.count, 1, "Refreshing card data and codes must reuse the watch login")
    XCTAssertEqual(requests.count, 4)
    XCTAssertTrue(requests.allSatisfy { $0.value(forHTTPHeaderField: "Cookie") == "JSESSIONID=watch-only" })
  }

  func testCardRefreshRejectsAnotherStudent() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .card(student: "OTHER")])
    do {
      _ = try await transport.client(for: account()).fetchCard()
      XCTFail("Another student's card was accepted")
    } catch let error as WatchOnlineFailure { XCTAssertEqual(error, .identityMismatch) }
  }

  func testCardRefreshKeepsTheCodeUntilAuthenticationIsRenewed() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .code(), .card(),
      .http(401), .session(), .quota(), .card(), .code(), .session(), .quota(), .card()])
    let client = transport.client(for: account())
    let frame = try await client.generate()
    _ = try await client.fetchCard()
    let resumable = await client.canResume(frame)
    XCTAssertTrue(resumable, "Refreshing card information must retain an unused online code")

    _ = try await client.fetchCard()
    let afterRenewal = await client.canResume(frame)
    XCTAssertFalse(afterRenewal, "Authentication renewal invalidates the old code even if the cookie string is reused")

    // A clock adjustment also reacquires a session without an HTTP 401.
    let earlier = Date().addingTimeInterval(-1)
    let replacement = try await client.generate()
    _ = try await client.fetchCard(now: earlier)
    let afterClockAdjustment = await client.canResume(replacement)
    XCTAssertFalse(afterClockAdjustment, "Every authentication reset must invalidate the retained code")
    let requests = await transport.requests
    XCTAssertEqual(requests.filter { $0.url!.path == "/offlineCode/openVirtualcard" }.count, 2)
  }

  func testUnauthorizedCodeRefreshesSessionOnce() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .http(401),
      .session(cookie: "JSESSIONID=renewed-watch"), .quota(), .code()])
    _ = try await transport.client(for: account()).generate()
    let requests = await transport.requests
    let logins = await transport.logins
    XCTAssertEqual(logins.count, 2)
    XCTAssertEqual(requests.last?.value(forHTTPHeaderField: "Cookie"), "JSESSIONID=renewed-watch")
    let rejected = ScriptedTransport([.session(), .quota(), .http(401), .session(), .quota(), .http(401)])
    do {
      _ = try await rejected.client(for: account()).generate()
      XCTFail("Repeated authentication failure produced a code")
    } catch let error as WatchOnlineFailure { XCTAssertEqual(error, .authentication) }
    let failedCalls = await rejected.callCount
    XCTAssertEqual(failedCalls, 6)
  }

  func testIdentityMismatchNeverProducesCodeOrBecomesOfflineFallback() async throws {
    for responses in [[Reply.session(student: "OTHER")], [.session(), .quota(student: "OTHER")],
      [.session(), .quota(), .code(student: "OTHER")]] {
      let transport = ScriptedTransport(responses)
      do {
        _ = try await transport.client(for: account()).generate()
        XCTFail("Identity mismatch was accepted")
      } catch let error as WatchOnlineFailure {
        XCTAssertEqual(error, .identityMismatch)
        XCTAssertFalse(error.permitsOfflineFallback)
      }
    }
  }

  func testNetworkAndServerFailuresPermitFallbackButBusinessRejectionDoesNot() async throws {
    for (reply, expected, permitsFallback) in [(Reply.network, WatchOnlineFailure.network, true),
      (.http(503), .server, true), (.http(302), .server, true),
      (.body(["success": false, "message": "校园卡挂失"]), .rejected, false)] {
      let transport = ScriptedTransport([.session(), .quota(), reply])
      do {
        _ = try await transport.client(for: account()).generate()
        XCTFail("Failed response produced a code")
      } catch let error as WatchOnlineFailure {
        XCTAssertEqual(error, expected)
        XCTAssertEqual(error.permitsOfflineFallback, permitsFallback)
      }
    }
    XCTAssertFalse(WatchOnlineFailure.rejected.permitsOfflineFallback)
    XCTAssertFalse(WatchOnlineFailure.notActivated.permitsOfflineFallback)
  }

  func testConcurrentRefreshesShareOneLoginAndOneCodeRequest() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .code()], slow: true)
    let client = transport.client(for: account())
    async let first = client.generate()
    async let second = client.generate()
    let (a, b) = try await (first, second)
    XCTAssertEqual(a.matrix.modules, b.matrix.modules)
    let callCount = await transport.callCount
    XCTAssertEqual(callCount, 3)
  }

  func testPollingUsesTheWatchSessionAndPreventsConsumedCodeReuse() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .code(), .payment(), .code()])
    let client = transport.client(for: account())
    let frame = try await client.generate()
    let result = try await client.poll(frame)
    XCTAssertEqual(result, .completed(amountFen: 880))
    let requests = await transport.requests
    let callCount = await transport.callCount
    XCTAssertEqual(callCount, 4)
    let request = requests[2]
    XCTAssertEqual(request.url?.path, "/virtualcard/queryOrderStatus")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), requests[1].value(forHTTPHeaderField: "Cookie"))
    XCTAssertEqual(request.timeoutInterval, 6)
    let envelope = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: String]
    let payload = try WatchEcardCipher.decodeEnvelope(envelope["datajson"]!)
    XCTAssertEqual(payload["paycode"] as? String, "SYNTHETIC-PAYCODE")
    XCTAssertEqual(payload["openid"] as? String, account().openID)
    let repeated = try await client.poll(frame)
    XCTAssertEqual(repeated, .expired)
    let afterRepeat = await transport.callCount
    XCTAssertEqual(afterRepeat, 4, "A consumed code cannot confirm payment twice")
    do { _ = try await client.generate(); XCTFail("A consumed code was displayed again") }
    catch let error as WatchOnlineFailure { XCTAssertEqual(error, .invalidResponse) }
  }

  func testExpiredOrReplacedCodeIsNeverPolled() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .code(), .code()])
    let client = transport.client(for: account())
    let old = try await client.generate()
    let expired = try await client.poll(old, now: old.expiresAt)
    XCTAssertEqual(expired, .expired)
    _ = try await client.generate()
    let replaced = try await client.poll(old)
    XCTAssertEqual(replaced, .expired)
    let callCount = await transport.callCount
    XCTAssertEqual(callCount, 4)
  }

  func testConcurrentChecksShareOneResultRequest() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .code(), .pending()], slow: true)
    let client = transport.client(for: account())
    let frame = try await client.generate()
    async let first = client.poll(frame)
    async let second = client.poll(frame)
    let (a, b) = try await (first, second)
    XCTAssertEqual(a, .pending); XCTAssertEqual(b, .pending)
    let callCount = await transport.callCount
    XCTAssertEqual(callCount, 4)
  }

  func testFinalCheckFindsLatePaymentUsingTheOriginalSessionOnce() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .code(), .pending(), .payment()])
    let client = transport.client(for: account())
    let frame = try await client.generate()
    let earlier = try await client.poll(frame, now: frame.generatedAt.addingTimeInterval(20))
    XCTAssertEqual(earlier, .pending)
    let expired = try await client.poll(frame, now: frame.expiresAt)
    XCTAssertEqual(expired, .expired)
    let final = try await client.finishChecking(frame, now: frame.expiresAt.addingTimeInterval(0.1))
    XCTAssertEqual(final, .completed(amountFen: 880))
    let repeated = try await client.finishChecking(frame)
    XCTAssertEqual(repeated, .expired)
    let requests = await transport.requests
    let callCount = await transport.callCount
    XCTAssertEqual(callCount, 5)
    XCTAssertEqual(requests.last?.url?.path, "/virtualcard/queryOrderStatus")
    XCTAssertEqual(requests.last?.value(forHTTPHeaderField: "Cookie"), "JSESSIONID=watch-only")
  }

  func testManualReplacementChecksBeforeExpiryAndReleasesTheOldLease() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .code(), .pending(), .code()])
    let client = transport.client(for: account())
    let frame = try await client.generate()
    let result = try await client.finishChecking(frame)
    XCTAssertEqual(result, .pending)
    let old = try await client.poll(frame)
    XCTAssertEqual(old, .expired)
    _ = try await client.generate()
    let requests = await transport.requests
    XCTAssertEqual(requests.map { $0.url!.path }, ["/virtualcard/openQrcodeQuotaModify", "/offlineCode/openVirtualcard",
      "/virtualcard/queryOrderStatus", "/offlineCode/openVirtualcard"])
  }

  func testFinalCheckCannotQueryBeyondItsGracePeriodOrReauthenticate() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .code(), .http(401)])
    let client = transport.client(for: account())
    let frame = try await client.generate()
    let late = try await client.finishChecking(frame,
      now: frame.expiresAt.addingTimeInterval(WatchPaymentSchedule.pollTimeout))
    XCTAssertEqual(late, .expired)
    do { _ = try await client.finishChecking(frame); XCTFail("Authentication failure returned a result") }
    catch let error as WatchOnlineFailure { XCTAssertEqual(error, .authentication) }
    let callCount = await transport.callCount
    XCTAssertEqual(callCount, 4)
  }

  func testFinalCheckUsesOnlyTheRemainingDeadlineAndCancelsSlowRequest() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .code(), .stall])
    let client = transport.client(for: account())
    let frame = try await client.generate()
    let started = ProcessInfo.processInfo.systemUptime
    do {
      _ = try await client.finishChecking(frame, now: frame.expiresAt.addingTimeInterval(5.95))
      XCTFail("A stalled final check returned a result")
    } catch let error as WatchOnlineFailure { XCTAssertEqual(error, .network) }
    XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 1)
    let repeated = try await client.finishChecking(frame)
    XCTAssertEqual(repeated, .expired)
    let requests = await transport.requests
    let callCount = await transport.callCount
    XCTAssertEqual(callCount, 4)
    XCTAssertGreaterThan(requests.last!.timeoutInterval, 0)
    XCTAssertLessThan(requests.last!.timeoutInterval, 0.1)
  }

  func testCancellingAJoinedGenerationAlsoCancelsTheSharedRequest() async throws {
    let started = expectation(description: "Generation is waiting for transport")
    let transport = ScriptedTransport([.session(), .session(), .quota(), .code()], holdFirst: started)
    let client = transport.client(for: account())
    let first = Task { try await client.generate() }
    await fulfillment(of: [started], timeout: 5)
    let joined = Task { try await client.generate() }
    try await Task.sleep(for: .milliseconds(50))
    joined.cancel()
    await transport.releaseFirst()
    for task in [first, joined] {
      do { _ = try await task.value; XCTFail("Cancelled shared generation produced a code") }
      catch is CancellationError {}
    }
    _ = try await client.generate()
    let callCount = await transport.callCount
    XCTAssertEqual(callCount, 4)
  }

  func testCancellingAJoinedCheckAlsoCancelsTheSharedRequest() async throws {
    let started = expectation(description: "Result check is waiting for transport")
    let transport = ScriptedTransport([.session(), .quota(), .code(), .pending(), .pending()],
      holdFirst: started, holdRequest: 4)
    let client = transport.client(for: account())
    let frame = try await client.generate()
    let first = Task { try await client.poll(frame) }
    await fulfillment(of: [started], timeout: 5)
    let joined = Task { try await client.poll(frame) }
    try await Task.sleep(for: .milliseconds(50))
    joined.cancel()
    await transport.releaseFirst()
    for task in [first, joined] {
      do { _ = try await task.value; XCTFail("Cancelled shared query returned a result") }
      catch is CancellationError {}
    }
    let retry = try await client.poll(frame)
    XCTAssertEqual(retry, .pending)
    let callCount = await transport.callCount
    XCTAssertEqual(callCount, 5)
  }

  func testPollAuthenticationFailureDoesNotLoginAndReplayOldCode() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .code(), .http(401), .session(), .quota(), .code()])
    let client = transport.client(for: account())
    let frame = try await client.generate()
    do { _ = try await client.poll(frame); XCTFail("Unexpected payment result") }
    catch let error as WatchOnlineFailure { XCTAssertEqual(error, .authentication) }
    let beforeRefresh = await transport.callCount
    XCTAssertEqual(beforeRefresh, 4)
    _ = try await client.generate()
    let old = try await client.poll(frame)
    XCTAssertEqual(old, .expired)
    let callCount = await transport.callCount
    XCTAssertEqual(callCount, 7)
  }

  func testTransientPollingFailureKeepsCodeLeaseForLaterCheck() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .code(), .network, .pending()])
    let client = transport.client(for: account())
    let frame = try await client.generate()
    do { _ = try await client.poll(frame); XCTFail("Network failure confirmed a result") }
    catch let error as WatchOnlineFailure { XCTAssertEqual(error, .network) }
    let later = try await client.poll(frame)
    XCTAssertEqual(later, .pending)
    let callCount = await transport.callCount
    XCTAssertEqual(callCount, 5)
  }

  func testSlowCheckTimesOutAndCancelsItsRequest() async throws {
    let finished = expectation(description: "Result check respects total deadline")
    let transport = ScriptedTransport([.session(), .quota(), .code(), .stall, .pending()])
    let client = transport.client(for: account())
    let frame = try await client.generate()
    let check = Task {
      defer { finished.fulfill() }
      do { _ = try await client.poll(frame); XCTFail("A stalled check returned a result") }
      catch let error as WatchOnlineFailure { XCTAssertEqual(error, .network) }
      catch { XCTFail("Unexpected error: \(error)") }
    }
    await fulfillment(of: [finished], timeout: 9)
    await check.value
    let retry = try await client.poll(frame)
    XCTAssertEqual(retry, .pending)
  }

  func testIdentityMismatchInPaymentResponseIsRejected() async throws {
    let transport = ScriptedTransport([.session(), .quota(), .code(), .payment(student: "ANOTHER-STUDENT")])
    let client = transport.client(for: account())
    let frame = try await client.generate()
    do { _ = try await client.poll(frame); XCTFail("Wrong owner confirmed a payment") }
    catch let error as WatchOnlineFailure { XCTAssertEqual(error, .identityMismatch) }
    let invalidated = try await client.poll(frame)
    XCTAssertEqual(invalidated, .expired)
  }

  func testCancelledCheckCannotReportSuccessAfterCodeReplacement() async throws {
    let started = expectation(description: "Held result check started")
    let transport = ScriptedTransport([.session(), .quota(), .code(), .payment(), .code()],
      holdFirst: started, holdRequest: 4)
    let client = transport.client(for: account())
    let frame = try await client.generate()
    let poll = Task { try await client.poll(frame) }
    await fulfillment(of: [started], timeout: 5)
    _ = try await client.generate()
    await transport.releaseFirst()
    do { _ = try await poll.value; XCTFail("A cancelled old check reported payment") }
    catch is CancellationError {}
    let old = try await client.poll(frame)
    XCTAssertEqual(old, .expired)
  }

  func testRetryDoesNotWaitForACancelledRequest() async throws {
    let started = expectation(description: "First request started")
    let retried = expectation(description: "Retry completed before the cancelled request")
    let transport = ScriptedTransport([.session(), .session(), .quota(), .code()], holdFirst: started)
    let client = transport.client(for: account())
    let first = Task { try await client.generate() }
    await fulfillment(of: [started], timeout: 5)
    first.cancel()
    let retry = Task {
      defer { retried.fulfill() }
      return try await client.generate()
    }
    await fulfillment(of: [retried], timeout: 5)
    await transport.releaseFirst()
    do {
      _ = try await first.value
      XCTFail("Cancelled request produced a code")
    } catch is CancellationError {}
    let frame = try await retry.value
    XCTAssertEqual(frame.balanceFen, 12860)
    let callCount = await transport.callCount
    XCTAssertEqual(callCount, 4)
  }

  func testOfflineGrantExpiryClearsOfflineCodeEvenWhenOnlineAccountRemainsAvailable() throws {
    var snapshot = try fixture()
    snapshot.onlineAccount = account(); snapshot.subject = account().subject
    snapshot.credential?.expiresAt = Date().addingTimeInterval(10).timeIntervalSince1970
    var state = WatchCodeDisplayState()
    state.reconcile(previous: nil, incoming: snapshot)
    state.setActive(true)
    state.finish(.success(QRMatrix(side: 1, modules: [1])), generation: state.beginGeneration()!)
    state.reconcile(previous: snapshot, incoming: snapshot, now: Date().addingTimeInterval(11))
    XCTAssertNil(state.matrix)
    XCTAssertFalse(state.requiresAuthorization)
  }

  func testAnOnlineRequestFinishingAfterSuspensionCannotExposeItsCode() throws {
    var snapshot = try fixture()
    snapshot.onlineAccount = account(); snapshot.subject = account().subject; snapshot.credential = nil
    var state = WatchCodeDisplayState()
    state.reconcile(previous: nil, incoming: snapshot)
    state.setActive(true)
    let ticket = state.beginGeneration()!
    state.setActive(false)
    state.finish(.success(QRMatrix(side: 1, modules: [1])), generation: ticket,
      kind: .online, expiresAt: Date().addingTimeInterval(30))
    XCTAssertNil(state.matrix)
    XCTAssertFalse(state.generating)
    XCTAssertFalse(state.requiresAuthorization)
  }
}

private enum Reply {
  case login(Result<WatchIssuedSession, WatchOnlineFailure>)
  case body([String: Any]), http(Int), network, stall
  static func session(cookie: String = "JSESSIONID=watch-only", student: String = "SYNTHETIC-CARD") -> Reply {
    .login(.success(WatchIssuedSession(cookie: cookie, idSerial: student, cardID: "SYNTHETIC-CARD-ID")))
  }
  static func quota(student: String = "SYNTHETIC-CARD") -> Reply {
    .body(["success": true, "data": ["idserial": student, "cardid": "SYNTHETIC-CARD-ID"]])
  }
  static func code(student: String = "SYNTHETIC-CARD") -> Reply {
    .body(["success": true, "data": ["code": "SYNTHETIC-PAYCODE", "qrcode": "5638A1B2C3D4",
      "cardbal": "128.60", "idserial": student, "cardid": "SYNTHETIC-CARD-ID"]])
  }
  static func card(student: String = "SYNTHETIC-CARD", name: String = "合成用户",
    balance: String = "128.60", status: String = "1") -> Reply {
    .body(["success": true, "data": ["cardinfo": ["idserial": student,
      "cardid": "SYNTHETIC-CARD-ID", "username": name, "cardbal": balance, "accstatus": status]]])
  }
  static func payment(student: String = "SYNTHETIC-CARD") -> Reply {
    .body(["success": true, "url": "/pages/common/success/success",
      "data": ["status": "1", "txamt": "8.80", "message": "支付成功", "idserial": student]])
  }
  static func pending() -> Reply {
    .body(["success": true, "data": ["status": 5, "message": "支付失败，付款码未使用"]])
  }
}

private actor ScriptedTransport: WatchHTTPTransport {
  private var replies: [Reply]
  private let slow: Bool
  private let holdFirst: XCTestExpectation?
  private let holdRequest: Int
  private var firstContinuation: CheckedContinuation<Void, Never>?
  private(set) var requests: [URLRequest] = []
  private(set) var logins: [(openID: String, method: String)] = []
  var callCount: Int { requests.count + logins.count }
  init(_ replies: [Reply], slow: Bool = false, holdFirst: XCTestExpectation? = nil, holdRequest: Int = 1) {
    self.replies = replies; self.slow = slow; self.holdFirst = holdFirst
    self.holdRequest = holdRequest
  }
  nonisolated func client(for account: WatchOnlineAccount) -> WatchOnlineCodeClient {
    WatchOnlineCodeClient(account: account, transport: self, sessionIssuer: { try await self.issue($0, $1) })
  }

  func issue(_ openID: String, _ method: String) async throws -> WatchIssuedSession {
    logins.append((openID, method))
    let reply = try await nextReply()
    try Task.checkCancellation()
    guard case let .login(result) = reply else { throw WatchOnlineFailure.invalidResponse }
    return try result.get()
  }
  func releaseFirst() { firstContinuation?.resume(); firstContinuation = nil }
  private func nextReply() async throws -> Reply {
    guard !replies.isEmpty else { throw URLError(.badServerResponse) }
    let reply = replies.removeFirst()
    if callCount == holdRequest, let holdFirst {
      await withCheckedContinuation { continuation in
        firstContinuation = continuation
        holdFirst.fulfill()
      }
    }
    if slow { try await Task.sleep(for: .milliseconds(10)) }
    return reply
  }
  func send(_ request: URLRequest) async throws -> WatchHTTPResponse {
    requests.append(request)
    switch try await nextReply() {
    case .login: throw WatchOnlineFailure.invalidResponse
    case .stall:
      try await Task.sleep(for: .seconds(60))
      throw URLError(.timedOut)
    case .network: throw URLError(.notConnectedToInternet)
    case .http(let status): return WatchHTTPResponse(status: status, data: Data())
    case .body(let body):
      let json = try JSONSerialization.data(withJSONObject: body)
      let response = try JSONSerialization.data(withJSONObject: ["datajson": WatchEcardCipher.encodeJSON(json, key: "AbCdEfGhIjKlMnOp")])
      return WatchHTTPResponse(status: 200, data: response)
    }
  }
}
