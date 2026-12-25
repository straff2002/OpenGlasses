import Foundation

/// "What to try" for a tester with HeyCyan glasses (Plan OC P2): the hardware checklist
/// (`docs/heycyan-hardware-validation.md`) cut to what a wearer can do from the app, each item
/// tickable on this phone, ending in "Send report".
///
/// The ticks are the tester's own notes to themselves. They stay on this phone, as a list of item
/// ids under one preference key, and are never put in a report: the report carries what the glasses
/// actually did, which is the evidence.
enum HeyCyanTryList {

    struct Item: Equatable, Sendable, Identifiable {
        let id: String
        let title: String
        let detail: String
    }

    static let items: [Item] = [
        Item(id: "pair",
             title: String(localized: "Pair and connect"),
             detail: String(localized: "With the HeyCyan app closed, pair the glasses here. Note whether they appeared in the list, and how long connecting took.")),
        Item(id: "lock",
             title: String(localized: "Check the lock"),
             detail: String(localized: "If the glasses show as locked, open the HeyCyan app until it shows them connected, close it fully, come back and press Check again once.")),
        Item(id: "photo",
             title: String(localized: "Take a test photo"),
             detail: String(localized: "Point the glasses at something with no people in view. Note the size and the seconds it took.")),
        Item(id: "twoPhotos",
             title: String(localized: "Two photos in a row"),
             detail: String(localized: "Press Take a test photo twice quickly. The second should wait for the first, never repeat it.")),
        Item(id: "assistant",
             title: String(localized: "Ask the assistant for a photo"),
             detail: String(localized: "Say \"take a photo\". It should come from the glasses after a few seconds.")),
        Item(id: "liveVideo",
             title: String(localized: "Try something that needs live video"),
             detail: String(localized: "Open live preview or recording. It should say these glasses have no live video, not fail silently.")),
        Item(id: "outOfRange",
             title: String(localized: "Walk out of range"),
             detail: String(localized: "During a photo, switch the glasses off or walk away. The photo should fail within a few seconds. Come back within a minute, and the glasses should reconnect by themselves.")),
        Item(id: "restart",
             title: String(localized: "Restart the glasses"),
             detail: String(localized: "Switch the glasses off and on, connect again, and note whether they show as locked.")),
    ]

    /// The preference key holding the ticked item ids. A plain string list: a note, not a record.
    static let storageKey = "heyCyanTriedItems"

    /// The ticked ids, keeping only ids this list still has.
    static func ticked(from stored: [String]?) -> Set<String> {
        let known = Set(items.map(\.id))
        return Set(stored ?? []).intersection(known)
    }

    /// What to store after a tick or an untick, in the list's own order.
    static func toggled(_ id: String, in ticked: Set<String>) -> [String] {
        var next = ticked
        if next.contains(id) { next.remove(id) } else { next.insert(id) }
        return items.map(\.id).filter(next.contains)
    }
}
