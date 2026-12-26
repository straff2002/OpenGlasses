import Foundation

/// The wearer's words for an entry, in the app's language. The manifest's are English and written
/// for the model, so each shipped entry has its own here; `ShortcutCatalogueTests` fails on one
/// without. An entry this does not know shows the manifest's.
struct ShortcutEntryWording: Equatable, Sendable {
    let title: String
    /// What it does, and what it can't.
    let does: String
    /// What it reads or changes.
    let touches: String

    init(title: String, does: String, touches: String) {
        self.title = title
        self.does = does
        self.touches = touches
    }

    init(_ entry: ShortcutEntry) {
        self = Self.own(entry.id)
            ?? Self(title: entry.title, does: entry.description, touches: entry.touches)
    }

    static func own(_ id: String) -> ShortcutEntryWording? {
        switch id {
        case "current_focus":
            return Self(title: String(localized: "Current Focus", comment: "A ready-made Shortcut."),
                        does: String(localized: "Tells you which Focus is on, such as Do Not Disturb, Work or Sleep."),
                        touches: String(localized: "Reads the name of the Focus that is on."))
        case "set_focus":
            return Self(title: String(localized: "Do Not Disturb", comment: "A ready-made Shortcut."),
                        does: String(localized: "Turns Do Not Disturb on or off, and can end it at a time you say. It can't turn on your other Focuses."),
                        touches: String(localized: "Changes whether Do Not Disturb is on."))
        case "low_power":
            return Self(title: String(localized: "Low Power Mode", comment: "A ready-made Shortcut."),
                        does: String(localized: "Turns Low Power Mode on or off."),
                        touches: String(localized: "Changes whether Low Power Mode is on."))
        default:
            return nil
        }
    }

    /// The header over a group of entries.
    static func groupTitle(_ group: String) -> String { ownGroupTitle(group) ?? group.capitalized }

    static func ownGroupTitle(_ group: String) -> String? {
        switch group {
        case "focus": return String(localized: "Focus", comment: "The iPhone's Focus modes. A group of ready-made Shortcuts.")
        case "battery": return String(localized: "Battery", comment: "A group of ready-made Shortcuts.")
        default: return nil
        }
    }

    static func stateTitle(_ state: ShortcutEntryState) -> String {
        switch state {
        case .notAdded: return String(localized: "Not added", comment: "A ready-made Shortcut that isn't on this phone.")
        case .addedNotChecked: return String(localized: "Not checked", comment: "A ready-made Shortcut that was added and hasn't been checked yet.")
        case .ready: return String(localized: "Ready", comment: "A ready-made Shortcut the assistant can use.")
        case .updateAvailable: return String(localized: "Update available", comment: "A ready-made Shortcut with a newer version.")
        case .notFound: return String(localized: "Not found", comment: "A ready-made Shortcut that didn't answer its check.")
        }
    }

    /// What the wearer does next, or what the state means.
    static func stateHelp(_ state: ShortcutEntryState, shortcutName: String) -> String {
        switch state {
        case .notAdded:
            return String(localized: "Tap Add, choose Shortcuts, then add it there. Come back and tap Check.")
        case .addedNotChecked:
            return String(localized: "Tap Check. Shortcuts opens and may ask you to allow it. The assistant can use this once the check passes.")
        case .ready:
            return String(localized: "The assistant can use this. Just ask for what it does.")
        case .updateAvailable:
            return String(localized: "Delete “\(shortcutName)” in Shortcuts, tap Add for the new version, then tap Check. The assistant can't use it until then.")
        case .notFound:
            return String(localized: "Shortcuts has no “\(shortcutName)” that answers as this one should. Add it again and keep its name as it is.")
        }
    }
}
