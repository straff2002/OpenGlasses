import Foundation

/// Which safety notes the technician has heard on the open job (Plan MV P1; owner, 2026-12-01).
/// They are read in full with the first value, and after that shown in the chat with a spoken
/// reminder. `ManualReplySpeech` decides; this is what it decides from, and it is never saved.
extension FieldSessionService {

    /// The notes in a job's last reply that had any.
    struct LastSafetyNotes: Equatable {
        let job: String
        let book: String
        let cards: [ManualCard]
        let hazards: [String]
    }

    /// Nothing heard so far counts any more, and no reading already under way will.
    func forgetSafetyReadings() {
        safetyReadings = ManualSafetyReadings()
        safetyRound &+= 1
        // Which of two places the technician chose goes at the same moments (owner, 2026-12-02).
        factConversation.forgetChoices()
    }

    /// Where a reply to `said` that gives `facts` is for, or where the job is now with neither. It
    /// has no unit when none is certain, or when what it gives is for another model.
    func safetyPlace(for facts: [ManualFact] = [], said: String = "") -> ManualSafetyNotes.Place? {
        guard mayAnswerManualTurns, let entry = manualFacts, let session = activeSession else { return nil }
        let book = entry.book
        var unit: String?
        if let equipment = activeEquipment, let model = book.models.model(of: equipment),
           FactGrounding.hear(said, vocabulary: book.vocabulary, models: book.models).models.allSatisfy({ $0 == model }),
           !facts.contains(where: { $0.scope.verdict(for: model) == .excluded }) {
            unit = model.name + "|" + equipment.unitKey
        }
        return .init(job: session.id, scope: session.continuityScope, unit: unit, book: entry.key, round: safetyRound)
    }

    /// What to say for a reply that was saved as `written`. `isShown` is whether all of it is in
    /// the chat the technician has open.
    func speech(for written: String, reply: ManualReply?, isShown: Bool) -> ManualReplySpeech {
        // Any other reply reads nothing of the job's.
        let place = reply?.notes.isEmpty == false ? safetyPlace() : nil
        return .plan(written, reply: reply, isShown: isShown, current: place, readings: safetyReadings)
    }

    /// How saying it ended. Only a reading that certainly played to its end counts, and only if the
    /// job, the unit and the vault's text are still the ones it was for.
    func finishedSaying(_ speech: ManualReplySpeech, outcome: SpeechDeliveryOutcome, wasUnbroken: Bool,
                        isCancelled: Bool) {
        guard speech.counts != nil,
              let heard = speech.heard(outcome, wasUnbroken: wasUnbroken, isCancelled: isCancelled,
                                       current: safetyPlace()) else { return }
        safetyReadings.finished(heard.cards, at: heard.place)
        PrivacyLog.tts(.playbackReported, count: heard.cards.count, detail: PrivacyToken("safetyNotesHeard"))
    }

    // MARK: - Asked for

    /// Keep the notes of a reply the job was given, for when they're asked for.
    func noteGiven(_ reply: ManualReply) {
        guard !reply.notes.isEmpty, let place = safetyPlace() else { return }
        var cards: [ManualCard] = [], hazards: [String] = []
        for notes in reply.notes {
            for card in notes.cards where !cards.contains(card) { cards.append(card) }
            for hazard in notes.hazards where !hazards.contains(hazard) { hazards.append(hazard) }
        }
        lastSafetyNotes = LastSafetyNotes(job: place.job, book: place.book, cards: cards, hazards: hazards)
    }

    /// Every card of the job's last such reply, when the turn asks for them and nothing else. Nil
    /// for any other turn, with nothing to read, and once the vault's text has changed.
    func safetyNotesReply(to said: String) -> ManualReply? {
        guard let last = lastSafetyNotes, ManualSafetyRequest.isAsking(said, hazards: last.hazards),
              let place = safetyPlace(), place.job == last.job, place.book == last.book,
              LocalTurnRouter.routes(turn: said, history: [], context: manualTurnRouting()).isEmpty else { return nil }
        return ManualReply(notes: .init(cards: last.cards, hazards: last.hazards, place: place, isAskedFor: true))
    }
}
