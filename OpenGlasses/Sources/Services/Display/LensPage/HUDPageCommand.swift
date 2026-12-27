import Foundation

/// The page view's words (Plan KV §3). Parsed the same strict way as the answer card's paging
/// words (`HUDAnswerVoiceCommand`): whole short utterances only, leading filler tolerated, and the
/// caller consults it only while a page view is on the glasses. Anything longer — "zoom in on the
/// wiring" — is an ordinary request, so "next" or "up" inside a sentence is never taken.
enum HUDPageCommand: Equatable {
    case zoomIn
    case zoomOut
    case wholePage
    case move(LensPageViewport.Step)
    case corner(LensPageViewport.Corner)
    case nextPage
    /// Plan KV P1b: "next diagram" — the page's next drawing.
    case nextDiagram
    /// "The bottom one", "the second diagram" — the drawing a position names.
    case diagram(PageFigurePosition)
    case back
    case close
    /// Reading mode (§1): "next" — the next page of the passage's words. Taken only while reading
    /// mode is up.
    case next
    /// "Show the page" — from reading mode to the picture.
    case showPage
    /// "Read it" — from the picture to reading mode.
    case readIt
    /// Plan MG §4: a zoom and a place in one utterance — "zoom in on the bottom right", "closer at
    /// the top": two rungs into that ninth of the page from the whole page (as its tile would), one
    /// more rung from a zoomed view.
    case zoomInto(LensPageViewport.Area)
    /// "Zoom into the table": the page's table area.
    case zoomIntoTable
    /// "Zoom in on the diagram": the page's drawing.
    case zoomIntoDiagram
    /// Plan MU §6: "close-up" — the highlighted part read closely (fit width with no highlight),
    /// as a press on the whole page does.
    case closeUp
    /// "Right half", "left half": that half of a close-up too wide for the lens.
    case half(LensPageCloseUp.Half)
    /// "Go to the bottom": the page at fit width, ending at its foot.
    case bottom
    /// "Rows", "show the rows": the page's table as rows.
    case rows
    /// "Show E7": that row of the page's table. The words after "show", as said; the page view
    /// takes it only when the page's table has a row by that name.
    case showRow(String)

    static func parse(_ text: String, language: String = SpeechLocaleResolver.current.identifier,
                      table: CommandPhrases = .shipped) -> HUDPageCommand? {
        func only<Command>(_ commands: CommandPhrases.Commands<Command>, in text: String) -> Command? {
            table.only(commands, in: text, language: language)
        }
        func named<Command>(in group: CommandPhrases.Group,
                            _ names: CommandPhrases.Commands<Command>) -> Command? {
            for heard in table.heard(group, language: language) {
                for name in heard.names(in: text) {
                    if let command = only(names, in: name) { return command }
                }
            }
            return nil
        }
        if let command = only(commands, in: text) { return command }
        if let position = named(in: .pageDiagramAt, positions) { return .diagram(position) }
        if let zoom = named(in: .pageZoomInto, places) { return zoom }
        // "Show menu" and "show my day" are the lens's other words, never a row's name.
        guard !elsewhere.contains(where: { group in
            table.heard(group, language: language).contains { $0.isOnly(text) }
        }) else { return nil }
        for heard in table.heard(.pageShowRow, language: language) {
            if let said = heard.names(in: text).first, let row = rowName(said, unspaced: heard.isUnspaced) {
                return .showRow(row)
            }
        }
        return nil
    }

    private static let commands: CommandPhrases.Commands<HUDPageCommand> = [
        (.pageZoomIn, .zoomIn),
        (.pageZoomOut, .zoomOut),
        (.pageWhole, .wholePage),
        (.pageUp, .move(.up)),
        (.pageDown, .move(.down)),
        (.pageLeft, .move(.left)),
        (.pageRight, .move(.right)),
        (.pageTopLeft, .corner(.topLeft)),
        (.pageTopRight, .corner(.topRight)),
        (.pageBottomLeft, .corner(.bottomLeft)),
        (.pageBottomRight, .corner(.bottomRight)),
        (.pageNextPage, .nextPage),
        (.pageNextDiagram, .nextDiagram),
        (.pageBack, .back),
        (.pageNext, .next),
        (.pageShow, .showPage),
        (.pageRead, .readIt),
        (.pageClose, .close),
        (.pageCloseUp, .closeUp),
        (.pageRightHalf, .half(.right)),
        (.pageLeftHalf, .half(.left)),
        (.pageBottom, .bottom),
        (.pageRows, .rows),
    ]

    /// Plan MG §4: "zoom in on the bottom right", "zoom into the table", "closer at the top". A zoom
    /// word, then one of these; the whole utterance, so "zoom in on the wiring" stays a request.
    private static let places: CommandPhrases.Commands<HUDPageCommand> = [
        (.placeTable, .zoomIntoTable),
        (.placeDiagram, .zoomIntoDiagram),
        (.placeTopLeft, .zoomInto(.topLeft)),
        (.placeTop, .zoomInto(.top)),
        (.placeTopRight, .zoomInto(.topRight)),
        (.placeLeft, .zoomInto(.left)),
        (.placeMiddle, .zoomInto(.centre)),
        (.placeRight, .zoomInto(.right)),
        (.placeBottomLeft, .zoomInto(.bottomLeft)),
        (.placeBottom, .zoomInto(.bottom)),
        (.placeBottomRight, .zoomInto(.bottomRight)),
    ]

    /// "The bottom one", "the second drawing", "the one on the left". The noun (or "one") is part of
    /// the phrase, so a bare "left" stays a move and "top left" a corner.
    private static let positions: CommandPhrases.Commands<PageFigurePosition> = [
        (.positionTop, .top),
        (.positionBottom, .bottom),
        (.positionLeft, .left),
        (.positionRight, .right),
        (.positionFirst, .first),
        (.positionSecond, .second),
        (.positionThird, .third),
        (.positionLast, .last),
    ]

    private static let elsewhere: [CommandPhrases.Group] = [
        .menuOpen, .showToday, .briefing, .showAnswerAgain, .readEarlier, .readLatest, .readSayAgain,
    ]

    /// "Show E7", "show row E7", "show me E7": two words at most, and never "the …" (that is a
    /// request), so "show me the wiring diagram" stays one. The page view takes it only when its table
    /// has a row by that name.
    private static func rowName(_ said: String, unspaced: Bool) -> String? {
        let words = said.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted)
            .joined()
            .split(separator: " ").map(String.init)
        let name = words.joined(separator: " ")
        guard let first = words.first, words.count <= 2, !unspaced || name.count <= maximumRowNameCharacters,
              !notRowNames.contains(first), !words.contains(where: notRowWords.contains) else { return nil }
        return name
    }

    /// Two words, in a script without spaces.
    private static let maximumRowNameCharacters = 10

    /// A row name never starts with one of these.
    private static let notRowNames: Set<String> = [
        "the", "a", "an", "it", "that", "this", "page", "picture", "text", "more", "everything",
        "my", "me", "us", "all", "row", "menu", "briefing", "today", "answer", "conversation",
    ]
    /// Nor holds one of these anywhere ("show it again", "show me again").
    private static let notRowWords: Set<String> = ["again", "menu", "briefing", "today"]
}
