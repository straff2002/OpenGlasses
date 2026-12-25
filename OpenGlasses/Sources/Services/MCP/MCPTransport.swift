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
            return String(localized: "Avenkin makes an unencrypted connection only to an address on your own network or to a Tailscale name ending in .ts.net. Use one of those, or an address that starts with https://.",
                          comment: "Shown under an MCP tool server whose address starts with http:// and is on the public internet. Tailscale is a product name; keep .ts.net and https:// as they are.")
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
        }
    }
}

/// The shipped transport: Streamable HTTP (JSON-RPC over HTTP POST) with the MCP session
/// lifecycle. On first contact with a server it performs the MCP handshake (`initialize` →
/// `notifications/initialized`) and captures the `mcp-session-id` header; subsequent requests
/// carry that header. Responses may arrive as plain JSON (`application/json`) or SSE-framed
/// (`text/event-stream` — FastMCP and the official TS server always frame POST responses this
/// way), so the JSON-RPC payload is unwrapped via `SSEEventParser` before it's returned; callers
/// always receive raw JSON `Data`. Servers that implement neither (bare single-POST endpoints,
/// e.g. Home Assistant's) still work: a failed handshake marks the server "no session" and the
/// request proceeds exactly as before.
///
/// What the server answers to `initialize` is read and kept per server (`initializeAnswer(for:)`,
/// Plan OY). Nothing acts on it: the version is recorded, and the server's instructions never reach
/// a prompt.
///
/// The `session` is injectable purely so tests can stub `URLProtocol`; production uses `.shared`.
struct HTTPTransport: MCPTransport {
    var session: URLSession = .shared
    var processingConsent: CloudProcessingConsent? = nil
    /// Which build's address rule applies; only a test passes another one.
    var build: EndpointPolicy.BuildFlavor = .current

    /// What first contact with a server left behind.
    private struct ServerSession {
        /// Empty string means "initialized, server doesn't use sessions".
        var id: String
        /// What the server said to `initialize`; nil when it failed or could not be read.
        var answer: MCPInitializeAnswer?
    }

    /// Per-server MCP sessions, `static` so they survive across the per-request instances that
    /// `MCPTransportFactory` creates. Absent key means "not yet initialized".
    ///
    /// Lock-guarded, **not** actor-isolated: `MCPTransport.request` is a `nonisolated async`
    /// requirement on a non-isolated struct, so it runs on the cooperative pool even though every
    /// caller goes through the `@MainActor` `MCPClient` — an `async` call does not inherit the
    /// caller's actor. Two turns with requests in flight (a voice tool call and a Settings-driven
    /// `discoverAllTools`), or `MCPClient.updateServer` calling `resetSessions()` from the main
    /// actor mid-request, would otherwise mutate the dictionary concurrently.
    private static let sessionStore = OSAllocatedUnfairLock<[String: ServerSession]>(initialState: [:])

    /// Clear cached sessions (test support, and `MCPClient` calls it when a server's config
    /// changes so a rotated token re-handshakes).
    static func resetSessions() { sessionStore.withLock { $0.removeAll() } }

    /// The cached session ID for a server: `nil` = never initialized, `""` = initialized and the
    /// server doesn't use sessions.
    private static func session(for serverID: String) -> String? {
        sessionStore.withLock { $0[serverID]?.id }
    }

    /// What the server said to `initialize`, while its session is cached. Its `instructions` are
    /// the server's own words: untrusted, and not for a prompt.
    static func initializeAnswer(for serverID: String) -> MCPInitializeAnswer? {
        sessionStore.withLock { $0[serverID]?.answer }
    }

    /// First contact is over: remember the session and what the server said.
    private static func startSession(_ sessionID: String, answer: MCPInitializeAnswer?, for serverID: String) {
        sessionStore.withLock { $0[serverID] = ServerSession(id: sessionID, answer: answer) }
    }

    /// A later response named a session: only the id changes, and the answer stays.
    private static func setSession(_ sessionID: String, for serverID: String) {
        sessionStore.withLock { $0[serverID, default: ServerSession(id: sessionID)].id = sessionID }
    }

    private static func clearSession(for serverID: String) {
        sessionStore.withLock { $0[serverID] = nil }
    }

    func request(_ payload: [String: Any], server: MCPServerConfig) async throws -> Data {
        // First contact with this server: run the MCP initialize handshake.
        if Self.session(for: server.id) == nil {
            await initializeSession(server: server)
        }

        let sessionID = Self.session(for: server.id)
        let (data, response) = try await sendHTTP(payload, server: server, sessionID: sessionID)
        guard let httpResponse = response as? HTTPURLResponse else { return data }

        // 400/406 while we hold no real session → the server requires the MCP session
        // lifecycle (a previous handshake failed or expired). Re-initialize and retry once.
        if (httpResponse.statusCode == 400 || httpResponse.statusCode == 406), (sessionID ?? "").isEmpty {
            Self.clearSession(for: server.id)
            await initializeSession(server: server)
            let (retryData, retryResponse) = try await sendHTTP(payload, server: server,
                                                                sessionID: Self.session(for: server.id))
            if let retryHTTP = retryResponse as? HTTPURLResponse, retryHTTP.statusCode >= 400 {
                let body = String(data: retryData, encoding: .utf8) ?? ""
                throw MCPTransportError.http(status: retryHTTP.statusCode, body: String(body.prefix(200)))
            }
            return extractJSON(from: retryData, response: retryResponse, payload: payload)
        }

        if httpResponse.statusCode >= 400 {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw MCPTransportError.http(status: httpResponse.statusCode, body: String(body.prefix(200)))
        }

        // Capture a session ID from any successful response (a server may mint one late).
        if let newSessionID = httpResponse.value(forHTTPHeaderField: "mcp-session-id") {
            Self.setSession(newSessionID, for: server.id)
        }

        return extractJSON(from: data, response: response, payload: payload)
    }

    // MARK: - MCP session handshake

    /// `initialize` → `notifications/initialized`. On failure the server is marked "no session
    /// needed" so the real request still goes through — simple MCP servers skip the lifecycle.
    private func initializeSession(server: MCPServerConfig) async {
        let initPayload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 0,
            "method": "initialize",
            "params": [
                "protocolVersion": "2024-11-05",
                "capabilities": [:] as [String: Any],
                "clientInfo": ["name": "Avenkin", "version": "1.0"] as [String: Any],
            ] as [String: Any],
        ]
        do {
            let (data, response) = try await sendHTTP(initPayload, server: server, sessionID: nil)
            let http = response as? HTTPURLResponse
            let sessionID = http?.value(forHTTPHeaderField: "mcp-session-id") ?? ""
            var answer: MCPInitializeAnswer?
            if let http, http.statusCode < 400 {
                answer = MCPAnswerReader.readInitialize(
                    extractJSON(from: data, response: response, payload: initPayload))
            }
            Self.startSession(sessionID, answer: answer, for: server.id)   // "" = server doesn't use sessions

            // Fire-and-forget; a server that returned a session expects this before real calls.
            let notifPayload: [String: Any] = ["jsonrpc": "2.0", "method": "notifications/initialized"]
            _ = try? await sendHTTP(notifPayload, server: server,
                                    sessionID: sessionID.isEmpty ? nil : sessionID)
        } catch {
            Self.startSession("", answer: nil, for: server.id)
            PrivacyLog.mcpFailed(.sessionInit, server: PrivateIdentifier(server.id),
                                 SafeErrorSummary(error))
        }
    }

    // MARK: - HTTP

    private func sendHTTP(_ payload: [String: Any], server: MCPServerConfig,
                          sessionID: String?) async throws -> (Data, URLResponse) {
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
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // MCP Streamable HTTP requires the client to accept both response framings.
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let sessionID, !sessionID.isEmpty {
            request.setValue(sessionID, forHTTPHeaderField: "mcp-session-id")
        }

        // Auth headers (e.g. Authorization: Bearer …) are applied identically for every transport.
        for (key, value) in server.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.timeoutInterval = Self.timeoutInterval(forMethod: payload["method"] as? String)
        return try await session.consentedData(for: request, scope: .conversation, consent: processingConsent)
    }

    /// Protocol calls stay snappy; a tool call is given time to do its work.
    static let protocolCallTimeout: TimeInterval = 15
    static let toolCallTimeout: TimeInterval = 120

    /// How long a request may take. One flat 15 s used to cover everything, and a tool that
    /// delegates to an agent or queries something slow simply never answered: the request was
    /// abandoned while the server was still working, and the wearer heard a timeout for a tool
    /// that would have finished. `tools/call` gets two minutes; `initialize`, `tools/list` and
    /// the rest keep the short deadline, since a server that is slow to say hello is down.
    static func timeoutInterval(forMethod method: String?) -> TimeInterval {
        method == "tools/call" ? toolCallTimeout : protocolCallTimeout
    }

    // MARK: - SSE response unwrapping

    /// If the server answered in `text/event-stream` framing, pull the JSON-RPC response out of
    /// the SSE events — matched to the request's `id` where possible (a stream can interleave
    /// notifications, or requests of the server's own, before the response), else the first
    /// response of any id. Plain JSON passes through.
    private func extractJSON(from data: Data, response: URLResponse, payload: [String: Any]) -> Data {
        let contentType = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
        guard contentType.contains("text/event-stream"),
              let body = String(data: data, encoding: .utf8) else { return data }
        let events = SSEEventParser.parse(body)
        if let rpcID = payload["id"] as? Int,
           let matched = SSEEventParser.jsonRPCResponse(in: events, id: rpcID) {
            return matched
        }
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
