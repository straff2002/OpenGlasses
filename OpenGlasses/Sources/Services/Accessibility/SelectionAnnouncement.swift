import Foundation

/// What VoiceOver is told when the wearer picks something on screen. Nil when the pick is what was
/// in use already: nothing changed, so there is nothing to say.
///
/// Only for picks made by touch. A switch asked for by voice is answered by voice.
enum SelectionAnnouncement {

    /// The conversation mode in the words the Mode picker shows.
    static func pickerName(of mode: AppMode) -> String {
        mode.isRealtime ? String(localized: "Realtime") : String(localized: "Direct")
    }

    static func conversationMode(_ mode: AppMode) -> String {
        String(localized: "\(pickerName(of: mode)) is now the selected mode.")
    }

    static func liveMode(named name: String) -> String {
        String(localized: "\(name) is now the selected live mode.")
    }

    static func model<ID: Equatable>(named name: String, id: ID, previously previous: ID?) -> String? {
        id == previous ? nil : String(localized: "\(name) chosen.")
    }

    /// A persona, which the screens call a mode.
    static func activeMode(named name: String, id: String, previously previous: String?) -> String? {
        id == previous ? nil : String(localized: "\(name) is now the active mode.")
    }
}
