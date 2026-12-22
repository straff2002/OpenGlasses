import Foundation

/// The model that may be asked about one document (Plan OK P4): the wearer's own, through
/// `LLMService.completeStructured` (one call, no tools, no history), or a stand-in for the tests.
@MainActor
struct BookingModelAsker {
    /// Whether a document may be sent now, and to which provider.
    var availability: @MainActor () -> BookingModelReader.Availability
    var ask: @MainActor (BookingModelReader.Request) async -> [String: Any]?

    static func live(llm: LLMService) -> BookingModelAsker {
        BookingModelAsker(
            availability: {
                TourDraftModelFallback.availability(medicalCompliance: Config.hipaaMode,
                                                    provider: Config.activeModel?.llmProvider,
                                                    atSpendCap: llm.timelineSpendCapReached())
            },
            ask: { request in
                await llm.completeStructured(systemPrompt: request.systemPrompt, userText: request.userText,
                                             jsonSchema: request.schema, toolName: BookingModelReader.Rule.toolName,
                                             maxTokens: BookingModelReader.Rule.maxTokens)
            })
    }
}

/// The one step of asking, with its log lines: counts and named reasons only, never a document's
/// name or a word of it.
@MainActor
enum BookingModelFlow {

    enum Outcome: Equatable {
        case found(BookingModelReader.Acceptance)
        /// The answer was read and held no booking whose words are in the document.
        case nothing
        /// No answer came (no network, the provider refused, an unreadable reply).
        case noAnswer
        case refused(BookingModelReader.Refusal)
    }

    /// One call for `document`, after the wearer pressed the button under the disclosure.
    /// Availability is read again first, so a mode, a model or a cap that changed while the screen
    /// was open is honoured; `disclosed` is what the screen said, and a different one is not asked.
    static func workItOut(_ document: BookingModelReader.Document, disclosed: BookingModelReader.Availability,
                          asker: BookingModelAsker, now: Date = Date(), calendar: Calendar = .current,
                          airports: AirportTable = .bundled) async -> Outcome {
        let availability = asker.availability()
        guard case .available(_, let onDevice) = availability else {
            guard case .refused(let refusal) = availability else { return .noAnswer }
            PrivacyLog.transfer(.tourBookings, .modelRefused, operation: PrivacyToken(refusal.rawValue))
            return .refused(refusal)
        }
        guard availability == disclosed, let sent = BookingModelReader.sent(for: document, onDevice: onDevice) else {
            return .noAnswer
        }
        let today = BookingTime.local(now, in: calendar.timeZone)
        PrivacyLog.transfer(.tourBookings, .modelAsked, count: sent.characters)
        guard let answer = await asker.ask(BookingModelReader.request(for: sent, today: today)) else {
            PrivacyLog.transfer(.tourBookings, .modelFailed, operation: PrivacyToken("noAnswer"))
            return .noAnswer
        }
        let acceptance = BookingModelReader.accept(answer, sent: sent, documentId: document.documentId, today: today,
                                                   airports: airports)
        PrivacyLog.transfer(.tourBookings, .modelAnswered, count: acceptance.bookings.count, total: acceptance.dropped)
        return acceptance.bookings.isEmpty ? .nothing : .found(acceptance)
    }
}

/// The words of asking the model about a document, and of what it found.
enum BookingModelWording {

    /// Before the model is asked: which provider, how much text, and what is done with the answer.
    static func disclosure(provider: String, onDevice: Bool, sent: BookingModelReader.Sent) -> String {
        if onDevice {
            return String(localized: "\(provider) can look for bookings in this document, on this iPhone. Nothing is sent. Only what the document itself says is kept, and you choose what to keep.",
                          comment: "Trip bookings, before asking an on-device model to read a document. The placeholder is the model's name (for example Apple Intelligence).")
        }
        return String(localized: "This sends this document's text, \(sent.characters) characters, to \(provider), once, with any names and booking references in it. Only what the document itself says is kept, and you choose what to keep.",
                      comment: "Trip bookings, before asking the wearer's cloud AI provider to read a document: how many characters are sent, and to which provider. The last placeholder is the provider's name (for example Anthropic (Claude)).")
    }

    /// When the document is longer than one call takes.
    static func cut(_ sent: BookingModelReader.Sent) -> String? {
        guard sent.isCut else { return nil }
        return String(localized: "The document is longer than that: only its first \(sent.characters) characters are read.",
                      comment: "Trip bookings: a long document is not read whole by the AI model. The number is how many characters are.")
    }

    static func refusal(_ refusal: BookingModelReader.Refusal) -> String {
        switch refusal {
        case .medicalCompliance:
            return String(localized: "Your model isn't asked to read documents while Medical Compliance mode is on.",
                          comment: "Trip bookings: why the model can't be asked to look for bookings in a document.")
        case .noModel:
            return String(localized: "Choose an AI model in Settings to have it look for bookings.",
                          comment: "Trip bookings: no AI model is set up, so it can't be asked to look for bookings in a document.")
        case .spendCap:
            return String(localized: "Your spending limit for the AI is reached, so it isn't asked.",
                          comment: "Trip bookings: the wearer's AI spend cap is reached, so the model is not asked to read a document.")
        }
    }

    /// What came of it, when no booking did.
    static func outcome(_ outcome: BookingModelFlow.Outcome) -> String? {
        switch outcome {
        case .found: return nil
        case .nothing:
            return String(localized: "No booking was found in it. You can type one in on the tour's screen.",
                          comment: "Trip bookings, after the AI model read a document: it held no booking whose words are in the document.")
        case .noAnswer:
            return String(localized: "Your model didn't answer. Nothing was changed.",
                          comment: "Trip bookings: the model call failed or gave an unreadable answer.")
        case .refused(let refusal):
            return Self.refusal(refusal)
        }
    }

    static func check(_ check: BookingModelReader.Check, locale: Locale = .current) -> String {
        switch check {
        case .date(let time, let words):
            let day = BookingModelReader.Source.day(time).map { date in
                date.formatted(Date.FormatStyle(date: .complete, time: .omitted, locale: locale,
                                                calendar: BookingModelReader.Source.utc, timeZone: BookingModelReader.Source.utc.timeZone))
            } ?? time.dayString
            return String(localized: "Check the date: “\(words)” was read as \(day).",
                          comment: "Trip bookings, review: the document's date can be read as two days, or doesn't give its year. The first placeholder is the document's words (05/12/2026), the second the full date it was read as.")
        case .airport(let code, let city):
            return String(localized: "Check the airport: \(city) has more than one, and \(code) isn't written in the document.",
                          comment: "Trip bookings, review: the document names only a city. The placeholders are the city and the airport code chosen.")
        }
    }
}
