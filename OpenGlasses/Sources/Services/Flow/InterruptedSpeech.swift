import Foundation

/// What the wearer says when they talk over a reply, from the first words heard to the end of the
/// sentence.
///
/// The reply stops at the first two words (`BargeInPolicy`). Those two words used to be sent as the
/// whole question, and the rest of the sentence was not heard at all: "show me" went to the model
/// and "the wiring diagram" went nowhere. Now the listener that heard them carries on until the
/// wearer stops, by the pause they have chosen for an ordinary turn.
struct InterruptedSpeech: Equatable {

    /// The longest it listens, for a room that never goes quiet.
    static let longest: TimeInterval = 30

    /// Words from a recogniser that has since been replaced, which the next one starts without.
    private var settled = ""
    private var live: String
    private let startedAt: Date
    private(set) var lastHeardAt: Date
    let window: TimeInterval

    init(_ text: String, window: TimeInterval, now: Date = Date()) {
        live = Self.trimmed(text)
        self.window = window
        startedAt = now
        lastHeardAt = now
    }

    /// Everything said so far.
    var text: String {
        [settled, live].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// When the sentence is over, if nothing more is heard.
    var endsAt: Date {
        min(lastHeardAt.addingTimeInterval(window), startedAt.addingTimeInterval(Self.longest))
    }

    /// The recogniser's transcript as it now stands: all of it, not only what is new. The same words
    /// again are not more speech, and an empty one takes nothing back.
    mutating func hear(_ transcript: String, now: Date = Date()) {
        let heard = Self.trimmed(transcript)
        guard !heard.isEmpty, heard != live else { return }
        live = heard
        lastHeardAt = now
    }

    /// The recogniser was replaced (the audio route changed); the next transcript begins after this.
    mutating func recogniserRestarted() {
        settled = text
        live = ""
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
