import Foundation

/// Setup's remaining spoken lines: what appeared on the page, and what a control is about to do.
/// A sighted person sees these happen; without them a VoiceOver user finds out by searching.
enum SetupSpeech {
    /// The first time a provider is picked, which is what brings Continue up.
    static var continueAppeared: String {
        String(localized: "Continue is now at the bottom of the page.")
    }

    static var glassesRowsAppeared: String {
        String(localized: "Pick which glasses you have from the list that opened. The steps for them come after it.")
    }

    static var nameRefused: String {
        String(localized: "That name can't be used. Keep it to 40 characters on one line.")
    }

    static var skipHint: String {
        String(localized: "Skips every setup step that is left, permissions included, and opens the app. You can do them later in Settings.")
    }

    /// The key field's name.
    static func keyFieldName(provider: String) -> String {
        String(localized: "API key for \(provider)")
    }

    /// The hint on the button that opens the provider's key page, and said again as it opens.
    static var leavingForKeyPage: String {
        String(localized: "Opens your browser. Create a key there and copy it, then come back here and use Paste.")
    }

    /// After Paste. The length is enough to hear that all of it landed; the key is never spoken.
    static func pasted(characters: Int) -> String {
        characters == 0
            ? String(localized: "Nothing to paste")
            : String(localized: "Pasted, \(characters) characters")
    }
}
