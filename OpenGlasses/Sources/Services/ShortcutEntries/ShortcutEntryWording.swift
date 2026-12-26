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
            return Self(title: String(localized: "Set Focus", comment: "A ready-made Shortcut."),
                        does: String(localized: "Turns on Do Not Disturb, Work, Sleep or another Focus that comes with your iPhone, and can end it at a time you say. Turns off whichever is on. It can't turn on a Focus you made yourself."),
                        touches: String(localized: "Changes which Focus is on."))
        case "low_power":
            return Self(title: String(localized: "Low Power Mode", comment: "A ready-made Shortcut."),
                        does: String(localized: "Turns Low Power Mode on or off."),
                        touches: String(localized: "Changes whether Low Power Mode is on."))
        case "hotspot":
            return Self(title: String(localized: "Personal Hotspot", comment: "A ready-made Shortcut."),
                        does: String(localized: "Turns Personal Hotspot on or off. Your other device can find it for only a short time after it's turned on."),
                        touches: String(localized: "Changes whether Personal Hotspot is on."))
        case "background_sounds":
            return Self(title: String(localized: "Background Sounds", comment: "A ready-made Shortcut."),
                        does: String(localized: "Turns Background Sounds, such as rain or ocean, on or off. It can't choose the sound."),
                        touches: String(localized: "Changes whether Background Sounds are playing."))
        case "clock_alarm":
            return Self(title: String(localized: "Clock Alarm", comment: "A ready-made Shortcut."),
                        does: String(localized: "Turns an alarm you already have in Clock on or off, by its name or its time. It can't make, change or delete one."),
                        touches: String(localized: "Reads your alarms in Clock, and turns one on or off."))
        case "find_notes":
            return Self(title: String(localized: "Find Notes", comment: "A ready-made Shortcut."),
                        does: String(localized: "Finds notes in Apple Notes by words in the note or its title, and reads you the start of up to 3."),
                        touches: String(localized: "Reads the notes in Apple Notes that fit."))
        case "add_to_note":
            return Self(title: String(localized: "Add to Note", comment: "A ready-made Shortcut."),
                        does: String(localized: "Adds text or a checklist item to a note you already have in Apple Notes. It adds only when one note fits."),
                        touches: String(localized: "Reads the titles of notes in Apple Notes, and adds to one."))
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
        case "network": return String(localized: "Network", comment: "A group of ready-made Shortcuts.")
        case "sound": return String(localized: "Sound", comment: "A group of ready-made Shortcuts.")
        case "clock": return String(localized: "Clock", comment: "The iPhone's Clock app. A group of ready-made Shortcuts.")
        case "notes": return String(localized: "Apple Notes", comment: "A group of ready-made Shortcuts.")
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
