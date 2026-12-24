import Foundation

/// One of the wearer's agent addresses, without its secrets (Plan OB P2).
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

    /// This phone's own id for the address. It survives a rename and a rotation.
    let id: UUID
    /// The wearer's name for it. Never sent to the relay.
    var name: String
    var host: String
    /// Routes only; the secret is in the keychain.
    var mailboxID: String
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

    init(id: UUID = UUID(), address: AgentRelayAddress, createdAt: Date, grant: AgentGrant = .defaults) {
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
    }

    var isOnTestRelay: Bool { host == AgentRelayAvailability.testRelayHost }
}

/// The three secrets of one address: the address itself, the phone's private key and the owner
/// token. One keychain item, so they are written, replaced and removed together. Redacted in print.
struct AgentRelaySecrets: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let address: AgentRelayAddress
    let phoneKey: AgentRelaySealing.PhoneKey
    let ownerToken: AgentRelayOwnerToken

    var credentials: AgentRelayCredentials { AgentRelayCredentials(address: address, ownerToken: ownerToken) }

    static func == (lhs: AgentRelaySecrets, rhs: AgentRelaySecrets) -> Bool {
        lhs.address == rhs.address && lhs.ownerToken == rhs.ownerToken
            && lhs.phoneKey.privateKey.rawRepresentation == rhs.phoneKey.privateKey.rawRepresentation
    }

    private struct Stored: Codable {
        let address: String
        let phoneKey: Data
        let ownerToken: String
    }

    init(address: AgentRelayAddress, phoneKey: AgentRelaySealing.PhoneKey, ownerToken: AgentRelayOwnerToken) {
        self.address = address
        self.phoneKey = phoneKey
        self.ownerToken = ownerToken
    }

    /// nil when the item is not one this build wrote.
    init?(data: Data, name: String) {
        guard let stored = try? JSONDecoder().decode(Stored.self, from: data),
              let address = try? AgentRelayAddress.parse(stored.address, name: name),
              let key = try? AgentRelaySealing.PhoneKey(rawRepresentation: stored.phoneKey),
              let token = AgentRelayOwnerToken(secretText: stored.ownerToken) else { return nil }
        self.init(address: address, phoneKey: key, ownerToken: token)
    }

    func encoded() throws -> Data {
        try JSONEncoder().encode(Stored(address: address.secretURLString,
                                        phoneKey: phoneKey.privateKey.rawRepresentation,
                                        ownerToken: ownerToken.secretText))
    }

    var description: String { "AgentRelaySecrets(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

/// Where the wearer's agent addresses live (Plan OB P2).
///
/// - `Application Support/AgentRelay/addresses.json`: the records. No secret, no message text.
///   First-unlock protection, because a check-in runs with the phone locked in a pocket, and
///   excluded from backup, because the secrets are device-only and a record without them is no use.
/// - One device-only keychain item per address, `agentRelay.address.<record id>`.
///
/// Registered in `DataStoreRegistry` as `agentAddresses` and `agentAddressSecrets`.
@MainActor
final class AgentRelayStore {

    nonisolated static let fileProtection = FileProtectionType.completeUntilFirstUserAuthentication
    nonisolated static let folderName = "AgentRelay"
    nonisolated static let fileName = "addresses.json"
    nonisolated static let keychainPrefix = "agentRelay.address."
    private nonisolated static let formatVersion = 1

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
            if let data = try backing.readFile(),
               let file = try? RecordJSONCodec.decoder().decode(File.self, from: data),
               file.version == Self.formatVersion {
                records = file.records
                retired = file.retired
            }
            isLoaded = true
        } catch {
            return false
        }
        return true
    }

    // MARK: - Records

    func record(_ id: UUID) -> AgentRelayRecord? { records.first { $0.id == id } }

    /// Changes one record and writes the file. Nothing happens for an address that is gone.
    func update(_ id: UUID, _ change: (inout AgentRelayRecord) -> Void) throws {
        guard isLoaded else { throw StoreError.locked }
        guard let index = records.firstIndex(where: { $0.id == id }) else { throw StoreError.unknownAddress }
        let before = records[index]
        change(&records[index])
        guard records[index] != before else { return }
        try save()
    }

    /// The address's secrets. nil when they are gone; throws `.locked` before the first unlock.
    func secrets(for id: UUID, name: String) throws -> AgentRelaySecrets? {
        let data: Data?
        do { data = try backing.readSecret(Self.key(id)) } catch { throw StoreError.locked }
        return data.flatMap { AgentRelaySecrets(data: $0, name: name) }
    }

    // MARK: - Making, rotating, deleting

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

    /// The relay made the staged mailbox: it becomes a new address.
    func adopt(staged id: UUID, address: AgentRelayAddress, at now: Date, grant: AgentGrant = .defaults) throws -> AgentRelayRecord {
        guard isLoaded else { throw StoreError.locked }
        let record = AgentRelayRecord(id: id, address: address, createdAt: now, grant: grant)
        retired.removeAll { $0.id == id }
        records.append(record)
        try save()
        return record
    }

    /// The relay made the staged mailbox: it replaces an address's old one, which goes on the
    /// to-delete list with its own secrets. The name, the grants and the reasons switch stay.
    func replace(_ recordID: UUID, withStaged stagedID: UUID, secrets: AgentRelaySecrets, at now: Date) throws {
        guard isLoaded else { throw StoreError.locked }
        guard let index = records.firstIndex(where: { $0.id == recordID }) else { throw StoreError.unknownAddress }
        let old = try self.secrets(for: recordID, name: records[index].name)
        try writeSecrets(secrets, id: recordID)
        // The staged item now holds the old mailbox's secrets, until the relay has deleted it.
        if let old {
            try writeSecrets(old, id: stagedID)
        } else {
            try? backing.deleteSecret(Self.key(stagedID))
            retired.removeAll { $0.id == stagedID }
        }
        records[index].host = secrets.address.host
        records[index].mailboxID = secrets.address.mailboxID
        records[index].standing = .active
        records[index].lastCheckIn = now
        records[index].proofLastSent = now
        records[index].droppedCount = 0
        records[index].firstSeen = [:]
        records[index].finished = []
        try save()
    }

    /// Takes an address off the phone. Its secrets stay only until the relay has deleted the mailbox.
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

    /// Every address and every secret, on this phone only. The relay deletes the mailboxes itself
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
