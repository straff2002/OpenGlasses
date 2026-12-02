import Foundation

/// "Show page 61" on Apple's on-device model, opened in code. Pure.
///
/// With Field Assist on, this model is offered no page tool: `manual_figure` doesn't fit its
/// window beside the job's tools (`AppleOnDeviceToolSet`). On the field report of 2026-12-02 (build
/// 808), offline on a job, "show page 61" landed on a model with nothing to call, and it saved an
/// invented reading instead. A page, figure or table asked for by number is one exact call, so the
/// app makes it before the model runs, as the downloaded models' router does for a cited source
/// (`LocalTurnRouter.shownSource`), and says what the tool did in its own words.
///
/// **Precision over recall**: only a turn that asks to see something, with no question mark,
/// exactly one number, for one page, figure or table, and nothing else asked for or deferred. "Show
/// that figure again" is the one request without a number. Anything else is the model's, as before.
///
/// Known limit: when the tool asks a question back ("which manual?"), the answer on the next turn
/// is not routed unless it is itself a page request. The technician can say "show page 61 of the
/// service manual", which the tool reads the book from. English only.
enum ApplePageRoute {

    /// The `manual_figure` arguments for a turn that asks to see one page, figure or table by
    /// number, else nil. `page` is an integer, `printed_page` and `figure` strings, `again` a
    /// boolean, as the tool's schema has them. No `document`: the tool reads the book from the
    /// technician's own words.
    static func arguments(for turn: String) -> [String: Any]? {
        let text = turn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("?"),
              ManualTurnClassifier.classify(text) == .showMe || TechnicianRequest.asksToSee(text) else { return nil }
        let words = LocalTurnRouter.normalised(text).split(separator: " ").map(String.init)
        guard !LocalTurnRouter.defers(words, text: text),
              !words.contains(where: { LocalTurnRouter.otherRequests.contains($0) && !seeWords.contains($0) })
        else { return nil }

        let numbers = CodeTokenizer.words(in: text.lowercased()).filter(CodeTokenizer.isNumber)
        if numbers.isEmpty {
            guard words.contains("again"), words.contains(where: againNouns.contains) else { return nil }
            return ["again": true]
        }
        guard numbers.count == 1 else { return nil }
        let places = place.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard places.count == 1, let match = places.first,
              let nounRange = Range(match.range(at: 1), in: text),
              let numberRange = Range(match.range(at: 2), in: text) else { return nil }
        let number = String(text[numberRange])
        guard number == numbers[0] else { return nil }

        if let printed = ManualFigureTool.printedPage(in: text) {
            return printed == number ? ["printed_page": printed] : nil
        }
        switch text[nounRange].lowercased() {
        case "page":
            guard let page = Int(number) else { return nil }
            return ["page": page]
        case "table": return ["figure": "Table \(number)"]
        default: return ["figure": "Figure \(number)"]
        }
    }

    /// What the wearer hears for the tool's result, which is written for a model. A page that
    /// opened is said as where it is; a question the tool asks is said without what it tells the
    /// model to do; anything else keeps only its sentences that speak to nobody but the wearer.
    static func spoken(result: String) -> String {
        let text = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("Error") else { return couldNotOpen }
        if let opened = openedLine(text) { return opened }

        var said = text
        for (written, heard) in rewrites { said = said.replacingOccurrences(of: written, with: heard) }
        let kept = LocalClaimStreamGate.sentences(in: said)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { sentence in
                !sentence.isEmpty && !modelDirected.contains { sentence.localizedCaseInsensitiveContains($0) }
            }
        return kept.isEmpty ? couldNotOpen : kept.joined(separator: " ")
    }

    /// Said when nothing in the result is for the wearer.
    static let couldNotOpen = "The page couldn't be opened on this phone's built-in model."

    // MARK: - A page that opened

    /// "Showing Figure 58 on the technician's phone. Source: …" (`ManualFigureTool.show`), with the
    /// page line a page asked for by number adds (`ManualFigureTool.openedPageLine`).
    private static func openedLine(_ text: String) -> String? {
        guard let match = shown.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let openingRange = Range(match.range(at: 1), in: text),
              let nameRange = Range(match.range(at: 2), in: text) else { return nil }
        let name = String(text[nameRange])
        if text.contains("imported as text, so there is no page to show") {
            return capitalised(name) + " is cited, but that manual was imported as text, so there's no page to show. "
                + "Import the PDF to see it."
        }
        if text[openingRange] == "Back to" { return "Back to \(name) on your phone." }
        var lines = [capitalised(name) + " is on your phone."]
        if let page = pageLine.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let physical = Range(page.range(at: 1), in: text),
           let book = Range(page.range(at: 3), in: text) {
            let printed = Range(page.range(at: 2), in: text).map { ", printed page \(text[$0])," } ?? ""
            lines.append("PDF page \(text[physical])\(printed) of \(text[book]).")
        }
        return lines.joined(separator: " ")
    }

    private static func capitalised(_ text: String) -> String {
        String(text.prefix(1)).uppercased() + String(text.dropFirst())
    }

    private static let shown = regex(#"^(Showing|Back to|Photographed manual:) (.+?) on the technician's phone\."#)

    private static let pageLine = regex(
        #"Opened PDF page (\d+) \((?:printed page (.+?)|the app knows no printed page number for it)\) of (.+?)\. "#
        + #"Say this page"#)

    // MARK: - Words

    /// Verbs of seeing that `LocalTurnRouter.otherRequests` lists as other requests.
    private static let seeWords: Set<String> = ["show", "look"]

    /// What "again" may bring back.
    private static let againNouns: Set<String> = [
        "page", "figure", "fig", "table", "diagram", "drawing", "schematic", "chart",
    ]

    /// "page 61", "printed page 57", "figure 58", "fig. 58", "table 16".
    private static let place = regex(#"\b(page|figure|fig|table)\.?\s+(?:number\s+|no\.?\s*)?(\d+)\b"#,
                                     options: [.caseInsensitive])

    /// The tool's sentences to the model, as the wearer hears them.
    private static let rewrites: [(String, String)] = [
        ("Ask the technician for the PDF page, or a figure or table number.",
         "Say the PDF page, or a figure or table number."),
        (", or search the manuals with manual_lookup.", "."),
        ("Ask the technician which, then call again with 'document'.",
         "Say it again with the manual's name, as in \"of the service manual\"."),
    ]

    /// Words only a sentence for the model carries.
    private static let modelDirected = [
        "technician", "model", "manual_lookup", "table_lookup", "show_source", "your next turn", "you asked",
        "you cited", "Do not say", "Say only", "call again",
    ]

    private static func regex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: options)
    }
}
