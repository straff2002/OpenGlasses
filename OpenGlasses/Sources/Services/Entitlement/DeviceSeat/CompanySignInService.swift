import AuthenticationServices
import Foundation
import UIKit

/// Plan QB P2 — a company that uses Microsoft Entra: its staff join, and keep their seat, by signing
/// in with their work account.
///
/// The app asks Microsoft for one thing, a token for our own licence service (`Seat.Use`), and hands
/// it to that service with a join, a claim or a renewal. It reads nothing from Microsoft and asks for
/// no mail, files or staff list. Kept on the phone: the refresh token and the client id it belongs to,
/// in one device-only Keychain item. The access token lives in memory. Neither is ever logged.
@MainActor
final class CompanySignInService: NSObject, ObservableObject {

    /// A finished sign-in, held by `OrgEnrolmentService` until the company it joined is in force.
    struct SignIn: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        let clientID: String
        let credentials: EntraOAuth.Credentials
        var description: String { "CompanySignInService.SignIn(redacted)" }
        var debugDescription: String { description }
        var customMirror: Mirror { Mirror(self, children: ["tokens": "redacted"], displayStyle: .struct) }
    }

    enum Outcome: Equatable {
        case signedIn(SignIn)
        /// The person closed the sign-in page. Nothing to say.
        case cancelled
        case failed(String)
    }

    /// What a check-in has to go on.
    enum SeatToken: Equatable, Sendable {
        /// Nobody has signed in on this phone, or Microsoft ended the sign-in. The service decides
        /// what a request without one may do.
        case none
        case token(String)
        /// Somebody has, but Microsoft or the Keychain could not be asked just now. Sending the
        /// request without a token would be answered as if they had left, so nothing is sent.
        case unavailable
    }

    private struct Stored: Codable, Equatable {
        let clientID: String
        let refreshToken: String
    }

    struct Seams {
        var bundledClientID: () -> String? = { Bundle.main.object(forInfoDictionaryKey: CompanySignInService.bundledClientIDKey) as? String }
        var transport: any CompanySignInTransport = URLSessionCompanySignInTransport()
        /// Nil uses the system's sign-in sheet.
        var browser: (@MainActor (URL) async throws -> URL)?
        var read: () throws -> Data? = { try KeychainService.readData(for: CompanySignInService.keychainAccount) }
        var write: (Data) throws -> Void = {
            try KeychainService.upsertDataAtomically($0, for: CompanySignInService.keychainAccount, accessibility: .afterFirstUnlockThisDeviceOnly)
        }
        var erase: () throws -> Void = { try KeychainService.deleteItem(CompanySignInService.keychainAccount) }
        var now: () -> Date = { Date() }
    }

    static let shared = CompanySignInService()

    /// Storage identifier: never rename.
    nonisolated static let keychainAccount = "companySignIn"
    /// The Info.plist key for our registration with Microsoft. Empty until there is one, and while it
    /// is, no screen offers the sign-in. Separate from the clinic workbook's, so a company's
    /// administrator is never asked to approve file access in order to use a seat.
    nonisolated static let bundledClientIDKey = "AvenkinCompanySignInClientID"

    private let seams: Seams
    private var access: EntraOAuth.Credentials?
    private var activeSession: ASWebAuthenticationSession?

    init(seams: Seams = Seams()) {
        self.seams = seams
        super.init()
    }

    private var clientID: String? { EntraOAuth.client(bundled: seams.bundledClientID(), clinic: nil).id }

    /// Whether this build can offer the sign-in at all.
    var isAvailable: Bool { clientID != nil }

    /// The stored refresh token, for the diagnostics redactor only (`Config.knownSecretValues`).
    nonisolated static func knownTokens() -> [String] {
        struct Token: Decodable { let refreshToken: String }
        return KeychainService.data(for: keychainAccount).flatMap { try? JSONDecoder().decode(Token.self, from: $0) }.map { [$0.refreshToken] } ?? []
    }

    // MARK: - Signing in

    static var unfinished: String { String(localized: "The sign-in didn't finish, so nothing changed. Check the connection and try again.") }

    static func refusalSentence(_ code: String) -> String {
        switch code {
        case "consent_required", "interaction_required", "admin_consent_required":
            return String(localized: "Your company's Microsoft administrator needs to approve Avenkin first. Then sign in again here.")
        default: return unfinished
        }
    }

    /// Sign in through the browser. Keeps nothing: `keep(_:)` does, once the company is in force.
    func signIn() async -> Outcome {
        guard let clientID else { return .failed(Self.unfinished) }
        let verifier = PKCE.makeVerifier(), state = PKCE.makeVerifier()
        let purpose = EntraOAuth.Purpose.companySeat(clientID: clientID)
        guard let url = EntraOAuth.authorizeURL(clientID: clientID, verifier: verifier, state: state, purpose: purpose) else {
            return .failed(Self.unfinished)
        }
        do {
            let callback: URL
            if let browser = seams.browser { callback = try await browser(url) } else { callback = try await runBrowserSession(url: url) }
            switch EntraOAuth.parseCallback(callback, expectedState: state, purpose: purpose) {
            case .invalid: return .failed(Self.unfinished)
            case .refused(let code): return .failed(Self.refusalSentence(code))
            case .code(let code):
                let reply = try await seams.transport.send(EntraOAuth.tokenRequest(clientID: clientID, code: code, verifier: verifier, purpose: purpose))
                guard reply.status == 200, let token = EntraOAuth.parseToken(reply.body) else { return .failed(Self.unfinished) }
                return .signedIn(SignIn(clientID: clientID, credentials: EntraOAuth.Credentials(response: token, now: seams.now())))
            }
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return .cancelled
        } catch {
            return .failed(Self.unfinished)
        }
    }

    /// Keep a sign-in for the seat's renewals. False when it could not be stored.
    @discardableResult
    func keep(_ signIn: SignIn) -> Bool {
        access = signIn.credentials
        guard let refresh = signIn.credentials.refreshToken,
              let data = try? JSONEncoder().encode(Stored(clientID: signIn.clientID, refreshToken: refresh)) else { return false }
        return (try? seams.write(data)) != nil
    }

    /// The phone left its company.
    func forget() {
        access = nil
        try? seams.erase()
    }

    // MARK: - For a check-in

    /// A token for the licence service, renewed from Microsoft without asking the person.
    func seatToken() async -> SeatToken {
        let data: Data?
        do { data = try seams.read() } catch { return .unavailable }
        guard let data, let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return .none }
        if let access, !access.needsRefresh(now: seams.now()) { return .token(access.accessToken) }
        access = nil
        guard let reply = try? await seams.transport.send(EntraOAuth.refreshRequest(
            clientID: stored.clientID, refreshToken: stored.refreshToken, purpose: .companySeat(clientID: stored.clientID))) else { return .unavailable }
        // The phone left, or somebody signed in again, while that was out.
        guard let current = (try? seams.read()).flatMap({ $0 }), current == data else {
            if let access { return .token(access.accessToken) }
            return .none
        }
        // Microsoft's own answer that this sign-in is over: the account is closed, its sessions were
        // ended, or its policy wants the person. Too busy, or broken, is not that answer.
        if (400..<500).contains(reply.status), reply.status != 408, reply.status != 429 { return .none }
        guard reply.status == 200, let token = EntraOAuth.parseToken(reply.body) else { return .unavailable }
        let fresh = EntraOAuth.Credentials(response: token, now: seams.now(), previousRefreshToken: stored.refreshToken)
        keep(SignIn(clientID: stored.clientID, credentials: fresh))
        return .token(fresh.accessToken)
    }

    // MARK: - The browser

    private func runBrowserSession(url: URL) async throws -> URL {
        defer { activeSession = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: EntraOAuth.callbackScheme) { callbackURL, error in
                if let callbackURL {
                    continuation.resume(returning: callbackURL)
                } else {
                    continuation.resume(throwing: error ?? ASWebAuthenticationSessionError(.canceledLogin))
                }
            }
            session.presentationContextProvider = self
            // No cookies shared with Safari: a work phone may be passed between staff.
            session.prefersEphemeralWebBrowserSession = true
            activeSession = session
            session.start()
        }
    }
}

extension CompanySignInService: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let anchor = scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow { return anchor }
            if let anchor = scenes.lazy.compactMap(\.keyWindow).first { return anchor }
            if let anchor = scenes.lazy.flatMap(\.windows).first { return anchor }
            if let scene = scenes.first { return UIWindow(windowScene: scene) }
            preconditionFailure("presentationAnchor requested with no connected UIWindowScene")
        }
    }
}

/// Sends one token request to Microsoft's sign-in host. Tests use a stub.
protocol CompanySignInTransport: Sendable {
    func send(_ request: GraphRequest) async throws -> (status: Int, body: Data)
}

/// The one transport for `NetworkRoute.companySignInToken`: an ephemeral session with no cookies,
/// cache or stored credentials, redirects refused, the sign-in host and the two token requests only.
final class URLSessionCompanySignInTransport: NSObject, CompanySignInTransport, URLSessionTaskDelegate, @unchecked Sendable {
    static let maximumResponseBytes = 64 * 1024
    private var session: URLSession!

    override init() {
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 40
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    /// Pure, so the checks are tested without a network.
    static func urlRequest(_ request: GraphRequest) throws -> URLRequest {
        guard request.host == EntraOAuth.loginHost, EntraOAuth.isTokenRequest(request),
              let url = request.url, url.scheme == "https", url.host == EntraOAuth.loginHost, url.port == nil, url.user == nil
        else { throw URLError(.unsupportedURL) }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpBody = request.body
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue(request.contentType, forHTTPHeaderField: "Content-Type")
        return urlRequest
    }

    func send(_ request: GraphRequest) async throws -> (status: Int, body: Data) {
        try MedicalEgressGuard.check(.companySignInToken)
        let (data, response) = try await session.data(for: Self.urlRequest(request))
        guard let http = response as? HTTPURLResponse, data.count <= Self.maximumResponseBytes else { throw URLError(.badServerResponse) }
        return (http.statusCode, data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
