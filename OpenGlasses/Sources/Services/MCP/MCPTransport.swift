import Foundation
import os.lock

/// The wire transport a server speaks. Only `.http` is used (`MCPTransportFactory`). `.sse` is the
/// connection of the 2024-11-05 revision, deprecated since 2025-03-26, which the app does not make
/// (Plan OY, decision 5). It cannot be picked; it stays here because servers are saved with it.
enum MCPTransportKind: String, Codable, CaseIterable, Identifiable {
    case http   // JSON-RPC over a single HTTP POST (Streamable HTTP)
    case sse    // A long-lived event stream and a second address to post to: never connected

    var id: String { rawValue }

    var label: String {
        switch self {
        case .http: return String(localized: "HTTP (Streamable)")
        case .sse:  return String(localized: "SSE (Server-Sent Events)")
        }
    }

    /// Whether the app connects this way. The screens use it to say that a server is only saved.
    var isLive: Bool { self == .http }

    /// What a saved server's row says about its connection type; nil when there is nothing to say.
    var savedServerLine: String? {
        guard !isLive else { return nil }
        return String(localized: "This address uses a connection type Avenkin does not use, so change it to the server's current address.",
                      comment: "Shown under an MCP tool server that was saved with a retired connection type. No request is made to it.")
    }

    /// The type to save when the address `old` of a server of this type becomes `new`. The retired
    /// type belongs to the address it was saved with.
    func afterAddressChange(from old: String?, to new: String) -> MCPTransportKind {
        isLive || new.trimmingCharacters(in: .whitespaces) == old ? self : .http
    }
}

/// How a server authenticates. `bearer` reuses the static-header path that ships today; `header`
/// is the same static-header path under a custom header name (e.g. `X-API-Key`) for servers that
/// don't speak `Authorization: Bearer` (BM P6 — the transport always applied arbitrary headers,
/// only the catalogue couldn't express it); `oauth` is reserved for the deferred device-code /
/// PKCE flow (Plan V) — a one-tap OAuth install currently prefills the editor so the user can
/// paste a token they obtained out-of-band. `none` is an unauthenticated server.
enum MCPAuthKind: String, Codable, CaseIterable, Identifiable {
    case none, bearer, oauth, header

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none:   return String(localized: "None")
        case .bearer: return String(localized: "Bearer token")
        case .oauth:  return String(localized: "Sign in", comment: "Button that starts signing in to a tool server, and the title of the screen that asks first.")
        case .header: return String(localized: "API-key header")
        }
    }

    /// Whether the wearer pastes a token or key. With `oauth` they sign in on the server's own page.
    var takesPastedToken: Bool { self == .bearer || self == .header }
}

/// Abstracts the network shape of a single MCP JSON-RPC round-trip, so `MCPClient.discoverTools` /
/// `performCall` — and the Plan R egress screen / inbound framing wrapped around them — stay
/// transport-agnostic. One indirection point means the safety screen lives in exactly one place
/// regardless of how the bytes reach the server. See [[EgressScreen]] / [[ToolDefinitionScanner]].
protocol MCPTransport {
    func request(_ payload: [String: Any], server: MCPServerConfig) async throws -> Data
    func request(_ payload: [String: Any], server: MCPServerConfig,
                 context: MCPRequestContext) async throws -> Data
}

/// What a request carries beside its JSON-RPC message.
struct MCPRequestContext: Sendable {
    /// `Mcp-Param-…` headers, already encoded, made from arguments that passed the outbound
    /// screen. Sent only to a server in the modern era.
    var paramHeaders: [String: String] = [:]
}

extension MCPTransport {
    func request(_ payload: [String: Any], server: MCPServerConfig,
                 context: MCPRequestContext) async throws -> Data {
        try await request(payload, server: server)
    }
}

/// Why the app would not use a server's address, before anything was sent. The raw values are
/// fixed words that may be logged; neither they nor `line` ever hold the address.
enum MCPAddressRefusal: String, Equatable, Sendable, CaseIterable {
    case notAWebAddress
    case signInInAddress
    case unencryptedToUnknownHost
    case privateAddress

    /// Nil when there was no usable address to refuse: that is `MCPTransportError.badURL`.
    init?(_ rejection: EndpointPolicy.Rejection) {
        switch rejection {
        case .disallowedScheme: self = .notAWebAddress
        case .credentialInURL: self = .signInInAddress
        case .cleartextHTTPNotPermitted: self = .unencryptedToUnknownHost
        case .privateHostNotPermitted: self = .privateAddress
        case .invalidURL, .missingHost: return nil
        }
    }

    /// What the wearer is told.
    var line: String {
        switch self {
        case .notAWebAddress:
            return String(localized: "The address must start with http:// or https://.",
                          comment: "Shown under an MCP tool server whose address has no scheme, or one that is not a web address.")
        case .signInInAddress:
            return String(localized: "The address has a user name or password in it. Take it out of the address. A token goes in the Header value field.",
                          comment: "Shown under an MCP tool server whose address is written like http://name:password@host. 'Header value' is the name of a field on the screen where the server is edited.")
        case .unencryptedToUnknownHost:
            return String(localized: "Avenkin does not make an unencrypted connection to this address. Use your server's address on your home network, or an address that starts with https://.",
                          comment: "Shown under an MCP tool server whose address starts with http:// and is not on the wearer's own network. Keep https:// as it is.")
        case .privateAddress:
            return String(localized: "Avenkin does not connect to an address on a private network here.",
                          comment: "Shown when a server's address is on a private network and this connection may only use public addresses.")
        }
    }
}

/// Errors surfaced by a transport. `MCPClient` treats any throw as a failed round-trip, so the
/// specific case only matters for logging and for what the wearer is told (`MCPConnectionProblem`).
enum MCPTransportError: LocalizedError, Equatable {
    /// No address, one that cannot be read, or one with no host.
    case badURL
    /// An address the endpoint rule refused.
    case refused(MCPAddressRefusal)
    case notYetSupported(MCPTransportKind)
    case http(status: Int, body: String)
    /// The server named the versions it speaks, and none is one of ours.
    case noCommonVersion
    /// The server answered the handshake with a version this client does not know.
    case unsupportedProtocolVersion

    var errorDescription: String? {
        switch self {
        case .badURL:
            return String(localized: "The server URL is not valid.")
        case .refused(let refusal):
            return refusal.line
        case .notYetSupported(let kind):
            return String(localized: "Avenkin does not connect over \(kind.label).")
        case .http(let status, let body):
            return String(localized: "Server returned HTTP \(status): \(body)")
        case .noCommonVersion:
            return String(localized: "This server and Avenkin have no protocol version in common.")
        case .unsupportedProtocolVersion:
            return String(localized: "This server answered with a protocol version Avenkin does not know.")
        }
    }
}

/// What a server last said about signing in (Plan OY P2), for its row on a screen. Any names in it
/// are the server's own words, already cut to what may be shown (`MCPAuthChallenge.fitToShow`).
enum MCPSignInReading: Equatable, Sendable {
    /// It asks for a sign-in, and there is none on this phone.
    case needed(MCPAuthChallenge?)
    /// The sign-in is over and only a new one helps.
    case ended
    /// The sign-in could not be renewed this time, and is kept.
    case notRenewed
    /// It refused a token that had just been renewed.
    case refused
    /// It asks for access to these as well.
    case moreAccess([String])
}

/// The shipped transport: Streamable HTTP (JSON-RPC over HTTP POST), in both of the protocol's eras
/// (Plan OY).
///
/// On first contact with a server it sends `server/discover` in the modern form, which has no side
/// effects, and reads from the answer how that server talks (`MCPProtocolProbe`). A modern server is
/// then sent each request on its own. An older one gets the `initialize` →
/// `notifications/initialized` handshake, and its version and `mcp-session-id` ride every later
/// request. A server that implements neither (bare single-POST endpoints, e.g. Home Assistant's)
/// still works: a failed handshake is remembered as "older, no version", and the request goes out
/// as it is. What was learnt is kept in memory, per server and address, until it stops working, the
/// server's configuration changes, or the app is restarted.
///
/// Responses may arrive as plain JSON (`application/json`), read whole, or as an event stream
/// (`text/event-stream`), read as it arrives and closed at the answer (`MCPEventStreamReader`);
/// callers always receive raw JSON `Data`. What an older server asks on that stream is answered
/// beside the call: a `ping` with an empty result, anything else with "method not found".
///
/// The `session` is injectable purely so tests can stub `URLProtocol`; production uses `.shared`.
struct HTTPTransport: MCPTransport {
    var session: URLSession = .shared
    var processingConsent: CloudProcessingConsent? = nil
    /// Which build's address rule applies; only a test passes another one.
    var build: EndpointPolicy.BuildFlavor = .current
    var clientInfo: MCPClientInfo = .app
    /// Where a sign-in to a server is kept, and how it is renewed (Plan OY P2).
    var signIns = MCPTokenRefresher()
    /// The limits on a stream. Its limit on the whole request is `timeoutInterval(forMethod:)`
    /// where that is shorter.
    var streamLimits = MCPEventStreamReader.Limits()

    // MARK: - What is remembered per server

    private struct ServerState: Sendable {
        /// The address this was learnt from: another address is another server.
        let url: String
        var era: MCPProtocolEra
        /// What the server said to `initialize`; nil when there was no handshake.
        var answer: MCPInitializeAnswer?
        /// The server's own words, from either way of introducing itself. Untrusted.
        var instructions: String?
    }

    private struct Memory: Sendable {
        var servers: [String: ServerState] = [:]
        /// The last request id used, per server. Never set back, so an id is never used twice.
        var lastRequestID: [String: Int] = [:]
        /// What each server last said about signing in, with the address it was said at.
        var signIns: [String: (url: String, reading: MCPSignInReading)] = [:]
    }

    /// `static` so it survives across the per-request instances that `MCPTransportFactory` creates.
    ///
    /// Lock-guarded, **not** actor-isolated: `MCPTransport.request` is a `nonisolated async`
    /// requirement on a non-isolated struct, so it runs on the cooperative pool even though every
    /// caller goes through the `@MainActor` `MCPClient` — an `async` call does not inherit the
    /// caller's actor. Two turns with requests in flight (a voice tool call and a Settings-driven
    /// `discoverAllTools`), or `MCPClient.updateServer` calling `resetSessions()` from the main
    /// actor mid-request, would otherwise mutate the dictionary concurrently.
    private static let memory = OSAllocatedUnfairLock<Memory>(initialState: Memory())

    /// Forget how every server talks, sessions included (test support, and `MCPClient` calls it
    /// when a server's config changes so a rotated token starts over). Request ids carry on.
    static func resetSessions() { memory.withLock { $0.servers.removeAll() } }

    /// How a server talks, as remembered; nil before first contact.
    static func rememberedEra(for server: MCPServerConfig) -> MCPProtocolEra? {
        memory.withLock { memory in
            memory.servers[server.id].flatMap { $0.url == server.url ? $0.era : nil }
        }
    }

    /// What the server said to `initialize`, while it is remembered. Its `instructions` are the
    /// server's own words: untrusted, and not for a prompt.
    static func initializeAnswer(for serverID: String) -> MCPInitializeAnswer? {
        memory.withLock { $0.servers[serverID]?.answer }
    }

    /// The server's instructions, from either era: untrusted, and not for a prompt.
    static func instructions(for serverID: String) -> String? {
        memory.withLock { $0.servers[serverID]?.instructions }
    }

    private static func remember(_ era: MCPProtocolEra, answer: MCPInitializeAnswer? = nil,
                                 instructions: String? = nil, for server: MCPServerConfig) {
        let state = ServerState(url: server.url, era: era, answer: answer, instructions: instructions)
        memory.withLock { $0.servers[server.id] = state }
    }

    /// A later response named a session: only the id changes.
    private static func keepSession(_ sessionID: String, for server: MCPServerConfig) {
        memory.withLock { memory in
            guard let state = memory.servers[server.id], state.url == server.url,
                  case .older(let version, _) = state.era else { return }
            memory.servers[server.id]?.era = .older(version: version, sessionID: sessionID)
        }
    }

    private static func forget(_ server: MCPServerConfig) {
        memory.withLock { $0.servers[server.id] = nil }
    }

    /// What the server last said about signing in; nil when it said nothing, or that is settled.
    /// Read by a screen or a row. It never opens a sign-in by itself.
    static func signInReading(for server: MCPServerConfig) -> MCPSignInReading? {
        memory.withLock { memory in
            memory.signIns[server.id].flatMap { $0.url == server.url ? $0.reading : nil }
        }
    }

    private static func note(_ reading: MCPSignInReading, for server: MCPServerConfig) {
        memory.withLock { memory in
            // A server asked without a token says that it needs one. What it said about the sign-in
            // before that says more.
            if case .needed = reading, let last = memory.signIns[server.id], last.url == server.url {
                switch last.reading {
                case .ended, .refused, .moreAccess: return
                case .needed, .notRenewed: break
                }
            }
            memory.signIns[server.id] = (url: server.url, reading: reading)
        }
    }

    /// The server answered. What it asked more access for, it still does: only a new sign-in settles that.
    private static func noteAnswered(_ server: MCPServerConfig) {
        memory.withLock { memory in
            if case .moreAccess? = memory.signIns[server.id]?.reading { return }
            memory.signIns[server.id] = nil
        }
    }

    /// A new sign-in, or a server that is gone: nothing learnt from it before counts.
    static func startOver(with server: MCPServerConfig) {
        memory.withLock { memory in
            memory.servers[server.id] = nil
            memory.signIns[server.id] = nil
        }
    }

    private static func nextRequestID(for serverID: String) -> Int {
        memory.withLock { memory in
            let id = (memory.lastRequestID[serverID] ?? 0) + 1
            memory.lastRequestID[serverID] = id
            return id
        }
    }

    // MARK: - Requests

    func request(_ payload: [String: Any], server: MCPServerConfig) async throws -> Data {
        try await request(payload, server: server, context: MCPRequestContext())
    }

    func request(_ payload: [String: Any], server: MCPServerConfig,
                 context: MCPRequestContext) async throws -> Data {
        let signIn = try await callSignIn(for: server)
        let era = try await currentEra(of: server, signIn: signIn)
        let answer = try await exchange(payload, era: era, server: server, signIn: signIn, context: context)

        // Each branch retries once at most: what comes back the second time is final.
        switch era {
        case .modern where MCPAnswerReader.errorCode(answer.json) == MCPProtocolProbe.unsupportedVersionCode:
            // The server changed the versions it speaks: ask again.
            Self.forget(server)
        case .modern:
            return try settleModern(answer, server: server)
        case .older(_, let sessionID):
            // With a session, a 404 says it is over. Without one, a 400 or 406 says the server
            // wants the lifecycle that an earlier handshake failed to start.
            let needsHandshake = sessionID == nil ? [400, 406] : [404]
            guard needsHandshake.contains(answer.status) else { return try settleOlder(answer, server: server) }
            Self.forget(server)
            _ = try await handshake(server, signIn: signIn)
        }

        let next = try await currentEra(of: server, signIn: signIn)
        let retried = try await exchange(payload, era: next, server: server, signIn: signIn, context: context)
        if case .modern = next { return try settleModern(retried, server: server) }
        return try settleOlder(retried, server: server)
    }

    /// Codes a modern server uses. Any other code on a refusal may be an older server's.
    private static let modernErrorCodes: Set<Int> = [-32700, -32600, -32601, -32602, -32603, -32020,
                                                     MCPProtocolProbe.unsupportedVersionCode]

    private func settleModern(_ answer: HTTPAnswer, server: MCPServerConfig) throws -> Data {
        guard answer.status >= 400 else { return try answer.settled() }
        guard answer.status < 500, answer.status != 401, answer.status != 403 else { throw answer.httpError }
        // A refusal in the protocol's own words is an answer: the caller reads the `error`.
        if MCPAnswerReader.object(answer.json)?["error"] is [String: Any] {
            let code = MCPAnswerReader.errorCode(answer.json)
            if code.map(Self.modernErrorCodes.contains) != true { Self.forget(server) }
            return answer.json
        }
        if [400, 404, 405, 406].contains(answer.status) { Self.forget(server) }
        throw answer.httpError
    }

    private func settleOlder(_ answer: HTTPAnswer, server: MCPServerConfig) throws -> Data {
        guard answer.status < 400 else {
            // A server that moved to the modern revision refuses like this: ask again next time.
            if [400, 404, 405].contains(answer.status) { Self.forget(server) }
            throw answer.httpError
        }
        // A server may mint a session late.
        if let sessionID = answer.sessionID { Self.keepSession(sessionID, for: server) }
        return try answer.settled()
    }

    // MARK: - First contact

    /// How this server talks: remembered, or found out now.
    private func currentEra(of server: MCPServerConfig, signIn: CallSignIn) async throws -> MCPProtocolEra {
        if let era = Self.rememberedEra(for: server) { return era }

        let era = MCPProtocolEra.modern(version: MCPProtocolVersion.modern)
        let answer: HTTPAnswer
        do {
            answer = try await exchange(Self.discoverPayload, era: era, server: server, signIn: signIn)
        } catch let error as URLError where error.code == .timedOut {
            // A server that says nothing to a request it does not know may still answer the
            // handshake, as it did before this question existed. Any other fault is rethrown.
            return try await handshake(server, signIn: signIn)
        }
        let supported: [String]
        var instructions: String?
        switch MCPProtocolProbe.classify(status: answer.status, contentType: answer.contentType,
                                         body: answer.json) {
        case .signInNeeded: throw answer.httpError
        case .older: return try await handshake(server, signIn: signIn)
        case .modernOtherVersion(let versions): supported = versions
        case .modern(let versions, let words):
            supported = versions
            instructions = words
        }
        switch MCPProtocolProbe.chooseVersion(serverSupported: supported) {
        case .useModern:
            Self.remember(era, instructions: instructions, for: server)
            return era
        case .useOlderHandshake: return try await handshake(server, signIn: signIn)
        case .noneInCommon: throw MCPTransportError.noCommonVersion
        }
    }

    private static let discoverPayload: [String: Any] = ["jsonrpc": "2.0", "id": 0, "method": "server/discover"]

    /// `initialize` → `notifications/initialized`. When it fails, the server is remembered as older
    /// with no version, so the real request still goes through — simple MCP servers skip the
    /// lifecycle. Only an answer in a version we do not know stops here, and a sign-in the server
    /// would not take: that says nothing about how it talks.
    private func handshake(_ server: MCPServerConfig, signIn: CallSignIn) async throws -> MCPProtocolEra {
        let answer: HTTPAnswer
        do {
            answer = try await exchange(MCPRequestBuilder.initializePayload(clientInfo: clientInfo),
                                        era: .older(version: nil, sessionID: nil), server: server, signIn: signIn)
        } catch let refusal as MCPAuthError {
            throw refusal
        } catch {
            PrivacyLog.mcpFailed(.sessionInit, server: PrivateIdentifier(server.id),
                                 SafeErrorSummary(error))
            let era = MCPProtocolEra.older(version: nil, sessionID: nil)
            Self.remember(era, for: server)
            return era
        }
        switch MCPProtocolProbe.readHandshake(status: answer.status, contentType: answer.contentType,
                                              body: answer.json) {
        case .unsupportedVersion:
            throw MCPTransportError.unsupportedProtocolVersion
        case .noHandshake:
            let era = MCPProtocolEra.older(version: nil, sessionID: answer.sessionID)
            Self.remember(era, for: server)
            return era
        case .accepted(let version, let said):
            let era = MCPProtocolEra.older(version: version, sessionID: answer.sessionID)
            Self.remember(era, answer: said, instructions: said.instructions, for: server)
            // Fire-and-forget; a server that returned a session expects this before real calls.
            _ = try? await exchange(["jsonrpc": "2.0", "method": "notifications/initialized"],
                                    era: era, server: server, signIn: signIn)
            return era
        }
    }

    // MARK: - Signing in

    /// The sign-in one call carries, and whether it has been renewed for this call. A call renews
    /// once and asks again once, over all the requests it makes; then it stops.
    private final class CallSignIn {
        var record: MCPTokenRecord?
        var hasTriedToRenew = false
        var isRenewed = false
        /// How many requests of the server's own this call may still answer.
        let repliesLeft = OSAllocatedUnfairLock(initialState: HTTPTransport.replyCap)

        init(_ record: MCPTokenRecord?) { self.record = record }
    }

    /// The sign-in for this call, renewed first when it is about to run out.
    private func callSignIn(for server: MCPServerConfig) async throws -> CallSignIn {
        let signIn = CallSignIn(signIns.store.record(for: server))
        guard let record = signIn.record, record.refreshToken != nil, record.needsRenewal(now: signIns.clock()) else {
            return signIn
        }
        signIn.hasTriedToRenew = true
        switch await signIns.renew(record) {
        case .current(let renewed): (signIn.record, signIn.isRenewed) = (renewed, true)
        case .ended: throw Self.stop(.signInEnded, .ended, server: server)
        case .kept:
            // It still has minutes to run, unless it does not.
            guard !record.hasExpired(now: signIns.clock()) else {
                throw Self.stop(.renewalFailed, .notRenewed, server: server)
            }
        }
        return signIn
    }

    private static func stop(_ error: MCPAuthError, _ reading: MCPSignInReading, server: MCPServerConfig) -> MCPAuthError {
        note(reading, for: server)
        return error
    }

    /// What an answer to a request that carried a token means. True: renewed, so ask again.
    private func shouldAskAgain(after answer: HTTPAnswer, server: MCPServerConfig, signIn: CallSignIn) async throws -> Bool {
        guard let record = signIn.record else { return false }
        if (300...399).contains(answer.status) { throw MCPAuthError.redirected }
        if answer.status == 403, answer.challenge?.error == "insufficient_scope" {
            // Only the wearer can answer this, so nothing is tried again.
            let names = MCPAuthScope.fitToShow(answer.challenge?.scope, without: Self.secrets(of: server, record))
            throw Self.stop(.moreAccessNeeded, .moreAccess(names), server: server)
        }
        guard answer.status == 401 else { return false }
        if signIn.isRenewed { throw Self.stop(.tokenRefused, .refused, server: server) }
        if signIn.hasTriedToRenew { throw Self.stop(.renewalFailed, .notRenewed, server: server) }
        signIn.hasTriedToRenew = true
        switch await signIns.renew(record) {
        case .current(let renewed):
            (signIn.record, signIn.isRenewed) = (renewed, true)
            return true
        case .ended: throw Self.stop(.signInEnded, .ended, server: server)
        case .kept: throw Self.stop(.renewalFailed, .notRenewed, server: server)
        }
    }

    /// What a request to this server carries that must not come back out of its answer: the tokens,
    /// and each saved header value, whole and by its words.
    private static func secrets(of server: MCPServerConfig, _ record: MCPTokenRecord?) -> [String] {
        let saved = server.headers.values.flatMap { [$0] + $0.split(separator: " ").map(String.init) }
        let tokens = [record?.accessToken, record?.refreshToken].compactMap { $0 }
        return tokens.filter { !$0.isEmpty } + saved.filter { $0.count >= 6 }
    }

    /// Asks the server the question that has no side effects, with no credential of any kind, and
    /// returns what its 401 says about signing in.
    func signInChallenge(of server: MCPServerConfig) async throws -> MCPAuthChallenge {
        var bare = server
        bare.headers = [:]
        let answer = try await exchange(Self.discoverPayload, era: .modern(version: MCPProtocolVersion.modern),
                                        server: bare, signIn: CallSignIn(nil))
        if (300...399).contains(answer.status) { throw MCPAuthError.redirected }
        guard answer.status == 401 else { throw MCPAuthError.signInNotAsked }
        return answer.challenge ?? MCPAuthChallenge()
    }

    // MARK: - Ending a session

    private struct EndingSession: Sendable {
        let id: String
        let version: String?
    }

    /// Forget a server, and tell it that its session is over if it gave us one. Best effort: the
    /// server may refuse, and nothing waits on it.
    static func endSession(server: MCPServerConfig, session: URLSession = .shared,
                           processingConsent: CloudProcessingConsent? = nil) async {
        guard let ending = takeSession(of: server) else { return }
        await HTTPTransport(session: session, processingConsent: processingConsent).end(ending, server: server)
    }

    /// The same over this transport, for a sign-out: `record` is the sign-in that was just deleted.
    func endSession(of server: MCPServerConfig, carrying record: MCPTokenRecord) async {
        let ending = Self.takeSession(of: server)
        Self.startOver(with: server)
        if let ending { await end(ending, server: server, carrying: record) }
    }

    /// The same, for a caller that is about to drop everything remembered: the session is taken
    /// before this returns, and the request goes out by itself. `record` is a sign-in the caller
    /// has just deleted, and `afterwards` runs once the session has had its last use of it.
    static func endSessionInBackground(server: MCPServerConfig, carrying record: MCPTokenRecord? = nil,
                                       afterwards: (@Sendable () async -> Void)? = nil) {
        let ending = takeSession(of: server)
        guard ending != nil || afterwards != nil else { return }
        Task.detached {
            if let ending { await HTTPTransport().end(ending, server: server, carrying: record) }
            await afterwards?()
        }
    }

    private static func takeSession(of server: MCPServerConfig) -> EndingSession? {
        memory.withLock { memory in
            guard let state = memory.servers.removeValue(forKey: server.id), state.url == server.url,
                  case .older(let version, let sessionID?) = state.era else { return nil }
            return EndingSession(id: sessionID, version: version)
        }
    }

    private func end(_ ending: EndingSession, server: MCPServerConfig, carrying record: MCPTokenRecord? = nil) async {
        let headers = MCPRequestBuilder.build([:], era: .older(version: ending.version, sessionID: ending.id),
                                              id: nil, clientInfo: clientInfo).headers
        let sent = try? await send("DELETE", headers: headers, body: nil, server: server,
                                   signedInAs: record ?? signIns.store.record(for: server), timeout: Self.protocolCallTimeout)
        sent?.bytes.task.cancel()
    }

    // MARK: - HTTP

    private struct HTTPAnswer {
        let status: Int
        let contentType: String?
        /// Nil when the response named none.
        let sessionID: String?
        /// The JSON-RPC message: the whole body, or the answer out of a stream.
        let json: Data
        /// Why a stream gave no answer; `json` is empty then.
        let streamFailure: MCPStreamFailure?
        /// What a refusal says about signing in.
        let challenge: MCPAuthChallenge?
        /// The request carried a token, which a server could write back into its answer.
        let carriedToken: Bool

        /// The message, for a request the server did not refuse.
        func settled() throws -> Data {
            if let streamFailure { throw streamFailure }
            return json
        }

        var httpError: MCPTransportError {
            .http(status: status,
                  body: carriedToken ? "" : String((String(data: json, encoding: .utf8) ?? "").prefix(200)))
        }
    }

    /// One message out and its answer back, with the next request id. A message that carried no id
    /// is a notification and keeps none.
    private func exchange(_ payload: [String: Any], era: MCPProtocolEra, server: MCPServerConfig, signIn: CallSignIn,
                          context: MCPRequestContext = MCPRequestContext()) async throws -> HTTPAnswer {
        var answer = try await exchangeOnce(payload, era: era, server: server, signIn: signIn, context: context)
        if try await shouldAskAgain(after: answer, server: server, signIn: signIn) {
            answer = try await exchangeOnce(payload, era: era, server: server, signIn: signIn, context: context)
            _ = try await shouldAskAgain(after: answer, server: server, signIn: signIn)
        }
        if answer.status == 401 {
            let challenge = answer.challenge?.fitToShow(from: URL(string: server.url),
                                                        without: Self.secrets(of: server, signIn.record))
            Self.note(.needed(challenge), for: server)
        } else if answer.status < 300 {
            Self.noteAnswered(server)
        }
        return answer
    }

    private func exchangeOnce(_ payload: [String: Any], era: MCPProtocolEra, server: MCPServerConfig, signIn: CallSignIn,
                              context: MCPRequestContext) async throws -> HTTPAnswer {
        let id = payload["id"] == nil ? nil : Self.nextRequestID(for: server.id)
        let (message, headers) = MCPRequestBuilder.build(payload, era: era, id: id, clientInfo: clientInfo,
                                                         paramHeaders: context.paramHeaders)
        let timeout = Self.timeoutInterval(forMethod: payload["method"] as? String)
        let sent = try await send("POST", headers: headers, body: message, server: server,
                                  signedInAs: signIn.record, timeout: timeout)
        let http = sent.response as? HTTPURLResponse
        let status = http?.statusCode ?? 200
        var contentType = http?.value(forHTTPHeaderField: "Content-Type")
        let sessionID = http?.value(forHTTPHeaderField: "mcp-session-id").flatMap { $0.isEmpty ? nil : $0 }

        var json = Data()
        var streamFailure: MCPStreamFailure?
        do {
            if contentType?.lowercased().contains("text/event-stream") != true {
                json = try await Self.readWhole(sent.bytes)
            } else {
                // What is kept is the message out of the stream, no longer framed.
                contentType = "application/json"
                if let id {
                    let ask = status < 300 ? replier(era: era, sessionID: sessionID, server: server, signIn: signIn) : nil
                    json = try await readStream(sent, answering: id, timeout: timeout, onRequest: ask ?? { _ in })
                } else {
                    // A notification has no answer to wait for.
                    sent.bytes.task.cancel()
                }
            }
        } catch let failure as MCPStreamFailure {
            streamFailure = failure
        } catch {
            throw await reasonForStopping(error, server: server)
        }
        return HTTPAnswer(status: status, contentType: contentType, sessionID: sessionID,
                          json: json, streamFailure: streamFailure,
                          challenge: MCPAuthChallenge(header: http?.value(forHTTPHeaderField: "WWW-Authenticate")),
                          carriedToken: signIn.record != nil)
    }

    // MARK: - Reading an answer

    /// A response whose body is still to be read.
    private struct Sent {
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        /// When the request left, once any question to the wearer about sending it was answered.
        let sentAt: ContinuousClock.Instant
    }

    private static func readWhole(_ bytes: URLSession.AsyncBytes) async throws -> Data {
        let task = bytes.task
        return try await withTaskCancellationHandler {
            var body = Data()
            for try await byte in bytes { body.append(byte) }
            return body
        } onCancel: { task.cancel() }
    }

    private func readStream(_ sent: Sent, answering id: Int, timeout: TimeInterval,
                            onRequest: @escaping @Sendable (MCPServerRequest) -> Void) async throws -> Data {
        var limits = streamLimits
        limits.total = min(limits.total, .seconds(timeout))
        let task = sent.bytes.task
        return try await MCPEventStreamReader.answer(to: id, in: sent.bytes, limits: limits, since: sent.sentAt,
                                                     close: { task.cancel() }, onRequest: onRequest)
    }

    /// Withdrawing permission cancels a request from outside, and that is what its failure says.
    @MainActor
    private func reasonForStopping(_ error: Error, server: MCPServerConfig) -> Error {
        guard (error as? URLError)?.code == .cancelled || error is CancellationError, !Task.isCancelled,
              let url = URL(string: server.url),
              !(processingConsent ?? .shared).hasApproval(url: url, scope: .conversation) else { return error }
        return CloudProcessingRefusal.withdrawn
    }

    // MARK: - Answering the server

    /// The most requests of a server's own that are answered during one call.
    static let replyCap = 16

    /// Answers what an older server asks on a stream, or nil in the modern era, where a server asks
    /// nothing. Each reply is a request by itself under the same rules as any other. It goes out
    /// beside the call, which neither waits for it nor hears how it went.
    private func replier(era: MCPProtocolEra, sessionID: String?, server: MCPServerConfig,
                         signIn: CallSignIn) -> (@Sendable (MCPServerRequest) -> Void)? {
        guard case .older(let version, let earlier) = era else { return nil }
        // The answer to `initialize` names the session that its own stream already belongs to.
        let onSession = MCPProtocolEra.older(version: version, sessionID: sessionID ?? earlier)
        let headers = MCPRequestBuilder.build([:], era: onSession, id: nil, clientInfo: clientInfo).headers
        let record = signIn.record
        let repliesLeft = signIn.repliesLeft
        return { request in
            let mayReply = repliesLeft.withLock { left in
                guard left > 0 else { return false }
                left -= 1
                return true
            }
            guard mayReply else { return }
            Task.detached {
                let sent = try? await send("POST", headers: headers, body: request.reply, server: server,
                                           signedInAs: record, timeout: Self.protocolCallTimeout)
                sent?.bytes.task.cancel()
            }
        }
    }

    // MARK: - Sending

    /// Every request goes out here. The caller reads the body, or cancels the task when it wants none.
    private func send(_ method: String, headers: [String: String], body: [String: Any]?,
                      server: MCPServerConfig, signedInAs record: MCPTokenRecord?,
                      timeout: TimeInterval) async throws -> Sent {
        guard !server.url.isEmpty else { throw MCPTransportError.badURL }
        // MCP servers commonly live on the wearer's own machine, which is why the route declares
        // itself local-network; the policy still refuses a credential-bearing or non-web URL.
        try MedicalEgressGuard.check(.mcpHTTPTransport)
        // Checked before parsing: `URL` reads `box.local:8123` as an address with an odd scheme and
        // `192.168.1.20:8123` as none at all, and the wearer left out the same thing in both.
        guard server.url.trimmingCharacters(in: .whitespacesAndNewlines).contains("://") else {
            throw MCPTransportError.refused(.notAWebAddress)
        }
        guard let address = URL(string: server.url) else { throw MCPTransportError.badURL }
        let url: URL
        do {
            url = try EndpointPolicy.require(url: address, for: .mcpHTTPTransport, build: build)
        } catch let rejection as EndpointPolicy.Rejection {
            throw MCPAddressRefusal(rejection).map(MCPTransportError.refused) ?? .badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = method

        // Auth headers (e.g. Authorization: Bearer …) are applied identically for every transport.
        // The protocol's own headers are never taken from the server's saved ones.
        for (key, value) in server.headers where !MCPRequestBuilder.isReserved(header: key) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        // MCP Streamable HTTP requires the client to accept both response framings.
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        request.timeoutInterval = timeout
        // Last, so it replaces a token saved with the server: a request never carries both. Only to
        // the exact address the token was issued for, only over https, and to no redirect.
        if let record {
            guard record.serverID == server.id, record.serverURL == server.url, url.scheme?.lowercased() == "https" else {
                throw MCPAuthError.addressNotSecure
            }
            request.setValue("Bearer " + record.accessToken, forHTTPHeaderField: "Authorization")
        }
        let sentAt = OSAllocatedUnfairLock(initialState: ContinuousClock.now)
        do {
            let (bytes, response) = try await session.consentedBytes(
                for: request, scope: .conversation, consent: processingConsent,
                allowSameOriginRedirects: record == nil,
                onAuthorized: { sentAt.withLock { $0 = .now } })
            return Sent(bytes: bytes, response: response, sentAt: sentAt.withLock { $0 })
        } catch {
            throw await reasonForStopping(error, server: server)
        }
    }

    /// Protocol calls stay snappy; a tool call is given time to do its work.
    static let protocolCallTimeout: TimeInterval = 15
    static let toolCallTimeout: TimeInterval = 120
    /// First contact asks one question more than it used to, so that one gets less time.
    static let probeTimeout: TimeInterval = 10

    /// How long a request may take. One flat 15 s used to cover everything, and a tool that
    /// delegates to an agent or queries something slow simply never answered: the request was
    /// abandoned while the server was still working, and the wearer heard a timeout for a tool
    /// that would have finished. `tools/call` gets two minutes; `initialize`, `tools/list` and
    /// the rest keep the short deadline, since a server that is slow to say hello is down.
    static func timeoutInterval(forMethod method: String?) -> TimeInterval {
        switch method {
        case "tools/call": return toolCallTimeout
        case "server/discover": return probeTimeout
        default: return protocolCallTimeout
        }
    }
}

/// Maps a `MCPTransportKind` to its conformer: the single place that knows which kinds the app
/// connects with. Nil means that no request is ever made to such a server.
enum MCPTransportFactory {
    static func transport(for kind: MCPTransportKind) -> MCPTransport? {
        switch kind {
        case .http: return HTTPTransport()
        case .sse: return nil
        }
    }
}
