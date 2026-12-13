import AVFoundation
import XCTest
@testable import OpenGlasses

/// Plan MV P1: which safety notes are read in full, and which are a reminder (owner, 2026-12-01).
final class ManualReplySpeechTests: XCTestCase {

    private typealias Place = ManualSafetyNotes.Place

    private let place = Place(job: "job", scope: "unit", unit: "QX4100A|QX4100A", book: "book", round: 1)
    private let reminder = "Gas safety notes still apply. They're in the chat, or say \"read the safety notes\" to hear them."

    private func card(_ body: String, heading: String = "Gas") -> ManualCard {
        ManualCard(file: "safety.md", path: ["Safety", heading], body: body,
                   citation: FactCitation(references: [], source: "safety.md", heading: heading))
    }

    private func notes(_ cards: [ManualCard], hazards: [String] = ["gas"], at place: Place?,
                       isAskedFor: Bool = false) -> ManualReply {
        ManualReply(notes: .init(cards: cards, hazards: hazards, place: place, isAskedFor: isAskedFor))
    }

    /// "The value. <notes>\n\nSource: …", as a lookup makes it.
    private func reply(_ cards: [ManualCard], hazards: [String] = ["gas"], at place: Place?) -> ManualReply {
        .joined([.joined([ManualReply("Low fire: 0.3 to 0.8 psi. Valid to 2,000 feet."),
                          notes(cards, hazards: hazards, at: place)], separator: " "),
                 ManualReply("Source: Manual, page 4")], separator: "\n\n")
    }

    private func heard(_ cards: [ManualCard], at place: Place) -> ManualSafetyReadings {
        var readings = ManualSafetyReadings()
        readings.finished(cards, at: place)
        return readings
    }

    // MARK: - What is said

    func testTheFirstIsReadInFullAndCounts() {
        let cards = [card("- Never use a flame."), card("- Shut the gas off first.")]
        let reply = self.reply(cards, at: place)
        let speech = ManualReplySpeech.plan(reply.text, reply: reply, isShown: true, current: place, readings: .init())
        XCTAssertEqual(speech, .init(text: reply.text, isShortened: false, counts: .init(cards: cards, place: place)))
        XCTAssertTrue(reply.text.contains("Safety notes. Gas. Never use a flame. Shut the gas off first."), reply.text)
    }

    /// Only the notes differ. The value, its limits and its source are the same words.
    func testTheNextIsAReminderInPlaceOfTheNotesAndNothingElse() {
        let cards = [card("- Never use a flame.")]
        let reply = self.reply(cards, at: place)
        let speech = ManualReplySpeech.plan(reply.text, reply: reply, isShown: true, current: place,
                                            readings: heard(cards, at: place))
        XCTAssertEqual(speech.text, "Low fire: 0.3 to 0.8 psi. Valid to 2,000 feet. " + reminder
                       + "\n\nSource: Manual, page 4")
        XCTAssertTrue(speech.isShortened)
        XCTAssertNil(speech.counts, "a reminder is never a reading")
        XCTAssertTrue(reply.text.contains("Never use a flame."), "what is saved is whole")
    }

    /// Gas heard, then gas with electrical: all of it is read, not just the new card.
    func testOneCardNotHeardMeansAllOfThemAreRead() {
        let gas = card("- Never use a flame."), power = card("- Turn the power off.", heading: "Electrical")
        let reply = self.reply([gas, power], hazards: ["gas", "electrical"], at: place)
        var readings = heard([gas], at: place)
        let first = ManualReplySpeech.plan(reply.text, reply: reply, isShown: true, current: place, readings: readings)
        XCTAssertEqual(first.text, reply.text)
        XCTAssertEqual(first.counts?.cards, [gas, power])
        readings.finished([gas, power], at: place)
        let next = ManualReplySpeech.plan(reply.text, reply: reply, isShown: true, current: place, readings: readings)
        XCTAssertTrue(next.text.contains("Gas and electrical safety notes still apply."), next.text)
        // One word of a card changed is another card.
        let edited = self.reply([card("- Never use any flame.")], at: place)
        XCTAssertEqual(ManualReplySpeech.plan(edited.text, reply: edited, isShown: true, current: place,
                                              readings: readings).text, edited.text)
    }

    func testAChangeOfJobUnitVaultOrRoundReadsThemAgain() {
        let cards = [card("- Never use a flame.")]
        let others = [
            Place(job: "another", scope: "unit", unit: place.unit, book: "book", round: 1),
            Place(job: "job", scope: "next unit", unit: place.unit, book: "book", round: 1),
            Place(job: "job", scope: "unit", unit: "ZT5200B|ZT5200B", book: "book", round: 1),
            Place(job: "job", scope: "unit", unit: place.unit, book: "edited", round: 1),
            Place(job: "job", scope: "unit", unit: place.unit, book: "book", round: 2),
        ]
        for other in others {
            let reply = self.reply(cards, at: other)
            let speech = ManualReplySpeech.plan(reply.text, reply: reply, isShown: true, current: other,
                                                readings: heard(cards, at: place))
            XCTAssertEqual(speech.text, reply.text)
            XCTAssertEqual(speech.counts?.place, other)
            // One made for another place than the one the job is at now is read, and doesn't count.
            let late = ManualReplySpeech.plan(reply.text, reply: reply, isShown: true, current: place,
                                              readings: heard(cards, at: place))
            XCTAssertEqual(late, .init(text: reply.text, isShortened: false, counts: nil))
            // Being somewhere else forgets what was heard here.
            var readings = heard(cards, at: place)
            readings.finished([card("- Other.")], at: other)
            XCTAssertFalse(readings.hasHeard(cards, at: place))
        }
    }

    func testWithNoCertainUnitTheyAreAlwaysReadAndNeverCount() {
        let cards = [card("- Never use a flame.")]
        let unsure = Place(job: "job", scope: "unit", unit: nil, book: "book", round: 1)
        let readings = heard(cards, at: unsure)
        XCTAssertEqual(readings, ManualSafetyReadings())
        for (made, current) in [(unsure, unsure), (unsure, place), (nil, place), (place, nil)] as [(Place?, Place?)] {
            let reply = self.reply(cards, at: made)
            XCTAssertEqual(ManualReplySpeech.plan(reply.text, reply: reply, isShown: true, current: current,
                                                  readings: heard(cards, at: place)),
                           .init(text: reply.text, isShortened: false, counts: nil))
        }
    }

    func testTheReminderIsNeverSaidWhenTheNotesAreNotInTheChat() {
        let cards = [card("- Never use a flame.")]
        let reply = self.reply(cards, at: place)
        XCTAssertEqual(ManualReplySpeech.plan(reply.text, reply: reply, isShown: false, current: place,
                                              readings: heard(cards, at: place)).text, reply.text)
    }

    /// Anything added to the reply, taken from it or changed in it on the way: it is said as it is.
    func testAReplyThatChangedOnTheWayIsSaidWhole() {
        let cards = [card("- Never use a flame.")]
        let reply = self.reply(cards, at: place)
        for written in [reply.text + "\n\nThe job is closed.", "From a learning. " + reply.text, String(reply.text.dropLast()),
                        reply.text.replacingOccurrences(of: "flame", with: "match"), "Something else.", ""] {
            for isHeard in [true, false] {
                let readings = isHeard ? heard(cards, at: place) : ManualSafetyReadings()
                XCTAssertEqual(ManualReplySpeech.plan(written, reply: reply, isShown: true, current: place,
                                                      readings: readings),
                               .init(text: written, isShortened: false, counts: nil))
            }
        }
        for (written, other) in [("Hello.", nil), ("Hello.", ManualReply("Hello."))] as [(String, ManualReply?)] {
            XCTAssertEqual(ManualReplySpeech.plan(written, reply: other, isShown: true, current: place, readings: .init()),
                           .init(text: written, isShortened: false, counts: nil))
        }
    }

    func testOneReplyWithNotesTwiceHasOneReminder() {
        let gas = card("- Never use a flame."), power = card("- Turn the power off.", heading: "Electrical")
        let both = ManualReply.joined([reply([gas], at: place), reply([power], hazards: ["electrical"], at: place)],
                                      separator: "\n\n")
        let speech = ManualReplySpeech.plan(both.text, reply: both, isShown: true, current: place,
                                            readings: heard([gas, power], at: place))
        XCTAssertEqual(speech.text.components(separatedBy: "still apply").count, 2)
        XCTAssertTrue(speech.text.contains("Gas and electrical safety notes"), speech.text)
        XCTAssertEqual(speech.text.components(separatedBy: "Low fire: 0.3 to 0.8 psi. Valid to 2,000 feet.").count, 3)
        // Two made for different places can't be one set.
        let other = Place(job: "job", scope: "unit", unit: nil, book: "book", round: 1)
        let mixed = ManualReply.joined([reply([gas], at: place), reply([power], at: other)], separator: " ")
        XCTAssertEqual(ManualReplySpeech.plan(mixed.text, reply: mixed, isShown: true, current: place,
                                              readings: heard([gas, power], at: place)).text, mixed.text)
    }

    func testTheReminderNamesEveryHazardOrIsNotUsed() {
        func reminder(_ hazards: [[String]]) -> String? {
            ManualReplySpeech.reminder(for: hazards.map { .init(cards: [], hazards: $0) })
        }
        XCTAssertEqual(reminder([["gas"]]), self.reminder)
        XCTAssertTrue(reminder([["gas", "electrical"], ["gas", "refrigerant"]])?
            .hasPrefix("Gas, electrical and refrigerant safety notes") == true)
        XCTAssertNil(reminder([["gas"], []]))
        XCTAssertNil(reminder([]))
        let cards = [card("- Something.")]
        let unnamed = reply(cards, hazards: [], at: place)
        XCTAssertEqual(ManualReplySpeech.plan(unnamed.text, reply: unnamed, isShown: true, current: place,
                                              readings: heard(cards, at: place)).text, unnamed.text)
        for word in ["safe ", "fine", "should", "careful", "must"] { XCTAssertFalse(self.reminder.contains(word), word) }
    }

    /// Notes that speech would leave a word out of are read, and never count.
    func testNotesSpeechWouldCutNeverCount() {
        let cards = [card("- See https://example.com/gas before you start.")]
        let reply = self.reply(cards, at: place)
        XCTAssertEqual(ManualReplySpeech.plan(reply.text, reply: reply, isShown: true, current: place, readings: .init()),
                       .init(text: reply.text, isShortened: false, counts: nil))
        XCTAssertTrue(ManualReplySpeech.isSaidWhole("One sentence. Another, at 0.5 psi; and more: (see page 2)."))
    }

    // MARK: - What counts

    private func speech(_ cards: [ManualCard]) -> ManualReplySpeech {
        .init(text: "x", isShortened: false, counts: .init(cards: cards, place: place))
    }

    func testOnlyAReadingThatPlayedToItsEndCounts() {
        let cards = [card("- Never use a flame.")]
        func heard(_ outcome: SpeechDeliveryOutcome, unbroken: Bool = true, cancelled: Bool = false,
                   current: Place? = nil, at now: Bool = true) -> Bool {
            speech(cards).heard(outcome, wasUnbroken: unbroken, isCancelled: cancelled,
                                current: now ? current ?? place : nil) != nil
        }
        XCTAssertTrue(heard(.completed))
        let notHeard: [SpeechDeliveryOutcome] = [
            .interrupted(by: .bargeIn), .interrupted(by: .stop), .interrupted(by: .newUtterance),
            .suppressed(reason: .muted), .suppressed(reason: .noRoute), .suppressed(reason: .silentMode),
            .suppressed(reason: .backgrounded), .suppressed(reason: .routeHeld), .failed(reason: "any"),
        ]
        for outcome in notHeard { XCTAssertFalse(heard(outcome), outcome.token) }
        XCTAssertFalse(heard(.completed, unbroken: false))
        XCTAssertFalse(heard(.completed, cancelled: true))
        XCTAssertFalse(heard(.completed, at: false), "no job any more")
        XCTAssertFalse(heard(.completed, current: Place(job: "next", scope: "unit", unit: place.unit, book: "book", round: 1)))
        XCTAssertNil(ManualReplySpeech(text: "x", isShortened: true, counts: nil)
            .heard(.completed, wasUnbroken: true, isCancelled: false, current: place))
    }

    /// A reply said in parts is heard when every part was.
    func testAReplyInPartsIsHeardOnlyWithEveryPart() {
        func record(_ heard: Int, of count: Int, _ interruption: SpeechDeliveryOutcome.Interruption? = nil)
            -> StreamedReplyRecord {
            .init(sentenceCount: count, heardCount: heard, interruption: interruption, unheardSentences: [])
        }
        func counts(_ record: StreamedReplyRecord) -> Bool {
            speech([card("- One.")]).heard(WholeReplyParts.outcome(of: record), wasUnbroken: true, isCancelled: false,
                                           current: place) != nil
        }
        XCTAssertTrue(counts(record(4, of: 4)))
        XCTAssertFalse(counts(record(3, of: 4)))
        XCTAssertFalse(counts(record(0, of: 0)))
        XCTAssertFalse(counts(record(4, of: 4, .bargeIn)))
    }

    // MARK: - Asking

    func testReadTheSafetyNotes() {
        for turn in ["read the safety notes", "Read the safety notes.", "please read me the safety notes",
                     "can you read out the safety notes again please", "read the safety notes out loud",
                     "read those safety notes to me", "read all the safety notes", "repeat the safety notes",
                     "read the gas safety notes", "could you read the safety notes in full?", "read safety notes"] {
            XCTAssertTrue(ManualSafetyRequest.isAsking(turn, hazards: ["gas", "electrical"]), turn)
        }
    }

    func testNearMissesGoWhereTheyGoToday() {
        for turn in ["read the notes", "read them", "read that", "read it again", "read my notes", "safety notes",
                     "the safety notes", "read the safety", "what are the safety notes", "read the safety manual",
                     "read the safety notes and log 0.6", "read the safety notes then start the job",
                     "don't read the safety notes", "did you read the safety notes", "stop reading the safety notes",
                     "read the safety notes for the 070XV36B", "read the refrigerant safety notes",
                     "read the safety notes on page 4", "add a safety note", "take a note about safety", "read",
                     "read the label", "I read the safety notes", "read the safety notes to the customer", ""] {
            XCTAssertFalse(ManualSafetyRequest.isAsking(turn, hazards: ["gas", "electrical"]), turn)
        }
        XCTAssertFalse(ManualSafetyRequest.isAsking("read the gas safety notes", hazards: []))
    }

    func testNotesThatWereAskedForAreReadWhateverWasHeard() {
        let cards = [card("- Never use a flame."), card("- Shut the gas off first.")]
        let asked = notes(cards, at: place, isAskedFor: true)
        let speech = ManualReplySpeech.plan(asked.text, reply: asked, isShown: true, current: place,
                                            readings: heard(cards, at: place))
        XCTAssertEqual(speech, .init(text: asked.text, isShortened: false, counts: .init(cards: cards, place: place)))
        XCTAssertEqual(asked.text, "Safety notes. Gas. Never use a flame. Shut the gas off first.")
    }

    // MARK: - Pieces

    /// The loop's reply, put back together from each call's own.
    func testALoopsReplyKeepsItsPiecesOrIsPlainWords() {
        let manual = reply([card("- Never use a flame.")], at: place)
        func executed(_ id: String, _ result: LocalToolLoop.ExecutionResult) -> LocalToolLoop.Executed {
            .init(call: .init(id: id, name: "table_lookup", arguments: [:]), result: result)
        }
        func outcome(_ executed: [LocalToolLoop.Executed], text: String? = nil) -> LocalToolLoop.Outcome {
            .init(text: text ?? LocalToolLoop.exactReply(for: executed) ?? "", endReason: .exactAnswer, transcript: [],
                  executed: executed, generations: 1, usedCorrection: false, callsFromReasoning: 0, callsNotRun: 0)
        }
        let found = executed("call_2", .init(text: "x", exact: .init(text: manual.text, isRequired: true)))
        let calls = [executed("call_1", .init(text: "Recorded line pressure 7.0.")), found,
                     executed("call_3", .init(text: "one\ntwo"))]
        let whole = ManualReply.joining(outcome(calls), replies: ["call_2": manual])
        XCTAssertEqual(whole.text, "Recorded line pressure 7.0.\n\n" + manual.text + "\n\n" + LocalToolLoop.restNotSaid)
        XCTAssertEqual(whole.notes, manual.notes)
        for replies in [[:], ["call_1": manual], ["call_2": ManualReply("Other.")]] as [[String: ManualReply]] {
            let plain = ManualReply.joining(outcome(calls), replies: replies)
            XCTAssertEqual(plain.text, whole.text)
            XCTAssertTrue(plain.notes.isEmpty)
        }
        let changed = ManualReply.joining(outcome(calls, text: "Changed."), replies: ["call_2": manual])
        XCTAssertEqual(changed, ManualReply("Changed."))
    }

    /// The book's own: every gas card, named by their headings.
    func testTheBooksNotesAreItsCardsAndTheirHazards() throws {
        let book = try ManualFactSupport.lennoxBook()
        let gas = SafetyCards.cards(for: "gas", in: book.safetyCards, vocabulary: book.vocabulary)
        let notes = try XCTUnwrap(book.notes(gas)?.notes.first)
        XCTAssertEqual(notes.cards, gas)
        XCTAssertEqual(notes.hazards.first, "gas")
        XCTAssertEqual(notes.text, ManualFactBook.spokenSafety(gas))
        XCTAssertTrue(ManualReplySpeech.isSaidWhole(notes.text), "or no reading of them could ever count")
        XCTAssertNil(book.notes([]))
        XCTAssertEqual(book.notes([card("- Wear gloves.", heading: "Handling")])?.notes.first?.hazards, [])
    }

    // MARK: - Broken playback

    func testACallNoVolumeOrALostOutputBreaksAReading() {
        let center = NotificationCenter()
        func watch(_ volume: @escaping () -> Float = { 0.5 }) -> UnbrokenPlaybackWatch {
            UnbrokenPlaybackWatch(center: center, volume: volume, outputs: { ["AA:BB-tacl"] })
        }
        XCTAssertTrue(watch().end())
        XCTAssertFalse(watch { 0 }.end())
        var level: Float = 0.5
        let turnedDown = watch { level }
        level = 0
        XCTAssertFalse(turnedDown.end())
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification] {
            let broken = watch()
            center.post(name: name, object: nil)
            XCTAssertFalse(broken.end(), name.rawValue)
        }
        let routed = watch()
        center.post(name: AVAudioSession.routeChangeNotification, object: nil, userInfo: [
            AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
        ])
        XCTAssertFalse(routed.end(), "with nothing to compare, it moved")
        let same = watch()
        center.post(name: AVAudioSession.routeChangeNotification, object: nil, userInfo: [
            AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.categoryChange.rawValue,
        ])
        XCTAssertTrue(same.end())
        center.post(name: AVAudioSession.interruptionNotification, object: nil)
        XCTAssertTrue(watch().end(), "one from before doesn't count")
        XCTAssertFalse(UnbrokenPlaybackWatch.hasMoved(from: ["AA:BB-tsco"], to: ["AA:BB-tacl"]))
        XCTAssertTrue(UnbrokenPlaybackWatch.hasMoved(from: ["AA:BB-tacl"], to: ["Speaker"]))
    }
}
