import Foundation

/// The app's name as a recogniser writes it, put back to "Avenkin".
///
/// No recogniser knows the word, so each spells what it heard: "a Venkin", "Ahvenkin", "aven kin",
/// "Evenkin". This runs on recognised text from every engine before it is shown, saved or read by
/// anything else.
///
/// `corrected` changes only spellings that are not words or names of their own, so it is safe on
/// anyone's words: captions, recordings. "Venkin" and "Vankin" are surnames and "Evan Kin" could be
/// someone; `correctedForWearer` changes those too, but only where a request opens by naming the app
/// ("Venkin, what's the time?"), and not for a name in Contacts. Elsewhere they stay as heard, so
/// "no, it's Evan Kin" still works.
enum RecognizedBrandName {

    static let name = "Avenkin"

    /// Not inside a longer word, nor part of a web or email address ("avenkin.com").
    private static let spellings = try! NSRegularExpression(pattern: #"""
        (?xi)
        (?<! [\p{L}\p{N}_@/.\-] )
        (?: avenkin | ahvenkin | avvenkin | uhvenkin | avenken | avemkin | evenkin | evemkin | ovenkin
          | avonkin | avankin | avamkin | evankin
          | (?: a | ah | uh ) [\ \t\u00A0\-]+ (?: venkin | venkkin | venken | vemkin )
          | (?: a | ah | uh ) [\ \t\u00A0\-]+ ven [\ \t\u00A0\-]+ kin
          | aven [\ \t\u00A0\-]+ kin )
        (?! [\p{L}\p{N}_@/\-] | \.[\p{L}\p{N}] )
        """#)

    /// Group 1 is a greeting, kept; group 2 is the name as heard, without an "ah" split off it.
    private static let opening = try! NSRegularExpression(pattern: #"""
        (?xi)
        \A ( \s* (?: (?: hey | hi | ok | okay ) [,\s]+ )? )
        (?: (?: a | ah | uh ) [,\s\-]+ )?
        ( venkin | venkkin | venken | vemkin | vankin | vanken
          | (?: ven | van | avan | avin | avon | evan | haven ) [\s\-]+ kin )
        (?! [\p{L}\p{N}_@/\-] | \.[\p{L}\p{N}] )
        """#)

    /// What someone said to the app. `isContact` is asked only about a spelling that could be a person.
    @MainActor
    static func correctedForWearer(_ heard: String,
                                   isContact: @MainActor (String) -> Bool = { KnownContactNames.shared.contains($0) }) -> String {
        let text = corrected(heard)
        guard let match = opening.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let whole = Range(match.range, in: text), let greeting = Range(match.range(at: 1), in: text),
              let spelling = Range(match.range(at: 2), in: text),
              !isContact(String(text[spelling])) else { return text }
        return text.replacingCharacters(in: whole, with: text[greeting] + name)
    }

    static func corrected(_ text: String) -> String {
        // Most text has none of it, and partial results arrive many times a second.
        guard text.range(of: "kin", options: .caseInsensitive) != nil
                || text.range(of: "ken", options: .caseInsensitive) != nil else { return text }
        return spellings.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: name)
    }
}
