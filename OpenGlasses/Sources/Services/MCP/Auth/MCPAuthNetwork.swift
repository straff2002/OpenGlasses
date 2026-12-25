import Foundation

/// One request made while signing in to an MCP server, renewing a sign-in or ending it. Its body
/// can hold a code, a verifier or a refresh token, so it never describes itself.
struct MCPAuthCall: Sendable, MCPAuthRedacted {
    enum Kind: String, Sendable { case metadata, registration, token, revocation }

    let kind: Kind
    let url: URL
    /// Nil for a metadata document, which is a GET.
    let contentType: String?
    let body: Data?

    static func metadata(_ url: URL) -> MCPAuthCall {
        MCPAuthCall(kind: .metadata, url: url, contentType: nil, body: nil)
    }

    static func form(_ kind: Kind, _ url: URL, _ fields: [(String, String)]) -> MCPAuthCall {
        MCPAuthCall(kind: kind, url: url, contentType: "application/x-www-form-urlencoded",
                    body: Data(GoogleOAuth.formEncode(fields).utf8))
    }

    static func json(_ kind: Kind, _ url: URL, _ body: Data) -> MCPAuthCall {
        MCPAuthCall(kind: kind, url: url, contentType: "application/json", body: body)
    }
}

/// What came back. The body of a token answer is a credential, so this never describes itself.
struct MCPAuthAnswer: Sendable, MCPAuthRedacted {
    let status: Int
    let contentType: String?
    let body: Data

    var isRedirect: Bool { (300...399).contains(status) }
    var isSuccess: Bool { (200...299).contains(status) }
}

/// The network behind every sign-in step, so the whole flow runs in a test with none.
///
/// An implementation follows no redirect (it returns the 3xx answer) and throws
/// `MCPAuthError.metadataTooLarge` for a body over `MCPAuthLimits.maxBytes`.
protocol MCPAuthNetwork: Sendable {
    func send(_ call: MCPAuthCall) async throws -> MCPAuthAnswer
}

enum MCPAuthLimits {
    static let maxBytes = 256 * 1024
    /// The longest wait for the next bytes.
    static let timeout: TimeInterval = 15
    /// The longest a whole request may take, however steadily its bytes arrive: every call to the
    /// server waits on a renewal.
    static let totalTimeout: TimeInterval = 30
}

/// The real network: `https` only, no redirect, no cookie, no saved credential, no cache, and an
/// answer read no further than the size limit.
struct URLSessionMCPAuthNetwork: MCPAuthNetwork {
    static let isolated: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = MCPAuthLimits.timeout
        configuration.timeoutIntervalForResource = MCPAuthLimits.totalTimeout
        return URLSession(configuration: configuration)
    }()

    let session: URLSession
    private let processingConsent: CloudProcessingConsent?

    /// Both parameters are for tests.
    init(session: URLSession? = nil, processingConsent: CloudProcessingConsent? = nil) {
        self.session = session ?? Self.isolated
        self.processingConsent = processingConsent
    }

    func send(_ call: MCPAuthCall) async throws -> MCPAuthAnswer {
        guard call.url.scheme?.lowercased() == "https" else { throw MCPAuthError.addressNotSecure }
        let url = try EndpointPolicy.requireOpenable(url: call.url, for: .mcpSignIn)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: MCPAuthLimits.timeout)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = call.body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue(call.contentType, forHTTPHeaderField: "Content-Type")
        }
        let (bytes, response) = try await session.consentedBytes(
            for: request, scope: .conversation, consent: processingConsent, allowSameOriginRedirects: false)
        guard let http = response as? HTTPURLResponse else {
            bytes.task.cancel()
            throw MCPAuthError.metadataUnavailable
        }
        guard response.expectedContentLength <= Int64(MCPAuthLimits.maxBytes) else {
            bytes.task.cancel()
            throw MCPAuthError.metadataTooLarge
        }
        var body = Data()
        for try await byte in bytes {
            body.append(byte)
            if body.count > MCPAuthLimits.maxBytes {
                bytes.task.cancel()
                throw MCPAuthError.metadataTooLarge
            }
        }
        return MCPAuthAnswer(status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"),
                             body: body)
    }
}
