import Foundation

/// The safety cards in a reply the app wrote (Plan MV P1), kept apart from its other words from
/// where they're added to where they're said. Nothing ever looks for them in the text.
struct ManualSafetyNotes: Equatable {

    /// The job, unit and vault text a reply was made for. A reading counts only there, so a change
    /// to any of it means the notes are read in full again.
    struct Place: Equatable {
        let job: String
        /// The unit as the job tells its units apart, so another of the same model is another unit.
        let scope: String
        /// The unit, when it is certainly one the vault lists. Without one, nothing counts.
        let unit: String?
        /// [[ManualFactCache]]'s key: every file, the fact words, the version and the trade.
        let book: String
        /// Goes up whenever what was heard is forgotten, so a reading that began before a pause or
        /// a change of unit and back can't count after it.
        let round: Int
    }

    let cards: [ManualCard]
    /// What the cards' headings say they are about, in the vault's hazard names. Empty when one of
    /// them can't be named, and then there is no reminder.
    let hazards: [String]
    /// Nil until the job it is for is known.
    var place: Place?
    /// The technician asked for them, so they are read whatever was heard before.
    var isAskedFor = false

    /// Every word of them.
    var text: String { ManualFactBook.spokenSafety(cards) ?? "" }
}

/// A reply the app wrote from the vault (Plan MV P1), in pieces. `text` is what is saved and shown:
/// all of it, always.
struct ManualReply: Equatable {

    enum Piece: Equatable {
        case words(String)
        case notes(ManualSafetyNotes)
    }

    private(set) var pieces: [Piece]

    init(_ words: String = "") { pieces = words.isEmpty ? [] : [.words(words)] }
    init(notes: ManualSafetyNotes) { pieces = [.notes(notes)] }

    var text: String { rendered { $0.text } }

    /// The reply with each piece of notes said as `notes` says it.
    func rendered(notes: (ManualSafetyNotes) -> String) -> String {
        pieces.map { piece in
            switch piece {
            case .words(let words): return words
            case .notes(let found): return notes(found)
            }
        }.joined()
    }

    var notes: [ManualSafetyNotes] {
        pieces.compactMap { piece in
            if case .notes(let found) = piece { return found }
            return nil
        }
    }

    /// The same reply for a job.
    func at(_ place: ManualSafetyNotes.Place?) -> ManualReply {
        var reply = self
        reply.pieces = pieces.map { piece in
            guard case .notes(var notes) = piece else { return piece }
            notes.place = place
            return .notes(notes)
        }
        return reply
    }

    /// Those with something in them, with `separator` between.
    static func joined(_ replies: [ManualReply?], separator: String) -> ManualReply {
        var joined = ManualReply()
        for reply in replies.compactMap({ $0 }) where !reply.pieces.isEmpty {
            if !joined.pieces.isEmpty { joined.pieces.append(.words(separator)) }
            joined.pieces += reply.pieces
        }
        return joined
    }
}

extension ManualReply {

    /// A local turn's exact reply in pieces: each call's own from `replies`, by the call's id, and
    /// plain words for the rest. If that doesn't come to just what the loop said, it is plain words
    /// throughout, and all of it is read out.
    static func joining(_ outcome: LocalToolLoop.Outcome, replies: [String: ManualReply]) -> ManualReply {
        let pieces = (LocalToolLoop.exactPieces(for: outcome.executed) ?? []).map { piece -> ManualReply in
            guard let reply = piece.callID.flatMap({ replies[$0] }), reply.text == piece.text else {
                return ManualReply(piece.text)
            }
            return reply
        }
        let reply = joined(pieces, separator: LocalToolLoop.exactSeparator)
        return reply.text == outcome.text ? reply : ManualReply(outcome.text)
    }
}

/// Which safety notes have been read out in full (Plan MV P1; owner, 2026-12-01: in full once a
/// job, and a reminder after that). In memory only, and only ever for one place.
struct ManualSafetyReadings: Equatable {

    private var place: ManualSafetyNotes.Place?
    private var cards: [ManualCard] = []

    /// Whether every one of `cards`, word for word, has been read to the end there.
    func hasHeard(_ cards: [ManualCard], at place: ManualSafetyNotes.Place) -> Bool {
        place == self.place && place.unit != nil && !cards.isEmpty && cards.allSatisfy { self.cards.contains($0) }
    }

    mutating func finished(_ cards: [ManualCard], at place: ManualSafetyNotes.Place) {
        guard place.unit != nil else { return }
        if self.place != place {
            self.place = place
            self.cards = []
        }
        for card in cards where !self.cards.contains(card) { self.cards.append(card) }
    }
}

/// What is said aloud for a reply that is saved whole, and what counts as heard if it all plays
/// (Plan MV P1). Pure.
///
/// It is the whole reply unless everything about a shorter one is certain, so anything that goes
/// wrong on the way means more is read and never less.
struct ManualReplySpeech: Equatable {

    /// What to say.
    let text: String
    /// The notes are said as a reminder here.
    let isShortened: Bool
    /// The cards `text` reads in full and where, when playing all of it counts.
    let counts: Counted?

    struct Counted: Equatable {
        let cards: [ManualCard]
        let place: ManualSafetyNotes.Place
    }

    /// - Parameters:
    ///   - written: the reply as it was saved and is shown. If it isn't exactly `reply`'s text,
    ///     something changed on the way and it is said as it is.
    ///   - isShown: that whole text is in the chat the technician has open.
    ///   - current: the place now.
    static func plan(_ written: String, reply: ManualReply?, isShown: Bool, current: ManualSafetyNotes.Place?,
                     readings: ManualSafetyReadings) -> ManualReplySpeech {
        let whole = ManualReplySpeech(text: written, isShortened: false, counts: nil)
        guard let reply, reply.text == written, let current, current.unit != nil else { return whole }
        let notes = reply.notes
        guard !notes.isEmpty, notes.allSatisfy({ $0.place == current && !$0.cards.isEmpty }) else { return whole }
        let cards = notes.flatMap(\.cards)

        if isShown, !notes.contains(where: \.isAskedFor), readings.hasHeard(cards, at: current),
           let reminder = reminder(for: notes) {
            var isSaid = false
            let text = reply.rendered { _ -> String in
                defer { isSaid = true }
                return isSaid ? "" : reminder
            }
            return ManualReplySpeech(text: text, isShortened: true, counts: nil)
        }
        guard isSaidWhole(written) else { return whole }
        return ManualReplySpeech(text: written, isShortened: false, counts: Counted(cards: cards, place: current))
    }

    /// "Gas safety notes still apply. They're in the chat, or say "read the safety notes" to hear
    /// them." Nil when one of the notes can't be named.
    static func reminder(for notes: [ManualSafetyNotes]) -> String? {
        var hazards: [String] = []
        for note in notes {
            guard !note.hazards.isEmpty else { return nil }
            for hazard in note.hazards where !hazards.contains(hazard) { hazards.append(hazard) }
        }
        guard !hazards.isEmpty else { return nil }
        return FactText.capitalised(FactText.list(hazards)) + " safety notes still apply. They're in the chat, or say "
            + "\"read the safety notes\" to hear them."
    }

    /// Whether speech leaves no word of `text` out: no link or marker is taken from it, and the
    /// parts a long reply is said in hold all of it.
    static func isSaidWhole(_ text: String) -> Bool {
        func letters(_ text: String) -> String { text.filter { !$0.isWhitespace } }
        return CitationMarkupStripper.strip(text) == text
            && letters(WholeReplyParts.parts(of: text).joined()) == letters(text)
    }

    /// What counts as heard once `text` was said. Only playback that ended by itself with all of it
    /// played, that nothing broke into, in a turn that wasn't cancelled, at the same place.
    func heard(_ outcome: SpeechDeliveryOutcome, wasUnbroken: Bool, isCancelled: Bool,
               current: ManualSafetyNotes.Place?) -> Counted? {
        guard let counts, outcome == .completed, wasUnbroken, !isCancelled, counts.place == current else { return nil }
        return counts
    }
}

/// "Read the safety notes" (Plan MV P1). Pure. Only as a whole turn, in a few plain forms: any
/// other use of the words goes where it goes today.
enum ManualSafetyRequest {

    /// `hazards` are the ones the last notes are about. "Read the gas safety notes" is this only
    /// when they are.
    static func isAsking(_ turn: String, hazards: [String]) -> Bool {
        var words = LocalTurnRouter.normalised(turn).split(separator: " ").map(String.init)[...]
        words = words.drop(while: lead.contains)
        guard let verb = words.popFirst(), verbs.contains(verb) else { return false }
        for optional in ["me", "out", "all"] where words.first == optional { words.removeFirst() }
        if let first = words.first, ["the", "those", "these"].contains(first) { words.removeFirst() }
        for hazard in hazards {
            let named = LocalTurnRouter.normalised(hazard).split(separator: " ").map(String.init)
            if !named.isEmpty, words.starts(with: named) {
                words = words.dropFirst(named.count)
                break
            }
        }
        guard words.starts(with: ["safety", "notes"]) else { return false }
        return endings.contains(words.dropFirst(2).joined(separator: " "))
    }

    private static let lead: Set<String> = ["please", "ok", "okay", "can", "could", "would", "you"]
    private static let verbs: Set<String> = ["read", "repeat"]
    private static let endings: Set<String> = [
        "", "please", "again", "again please", "out", "out loud", "aloud", "to me", "to me again", "in full",
        "in full please", "out please", "out loud please", "to me please",
    ]
}

/// Carries a turn's [[ManualReply]] from `LLMService` to whoever says it (Plan MV P1). The turn
/// makes a box and opens it round its own send. It is the turn's alone, so no other turn can find it.
enum ManualReplyScope {

    final class Box {
        fileprivate(set) var reply: ManualReply?
        /// The saved message the reply is in, when it was saved.
        var messageID: String?

        /// Whether `text` is the reply, word for word. Nothing in it may then be rewritten.
        func holds(_ text: String) -> Bool { reply.map { !$0.notes.isEmpty && $0.text == text } == true }
        var hasNotes: Bool { reply.map { !$0.notes.isEmpty } == true }
    }

    @TaskLocal static var current: Box?

    static func set(_ reply: ManualReply?) { current?.reply = reply }
}
