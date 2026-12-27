import Foundation

/// Somewhere the wearer may send a picture.
struct PictureDestination: Equatable, Identifiable, Sendable {
    enum Kind: Hashable, Sendable {
        /// One of the wearer's agents, through the relay.
        case agent(UUID)
    }

    let kind: Kind
    let name: String
    var id: Kind { kind }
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

    init(relay: AgentRelayCoordinator) { self.relay = relay }

    var destinations: [PictureDestination] {
        relay.pictureAgents.map { PictureDestination(kind: .agent($0.id), name: $0.name) }
    }

    func send(_ picture: OutgoingPicture, to destination: PictureDestination) async -> PictureSendResult {
        switch destination.kind {
        case .agent(let id): return await relay.sendPicture(picture, to: id)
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
        for fits in [{ (name: String) in name == wanted }, { $0.contains(wanted) }] as [(String) -> Bool] {
            let found = all.filter { fits(plain($0.name)) }
            if let only = found.first, found.count == 1 { return .one(only) }
            if !found.isEmpty { return .ask(found) }
        }
        return .none
    }

    private static func plain(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
