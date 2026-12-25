import XCTest
@testable import OpenGlasses

/// A sign-in server in memory, behind the same seam as the network (Plan OY P2). Each address has
/// its answers in order, and the last one repeats. An address with none answers 404.
final class MCPAuthParty: MCPAuthNetwork, @unchecked Sendable {
    struct Reply {
        var status = 200
        var body = ""
        var type: String? = "application/json"
        var fault: URLError.Code?

        static func json(_ object: [String: Any], status: Int = 200) -> Reply {
            let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
            return Reply(status: status, body: String(decoding: data, as: UTF8.self))
        }
        static func refusal(_ code: String, status: Int = 400) -> Reply { .json(["error": code], status: status) }
        static let offline = Reply(fault: .notConnectedToInternet)
    }

    private let lock = NSLock()
    private var replies: [String: [Reply]] = [:]
    private var sent: [MCPAuthCall] = []
    private var pause: (@Sendable () async -> Void)?

    var calls: [MCPAuthCall] { lock.withLock { sent } }
    var addresses: [String] { calls.map(\.url.absoluteString) }

    func answer(_ address: String, _ list: Reply...) { lock.withLock { replies[address] = list } }
    /// Runs before every answer.
    func hold(_ wait: @escaping @Sendable () async -> Void) { lock.withLock { pause = wait } }

    func calls(to address: String) -> [MCPAuthCall] { calls.filter { $0.url.absoluteString == address } }

    /// The fields of the form sent to an address, by name.
    func form(_ address: String, _ index: Int = 0) -> [String: String] {
        let sent = calls(to: address)
        guard sent.indices.contains(index), let body = sent[index].body else { return [:] }
        var parts = URLComponents()
        parts.percentEncodedQuery = String(decoding: body, as: UTF8.self)
        var fields: [String: String] = [:]
        for item in parts.queryItems ?? [] { fields[item.name] = item.value }
        return fields
    }

    func send(_ call: MCPAuthCall) async throws -> MCPAuthAnswer {
        let (reply, wait) = lock.withLock { () -> (Reply, (@Sendable () async -> Void)?) in
            sent.append(call)
            let address = call.url.absoluteString
            var list = replies[address] ?? [Reply(status: 404, body: "", type: nil)]
            let next = list[0]
            if list.count > 1 {
                list.removeFirst()
                replies[address] = list
            }
            return (next, pause)
        }
        await wait?()
        if let fault = reply.fault { throw URLError(fault) }
        return MCPAuthAnswer(status: reply.status, contentType: reply.type, body: Data(reply.body.utf8))
    }
}

/// Keychain items in memory.
final class MCPAuthMemoryItems: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    private var refusesWrites = false
    private var refusesReads = false

    var accounts: [String] { lock.withLock { items.keys.sorted() } }
    func refuseWrites() { lock.withLock { refusesWrites = true } }
    func refuseReads(_ refuses: Bool = true) { lock.withLock { refusesReads = refuses } }

    var storage: MCPTokenStore.Storage {
        MCPTokenStore.Storage(
            read: { account in
                try self.lock.withLock {
                    if self.refusesReads { throw CocoaError(.fileReadUnknown) }
                    return self.items[account]
                }
            },
            write: { data, account in
                try self.lock.withLock {
                    if self.refusesWrites { throw CocoaError(.fileWriteUnknown) }
                    self.items[account] = data
                }
            },
            erase: { account in self.lock.withLock { self.items[account] = nil } })
    }
}

final class MCPAuthTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { date } }
    func advance(_ seconds: TimeInterval) { lock.withLock { date = date.addingTimeInterval(seconds) } }
}

enum MCPAuthFixture {
    static let serverURL = "https://mcp.example.test/mcp"
    static let issuer = "https://login.example.test"
    static let resourceAtPath = "https://mcp.example.test/.well-known/oauth-protected-resource/mcp"
    static let resourceAtRoot = "https://mcp.example.test/.well-known/oauth-protected-resource"
    static let metadataAddress = issuer + "/.well-known/oauth-authorization-server"
    static let authorize = issuer + "/authorize"
    static let tokenAddress = issuer + "/exchange"
    static let register = issuer + "/register"
    static let revoke = issuer + "/revoke"

    static let access = "fake-access-1"
    static let accessTwo = "fake-access-2"
    static let refresh = "fake-refresh-1"
    static let refreshTwo = "fake-refresh-2"
    static let code = "fake-code-1"
    static let secrets = MCPAuthSecrets(verifier: "fake-verifier-1", state: "fake-state-1")

    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    static func server(_ id: String = "signs-in", url: String = serverURL, headers: [String: String] = [:]) -> MCPServerConfig {
        MCPServerConfig(id: id, label: "Notes", url: url, headers: headers, enabled: true, policy: .allow)
    }

    static func resource(_ changes: [String: Any] = [:]) -> [String: Any] {
        ["resource": serverURL, "authorization_servers": [issuer]].merging(changes) { _, new in new }
    }

    static func metadata(_ changes: [String: Any] = [:], without removed: String...) -> [String: Any] {
        var all: [String: Any] = [
            "issuer": issuer, "authorization_endpoint": authorize, "token_endpoint": tokenAddress,
            "code_challenge_methods_supported": ["S256"],
        ]
        all.merge(changes) { _, new in new }
        removed.forEach { all[$0] = nil }
        return all
    }

    static func tokens(_ access: String = MCPAuthFixture.access, refresh: String? = MCPAuthFixture.refresh,
                       lifetime: Int? = 3600) -> [String: Any] {
        var all: [String: Any] = ["access_token": access, "token_type": "Bearer"]
        all["refresh_token"] = refresh
        all["expires_in"] = lifetime
        return all
    }

    static func rules(_ server: String = serverURL, pinned: Set<String>? = nil) throws -> MCPSignInHostRules {
        MCPSignInHostRules(server: try XCTUnwrap(URL(string: server)), pinnedHosts: pinned)
    }

    static func read(_ changes: [String: Any] = [:]) throws -> MCPAuthServerMetadata {
        try MCPAuthServerMetadata.read(try JSONSerialization.data(withJSONObject: metadata(changes)),
                                       issuers: [issuer], rules: try rules())
    }

    static func request(_ changes: [String: Any] = [:], scope: String? = nil) throws -> MCPAuthRequest {
        let metadata = try read(changes)
        return try MCPAuthRequest(metadata: metadata,
                                  identity: MCPClientIdentity(clientID: "client-1", source: .supplied, issuer: issuer),
                                  resource: serverURL, scope: scope, secrets: secrets)
    }

    /// A sign-in as it is after the exchange, revocable, an hour long.
    static func record(for server: MCPServerConfig = MCPAuthFixture.server(), access: String = MCPAuthFixture.access,
                       refresh: String? = MCPAuthFixture.refresh, lifetime: TimeInterval? = 3600,
                       revocable: Bool = true, now: Date = MCPAuthFixture.start) throws -> MCPTokenRecord {
        MCPTokenRecord(server: server, request: try request(revocable ? ["revocation_endpoint": revoke] : [:]),
                       answer: MCPTokenAnswer(accessToken: access, refreshToken: refresh, lifetime: lifetime, scope: nil),
                       now: now)
    }

    static func callback(_ query: String, base: String = MCPAuthClient.redirect) throws -> URL {
        try XCTUnwrap(URL(string: base + "?" + query))
    }
}

@MainActor
func assertStops(_ expected: MCPAuthError, _ message: String = "", file: StaticString = #filePath, line: UInt = #line,
                 _ work: () async throws -> Void) async {
    do {
        try await work()
        XCTFail("expected \(expected.rawValue) \(message)", file: file, line: line)
    } catch {
        XCTAssertEqual(error as? MCPAuthError, expected, message, file: file, line: line)
    }
}
