import Foundation

/// The wearer's words for an entry, in the app's language. The manifest's are English and written
/// for the model, so each shipped entry has its own here; `ShortcutCatalogueTests` fails on one
/// without. An entry this does not know shows the manifest's.
struct ShortcutEntryWording: Equatable, Sendable {
    /// The name of the screen that lists the entries, and of the row that opens it.
    static var screenTitle: String {
        String(localized: "Shortcuts", comment: "The settings screen that lists Shortcuts the assistant can use.")
    }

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
        case "read_messages":
            return Self(title: String(localized: "Read Messages", comment: "A ready-made Shortcut."),
                        does: String(localized: "Reads your recent messages to you, newest first. You can ask for one person, some words or only unread ones. It leaves out unknown senders and sign-in codes."),
                        touches: String(localized: "Reads recent messages in Messages, but none from unknown senders."))
        case "mark_conversation":
            return Self(title: String(localized: "Mark Conversation", comment: "A ready-made Shortcut."),
                        does: String(localized: "Marks a conversation in Messages as read or unread."),
                        touches: String(localized: "Changes whether one conversation is marked as read."))
        case "find_mail":
            return Self(title: String(localized: "Find Mail", comment: "A ready-made Shortcut."),
                        does: String(localized: "Finds recent mail in Mail and reads you the start of up to 6. You can ask for one person, some words or only unread ones. It leaves out junk and sign-in codes, and needs no mail password."),
                        touches: String(localized: "Reads recent mail in Mail."))
        case "network":
            return Self(title: String(localized: "Wi-Fi and VPN", comment: "A ready-made Shortcut."),
                        does: String(localized: "Tells you which Wi-Fi network your iPhone is on, and which VPN it's connected to."),
                        touches: String(localized: "Reads the names of the Wi-Fi network and the VPN."))
        case "silent_mode":
            return Self(title: String(localized: "Silent Mode", comment: "A ready-made Shortcut."),
                        does: String(localized: "Turns Silent Mode on or off."),
                        touches: String(localized: "Changes whether Silent Mode is on."))
        case "volume":
            return Self(title: String(localized: "Volume", comment: "A ready-made Shortcut."),
                        does: String(localized: "Sets the volume for the ringtone, alarms and timers, alerts or media."),
                        touches: String(localized: "Changes one volume."))
        case "announce_notifications":
            return Self(title: String(localized: "Announce Notifications", comment: "A ready-made Shortcut."),
                        does: String(localized: "Turns Siri reading your notifications aloud on or off."),
                        touches: String(localized: "Changes whether Siri announces notifications."))
        case "silence_unknown_callers":
            return Self(title: String(localized: "Silence Unknown Callers", comment: "A ready-made Shortcut."),
                        does: String(localized: "Turns silencing calls from numbers you don't know on or off."),
                        touches: String(localized: "Changes whether calls from unknown numbers ring."))
        case "clock_alarms":
            return Self(title: String(localized: "List Clock Alarms", comment: "A ready-made Shortcut."),
                        does: String(localized: "Tells you which alarms you have in Clock, and which are on."),
                        touches: String(localized: "Reads your alarms in Clock."))
        case "new_clock_alarm":
            return Self(title: String(localized: "New Clock Alarm", comment: "A ready-made Shortcut."),
                        does: String(localized: "Makes an alarm in Clock, once or on the days you say."),
                        touches: String(localized: "Adds an alarm to Clock."))
        case "clock_timer":
            return Self(title: String(localized: "Clock Timer", comment: "A ready-made Shortcut."),
                        does: String(localized: "Starts, pauses, resumes or cancels the timer in Clock, and tells you how long is left."),
                        touches: String(localized: "Reads and changes the timer in Clock."))
        case "stopwatch":
            return Self(title: String(localized: "Stopwatch", comment: "A ready-made Shortcut."),
                        does: String(localized: "Starts, laps, stops or resets the stopwatch in Clock."),
                        touches: String(localized: "Changes the stopwatch in Clock."))
        case "tick_item":
            return Self(title: String(localized: "Tick Item", comment: "A ready-made Shortcut."),
                        does: String(localized: "Ticks an item off a checklist in Apple Notes, or unticks it. Say the item as it's written there."),
                        touches: String(localized: "Reads the titles of notes in Apple Notes, and ticks an item in one."))
        case "make_note":
            return Self(title: String(localized: "Make Note", comment: "A ready-made Shortcut."),
                        does: String(localized: "Makes a new note in Apple Notes, with lists and checklists if you want them."),
                        touches: String(localized: "Adds a note to Apple Notes."))
        case "pin_note":
            return Self(title: String(localized: "Pin Note", comment: "A ready-made Shortcut."),
                        does: String(localized: "Pins a note in Apple Notes to the top of its list, or unpins it."),
                        touches: String(localized: "Reads the titles of notes in Apple Notes, and pins or unpins one."))
        case "screen":
            return Self(title: String(localized: "Screen", comment: "A ready-made Shortcut."),
                        does: String(localized: "Turns orientation lock or dark appearance on or off."),
                        touches: String(localized: "Changes the orientation lock or the appearance."))
        case "accessibility":
            return Self(title: String(localized: "Accessibility Settings", comment: "A ready-made Shortcut."),
                        does: String(localized: "Turns an accessibility setting on or off, such as Live Captions, mono audio, LED flash for alerts or Reduce Motion."),
                        touches: String(localized: "Changes one accessibility setting."))
        case "app_time":
            return Self(title: String(localized: "App Time", comment: "A ready-made Shortcut."),
                        does: String(localized: "Tells you how long you've spent in apps and on websites, today or over a few weeks."),
                        touches: String(localized: "Reads which apps and sites you used, and for how long."))
        case "journal_entry":
            return Self(title: String(localized: "Journal Entry", comment: "A ready-made Shortcut."),
                        does: String(localized: "Adds an entry to Journal in your words. It can't read your journal."),
                        touches: String(localized: "Adds an entry to Journal."))
        case "add_to_file":
            return Self(title: String(localized: "Add to File", comment: "A ready-made Shortcut."),
                        does: String(localized: "Adds a line to a text file at the top of your iCloud Drive, and makes the file if there isn't one."),
                        touches: String(localized: "Adds to one text file in iCloud Drive."))
        case "reading_list":
            return Self(title: String(localized: "Reading List", comment: "A ready-made Shortcut."),
                        does: String(localized: "Tells you what's on your Safari Reading List, up to 20 pages."),
                        touches: String(localized: "Reads the titles and addresses on your Reading List."))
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
        case "messages": return String(localized: "Messages", comment: "The iPhone's Messages app. A group of ready-made Shortcuts.")
        case "mail": return String(localized: "Mail", comment: "The iPhone's Mail app. A group of ready-made Shortcuts.")
        case "calls": return String(localized: "Calls", comment: "A group of ready-made Shortcuts.")
        case "screen": return String(localized: "Screen", comment: "A group of ready-made Shortcuts.")
        case "accessibility": return String(localized: "Accessibility", comment: "A group of ready-made Shortcuts.")
        case "screen_time": return String(localized: "Screen Time", comment: "The iPhone's Screen Time. A group of ready-made Shortcuts.")
        case "writing": return String(localized: "Journal and Files", comment: "A group of ready-made Shortcuts.")
        case "reading": return String(localized: "Safari", comment: "The browser. A group of ready-made Shortcuts.")
        default: return nil
        }
    }

    static func stateTitle(_ state: ShortcutEntryState) -> String {
        switch state {
        case .notAdded: return String(localized: "Not added", comment: "A ready-made Shortcut that isn't on this phone.")
        case .added: return String(localized: "Added", comment: "A ready-made Shortcut that was added and hasn't run yet.")
        case .ready: return String(localized: "Ready", comment: "A ready-made Shortcut the assistant can use.")
        case .updateAvailable: return String(localized: "Update available", comment: "A ready-made Shortcut with a newer version.")
        case .didNotRun: return String(localized: "Didn't run", comment: "A ready-made Shortcut whose first run stopped on an error.")
        }
    }

    /// What the wearer does next, or what the state means.
    /// - Parameter canSetUp: whether the screen has Set Up for it, which only an entry that reads has.
    static func stateHelp(_ state: ShortcutEntryState, shortcutName: String, canSetUp: Bool) -> String {
        switch state {
        case .notAdded:
            return String(localized: "Tap Add, choose Shortcuts, then add it there and come back here.")
        case .added where canSetUp:
            return String(localized: "Tap Set Up. Shortcuts opens, runs this once and asks what it may share.")
        case .added:
            return String(localized: "Just ask the assistant for it. The first time, Shortcuts opens and may ask what this may do, so have your iPhone in hand.")
        case .ready:
            return String(localized: "Just ask the assistant for what it does.")
        case .updateAvailable:
            return String(localized: "Delete “\(shortcutName)” in Shortcuts first, then tap Add New Version. The assistant can't use it until then. Shortcuts asks its questions again for the new version.")
        case .didNotRun where canSetUp:
            return String(localized: "Shortcuts couldn't run “\(shortcutName)”. If it isn't there, tap Add Again and keep its name as it is. If you chose Don't Allow, delete it in Shortcuts and add it again, so that Shortcuts asks again. Otherwise tap Set Up to try once more.")
        case .didNotRun:
            return String(localized: "Shortcuts couldn't run “\(shortcutName)”. If it isn't there, tap Add Again and keep its name as it is. If you chose Don't Allow, delete it in Shortcuts and add it again, so that Shortcuts asks again. Otherwise tap Use It Again.")
        }
    }

    /// Which answer to give Shortcuts, and what it means. Shown before the first run, whoever starts it.
    static func allowAdvice(_ state: ShortcutEntryState, canSetUp: Bool) -> [String] {
        guard state == .added || state == .didNotRun else { return [] }
        return [
            String(localized: "When Shortcuts asks, choose Always Allow. Then the assistant can use this without you answering each time. With Allow Once it asks again next time, when you may not be looking at your iPhone.",
                   comment: "“Always Allow” and “Allow Once” are buttons in Apple's Shortcuts app. Use Apple's own words for them."),
            canSetUp
                ? String(localized: "Always Allow means that what this finds goes to the assistant without Shortcuts asking you again.",
                         comment: "“Always Allow” is a button in Apple's Shortcuts app.")
                : String(localized: "Always Allow answers Shortcuts only. It doesn't change what Avenkin asks you itself.",
                         comment: "“Always Allow” is a button in Apple's Shortcuts app.")
        ]
    }
}
