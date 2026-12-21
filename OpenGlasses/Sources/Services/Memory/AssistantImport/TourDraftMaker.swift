import Foundation

/// Turns a reviewed `TourDraft` into a project (Plan NZ P3) through the existing APIs: a
/// `ProjectBundle` (Plan AN) whose persona carries a `TourPlan` (Plan NV), handed to
/// `ProjectExporter.importBundle`, which ingests each document into `DocumentStore` under the new
/// project and points the stops at them. No new store, no memory write.
///
/// Each document's first line names its source and when it was written ("From a ChatGPT
/// conversation, March 2026."), so a price or an opening time is read as planned then. A tour
/// carries `plannedOn`, so its prompt line says the plan's age (`TourScope.promptLine`). Places
/// are left empty: this does no geocoding.
enum TourDraftMaker {

    /// The bundle for a draft: a tour when it has stops, else a plain project. `modelId` is the
    /// model in use now, as a new tour gets.
    static func bundle(_ draft: TourDraft, modelId: String, calendar: Calendar = .current,
                       locale: Locale = .current) -> ProjectBundle {
        func labelled(_ text: String, writtenOn: Date? = nil) -> String {
            sourceLine(draft.source, date: writtenOn ?? draft.plannedOn, calendar: calendar, locale: locale) + "\n\n" + text
        }

        var documents: [ProjectBundle.BundledDocument] = []
        var stops: [TourStop] = []
        for (index, stop) in draft.stops.enumerated() {
            let id = "draft-stop-\(index + 1)"
            let title = draft.madeTitle(of: index)
            documents.append(.init(name: title, sourceType: sourceType, text: labelled(stop.text), id: id))
            stops.append(TourStop(title: title, date: stop.date, documentIds: [id]))
        }
        for (index, document) in draft.documents.enumerated()
        where !document.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            documents.append(.init(name: document.name, sourceType: sourceType, text: labelled(document.text, writtenOn: document.writtenOn),
                                   id: "draft-document-\(index + 1)"))
        }

        var persona: Persona
        if stops.isEmpty {
            persona = Persona(id: UUID().uuidString, name: draft.madeName, wakePhrase: "hey " + draft.madeName.lowercased(),
                              alternativeWakePhrases: [], modelId: modelId, presetId: "", enabled: true)
            persona.icon = "folder"
        } else {
            persona = Persona.makeTour(named: draft.madeName, modelId: modelId)
            persona.tour = TourPlan(stops: stops, currentStopId: stops.first?.id, plannedOn: draft.plannedOn)
        }
        return ProjectBundle(persona: persona, documents: documents)
    }

    /// The `sourceType` every document made here carries, so a project's screen and a later
    /// search can tell a document from an old conversation from one added by hand.
    static let sourceType = "assistantExport"

    /// "From a ChatGPT conversation, March 2026." The month and year in the wearer's language;
    /// without a date, only the source.
    static func sourceLine(_ source: ExportArchiveReader.Kind, date: Date?, calendar: Calendar = .current,
                           locale: Locale = .current) -> String {
        guard let date else {
            switch source {
            case .chatGPT:
                return String(localized: "From a ChatGPT conversation.",
                              comment: "First line of a document made from an old ChatGPT conversation whose date is unknown. 'ChatGPT' is a product name.")
            case .claude:
                return String(localized: "From a Claude conversation.",
                              comment: "First line of a document made from an old Claude conversation whose date is unknown. 'Claude' is a product name.")
            }
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        let monthAndYear = formatter.string(from: date)
        switch source {
        case .chatGPT:
            return String(localized: "From a ChatGPT conversation, \(monthAndYear).",
                          comment: "First line of a document made from an old ChatGPT conversation: when the plan was written, as a month and year (\"March 2026\"). 'ChatGPT' is a product name.")
        case .claude:
            return String(localized: "From a Claude conversation, \(monthAndYear).",
                          comment: "First line of a document made from an old Claude conversation: when the plan was written, as a month and year (\"March 2026\"). 'Claude' is a product name.")
        }
    }
}

/// Where a tour or project made from an old conversation goes, and the model that may be asked
/// to find its stops (Plan NZ P3). Built from the app's own document store and model for the
/// Memory screen; the UI test builds one over stores of its own, so it never touches the wearer's.
@MainActor
struct AssistantImportProjectMaker {
    /// Saves a bundle as a new project and returns it, as "Import project…" does.
    var make: @MainActor (ProjectBundle) async -> Persona
    /// The model in use now, for the new project.
    var modelId: @MainActor () -> String
    /// Whether "Work it out with…" may be offered now, and with which provider.
    var modelAvailability: @MainActor () -> TourDraftModelFallback.Availability
    /// The one call. Nil offers no model at all.
    var askModel: (@MainActor (TourDraftModelFallback.Request) async -> [String: Any]?)?

    /// The app's own: `DocumentStore`, the saved personas, and the wearer's configured model
    /// through `LLMService.completeStructured` (one call, no tools, no history).
    static func live(documentStore: DocumentStore, llm: LLMService) -> AssistantImportProjectMaker {
        AssistantImportProjectMaker(
            make: { bundle in await ProjectExporter.importBundle(bundle, into: documentStore) },
            modelId: { Config.activeModelId },
            modelAvailability: {
                TourDraftModelFallback.availability(medicalCompliance: Config.hipaaMode,
                                                    provider: Config.activeModel?.llmProvider,
                                                    atSpendCap: llm.timelineSpendCapReached())
            },
            askModel: { request in
                await llm.completeStructured(systemPrompt: request.systemPrompt, userText: request.userText,
                                             jsonSchema: request.schema, toolName: TourDraftModelFallback.Rule.toolName,
                                             maxTokens: TourDraftModelFallback.Rule.maxTokens)
            })
    }
}
