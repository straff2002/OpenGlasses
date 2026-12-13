import Combine
import PDFKit
import UIKit
import XCTest
@testable import OpenGlasses

/// Plan EK P2 — the drawing reaches the model as a picture and the technician as a page.
///
/// The end-to-end cases install a vault holding a PDF whose pages carry real type (a prose page and
/// a wiring-diagram page) plus a text manual that cites a figure it has no page for, then drive the
/// shipped extractor, store, session, tool, attachment decision, renderer, presenter and lens cue.
/// No provider is called: the decision `LLMService` makes is the function tested here, and the
/// sheet's content is decided by `ManualFigurePresenter` without SwiftUI.
@MainActor
final class ManualFigureTests: XCTestCase {

    private var tempRoot: URL!
    private var previousEntitlement: FieldAssistEntitlementProvider!
    private static let vaultId = "manual_figure_test"

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ManualFigureTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()
    }

    override func tearDown() {
        VaultImporter.uninstall(id: Self.vaultId)
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        try? FileManager.default.removeItem(at: tempRoot)
        UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled")
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    // MARK: - Fixtures

    /// A line of a fixture page: the words, their point size, and whether they are bold. Same shape
    /// as `ManualStructureTests`' builder — a PDF that carries type is the only fixture that
    /// exercises the diagram rule at all.
    private struct Line {
        let text: String
        let size: CGFloat
        let bold: Bool
        init(_ text: String, size: CGFloat = 10, bold: Bool = false) {
            self.text = text
            self.size = size
            self.bold = bold
        }
    }

    private func makeTypedPDF(at url: URL, pages: [[Line]]) {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 460, height: 700))
        let data = renderer.pdfData { context in
            for page in pages {
                context.beginPage()
                var y: CGFloat = 24
                for line in page {
                    let font = UIFont(name: line.bold ? "Helvetica-Bold" : "Helvetica", size: line.size)
                        ?? UIFont.systemFont(ofSize: line.size)
                    NSAttributedString(string: line.text, attributes: [.font: font, .foregroundColor: UIColor.black])
                        .draw(at: CGPoint(x: 24, y: y))
                    y += line.size + 6
                }
            }
        }
        try? data.write(to: url)
    }

    /// Page 1 prose under bold headings; page 2 a drawing — a bold caption over labels set below
    /// body size, with no sentence in it.
    private var manualPages: [[Line]] {
        [[
            Line("Turning Off Gas to Unit", bold: true),
            Line("Close the manual gas valve upstream of the union before starting."),
            Line("Wait five minutes for any accumulated gas to clear the cabinet."),
            Line("Check the union for leaks with a soap solution once the gas is back on."),
            Line("The blower door must be closed for the unit to run at all."),
            Line("A hard lockout is cleared by cycling the thermostat or the power."),
            Line("Record the manifold pressure before and after any adjustment is made.")
        ], [
            Line("FIGURE 3", bold: true),
            Line("INTEGRATED CONTROL WIRING", bold: true),
            Line("W1 LOW STAGE HEAT", size: 8),
            Line("W2 HIGH STAGE HEAT", size: 8),
            Line("G FAN", size: 8),
            Line("Y1 LOW STAGE COOL", size: 8),
            Line("Y2 HIGH STAGE COOL", size: 8),
            Line("C THERMOSTAT COMMON", size: 8),
            Line("R 24VAC POWER", size: 8),
            Line("DS DEHUMIDIFICATION", size: 8),
            Line("O HEAT PUMP REVERSING VALVE", size: 8),
            Line("LGWP1 LOW GWP SENSOR ONE", size: 8),
            Line("HUM 120 VAC OUTPUT", size: 8),
            Line("1+ DATA HIGH CONNECTION", size: 8),
            Line("C 24VAXC COMMON", size: 8)
        ]]
    }

    /// The other route: a manual imported as extracted text. It cites a figure and has no page.
    /// The caption opens the page, because a chunk takes its figure from its first sentence (EK P1).
    private static let textManual = """
    Page 3

    ### Figure 9 — Integrated Control

    Terminal W951 drives the low stage heat relay and is the first thing to check on a no heat call.
    """

    private func makeStore() -> DocumentStore {
        let dir = tempRoot.appendingPathComponent("store-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return DocumentStore(directory: dir)
    }

    /// Install a vault and start a session on it, with everything ingested. `withTextManual`
    /// adds the second route — a manual imported as extracted text, which cites a figure it has
    /// no page for; the staging cases leave it out so what a turn retrieves is unambiguous.
    private func startSession(store: DocumentStore, withTextManual: Bool = true) async throws -> FieldSessionService {
        let dir = tempRoot.appendingPathComponent("vault-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let docs = dir.appendingPathComponent("documents", isDirectory: true)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        var documents = [VaultDocument(file: "install.pdf", title: "Fixture Installation Instructions", kind: "install_guide")]
        if withTextManual {
            documents.append(VaultDocument(file: "notes.txt", title: "Fixture Field Notes", kind: "service_manual"))
        }
        let manifest = VaultManifest(id: Self.vaultId, name: "Figure Test", version: "1.0.0",
                                     files: ["safety.md"], proceduresDir: nil,
                                     documentsDir: "documents", documents: documents,
                                     gating: .init(iap: "enterprise"),
                                     promptRules: ["Never fabricate.", "Cite the source."])
        try JSONEncoder().encode(manifest).write(to: dir.appendingPathComponent("manifest.json"))
        try "# Safety\n\nLock out power before opening any panel."
            .write(to: dir.appendingPathComponent("safety.md"), atomically: true, encoding: .utf8)
        makeTypedPDF(at: docs.appendingPathComponent("install.pdf"), pages: manualPages)
        if withTextManual {
            try Self.textManual.write(to: docs.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        }

        let installed = try VaultImporter.install(from: dir)
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        _ = try await VaultImporter.syncDocuments(manifest: installed, into: store)

        let service = FieldSessionService(sessionsRoot: tempRoot.appendingPathComponent("sessions", isDirectory: true))
        service.documentStore = store
        service.retrievalPolicy = RetrievalEvidencePolicy(similarityFloor: 0)
        _ = try service.startSession(vaultId: installed.id, assetId: nil)
        return service
    }

    // MARK: - Staging

    func testATurnAboutTheDrawingStagesItAndAnUnrelatedTurnClearsIt() async throws {
        let store = makeStore()
        let service = try await startSession(store: store, withTextManual: false)

        // A terminal label reaches the drawing by exact-token search, which is the path a wiring
        // question actually takes (a bag of labels embeds to noise and is out of semantic search).
        let context = try XCTUnwrap(service.promptContext(turn: "what does 24VAXC connect to"))
        XCTAssertTrue(context.contains("wiring diagram, Figure 3"), context)
        let staged = try XCTUnwrap(service.stagedFigure, "a wiring question stages its drawing")
        XCTAssertEqual(staged.figure, "Figure 3")
        XCTAssertEqual(staged.page, 2)
        XCTAssertEqual(staged.documentTitle, "Fixture Installation Instructions")
        XCTAssertEqual(staged.sourceFile, "install.pdf")
        XCTAssertEqual(staged.citation, "Fixture Installation Instructions, page 2, Figure 3")
        XCTAssertTrue(staged.hasSourcePage)

        // A question whose evidence names no drawing clears it, so a stale wiring diagram is never
        // attached to an unrelated question.
        _ = service.promptContext(turn: "how long do I wait for the gas to clear the cabinet")
        XCTAssertNil(service.stagedFigure)
        // …but it stays reachable for "show that figure again".
        XCTAssertEqual(service.lastShownFigure?.figure, "Figure 3")
        XCTAssertEqual(service.restageLastFigure()?.figure, "Figure 3")
        XCTAssertEqual(service.stagedFigure?.figure, "Figure 3")
    }

    // MARK: - Turns that run the job

    /// Field report, build 420: "Open a new job 108, equipment Lennox SLP99UH070" opened Table 8 of
    /// the installation manual, because 108 is a cell in it and the job number went to the
    /// exact-token search. Here the drawing's "HUM 120 VAC OUTPUT" label plays the table cell.
    func testOpeningAJobOpensNoPageEvenWhenItsNumberIsOnOne() async throws {
        let store = makeStore()
        let service = try await startSession(store: store, withTextManual: false)

        // The same number as a reading still finds the drawing, so the fixture does reproduce it.
        _ = service.promptContext(turn: "what does the 120 VAC output feed")
        XCTAssertEqual(service.stagedFigure?.figure, "Figure 3", "a bare 120 is a value off the drawing")

        _ = service.promptContext(turn: "Open a new job 120 equipment Figure Test furnace")
        XCTAssertNil(service.stagedFigure, "opening a job asked for no page")
    }

    /// Field report, build 497: "check page 34 of the service manual" searched 34 as a code, and
    /// "why did you open installation, I said page 34" — a request for a page — opened the table
    /// that search found instead. Here the drawing's "120 VAC" label plays the table cell.
    func testANamedPageIsAPlaceNotACodeAndNoOtherPageOpensForIt() async throws {
        let store = makeStore()
        let service = try await startSession(store: store, withTextManual: false)

        let named = try XCTUnwrap(service.promptContext(turn: "show me page 120 of the manual"))
        XCTAssertFalse(named.contains("wiring diagram, Figure 3"), "page 120 is not a search for 120")
        XCTAssertNil(service.stagedFigure)

        // Asked for a page, found the drawing on another one: it does not open.
        _ = service.promptContext(turn: "show me page 5, the one with 24VAXC")
        XCTAssertNil(service.stagedFigure, "the page named was 5; the drawing is on 2")
        // Asked for the drawing's own page: the model is handed it, and the phone waits for
        // manual_figure, which opens a named page — printed or PDF — itself (Plan KR P1).
        _ = service.promptContext(turn: "show me page 2, the one with 24VAXC")
        XCTAssertEqual(service.stagedFigure?.figure, "Figure 3")
        XCTAssertEqual(service.stagedFigure?.presentOnPhone, false)
    }

    func testAJobNumberIsNotSearchedAsACode() async throws {
        let store = makeStore()
        let service = try await startSession(store: store, withTextManual: false)

        // Not a job-management turn: the only thing tying it to the drawing is the job number.
        _ = service.promptContext(turn: "note for job 120, the customer says it hums")
        XCTAssertNil(service.stagedFigure, "a job number is not evidence for a drawing")
    }

    func testAJobTurnThatAlsoAsksStillGetsItsPassagesButNoPage() async throws {
        let store = makeStore()
        let service = try await startSession(store: store, withTextManual: false)

        let context = try XCTUnwrap(service.promptContext(turn: "start a job, what does 24VAXC connect to"))
        XCTAssertTrue(context.contains("wiring diagram, Figure 3"), "the model still reads the drawing")
        XCTAssertNil(service.stagedFigure, "but the phone does not open it unasked")
    }

    func testJobReferencesAreTakenOutAndEverythingElseStays() {
        XCTAssertEqual(ManualTurnScope.removingJobReferences(from: "Open a new job 108 equipment Lennox SLP99UH070"),
                       "Open a new job equipment Lennox SLP99UH070")
        XCTAssertEqual(ManualTurnScope.removingJobReferences(from: "work order #4411, no heat"),
                       "work order no heat")
        XCTAssertEqual(ManualTurnScope.removingJobReferences(from: "Job number 1005-B is on the Lennox"),
                       "Job number is on the Lennox")
        // Nothing reference-shaped after the job word: nothing removed.
        XCTAssertEqual(ManualTurnScope.removingJobReferences(from: "job no heat call"), "job no heat call")
        // A number that is not a job's is a reading or a code, and stays.
        XCTAssertEqual(ManualTurnScope.removingJobReferences(from: "code 108 on the control"),
                       "code 108 on the control")
        XCTAssertEqual(ManualTurnScope.removingJobReferences(from: "max vent length for the 070 with 3 elbows"),
                       "max vent length for the 070 with 3 elbows")
    }

    func testJobManagementIsTheJobBeingRunNotAQuestionThatMentionsIt() {
        for turn in ["Open a new job 108 equipment Lennox SLP99UH070", "start a job",
                     "next job 1007, no heat, Smith Street", "close the job", "this job's finished",
                     "switch to work order 4411", "open ticket 12"] {
            XCTAssertTrue(ManualTurnScope.isJobManagement(turn), turn)
        }
        for turn in ["what's the next step on this job", "what does 24VAXC connect to",
                     "open the blower door", "start the inducer", "note for job 120, the customer says it hums"] {
            XCTAssertFalse(ManualTurnScope.isJobManagement(turn), turn)
        }
    }

    func testSourcePageResolvesForThePDFRouteAndNotForTheTextRoute() async throws {
        let store = makeStore()
        let service = try await startSession(store: store)

        _ = service.promptContext(turn: "what does 24VAXC connect to")
        let drawing = try XCTUnwrap(service.stagedFigure)
        let url = try XCTUnwrap(service.sourcePDFURL(for: drawing), "the PDF route resolves to its baseline page")
        XCTAssertEqual(url.lastPathComponent, "install.pdf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 2)

        _ = service.promptContext(turn: "what is terminal W951 for")
        let cited = try XCTUnwrap(service.stagedFigure, "prose that names a figure stages it too")
        XCTAssertEqual(cited.figure, "Figure 9")
        XCTAssertEqual(cited.sourceFile, "notes.txt")
        XCTAssertFalse(cited.hasSourcePage)
        XCTAssertNil(service.sourcePDFURL(for: cited), "text has no page to open")

        // A document the manifest no longer lists resolves to nothing rather than to some other file.
        let orphan = FieldSessionService.StagedFigure(
            documentId: "gone", documentTitle: "Removed Manual", page: 4,
            figure: "Figure 1", sourceFile: "removed.pdf")
        XCTAssertNil(service.sourcePDFURL(for: orphan))
    }

    // MARK: - The tool

    func testTheToolStagesByFigureByPageAndAgain() async throws {
        let store = makeStore()
        let service = try await startSession(store: store)
        let tool = ManualFigureTool(documentStore: store, sessionService: service)

        // By label, in the form a technician says it: the bare number.
        let byNumber = try await tool.execute(args: ["figure": "3"])
        XCTAssertTrue(byNumber.contains("Fixture Installation Instructions, page 2, Figure 3"), byNumber)
        XCTAssertTrue(byNumber.contains("attached to your next turn as an image"), byNumber)
        XCTAssertEqual(service.stagedFigure?.figure, "Figure 3")

        // By printed page. The drawing on the page outranks anything else stored for it.
        service.stageFigure(nil)
        let byPage = try await tool.execute(args: ["page": 2])
        XCTAssertTrue(byPage.contains("page 2, Figure 3"), byPage)
        XCTAssertEqual(service.stagedFigure?.page, 2)

        // Again, after the turn moved on.
        service.stageFigure(nil)
        let again = try await tool.execute(args: ["again": true])
        XCTAssertTrue(again.contains("Figure 3"), again)
        XCTAssertEqual(service.stagedFigure?.figure, "Figure 3")

        // A figure the manuals do not print.
        let missing = try await tool.execute(args: ["figure": "Figure 404"])
        XCTAssertTrue(missing.contains("No Figure 404"), missing)
        let empty = try await tool.execute(args: [:])
        XCTAssertNil(empty.range(of: "Figure 3"),
                     "an empty call asks for a figure rather than repeating the last one")
    }

    /// Plan KE P2: "show me page 1 and page 2" is two calls. The second joins the first in one sheet
    /// that opens on it, and the next turn starts again.
    func testASecondPageInATurnJoinsTheFirst() async throws {
        let store = makeStore()
        let service = try await startSession(store: store, withTextManual: false)
        let center = ShowSourceCenter()
        center.isAppActive = { true }
        service.sourceCenter = center
        let tool = ManualFigureTool(documentStore: store, sessionService: service, currentUtterance: { nil })
        service.turnSourceID = "turn-1"

        _ = try await tool.execute(args: ["page": 1])
        XCTAssertNil(center.presented, "a first page goes up the way it always did")
        XCTAssertEqual(service.stagedFigure?.page, 1)
        XCTAssertEqual(service.stagedFigure?.presentOnPhone, true)

        let second = try await tool.execute(args: ["page": 2])
        XCTAssertTrue(second.contains("page 2"), second)
        XCTAssertEqual(center.presented?.pages.map(\.page), [1, 2])
        XCTAssertEqual(center.presented?.opening, 1, "the newest is the one on screen")
        XCTAssertEqual(service.stagedFigure?.page, 2, "and the one the model is handed next")
        XCTAssertEqual(service.stagedFigure?.presentOnPhone, false, "the single-page sheet stays down")

        // "Show that again" reopens the newest (Plan KD P3).
        XCTAssertEqual(service.restageLastFigure()?.page, 2)
        XCTAssertEqual(service.stagedFigure?.presentOnPhone, true)

        // The same page again is not a second stop.
        _ = try await tool.execute(args: ["page": 1])
        XCTAssertEqual(center.presented?.pages.map(\.page), [2, 1])

        service.turnSourceID = "turn-2"
        _ = try await tool.execute(args: ["page": 2])
        XCTAssertEqual(center.presented?.pages.map(\.page), [2, 1], "a new turn adds to nothing")
        XCTAssertEqual(service.stagedFigure?.presentOnPhone, true)
    }

    /// Plan KR P1: the search's page, then the page `manual_figure` opened, then three tool rounds
    /// whose rebuilds each put the search's page back. The phone ends on the tool's page, and the
    /// model's picture is never changed by a rebuild.
    func testToolRoundsNeverPutTheSearchsPageBackOverTheToolsPage() async throws {
        let store = makeStore()
        let service = try await startSession(store: store, withTextManual: false)
        var onPhone: [Int] = []
        let token = service.$stagedFigure.compactMap { $0 }.filter(\.presentOnPhone).sink { onPhone.append($0.page) }
        defer { token.cancel() }
        let turn = "show me the wiring diagram for 24VAXC"
        service.turnSourceID = "turn-1"

        // The turn's first build: the search's drawing (page 2) opens.
        _ = service.promptContext(turn: turn)
        XCTAssertEqual(onPhone, [2])
        // The model asks for page 1 by number.
        _ = try await ManualFigureTool(documentStore: store, sessionService: service, currentUtterance: { nil })
            .execute(args: ["page": 1])
        XCTAssertEqual(onPhone, [2, 1])
        let afterTool = try XCTUnwrap(service.stagedFigure)
        XCTAssertEqual(afterTool.page, 1)

        // Three tool rounds, each rebuilding the Field Assist block the way LLMService does.
        for _ in 0..<3 {
            let rebuilt = try XCTUnwrap(service.promptContext(turn: turn, stagesFigure: false))
            XCTAssertTrue(rebuilt.contains("24VAXC"), "the passages still ride along")
        }
        XCTAssertEqual(onPhone, [2, 1], "no rebuild put a page on the phone")
        XCTAssertEqual(service.stagedFigure, afterTool, "nor changed the model's picture")
        // A full rebuild in the same turn (a retried request) leaves the tool's page too.
        _ = service.promptContext(turn: turn)
        XCTAssertEqual(onPhone, [2, 1])
        XCTAssertEqual(service.stagedFigure, afterTool)

        // The next turn decides its own page again.
        service.turnSourceID = "turn-2"
        _ = service.promptContext(turn: "what does 24VAXC connect to")
        XCTAssertEqual(onPhone, [2, 1, 2])
    }

    /// Plan KR P1: a show-me that names nothing puts back the page last shown, not the search's
    /// guess, and with nothing shown opens nothing and tells the model to ask.
    func testAShowMeThatNamesNothingReopensTheLastPageOrNothing() async throws {
        let store = makeStore()
        let service = try await startSession(store: store, withTextManual: false)
        let center = ShowSourceCenter()
        center.isAppActive = { true }
        service.sourceCenter = center

        service.turnSourceID = "turn-1"
        let nothing = try XCTUnwrap(service.promptContext(turn: "show me the"))
        XCTAssertNil(service.stagedFigure, "nothing shown or cited: nothing opens")
        XCTAssertNil(center.presented)
        XCTAssertTrue(nothing.contains(FieldSessionService.nothingToReopenNote), nothing)

        service.turnSourceID = "turn-2"
        _ = try await ManualFigureTool(documentStore: store, sessionService: service, currentUtterance: { nil })
            .execute(args: ["page": 1])
        XCTAssertEqual(service.stagedFigure?.page, 1)

        service.turnSourceID = "turn-3"
        service.stageFigure(nil)
        let reopened = try XCTUnwrap(service.promptContext(turn: "show me that"))
        XCTAssertEqual(service.stagedFigure?.page, 1, "the page last shown, not the drawing the search found")
        XCTAssertEqual(service.stagedFigure?.presentOnPhone, true)
        XCTAssertEqual(service.stagedFigure?.origin, .requested)
        XCTAssertTrue(reopened.contains("the last page shown"), reopened)
        // The tool rounds that follow say the same.
        let rebuilt = try XCTUnwrap(service.promptContext(turn: "show me that", stagesFigure: false))
        XCTAssertTrue(rebuilt.contains("the last page shown"), rebuilt)
    }

    /// Plan KD P0: "printed page 57" opened PDF page 57. A printed page goes through the
    /// manual's printed page numbers, an unknown one is refused, and the reply names both pages.
    func testAPrintedPageOpensThePageThatPrintsItAndSaysWhichOpened() async throws {
        let store = makeStore()
        let service = try await startSession(store: store, withTextManual: false)
        let document = try XCTUnwrap(store.list(namespace: DocumentStore.vaultNamespace(Self.vaultId)).first)
        store.setPageLabels([PageLabel(page: 1, label: "29", source: .printed),
                             PageLabel(page: 2, label: "30", source: .printed)], documentId: document.id)
        let tool = ManualFigureTool(documentStore: store, sessionService: service, currentUtterance: { nil })

        let printed = try await tool.execute(args: ["printed_page": "30"])
        XCTAssertEqual(service.stagedFigure?.page, 2)
        XCTAssertTrue(printed.contains("Opened PDF page 2 (printed page 30)"), printed)

        service.stageFigure(nil)
        let unknown = try await tool.execute(args: ["printed_page": "2"])
        XCTAssertTrue(unknown.contains("No loaded manual has a page printed \"2\""), unknown)
        XCTAssertNil(service.stagedFigure, "never PDF page 2 in its place")

        // The words say printed even when the call passes the number as 'page'.
        let said = ManualFigureTool(documentStore: store, sessionService: service,
                                    currentUtterance: { "show me printed page 30" })
        _ = try await said.execute(args: ["page": 30])
        XCTAssertEqual(service.stagedFigure?.page, 2)

        service.stageFigure(nil)
        let byPDFPage = try await tool.execute(args: ["page": 1])
        XCTAssertTrue(byPDFPage.contains("Opened PDF page 1 (printed page 29)"), byPDFPage)
    }

    /// The model opened a page on a reading (owner's decision, 2026-11-30). Nothing goes up, reaches
    /// the model or is logged, whichever way the call asks, and whatever the last prompt was about.
    func testAReadingOpensNoPageByAnyRoute() async throws {
        let store = makeStore()
        let service = try await startSession(store: store, withTextManual: false)
        let center = ShowSourceCenter()
        center.isAppActive = { true }
        service.sourceCenter = center
        let id = try XCTUnwrap(service.activeSession?.id)
        let document = try XCTUnwrap(store.list(namespace: DocumentStore.vaultNamespace(Self.vaultId)).first)
        store.setPageLabels([PageLabel(page: 2, label: "30", source: .printed)], documentId: document.id)
        _ = try await ManualFigureTool(documentStore: store, sessionService: service, currentUtterance: { nil })
            .execute(args: ["page": 1])
        // An earlier turn's kind, as a turn with no new prompt leaves it.
        _ = service.promptContext(turn: "show me the page")
        XCTAssertTrue(service.turnAskedForPage)
        service.stageFigure(nil)
        let events = { SessionLogger.readEvents(at: self.tempRoot.appendingPathComponent("sessions")
            .appendingPathComponent(id)).count }
        let before = events()

        let routes: [[String: Any]] = [["figure": "3"], ["page": 2], ["printed_page": "30"], ["again": true], [:]]
        for said in ["it's 47 ohms", "the meter show me 125 volts", "no, it's 135", "correct the job number to 1011",
                     "I replaced the igniter", "it's 3"] {
            let tool = ManualFigureTool(documentStore: store, sessionService: service, currentUtterance: { said })
            for args in routes {
                let reply = try await tool.execute(args: args)
                XCTAssertEqual(reply, ManualFigureTool.notOpenedReply, "\(said) \(args)")
                XCTAssertNil(service.stagedFigure, "\(said) \(args)")
            }
        }
        XCTAssertEqual(events(), before, "nothing logged")

        for said in ["what does 24VAXC connect to", "yes", "Figure 3", nil] {
            service.stageFigure(nil)
            _ = try await ManualFigureTool(documentStore: store, sessionService: service, currentUtterance: { said })
                .execute(args: ["figure": "3"])
            XCTAssertEqual(service.stagedFigure?.figure, "Figure 3", said ?? "no words")
        }
    }

    func testTheToolSaysWhenTheDocumentHasNoPageToShow() async throws {
        let store = makeStore()
        let service = try await startSession(store: store)
        let tool = ManualFigureTool(documentStore: store, sessionService: service)

        let result = try await tool.execute(args: ["figure": "Figure 9"])
        XCTAssertTrue(result.contains("Fixture Field Notes, page 3, Figure 9"), result)
        XCTAssertTrue(result.contains("imported as text, so there is no page to show"), result)
        XCTAssertTrue(result.contains("import the PDF"), result)
    }

    /// "Showed a figure from a manual" is written only when one was: not for a refusal, a question,
    /// or a document with no page to show.
    func testTheActivityRowIsWrittenOnlyWhenAPageOpens() async throws {
        let probe = TrailProbe()
        defer { probe.cleanUp() }
        let store = makeStore()
        let service = try await startSession(store: store)
        service.sourceCenter = ShowSourceCenter()
        service.sourceCenter.isAppActive = { true }
        service.sourceCenter.announce = { _ in }
        func show(_ args: [String: Any], said: String? = nil, _ session: FieldSessionService? = nil) async -> String? {
            let tool = ManualFigureTool(documentStore: store, sessionService: session ?? service,
                                        currentUtterance: { said })
            return await probe.run(tool, args).title
        }
        let idle = FieldSessionService(sessionsRoot: tempRoot.appendingPathComponent("idle", isDirectory: true))
        let noSession = await show(["figure": "3"], idle)
        XCTAssertNil(noSession)
        for args in [[:], ["again": true], ["figure": "Figure 404"], ["page": 404], ["printed_page": "404"],
                     ["figure": "Figure 9"], ["page": 2, "document": "A book that is not loaded"]] as [[String: Any]] {
            let title = await show(args)
            XCTAssertNil(title, "\(args)")
        }
        let onAReading = await show(["figure": "3"], said: "it's 47 ohms")
        XCTAssertNil(onAReading)

        for args in [["figure": "3"], ["page": 2], ["again": true]] as [[String: Any]] {
            let title = await show(args)
            XCTAssertEqual(title, "Showed a figure from a manual", "\(args)")
        }
        service.sourceCenter.isAppActive = { false }
        let locked = await show(["figure": "3"])
        XCTAssertEqual(locked, "Left a manual page ready on your phone", "the phone is locked: nothing is showing")
    }

    func testTheToolNeedsASession() async throws {
        let store = makeStore()
        let idle = FieldSessionService(sessionsRoot: tempRoot.appendingPathComponent("idle", isDirectory: true))
        let tool = ManualFigureTool(documentStore: store, sessionService: idle)
        let result = try await tool.execute(args: ["figure": "3"])
        XCTAssertTrue(result.contains("No active Field Assist session"), result)
        XCTAssertNil(idle.stagedFigure)
    }

    func testSpokenFigureRequestsResolveToCaptions() {
        XCTAssertEqual(ManualFigureTool.candidateLabels(for: "58"), ["Figure 58", "Table 58"])
        XCTAssertEqual(ManualFigureTool.candidateLabels(for: "figure 58"), ["Figure 58"])
        XCTAssertEqual(ManualFigureTool.candidateLabels(for: "Fig. 58"), ["Figure 58"])
        XCTAssertEqual(ManualFigureTool.candidateLabels(for: "table 16"), ["Table 16"])
        XCTAssertEqual(ManualFigureTool.candidateLabels(for: "the wiring one"), [])
    }

    // MARK: - The decision the LLM service makes

    func testTheImageSlotGoesToTheCameraFirstAndNeverToAnOnDeviceModel() async throws {
        let store = makeStore()
        let service = try await startSession(store: store)
        _ = service.promptContext(turn: "what does 24VAXC connect to")
        let staged = try XCTUnwrap(service.stagedFigure)
        let source = try XCTUnwrap(service.sourcePDFURL(for: staged))

        XCTAssertEqual(ManualFigureAttachment.decide(staged: nil, sourceURL: source,
                                                     hasCameraImage: false, isOnDevice: false),
                       .skip(.noFigure))
        XCTAssertEqual(ManualFigureAttachment.decide(staged: staged, sourceURL: source,
                                                     hasCameraImage: true, isOnDevice: false),
                       .skip(.cameraFrame), "a camera frame wins the single slot")
        XCTAssertEqual(ManualFigureAttachment.decide(staged: staged, sourceURL: source,
                                                     hasCameraImage: false, isOnDevice: true),
                       .skip(.onDevice), "an on-device model is never handed a rendered page")
        XCTAssertEqual(ManualFigureAttachment.decide(staged: staged, sourceURL: nil,
                                                     hasCameraImage: false, isOnDevice: false),
                       .skip(.noSourcePage))
        XCTAssertEqual(ManualFigureAttachment.decide(staged: staged, sourceURL: source,
                                                     hasCameraImage: false, isOnDevice: false),
                       .attach(source: source, page: 2))
    }

    func testAnAttachedPageRendersAndIsAnnouncedInThePrompt() async throws {
        let store = makeStore()
        let service = try await startSession(store: store)
        _ = service.promptContext(turn: "what does 24VAXC connect to")
        let staged = try XCTUnwrap(service.stagedFigure)
        let source = try XCTUnwrap(service.sourcePDFURL(for: staged))

        let renderedOrNil = await ManualFigureAttachment.render(source: source, page: staged.page)
        let rendered = try XCTUnwrap(renderedOrNil)
        XCTAssertGreaterThan(rendered.count, 1_000, "a rendered page is a real image")
        XCTAssertLessThanOrEqual(rendered.count, LLMImagePreparer.maxBytes, "bounded for the wire")
        let image = try XCTUnwrap(UIImage(data: rendered))
        XCTAssertLessThanOrEqual(max(image.size.width, image.size.height),
                                 CGFloat(ManualFigureAttachment.maxPixels))
        XCTAssertFalse(LLMImagePreparer.isDegenerate(rendered))

        let line = ManualFigureAttachment.promptLine(for: staged)
        XCTAssertTrue(line.contains("Figure 3 (page 2) is attached as this turn's image"), line)
        XCTAssertTrue(line.contains(staged.citation), line)

        // A page the document does not have renders nothing rather than the nearest one.
        let nothing = await ManualFigureAttachment.render(source: source, page: 99)
        XCTAssertNil(nothing)
    }

    // MARK: - The sheet's content, and the audit line

    func testThePresenterOpensThePageAndRecordsThatItWasShown() async throws {
        let store = makeStore()
        let service = try await startSession(store: store)
        let session = try XCTUnwrap(service.activeSession)
        _ = service.promptContext(turn: "what does 24VAXC connect to")
        let drawing = try XCTUnwrap(service.stagedFigure)

        let shown = ManualFigurePresenter.present(drawing, session: service)
        XCTAssertTrue(shown.hasPicture)
        XCTAssertEqual(shown.citation, "Fixture Installation Instructions, page 2, Figure 3")
        guard case .page(let source, let pageIndex) = shown.content else {
            return XCTFail("expected a page, got \(shown.content)")
        }
        XCTAssertEqual(source.lastPathComponent, "install.pdf")
        XCTAssertEqual(pageIndex, 1, "PDFKit's index is zero-based; the citation's page is not")

        // The text route keeps the citation and says there is no page.
        _ = service.promptContext(turn: "what is terminal W951 for")
        let cited = try XCTUnwrap(service.stagedFigure)
        let unavailable = ManualFigurePresenter.present(cited, session: service)
        XCTAssertEqual(unavailable.content, .unavailable)
        XCTAssertFalse(unavailable.hasPicture)
        XCTAssertEqual(unavailable.citation, "Fixture Field Notes, page 3, Figure 9")

        let log = tempRoot.appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(session.id, isDirectory: true)
            .appendingPathComponent("log.jsonl")
        let contents = try String(contentsOf: log, encoding: .utf8)
        XCTAssertTrue(contents.contains("figure_shown"), contents)
        XCTAssertTrue(contents.contains("Fixture Installation Instructions, page 2, Figure 3"), contents)
        XCTAssertTrue(contents.contains("\"as_picture\":true") || contents.contains("\"as_picture\" : true"), contents)
    }

    func testTheAuditLogRecordsThePageSentToTheModel() async throws {
        let store = makeStore()
        let service = try await startSession(store: store)
        let session = try XCTUnwrap(service.activeSession)
        _ = service.promptContext(turn: "what does 24VAXC connect to")
        let drawing = try XCTUnwrap(service.stagedFigure)

        service.logFigureSent(drawing)
        let log = tempRoot.appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(session.id, isDirectory: true)
            .appendingPathComponent("log.jsonl")
        let contents = try String(contentsOf: log, encoding: .utf8)
        XCTAssertTrue(contents.contains("figure_sent"), contents)
        XCTAssertTrue(contents.contains("Figure 3"), contents)
    }

    // MARK: - The lens cue

    func testTheLensGetsOneLineSayingWhereTheDrawingIs() async {
        let staged = FieldSessionService.StagedFigure(
            documentId: "d", documentTitle: "SLP99UHVK Installation Instructions", page: 44,
            figure: "Figure 58", sourceFile: "install.pdf")
        XCTAssertEqual(ManualFigureCue.line(for: staged), "Figure 58, page 44, on your phone")
        XCTAssertEqual(ManualFigureCue.line(for: FieldSessionService.StagedFigure(
            documentId: "d", documentTitle: "M", page: 7)), "Drawing, page 7, on your phone")

        let saved = Config.glassesDisplayEnabled
        Config.setGlassesDisplayEnabled(true)
        defer { Config.setGlassesDisplayEnabled(saved) }
        let display = GlassesDisplayService()
        display.testCapabilityOverride = true
        var frames: [GlassesDisplayService.HUDFrame] = []
        display.testRenderSink = { frames.append($0) }

        ManualFigureCue.show(staged, on: display)
        let deadline = Date(timeIntervalSinceNow: 5)
        while frames.isEmpty && Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(frames.first, .content(body: "Figure 58, page 44, on your phone",
                                              title: nil, icon: .info),
                       "\(frames)")
    }

    // MARK: - What may open by itself (Plan GB P1)

    /// The field test's screenshots: readings and a correction opened venting and CO₂ tables. Here
    /// the drawing's "HUM 120 VAC OUTPUT" label plays the table cell a spoken value hit.
    func testReadingsAndCorrectionsPresentNothingAndRecordNothing() async throws {
        let store = makeStore()
        let service = try await startSession(store: store, withTextManual: false)
        for turn in ["120", "0.28", "0.35", "135 not 120", "supply air is 120",
                     "correct the job number to 1011"] {
            _ = service.promptContext(turn: turn)
            XCTAssertNil(service.stagedFigure, "“\(turn)” asked for no page")
        }
        let evidence = try XCTUnwrap(service.activeSession?.jobEvidence)
        XCTAssertTrue(evidence.pagesShown.isEmpty && evidence.pagesVerified.isEmpty
                      && evidence.citationsOpened.isEmpty, "nothing recorded: \(evidence)")
    }

    func testAskingForTheWiringDiagramPresentsItAsTheTechniciansRequest() async throws {
        let store = makeStore()
        let service = try await startSession(store: store, withTextManual: false)
        _ = service.promptContext(turn: "show me the wiring diagram for 24VAXC")
        let staged = try XCTUnwrap(service.stagedFigure)
        XCTAssertEqual(staged.figure, "Figure 3")
        XCTAssertTrue(staged.presentOnPhone)
        XCTAssertEqual(staged.origin, .requested)
        XCTAssertTrue(service.turnAskedForPage)

        // A question about the drawing still puts it up — as the app's doing, not the technician's.
        _ = service.promptContext(turn: "what does 24VAXC connect to")
        XCTAssertEqual(service.stagedFigure?.origin, .automatic)
        XCTAssertEqual(service.stagedFigure?.presentOnPhone, true)
    }

    func testACaptionedPassageGoesToTheModelButOpensOnlyWhenAskedFor() async throws {
        let store = makeStore()
        let service = try await startSession(store: store)
        _ = service.promptContext(turn: "what is terminal W951 for")
        let cited = try XCTUnwrap(service.stagedFigure)
        XCTAssertEqual(cited.figure, "Figure 9")
        XCTAssertFalse(cited.presentOnPhone, "a captioned passage is not a drawing; it waits to be asked for")

        _ = service.promptContext(turn: "show me figure 9 for terminal W951")
        XCTAssertEqual(service.stagedFigure?.presentOnPhone, true)
    }

    func testTheLogSaysWhichTurnPutWhichPageUpAndWhy() async throws {
        let store = makeStore()
        let service = try await startSession(store: store, withTextManual: false)
        _ = service.promptContext(turn: "what does 24VAXC connect to")
        let id = try XCTUnwrap(service.activeSession?.id)
        let events = SessionLogger.readEvents(at: tempRoot.appendingPathComponent("sessions")
            .appendingPathComponent(id))
        let presented = try XCTUnwrap(events.last { $0.kind == .figurePresented })
        XCTAssertEqual(presented.payload?["reason"]?.value as? String, "diagram_for_question")
        XCTAssertEqual(presented.payload?["turn_kind"]?.value as? String, "question")
        XCTAssertEqual(presented.payload?["presented"]?.value as? String, "phone")
    }

    func testAProcedureOpensATaskOnTheCurrentUnitSoEvidenceHasAHome() async throws {
        let service = FieldSessionService(sessionsRoot: tempRoot.appendingPathComponent("p", isDirectory: true))
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        _ = try service.startProcedure(id: "low_pressure_diagnostic")
        let task = try XCTUnwrap(service.activeTask, "the procedure opened a task")
        XCTAssertEqual(task.procedureId, "low_pressure_diagnostic")
        XCTAssertEqual(task.status, .inProgress)

        service.logPageVerified(title: "Service Manual", page: 4, source: .extractedText)
        XCTAssertEqual(service.task(id: task.id)?.evidence.pagesVerified, ["Service Manual, page 4"])
        XCTAssertTrue(service.activeSession?.jobEvidence.pagesVerified.isEmpty ?? false)

        // A recommendation naming the procedure is the task it attaches to — no second task.
        try service.completeProcedure(outcome: "resolved")
        let recommended = try service.proposeTask(title: "Run the low-pressure check",
                                                  procedureId: "low_pressure_diagnostic",
                                                  citation: "procedures")
        _ = try service.decideTask(id: recommended.id, decision: .accept)
        XCTAssertEqual(service.activeSession?.tasks.filter { $0.procedureId == "low_pressure_diagnostic" }.count, 2)
        XCTAssertEqual(service.activeTask?.id, recommended.id)
    }
}
