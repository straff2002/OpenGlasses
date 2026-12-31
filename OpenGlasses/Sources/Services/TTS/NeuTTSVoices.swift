import Foundation

/// One of the voices NeuTTS speaks in (Plan PO): a small recording-derived file in the app and the
/// words said in that recording, which the engine needs beside it.
struct NeuTTSVoice: Codable, Equatable, Identifiable, Sendable {
    /// The file's name without its extension, and what a choice is saved as.
    let id: String
    /// The name shown in Settings.
    let name: String
    /// ISO 639-1.
    let language: String
    let transcript: String
}

/// The bundled voices, from `neutts-voices.json`. The first listed for a language is its default.
enum NeuTTSVoiceCatalog {
    static let all: [NeuTTSVoice] = load()

    /// The languages with a voice, in the file's order.
    static let languages: [String] = all.reduce(into: []) { codes, voice in
        if !codes.contains(voice.language) { codes.append(voice.language) }
    }

    static func voices(for language: String) -> [NeuTTSVoice] {
        all.filter { $0.language == language }
    }

    /// The voice for a language: the one chosen, while it still speaks that language, else its default.
    static func voice(for language: String, chosen: [String: String]) -> NeuTTSVoice? {
        let voices = voices(for: language)
        return voices.first { $0.id == chosen[language] } ?? voices.first
    }

    static func load(from bundle: Bundle = .main) -> [NeuTTSVoice] {
        guard let url = bundle.url(forResource: "neutts-voices", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([NeuTTSVoice].self, from: data)) ?? []
    }

    static func file(for voice: NeuTTSVoice, in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: voice.id, withExtension: "mtv")
    }
}

/// Which language NeuTTS reads a text in, and how a text is cut for it. Pure.
enum NeuTTSText {
    /// The most one request says, in UTF-16 units. The engine stops at 30 seconds of speech; these
    /// stay well inside that, and the first piece is soon ready to play.
    static let pieceLimit = 220
    /// The same for text written without spaces, where each character takes much longer to say.
    static let unspacedPieceLimit = 60

    /// The language to read `text` in, or nil when NeuTTS does not speak it and the next voice should.
    ///
    /// - Parameters:
    ///   - detected: the text's language when the recognizer is confident of it, else nil.
    ///   - appLanguage: the language to assume when it is not, as for a word or two.
    static func language(of text: String, detected: String?, appLanguage: String,
                         spoken: [String] = NeuTTSVoiceCatalog.languages) -> String? {
        let wanted: String?
        if let detected {
            wanted = MurfVoiceLanguage.code(detected)
        } else {
            switch script(of: text) {
            case .latin, .none:
                let app = MurfVoiceLanguage.code(appLanguage)
                // A Latin word in an app set to Chinese or Korean is a borrowed one, read as English.
                wanted = ["zh", "ko"].contains(app) ? "en" : app
            case .han: wanted = "zh"
            case .hangul: wanted = "ko"
            case .other: wanted = nil
            }
        }
        return wanted.flatMap { spoken.contains($0) ? $0 : nil }
    }

    /// The code the engine reads numbers and dates by: "en" is American, "en-GB" is everyone else's English.
    static func readingCode(for language: String, region: String?) -> String {
        guard language == "en" else { return language }
        return region == "US" ? "en" : "en-GB"
    }

    static func pieces(of text: String, language: String) -> [String] {
        KeyedVoiceRequests.pieces(of: text, limit: language == "zh" ? unspacedPieceLimit : pieceLimit)
    }

    private enum Script { case latin, han, hangul, other, none }

    /// The script most of the letters are in. Kana counts as another script, so Japanese is not read as Chinese.
    private static func script(of text: String) -> Script {
        var counts: [Script: Int] = [:]
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            let script: Script
            switch scalar.value {
            case 0x3040...0x30FF, 0x31F0...0x31FF: return .other
            case 0..<0x0250, 0x1E00...0x1EFF: script = .latin
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: script = .han
            case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF: script = .hangul
            default: script = .other
            }
            counts[script, default: 0] += 1
        }
        let order: [Script] = [.latin, .han, .hangul, .other]
        return order.max { counts[$0, default: 0] < counts[$1, default: 0] }
            .flatMap { counts[$0] == nil ? nil : $0 } ?? .none
    }
}
