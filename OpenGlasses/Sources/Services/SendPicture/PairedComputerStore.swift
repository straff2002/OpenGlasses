import Foundation

/// The wearer's paired computers, in one device-only Keychain item. Registered in
/// `DataStoreRegistry` as `pairedComputers`.
@MainActor
final class PairedComputerStore: ObservableObject {
    nonisolated static let keychainKey = "pairedComputers.v1"
    static let maxComputers = 10

    struct Backing {
        var read: () throws -> Data?
        var write: (Data) throws -> Void
        var delete: () throws -> Void

        static var device: Backing {
            Backing(read: { try KeychainService.readData(for: PairedComputerStore.keychainKey) },
                    write: { try KeychainService.upsertDataAtomically($0, for: PairedComputerStore.keychainKey,
                                                                      accessibility: .afterFirstUnlockThisDeviceOnly) },
                    delete: { try KeychainService.deleteItem(PairedComputerStore.keychainKey) })
        }
    }

    enum StoreError: Error, Equatable, LocalizedError {
        /// The Keychain can't be opened yet, or refused.
        case locked
        case full

        var errorDescription: String? {
            switch self {
            case .locked: return String(localized: "The computer couldn't be saved. Unlock the phone and try again.")
            case .full: return String(localized: "You have ten computers. Remove one first.")
            }
        }
    }

    @Published private(set) var computers: [PairedComputer] = []
    private let backing: Backing
    private var isLoaded = false

    init(backing: Backing = .device) {
        self.backing = backing
        load()
    }

    /// A failed read is not an empty list: nothing is written until the list has been read.
    func load() {
        guard !isLoaded else { return }
        let stored: Data?
        do { stored = try backing.read() } catch { return }
        computers = stored.flatMap { try? JSONDecoder().decode([PairedComputer].self, from: $0) } ?? []
        isLoaded = true
    }

    func computer(_ id: UUID) -> PairedComputer? { computers.first { $0.id == id } }

    /// Pairing the same computer again (its certificate is the same) takes the old one's place.
    func add(_ computer: PairedComputer) throws {
        load()
        var computer = computer
        computer.unconfirmedMessages = computers.first { $0.fingerprint == computer.fingerprint }?.unconfirmedMessages
        var next = computers.filter { $0.fingerprint != computer.fingerprint }
        guard next.count < Self.maxComputers else { throw StoreError.full }
        next.append(computer)
        try save(next)
    }

    /// Swaps a one-time code for this phone's own key and keeps the computer. Whether it can be kept is
    /// settled first, so the code isn't spent and no unused key is left on the computer.
    func pair(_ invitation: PairingInvitation, through client: any ComputerClient) async throws -> PairedComputer {
        load()
        guard isLoaded else { throw StoreError.locked }
        guard computers.filter({ $0.fingerprint != invitation.fingerprint }).count < Self.maxComputers else { throw StoreError.full }
        let computer = try await client.claim(invitation)
        try add(computer)
        return computer
    }

    func remove(_ id: UUID) throws {
        load()
        try save(computers.filter { $0.id != id })
    }

    /// The address that answered goes first the next time. Losing this costs a few seconds, no more.
    func answered(_ id: UUID, at host: String) {
        guard let index = computers.firstIndex(where: { $0.id == id }), computers[index].hosts.first != host,
              computers[index].hosts.contains(host) else { return }
        var next = computers
        next[index].hosts.removeAll { $0 == host }
        next[index].hosts.insert(host, at: 0)
        try? save(next)
    }

    /// Losing this can repeat a message once, no more.
    func setUnconfirmed(_ ids: [String], on id: UUID) {
        guard let index = computers.firstIndex(where: { $0.id == id }),
              computers[index].unconfirmedMessages ?? [] != ids else { return }
        var next = computers
        next[index].unconfirmedMessages = ids.isEmpty ? nil : Array(ids.suffix(ComputerMessage.maxWaiting * 2))
        try? save(next)
    }

    func deleteAll() throws {
        try backing.delete()
        computers = []
        isLoaded = true
    }

    private func save(_ next: [PairedComputer]) throws {
        guard isLoaded else { throw StoreError.locked }
        do {
            if next.isEmpty { try backing.delete() } else { try backing.write(JSONEncoder().encode(next)) }
        } catch { throw StoreError.locked }
        computers = next
    }
}
