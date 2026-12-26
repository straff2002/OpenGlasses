import Foundation

/// Maps a spoken phrase to a teleprompter control action. Like `HUDVoiceCommand`, the
/// match is deliberately **strict** — only a tight whole-phrase match fires, so a control
/// word that merely appears *inside* a sentence the reader is speaking ("…we move faster
/// than before…") never triggers. A leading filler ("ok", "hey", …) is tolerated.
///
/// Pure and side-effect-free, so it's fully unit-tested without audio or hardware.
enum TeleprompterCommand: Equatable {
    case next       // advance one line
    case back       // go back one line
    case pause      // hold the auto-pacing
    case resume     // resume after a pause
    case restart    // jump back to the top
    case stop       // end the teleprompter session
    case faster     // nudge the pace up
    case slower     // nudge the pace down

    static func parse(_ text: String, language: String = SpeechLocaleResolver.current.identifier,
                      table: CommandPhrases = .shipped) -> TeleprompterCommand? {
        table.only(commands, in: text, language: language)
    }

    private static let commands: CommandPhrases.Commands<TeleprompterCommand> = [
        (.prompterNext, .next), (.prompterBack, .back), (.prompterPause, .pause), (.prompterResume, .resume),
        (.prompterRestart, .restart), (.prompterStop, .stop), (.prompterFaster, .faster), (.prompterSlower, .slower),
    ]
}
