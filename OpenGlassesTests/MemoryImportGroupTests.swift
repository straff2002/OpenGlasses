import XCTest
@testable import OpenGlasses

/// Plan NZ P1 — the Memory screen's import groups: facts an import kept are listed under that
/// import and not among the everyday groups; after a Keep the screen shows that import alone; and
/// "Remove everything from this import" takes the whole import back, after a confirmation.
///
/// Headless, over a store in a temp folder; the wearer's memory is never touched.
@MainActor
final class MemoryImportGroupTests: XCTestCase {

    private var dir: URL!
    private var memory: SemanticMemoryStore!

    private let paste = """
    - Rides a blue road bike to work.
    - Has a dog called Pip.
    - Grows tomatoes in the back garden.
    """

    override func setUp() {
        super.setUp()
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MemoryImportGroup_\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        memory = SemanticMemoryStore(directory: dir)
    }

    override func tearDown() {
        memory = nil
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    private func services() -> MemoryFactServices {
        var erasure = SubjectErasureCoordinator.Stores()
        erasure.semanticMemory = memory
        return MemoryFactServices(stores: MemoryFactStores(semantic: memory),
                                  coordinator: SubjectErasureCoordinator(stores: erasure))
    }

    /// Keeps the paste's default ticks through the screen's own session and returns the import.
    @discardableResult
    private func keepPaste(_ model: MemoryScreenModel) throws -> (importID: String, counts: ImportApplier.Counts) {
        let session = try XCTUnwrap(model.importSession)
        let review = session.review(PastedMemoryParser.parse(paste).candidates)
        let kept = session.keep(review, ticked: review.defaultTicks)
        XCTAssertGreaterThan(kept.counts.written, 0)
        model.reload()
        return kept
    }

    func testTheScreenOffersTheImportOnlyWithAStoreAndOnTheWholeList() {
        let model = services().makeScreenModel()
        model.reload()
        XCTAssertNotNil(model.importSession)
        XCTAssertTrue(model.offersImport)
        model.query = "bike"
        XCTAssertFalse(model.offersImport, "not while searching")

        let noStore = MemoryFactServices(stores: MemoryFactStores(),
                                         coordinator: SubjectErasureCoordinator(stores: .init()))
            .makeScreenModel()
        XCTAssertNil(noStore.importSession)
        XCTAssertFalse(noStore.offersImport)
    }

    func testImportedFactsAreGroupedByImportAndNotAmongTheEverydayGroups() throws {
        XCTAssertTrue(memory.rememberGlobal("favourite tea", value: "earl grey", origin: .toldMe))
        let model = services().makeScreenModel()
        let kept = try keepPaste(model)

        XCTAssertEqual(model.importGroups.map(\.importID), [kept.importID])
        XCTAssertEqual(model.importGroups.first?.facts.count, kept.counts.written)
        XCTAssertTrue(model.importGroups.first?.facts.allSatisfy { $0.origin == .imported } == true)
        let everyday = model.sections.flatMap(\.facts)
        XCTAssertEqual(everyday.map(\.correctableValue), ["earl grey"])
        XCTAssertTrue(everyday.allSatisfy { MemoryScreenModel.importID(of: $0) == nil })
    }

    func testAnImportIDIsReadOnlyFromAnImportedFactsSourceRef() throws {
        XCTAssertTrue(memory.rememberGlobal("favourite tea", value: "earl grey", origin: .toldMe))
        let model = services().makeScreenModel()
        let kept = try keepPaste(model)
        let imported = try XCTUnwrap(model.importGroups.first?.facts.first)
        XCTAssertEqual(MemoryScreenModel.importID(of: imported), kept.importID)
        let told = try XCTUnwrap(model.sections.first?.facts.first)
        XCTAssertNil(MemoryScreenModel.importID(of: told))
    }

    func testAfterAKeepTheScreenShowsThatImportAlone() throws {
        XCTAssertTrue(memory.rememberGlobal("favourite tea", value: "earl grey", origin: .toldMe))
        let model = services().makeScreenModel()
        let first = try keepPaste(model)
        XCTAssertTrue(memory.rememberGlobal("home city", value: "Kettle Bay", origin: .toldMe))
        model.reload()

        model.query = "tea"
        model.showImport(first.importID)
        XCTAssertEqual(model.query, "", "showing an import clears the search")
        XCTAssertTrue(model.sections.isEmpty, "nothing else is listed")
        XCTAssertEqual(model.importGroups.map(\.importID), [first.importID])
        XCTAssertFalse(model.offersImport)
        XCTAssertFalse(model.showsNoResults)

        model.showEverything()
        XCTAssertNil(model.importFilter)
        XCTAssertFalse(model.sections.isEmpty)
    }

    func testRemovingAnImportAsksFirstThenTakesItAllBack() throws {
        XCTAssertTrue(memory.rememberGlobal("favourite tea", value: "earl grey", origin: .toldMe))
        let model = services().makeScreenModel()
        let kept = try keepPaste(model)
        model.showImport(kept.importID)
        let group = try XCTUnwrap(model.importGroups.first)

        model.requestRemoveImport(group)
        XCTAssertEqual(model.pendingImportRemoval, group, "nothing goes before the confirmation")
        XCTAssertEqual(model.importGroups.count, 1)
        XCTAssertTrue(MemoryScreenModel.removeImportMessage(group).contains("\(group.facts.count)"),
                      "the confirmation says how many facts it removes")

        model.cancelRemoveImport()
        XCTAssertNil(model.pendingImportRemoval)
        XCTAssertEqual(model.importGroups.count, 1)

        model.requestRemoveImport(group)
        let removal = try XCTUnwrap(model.confirmRemoveImport())
        XCTAssertEqual(removal.facts, kept.counts.written)
        XCTAssertEqual(model.lastImportRemoval, removal)
        XCTAssertNil(model.pendingImportRemoval)
        XCTAssertNil(model.importFilter, "the screen goes back to everything")
        XCTAssertTrue(model.importGroups.isEmpty)
        XCTAssertEqual(model.sections.flatMap(\.facts).map(\.correctableValue), ["earl grey"],
                       "what the wearer said themselves stays")
    }
}
