import Foundation

/// Where sign-ins to MCP servers are kept: the Keychain only, on this device only, readable after
/// the first unlock so a call made with the phone locked still works (Plan OY P2).
///
/// - `mcpSignIn.tokens.<server id>`: one item per server (`MCPTokenRecord`);
/// - `mcpSignIn.registrations`: the client ids sign-in servers gave this app, by issuer;
/// - `mcpSignIn.servers`: the ids of the servers that have an item, so all of them can be found.
///
/// A read that fails is "no sign-in" and changes nothing. Registered with `DataStoreRegistry` as
/// `mcpSignIn`; `removeAll()` erases everything.
final class MCPTokenStore: Sendable {
    static let shared = MCPTokenStore()

    static let registrationsAccount = "mcpSignIn.registrations"
    static let indexAccount = "mcpSignIn.servers"
    static func tokensAccount(_ serverID: String) -> String { "mcpSignIn.tokens." + serverID }

    struct Storage: Sendable {
        var read: @Sendable (String) throws -> Data? = { try KeychainService.readData(for: $0) }
        var write: @Sendable (Data, String) throws -> Void = {
            try KeychainService.upsertDataAtomically($0, for: $1, accessibility: .afterFirstUnlockThisDeviceOnly)
        }
        var erase: @Sendable (String) throws -> Void = { try KeychainService.deleteItem($0) }
    }

    private let storage: Storage
    /// Where renewals of what is kept here run, so erasing everything ends them.
    private let flights: SingleFlightRefresher
    /// Held over each read and the write that follows from it.
    private let lock = NSLock()

    init(storage: Storage = Storage(), flights: SingleFlightRefresher = .shared) {
        self.storage = storage
        self.flights = flights
    }

    // MARK: - Tokens

    /// The sign-in for exactly this server at exactly this address.
    func record(for server: MCPServerConfig) -> MCPTokenRecord? {
        record(serverID: server.id).flatMap { $0.serverURL == server.url ? $0 : nil }
    }

    /// The sign-in kept under a server's id, whatever address it was for.
    func record(serverID: String) -> MCPTokenRecord? {
        try? readRecord(serverID: serverID)
    }

    /// The same, for a caller that must tell "nothing kept" (nil) from "cannot be read" (throws).
    func readRecord(serverID: String) throws -> MCPTokenRecord? {
        guard let data = try storage.read(Self.tokensAccount(serverID)),
              let record = try? Self.decoder.decode(MCPTokenRecord.self, from: data),
              record.serverID == serverID else { return nil }
        return record
    }

    func save(_ record: MCPTokenRecord) throws {
        lock.lock()
        defer { lock.unlock() }
        do {
            // The id goes in first: an item no one can find is worse than an id with no item.
            var ids = try index()
            if !ids.contains(record.serverID) {
                ids.append(record.serverID)
                try write(ids, Self.indexAccount)
            }
            try write(record, Self.tokensAccount(record.serverID))
        } catch {
            throw MCPAuthError.couldNotStore
        }
    }

    /// Writes what a renewal of `held` gave, only while `held` is still what is kept. False, with
    /// nothing written, when it was signed out, erased or replaced meanwhile.
    func replace(_ held: MCPTokenRecord, with renewed: MCPTokenRecord) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        do {
            guard try isKept(held) else { return false }
            try write(renewed, Self.tokensAccount(held.serverID))
            return true
        } catch {
            throw MCPAuthError.couldNotStore
        }
    }

    /// Deletes a sign-in its server has ended, only while it is still what is kept.
    func remove(_ held: MCPTokenRecord) {
        lock.lock()
        defer { lock.unlock() }
        if (try? isKept(held)) == true { erase(serverID: held.serverID) }
    }

    private func isKept(_ held: MCPTokenRecord) throws -> Bool {
        guard let kept = try readRecord(serverID: held.serverID) else { return false }
        return kept.serverURL == held.serverURL && kept.issuer == held.issuer && kept.accessToken == held.accessToken
    }

    /// Whether nothing is left under this id.
    @discardableResult
    func remove(serverID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return erase(serverID: serverID)
    }

    /// The caller holds the lock.
    @discardableResult
    private func erase(serverID: String) -> Bool {
        guard (try? storage.erase(Self.tokensAccount(serverID))) != nil else { return false }
        if var ids = try? index(), ids.contains(serverID) {
            ids.removeAll { $0 == serverID }
            try? write(ids, Self.indexAccount)
        }
        return true
    }

    // MARK: - Registrations

    /// The client id this app was given by `issuer`, and by no one else.
    func registration(for issuer: String) -> MCPClientIdentity? {
        let all: [String: MCPClientIdentity] = decoded(Self.registrationsAccount) ?? [:]
        return all[issuer].flatMap { $0.issuer == issuer ? $0 : nil }
    }

    func saveRegistration(_ identity: MCPClientIdentity) throws {
        try changeRegistrations { $0[identity.issuer] = identity }
    }

    /// The sign-in server no longer knows the id it gave, so the next sign-in registers again. For
    /// a screen to call when the server's page fails, and for a refusal that says so itself. With
    /// `clientID`, only that id is forgotten.
    func forgetRegistration(issuer: String, clientID: String? = nil) {
        try? changeRegistrations { all in
            if clientID == nil || all[issuer]?.clientID == clientID { all[issuer] = nil }
        }
    }

    private func changeRegistrations(_ change: (inout [String: MCPClientIdentity]) -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        var all: [String: MCPClientIdentity] = [:]
        if let data = try storage.read(Self.registrationsAccount) {
            all = (try? Self.decoder.decode([String: MCPClientIdentity].self, from: data)) ?? [:]
        }
        change(&all)
        try write(all, Self.registrationsAccount)
    }

    // MARK: - Everything

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        for id in (try? index()) ?? [] {
            if let record = record(serverID: id) { flights.invalidate(record.refreshKey) }
            try? storage.erase(Self.tokensAccount(id))
        }
        try? storage.erase(Self.registrationsAccount)
        try? storage.erase(Self.indexAccount)
    }

    /// Every token kept here, for the support report's redactor only (`Config.knownSecretValues`).
    /// Never format, log or send the result.
    func knownTokens() -> [String] {
        var tokens: [String] = []
        for id in (try? index()) ?? [] {
            guard let record = record(serverID: id) else { continue }
            tokens.append(record.accessToken)
            if let refreshToken = record.refreshToken { tokens.append(refreshToken) }
        }
        return tokens
    }

    // MARK: - Items

    private func index() throws -> [String] {
        guard let data = try storage.read(Self.indexAccount) else { return [] }
        return (try? Self.decoder.decode([String].self, from: data)) ?? []
    }

    private func decoded<Value: Decodable>(_ account: String) -> Value? {
        guard let data = try? storage.read(account) else { return nil }
        return try? Self.decoder.decode(Value.self, from: data)
    }

    private func write<Value: Encodable>(_ value: Value, _ account: String) throws {
        try storage.write(try Self.encoder.encode(value), account)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}
