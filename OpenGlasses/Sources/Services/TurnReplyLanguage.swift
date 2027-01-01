import Foundation
import NaturalLanguage

/// One line, in the language the user just spoke, that ends a small on-device model's prompt and
/// says which language to answer in.
///
/// `ReplyLanguagePolicy`'s "Answer in the language the user spoke" is enough for cloud models, but
/// not for Gemma 4 E2B: under a mode's English prompt it answered 27 of 42 Traditional Chinese
/// questions in English. The same instruction written in Chinese, last in the prompt, kept all 42
/// in Traditional Chinese. So a turn in another language gets that language's own sentence.
///
/// English, a turn too short or unsure to read, and a language without a sentence here get no line,
/// which leaves the prompt as it was. A voice that cannot say the language gets none either: the
/// policy's clause already tells the model what to do then.
enum TurnReplyLanguage {

    /// A language the turn was read as. Chinese carries its script, as the reply should.
    enum Language: Equatable {
        case code(String)
        case chinese(Config.ChineseScript)
    }

    /// The fewest letters a turn needs before it is read at all.
    static let minimumLetters = 4
    /// The fewest Han, kana or Hangul characters (each carries a word's worth).
    static let minimumLogographs = 2
    /// How sure the recogniser must be.
    static let minimumConfidence = 0.6

    /// The line for `turn`, or nil when the prompt should stay as it is.
    static func line(for turn: String, clause: ReplyLanguagePolicy.Clause,
                     appChineseScript: Config.ChineseScript = Config.preferredChineseScript,
                     preferredLanguages: [String] = Locale.preferredLanguages) -> String? {
        guard let language = detect(turn, appChineseScript: appChineseScript, preferredLanguages: preferredLanguages),
              let line = sentence(for: language) else { return nil }
        if case .limited(let speaks, _) = clause, !speaks.contains(code(of: language)) { return nil }
        return line
    }

    /// The language of `turn`, when it is clear and not English.
    static func detect(_ turn: String, appChineseScript: Config.ChineseScript,
                       preferredLanguages: [String] = Locale.preferredLanguages) -> Language? {
        let logographs = turn.unicodeScalars.filter(isLogograph).count
        let letters = turn.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard logographs >= minimumLogographs || letters >= minimumLetters else { return nil }

        // Asked first: the recogniser doesn't know Māori and would name another language.
        if MaoriText.isMaori(turn) { return .code(MaoriText.languageCode) }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(turn)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 4)
        let simplified = hypotheses[.simplifiedChinese] ?? 0
        let traditional = hypotheses[.traditionalChinese] ?? 0
        if simplified + traditional >= minimumConfidence {
            // Most common characters are the same in both scripts, so a short turn reads as either:
            // only a clear lead decides, and otherwise the app's own Chinese does.
            if traditional > simplified * 1.5 {
                return .chinese(appChineseScript == .simplified ? .traditional : appChineseScript)
            }
            if simplified > traditional * 1.5 { return .chinese(.simplified) }
            return .chinese(appChineseScript)
        }
        guard let top = hypotheses.max(by: { $0.value < $1.value }), top.value >= minimumConfidence,
              top.key != .english else { return nil }
        return .code(RecognisedLanguage.settled(top.key.rawValue, preferred: preferredLanguages))
    }

    /// The sentence a language gets, written in it. Nil for one without a sentence.
    static func sentence(for language: Language) -> String? {
        switch language {
        case .chinese(.traditionalTaiwan): return "請一律用繁體中文回覆，使用台灣慣用的說法。"
        case .chinese(.traditional): return "請一律用繁體中文回覆。"
        case .chinese(.simplified): return "请一律用简体中文回复。"
        case .code(let code): return sentences[code]
        }
    }

    /// The language's ISO 639-1 code, as `ReplyLanguagePolicy` lists a voice's languages.
    static func code(of language: Language) -> String {
        switch language {
        case .chinese: return "zh"
        case .code(let code): return String(code.prefix(2))
        }
    }

    /// The app's other interface languages.
    static let sentences: [String: String] = [
        "ja": "日本語で答えてください。",
        "ko": "한국어로 답하세요.",
        "es": "Responde en español.",
        "fr": "Réponds en français.",
        "de": "Antworte auf Deutsch.",
        "it": "Rispondi in italiano.",
        "pt": "Responda em português.",
        "nl": "Antwoord in het Nederlands.",
        "ru": "Отвечай по-русски.",
        "uk": "Відповідай українською.",
        "pl": "Odpowiadaj po polsku.",
        "hu": "Válaszolj magyarul.",
        "ar": "أجب باللغة العربية.",
        "ur": "اردو میں جواب دیں۔",
        "he": "יש לענות בעברית.",
        "cs": "Odpovídej česky.",
        "hi": "हिन्दी में जवाब दें।",
        "sv": "Svara på svenska.",
        "da": "Svar på dansk.",
        "nb": "Svar på norsk.",
        "fi": "Vastaa suomeksi.",
        "th": "ตอบเป็นภาษาไทย",
        "id": "Jawab dalam bahasa Indonesia.",
        "ms": "Jawab dalam bahasa Melayu.",
        "mi": "Whakautua mai i roto i te reo Māori.",
    ]

    private static func isLogograph(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x3040...0x30FF, 0xAC00...0xD7AF: return true
        default: return false
        }
    }
}
