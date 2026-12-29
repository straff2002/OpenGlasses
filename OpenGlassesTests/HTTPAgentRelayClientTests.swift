import XCTest
@testable import OpenGlasses

/// Answers the relay client's session from a test's handler and keeps the requests it saw.
/// Installed only on the session under test.
final class AgentRelayStubProtocol: URLProtocol {
    enum Reply { case response(status: Int, headers: [String: String], body: Data), failure(URLError) }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var reply: Reply = .failure(URLError(.notConnectedToInternet))
    nonisolated(unsafe) private static var hostReplies: [String: Reply] = [:]
    nonisolated(unsafe) private static var requests: [(request: URLRequest, body: Data)] = []

    /// `hosts`: the ones that answer differently.
    static func answer(_ reply: Reply, hosts: [String: Reply] = [:]) {
        lock.lock(); self.reply = reply; hostReplies = hosts; requests = []; lock.unlock()
    }
    static var seen: [(request: URLRequest, body: Data)] { lock.lock(); defer { lock.unlock() }; return requests }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let read = stream.read(&buffer, maxLength: buffer.count), read > 0 { body.append(contentsOf: buffer[0..<read]) }
            stream.close()
        }
        Self.lock.lock()
        Self.requests.append((request, body))
        let reply = Self.hostReplies[request.url?.host ?? ""] ?? Self.reply
        Self.lock.unlock()
        switch reply {
        case .failure(let error): client?.urlProtocol(self, didFailWithError: error)
        case .response(let status, let headers, let body):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

final class HTTPAgentRelayClientTests: XCTestCase {

    private var credentials: AgentRelayCredentials!
    private var secretText = ""
    private let checkIn = AgentRelayWire.CheckInRequest(proof: nil, tools: ["tell_wearer"], reasons: true, reachability: nil, finished: [])
    private let make = AgentRelayWire.MakeRequest(phoneKey: "cGhvbmU", proof: .init(kind: .appStore, token: "t"), tools: [], reasons: true,
                                                  pairing: .init(code: "ABCD2345", secret: "c2VjcmV0"))
    private let signIn = AgentRelayWire.SignInRequest(pairing: .init(code: "WXYZ6789", secret: "bmV3"))

    override func setUpWithError() throws {
        MedicalEgressGuard.currentMode = { .off }
        let address = try AgentRelayAddress.make(host: "relay.example.test", name: "Claude")
        secretText = address.secretText
        credentials = AgentRelayCredentials(address: address, ownerToken: .make())
    }

    override func tearDown() {
        MedicalEgressGuard.currentMode = { MedicalEgressGuard.Mode(hipaaMode: Config.hipaaMode, localOnly: Config.hipaaLocalOnly) }
        AgentRelayStubProtocol.answer(.failure(URLError(.notConnectedToInternet)))
        super.tearDown()
    }

    private func client(limit: Int = HTTPAgentRelayClient.maximumReplyBytes) -> HTTPAgentRelayClient {
        let configuration = HTTPAgentRelayClient.privateConfiguration()
        configuration.protocolClasses = [AgentRelayStubProtocol.self]
        return HTTPAgentRelayClient(session: URLSession(configuration: configuration), maximumReplyBytes: limit)
    }

    private func answer(_ status: Int, _ body: String, headers: [String: String] = [:]) {
        AgentRelayStubProtocol.answer(.response(status: status, headers: headers, body: Data(body.utf8)))
    }

    private func error(_ work: () async throws -> Void) async -> AgentRelayClientError? {
        do { try await work(); return nil } catch { return error as? AgentRelayClientError }
    }

    func testMakeSendsTheOwnerTokenAsABearerHeaderAndNowhereElse() async throws {
        answer(201, #"{"v":1,"standing":"active"}"#)
        let made = try await client().makeMailbox(make, as: credentials)
        XCTAssertEqual(made.standing, .active)
        let seen = try XCTUnwrap(AgentRelayStubProtocol.seen.first)
        XCTAssertEqual(seen.request.httpMethod, "PUT")
        XCTAssertEqual(seen.request.url?.absoluteString, "https://relay.example.test/phone/\(credentials.mailboxID)/mailbox")
        XCTAssertEqual(seen.request.value(forHTTPHeaderField: "Authorization"), "Bearer " + credentials.ownerToken.secretText)
        XCTAssertEqual(seen.request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = String(decoding: seen.body, as: UTF8.self)
        XCTAssertEqual(seen.body, try AgentRelayWire.encode(make))
        XCTAssertFalse(body.contains(credentials.ownerToken.secretText))
        XCTAssertFalse(body.contains("Claude"), "the wearer's name for the address is not sent")
    }

    func testCheckInAndDelete() async throws {
        answer(200, #"{"v":1,"standing":"active","waiting":[{"id":"m","sealed":"AQ"}],"dropped":2}"#)
        let response = try await client().checkIn(checkIn, as: credentials)
        XCTAssertEqual(response, .init(standing: .active, waiting: [.init(id: "m", sealed: "AQ")], dropped: 2))
        XCTAssertEqual(AgentRelayStubProtocol.seen.first?.request.httpMethod, "POST")
        XCTAssertEqual(AgentRelayStubProtocol.seen.first?.request.url?.path, "/phone/\(credentials.mailboxID)/check-in")
        answer(204, "")
        try await client().deleteMailbox(as: credentials)
        XCTAssertEqual(AgentRelayStubProtocol.seen.first?.request.httpMethod, "DELETE")
        XCTAssertEqual(AgentRelayStubProtocol.seen.first?.request.url?.path, "/phone/\(credentials.mailboxID)/mailbox")
    }

    func testANewSignIn() async throws {
        answer(200, #"{"v":1,"standing":"active"}"#)
        let response = try await client().newSignIn(signIn, as: credentials)
        XCTAssertEqual(response.standing, .active)
        let seen = try XCTUnwrap(AgentRelayStubProtocol.seen.first)
        XCTAssertEqual(seen.request.httpMethod, "POST")
        XCTAssertEqual(seen.request.url?.absoluteString, "https://relay.example.test/phone/\(credentials.mailboxID)/sign-in")
        XCTAssertEqual(seen.request.value(forHTTPHeaderField: "Authorization"), "Bearer " + credentials.ownerToken.secretText)
        XCTAssertEqual(String(decoding: seen.body, as: UTF8.self), #"{"pairing":{"code":"WXYZ6789","secret":"bmV3"},"v":1}"#)
        // Unlike a check-in, a mailbox that is not there is a failure: there is nothing to sign in to.
        answer(404, "")
        let gone = await error { _ = try await self.client().newSignIn(self.signIn, as: self.credentials) }
        XCTAssertEqual(gone, .gone)
        answer(400, #"{"v":1,"error":"bad_request"}"#)
        let refused = await error { _ = try await self.client().newSignIn(self.signIn, as: self.credentials) }
        XCTAssertEqual(refused, .badRequest)
    }

    /// No call puts the code, the read secret or the owner token in its URL.
    func testNoURLHoldsASecret() async throws {
        answer(200, #"{"v":1,"standing":"active","waiting":[],"dropped":0}"#)
        _ = try await client().makeMailbox(make, as: credentials)
        _ = try await client().checkIn(checkIn, as: credentials)
        _ = try await client().newSignIn(signIn, as: credentials)
        try await client().deleteMailbox(as: credentials)
        let urls = AgentRelayStubProtocol.seen.compactMap { $0.request.url?.absoluteString }
        XCTAssertEqual(urls.count, 4)
        for url in urls {
            for secret in ["ABCD2345", "c2VjcmV0", "WXYZ6789", "bmV3", secretText, credentials.ownerToken.secretText] {
                XCTAssertFalse(url.contains(secret), url)
            }
        }
    }

    func testAPictureGoesAsTheSealedBytesThemselves() async throws {
        answer(200, #"{"v":1,"standing":"active","kept":true,"agent":{"signed_in":true}}"#)
        let sealed = Data([1, 2, 3, 0xff])
        let response = try await client().sendPicture(sealed, as: credentials)
        XCTAssertTrue(response.kept)
        XCTAssertEqual(response.standing, .active)
        let seen = try XCTUnwrap(AgentRelayStubProtocol.seen.last)
        XCTAssertEqual(seen.request.httpMethod, "PUT")
        XCTAssertEqual(seen.request.url?.lastPathComponent, "picture")
        XCTAssertEqual(seen.request.value(forHTTPHeaderField: "Content-Type"), "application/octet-stream")
        XCTAssertEqual(seen.body, sealed)
    }

    func testAMailboxThatIsNotThere() async throws {
        answer(404, "")
        let response = try await client().checkIn(checkIn, as: credentials)
        XCTAssertEqual(response.standing, .gone)
        try await client().deleteMailbox(as: credentials)
    }

    func testRefusalsByCodeAndByStatus() async {
        let cases: [(Int, String, AgentRelayClientError)] = [
            (409, #"{"v":1,"error":"mailbox_limit"}"#, .mailboxLimit), (409, "", .mailboxExists),
            (403, "", .proofRefused), (401, "nonsense", .unauthorised), (429, "", .tooManyRequests),
            (400, #"{"v":1,"error":"a new word"}"#, .badRequest), (500, "", .relayFailed), (200, "not json", .badResponse),
        ]
        for (status, body, expected) in cases {
            answer(status, body)
            let got = await error { _ = try await self.client().makeMailbox(self.make, as: self.credentials) }
            XCTAssertEqual(got, expected, "\(status) \(body)")
        }
        XCTAssertFalse(AgentRelayClientError.unreachable.isRefusal)
        XCTAssertTrue(AgentRelayClientError.mailboxLimit.isRefusal)
    }

    func testNoConnection() async {
        AgentRelayStubProtocol.answer(.failure(URLError(.timedOut)))
        let got = await error { _ = try await self.client().checkIn(self.checkIn, as: self.credentials) }
        XCTAssertEqual(got, .unreachable)
    }

    func testTheReplyIsCapped() async {
        answer(200, #"{"v":1,"standing":"active","waiting":[],"dropped":0}"#)
        let got = await error { _ = try await self.client(limit: 10).checkIn(self.checkIn, as: self.credentials) }
        XCTAssertEqual(got, .badResponse)
    }

    func testARedirectIsNotAnAnswer() async {
        answer(302, "", headers: ["Location": "https://elsewhere.example.test/"])
        let got = await error { _ = try await self.client().checkIn(self.checkIn, as: self.credentials) }
        XCTAssertEqual(got, .badResponse)
    }

    func testTheSessionKeepsNothing() {
        let configuration = HTTPAgentRelayClient.privateConfiguration()
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertNil(configuration.urlCredentialStorage)
        XCTAssertFalse(configuration.httpShouldSetCookies)
        XCTAssertEqual(configuration.timeoutIntervalForRequest, 15)
    }

    /// The app's own network list shows each call once, by host, path, size and status. The body, with
    /// the code in it, and the owner token are not there.
    @MainActor
    func testACallIsOnTheAppsOwnNetworkList() async throws {
        let monitor = NetworkMonitorService.shared
        answer(200, #"{"v":1,"standing":"active"}"#)
        _ = try await client().newSignIn(signIn, as: credentials)
        let path = "/phone/\(credentials.mailboxID)/sign-in"
        let listed = monitor.entries.filter { $0.path == path }
        XCTAssertEqual(listed.count, 1)
        let entry = try XCTUnwrap(listed.first)
        XCTAssertEqual(entry.host, "relay.example.test")
        XCTAssertEqual(entry.method, "POST")
        XCTAssertEqual(entry.statusCode, 200)
        XCTAssertEqual(entry.requestSize, try AgentRelayWire.encode(signIn).count)
        XCTAssertGreaterThan(entry.responseSize, 0)
        XCTAssertFalse("\(entry)".contains("WXYZ6789") || "\(entry)".contains(credentials.ownerToken.secretText))

        answer(429, "")
        _ = await error { _ = try await self.client().newSignIn(self.signIn, as: self.credentials) }
        XCTAssertEqual(monitor.entries.first { $0.path == path }?.statusCode, 429, "a refusal is listed with its status")
    }

    /// The interceptor sends a request on through a session that follows redirects and keeps cookies, so
    /// it must leave this one alone: the client lists the call itself.
    func testTheRequestStaysInItsOwnSession() throws {
        let request = try HTTPAgentRelayClient.urlRequest(.checkIn, body: Data(), as: credentials)
        XCTAssertFalse(NetworkInterceptor.canInit(with: request))
        XCTAssertFalse(request.httpShouldHandleCookies)
    }

    func testMedicalLocalOnlySendsNothing() async {
        MedicalEgressGuard.currentMode = { .localOnly }
        answer(200, "{}")
        do {
            _ = try await client().checkIn(checkIn, as: credentials)
            XCTFail("sent")
        } catch {
            XCTAssertEqual(error as? MedicalEgressRefusal, MedicalEgressRefusal(route: .agentRelay))
        }
        XCTAssertTrue(AgentRelayStubProtocol.seen.isEmpty)
    }
}
