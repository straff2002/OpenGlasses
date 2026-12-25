import Foundation
import os.lock

/// The wire transport a server speaks. The catalogue and editor pick one; `MCPClient` selects the
/// matching `MCPTransport` conformer at request time (`MCPTransportFactory`). Today only `.http`
/// has a live network path — `.sse` framing is shipped and unit-tested (`SSEEventParser`) but its
/// streaming initialize-handshake is deferred (Plan V). Keeping the kind on the config now means a
/// catalogue entry's transport is captured at install time and ready when the SSE path lands.
enum MCPTransportKind: String, Codable, CaseIterable, Identifiable {
    case http   // JSON-RPC over a single HTTP POST (Streamable HTTP) — the shipped path
    case sse    // Server-Sent Events stream with a session handshake — framing shipped, streaming deferred

    var id: String { rawValue }

    var label: String {
        switch self {
        case .http: return String(localized: "HTTP (Streamable)")
        case .sse:  return String(localized: "SSE (Server-Sent Events)")
        }
    }

    /// Whether a live network round-trip is wired today. `.sse` is `false` until the streaming
    /// handshake lands; the UI uses this to warn before installing an SSE-only server.
    var isLive: Bool { self == .http }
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
        case .oauth:  return "OAuth"
        case .header: return String(localized: "API-key header")
        }
    }

    /// Whether sign-in is fully automated today. OAuth automation is deferred, so `oauth` is `false`.
    var isAutomated: Bool { self != .oauth }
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
/// Responses may arrive as plain JSON (`application/json`) or SSE-framed (`text/event-stream`), so
/// the JSON-RPC payload is unwrapped via `SSEEventParser` before it's returned; callers always
/// receive raw JSON `Data`.
///
/// The `session` is injectable purely so tests can stub `URLProtocol`; production uses `.shared`.
struct HTTPTransport: MCPTransport {
    var session: URLSession = .shared
    var processingConsent: CloudProcessingConsent? = nil
    /// Which build's address rule applies; only a test passes another one.
    var build: EndpointPolicy.BuildFlavor = .current
    var clientInfo: MCPClientInfo = .app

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
        let era = try await currentEra(of: server)
        let answer = try await exchange(payload, era: era, server: server, context: context)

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
            _ = try await handshake(server)
        }

        let next = try await currentEra(of: server)
        let retried = try await exchange(payload, era: next, server: server, context: context)
        if case .modern = next { return try settleModern(retried, server: server) }
        return try settleOlder(retried, server: server)
    }

    /// Codes a modern server uses. Any other code on a refusal may be an older server's.
    private static let modernErrorCodes: Set<Int> = [-32700, -32600, -32601, -32602, -32603, -32020,
                                                     MCPProtocolProbe.unsupportedVersionCode]

    private func settleModern(_ answer: HTTPAnswer, server: MCPServerConfig) throws -> Data {
        guard answer.status >= 400 else { return answer.json }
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
        return answer.json
    }

    // MARK: - First contact

    /// How this server talks: remembered, or found out now.
    private func currentEra(of server: MCPServerConfig) async throws -> MCPProtocolEra {
        if let era = Self.rememberedEra(for: server) { return era }

        let era = MCPProtocolEra.modern(version: MCPProtocolVersion.modern)
        let answer: HTTPAnswer
        do {
            answer = try await exchange(["jsonrpc": "2.0", "id": 0, "method": "server/discover"],
                                        era: era, server: server)
        } catch let error as URLError where error.code == .timedOut {
            // A server that says nothing to a request it does not know may still answer the
            // handshake, as it did before this question existed. Any other fault is rethrown.
            return try await handshake(server)
        }
        let supported: [String]
        var instructions: String?
        switch MCPProtocolProbe.classify(status: answer.status, contentType: answer.contentType,
                                         body: answer.body) {
        case .signInNeeded: throw answer.httpError
        case .older: return try await handshake(server)
        case .modernOtherVersion(let versions): supported = versions
        case .modern(let versions, let words):
            supported = versions
            instructions = words
        }
        switch MCPProtocolProbe.chooseVersion(serverSupported: supported) {
        case .useModern:
            Self.remember(era, instructions: instructions, for: server)
            return era
        case .useOlderHandshake: return try await handshake(server)
        case .noneInCommon: throw MCPTransportError.noCommonVersion
        }
    }

    /// `initialize` → `notifications/initialized`. When it fails, the server is remembered as older
    /// with no version, so the real request still goes through — simple MCP servers skip the
    /// lifecycle. Only an answer in a version we do not know stops here.
    private func handshake(_ server: MCPServerConfig) async throws -> MCPProtocolEra {
        let answer: HTTPAnswer
        do {
            answer = try await exchange(MCPRequestBuilder.initializePayload(clientInfo: clientInfo),
                                        era: .older(version: nil, sessionID: nil), server: server)
        } catch {
            PrivacyLog.mcpFailed(.sessionInit, server: PrivateIdentifier(server.id),
                                 SafeErrorSummary(error))
            let era = MCPProtocolEra.older(version: nil, sessionID: nil)
            Self.remember(era, for: server)
            return era
        }
        switch MCPProtocolProbe.readHandshake(status: answer.status, contentType: answer.contentType,
                                              body: answer.body) {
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
                                    era: era, server: server)
            return era
        }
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

    /// The same, for a caller that is about to drop everything remembered: the session is taken
    /// before this returns, and the request goes out by itself.
    static func endSessionInBackground(server: MCPServerConfig) {
        guard let ending = takeSession(of: server) else { return }
        Task.detached { await HTTPTransport().end(ending, server: server) }
    }

    private static func takeSession(of server: MCPServerConfig) -> EndingSession? {
        memory.withLock { memory in
            guard let state = memory.servers.removeValue(forKey: server.id), state.url == server.url,
                  case .older(let version, let sessionID?) = state.era else { return nil }
            return EndingSession(id: sessionID, version: version)
        }
    }

    private func end(_ ending: EndingSession, server: MCPServerConfig) async {
        let headers = MCPRequestBuilder.build([:], era: .older(version: ending.version, sessionID: ending.id),
                                              id: nil, clientInfo: clientInfo).headers
        _ = try? await send("DELETE", headers: headers, body: nil, server: server,
                            timeout: Self.protocolCallTimeout)
    }

    // MARK: - HTTP

    private struct HTTPAnswer {
        let status: Int
        let contentType: String?
        /// Nil when the response named none.
        let sessionID: String?
        let body: Data
        /// The JSON-RPC message in the body, out of its stream framing.
        let json: Data

        var httpError: MCPTransportError {
            .http(status: status, body: String((String(data: body, encoding: .utf8) ?? "").prefix(200)))
        }
    }

    /// One message out and its answer back, with the next request id. A message that carried no id
    /// is a notification and keeps none.
    private func exchange(_ payload: [String: Any], era: MCPProtocolEra, server: MCPServerConfig,
                          context: MCPRequestContext = MCPRequestContext()) async throws -> HTTPAnswer {
        let id = payload["id"] == nil ? nil : Self.nextRequestID(for: server.id)
        let (message, headers) = MCPRequestBuilder.build(payload, era: era, id: id, clientInfo: clientInfo,
                                                         paramHeaders: context.paramHeaders)
        let (data, response) = try await send(
            "POST", headers: headers, body: message, server: server,
            timeout: Self.timeoutInterval(forMethod: payload["method"] as? String))
        let http = response as? HTTPURLResponse
        let contentType = http?.value(forHTTPHeaderField: "Content-Type")
        let sessionID = http?.value(forHTTPHeaderField: "mcp-session-id")
        return HTTPAnswer(status: http?.statusCode ?? 200, contentType: contentType,
                          sessionID: sessionID?.isEmpty == false ? sessionID : nil, body: data,
                          json: Self.extractJSON(from: data, contentType: contentType, id: id))
    }

    private func send(_ method: String, headers: [String: String], body: [String: Any]?,
                      server: MCPServerConfig, timeout: TimeInterval) async throws -> (Data, URLResponse) {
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
        return try await session.consentedData(for: request, scope: .conversation, consent: processingConsent)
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

    // MARK: - SSE response unwrapping

    /// If the server answered in `text/event-stream` framing, pull the JSON-RPC response out of
    /// the SSE events — matched to the request's `id` where possible (a stream can interleave
    /// notifications, or requests of the server's own, before the response), else the first
    /// response of any id. Plain JSON passes through.
    private static func extractJSON(from data: Data, contentType: String?, id: Int?) -> Data {
        guard contentType?.lowercased().contains("text/event-stream") == true,
              let body = String(data: data, encoding: .utf8) else { return data }
        let events = SSEEventParser.parse(body)
        if let id, let matched = SSEEventParser.jsonRPCResponse(in: events, id: id) { return matched }
        return SSEEventParser.firstJSONRPCResponse(in: events) ?? data
    }
}

/// Placeholder for the SSE transport while its live streaming handshake is deferred (Plan V). It
/// throws `notYetSupported`, so selecting an SSE server fails cleanly (the model is told the call
/// didn't go through) rather than silently doing nothing. The deterministic `SSEEventParser` that
/// the real transport will build on ships and is unit-tested in this PR.
struct SSEUnavailableTransport: MCPTransport {
    func request(_ payload: [String: Any], server: MCPServerConfig) async throws -> Data {
        throw MCPTransportError.notYetSupported(.sse)
    }
}

/// Maps a `MCPTransportKind` to its conformer. The single place that knows which transports are
/// live; `MCPClient.mcpRequest` calls through here so HTTP stays unchanged and SSE slots in later
/// by replacing `SSEUnavailableTransport` with the real streaming conformer.
enum MCPTransportFactory {
    static func transport(for kind: MCPTransportKind) -> MCPTransport {
        switch kind {
        case .http: return HTTPTransport()
        case .sse:  return SSEUnavailableTransport()
        }
    }
}
