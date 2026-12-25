import Foundation

/// One of the wearer's agents and its mailbox, without the secrets (Plan OB P2, P2b).
struct AgentRelayRecord: Codable, Equatable, Identifiable, Sendable {

    /// A message the phone has finished with. Kept so it is not acted on twice, and so the relay is
    /// told how it went.
    struct FinishedMessage: Codable, Equatable, Sendable {
        let id: String
        let outcome: AgentRelayWire.Outcome
        let at: Date
        /// The relay has been told.
        var acknowledged: Bool
    }

    /// This phone's own id for the agent. It survives a rename and a new sign-in.
    let id: UUID
    /// The wearer's name for it. Never sent to the relay.
    var name: String
    let host: String
    /// Routes only; the secret is in the keychain.
    let mailboxID: String
    let createdAt: Date
    var grant: AgentGrant
    /// "Tell the agent why I can't be reached".
    var tellsReasons: Bool
    var lastCheckIn: Date?
    var lastMessageAt: Date?
    var proofLastSent: Date?
    var standing: AgentRelayWire.Standing
    /// The relay's running count of dropped messages, as last heard.
    var droppedCount: Int
    /// When the phone first saw each message it has not finished with. Ids and dates only.
    var firstSeen: [String: Date]
    var finished: [FinishedMessage]
    /// When the last one-time code runs out. The code itself is never here. nil once an agent signed in.
    var codeExpiresAt: Date?
    /// Whether an agent was signed in at the last check-in.
    var signedIn: Bool
    /// What that agent called itself, cleaned (`AgentRelayAddress.claimedName`). Its own claim.
    var claimedName: String?

    init(id: UUID = UUID(), address: AgentRelayAddress, createdAt: Date, codeExpiresAt: Date,
         grant: AgentGrant = .defaults) {
        self.id = id
        name = address.name
        host = address.host
        mailboxID = address.mailboxID
        self.createdAt = createdAt
        self.grant = grant
        tellsReasons = true
        // Making the mailbox counts as a check-in, and carries the proof.
        lastCheckIn = createdAt
        proofLastSent = createdAt
        standing = .active
        droppedCount = 0
        firstSeen = [:]
        finished = []
        self.codeExpiresAt = codeExpiresAt
        signedIn = false
        claimedName = nil
    }

    /// Where the agent's sign-in stands.
    enum SignInState: Equatable, Sendable {
        /// A code is out, until then.
        case waiting(until: Date)
        case codeRanOut
        case connected
        /// It was signed in, and the relay no longer takes its tokens.
        case signedOut
    }

    func signInState(at now: Date) -> SignInState {
        if signedIn { return .connected }
        guard let codeExpiresAt else { return .signedOut }
        return now < codeExpiresAt ? .waiting(until: codeExpiresAt) : .codeRanOut
    }

    /// What the wearer gives the agent. The same for every agent on this relay, and holds no secret.
    var publicAddress: String { AgentRelayAddress.publicURLString(host: host) }

    var isOnTestRelay: Bool { host == AgentRelayAvailability.testRelayHost }
}

/// One agent's secrets: the mailbox with its read secret, the phone's private key and the owner token.
/// One keychain item, so they are written, replaced and removed together. Redacted in print.
struct AgentRelaySecrets: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let address: AgentRelayAddress
    let phoneKey: AgentRelaySealing.PhoneKey
    let ownerToken: AgentRelayOwnerToken

    var credentials: AgentRelayCredentials { AgentRelayCredentials(address: address, ownerToken: ownerToken) }

    static func == (lhs: AgentRelaySecrets, rhs: AgentRelaySecrets) -> Bool {
        lhs.address == rhs.address && lhs.ownerToken == rhs.ownerToken
            && lhs.phoneKey.privateKey.rawRepresentation == rhs.phoneKey.privateKey.rawRepresentation
    }

    /// The host is here too, so a mailbox can still be deleted once its record is gone.
    private struct Stored: Codable {
        let host: String
        let mailboxID: String
        let secret: String
        let phoneKey: Data
        let ownerToken: String
    }

    init(address: AgentRelayAddress, phoneKey: AgentRelaySealing.PhoneKey, ownerToken: AgentRelayOwnerToken) {
        self.address = address
        self.phoneKey = phoneKey
        self.ownerToken = ownerToken
    }

    /// The same mailbox, key and owner token with a new read secret, for a new sign-in.
    func withFreshSecret(random: AgentRelayAddress.RandomBytes = AgentRelayAddress.systemRandom) -> AgentRelaySecrets {
        AgentRelaySecrets(address: address.withFreshSecret(random: random), phoneKey: phoneKey, ownerToken: ownerToken)
    }

    /// nil when the item is not in this build's shape.
    init?(data: Data, name: String) {
        guard let stored = try? JSONDecoder().decode(Stored.self, from: data),
              let address = try? AgentRelayAddress.restore(host: stored.host, mailboxID: stored.mailboxID,
                                                               secret: stored.secret, name: name),
              let key = try? AgentRelaySealing.PhoneKey(rawRepresentation: stored.phoneKey),
              let token = AgentRelayOwnerToken(secretText: stored.ownerToken) else { return nil }
        self.init(address: address, phoneKey: key, ownerToken: token)
    }

    func encoded() throws -> Data {
        try JSONEncoder().encode(Stored(host: address.host, mailboxID: address.mailboxID,
                                        secret: address.secretText,
                                        phoneKey: phoneKey.privateKey.rawRepresentation,
                                        ownerToken: ownerToken.secretText))
    }

    var description: String { "AgentRelaySecrets(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

/// Where the wearer's agents live (Plan OB P2).
///
/// - `Application Support/AgentRelay/addresses.json`: the records. No secret, no one-time code, no
///   message text. First-unlock protection, because a check-in runs with the phone locked in a pocket, and
///   excluded from backup, because the secrets are device-only and a record without them is no use.
/// - One device-only keychain item per agent, `agentRelay.address.<record id>`.
///
/// Registered in `DataStoreRegistry` as `agentAddresses` and `agentAddressSecrets`.
@MainActor
final class AgentRelayStore {

    nonisolated static let fileProtection = FileProtectionType.completeUntilFirstUserAuthentication
    nonisolated static let folderName = "AgentRelay"
    nonisolated static let fileName = "addresses.json"
    nonisolated static let keychainPrefix = "agentRelay.address."
    /// 1 was the secret address (P2). See `removeSecretAddresses`.
    private nonisolated static let formatVersion = 2

    enum StoreError: Error, Equatable {
        /// The file or the keychain cannot be opened yet (before the first unlock).
        case locked
        case writeFailed
        case unknownAddress
    }

    /// The device underneath, as closures, so tests keep everything in memory. `read…` returns nil
    /// for something that is not there and throws for something that cannot be opened.
    struct Backing {
        var readFile: () throws -> Data?
        var writeFile: (Data?) throws -> Void
        var readSecret: (String) throws -> Data?
        var writeSecret: (Data, String) throws -> Void
        var deleteSecret: (String) throws -> Void
    }

    /// A mailbox the wearer no longer has, still to be deleted at the relay (or being made).
    struct Retired: Codable, Equatable, Sendable {
        /// The keychain key's id.
        let id: UUID
        let retiredAt: Date
    }

    private struct File: Codable {
        var version = AgentRelayStore.formatVersion
        var records: [AgentRelayRecord] = []
        var retired: [Retired] = []
    }

    /// Just enough of a version 1 file to clear up after it.
    private struct SecretAddressFile: Decodable {
        struct Entry: Decodable { let id: UUID }
        let version: Int
        let records: [Entry]?
        let retired: [Entry]?
    }

    private(set) var records: [AgentRelayRecord] = []
    private(set) var retired: [Retired] = []
    private(set) var isLoaded = false
    private let backing: Backing

    init(backing: Backing) {
        self.backing = backing
        load()
    }

    convenience init() { self.init(backing: Self.device()) }

    // MARK: - Loading

    /// Reads the file if it has not been read. False while the phone has not been unlocked since it
    /// started; nothing is written over a file that has not been read.
    @discardableResult
    func load() -> Bool {
        if isLoaded { return true }
        do {
            if let data = try backing.readFile() {
                if let file = try? RecordJSONCodec.decoder().decode(File.self, from: data),
                   file.version == Self.formatVersion {
                    try take(file)
                } else {
                    try removeSecretAddresses(data)
                }
            }
            isLoaded = true
        } catch {
            records = []
            retired = []
            return false
        }
        return true
    }

    /// Takes the file in, without any agent whose keychain item is not in this build's shape: it could
    /// never check in. The item goes with it.
    private func take(_ file: File) throws {
        let unusable = try file.records.filter { record in
            guard let item = try backing.readSecret(Self.key(record.id)) else { return false }
            return AgentRelaySecrets(data: item, name: "stored") == nil
        }.map(\.id)
        for id in unusable { try backing.deleteSecret(Self.key(id)) }
        records = file.records.filter { !unusable.contains($0.id) }
        retired = file.retired
        if !unusable.isEmpty { try save() }
    }

    /// Agents added while each had an address with its secret in the path cannot be reached that way
    /// any more, and their mailboxes were made under a contract no relay answers. They go, each with
    /// its keychain item first, so that being stopped half way is finished the next time.
    private func removeSecretAddresses(_ data: Data) throws {
        guard let old = try? JSONDecoder().decode(SecretAddressFile.self, from: data), old.version == 1 else { return }
        for entry in (old.records ?? []) + (old.retired ?? []) { try backing.deleteSecret(Self.key(entry.id)) }
        try backing.writeFile(nil)
    }

    // MARK: - Records

    func record(_ id: UUID) -> AgentRelayRecord? { records.first { $0.id == id } }

    /// Changes one record and writes the file.
    func update(_ id: UUID, _ change: (inout AgentRelayRecord) -> Void) throws {
        guard isLoaded else { throw StoreError.locked }
        guard let index = records.firstIndex(where: { $0.id == id }) else { throw StoreError.unknownAddress }
        let before = records[index]
        change(&records[index])
        guard records[index] != before else { return }
        try save()
    }

    /// The agent's secrets. nil when they are gone; throws `.locked` before the first unlock.
    func secrets(for id: UUID, name: String) throws -> AgentRelaySecrets? {
        let data: Data?
        do { data = try backing.readSecret(Self.key(id)) } catch { throw StoreError.locked }
        return data.flatMap { AgentRelaySecrets(data: $0, name: name) }
    }

    // MARK: - Making, signing in again, deleting

    /// Keeps the secrets of a mailbox about to be made, on the to-delete list. If the relay's answer
    /// never arrives, the mailbox it may have made is deleted later rather than left behind.
    func stage(_ secrets: AgentRelaySecrets, at now: Date) throws -> UUID {
        guard isLoaded else { throw StoreError.locked }
        let id = UUID()
        try writeSecrets(secrets, id: id)
        retired.append(Retired(id: id, retiredAt: now))
        try save()
        return id
    }

    /// The relay made the staged mailbox: it becomes a new agent, waiting for its sign-in.
    func adopt(staged id: UUID, address: AgentRelayAddress, at now: Date, codeExpiresAt: Date,
               grant: AgentGrant = .defaults) throws -> AgentRelayRecord {
        guard isLoaded else { throw StoreError.locked }
        let record = AgentRelayRecord(id: id, address: address, createdAt: now, codeExpiresAt: codeExpiresAt,
                                      grant: grant)
        retired.removeAll { $0.id == id }
        records.append(record)
        try save()
        return record
    }

    /// The relay took a new sign-in for this mailbox: the new read secret takes the old one's place.
    /// Everything else about the agent stays.
    func signInRenewed(_ id: UUID, secrets: AgentRelaySecrets, codeExpiresAt: Date) throws {
        guard isLoaded else { throw StoreError.locked }
        guard records.contains(where: { $0.id == id }) else { throw StoreError.unknownAddress }
        try writeSecrets(secrets, id: id)
        try update(id) { record in
            record.codeExpiresAt = codeExpiresAt
            record.signedIn = false
            record.claimedName = nil
        }
    }

    /// Takes an agent off the phone. Its secrets stay only until the relay has deleted the mailbox.
    func retire(_ id: UUID, at now: Date) throws {
        guard isLoaded else { throw StoreError.locked }
        guard records.contains(where: { $0.id == id }) else { throw StoreError.unknownAddress }
        records.removeAll { $0.id == id }
        retired.append(Retired(id: id, retiredAt: now))
        try save()
    }

    /// The relay has no such mailbox any more: the last of it leaves the phone.
    func forgetRetired(_ id: UUID) throws {
        guard isLoaded else { throw StoreError.locked }
        do { try backing.deleteSecret(Self.key(id)) } catch { throw StoreError.locked }
        retired.removeAll { $0.id == id }
        try save()
    }

    // MARK: - Messages

    /// Drops what no longer matters: finished ids older than a message can live, and first-seen
    /// times of messages neither waiting nor in hand.
    static func pruned(_ record: AgentRelayRecord, stillInHand: Set<String>, now: Date) -> AgentRelayRecord {
        var record = record
        record.finished.removeAll { now.timeIntervalSince($0.at) >= AgentRelayLimits.messageLifetime }
        record.firstSeen = record.firstSeen.filter { stillInHand.contains($0.key) }
        return record
    }

    // MARK: - Everything

    /// Every agent and every secret, on this phone only. The relay deletes the mailboxes itself
    /// once they have been idle.
    func deleteAll() {
        for id in records.map(\.id) + retired.map(\.id) { try? backing.deleteSecret(Self.key(id)) }
        records = []
        retired = []
        try? backing.writeFile(nil)
        isLoaded = true
    }

    // MARK: - Storage

    nonisolated static func key(_ id: UUID) -> String { keychainPrefix + id.uuidString }

    private func writeSecrets(_ secrets: AgentRelaySecrets, id: UUID) throws {
        do { try backing.writeSecret(try secrets.encoded(), Self.key(id)) } catch { throw StoreError.writeFailed }
    }

    private func save() throws {
        do { try backing.writeFile(try RecordJSONCodec.encoder().encode(File(records: records, retired: retired))) }
        catch { throw StoreError.writeFailed }
    }

    nonisolated static func defaultDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent(folderName, isDirectory: true)
    }

    /// The phone's own file and keychain. `directory` is for tests.
    static func device(directory: URL? = nil) -> Backing {
        let folder = directory ?? defaultDirectory()
        let url = folder.appendingPathComponent(fileName)
        return Backing(
            readFile: {
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                return try Data(contentsOf: url)
            },
            writeFile: { data in
                guard let data else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                StoreProtection.apply(fileProtection, backupExcluded: true, to: url)
            },
            readSecret: { try KeychainService.readData(for: $0) },
            writeSecret: { data, key in
                try KeychainService.upsertDataAtomically(data, for: key, accessibility: .afterFirstUnlockThisDeviceOnly)
            },
            deleteSecret: { try KeychainService.deleteItem($0) })
    }
}
