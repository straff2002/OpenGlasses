import Foundation

/// Which glasses the transport is connecting to, connected to, or still saying goodbye to. Pure, so
/// that the rule about late goodbyes can be tested without CoreBluetooth.
///
/// There is one link at a time. iOS hands back the same peripheral object for the same glasses, so
/// after a quick reconnect the old link's goodbye can't be told from the new one's by looking at it.
/// A new link to glasses whose last link is still coming down therefore waits for that goodbye.
struct HeyCyanLinkSlot: Equatable, Sendable {

    enum Goodbye: Equatable, Sendable {
        /// The link in use went.
        case current
        /// A link that was already let go. A new one may have been waiting for this.
        case previous
        /// Nothing to do with this app's links.
        case stranger
    }

    /// Asked for, and not opened yet.
    private(set) var wanted: UUID?
    /// Being connected, or connected.
    private(set) var held: UUID?
    private var closing: Set<UUID> = []

    init() {}

    var isInUse: Bool { wanted != nil || held != nil }
    func isFor(_ id: UUID) -> Bool { wanted == id || held == id }

    mutating func ask(for id: UUID) { wanted = id }

    /// The glasses to connect now, if there are any and nothing stands in the way.
    mutating func open() -> UUID? {
        guard held == nil, let id = wanted, !closing.contains(id) else { return nil }
        wanted = nil
        held = id
        return id
    }

    /// Forget the link. One that was up still has its goodbye to come.
    mutating func letGo(wasConnected: Bool) {
        if wasConnected, let held { closing.insert(held) }
        // It gave up waiting for the link before it. The next connect doesn't wait again.
        if let wanted { closing.remove(wanted) }
        held = nil
        wanted = nil
    }

    mutating func goodbye(from id: UUID) -> Goodbye {
        if held == id {
            held = nil
            return .current
        }
        return closing.remove(id) == nil ? .stranger : .previous
    }

    /// Every link is gone with the radio, and no goodbyes follow.
    mutating func radioLost() { self = HeyCyanLinkSlot() }
}
