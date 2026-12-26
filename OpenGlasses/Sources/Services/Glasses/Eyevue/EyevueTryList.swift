import Foundation

/// "What to try" for someone with EYEVUE glasses: the hardware checklist (`docs/eyevue-hardware-validation.md`)
/// cut to what can be done from the app, each item tickable on this phone. The ticks are the wearer's own notes and
/// are never put in a report.
enum EyevueTryList {

    struct Item: Equatable, Sendable, Identifiable {
        let id: String
        let title: String
        let detail: String
    }

    static let items: [Item] = [
        Item(id: "pair",
             title: String(localized: "Pair and connect"),
             detail: String(localized: "With the EYEVUE app closed, pair the glasses here. Note whether they appeared in the list, and how long connecting took.")),
        Item(id: "photo",
             title: String(localized: "Take a test photo"),
             detail: String(localized: "Point the glasses at something with no people in view. Note the size and the seconds it took.")),
        Item(id: "tenPhotos",
             title: String(localized: "Ten photos"),
             detail: String(localized: "Take ten, one after another. Look for one with a band of noise across it, or half of it shifted.")),
        Item(id: "voice",
             title: String(localized: "Talk through the glasses"),
             detail: String(localized: "Pair them in the iPhone's Settings › Bluetooth, choose Glasses Mic, and leave the phone in another room. It should hear you, and you should hear the reply.")),
        Item(id: "assistant",
             title: String(localized: "Ask the assistant for a photo"),
             detail: String(localized: "Say \"take a photo\". It should come from the glasses after a few seconds, and you should still hear the reply.")),
        Item(id: "microphone",
             title: String(localized: "Check the glasses' own microphone"),
             detail: String(localized: "In Glasses check, start the glasses microphone and talk for ten seconds. Note both counts.")),
        Item(id: "outOfRange",
             title: String(localized: "Walk out of range"),
             detail: String(localized: "During a photo, switch the glasses off or walk away. The photo should fail within a few seconds. Come back within a minute, and the glasses should reconnect by themselves.")),
    ]

    static let storageKey = "eyevueTriedItems"

    /// The ticked ids, keeping only ids this list still has.
    static func ticked(from stored: [String]?) -> Set<String> {
        Set(stored ?? []).intersection(items.map(\.id))
    }

    /// What to store after a tick or an untick, in the list's own order.
    static func toggled(_ id: String, in ticked: Set<String>) -> [String] {
        let next = ticked.symmetricDifference([id])
        return items.map(\.id).filter(next.contains)
    }
}
