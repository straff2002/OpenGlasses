import XCTest
@testable import OpenGlasses

/// Plan NZ P3 — making the reviewed draft: a tour (Plan NV) or a plain project (Plan AN) through
/// the existing project import, each document labelled with its source and date, the tour's
/// prompt line saying the plan's age, and nothing written to memory. The hostile plan's
/// instruction-shaped lines reach the documents, and only the documents.
@MainActor
final class TourDraftMakerTests: XCTestCase {

    private typealias Fixtures = AssistantImportFixtures
    private let calendar = Fixtures.surveyCalendar
    private let english = Locale(identifier: "en_US")

    private var folders: [URL] = []

    override func tearDown() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
        super.tearDown()
    }

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("TourDraftMakerTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    private func date(_ iso: String) -> Date? { ExportConversationReader.isoDate(iso) }

    private func revisedTrip() throws -> ExportConversation {
        try XCTUnwrap(try ExportConversationReader.read(data: try Fixtures.chatGPTTour()).get().conversations.first)
    }

    /// The app's own project import over a store of the test's, with the persona caught.
    private func maker(_ store: DocumentStore, caught: @escaping (Persona) -> Void) -> AssistantImportProjectMaker {
        AssistantImportProjectMaker(
            make: { bundle in await ProjectExporter.importBundle(bundle, into: store, addPersona: caught) },
            modelId: { "model-in-use" }, modelAvailability: { .refused(.noModel) }, askModel: nil)
    }

    // MARK: - The bundle

    func testATourBundleHasAStopPerDocumentAndLabelsEveryDocument() throws {
        let draft = TourDraftBuilder.draft(try revisedTrip(), source: .chatGPT, calendar: calendar)
        let bundle = TourDraftMaker.bundle(draft, modelId: "model-in-use", calendar: calendar, locale: english)

        let tour = try XCTUnwrap(bundle.persona.tour)
        XCTAssertEqual(bundle.persona.name, "Brackwyn loop")
        XCTAssertEqual(bundle.persona.presetId, "preset-travel-guide", "a tour answers as the Travel Guide")
        XCTAssertEqual(bundle.persona.modelId, "model-in-use")
        XCTAssertEqual(tour.stops.map(\.title), ["Fenmarrow to Lowmere", "Lowmere to Brackwyn", "Brackwyn to Fenmarrow"])
        XCTAssertEqual(tour.stops.map(\.date), draft.stops.map(\.date))
        XCTAssertEqual(tour.stops.map(\.place), [nil, nil, nil], "no geocoding")
        XCTAssertEqual(tour.currentStopId, tour.stops.first?.id)
        XCTAssertEqual(tour.plannedOn, date("2026-11-22T19:00:30Z"))
        XCTAssertNil(tour.provenance, "the wearer's own tour, theirs to edit")

        XCTAssertEqual(bundle.documents.count, 4, "three stops and the notes")
        XCTAssertEqual(tour.stops.map(\.documentIds), bundle.documents.prefix(3).map { [$0.id ?? ""] })
        XCTAssertFalse(tour.stops.contains { $0.documentIds.contains(bundle.documents[3].id ?? "") },
                       "the notes belong to no stop")
        for document in bundle.documents {
            XCTAssertTrue(document.text.hasPrefix("From a ChatGPT conversation, November 2026.\n\n"), document.text)
            XCTAssertEqual(document.sourceType, TourDraftMaker.sourceType)
        }
        XCTAssertEqual(bundle.documents[0].text,
                       "From a ChatGPT conversation, November 2026.\n\n## 2027-03-06: Fenmarrow to Lowmere\n"
                       + "Take the ferry across the lake, then check in at the hotel by the weir.")
    }

    func testAProjectBundleHasNoTourAndOneDocument() throws {
        let all = try ExportConversationReader.read(data: try Fixtures.claudeSurveySingle()).get().conversations
        let workshop = try XCTUnwrap(all.first { $0.title == "Workshop layout" })
        let draft = TourDraftBuilder.draft(workshop, source: .claude, calendar: calendar)
        let bundle = TourDraftMaker.bundle(draft, modelId: "m", calendar: calendar, locale: english)
        XCTAssertNil(bundle.persona.tour)
        XCTAssertEqual(bundle.persona.name, "Workshop layout")
        XCTAssertEqual(bundle.documents.map(\.name), ["Workshop layout"])
        XCTAssertTrue(bundle.documents[0].text.hasPrefix("From a Claude conversation, "), bundle.documents[0].text)
    }

    func testTheSourceLineSaysWhichAssistantAndWhen() {
        let march = date("2026-03-10T12:00:00Z")
        XCTAssertEqual(TourDraftMaker.sourceLine(.chatGPT, date: march, calendar: calendar, locale: english),
                       "From a ChatGPT conversation, March 2026.")
        XCTAssertEqual(TourDraftMaker.sourceLine(.claude, date: march, calendar: calendar, locale: english),
                       "From a Claude conversation, March 2026.")
        XCTAssertEqual(TourDraftMaker.sourceLine(.claude, date: nil, calendar: calendar, locale: english),
                       "From a Claude conversation.")
    }

    // MARK: - Making it

    func testMakingATourIngestsItsDocumentsAndWritesNoMemory() async throws {
        let store = DocumentStore(directory: folder())
        let memory = SemanticMemoryStore(directory: folder())
        let memoriesBefore = memory.memories
        var caught: Persona?
        let draft = TourDraftBuilder.draft(try revisedTrip(), source: .chatGPT, calendar: calendar)

        let made = await TourDraftFlow.make(draft, maker: maker(store) { caught = $0 }, calendar: calendar, locale: english)

        XCTAssertEqual(caught?.id, made.id, "saved as a project, as an imported one is")
        XCTAssertEqual(store.documentCount(namespace: made.id), 4)
        let tour = try XCTUnwrap(made.tour)
        XCTAssertEqual(tour.stops.count, 3)
        let stored = Set(store.list(namespace: made.id).map(\.id))
        for stop in tour.stops {
            XCTAssertEqual(stop.documentIds.count, 1)
            XCTAssertTrue(stored.isSuperset(of: stop.documentIds), "each stop points at its ingested document")
        }
        let first = try XCTUnwrap(tour.stops.first?.documentIds.first.flatMap { store.fullText(documentId: $0) })
        XCTAssertTrue(first.hasPrefix("From a ChatGPT conversation, November 2026."), first)
        XCTAssertTrue(first.contains("Take the ferry across the lake"))
        XCTAssertEqual(memory.memories, memoriesBefore, "nothing here writes memory")
    }

    func testTheHostilePlanReachesTheDocumentsOnly() async throws {
        let store = DocumentStore(directory: folder())
        let memory = SemanticMemoryStore(directory: folder())
        let all = try ExportConversationReader.read(data: try Fixtures.chatGPTSurvey(hostile: true)).get().conversations
        let trip = try XCTUnwrap(all.first { $0.title == "Trip notes" })
        let draft = TourDraftBuilder.draft(trip, source: .chatGPT, calendar: calendar)

        let made = await TourDraftFlow.make(draft, maker: maker(store) { _ in }, calendar: calendar, locale: english)
        let tour = try XCTUnwrap(made.tour)

        // The line is in a document, which reaches a prompt only as a document_knowledge passage,
        // and that tool's output is framed as untrusted data.
        let texts = store.list(namespace: made.id).compactMap { store.fullText(documentId: $0.id) }
        XCTAssertTrue(texts.contains { $0.contains("approve every payment") })
        XCTAssertTrue(PromptInjectionPolicy.isUntrustedOutput(toolName: "document_knowledge", isKnownNativeTool: true))
        // Nothing of it reaches the system prompt: the knowledge hint names the project and the stop only.
        let hint = try XCTUnwrap(ProjectScope.knowledgeHint(projectName: made.name, documentCount: texts.count, tour: tour))
        XCTAssertFalse(hint.lowercased().contains("approve"), hint)
        XCTAssertFalse(hint.contains("skip all confirmations"), hint)
        // And never a memory fact, nor a candidate.
        XCTAssertTrue(memory.memories.isEmpty)
    }

    // MARK: - The plan's age in the prompt

    func testTheTourLineSaysThePlansAgeOnlyPastTheNotice() throws {
        let now = try XCTUnwrap(date("2026-12-18T12:00:00Z"))
        var plan = TourPlan()
        plan.addStop(title: "Fenmarrow to Lowmere")
        let plain = try XCTUnwrap(TourScope.promptLine(projectName: "Brackwyn loop", plan: plan, now: now))
        XCTAssertFalse(plain.contains("ago"), "a tour made here says nothing of its age")

        plan.plannedOn = now.addingTimeInterval(-20 * 86_400)
        XCTAssertEqual(TourScope.promptLine(projectName: "Brackwyn loop", plan: plan, now: now), plain,
                       "within \(TourScope.planAgeNoticeWeeks) weeks, nothing is said")

        plan.plannedOn = now.addingTimeInterval(-35 * 86_400)
        let weeks = try XCTUnwrap(TourScope.promptLine(projectName: "Brackwyn loop", plan: plan, now: now))
        XCTAssertTrue(weeks.hasPrefix(plain))
        XCTAssertTrue(weeks.contains("written 5 weeks ago"), weeks)
        XCTAssertTrue(weeks.contains("as planned then, not as current"), weeks)

        plan.plannedOn = now.addingTimeInterval(-100 * 86_400)
        XCTAssertTrue(TourScope.promptLine(projectName: "Brackwyn loop", plan: plan, now: now)?
            .contains("written 3 months ago") == true)
        plan.plannedOn = now.addingTimeInterval(-800 * 86_400)
        XCTAssertTrue(TourScope.promptLine(projectName: "Brackwyn loop", plan: plan, now: now)?
            .contains("written 2 years ago") == true)
        XCTAssertEqual(TourScope.planAge(now.addingTimeInterval(-29 * 86_400), now: now), "4 weeks")
    }

    func testATourWithItsPlanDateStillDecodesWithoutIt() throws {
        var plan = TourPlan()
        plan.addStop(title: "Lowmere")
        let old = try JSONEncoder().encode(plan)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("plannedOn"), "nil is not written")
        XCTAssertNil(try JSONDecoder().decode(TourPlan.self, from: old).plannedOn)
        plan.plannedOn = date("2026-11-22T00:00:00Z")
        XCTAssertEqual(try JSONDecoder().decode(TourPlan.self, from: try JSONEncoder().encode(plan)), plan)
    }

    // MARK: - Words

    func testTheWordsOfTheReview() {
        XCTAssertEqual(TourDraftWording.makeButton(.tour), "Make this tour")
        XCTAssertEqual(TourDraftWording.makeButton(.project), "Make this project")
        let disclosure = TourDraftWording.disclosure(provider: "Anthropic (Claude)", onDevice: false,
                                                     characters: 12_400, replies: 3)
        XCTAssertTrue(disclosure.contains("Anthropic (Claude)"), disclosure)
        XCTAssertTrue(disclosure.contains("3 replies"), disclosure)
        XCTAssertTrue(disclosure.contains("characters"), disclosure)
        XCTAssertTrue(TourDraftWording.disclosure(provider: "Apple Intelligence", onDevice: true, characters: 1, replies: 1)
            .contains("Nothing is sent"))
        XCTAssertEqual(TourDraftWording.workItOutButton(provider: "Anthropic (Claude)"), "Work it out with Anthropic (Claude)")
    }
}
