import Foundation

/// How one language answers an approval: yes, no, and always. Pure.
///
/// An answer counts only when it is everything that was said, bar a "please" or "thanks". Talk with
/// a yes in it approves nothing, and a yes beside a no ("да нет", 是不是) is no answer at all.
///
/// The words are written from `docs/plans/OV-phrase-sheets` (`ApprovalAnswerPhrases`), where a native
/// reader corrects them. English is `RemoteActionVoiceConsent`'s own, and is heard beside every other.
struct ApprovalAnswers: Equatable, Sendable {
    let yes, no: [String]
    /// "Always", "always allow".
    let always: [String]
    /// "Don't ask again": always, but only after a yes. Alone it is as likely to be a no.
    let afterYes: [String]
    /// Said with one of `always`, on either side of it: "for the whole home".
    let wholeHome: [String]
    /// Words that may stand beside an answer and change nothing.
    let around: [String]
    /// Whether the script puts no space between words, so answers are compared by character.
    var isUnspaced = false

    enum Answer: Equatable {
        case yes
        case no
        case always(RemoteActionVoiceConsent.Always)
    }

    /// The answers for a recogniser of this language, or nil for English and a language with none.
    static func own(_ language: String) -> ApprovalAnswers? {
        let code = CommandPhrases.writesCantonese(language)
            ? CommandPhrases.cantoneseRow : CommandPhrases.languageCode(language)
        return ApprovalAnswerPhrases.byLanguage[code]
    }

    func answer(in text: String) -> Answer? {
        let said = PhraseMatcher.units(text, unspaced: isUnspaced)
        let agreed = yes + Self.everywhere
        func isAll(_ phrases: [String], beside others: [String]) -> Bool {
            PhraseMatcher.isWhole(said, of: phrases, names: others, unspaced: isUnspaced)
        }
        if isAll(no, beside: around) { return .no }
        if isAll(agreed, beside: around) { return .yes }
        let saidYes = yes.contains { phrase in
            PhraseMatcher.ranges(of: phrase, in: said, unspaced: isUnspaced).contains { $0.lowerBound == 0 }
        }
        let lasting = saidYes ? always + afterYes : always
        if isAll(lasting, beside: agreed + around) { return .always(.thisOne) }
        if isAll(lasting, beside: wholeHome + agreed + around),
           isAll(wholeHome, beside: lasting + agreed + around) { return .always(.wholeHome) }
        return nil
    }

    /// Said and written the same way in all of them.
    private static let everywhere = ["ok", "okay"]
}
