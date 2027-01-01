import Foundation

/// The language a recogniser's answer stands for.
///
/// Apple's recogniser has no Malay. It reads every Malay sentence as Indonesian, and is sure of it,
/// so "id" is one of two languages. The wearer's own languages say which: someone who uses Malay and
/// not Indonesian was speaking, or reading, Malay.
enum RecognisedLanguage {

    /// `code` as `NLLanguageRecognizer` gave it, or "ms" for the Indonesian of someone who uses Malay.
    static func settled(_ code: String, preferred: [String] = Locale.preferredLanguages) -> String {
        guard code == "id" else { return code }
        let used = preferred.map { String($0.prefix { $0 != "-" && $0 != "_" }).lowercased() }
        return used.contains("ms") && !used.contains("id") ? "ms" : code
    }
}
