import Foundation

/// "Start a live conversation" and "start <live mode>", said in an ordinary conversation (Plan OU).
///
/// A command only as everything that was said: "how do I start a live conversation" is a question for
/// the assistant, and "start the washing machine" names no live mode. Pure.
enum LiveStartVoiceCommand: Equatable, Sendable {
    /// A live conversation in the live mode already chosen.
    case start
    /// One in the live mode with this id.
    case startMode(String)

    static func parse(_ text: String, language: String = SpeechLocaleResolver.current.identifier,
                      table: CommandPhrases = .shipped,
                      names: [String: [String: [String]]] = LiveModeNames.byLanguage) -> LiveStartVoiceCommand? {
        if table.heard(.liveStart, language: language).contains(where: { $0.isOnly(text) }) { return .start }
        for heard in table.heard(.liveStartMode, language: language) {
            guard let modes = names[heard.language] else { continue }
            // The shortest filling first, so "the interpreter mode" is tried as "interpreter" too.
            for filling in heard.names(in: text) {
                let said = PhraseMatcher.units(filling, unspaced: heard.isUnspaced)
                guard !said.isEmpty else { continue }
                // Names are checked to be unique within a language (`check-sheets.py`), so the order
                // the modes are read in cannot matter.
                if let mode = modes.first(where: { _, written in
                    written.contains { PhraseMatcher.units($0, unspaced: heard.isUnspaced) == said }
                }) {
                    return .startMode(mode.key)
                }
            }
        }
        return nil
    }
}
