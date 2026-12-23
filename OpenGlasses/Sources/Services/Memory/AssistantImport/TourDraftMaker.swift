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
    /// model in use now, as a new tour gets. A tour keeps `record`, the conversations and place it
    /// was made from (Plan NZ P6).
    static func bundle(_ draft: TourDraft, modelId: String, record: TourImportRecord? = nil,
                       calendar: Calendar = .current, locale: Locale = .current) -> ProjectBundle {
        func labelled(_ text: String, writtenOn: Date? = nil) -> String {
            Self.labelled(text, source: draft.source, date: writtenOn ?? draft.plannedOn, calendar: calendar, locale: locale)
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
            persona.tour?.assistantImport = record
        }
        return ProjectBundle(persona: persona, documents: documents)
    }

    /// What adding a draft to a tour that is already here writes (Plan NZ P6). With `usesDays`, its
    /// stops become new stops, each with its document, and its other documents come as they are.
    /// Without, every conversation comes whole as a document, oldest first, the one whose plan was
    /// not used named "Plan from Claude, March 2026". `conversations` are the draft's.
    static func addition(joining draft: TourDraft, conversations: [ExportConversation], usesDays: Bool,
                         calendar: Calendar = .current, locale: Locale = .current) -> TourJoin.Addition {
        func labelled(_ text: String, writtenOn: Date?) -> String {
            Self.labelled(text, source: draft.source, date: writtenOn ?? draft.plannedOn, calendar: calendar, locale: locale)
        }
        var documents: [ProjectBundle.BundledDocument] = []
        var stops: [TourStop] = []
        var others = draft.documents
        if usesDays && !draft.stops.isEmpty {
            for (index, stop) in draft.stops.enumerated() {
                let id = "join-stop-\(index + 1)"
                let title = draft.madeTitle(of: index)
                documents.append(.init(name: title, sourceType: sourceType, text: labelled(stop.text, writtenOn: nil), id: id))
                stops.append(TourStop(title: title, date: stop.date, documentIds: [id]))
            }
        } else if !draft.stops.isEmpty {
            let mine = conversations.filter { draft.conversationIDs.contains($0.id) }
            let planConversation = draft.conversationIDs.first
            others = TourDraftBuilder.wholeDocuments(mine, fallbackName: draft.madeName).map { found in
                var document = found.document
                if found.conversationID == planConversation {
                    document.name = planName(draft.source, date: document.writtenOn ?? draft.plannedOn,
                                             calendar: calendar, locale: locale)
                }
                return document
            }
        }
        for (index, document) in others.enumerated()
        where !document.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            documents.append(.init(name: document.name, sourceType: sourceType,
                                   text: labelled(document.text, writtenOn: document.writtenOn),
                                   id: "join-document-\(index + 1)"))
        }
        return TourJoin.Addition(documents: documents, stops: stops)
    }

    /// A document's text with its first line, the source and when it was written.
    static func labelled(_ text: String, source: ExportArchiveReader.Kind, date: Date?,
                         calendar: Calendar = .current, locale: Locale = .current) -> String {
        sourceLine(source, date: date, calendar: calendar, locale: locale) + "\n\n" + text
    }

    /// "Plan from Claude, March 2026": a plan whose days a tour did not take, kept as a document.
    static func planName(_ source: ExportArchiveReader.Kind, date: Date?, calendar: Calendar = .current,
                         locale: Locale = .current) -> String {
        guard let date else {
            switch source {
            case .chatGPT:
                return String(localized: "Plan from ChatGPT",
                              comment: "Name of a document: a trip plan from an old ChatGPT conversation whose days were not used as the tour's stops. Its date is unknown. 'ChatGPT' is a product name.")
            case .claude:
                return String(localized: "Plan from Claude",
                              comment: "Name of a document: a trip plan from an old Claude conversation whose days were not used as the tour's stops. Its date is unknown. 'Claude' is a product name.")
            }
        }
        let monthAndYear = self.monthAndYear(date, calendar: calendar, locale: locale)
        switch source {
        case .chatGPT:
            return String(localized: "Plan from ChatGPT, \(monthAndYear)",
                          comment: "Name of a document: a trip plan from an old ChatGPT conversation whose days were not used as the tour's stops, with when it was written as a month and year (\"March 2026\"). 'ChatGPT' is a product name.")
        case .claude:
            return String(localized: "Plan from Claude, \(monthAndYear)",
                          comment: "Name of a document: a trip plan from an old Claude conversation whose days were not used as the tour's stops, with when it was written as a month and year (\"March 2026\"). 'Claude' is a product name.")
        }
    }

    /// "March 2026", in the wearer's language.
    static func monthAndYear(_ date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return formatter.string(from: date)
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
        let monthAndYear = self.monthAndYear(date, calendar: calendar, locale: locale)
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
    /// The tours already here, for joining one (Plan NZ P6). Nil offers no join.
    var tours: TourJoinStore?
    /// Whether a trip already in a tour opens the tour's own screen, which needs the app's state.
    /// Off in the UI test, which opens a summary of the tour instead.
    var opensTourScreen = false

    /// The app's own: `DocumentStore`, the saved personas, and the wearer's configured model
    /// through `LLMService.completeStructured` (one call, no tools, no history). `setTour` saves a
    /// joined tour as the tour's own screen does, so the tour in use follows at once.
    static func live(documentStore: DocumentStore, llm: LLMService,
                     setTour: @escaping @MainActor (TourPlan, String) -> Void) -> AssistantImportProjectMaker {
        AssistantImportProjectMaker(
            make: { bundle in await ProjectExporter.importBundle(bundle, into: documentStore) },
            modelId: { Config.chosenModelId },
            modelAvailability: {
                TourDraftModelFallback.availability(medicalCompliance: Config.hipaaMode,
                                                    provider: Config.activeModel?.llmProvider,
                                                    atSpendCap: llm.timelineSpendCapReached())
            },
            askModel: { request in
                await llm.completeStructured(systemPrompt: request.systemPrompt, userText: request.userText,
                                             jsonSchema: request.schema, toolName: TourDraftModelFallback.Rule.toolName,
                                             maxTokens: TourDraftModelFallback.Rule.maxTokens)
            },
            tours: .live(documentStore: documentStore, setTour: setTour),
            opensTourScreen: true)
    }
}

/// Where a join reads and writes the tours already here (Plan NZ P6): the saved personas, their
/// documents, and the tour's save. The UI test builds one over its own stores.
@MainActor
struct TourJoinStore {
    /// Every saved persona, in the order saved (the newest last).
    var personas: @MainActor () -> [Persona]
    /// Saves each document in the persona's project; returns each document's `id` to the id it
    /// was saved under. One that could not be saved has no entry.
    var addDocuments: @MainActor ([ProjectBundle.BundledDocument], _ personaId: String) async -> [String: String]
    var removeDocuments: @MainActor ([String]) -> Void
    var saveTour: @MainActor (TourPlan, _ personaId: String) -> Void

    static func live(documentStore: DocumentStore,
                     setTour: @escaping @MainActor (TourPlan, String) -> Void) -> TourJoinStore {
        TourJoinStore(
            personas: { Config.savedPersonas },
            addDocuments: { documents, personaId in
                var saved: [String: String] = [:]
                for document in documents {
                    guard let id = document.id,
                          let ref = await documentStore.ingest(name: document.name, text: document.text,
                                                               sourceType: document.sourceType, namespace: personaId)
                    else { continue }
                    saved[id] = ref.id
                }
                return saved
            },
            removeDocuments: { ids in ids.forEach { documentStore.forget(documentId: $0) } },
            saveTour: setTour)
    }
}
