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

    /// Makes the project, and returns it.
    static func make(_ draft: TourDraft, maker: AssistantImportProjectMaker,
                     calendar: Calendar = .current, locale: Locale = .current) async -> Persona {
        let bundle = TourDraftMaker.bundle(draft, modelId: maker.modelId(), calendar: calendar, locale: locale)
        let persona = await maker.make(bundle)
        PrivacyLog.transfer(.assistantImport, .made, operation: PrivacyToken(draft.kind.rawValue),
                            count: persona.tour?.stops.count ?? 0, total: bundle.documents.count)
        return persona
    }
}
