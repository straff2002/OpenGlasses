import Foundation

/// Maps a spoken phrase to a HUD task action (Display Phase 3 / Plan X). These are
/// common words, so the match is deliberately **strict** — only tight whole-phrase
/// matches fire, and the caller (`HUDRouter`) only consults this while a Now/Next card
/// is actually on the glasses. A leading filler ("ok", "hey", …) is tolerated.
/// The words are `CommandPhrases`', in the recogniser's language or in English, as every lens
/// command's are.
enum HUDVoiceCommand: Equatable {
    case complete   // "done" / "next" / "complete" / "finished"
    case skip       // "skip"
    case back       // "back" / "previous"
    case briefing   // "what's new" / "catch me up" / "what's ready" (Plan BZ digest glance; Plan KT cards)

    static func parse(_ text: String, language: String = SpeechLocaleResolver.current.identifier,
                      table: CommandPhrases = .shipped) -> HUDVoiceCommand? {
        table.only(commands, in: text, language: language)
    }

    private static let commands: CommandPhrases.Commands<HUDVoiceCommand> = [
        (.taskDone, .complete), (.taskSkip, .skip), (.taskBack, .back), (.briefing, .briefing),
    ]
}

/// The answer card's paging words (Plan KP §3, "Other input"). A separate parse from
/// `HUDVoiceCommand`: `HUDRouter` consults it only while the frame on the glasses is an answer
/// card, so "next" keeps meaning "step done" on a task card. Whole short utterances only — the
/// same strict, filler-tolerant matching — so "next" inside a sentence is never taken.
/// "Repeat", "save that" and "send that" are not here: they stay ordinary requests.
enum HUDAnswerVoiceCommand: Equatable {
    case next   // "next" / "next page"
    case back   // "back" / "previous"
    case close  // "close" / "clear" / "hide that" / "put it away"

    static func parse(_ text: String, language: String = SpeechLocaleResolver.current.identifier,
                      table: CommandPhrases = .shipped) -> HUDAnswerVoiceCommand? {
        table.only(commands, in: text, language: language)
    }

    private static let commands: CommandPhrases.Commands<HUDAnswerVoiceCommand> = [
        (.answerNext, .next), (.answerBack, .back), (.answerClose, .close),
    ]
}

/// The words that bring the last answer back to the lens (Plan MG §7): after the glasses' Back
/// gesture, the card's lifetime or **Close**, "show that again" puts the card up again, on the page
/// the wearer was reading. Consulted anywhere, not only while a card is up — that is the point —
/// so the match is the strictest of the lens's words: the whole utterance, a leading filler and a
/// trailing "please" only. "Show me the page" stays the page view's, "repeat" stays a request to
/// say it again, and "show that again on the phone" is a sentence for the model.
///
/// Spoken words only: text typed on the phone never reaches the lens's voice commands, so a typed
/// "show that again" is a message to the assistant like any other.
enum HUDReopenCommand {
    static func matches(_ text: String, language: String = SpeechLocaleResolver.current.identifier,
                        table: CommandPhrases = .shipped) -> Bool {
        table.heard(.showAnswerAgain, language: language).contains { $0.isOnly(text) }
    }
}

/// The reading view's words (Plan MG §2): "earlier" or "previous answer" opens the turn before the
/// one at the top, "latest" goes back to the newest, and "say that again" says the top answer
/// again. Consulted only while an answer is on the lens, and only whole utterances, with a leading
/// filler and a trailing "please" allowed, so "what was the earlier reading" goes to the model.
/// "Show the conversation" is `HUDReopenCommand`'s, which brings the view back; none of these is a
/// page, paging, task or reopen word, and a test keeps it that way.
///
/// Spoken words only: text typed on the phone never reaches the lens's voice commands.
enum HUDReadingCommand: Equatable {
    case earlier
    case latest
    case sayAgain

    static func parse(_ text: String, language: String = SpeechLocaleResolver.current.identifier,
                      table: CommandPhrases = .shipped) -> HUDReadingCommand? {
        table.only(commands, in: text, language: language)
    }

    private static let commands: CommandPhrases.Commands<HUDReadingCommand> = [
        (.readEarlier, .earlier), (.readLatest, .latest), (.readSayAgain, .sayAgain),
    ]
}
