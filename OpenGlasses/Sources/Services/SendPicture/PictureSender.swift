import Foundation

/// Somewhere the wearer may send a picture.
struct PictureDestination: Equatable, Identifiable, Sendable {
    enum Kind: Hashable, Sendable {
        /// One of the wearer's agents, through the relay.
        case agent(UUID)
        /// One of the wearer's computers, straight over their own network.
        case computer(UUID)
    }

    let kind: Kind
    let name: String
    var id: Kind { kind }

    var isComputer: Bool {
        if case .computer = kind { return true }
        return false
    }
}

enum PictureSendResult: Equatable, Sendable {
    case sent
    /// The wearer took it away meanwhile, or a mode turned it off.
    case notAllowed
    /// No agent is signed in, so nobody could see it. Nothing was kept.
    case nobodyThere
    /// The subscription has ended.
    case paused
    case unreachable
    case refused
    /// The computer that answered isn't the one that was paired, or no longer knows this phone.
    case pairAgain
}

/// Where a picture may go now, and sending it there. The one thing `SendPictureTool` talks to.
@MainActor
protocol PictureSending: AnyObject {
    var destinations: [PictureDestination] { get }
    func send(_ picture: OutgoingPicture, to destination: PictureDestination) async -> PictureSendResult
}

@MainActor
final class PictureSender: PictureSending {
    private let relay: AgentRelayCoordinator
    private let computers: PairedComputerStore
    private let client: any ComputerClient
    /// Agent Mode and "Connect your own agents" on, and not Medical Compliance.
    private let computersAllowed: () -> Bool

    init(relay: AgentRelayCoordinator, computers: PairedComputerStore, client: any ComputerClient,
         computersAllowed: @escaping () -> Bool) {
        self.relay = relay
        self.computers = computers
        self.client = client
        self.computersAllowed = computersAllowed
    }

    var destinations: [PictureDestination] {
        relay.pictureAgents.map { PictureDestination(kind: .agent($0.id), name: $0.name) } + pairedComputers
    }

    private var pairedComputers: [PictureDestination] {
        guard computersAllowed() else { return [] }
        computers.load()
        return computers.computers.map { PictureDestination(kind: .computer($0.id), name: $0.name) }
    }

    func send(_ picture: OutgoingPicture, to destination: PictureDestination) async -> PictureSendResult {
        switch destination.kind {
        case .agent(let id): return await relay.sendPicture(picture, to: id)
        case .computer(let id): return await sendToComputer(picture, id)
        }
    }

    private func sendToComputer(_ picture: OutgoingPicture, _ id: UUID) async -> PictureSendResult {
        guard computersAllowed(), let computer = computers.computer(id) else { return .notAllowed }
        do {
            computers.answered(id, at: try await client.send(picture, to: computer))
            return .sent
        } catch ComputerClientError.pairAgain {
            return .pairAgain
        } catch ComputerClientError.refused {
            return .refused
        } catch is MedicalEgressRefusal {
            return .notAllowed
        } catch {
            return .unreachable
        }
    }
}

/// Which destination a spoken name means. Pure.
enum PictureDestinationMatch: Equatable {
    case one(PictureDestination)
    /// No name was given and there are several, or the name fits several.
    case ask([PictureDestination])
    case none

    static func find(_ spoken: String?, in all: [PictureDestination]) -> PictureDestinationMatch {
        let wanted = plain(spoken ?? "")
        guard !wanted.isEmpty else {
            if let only = all.first, all.count == 1 { return .one(only) }
            return all.isEmpty ? .none : .ask(all)
        }
        // "My computer", for the one there is.
        if ["computer", "mac", "pc", "laptop", "desktop"].contains(wanted), !all.contains(where: { plain($0.name) == wanted }) {
            let computers = all.filter(\.isComputer)
            if let only = computers.first, computers.count == 1 { return .one(only) }
            if !computers.isEmpty { return .ask(computers) }
        }
        for fits in [{ (name: String) in name == wanted }, { $0.contains(wanted) }] as [(String) -> Bool] {
            let found = all.filter { fits(plain($0.name)) }
            if let only = found.first, found.count == 1 { return .one(only) }
            if !found.isEmpty { return .ask(found) }
        }
        return .none
    }

    /// "my MacBook Air" and "MacBook-Air" are the same name: only letters and digits count.
    private static func plain(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let named = folded.hasPrefix("my ") ? String(folded.dropFirst(3)) : folded
        let letters = named.filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? folded : letters
    }
}
