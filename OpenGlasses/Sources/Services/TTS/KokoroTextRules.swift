import Foundation

/// How Kokoro is told to read a text. Pure.
enum KokoroTextRules {

    /// The espeak language that turns English into sounds. It has to be named: the model file's own
    /// setting is `en-us`, whose "er" sound (ɚ) is not one the model has, so it was dropped and
    /// "doctor" was said "doct", "water" "wat". Every sound `en` uses is one the model has.
    static let englishLanguage = "en"

    /// Whether numbers and dates are read in Chinese. The bundle's rule files rewrite every digit as
    /// Chinese characters, whatever the text around it, so "18 degrees" was said "shíbā degrees".
    /// They are for a text that is mostly Chinese: at least as many Han characters as other words.
    static func readsNumbersInChinese(_ text: String) -> Bool {
        var han = 0, words = 0, inWord = false
        for character in text {
            if character.unicodeScalars.contains(where: { $0.properties.isIdeographic }) {
                han += 1
                inWord = false
            } else if character.isLetter {
                if !inWord { words += 1 }
                inWord = true
            } else if character != "'" && character != "\u{2019}" {
                inWord = false
            }
        }
        return han > 0 && han >= words
    }
}
