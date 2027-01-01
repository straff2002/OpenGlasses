import Foundation

/// Pronunciation aliases for audio only; transcripts and HUD text retain the brand spelling.
///
/// The name is said as if it were two words, "a venkin": a quick unstressed "a", then the weight on
/// "VEN". Spellings that start "Ah" put the weight on the first syllable, and hyphens make a voice
/// say three separate words. `RecognizedBrandName` turns the same sounds back into the name.
enum SpeechPronunciation {
    static let liveVoiceInstruction = """
    BRAND PRONUNCIATION:
    Say Avenkin the way you would say "a venkin": a quick, soft "a" as in "a cat", running straight \
    into "VEN-kin", with the stress on VEN. Never stress or lengthen the first "a". In Avenkin AI, \
    say the letters A and I after the name. Keep the written spelling Avenkin AI in transcripts.
    """

    private static let brand = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\p{N}_])avenkin([ \t]*ai)?(?![\p{L}\p{N}_])"#)

    static func spokenForm(of text: String) -> String {
        let source = text as NSString
        var result = text
        // Replace from the end so each range continues to refer to the original string.
        for match in brand.matches(in: text, range: NSRange(location: 0, length: source.length)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            // "AI" together: apart, a voice can read the "A" as the word "a".
            let name = match.range(at: 1).location == NSNotFound ? "a venkin" : "a venkin AI"
            result.replaceSubrange(range, with: name)
        }
        return result
    }
}
