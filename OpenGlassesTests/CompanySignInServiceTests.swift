import XCTest
@testable import OpenGlasses

/// Plan QB P2 — signing in with a work account: what is asked of Microsoft, what is kept, and how a
/// closed account differs from no signal. No network: Microsoft is a stub.
@MainActor
final class CompanySignInServiceTests: XCTestCase {
    private let clientID = "77777777-0000-0000-0000-000000000001"

    private final class Microsoft: CompanySignInTransport, @unchecked Sendable {
        var answers: [(status: Int, body: String)] = []
        var requests: [GraphRequest] = []
        var beforeAnswer: (@MainActor () -> Void)?
        func send(_ request: GraphRequest) async throws -> (status: Int, body: Data) {
            requests.append(request)
            if let beforeAnswer { await beforeAnswer() }
            guard !answers.isEmpty else { throw URLError(.notConnectedToInternet) }
            let next = answers.removeFirst()
            return (next.status, Data(next.body.utf8))
        }
    }

    private let microsoft = Microsoft()
    private var stored: Data?
    private var unreadable = false
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var opened: URL?

    private func service(clientID: String? = "77777777-0000-0000-0000-000000000001", callback: ((String) -> String)? = nil) -> CompanySignInService {
        var seams = CompanySignInService.Seams()
        seams.bundledClientID = { clientID }
        seams.transport = microsoft
        seams.browser = { [unowned self] url in
            self.opened = url
            let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
            return URL(string: callback?(state) ?? "avenkin-entra://company?code=c-1&state=\(state)")!
        }
        seams.read = { [unowned self] in
            if self.unreadable { throw URLError(.cannotOpenFile) }
            return self.stored
        }
        seams.write = { [unowned self] in self.stored = $0 }
        seams.erase = { [unowned self] in self.stored = nil }
        seams.now = { [unowned self] in self.now }
        return CompanySignInService(seams: seams)
    }

    private func signedIn(_ service: CompanySignInService) async throws -> CompanySignInService.SignIn {
        microsoft.answers.append((200, #"{"access_token":"access-1","refresh_token":"refresh-1","expires_in":3600}"#))
        guard case .signedIn(let signIn) = await service.signIn() else { throw URLError(.badServerResponse) }
        return signIn
    }

    func testItAsksForOurServiceAndNothingOfMicrosofts() async throws {
        let signIn = try await signedIn(service())
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: try XCTUnwrap(opened), resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["scope"], "openid profile offline_access api://\(clientID)/Seat.Use")
        XCTAssertEqual(items["redirect_uri"], "avenkin-entra://company")
        let body = String(decoding: try XCTUnwrap(microsoft.requests.first?.body), as: UTF8.self)
        XCTAssertFalse(body.contains("Files") || body.contains("User.Read"), body)
        XCTAssertNil(stored, "nothing is kept until the company is in force")
        XCTAssertFalse("\(signIn) \(String(reflecting: signIn))".contains("access-1"))
    }

    func testOnlyTheRefreshTokenIsStored() async throws {
        let service = service()
        service.keep(try await signedIn(service))
        let text = String(decoding: try XCTUnwrap(stored), as: UTF8.self)
        XCTAssertTrue(text.contains("refresh-1"))
        XCTAssertFalse(text.contains("access-1"))
        let token = await service.seatToken()
        XCTAssertEqual(token, .token("access-1"))
        XCTAssertEqual(microsoft.requests.count, 1, "a token still good is not asked for again")
    }

    func testAnOldTokenIsRenewedAndTheNewRefreshTokenKept() async throws {
        let service = service()
        service.keep(try await signedIn(service))
        now += 3_600
        microsoft.answers.append((200, #"{"access_token":"access-2","refresh_token":"refresh-2","expires_in":3600}"#))
        let token = await service.seatToken()
        XCTAssertEqual(token, .token("access-2"))
        XCTAssertTrue(String(decoding: try XCTUnwrap(stored), as: UTF8.self).contains("refresh-2"))
    }

    func testAClosedAccountIsNoSignInButNoSignalIsUnavailable() async throws {
        let service = service()
        service.keep(try await signedIn(service))
        now += 3_600
        let offline = await service.seatToken(); XCTAssertEqual(offline, .unavailable)
        microsoft.answers = [(503, ""), (429, ""), (400, #"{"error":"invalid_grant"}"#)]
        let broken = await service.seatToken(); XCTAssertEqual(broken, .unavailable)
        let busy = await service.seatToken(); XCTAssertEqual(busy, .unavailable)
        let closed = await service.seatToken(); XCTAssertEqual(closed, .none)
        unreadable = true
        let locked = await service.seatToken(); XCTAssertEqual(locked, .unavailable, "a locked phone is not a signed-out one")
    }

    func testARenewalThatReturnsAfterThePhoneLeftKeepsNothing() async throws {
        let service = service()
        service.keep(try await signedIn(service))
        now += 3_600
        microsoft.answers.append((200, #"{"access_token":"access-2","refresh_token":"refresh-2","expires_in":3600}"#))
        microsoft.beforeAnswer = { service.forget() }
        let token = await service.seatToken()
        XCTAssertEqual(token, .none)
        XCTAssertNil(stored)
    }

    func testAnotherStateAndTheClinicsReturnAddressAreNotOurs() async {
        for callback in ["avenkin-entra://company?code=c&state=other", "avenkin-entra://auth?code=c&state="] {
            let outcome = await service(callback: { callback.hasSuffix("state=") ? callback + $0 : callback }).signIn()
            XCTAssertEqual(outcome, .failed(CompanySignInService.unfinished))
        }
        let consent = await service(callback: { "avenkin-entra://company?error=consent_required&state=\($0)" }).signIn()
        XCTAssertEqual(consent, .failed(CompanySignInService.refusalSentence("consent_required")))
        XCTAssertTrue(microsoft.requests.isEmpty)
    }

    func testABuildWithoutARegistrationOffersNothing() async {
        for id in [nil, "", "$(AVENKIN_COMPANY_SIGN_IN_CLIENT_ID)"] { XCTAssertFalse(service(clientID: id).isAvailable) }
        XCTAssertTrue(service().isAvailable)
    }

    func testTheTransportSendsOnlyTokenRequestsToTheSignInHost() throws {
        let good = EntraOAuth.refreshRequest(clientID: clientID, refreshToken: "r", purpose: .companySeat(clientID: clientID))
        XCTAssertEqual(try URLSessionCompanySignInTransport.urlRequest(good).url?.absoluteString,
                       "https://login.microsoftonline.com/organizations/oauth2/v2.0/token")
        XCTAssertThrowsError(try URLSessionCompanySignInTransport.urlRequest(GraphRequest(method: .post, host: "graph.microsoft.com", path: good.path,
                                                                                         body: good.body, contentType: good.contentType)))
        XCTAssertThrowsError(try URLSessionCompanySignInTransport.urlRequest(GraphRequest(method: .get, host: EntraOAuth.loginHost, path: "/common")))
    }
}
