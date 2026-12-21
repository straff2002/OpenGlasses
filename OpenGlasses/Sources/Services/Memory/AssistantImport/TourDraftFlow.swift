import Foundation

/// The three steps of the review screen of Plan NZ P3, with their log lines: draft, work it out
/// with the model, make. Kept apart from the screen so each is tested against stub stores and a
/// stub model. The log carries counts and named reasons only, never a title or a line.
@MainActor
enum TourDraftFlow {

    /// The draft for a suggestion's (or a search result's) conversations, by structure alone.
    /// `isTrip` for a trip suggestion, whose stops are days only; `tripTo` is the destination when
    /// they are several about one trip.
    static func draft(_ conversations: [ExportConversation], isTrip: Bool = false, tripTo destination: String? = nil,
                      source: ExportArchiveReader.Kind, calendar: Calendar = .current) -> TourDraft? {
        let drafted = isTrip || destination != nil
            ? TourDraftBuilder.draft(trip: conversations, to: destination, source: source, calendar: calendar)
            : TourDraftBuilder.draft(conversations, source: source, calendar: calendar)
        guard let draft = drafted else { return nil }
        PrivacyLog.transfer(.assistantImport, .drafted, operation: PrivacyToken(draft.method.rawValue),
                            count: draft.stops.count, total: draft.documents.count)
        return draft
    }

    enum ModelOutcome: Equatable {
        /// The answer gave stops: the draft to review.
        case found(TourDraft, dropped: Int)
        /// The answer was read and gave fewer than two stops; the draft stays as it was.
        case tooFewStops(dropped: Int)
        /// No answer came (no network, the provider refused, an unreadable reply).
        case noAnswer
        case refused(TourDraftModelFallback.Refusal)
        /// Nothing to send, or the draft may not ask.
        case notOffered
    }

    /// One call to the wearer's model for this one conversation, after the wearer pressed the
    /// button under the disclosure. Availability is read again first, so a mode or a cap that
    /// changed while the screen was open is honoured.
    static func workItOut(_ draft: TourDraft, conversation: ExportConversation,
                          maker: AssistantImportProjectMaker, calendar: Calendar = .current) async -> ModelOutcome {
        guard draft.mayAskModel, let askModel = maker.askModel,
              let sent = TourDraftModelFallback.sentText(for: conversation) else { return .notOffered }
        if case .refused(let refusal) = maker.modelAvailability() {
            PrivacyLog.transfer(.assistantImport, .modelRefused, operation: PrivacyToken(refusal.rawValue))
            return .refused(refusal)
        }
        let request = TourDraftModelFallback.request(for: sent)
        PrivacyLog.transfer(.assistantImport, .modelAsked, count: sent.characters, total: sent.replies)
        guard let answer = await askModel(request) else {
            PrivacyLog.transfer(.assistantImport, .modelFailed, operation: PrivacyToken("noAnswer"))
            return .noAnswer
        }
        let acceptance = TourDraftModelFallback.accept(answer, sent: sent, conversation: conversation,
                                                       calendar: calendar)
        PrivacyLog.transfer(.assistantImport, .modelAnswered, count: acceptance.stops.count,
                            total: acceptance.dropped)
        guard let found = TourDraftModelFallback.draft(draft, with: acceptance, conversation: conversation) else {
            return .tooFewStops(dropped: acceptance.dropped)
        }
        return .found(found, dropped: acceptance.dropped)
    }

    /// Makes the project, and returns it. A tour keeps the conversations it was made from and the
    /// trip's place (Plan NZ P6), so the same trip imported again joins it.
    static func make(_ draft: TourDraft, maker: AssistantImportProjectMaker,
                     conversations: [ExportConversation] = [], destinationKey: String? = nil,
                     calendar: Calendar = .current, locale: Locale = .current) async -> Persona {
        let record = TourImportRecord(
            destinations: destinationKey.map { [ExportSurvey.foldedName($0)] } ?? [],
            conversations: conversations.filter { draft.conversationIDs.contains($0.id) }
                .compactMap { TourImportRecord.Conversation($0, from: draft.source) })
        let bundle = TourDraftMaker.bundle(draft, modelId: maker.modelId(),
                                           record: record == TourImportRecord() ? nil : record,
                                           calendar: calendar, locale: locale)
        let persona = await maker.make(bundle)
        PrivacyLog.transfer(.assistantImport, .made, operation: PrivacyToken(draft.kind.rawValue),
                            count: persona.tour?.stops.count ?? 0, total: bundle.documents.count)
        return persona
    }

    // MARK: - Joining a tour already here (Plan NZ P6)

    /// The draft a join adds: the reviewed one when the tour holds none of its conversations, else
    /// one drafted again from those it does not hold; nil when it holds them all.
    static func joinDraft(_ reviewed: TourDraft, conversations: [ExportConversation], joining plan: TourPlan,
                          isTrip: Bool, tripTo destination: String?,
                          calendar: Calendar = .current) -> (draft: TourDraft, conversations: [ExportConversation])? {
        let mine = conversations.filter { reviewed.conversationIDs.contains($0.id) }
        let new = TourJoin.newConversations(mine, source: reviewed.source, joining: plan)
        guard !new.isEmpty else { return nil }
        if new.count == mine.count { return (reviewed, mine) }
        guard let again = draft(new, isTrip: isTrip, tripTo: new.count > 1 ? destination : nil,
                                source: reviewed.source, calendar: calendar) else { return nil }
        return (again, new)
    }

    /// What one join did, for the screen.
    struct Joined: Equatable {
        let personaId: String
        let name: String
        let joinId: String
        let documents: Int
        let stops: Int
        /// Documents that could not be saved and were left out.
        let notSaved: Int
    }

    /// Adds `draft` to the tour `personaId`, as picked, and returns what it did; nil when the tour
    /// is gone or may no longer be joined. The tour is read again before and after its documents
    /// are saved, so an edit made meanwhile is kept.
    static func join(_ draft: TourDraft, conversations: [ExportConversation], into personaId: String,
                     choice: TourJoin.StopChoice, destinationKey: String?, maker: AssistantImportProjectMaker,
                     now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) async -> Joined? {
        guard let store = maker.tours,
              let persona = store.personas().first(where: { $0.id == personaId }),
              let plan = persona.tour, TourJoin.mayJoin(plan) else { return nil }
        let usesDays = TourJoin.usesNewDays(tour: plan, newDays: draft.stops.count, choice: choice)
        let addition = TourDraftMaker.addition(joining: draft, conversations: conversations, usesDays: usesDays,
                                               calendar: calendar, locale: locale)
        let newIds = await store.addDocuments(addition.documents, personaId)
        guard let current = store.personas().first(where: { $0.id == personaId })?.tour, TourJoin.mayJoin(current) else {
            store.removeDocuments(Array(newIds.values))
            return nil
        }
        let joinId = UUID().uuidString
        let references = conversations.filter { draft.conversationIDs.contains($0.id) }
            .compactMap { TourImportRecord.Conversation($0, from: draft.source) }
        let joined = TourJoin.joined(current, adding: addition, newIds: newIds, choice: choice,
                                     conversations: references, destinationKey: destinationKey,
                                     source: draft.source, joinId: joinId, on: now)
        store.saveTour(joined, personaId)
        let stops = joined.assistantImport?.joins.last?.stopIds.count ?? 0
        PrivacyLog.transfer(.assistantImport, .joined, operation: PrivacyToken(choice.rawValue),
                            count: newIds.count, total: stops)
        return Joined(personaId: personaId, name: persona.displayName, joinId: joinId, documents: newIds.count,
                      stops: stops, notSaved: addition.documents.count - newIds.count)
    }

    /// Takes one join back: its documents removed, its stops gone and the ones it replaced back.
    /// False when the tour or the join is no longer there.
    @discardableResult
    static func removeJoin(_ joinId: String, from personaId: String, store: TourJoinStore) -> Bool {
        guard let plan = store.personas().first(where: { $0.id == personaId })?.tour,
              let removal = TourJoin.removing(joinId, from: plan) else { return false }
        store.removeDocuments(removal.documentIds)
        store.saveTour(removal.plan, personaId)
        PrivacyLog.transfer(.assistantImport, .joinRemoved, count: removal.documentIds.count)
        return true
    }
}
