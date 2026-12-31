import Foundation

/// How a `tools/call` ended, as far as the server's answer says.
enum MCPCallOutcome: Equatable {
    case answered(String)
    /// The server answered that the call failed. The string is the reason for the model; anything
    /// the server wrote is already inside the untrusted envelope.
    case failed(String)

    var text: String {
        switch self {
        case .answered(let text), .failed(let text): return text
        }
    }
}

/// What is known about one server's way of talking and its tool list (Plan OY), for the servers
/// screen. Kept in memory only.
struct MCPServerProtocolStatus: Equatable, Sendable {
    enum Era: String, Sendable {
        case modern, older
        /// Answers requests, but has no handshake.
        case olderWithoutHandshake
    }
    enum Problem: String, Sendable { case noCommonVersion, unknownVersion }

    /// Nil until the server has answered.
    var era: Era?
    var version: String?
    /// Why the server cannot be talked to; nil when it can.
    var problem: Problem?
    /// Tools the server listed past the most that are kept.
    var toolsLeftUnread = 0
    /// Whether the list goes on past what was read, by an unknown amount.
    var hasUnreadPages = false
    /// Tools left out because they ask for headers the protocol does not allow.
    var toolsWithInvalidHeaders = 0
    /// When the tool list was last read to a usable end.
    var listReadAt: Date?
    /// How long the server said that list stays fresh. Only a modern server says so.
    var listTTLMs: Int?
}

/// Lightweight MCP (Model Context Protocol) client for connecting to external tool servers.
/// Discovers tools via tools/list, executes them via tools/call.
/// Supports Streamable HTTP transport (JSON-RPC over HTTP POST).
@MainActor
final class MCPClient: ObservableObject {
    @Published var servers: [MCPServerConfig] = Config.mcpServers
    @Published var discoveredTools: [MCPTool] = []
    @Published var isDiscovering = false

    /// Ids of the servers whose last discovery stopped before the end of their tool list, so some
    /// of their tools are missing here (Plan OY). The server's row says so from `protocolStatus`.
    @Published private(set) var serversWithUnreadTools: Set<String> = []

    /// Why the last discovery could not read a server's tools, by server id, in words for the wearer
    /// (`MCPConnectionProblem`). Only failures the app can explain are here, and a line never
    /// holds the server's address.
    @Published private(set) var connectionProblems: [String: String] = [:]

    /// What each server last said about signing in, by server id, for its row (Plan OY P2). Nothing
    /// here opens a sign-in.
    @Published private(set) var signInReadings: [String: MCPSignInReading] = [:]

    /// Where `signInReadings` come from; tests pass their own.
    var readSignIn: (MCPServerConfig) -> MCPSignInReading? = { HTTPTransport.signInReading(for: $0) }

    /// How each server talks and what was left out of its list, by server id.
    @Published private(set) var protocolStatus: [String: MCPServerProtocolStatus] = [:]

    /// A server's list is not read again on return to the front sooner than this, whatever
    /// freshness it claims.
    nonisolated static let listRefreshFloor: TimeInterval = 15 * 60
    /// A refused call reads the server's list again at most this often.
    nonisolated static let relistInterval: TimeInterval = 60

    /// The time, injectable for tests.
    var clock: () -> Date = { Date() }
    private var lastRelist: [String: Date] = [:]
    private var isRefreshingLists = false

    /// The most pages, and the most tools, read from one server's list.
    nonisolated static let toolListPageCap = 20
    nonisolated static let toolListToolCap = 500

    /// Recent outbound egress-screen decisions (most recent first), for the trust UI. Capped.
    @Published private(set) var recentEgressDecisions: [EgressDecision] = []

    /// Live source of native tool names, so the discovery-time `ToolDefinitionScanner` can flag
    /// MCP tools that collide with local ones. Injected by AppState; empty until then (the
    /// high-impact shadow check uses `PromptInjectionPolicy.highImpactTools` directly, so the
    /// critical safety check works even without this).
    var nativeToolNames: () -> Set<String> = { [] }

    /// Test seam: when set, every JSON-RPC round-trip goes through this transport instead of the
    /// factory-selected one, so discovery is testable without the network.
    var transportOverride: MCPTransport?

    /// How a sign-in to a removed or changed server is ended; tests pass their own.
    var signOut = MCPSignOut()

    /// Digests of the tool definitions last accepted, per server (W04.4). Injected so a test writes
    /// to its own directory; nil disables re-review entirely, which is the pre-W04.4 behaviour and
    /// only ever wanted in a fixture.
    lazy var definitionDigests: ToolDefinitionDigestStore? = ToolDefinitionDigestStore.shared

    // MARK: - Tool Discovery

    /// Re-discover tools for installed servers at launch (BM P6). Discovered tools live only in
    /// memory, so without this they vanish on relaunch until the user re-taps "Discover Tools" —
    /// quietly breaking the catalogue's promise and leaving the Plan R definition screen
    /// point-in-time. Discovery re-runs `ToolDefinitionScanner` per tool, so a definition that
    /// changed since the last launch is re-screened too. No-op with no enabled servers.
    func rediscoverAtLaunch() async {
        guard servers.contains(where: \.enabled) else { return }
        await discoverAllTools()
    }

    /// Discover all tools from all configured MCP servers.
    func discoverAllTools() async {
        isDiscovering = true
        defer { isDiscovering = false }

        var tools: [MCPTool] = []
        for server in servers where server.enabled {
            guard let list = await readToolList(from: server) else {
                forgetLeftOutTools(of: server)
                continue
            }
            tools.append(contentsOf: list.tools)
        }
        discoveredTools = tools
        PrivacyLog.mcpDiscovery(tools: tools.count, servers: servers.filter(\.enabled).count)
    }

    /// Read again the lists that have outlived the freshness their server gave them. Called when
    /// the app comes to the front, never on a timer. A server that gave no freshness is left alone.
    func refreshStaleToolLists(now: Date = Date()) async {
        guard !isDiscovering, !isRefreshingLists else { return }
        isRefreshingLists = true
        defer { isRefreshingLists = false }

        for server in servers where server.enabled {
            guard let status = protocolStatus[server.id], let readAt = status.listReadAt,
                  let ttl = status.listTTLMs,
                  now.timeIntervalSince(readAt) > max(Double(ttl) / 1000, Self.listRefreshFloor)
            else { continue }
            await rereadToolList(of: server)
        }
    }

    /// Read one server's list and put it in place of what was offered from it. Nil, and nothing
    /// changed, when the list could not be read or the server's configuration moved meanwhile.
    @discardableResult
    private func rereadToolList(of server: MCPServerConfig) async -> ToolList? {
        guard let list = await readToolList(from: server),
              let current = self.server(id: server.id), current.enabled,
              Self.sameConnection(current, server) else { return nil }
        // In the same place as before, so the order the model sees does not change.
        let index = discoveredTools.firstIndex { $0.serverId == server.id } ?? discoveredTools.count
        var tools = discoveredTools
        tools.removeAll { $0.serverId == server.id }
        tools.insert(contentsOf: list.tools, at: index)
        discoveredTools = tools
        return list
    }

    /// Read a server's tool list again, because the wearer signed in to it or out of it.
    func readToolsAgain(of server: MCPServerConfig) async {
        guard let current = self.server(id: server.id), current.enabled, current.url == server.url else { return }
        await rereadToolList(of: current)
    }

    /// Stop offering what a server listed. `rereadToolList` leaves the old list in place when the
    /// server does not answer with a new one.
    func dropTools(ofServer id: String) {
        discoveredTools.removeAll { $0.serverId == id }
    }

    /// Take over what the server last said about signing in. Published only when it changed.
    func refreshSignInReading(of server: MCPServerConfig) {
        guard self.server(id: server.id)?.url == server.url else { return }
        let reading = readSignIn(server)
        if signInReadings[server.id] != reading { signInReadings[server.id] = reading }
    }

    /// Discover tools from a single MCP server, every page of its list (Plan OY).
    func discoverTools(from server: MCPServerConfig) async -> [MCPTool] {
        await readToolList(from: server)?.tools ?? []
    }

    private struct ToolList {
        var tools: [MCPTool]
        /// Names left out because their header annotations are not valid.
        var leftOut: Set<String>
        /// Whether every tool the server has was read.
        var isComplete: Bool
    }

    /// Nil when not even the first page could be read.
    ///
    /// The server decides how many pages there are, so the reading is bounded: it stops at
    /// `toolListPageCap` pages, at `toolListToolCap` tools, when the server hands back the cursor it
    /// was just sent, and when a later page fails. What was read by then is kept, and the server is
    /// marked in `serversWithUnreadTools`.
    private func readToolList(from server: MCPServerConfig) async -> ToolList? {
        var listed: [[String: Any]] = []
        var cursor: String?
        var pagesRead = 0
        var isComplete = false
        var overCap = 0
        var hasMorePages = true
        var ttlMs: Int?

        while true {
            let params: [String: Any] = cursor.map { ["cursor": $0] } ?? [:]
            let payload: [String: Any] = [
                "jsonrpc": "2.0",
                "id": 1,
                "method": "tools/list",
                "params": params,
            ]
            var answer: MCPToolsPage?
            var failure: Error?
            do {
                answer = MCPAnswerReader.readToolsPage(try await mcpRequest(server: server, payload: payload))
            } catch {
                failure = error
            }
            // The first page settles whether the server can be reached; a later one changes nothing.
            if pagesRead == 0 {
                if let failure {
                    connectionProblems[server.id] = MCPConnectionProblem.line(
                        for: failure, host: URL(string: server.url)?.host,
                        // A saved header with one of the protocol's own names is never sent.
                        sendsHeader: server.headers.keys.contains { !MCPRequestBuilder.isReserved(header: $0) })
                } else {
                    connectionProblems[server.id] = answer == nil ? MCPConnectionProblem.notAToolList : nil
                }
            }
            guard let page = answer else {
                PrivacyLog.mcpFailed(.discovery, server: PrivateIdentifier(server.id))
                if pagesRead == 0 {
                    serversWithUnreadTools.remove(server.id)
                    noteContact(with: server, failure: failure)
                    return nil
                }
                break
            }
            pagesRead += 1
            // The list is as fresh as its shortest-lived page.
            if let pageTTL = page.ttlMs { ttlMs = min(ttlMs ?? pageTTL, pageTTL) }
            listed.append(contentsOf: page.tools)
            if listed.count > Self.toolListToolCap {
                overCap = listed.count - Self.toolListToolCap
                listed.removeLast(overCap)
                hasMorePages = page.nextCursor != nil
                break
            }
            guard let next = page.nextCursor else {
                isComplete = true
                hasMorePages = false
                break
            }
            if next == cursor || pagesRead == Self.toolListPageCap
                || listed.count == Self.toolListToolCap { break }
            cursor = next
        }

        if isComplete {
            serversWithUnreadTools.remove(server.id)
        } else {
            serversWithUnreadTools.insert(server.id)
        }

        // The protocol requires a tool whose header annotations are not valid to be left out.
        var leftOut: Set<String> = []
        var invalid = 0
        listed.removeAll { definition in
            let schema = definition["inputSchema"] as? [String: Any] ?? [:]
            guard case .failure = MCPToolHeaderAnnotations.plan(inputSchema: schema) else { return false }
            invalid += 1
            if let name = definition["name"] as? String { leftOut.insert(name) }
            return true
        }
        if invalid > 0 { PrivacyLog.mcpToolsLeftOut(invalid, server: PrivateIdentifier(server.id)) }

        noteContact(with: server) { status in
            status.toolsLeftUnread = overCap
            status.hasUnreadPages = hasMorePages
            status.toolsWithInvalidHeaders = invalid
            status.listReadAt = self.clock()
            status.listTTLMs = status.era == .modern || status.era == nil ? ttlMs : nil
        }
        let nativeNames = nativeToolNames()
        return ToolList(tools: listed.compactMap { reviewedTool($0, from: server, nativeNames: nativeNames) },
                        leftOut: leftOut, isComplete: isComplete)
    }

    /// Record how a server talks now, and what else `update` has to say about it. A server removed
    /// or changed while it was answering is not recorded.
    private func noteContact(with server: MCPServerConfig, failure: Error? = nil,
                             update: (inout MCPServerProtocolStatus) -> Void = { _ in }) {
        guard let current = self.server(id: server.id), Self.sameConnection(current, server) else { return }
        var status = protocolStatus[server.id] ?? MCPServerProtocolStatus()
        switch HTTPTransport.rememberedEra(for: server) {
        case .modern(let version)?: (status.era, status.version) = (.modern, version)
        case .older(let version?, _)?: (status.era, status.version) = (.older, version)
        case .older(.none, _)?: (status.era, status.version) = (.olderWithoutHandshake, nil)
        case nil: (status.era, status.version) = (nil, nil)
        }
        switch failure as? MCPTransportError {
        case .noCommonVersion?: status.problem = .noCommonVersion
        case .unsupportedProtocolVersion?: status.problem = .unknownVersion
        default: status.problem = nil
        }
        update(&status)
        if protocolStatus[server.id] != status { protocolStatus[server.id] = status }
    }

    /// None of the server's tools are offered any more, so what was left out of them says nothing.
    private func forgetLeftOutTools(of server: MCPServerConfig) {
        guard var status = protocolStatus[server.id] else { return }
        status.toolsLeftUnread = 0
        status.hasUnreadPages = false
        status.toolsWithInvalidHeaders = 0
        if protocolStatus[server.id] != status { protocolStatus[server.id] = status }
    }

    /// Whether two configurations reach the same server the same way.
    private static func sameConnection(_ a: MCPServerConfig, _ b: MCPServerConfig) -> Bool {
        a.url == b.url && a.headers == b.headers && a.transport == b.transport
    }

    /// One listed definition, screened and reviewed. Every tool of every page comes through here.
    private func reviewedTool(_ toolDict: [String: Any], from server: MCPServerConfig,
                              nativeNames: Set<String>) -> MCPTool? {
        guard let name = toolDict["name"] as? String else { return nil }
        let description = toolDict["description"] as? String ?? ""
        let inputSchema = toolDict["inputSchema"] as? [String: Any] ?? [:]
        var tool = MCPTool(
            name: name,
            description: description,
            inputSchema: inputSchema,
            serverId: server.id,
            serverLabel: server.label,
            annotations: toolDict["annotations"] as? [String: Any] ?? [:]
        )
        // Discovery-time tool-poisoning scan (Plan R): attacker-authored definitions are
        // screened before they can ever be offered to the model.
        let scanned = ToolDefinitionScanner.scan(tool, nativeNames: nativeNames)
        // W04.4: a server that passed review and then changed its definitions is the shape a
        // compromise takes. The digest of what was last accepted is remembered per server, so a
        // moved contract is quarantined until somebody looks at it again.
        let identity = ToolDispatchSeam.mcpServer(id: server.id).identity
        let digest = ToolDefinitionDigest.digest(name: name, description: description,
                                                 schema: inputSchema)
        let outcome = ToolDefinitionReviewPolicy.evaluate(
            scanned: scanned,
            previous: definitionDigests?.review(server: identity, tool: name),
            current: digest)
        if outcome.shouldRecord {
            definitionDigests?.recordReviewed(server: identity, tool: name, digest: digest)
        }
        tool.trust = outcome.trust
        // The scanner's reason quotes the attacker-authored definition it objected to, so the
        // verdict is logged and the reason stays in the trust UI.
        if case .blocked = tool.trust {
            PrivacyLog.mcpToolScreened(.blocked, tool: name, server: PrivateIdentifier(server.id))
        } else if case .quarantined = tool.trust {
            PrivacyLog.mcpToolScreened(.quarantined, tool: name, server: PrivateIdentifier(server.id))
        }
        return tool
    }

    // MARK: - Tool Execution

    /// Resolve an *offered* (non-blocked) discovered tool by the name the model/router uses —
    /// its fully-qualified name (`serverlabel__tool`), with a bare-name fallback for safety.
    func offeredTool(matching name: String) -> MCPTool? {
        discoveredTools.first { ($0.qualifiedName == name || $0.name == name) && $0.trust.isOffered }
    }

    /// The server config owning `tool`.
    func server(id: String) -> MCPServerConfig? {
        servers.first { $0.id == id }
    }

    /// Record an outbound egress-screen decision for the trust UI / audit. Caps the log.
    func recordEgress(serverLabel: String, toolName: String, verdict: EgressVerdict) {
        let action: EgressDecision.Action
        let logged: PrivacyLog.MCPEgressAction
        switch verdict {
        case .block:  action = .blocked;  logged = .blocked
        case .redact: action = .redacted; logged = .redacted
        case .allow:  action = .allowed;  logged = .allowed
        }
        recentEgressDecisions.insert(
            EgressDecision(serverLabel: serverLabel, toolName: toolName, action: action, hits: verdict.hits),
            at: 0)
        if recentEgressDecisions.count > 20 {
            recentEgressDecisions.removeLast(recentEgressDecisions.count - 20)
        }
        // The pattern names that fired describe the content that was about to leave the device,
        // so the count goes to the log; the names themselves stay in the on-device trust UI.
        PrivacyLog.mcpEgress(logged, tool: toolName, server: PrivateIdentifier(serverLabel),
                             hits: verdict.hits.count)
    }

    /// Perform the actual `tools/call` network request. Egress screening is applied by the
    /// caller (`NativeToolRouter`) before this runs; `arguments` here are already screened.
    /// The JSON-RPC `name` is the server's *bare* tool name, never the qualified one.
    ///
    /// `idempotencyKey` identifies the operation across redeliveries. `tools/call` has no key field
    /// of its own, so it rides in the request's `_meta` — the one place the protocol reserves for
    /// exactly this, and which a server that doesn't understand it ignores. It is a digest, so it
    /// carries no argument content off the device.
    func performCall(tool: MCPTool, server: MCPServerConfig, arguments: [String: Any],
                     idempotencyKey: String? = nil) async -> MCPCallOutcome {
        // Nothing goes to Google Maps from a turn that could not show its sources.
        if GoogleMapsAnswer.isGoogleMaps(serverURL: server.url), GoogleMapsTurn.current == nil {
            return .failed(GoogleMapsAnswer.refusal)
        }
        let first = await callOnce(tool: tool, server: server, arguments: arguments,
                                   idempotencyKey: idempotencyKey)
        // Both codes can mean that the definition this call was built from is out of date.
        guard let code = first.refusal, [Self.headerMismatchCode, Self.invalidParamsCode].contains(code),
              let list = await relistAfterRefusal(of: server) else { return first.outcome }

        if let fresh = list.tools.first(where: { $0.name == tool.name }), fresh.trust.isOffered {
            guard code == Self.headerMismatchCode else { return first.outcome }
            // The server refused before running anything. The same arguments go again, once, with
            // the headers the definition asks for now.
            return await callOnce(tool: fresh, server: server, arguments: arguments,
                                  idempotencyKey: idempotencyKey).outcome
        }
        if list.leftOut.contains(tool.name) || list.tools.contains(where: { $0.name == tool.name }) {
            return .failed("'\(server.label)' changed the definition of '\(tool.qualifiedName)', and the new one cannot be used.")
        }
        guard list.isComplete else { return first.outcome }
        return .failed("'\(server.label)' no longer offers '\(tool.qualifiedName)'.")
    }

    private nonisolated static let headerMismatchCode = -32020
    private nonisolated static let invalidParamsCode = -32602

    /// The server's list, read again because it refused a call. Nil when it could not be read, or
    /// was read for the same reason less than a minute ago.
    private func relistAfterRefusal(of server: MCPServerConfig) async -> ToolList? {
        let now = clock()
        if let last = lastRelist[server.id], now.timeIntervalSince(last) < Self.relistInterval { return nil }
        lastRelist[server.id] = now
        return await rereadToolList(of: server)
    }

    /// One `tools/call` and what came back. `refusal` is the code when the server answered with a
    /// JSON-RPC error.
    private func callOnce(tool: MCPTool, server: MCPServerConfig, arguments: [String: Any],
                          idempotencyKey: String?) async -> (outcome: MCPCallOutcome, refusal: Int?) {
        var context = MCPRequestContext()
        if case .success(let entries) = MCPToolHeaderAnnotations.plan(inputSchema: tool.inputSchema) {
            switch MCPToolHeaderAnnotations.headers(for: entries, arguments: arguments) {
            case .success(let headers):
                context.paramHeaders = headers
            case .failure(.numberOutOfRange):
                return (.failed("'\(tool.qualifiedName)' was not called: one of its numbers is too large to send. "
                                + "Whole numbers up to 9007199254740991 can be sent."), nil)
            case .failure(.notASingleValue):
                return (.failed("'\(tool.qualifiedName)' was not called: an argument that must be a single text, "
                                + "whole number or true/false value is something else."), nil)
            }
        }
        let payload = Self.callPayload(toolName: tool.name, arguments: arguments,
                                       idempotencyKey: idempotencyKey)

        let data: Data
        do {
            data = try await mcpRequest(server: server, payload: payload, context: context)
        } catch {
            // Neither side can talk to the other, so nothing was run.
            switch error as? MCPTransportError {
            case .noCommonVersion?:
                noteContact(with: server, failure: error)
                return (.failed("'\(tool.qualifiedName)' was not called: '\(server.label)' and this app have no "
                                + "protocol version in common."), nil)
            case .unsupportedProtocolVersion?:
                noteContact(with: server, failure: error)
                return (.failed("'\(tool.qualifiedName)' was not called: '\(server.label)' answered with a protocol "
                                + "version this app does not know."), nil)
            default: break
            }
            if let text = Self.signInText(for: error, tool: tool, server: server) {
                return (.failed(text), nil)
            }
            if let failure = error as? MCPStreamFailure {
                return (.answered(Self.unansweredText(tool: tool, server: server, failure: failure)), nil)
            }
            // Not typed as a failure, on purpose, and neither is an unreadable answer below: when
            // the request did not come back the app cannot say whether the call took effect.
            if let hint = LocalNetworkAccessHint.line(for: error, host: URL(string: server.url)?.host,
                                                      target: .mcpServer) {
                return (.answered(hint), nil)
            }
            return (.answered("MCP server '\(server.label)' returned an error for tool '\(tool.name)'."), nil)
        }
        switch MCPAnswerReader.readCall(data) {
        case .answered(let text):
            if GoogleMapsAnswer.isGoogleMaps(serverURL: server.url) {
                GoogleMapsTurn.current?.note(GoogleMapsAnswer.sources(in: data))
            }
            return (.answered(text), nil)
        case .toolFailed(let text):
            return (.failed(Self.toolFailedText(tool: tool, server: server, said: text)), nil)
        case .refused(let code, let message):
            return (.failed(Self.refusedText(tool: tool, server: server, code: code, said: message)), code)
        case .inputRequired:
            return (.failed("'\(server.label)' asked for more input before finishing '\(tool.qualifiedName)', which "
                            + "Avenkin does not provide."), nil)
        case .invalid:
            return (.answered("The answer from '\(server.label)' for '\(tool.qualifiedName)' was not valid, so whether "
                              + "it took effect is unknown."), nil)
        case .unreadable:
            return (.answered("MCP server '\(server.label)' returned an error for tool '\(tool.name)'."), nil)
        }
    }

    /// Where the wearer signs in, in the app's own screen titles.
    nonisolated static let signInPath = "Settings › Automation & Agents › Tool servers it can use"

    /// What the model is told when a call stopped for want of a sign-in, or of a token or key the
    /// server accepts, so nothing was run. Nil for
    /// any other error. Nothing the server wrote is in it.
    nonisolated static func signInText(for error: Error, tool: MCPTool, server: MCPServerConfig) -> String? {
        let start = "'\(tool.qualifiedName)' was not called: "
        let neverHere = " Avenkin does not open a sign-in from a conversation."
        func signIn(_ what: String) -> String {
            start + "'\(server.label)' needs the wearer to \(what). They can do that in the Avenkin app, under "
                + signInPath + "." + neverHere
        }
        if case .http(status: 401, body: _)? = error as? MCPTransportError {
            if server.hasSavedHeader {
                return start + "'\(server.label)' did not accept the token or key saved for it. The wearer can check it "
                    + "in the Avenkin app, under " + signInPath + "."
            }
            if !server.canSignIn {
                return start + "'\(server.label)' asks for a token or key, and none is saved for it. The wearer can add "
                    + "one in the Avenkin app, under " + signInPath + "."
            }
            return signIn("sign in")
        }
        switch error as? MCPAuthError {
        case .signInEnded?, .tokenRefused?:
            return signIn("sign in again")
        case .moreAccessNeeded?:
            return start + "'\(server.label)' asks for more access than the wearer granted. They can sign in again in "
                + "the Avenkin app, under " + signInPath + "." + neverHere
        case .renewalFailed?:
            return start + "Avenkin could not renew the sign-in to '\(server.label)' just now. Trying again later may work."
        default:
            return nil
        }
    }

    /// What the model is told when the tool ran and reported its own failure. It names the tool as
    /// the model called it: the server's bare name could hold a sentence of its own.
    nonisolated static func toolFailedText(tool: MCPTool, server: MCPServerConfig, said text: String) -> String {
        "'\(tool.qualifiedName)' on '\(server.label)' reported that it failed."
            + (text.isEmpty ? " It gave no reason." : serverSaid(text, tool: tool))
    }

    /// What the model is told when the server began to answer and no answer came of it. The server's
    /// word that a tool only reads is not taken for it, so this is said of every tool.
    nonisolated static func unansweredText(tool: MCPTool, server: MCPServerConfig,
                                           failure: MCPStreamFailure) -> String {
        let what: String
        switch failure {
        case .closedBeforeAnswer:
            what = "'\(server.label)' closed the connection before answering '\(tool.qualifiedName)'."
        case .silent, .outOfTime:
            what = "'\(server.label)' did not finish answering '\(tool.qualifiedName)' in time."
        case .tooManyBytes, .tooManyEvents, .eventTooLarge:
            what = "'\(server.label)' sent more than this app reads in answer to '\(tool.qualifiedName)'."
        }
        return what + " The call may or may not have taken effect."
    }

    /// What the model is told when the server answered with a JSON-RPC error instead of a result.
    nonisolated static func refusedText(tool: MCPTool, server: MCPServerConfig, code: Int?,
                                        said message: String) -> String {
        "'\(server.label)' did not run '\(tool.qualifiedName)': \(MCPAnswerReader.meaning(ofErrorCode: code))."
            + (message.isEmpty ? "" : serverSaid(String(message.prefix(refusalMessageLimit)), tool: tool))
    }

    nonisolated static let refusalMessageLimit = 500

    /// The server's own words, inside the untrusted envelope: the paths that hand a failure to the
    /// model do not add one.
    nonisolated private static func serverSaid(_ text: String, tool: MCPTool) -> String {
        " What the server said:\n" + PromptInjectionPolicy.wrap(toolName: tool.qualifiedName, content: text)
    }

    /// The `tools/call` request body. Pure and static so the wire shape — including whether an
    /// idempotency key actually reaches the server — is assertable without a network.
    nonisolated static func callPayload(toolName: String, arguments: [String: Any],
                                        idempotencyKey: String?) -> [String: Any] {
        var params: [String: Any] = ["name": toolName, "arguments": arguments]
        if let idempotencyKey {
            params["_meta"] = [Self.idempotencyMetaKey: idempotencyKey]
        }
        return [
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/call",
            "params": params,
        ]
    }

    /// Namespaced so it can never collide with a protocol-reserved `_meta` key.
    ///
    /// **Wire identifier, not a product name.** **Never change this value** (including in a
    /// rename): MCP servers that already key idempotency on it would stop recognising retries and
    /// could run a tool call twice. Pinned by `StorageIdentifierGuardTests`.
    nonisolated static let idempotencyMetaKey = "nz.co.skunkworks.openglasses/idempotency-key"

    // MARK: - Server Management

    func addServer(_ server: MCPServerConfig) {
        servers.append(server)
        Config.setMCPServers(servers)
    }

    func removeServer(id: String) {
        // Before what is remembered is dropped: the session id is part of it.
        if let removed = server(id: id) { signOutAndEndSession(of: removed) }
        servers.removeAll { $0.id == id }
        discoveredTools.removeAll { $0.serverId == id }
        serversWithUnreadTools.remove(id)
        connectionProblems[id] = nil
        if signInReadings[id] != nil { signInReadings[id] = nil }
        protocolStatus[id] = nil
        lastRelist[id] = nil
        Config.setMCPServers(servers)
        HTTPTransport.resetSessions()
    }

    /// A server that is removed, or whose address changed, is signed out: the tokens are gone from
    /// the phone when this returns, and the server is told in the background.
    private func signOutAndEndSession(of server: MCPServerConfig) {
        let signOut = self.signOut
        let record = signOut.deleteTokens(serverID: server.id).record
        var afterwards: (@Sendable () async -> Void)?
        if let record { afterwards = { _ = await signOut.revoke(record) } }
        HTTPTransport.endSessionInBackground(server: server, carrying: record, afterwards: afterwards)
        HTTPTransport.startOver(with: server)
    }

    func updateServer(_ server: MCPServerConfig) {
        guard let idx = servers.firstIndex(where: { $0.id == server.id }) else { return }
        let old = servers[idx]
        servers[idx] = server
        Config.setMCPServers(servers)

        // Issue #246: config changes must invalidate what was discovered under the OLD config —
        // a rotated token or changed URL otherwise keeps serving stale tool definitions (and a
        // disabled server's tools stayed callable). Re-discover live when the server remains
        // enabled and something material changed, so the catalogue heals without a manual tap.
        let materialChange = !Self.sameConnection(old, server) || old.enabled != server.enabled
        guard materialChange else { return }
        discoveredTools.removeAll { $0.serverId == server.id }
        connectionProblems[server.id] = nil
        if signInReadings[server.id] != nil { signInReadings[server.id] = nil }
        protocolStatus[server.id] = nil
        lastRelist[server.id] = nil
        if old.url == server.url {
            HTTPTransport.endSessionInBackground(server: old)
        } else {
            signOutAndEndSession(of: old)
        }
        // The MCP session was minted under the old config — a rotated token or new URL must
        // re-handshake, not reuse the stale mcp-session-id.
        HTTPTransport.resetSessions()
        if server.enabled {
            Task { [weak self] in
                _ = await self?.rereadToolList(of: server)
            }
        }
    }

    // MARK: - Transport

    /// Single JSON-RPC round-trip seam. Selects the transport for `server.transport` and delegates;
    /// `discoverTools`/`performCall` are transport-agnostic, so the Plan R egress screen and inbound
    /// framing stay in exactly one place. A server saved with the retired connection type is never
    /// sent anything.
    private func mcpRequest(server: MCPServerConfig, payload: [String: Any],
                            context: MCPRequestContext = MCPRequestContext()) async throws -> Data {
        // Whether it worked or not: the transport has noted by then what the server said.
        defer { refreshSignInReading(of: server) }
        do {
            guard let selected = MCPTransportFactory.transport(for: server.transport) else {
                throw MCPTransportError.notYetSupported(server.transport)
            }
            let transport = transportOverride ?? selected
            return try await transport.request(payload, server: server, context: context)
        } catch {
            PrivacyLog.mcpFailed(.transport, server: PrivateIdentifier(server.id),
                                 SafeErrorSummary(error))
            throw error
        }
    }
}

// MARK: - Models

struct MCPServerConfig: Codable, Identifiable, Equatable {
    var id: String
    var label: String            // "Home Assistant", "Notion", "GitHub"
    var url: String              // "http://192.168.1.100:8000/mcp"
    var headers: [String: String] // {"Authorization": "Bearer xxx"}
    var enabled: Bool
    /// Outbound egress policy for this server's tool calls (Plan R). Default `.redact`.
    var policy: EgressPolicy = .redact
    /// Wire transport this server speaks (Plan V). Default `.http`: the only one the app connects
    /// with, and the behaviour every pre-Plan-V server had implicitly.
    var transport: MCPTransportKind = .http
    /// How this server authenticates (Plan V), for the catalogue and the editor. A pasted credential
    /// travels in `headers`; a sign-in's tokens are never in here (`MCPTokenStore`). Default `.bearer`.
    var authKind: MCPAuthKind = .bearer
    /// The catalogue entry this server was installed from (Plan OY P3); nil when it was added by hand.
    /// It proves nothing by itself: see `MCPCatalog.signInEntry(for:)`.
    var catalogueID: String?

    static func == (lhs: MCPServerConfig, rhs: MCPServerConfig) -> Bool {
        lhs.id == rhs.id
    }
}

extension MCPServerConfig {
    private enum CodingKeys: String, CodingKey {
        case id, label, url, headers, enabled, policy, transport, authKind, catalogueID
    }

    /// Backward-compatible decoder: servers persisted before Plan R/V have no `policy`, `transport`,
    /// or `authKind` key and must keep decoding (a throw here would wipe the user's saved MCP
    /// servers). Defaults mirror the implicit behaviour those older configs already had.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id        = try c.decode(String.self, forKey: .id)
        label     = try c.decode(String.self, forKey: .label)
        url       = try c.decode(String.self, forKey: .url)
        headers   = try c.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
        enabled   = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        policy    = try c.decodeIfPresent(EgressPolicy.self, forKey: .policy) ?? .redact
        transport = try c.decodeIfPresent(MCPTransportKind.self, forKey: .transport) ?? .http
        authKind  = try c.decodeIfPresent(MCPAuthKind.self, forKey: .authKind) ?? .bearer
        catalogueID = try c.decodeIfPresent(String.self, forKey: .catalogueID)
    }
}

struct MCPTool: Identifiable {
    let id = UUID()
    let name: String             // "create_note"
    let description: String      // "Create a note in Notion"
    let inputSchema: [String: Any]
    let serverId: String         // Which server owns this
    let serverLabel: String      // "Notion"
    /// The server's own `annotations` object, when it sent one. Server-authored, so it can only
    /// ever *raise* the effect class this app assigns — see `ToolEffectClassifier.externalClass`.
    var annotations: [String: Any] = [:]
    /// Discovery-time trust verdict (Plan R). Default `.trusted` for directly-constructed tools;
    /// `discoverTools` sets the real verdict via `ToolDefinitionScanner`.
    var trust: ToolTrust = .trusted

    /// Fully-qualified, namespace-isolated name — the ONLY name the model and router see, so a
    /// server can't shadow a native tool. Sanitised to a valid tool-name token. ("notion__create_note")
    var qualifiedName: String { "\(Self.sanitizeToken(serverLabel.lowercased()))__\(Self.sanitizeToken(name))" }

    /// Reduce an arbitrary label/name to `[A-Za-z0-9_-]` so the qualified name is a valid tool
    /// identifier for every provider (Anthropic/OpenAI require `^[A-Za-z0-9_-]+$`).
    static func sanitizeToken(_ s: String) -> String {
        let mapped = s.map { ch -> Character in
            if ch == "_" || ch == "-" { return ch }
            if ch.isASCII, ch.isLetter || ch.isNumber { return ch }
            return "_"
        }
        let token = String(mapped)
        return token.isEmpty ? "x" : token
    }
}

/// One outbound egress-screen decision, surfaced in the trust UI.
struct EgressDecision: Identifiable {
    enum Action: String { case blocked, redacted, allowed }
    let id = UUID()
    let date = Date()
    let serverLabel: String
    let toolName: String         // bare tool name
    let action: Action
    let hits: [String]           // pattern names that fired
}
