import Foundation

/// "What to try" for a tester with Even G2 glasses: each item tickable on this phone, ending in "Send
/// report".
///
/// The ticks are the tester's own notes to themselves. They stay on this phone, as a list of item ids
/// under one preference key, and are never put in a report: the report carries what the glasses
/// actually did, which is the evidence.
enum EvenTryList {

    struct Item: Equatable, Sendable, Identifiable {
        let id: String
        let title: String
        let detail: String
    }

    static let items: [Item] = [
        Item(id: "find",
             title: String(localized: "Find both temples"),
             detail: String(localized: "With the Even app closed, look for your glasses here. They should appear once, as one pair, with the last four characters of their serial number.")),
        Item(id: "signIn",
             title: String(localized: "Connect both temples"),
             detail: String(localized: "Press Connect. Note how long it took, and whether it stopped with one side connected.")),
        Item(id: "testCard",
             title: String(localized: "Show the test card"),
             detail: String(localized: "It should appear in both lenses. Note anything cut off or out of line.")),
        Item(id: "tap",
             title: String(localized: "Tap a temple"),
             detail: String(localized: "With the test card up, tap each temple once. The app should say it felt each tap.")),
        Item(id: "answer",
             title: String(localized: "Read a long answer"),
             detail: String(localized: "Ask for something that takes a few paragraphs. It should come to the lens a page at a time.")),
        Item(id: "fiveMinutes",
             title: String(localized: "Stay connected for five minutes"),
             detail: String(localized: "Keep the app open on the phone with something on the lens. The glasses should still be connected at the end.")),
        Item(id: "theirApp",
             title: String(localized: "Go back to the Even app"),
             detail: String(localized: "Disconnect here, then open the Even app. The glasses should connect to it as they normally do.")),
        Item(id: "wakeWord",
             title: String(localized: "Say the wake word"),
             detail: String(localized: "Note whether the glasses' own assistant answers as well. If it does, you can switch its wake word off in the Even app.")),
    ]

    /// The preference key holding the ticked item ids. A plain string list: a note, not a record.
    static let storageKey = "evenTriedItems"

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
