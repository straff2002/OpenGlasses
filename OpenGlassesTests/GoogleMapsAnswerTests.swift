import XCTest
@testable import OpenGlasses

/// What Google asks of an app that shows answers from its Maps server: the sources go with the
/// reply, the notice is given, and nothing is asked where neither could be shown.
@MainActor
final class GoogleMapsAnswerTests: XCTestCase {

    private var directory: URL!
    private let place = "https://maps.google.com/?cid=1"

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("google-maps-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        MockURLProtocol.reset()
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func answer(_ result: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "result": result])
    }

    private func attribution(_ title: String, _ url: String) -> [String: Any] { ["title": title, "url": url] }

    // MARK: - Reading the sources

    func testEveryPlaceIsASourceOnceInGooglesOrder() throws {
        let first: [String: Any] = ["attribution": attribution("Zed Cafe", "https://www.google.com/maps/x"),
                                    "googleMapsLinks": ["placeUrl": place]]
        let second: [String: Any] = ["attribution": attribution("Able Cafe", "https://maps.google.com/?cid=2")]
        let sources = GoogleMapsAnswer.sources(in: try answer([
            "content": [], "structuredContent": ["summary": "Two cafes [0] [1]", "places": [first, second, first]],
        ]))
        XCTAssertEqual(sources, [GoogleMapsSource(title: "Zed Cafe", url: place),
                                 GoogleMapsSource(title: "Able Cafe", url: "https://maps.google.com/?cid=2")])
    }

    func testSourcesAreReadFromAnAnswerSentAsText() throws {
        let body = #"{"routes":[{"distanceMeters":900,"attribution":{"title":"Route","url":"https://www.google.com/maps/dir/a"}}]}"#
        let sources = GoogleMapsAnswer.sources(in: try answer(["content": [["type": "text", "text": body]]]))
        XCTAssertEqual(sources.map(\.title), ["Route"])
        XCTAssertEqual(sources.first?.credit, "Google Maps")
    }

    func testEachPartOfAWeatherAnswerKeepsItsOwnSource() throws {
        let sources = GoogleMapsAnswer.sources(in: try answer(["structuredContent": [
            "weather": ["attribution": attribution("Weather", "https://www.google.com/search?q=weather")],
            "airQuality": ["attribution": attribution("Air", "https://www.google.com/maps/air")],
        ]]))
        XCTAssertEqual(Set(sources.map(\.title)), ["Weather", "Air"])
        XCTAssertEqual(sources.first { $0.title == "Weather" }?.credit, "Google")
    }

    func testOnlyGooglesOwnAddressesOpen() {
        for good in [place, "https://www.google.co.nz/maps/x", "https://maps.app.goo.gl/x", "https://google.de/maps"] {
            XCTAssertEqual(GoogleMapsSource(title: "A", url: good).url, good)
        }
        for bad in ["http://maps.google.com/x", "https://google.com.evil.example/maps", "https://notgoogle.com/maps",
                    "javascript:alert(1)", ""] {
            XCTAssertNil(GoogleMapsSource(title: "A", url: bad).url, bad)
        }
        XCTAssertEqual(GoogleMapsSource(title: " ", url: nil).title, "Google Maps")
    }

    // MARK: - Asking

    private func call(serverURL: String, turn: GoogleMapsTurn?) async throws -> MCPCallOutcome {
        MockURLProtocol.reset()
        let body = String(decoding: try answer(["content": [["type": "text", "text": "Open until 9."]],
                                                "structuredContent": ["places": [["googleMapsLinks": ["placeUrl": place]]]]]),
                          as: UTF8.self)
        MockURLProtocol.script = [.json("{}"), .json("{}"), .json(body)]
        let server = MCPServerConfig(id: "s1", label: "My maps", url: serverURL, headers: [:], enabled: true, policy: .redact)
        let tool = MCPTool(name: "search_places", description: "Find places", inputSchema: ["type": "object"],
                           serverId: "s1", serverLabel: "My maps")
        let origin = try XCTUnwrap(URL(string: serverURL)?.host)
        let client = MCPClient()
        client.transportOverride = HTTPTransport(
            session: MockURLProtocol.session(),
            processingConsent: CloudConsentFixture.conversation(origins: ["https://\(origin)"]))
        client.definitionDigests = ToolDefinitionDigestStore(directory: directory)
        client.servers = [server]
        return await GoogleMapsTurn.$current.withValue(turn) {
            await client.performCall(tool: tool, server: server, arguments: [:])
        }
    }

    func testATurnThatCannotShowSourcesNeverReachesGoogle() async throws {
        let outcome = try await call(serverURL: "https://mapstools.googleapis.com/mcp", turn: nil)
        guard case .failed(let reason) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(reason, GoogleMapsAnswer.refusal)
        XCTAssertTrue(MockURLProtocol.requests.isEmpty, "no request was sent")
    }

    func testAnAnswerLeavesItsSourcesWithTheTurn() async throws {
        let turn = try XCTUnwrap(GoogleMapsTurn.forTurn(isSaved: true, jobOpen: false))
        XCTAssertNil(turn.use)
        let outcome = try await call(serverURL: "https://mapstools.googleapis.com/mcp", turn: turn)
        guard case .answered = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(turn.use?.sources.map(\.url), [place])
    }

    func testAnotherServerIsNotTouched() async throws {
        let turn = GoogleMapsTurn()
        guard case .answered = try await call(serverURL: "https://example.test/mcp", turn: nil) else {
            return XCTFail("refused")
        }
        _ = try await call(serverURL: "https://example.test/mcp", turn: turn)
        XCTAssertNil(turn.use)
    }

    func testAnUnsavedTurnAndAnOpenJobMayNotAsk() {
        XCTAssertNil(GoogleMapsTurn.forTurn(isSaved: false, jobOpen: false))
        XCTAssertNil(GoogleMapsTurn.forTurn(isSaved: true, jobOpen: true))
    }

    func testTheTurnIsBoundWhileTheReplyIsMadeAndNotAfter() async {
        let turn = GoogleMapsTurn()
        var during: GoogleMapsTurn?
        var after: GoogleMapsTurn? = turn
        var deps = ConversationTurnRunner.Deps(
            send: { during = GoogleMapsTurn.current; return "Reply." }, postProcess: { $0 },
            accept: { _ in after = GoogleMapsTurn.current }, speak: { _ in },
            onCancelled: {}, onError: { _ in }, finish: {})
        deps.googleMaps = turn
        await ConversationTurnRunner.run(deps)
        XCTAssertTrue(during === turn)
        XCTAssertNil(after)
    }

    func testTheModelIsToldHowToNameTheSource() {
        let client = MCPClient()
        client.servers = [
            MCPServerConfig(id: "g", label: "Maps", url: "https://mapstools.googleapis.com/mcp", headers: [:], enabled: true),
            MCPServerConfig(id: "o", label: "Other", url: "https://example.test/mcp", headers: [:], enabled: true)]
        client.discoveredTools = ["g", "o"].map {
            MCPTool(name: "find", description: "Find", inputSchema: [:], serverId: $0, serverLabel: $0)
        }
        let told = ToolDeclarations.mcpToolDeclarations(mcpClient: client, vaultOnly: false)
            .compactMap { $0["description"] as? String }.filter { $0.contains(GoogleMapsAnswer.toolNote) }
        XCTAssertEqual(told.count, 1)
    }

    // MARK: - The saved reply

    func testTheSourcesAreSavedAndShownWithTheReply() throws {
        let use = GoogleMapsUse(sources: [GoogleMapsSource(title: "Zed Cafe", url: place)])
        let message = ConversationMessage(role: "assistant", content: "Zed Cafe.", googleMaps: use)
        let decoded = try JSONDecoder().decode(ConversationMessage.self, from: JSONEncoder().encode(message))
        XCTAssertEqual(ReplyAttachments(message: decoded).googleMaps, use)
        XCTAssertFalse(ReplyAttachments(message: decoded).isEmpty)
        let plain = String(decoding: try JSONEncoder().encode(ConversationMessage(role: "assistant", content: "Hi")), as: UTF8.self)
        XCTAssertFalse(plain.contains("googleMaps"))
    }

    func testAReplyWithNoAddressesStillSaysGoogleMaps() {
        let message = ConversationMessage(role: "assistant", content: "Found it.", googleMaps: GoogleMapsUse(sources: []))
        XCTAssertFalse(ReplyAttachments(message: message).isEmpty)
    }

    func testAnOldReplyGoesWithWhatWasWrittenFromItAndTheRestStays() throws {
        let store = ConversationStore(directory: directory)
        let thread = store.startThread(mode: "direct").id
        store.appendMessage(role: "user", content: "Where can I eat?", toThread: thread)
        store.appendMessage(role: "assistant", content: "Zed Cafe.", googleMaps: GoogleMapsUse(sources: []), toThread: thread)
        store.appendMessage(role: "assistant", content: "Anything else?", toThread: thread)
        XCTAssertTrue(store.replayMessages(for: thread)[1].content.contains(GoogleMapsAnswer.replayNote))
        XCTAssertFalse(store.replayMessages(for: thread)[2].content.contains(GoogleMapsAnswer.replayNote))

        var sources = RetentionScheduler.Sources()
        sources.conversations = store
        let target = try XCTUnwrap(RetentionScheduler.targets(sources: sources).first { $0.id == .googleMapsReplies })
        XCTAssertEqual(target.policyOverride?.trigger, .maxAge(GoogleMapsNotice.keptFor))
        XCTAssertLessThan(GoogleMapsNotice.keptFor, 2 * 365 * 86_400)
        XCTAssertEqual(try target.purge(Date().addingTimeInterval(-60)), 0)
        XCTAssertEqual(try target.purge(Date().addingTimeInterval(60)), 1)
        XCTAssertEqual(store.threads.first { $0.id == thread }?.messages.map(\.content), ["Where can I eat?", "Anything else?"])
    }

    // MARK: - The notices

    func testTheSpokenNoticeIsDueFirstAndAgainInsideSixMonths() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day: TimeInterval = 86_400
        XCTAssertTrue(GoogleMapsNotice.isDue(lastSpoken: nil, now: now))
        XCTAssertFalse(GoogleMapsNotice.isDue(lastSpoken: now.addingTimeInterval(-149 * day), now: now))
        XCTAssertTrue(GoogleMapsNotice.isDue(lastSpoken: now.addingTimeInterval(-150 * day), now: now))
        XCTAssertTrue(GoogleMapsNotice.isDue(lastSpoken: now.addingTimeInterval(day), now: now), "a clock set back")

        let name = "google-maps-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(GoogleMapsNotice.isDue(defaults: defaults, now: now))
        GoogleMapsNotice.noteSpoken(defaults: defaults, now: now)
        XCTAssertFalse(GoogleMapsNotice.isDue(defaults: defaults, now: now))
    }

    func testEveryNoticeNamesGoogleMapsAsGoogleWritesIt() {
        for text in [GoogleMapsNotice.text, GoogleMapsNotice.lensLine] { XCTAssertTrue(text.contains("Google Maps"), text) }
    }

#if !AVENKIN_PHONE_ONLY  // No glasses display there, so no answer card.
    func testTheLensSaysSoAtTheEndOfTheAnswerAndNotOnTheNext() {
        let savedDisplayEnabled = Config.glassesDisplayEnabled
        Config.setGlassesDisplayEnabled(true)
        defer { Config.setGlassesDisplayEnabled(savedDisplayEnabled) }
        let display = GlassesDisplayService()
        display.testCapabilityOverride = true
        display.testRenderSink = { _ in }
        let card = HUDAnswerCard(display: display)
        card.geometry = { .raybanDisplay }
        card.scheduleIdleTimer = { _, _ in }
        func shown() -> String { card.pages.map { "\($0)" }.joined(separator: " ") }

        card.beginTurn(question: nil)
        card.offerGoogleMaps()
        card.absorb("Zed Cafe is open.", streamed: false)
        card.endTurn()
        XCTAssertTrue(shown().contains("Google Maps"), shown())
        card.beginTurn(question: nil)
        card.absorb("It is noon.", streamed: false)
        card.endTurn()
        XCTAssertTrue(shown().contains("noon"), shown())
        XCTAssertFalse(shown().contains("Google Maps"))
    }
#endif

    // MARK: - The catalogue

    func testTheCatalogueEntrySendsTheKeyInGooglesHeader() throws {
        let entry = try XCTUnwrap(MCPCatalog.bundled(Bundle(for: MCPClient.self))?.entries
            .first { $0.id == "google_maps" })
        XCTAssertTrue(GoogleMapsAnswer.isGoogleMaps(serverURL: entry.urlTemplate))
        XCTAssertEqual(entry.makeServerConfig(token: "test-key")?.headers, ["X-Goog-Api-Key": "test-key"])
        XCTAssertTrue(entry.notes.contains("learns from what you send"))
    }
}
