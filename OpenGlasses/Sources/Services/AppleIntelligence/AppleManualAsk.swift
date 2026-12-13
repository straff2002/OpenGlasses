import Foundation

/// A manual question put to Apple's on-device model, and a reply that answers it as if no manual
/// existed. Pure.
///
/// This model reads no manual: `manual_lookup` is not offered (`AppleOnDeviceToolSet`), and its
/// instructions say to answer a manual question with where a model that can read them is chosen.
/// On the field report of 2026-12-02 (build 808), offline on a job, it ignored that. "Check Manual
/// 4.4.6" and "See item 4.4.6 in the manual" were answered "I cannot access external manuals or
/// documents … as it is not stored within the smart glasses' system", and "How to use usb
/// converter?" with "refer to the user manual for the specific model". Both read as a refusal the
/// glasses gave, not as a model that can't read manuals, and both were kept: `AppleReplyCheck`
/// takes "can't" as a plain statement of what the model can't do.
///
/// So the app says the line itself (`line(settingsPath:)`) when the turn names the manual or a
/// place in one, or when the reply disclaims the manual; and the question is held for the cloud.
/// **Precision over recall**: the turn rule reads the turn's own shape (a manual word or a cited
/// place, and not a reading, a correction, the job's bookkeeping or a page asked for by number), and
/// the reply rule needs the model to say it can't reach the manual or to send the technician to it.
/// A how-to question that names nothing in the manual is caught only by its reply. English only.
enum AppleManualAsk {

    /// The opening of `line(settingsPath:)`, the same whatever the settings path.
    static let lineOpening = "This phone's built-in model can't read the equipment manuals."

    /// What the technician hears in place of a reply to a manual question.
    static func line(settingsPath: String) -> String {
        lineOpening + " A cloud or downloaded model can, chosen in \(settingsPath). To see a page on your phone, "
            + "say \"show page\" and its number."
    }

    /// Whether a Field Assist turn asks about the equipment manual: it names one ("the service
    /// manual", "the spec sheet") or a place in one ("page 55", "item 4.4.6", "section 3.2").
    ///
    /// A correction and the job's bookkeeping never are. A reading is not either ("the manual says
    /// 140 but I got 135"), unless every number in it is a cited place: the classifier reads "Check
    /// Manual 4.4.6" as a value said aloud. A page asked for by number is opened in code
    /// (`ApplePageRoute`), never answered with this line; any other show-me that names the manual
    /// ("See item 4.4.6 in the manual") is one.
    static func asksTheManual(_ turn: String) -> Bool {
        let text = turn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        switch ManualTurnClassifier.classify(text) {
        case .jobBookkeeping, .correction: return false
        case .reading: guard everyNumberIsCited(text) else { return false }
        case .showMe: guard ApplePageRoute.arguments(for: text) == nil else { return false }
        case .question, .statement: break
        }
        return matches(manualWords, text) || matches(citedPlace, text)
    }

    /// Whether the reply says it can't reach the manuals, documents or instructions, or sends the
    /// technician to a manual or another device: the two field replies' shapes.
    static func disclaimsTheManual(_ reply: String) -> Bool {
        let text = reply.replacingOccurrences(of: "\u{2019}", with: "'")
        return matches(cannotReach, text) || matches(noAccess, text) || matches(sendsToManual, text)
            || matches(externalDevice, text)
    }

    /// Whether the reply already says the honest thing: a cloud or downloaded model, with what this
    /// one can't do or what is needed.
    static func givesTheLine(_ reply: String) -> Bool {
        let text = reply.replacingOccurrences(of: "\u{2019}", with: "'")
        return matches(otherModel, text) && matches(cannot, text)
    }

    // MARK: - Words

    /// Whether each number in the turn is one a place in the manual is cited by.
    private static func everyNumberIsCited(_ turn: String) -> Bool {
        let numbers = CodeTokenizer.words(in: turn.lowercased()).filter(CodeTokenizer.isNumber)
        guard !numbers.isEmpty else { return false }
        let cited = citedNumber.numberOfMatches(in: turn, range: NSRange(turn.startIndex..., in: turn))
        return cited == numbers.count
    }

    private static let manualWords = regex(
        #"\b(?:manuals?|handbooks?|datasheets?|data sheets?|spec sheets?|specifications?|"#
        + #"installation (?:instructions|guide|manual))\b"#)

    private static let citedPlace = regex(
        #"\b(?:printed\s+)?page\s+(?:number\s+|no\.?\s*)?\d+\b|\b(?:section|chapter|paragraph)\s+\d+(?:\.\d+)*\b"#
        + #"|\b(?:item|clause)\s+\d+(?:\.\d+)+\b"#)

    /// A number straight after what it numbers in a manual ("manual 4.4.6", "page 55").
    private static let citedNumber = regex(
        #"\b(?:manuals?|handbook|page|section|chapter|paragraph|item|clause|figure|fig|table)\.?\s+"#
        + #"(?:number\s+|no\.?\s*)?\d+(?:[.,]\d+)*"#)

    /// Not a bare "instructions": "I can't provide instructions on how to set a timer" is an everyday
    /// refusal, not one about the manual. The field reply with that opening is caught by its "user
    /// manual" instead.
    private static let documents = #"(?:manuals?|documents?|handbooks?|datasheets?|spec sheets?|installation instructions)"#

    /// "I cannot access external manuals or documents", "I'm unable to read the service manual".
    private static let cannotReach = regex(
        #"\b(?:can't|cannot|can not|unable to|not able to)\s+(?:\w+\s+){0,2}?"#
        + #"(?:access|read|view|open|provide|retrieve|see|look up|check)\b[^.!?]*\b"# + documents + #"\b"#)

    /// "I don't have access to the manual".
    private static let noAccess = regex(
        #"\b(?:don't|do not|doesn't|does not)\s+have\s+access\s+to\b[^.!?]*\b"# + documents + #"\b"#)

    /// "refer to the manual directly", "refer to the user manual for the specific model".
    private static let sendsToManual = regex(
        #"\b(?:refer to|consult|check|see|look at|read)\s+(?:the|your|its|a)\s+(?:\w+\s+){0,2}?manual\b"#
        + #"|\buser(?:'s)? manual\b"#)

    private static let externalDevice = regex(#"\b(?:use|using)\s+an?\s+external\s+device\b"#)

    private static let otherModel = regex(#"\b(?:cloud|downloaded)\s+model\b"#)
    private static let cannot = regex(#"\b(?:can't|cannot|can not|unable|needs?|needed)\b"#)

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
