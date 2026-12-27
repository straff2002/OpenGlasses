import Foundation

/// The lens's commands (Plan OV): what drives a card, a page, the teleprompter or the menu while it is
/// on the glasses.
///
/// Each is listened for only while its own view is up, so one word can mean a different thing in each:
/// "next" is the step done on a task card and the next line on the teleprompter. English is written
/// out command by command. Every other language writes a word once, in its sheet, and
/// `lensRecipe` says which commands it is part of.
extension CommandPhrases {

    /// The view a command belongs to. Two commands may share a phrase only in different views.
    enum LensView: String, CaseIterable, Sendable {
        case task, answer, cards, teleprompter, clip, menu, page
        /// Not commands: what can be named in the gap of "zoom in on …" and "the … diagram".
        case places, positions
        /// Listened for whatever is on the lens, so no other command may have the phrase.
        case anywhere
    }

    /// The words a sheet gives for the lens (`docs/plans/OV-phrase-sheets/lens/commands.json` says
    /// what each one is).
    enum LensWord: String, CaseIterable, Sendable {
        case next, nextPage, nextLine, nextCard, done, skip, back, previousPage, previousLine
        case previousCard, previousStep, briefing, close, hide, clear, closePage, exit, showAnswerAgain
        case earlierAnswer, latestAnswer, sayAgain, openMenu, showToday, stop, stopVideo
        case stopTeleprompter, dismiss, later, notUseful, readMessage, sendOnPhone, pause, resume
        case restart, faster, slower, zoomIn, zoomOut, wholePage, up, down, left, right, topLeft
        case topRight, bottomLeft, bottomRight, nextDiagram, showPage, readPage, closeUp, rightHalf
        case leftHalf, goToBottom, rows, showRow, zoomInto, diagramAt, placeTable, placeDiagram
        case placeTop, placeLeft, placeMiddle, placeRight, placeBottom, placeTopLeft, placeTopRight
        case placeBottomLeft, placeBottomRight, positionTop, positionBottom, positionLeft, positionRight
        case positionFirst, positionSecond, positionThird, positionLast
    }

    /// The commands each word is part of.
    static let lensRecipe: [Group: [LensWord]] = [
        .taskDone: [.next, .done],
        .taskSkip: [.skip],
        .taskBack: [.back, .previousStep],
        .answerNext: [.next, .nextPage],
        .answerBack: [.back, .previousPage],
        .answerClose: [.close, .clear, .hide],
        .cardNext: [.next, .nextPage],
        .cardSkip: [.nextCard, .skip],
        .cardBack: [.back, .previousCard],
        .cardLater: [.later],
        .cardNotUseful: [.notUseful],
        .cardDismiss: [.dismiss],
        .cardClose: [.close, .clear],
        .cardRead: [.readMessage],
        .cardSendOnPhone: [.sendOnPhone],
        .prompterNext: [.next, .nextLine],
        .prompterBack: [.back, .previousLine],
        .prompterPause: [.pause],
        .prompterResume: [.resume],
        .prompterRestart: [.restart],
        .prompterStop: [.stop, .stopTeleprompter, .close],
        .prompterFaster: [.faster],
        .prompterSlower: [.slower],
        .clipStop: [.stop, .stopVideo, .close, .back],
        .menuBack: [.back],
        .menuClose: [.close, .exit],
        .pageZoomIn: [.zoomIn],
        .pageZoomOut: [.zoomOut],
        .pageWhole: [.wholePage],
        .pageUp: [.up],
        .pageDown: [.down],
        .pageLeft: [.left],
        .pageRight: [.right],
        .pageTopLeft: [.topLeft],
        .pageTopRight: [.topRight],
        .pageBottomLeft: [.bottomLeft],
        .pageBottomRight: [.bottomRight],
        .pageNext: [.next],
        .pageNextPage: [.nextPage],
        .pageNextDiagram: [.nextDiagram],
        .pageBack: [.back],
        .pageShow: [.showPage],
        .pageRead: [.readPage],
        .pageClose: [.close, .closePage, .hide],
        .pageCloseUp: [.closeUp],
        .pageRightHalf: [.rightHalf],
        .pageLeftHalf: [.leftHalf],
        .pageBottom: [.goToBottom],
        .pageRows: [.rows],
        .pageShowRow: [.showRow],
        .pageZoomInto: [.zoomInto],
        .pageDiagramAt: [.diagramAt],
        .placeTable: [.placeTable],
        .placeDiagram: [.placeDiagram],
        .placeTopLeft: [.topLeft, .placeTopLeft],
        .placeTop: [.placeTop],
        .placeTopRight: [.topRight, .placeTopRight],
        .placeLeft: [.placeLeft],
        .placeMiddle: [.placeMiddle],
        .placeRight: [.placeRight],
        .placeBottomLeft: [.bottomLeft, .placeBottomLeft],
        .placeBottom: [.placeBottom],
        .placeBottomRight: [.bottomRight, .placeBottomRight],
        .positionTop: [.positionTop],
        .positionBottom: [.positionBottom],
        .positionLeft: [.positionLeft],
        .positionRight: [.positionRight],
        .positionFirst: [.positionFirst],
        .positionSecond: [.positionSecond],
        .positionThird: [.positionThird],
        .positionLast: [.positionLast],
        .menuOpen: [.openMenu],
        .showToday: [.showToday],
        .briefing: [.briefing],
        .showAnswerAgain: [.showAnswerAgain],
        .readEarlier: [.earlierAnswer],
        .readLatest: [.latestAnswer],
        .readSayAgain: [.sayAgain],
    ]

    /// The groups whose phrases have a gap for something that takes an article: "the table".
    private static let lensTakesArticles: Set<Group> = [.pageZoomInto, .pageDiagramAt]

    /// One language's lens commands, from its words.
    static func lens(_ words: [LensWord: [String]], articles: [String]) -> [Group: PhraseSet] {
        lensRecipe.reduce(into: [:]) { groups, command in
            groups[command.key] = PhraseSet(
                phrases: command.value.flatMap { words[$0] ?? [] },
                articles: lensTakesArticles.contains(command.key) ? articles : [])
        }
    }

    // MARK: - English

    /// What the lens allowed before a command, which was never "so".
    private static let englishLensBefore = ["ok", "okay", "hey", "please", "uh", "um", "yeah", "yep", "now"]

    /// `trailingPlease` and `fillers` are what each command allowed before the table held it.
    private static func englishLens(_ phrases: [String], fillers: Bool = true, trailingPlease: Bool = false,
                                    articles: [String] = []) -> PhraseSet {
        PhraseSet(phrases: phrases, articles: articles, wordsBefore: fillers ? englishLensBefore : [],
                  wordsAfter: trailingPlease ? nil : [])
    }

    static let englishLensGroups: [Group: PhraseSet] = [
        .taskDone: englishLens([
            "done", "next", "complete", "completed", "finish", "finished", "next step", "mark done",
            "mark complete", "done with this", "next one",
        ]),
        .taskSkip: englishLens(["skip", "skip this", "skip step", "skip this step"]),
        .taskBack: englishLens(["back", "go back", "previous", "previous step", "step back"]),
        .answerNext: englishLens(["next", "next page"]),
        .answerBack: englishLens(["back", "go back", "previous", "previous page"]),
        .answerClose: englishLens([
            "close", "clear", "close that", "clear that", "close it", "dismiss", "hide that", "hide it",
            "put it away", "put that away",
        ]),
        .cardNext: englishLens(["next", "next page"], trailingPlease: true),
        .cardSkip: englishLens([
            "next card", "skip", "skip it", "skip this", "next one",
        ], trailingPlease: true),
        .cardBack: englishLens([
            "back", "go back", "previous", "previous card", "last card",
        ], trailingPlease: true),
        .cardLater: englishLens(["later", "not now", "remind me later"], trailingPlease: true),
        .cardNotUseful: englishLens([
            "not useful", "that's not useful", "thats not useful", "that is not useful", "not helpful",
        ], trailingPlease: true),
        .cardDismiss: englishLens(["dismiss", "dismiss it", "dismiss that"], trailingPlease: true),
        .cardClose: englishLens(["close", "close it", "close that", "clear", "done"], trailingPlease: true),
        .cardRead: englishLens([
            "read it", "read it out", "read it to me", "read the message", "read me the message",
        ], trailingPlease: true),
        .cardSendOnPhone: englishLens([
            "send it on my phone", "send it on the phone", "send on my phone", "send on phone",
            "send it on phone", "put it on my phone", "send it from my phone",
        ], trailingPlease: true),
        .prompterNext: englishLens(["next", "next line", "forward", "skip", "skip line", "next one"]),
        .prompterBack: englishLens([
            "back", "go back", "previous", "previous line", "step back", "last line",
        ]),
        .prompterPause: englishLens(["pause", "hold", "hold on", "wait", "pause teleprompter"]),
        .prompterResume: englishLens(["resume", "go on", "keep going", "play", "continue", "carry on"]),
        .prompterRestart: englishLens([
            "restart", "start over", "from the top", "back to the top", "beginning", "from the start",
        ]),
        .prompterStop: englishLens([
            "stop", "stop teleprompter", "close teleprompter", "end teleprompter", "exit teleprompter",
            "close", "exit",
        ]),
        .prompterFaster: englishLens(["faster", "go faster", "speed up", "quicker", "speed it up"]),
        .prompterSlower: englishLens(["slower", "go slower", "slow down", "slow it down", "too fast"]),
        .clipStop: englishLens([
            "stop", "stop video", "stop the video", "stop clip", "stop the clip", "close", "back", "done",
        ], fillers: false),
        .menuBack: englishLens(["back", "go back"], fillers: false),
        .menuClose: englishLens(["close", "exit", "dismiss", "cancel"], fillers: false),
        .pageZoomIn: englishLens(["zoom in", "closer", "zoom closer", "get closer"], trailingPlease: true),
        .pageZoomOut: englishLens(["zoom out", "further out", "farther out"], trailingPlease: true),
        .pageWhole: englishLens([
            "whole page", "the whole page", "show the whole page", "show whole page", "full page",
        ], trailingPlease: true),
        .pageUp: englishLens(["up", "move up", "go up"], trailingPlease: true),
        .pageDown: englishLens(["down", "move down", "go down"], trailingPlease: true),
        .pageLeft: englishLens(["left", "move left", "go left"], trailingPlease: true),
        .pageRight: englishLens(["right", "move right", "go right"], trailingPlease: true),
        .pageTopLeft: englishLens(["top left", "the top left", "top left corner"], trailingPlease: true),
        .pageTopRight: englishLens([
            "top right", "the top right", "top right corner",
        ], trailingPlease: true),
        .pageBottomLeft: englishLens([
            "bottom left", "the bottom left", "bottom left corner",
        ], trailingPlease: true),
        .pageBottomRight: englishLens([
            "bottom right", "the bottom right", "bottom right corner",
        ], trailingPlease: true),
        .pageNext: englishLens(["next"], trailingPlease: true),
        .pageNextPage: englishLens(["next page", "the next page"], trailingPlease: true),
        .pageNextDiagram: englishLens([
            "next diagram", "the next diagram", "next drawing", "the next drawing", "next figure",
            "the next figure", "other diagram", "the other diagram", "another diagram",
        ], trailingPlease: true),
        .pageBack: englishLens(["back", "go back", "previous"], trailingPlease: true),
        .pageShow: englishLens([
            "show the page", "show page", "show me the page", "the page", "page", "picture",
            "show the picture", "show me the picture",
        ], trailingPlease: true),
        .pageRead: englishLens([
            "read it", "read", "read that", "read the text", "show the text", "the text", "text",
        ], trailingPlease: true),
        .pageClose: englishLens([
            "close", "close the page", "close page", "close it", "close that", "hide that", "hide it",
            "put it away", "put that away",
        ], trailingPlease: true),
        .pageCloseUp: englishLens([
            "close up", "closeup", "a close up", "the close up", "show the close up",
            "show me the close up", "closer look", "a closer look", "take a closer look",
            "read it closely", "read it close up",
        ], trailingPlease: true),
        .pageRightHalf: englishLens([
            "right half", "the right half", "show the right half", "right hand side",
            "the right hand side", "go to the right half",
        ], trailingPlease: true),
        .pageLeftHalf: englishLens([
            "left half", "the left half", "show the left half", "left hand side", "the left hand side",
            "go to the left half",
        ], trailingPlease: true),
        .pageBottom: englishLens([
            "go to the bottom", "to the bottom", "the bottom", "bottom of the page",
            "the bottom of the page", "go to the bottom of the page", "scroll to the bottom",
            "show the bottom", "show the bottom of the page",
        ], trailingPlease: true),
        .pageRows: englishLens([
            "rows", "the rows", "show the rows", "show me the rows", "show rows", "table rows",
            "the table rows", "read the rows", "read the table", "show the table as rows",
        ], trailingPlease: true),
        .pageShowRow: englishLens([
            "show …", "show me …", "show row …", "show me row …",
        ], trailingPlease: true),
        .pageZoomInto: englishLens([
            "zoom in on …", "zoom into …", "zoom in to …", "zoom in at …", "closer at …", "closer on …",
            "closer to …", "get closer to …", "get closer at …", "go closer to …",
        ], trailingPlease: true, articles: ["the"]),
        .pageDiagramAt: englishLens([
            "… one", "… diagram", "… drawing", "… figure", "one at the …", "one on the …",
            "the one at the …", "the one on the …",
        ], trailingPlease: true, articles: ["the"]),
        .placeTable: englishLens(["table"], fillers: false),
        .placeDiagram: englishLens(["diagram", "drawing", "figure"], fillers: false),
        .placeTopLeft: englishLens(["top left", "top left corner"], fillers: false),
        .placeTop: englishLens(["top", "top middle"], fillers: false),
        .placeTopRight: englishLens(["top right", "top right corner"], fillers: false),
        .placeLeft: englishLens(["left", "left side"], fillers: false),
        .placeMiddle: englishLens(["middle", "centre", "center"], fillers: false),
        .placeRight: englishLens(["right", "right side"], fillers: false),
        .placeBottomLeft: englishLens(["bottom left", "bottom left corner"], fillers: false),
        .placeBottom: englishLens(["bottom", "bottom middle"], fillers: false),
        .placeBottomRight: englishLens(["bottom right", "bottom right corner"], fillers: false),
        .positionTop: englishLens(["top", "upper", "uppermost", "topmost"], fillers: false),
        .positionBottom: englishLens(["bottom", "lower", "lowest", "bottommost"], fillers: false),
        .positionLeft: englishLens(["left", "leftmost", "lefthand", "left hand"], fillers: false),
        .positionRight: englishLens(["right", "rightmost", "righthand", "right hand"], fillers: false),
        .positionFirst: englishLens(["first", "1st"], fillers: false),
        .positionSecond: englishLens(["second", "2nd"], fillers: false),
        .positionThird: englishLens(["third", "3rd"], fillers: false),
        .positionLast: englishLens(["last"], fillers: false),
        .menuOpen: englishLens([
            "menu", "show menu", "open menu", "open the menu", "hud menu",
        ], fillers: false),
        .showToday: englishLens([
            "show my day", "show me my day", "show today", "show me today",
        ], fillers: false),
        .briefing: englishLens([
            "what's new", "whats new", "what is new", "catch me up", "briefing", "my briefing",
            "anything for me", "anything new", "show briefing", "what's ready", "whats ready",
            "what is ready", "what's next", "whats next", "what is next", "anything ready",
        ]),
        .showAnswerAgain: englishLens([
            "show that again", "show it again", "show me that again", "show me it again", "show me again",
            "show the answer", "show the answer again", "show me the answer", "show me the answer again",
            "show the last answer", "show me the last answer", "back to the answer",
            "go back to the answer", "show the conversation", "show me the conversation", "bring it back",
            "bring that back", "bring the answer back",
        ], trailingPlease: true),
        .readEarlier: englishLens([
            "earlier", "earlier answer", "the earlier answer", "previous answer", "the previous answer",
            "show the previous answer", "show me the previous answer", "go to the previous answer",
            "the answer before", "answer before that",
        ], trailingPlease: true),
        .readLatest: englishLens([
            "latest", "the latest", "latest answer", "the latest answer", "show the latest answer",
            "show me the latest answer", "back to the latest", "back to the latest answer", "newest",
            "the newest answer",
        ], trailingPlease: true),
        .readSayAgain: englishLens(["say that again", "say it again", "say again"], trailingPlease: true),
    ]
}

extension CommandPhrases.Group {
    // A Now/Next task card. "Next" there is the step done.
    static let taskDone = Self(name: "task-done", tier: .feature, view: .task)
    static let taskSkip = Self(name: "task-skip", tier: .feature, view: .task)
    static let taskBack = Self(name: "task-back", tier: .feature, view: .task)

    // An answer card.
    static let answerNext = Self(name: "answer-next", tier: .feature, view: .answer)
    static let answerBack = Self(name: "answer-back", tier: .feature, view: .answer)
    static let answerClose = Self(name: "answer-close", tier: .feature, view: .answer)

    // The day's cards.
    static let cardNext = Self(name: "card-next", tier: .feature, view: .cards)
    static let cardSkip = Self(name: "card-skip", tier: .feature, view: .cards)
    static let cardBack = Self(name: "card-back", tier: .feature, view: .cards)
    static let cardLater = Self(name: "card-later", tier: .feature, view: .cards)
    static let cardNotUseful = Self(name: "card-not-useful", tier: .feature, view: .cards)
    static let cardDismiss = Self(name: "card-dismiss", tier: .feature, view: .cards)
    static let cardClose = Self(name: "card-close", tier: .feature, view: .cards)
    static let cardRead = Self(name: "card-read", tier: .feature, view: .cards)
    static let cardSendOnPhone = Self(name: "card-send-on-phone", tier: .feature, view: .cards)

    // The teleprompter.
    static let prompterNext = Self(name: "prompter-next", tier: .feature, view: .teleprompter)
    static let prompterBack = Self(name: "prompter-back", tier: .feature, view: .teleprompter)
    static let prompterPause = Self(name: "prompter-pause", tier: .feature, view: .teleprompter)
    static let prompterResume = Self(name: "prompter-resume", tier: .feature, view: .teleprompter)
    static let prompterRestart = Self(name: "prompter-restart", tier: .feature, view: .teleprompter)
    static let prompterStop = Self(name: "prompter-stop", tier: .feature, view: .teleprompter)
    static let prompterFaster = Self(name: "prompter-faster", tier: .feature, view: .teleprompter)
    static let prompterSlower = Self(name: "prompter-slower", tier: .feature, view: .teleprompter)

    // A step's clip, while it plays.
    static let clipStop = Self(name: "clip-stop", tier: .feature, view: .clip)

    // The menu.
    static let menuBack = Self(name: "menu-back", tier: .feature, view: .menu)
    static let menuClose = Self(name: "menu-close", tier: .feature, view: .menu)

    // A page of a manual.
    static let pageZoomIn = Self(name: "page-zoom-in", tier: .feature, view: .page)
    static let pageZoomOut = Self(name: "page-zoom-out", tier: .feature, view: .page)
    static let pageWhole = Self(name: "page-whole", tier: .feature, view: .page)
    static let pageUp = Self(name: "page-up", tier: .feature, view: .page)
    static let pageDown = Self(name: "page-down", tier: .feature, view: .page)
    static let pageLeft = Self(name: "page-left", tier: .feature, view: .page)
    static let pageRight = Self(name: "page-right", tier: .feature, view: .page)
    static let pageTopLeft = Self(name: "page-top-left", tier: .feature, view: .page)
    static let pageTopRight = Self(name: "page-top-right", tier: .feature, view: .page)
    static let pageBottomLeft = Self(name: "page-bottom-left", tier: .feature, view: .page)
    static let pageBottomRight = Self(name: "page-bottom-right", tier: .feature, view: .page)
    static let pageNext = Self(name: "page-next", tier: .feature, view: .page)
    static let pageNextPage = Self(name: "page-next-page", tier: .feature, view: .page)
    static let pageNextDiagram = Self(name: "page-next-diagram", tier: .feature, view: .page)
    static let pageBack = Self(name: "page-back", tier: .feature, view: .page)
    static let pageShow = Self(name: "page-show", tier: .feature, view: .page)
    static let pageRead = Self(name: "page-read", tier: .feature, view: .page)
    static let pageClose = Self(name: "page-close", tier: .feature, view: .page)
    static let pageCloseUp = Self(name: "page-close-up", tier: .feature, view: .page)
    static let pageRightHalf = Self(name: "page-right-half", tier: .feature, view: .page)
    static let pageLeftHalf = Self(name: "page-left-half", tier: .feature, view: .page)
    static let pageBottom = Self(name: "page-bottom", tier: .feature, view: .page)
    static let pageRows = Self(name: "page-rows", tier: .feature, view: .page)
    static let pageShowRow = Self(name: "page-show-row", tier: .feature, view: .page)
    static let pageZoomInto = Self(name: "page-zoom-into", tier: .feature, view: .page)
    static let pageDiagramAt = Self(name: "page-diagram-at", tier: .feature, view: .page)

    // The places "zoom in on …" can name.
    static let placeTable = Self(name: "place-table", tier: .feature, view: .places)
    static let placeDiagram = Self(name: "place-diagram", tier: .feature, view: .places)
    static let placeTopLeft = Self(name: "place-top-left", tier: .feature, view: .places)
    static let placeTop = Self(name: "place-top", tier: .feature, view: .places)
    static let placeTopRight = Self(name: "place-top-right", tier: .feature, view: .places)
    static let placeLeft = Self(name: "place-left", tier: .feature, view: .places)
    static let placeMiddle = Self(name: "place-middle", tier: .feature, view: .places)
    static let placeRight = Self(name: "place-right", tier: .feature, view: .places)
    static let placeBottomLeft = Self(name: "place-bottom-left", tier: .feature, view: .places)
    static let placeBottom = Self(name: "place-bottom", tier: .feature, view: .places)
    static let placeBottomRight = Self(name: "place-bottom-right", tier: .feature, view: .places)

    // The positions "the … diagram" can name.
    static let positionTop = Self(name: "position-top", tier: .feature, view: .positions)
    static let positionBottom = Self(name: "position-bottom", tier: .feature, view: .positions)
    static let positionLeft = Self(name: "position-left", tier: .feature, view: .positions)
    static let positionRight = Self(name: "position-right", tier: .feature, view: .positions)
    static let positionFirst = Self(name: "position-first", tier: .feature, view: .positions)
    static let positionSecond = Self(name: "position-second", tier: .feature, view: .positions)
    static let positionThird = Self(name: "position-third", tier: .feature, view: .positions)
    static let positionLast = Self(name: "position-last", tier: .feature, view: .positions)

    // Listened for whatever is on the lens.
    static let menuOpen = Self(name: "menu-open", tier: .feature, view: .anywhere)
    static let showToday = Self(name: "show-today", tier: .feature, view: .anywhere)
    static let briefing = Self(name: "briefing", tier: .feature, view: .anywhere)
    static let showAnswerAgain = Self(name: "show-answer-again", tier: .feature, view: .anywhere)
    static let readEarlier = Self(name: "read-earlier", tier: .feature, view: .anywhere)
    static let readLatest = Self(name: "read-latest", tier: .feature, view: .anywhere)
    static let readSayAgain = Self(name: "read-say-again", tier: .feature, view: .anywhere)
}
