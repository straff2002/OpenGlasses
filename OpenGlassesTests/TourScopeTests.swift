import XCTest
@testable import OpenGlasses

/// Plan NV P0: a tour's stops, the current stop first among close matches, every passage labelled
/// with its stop, and a tour that survives export and import. On an invented trip.
final class TourScopeTests: XCTestCase {

    private struct Hit: Equatable { let doc: String; let sim: Float }

    private let tour = TourPlan(stops: [
        TourStop(id: "d1", title: "Day 1, Vatican", documentIds: ["vatican", "shared"]),
        TourStop(id: "d2", title: "Day 2, Colosseum and Forum", documentIds: ["colosseum", "shared"]),
        TourStop(id: "d3", title: "Day 3, Pantheon", documentIds: [])
    ], currentStopId: "d2")

    private func rank(_ hits: [Hit], limit: Int = 4, in plan: TourPlan? = nil) -> [Hit] {
        TourScope.rank(hits, limit: limit, in: plan ?? tour, documentId: \.doc, similarity: \.sim)
    }

    // MARK: - The current stop

    func testTheCurrentStopIsTheNamedOneElseTheFirst() {
        XCTAssertEqual(tour.currentStop?.id, "d2")
        XCTAssertEqual(tour.currentPosition, 2)
        var unknown = tour
        unknown.currentStopId = "gone"
        XCTAssertEqual(unknown.currentStop?.id, "d1")
        XCTAssertNil(TourPlan().currentStop)
        XCTAssertNil(TourPlan().currentPosition)
    }

    // MARK: - Ranking

    func testAnAnswerOnlyAnotherStopHasStillComesBack() {
        let ranked = rank([Hit(doc: "colosseum", sim: 0.31), Hit(doc: "vatican", sim: 0.72)], limit: 1)
        XCTAssertEqual(ranked, [Hit(doc: "vatican", sim: 0.72)])
    }

    func testTheCurrentStopLeadsAmongCloseMatches() {
        let ranked = rank([Hit(doc: "vatican", sim: 0.62), Hit(doc: "colosseum", sim: 0.60)])
        XCTAssertEqual(ranked.map(\.doc), ["colosseum", "vatican"])
    }

    func testTheBonusNeverBeatsAClearlyBetterPassage() {
        let ranked = rank([Hit(doc: "vatican", sim: 0.70), Hit(doc: "colosseum", sim: 0.60)])
        XCTAssertEqual(ranked.map(\.doc), ["vatican", "colosseum"])
    }

    func testTiesKeepTheirOrderAndTheLimitHolds() {
        let hits = [Hit(doc: "a", sim: 0.5), Hit(doc: "b", sim: 0.5), Hit(doc: "c", sim: 0.5)]
        XCTAssertEqual(rank(hits, limit: 2).map(\.doc), ["a", "b"])
        XCTAssertTrue(rank(hits, limit: 0).isEmpty)
    }

    func testTheFetchLimitWidensThenCaps() {
        XCTAssertEqual(TourScope.fetchLimit(for: 4), 12)
        XCTAssertEqual(TourScope.fetchLimit(for: 10), 30)
        XCTAssertEqual(TourScope.fetchLimit(for: 0), 3)
    }

    // MARK: - Labels and the prompt

    func testEachPassageNamesItsStop() {
        XCTAssertEqual(TourScope.label(forDocument: "colosseum", in: tour), "current stop: Day 2, Colosseum and Forum")
        XCTAssertEqual(TourScope.label(forDocument: "vatican", in: tour), "stop: Day 1, Vatican")
        XCTAssertNil(TourScope.label(forDocument: "loose", in: tour))
    }

    func testADocumentInTheCurrentStopAndAnotherIsLabelledCurrent() {
        XCTAssertEqual(TourScope.label(forDocument: "shared", in: tour), "current stop: Day 2, Colosseum and Forum")
        var dayOne = tour
        dayOne.currentStopId = "d3"
        XCTAssertEqual(TourScope.label(forDocument: "shared", in: dayOne),
                       "stop: Day 1, Vatican, Day 2, Colosseum and Forum")
    }

    func testThePromptNamesTheTourAndTheCurrentStop() throws {
        let line = try XCTUnwrap(TourScope.promptLine(projectName: "Rome", plan: tour))
        XCTAssertTrue(line.contains("\"Rome\""), line)
        XCTAssertTrue(line.contains("2 of 3"), line)
        XCTAssertTrue(line.contains("Day 2, Colosseum and Forum"), line)
        XCTAssertNil(TourScope.promptLine(projectName: "Rome", plan: TourPlan()))
    }

    func testTheKnowledgeHintCarriesTheTourLineOnlyForATour() throws {
        let plain = try XCTUnwrap(ProjectScope.knowledgeHint(projectName: "Rome", documentCount: 2))
        XCTAssertFalse(plain.contains("tour"))
        let toured = try XCTUnwrap(ProjectScope.knowledgeHint(projectName: "Rome", documentCount: 2, tour: tour))
        XCTAssertTrue(toured.hasPrefix(plain), "the tour line is added, nothing else changes")
        XCTAssertTrue(toured.contains("current stop is 2 of 3"))
        XCTAssertNil(ProjectScope.knowledgeHint(projectName: "Rome", documentCount: 0, tour: tour))
    }

    // MARK: - Documents that come and go

    func testADeletedDocumentDropsOutAndItsStopStays() {
        let kept = tour.keepingOnly(documentIds: ["vatican"])
        XCTAssertEqual(kept.stops.map(\.documentIds), [["vatican"], [], []])
        XCTAssertEqual(kept.stops.count, 3)
        XCTAssertEqual(kept.currentStopId, "d2")
    }

    func testRemappingFollowsNewIdsAndDropsWhatDidNotArrive() {
        let moved = tour.remappingDocumentIds(["vatican": "v2", "shared": "s2"])
        XCTAssertEqual(moved.stops.map(\.documentIds), [["v2", "s2"], ["s2"], []])
    }

    // MARK: - Saved personas

    func testAPersonaSavedBeforeToursDecodesWithNone() throws {
        let legacy = """
        {"id":"p","name":"Guide","wakePhrase":"hey guide","alternativeWakePhrases":[],
         "modelId":"m","presetId":"p","enabled":true}
        """
        let persona = try JSONDecoder().decode(Persona.self, from: Data(legacy.utf8))
        XCTAssertNil(persona.tour)
    }

    private func persona(_ id: String, tour: TourPlan?) -> Persona {
        var p = Persona(id: id, name: "Rome", wakePhrase: "hey rome", alternativeWakePhrases: [],
                        modelId: "m", presetId: "p", enabled: true)
        p.tour = tour
        return p
    }

    func testABundleKeepsTheStops() throws {
        let bundle = ProjectBundle(persona: persona("src", tour: tour),
                                   documents: [.init(name: "Vatican", sourceType: "file", text: "t", id: "vatican")])
        let decoded = try ProjectBundleCodec.decode(try ProjectBundleCodec.encode(bundle))
        XCTAssertEqual(decoded.persona.tour, tour)
        XCTAssertEqual(decoded.documents.first?.id, "vatican")
    }

    func testABundleMadeBeforeToursDecodesWithNoDocumentIds() throws {
        let legacy = """
        {"version":1,"persona":{"id":"p","name":"Guide","wakePhrase":"hey guide","alternativeWakePhrases":[],
         "modelId":"m","presetId":"p","enabled":true},
         "documents":[{"name":"Notes","sourceType":"text","text":"hello"}]}
        """
        let bundle = try ProjectBundleCodec.decode(Data(legacy.utf8))
        XCTAssertNil(bundle.documents.first?.id)
        XCTAssertNil(bundle.persona.tour)
    }

    // MARK: - Over a real store

    @MainActor
    private func makeStore() -> DocumentStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return DocumentStore(directory: dir)
    }

    private let vaticanText = """
    Day one starts at the Vatican Museums. Book the first entry slot. Walk through the Gallery of Maps \
    to the Raphael Rooms, then the Sistine Chapel, where Michelangelo painted the ceiling between 1508 \
    and 1512 and the Last Judgement on the altar wall decades later.
    """
    private let colosseumText = """
    Day two is ancient Rome. The Colosseum opened in 80 AD under Titus and held about fifty thousand \
    spectators for gladiator games. From the arena walk down the Sacred Way into the Roman Forum and \
    up the Palatine Hill, where the emperors built their palaces.
    """

    @MainActor
    func testAnImportedTourPointsAtTheImportedDocuments() async throws {
        let store = makeStore()
        let vaticanRef = await store.ingest(name: "Vatican", text: vaticanText, namespace: "src")
        let vatican = try XCTUnwrap(vaticanRef)
        let colosseumRef = await store.ingest(name: "Colosseum", text: colosseumText, namespace: "src")
        let colosseum = try XCTUnwrap(colosseumRef)
        let plan = TourPlan(stops: [TourStop(id: "d1", title: "Day 1", documentIds: [vatican.id]),
                                    TourStop(id: "d2", title: "Day 2", documentIds: [colosseum.id])],
                            currentStopId: "d2")

        let bundle = ProjectExporter.makeBundle(persona: persona("src", tour: plan), store: store)
        let imported = await ProjectExporter.importBundle(bundle, into: store, newId: "dst", addPersona: { _ in })

        let names = Dictionary(uniqueKeysWithValues: store.list(namespace: "dst").map { ($0.id, $0.name) })
        let stops = try XCTUnwrap(imported.tour?.stops)
        XCTAssertEqual(stops.map { $0.documentIds.compactMap { names[$0] } }, [["Vatican"], ["Colosseum"]])
        XCTAssertEqual(imported.tour?.currentStopId, "d2")
    }

    @MainActor
    func testTheToolLabelsAPassageFromAnotherStop() async throws {
        let store = makeStore()
        let vaticanRef = await store.ingest(name: "Vatican", text: vaticanText, namespace: "rome")
        let vatican = try XCTUnwrap(vaticanRef)
        let colosseumRef = await store.ingest(name: "Colosseum", text: colosseumText, namespace: "rome")
        let colosseum = try XCTUnwrap(colosseumRef)
        let plan = TourPlan(stops: [TourStop(id: "d1", title: "Day 1, Vatican", documentIds: [vatican.id]),
                                    TourStop(id: "d2", title: "Day 2, Colosseum", documentIds: [colosseum.id])],
                            currentStopId: "d2")
        var tool = DocumentRAGTool()
        tool.documentStore = store
        tool.activeNamespace = { "rome" }
        tool.tourForProject = { $0 == "rome" ? plan : nil }

        let result = try await tool.execute(args: ["action": "query", "query": "Who painted the Sistine Chapel ceiling?", "limit": 1])
        XCTAssertTrue(result.contains("From \"Vatican\""), result)
        XCTAssertTrue(result.contains("stop: Day 1, Vatican"), result)
    }
}
