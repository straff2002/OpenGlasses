import XCTest
@testable import OpenGlasses

/// Plan NS §4 (decision 8): a live read on every question, waited on for three seconds; a follow-up
/// within a minute reuses it; a slow read still lands and replaces the copy; launch and foreground
/// read a copy over an hour old. Injected clock, sleep and reads.
@MainActor
final class SupplierStockReadCoordinatorTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var saved: [String: SupplierStockSnapshot] = [:]
    private var reads = 0

    private func coordinator() -> SupplierStockReadCoordinator {
        let coordinator = SupplierStockReadCoordinator(saved: { self.saved[$0] }, keep: { self.saved[$0.supplierId] = $0 })
        coordinator.now = { self.clock }
        return coordinator
    }

    private func snapshot(at date: Date, figure: Int = 6) -> SupplierStockSnapshot {
        SupplierStockSnapshot(supplierId: "northside", supplierName: "Northside Supply", sheet: "s", readAt: date,
                              lines: [.init(part: "QMX90-12", description: "Fan motor", branch: "Eastgate", figure: .count(figure))],
                              columns: .init(part: "Part", description: "Description", branch: "Branch", quantity: "Qty"))
    }

    func testEveryQuestionReadsLiveAndAFollowUpWithinAMinuteReusesIt() async {
        let reads = coordinator()
        let first = await reads.forQuestion("northside") {
            self.reads += 1
            return .success(self.snapshot(at: self.clock))
        }
        XCTAssertEqual(first.source, .live)
        XCTAssertEqual(self.reads, 1)
        clock += 45
        let followUp = await reads.forQuestion("northside") {
            self.reads += 1
            return .success(self.snapshot(at: self.clock))
        }
        XCTAssertEqual(self.reads, 1, "a follow-up within the minute reuses the read")
        XCTAssertEqual(followUp.source, .live)
        clock += 30
        _ = await reads.forQuestion("northside") {
            self.reads += 1
            return .success(self.snapshot(at: self.clock))
        }
        XCTAssertEqual(self.reads, 2, "nothing older than a minute is answered as live")
    }

    func testAFailedReadAnswersFromTheSavedCopyWithItsTime() async {
        let old = clock - 600
        saved["northside"] = snapshot(at: old)
        let answer = await coordinator().forQuestion("northside") { .failure(.unreachable) }
        XCTAssertEqual(answer.source, .saved(readAt: old))
        XCTAssertEqual(answer.failure, .unreachable)
        XCTAssertEqual(answer.snapshot?.readAt, old)
    }

    func testASlowReadIsNotWaitedForButStillReplacesTheCopy() async {
        let old = clock - 600
        saved["northside"] = snapshot(at: old, figure: 1)
        let reads = coordinator()
        var release: CheckedContinuation<Void, Never>?
        let slept = SleptBox()
        reads.sleep = { seconds in slept.append(seconds) }
        let answer = await reads.forQuestion("northside") {
            await withCheckedContinuation { release = $0 }
            return .success(self.snapshot(at: self.clock, figure: 9))
        }
        XCTAssertEqual(slept.values, [SupplierStockFreshness.liveWait])
        XCTAssertEqual(answer.failure, .slow)
        XCTAssertEqual(answer.source, .saved(readAt: old))
        XCTAssertEqual(saved["northside"]?.lines.first?.figure, .count(1))
        XCTAssertEqual(reads.isReading, ["northside"])
        release?.resume()
        for _ in 0..<50 where reads.isReading.contains("northside") { await Task.yield() }
        XCTAssertEqual(saved["northside"]?.lines.first?.figure, .count(9), "the slow read lands and replaces the copy")
    }

    func testLaunchAndForegroundReadOnlyACopyOverAnHourOld() async {
        let reads = coordinator()
        saved["northside"] = snapshot(at: clock - 1_800)
        var didRead = await reads.refreshIfStale("northside") { .success(self.snapshot(at: self.clock)) }
        XCTAssertFalse(didRead)
        saved["northside"] = snapshot(at: clock - 3_700)
        didRead = await reads.refreshIfStale("northside") { .success(self.snapshot(at: self.clock)) }
        XCTAssertTrue(didRead)
        XCTAssertEqual(saved["northside"]?.readAt, clock)
        XCTAssertTrue(SupplierStockFreshness.shouldRefreshOnForeground(copyReadAt: nil, now: clock))
    }
}

private final class SleptBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [TimeInterval] = []
    func append(_ value: TimeInterval) { lock.lock(); stored.append(value); lock.unlock() }
    var values: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return stored }
}

/// The hour-long token, asked of the licence service at most once an hour per supplier.
@MainActor
final class SupplierTokenClientTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var asked = 0

    private func client(_ reply: @escaping () -> SupplierTokenClient.Exchange) -> SupplierTokenClient {
        let client = SupplierTokenClient()
        client.now = { self.clock }
        client.exchange = { _, _ in self.asked += 1; return reply() }
        return client
    }

    private func granted(expiresIn seconds: Int64 = 3_600) -> SupplierTokenClient.Exchange {
        .reply(try! SeatSupplierWire.encoder().encode(OpenGlasses.SeatSupplierTokenReply(
            accessToken: "ya29.fixture-token", expiresAt: Int64(clock.timeIntervalSince1970) + seconds)))
    }

    func testATokenIsHeldInMemoryUntilAMinuteBeforeItExpires() async {
        let tokens = client { self.granted() }
        let first = await tokens.token(for: "northside")
        XCTAssertEqual(first, .success("ya29.fixture-token"))
        clock += 3_000
        let held = await tokens.token(for: "northside")
        XCTAssertEqual(held, .success("ya29.fixture-token"))
        XCTAssertEqual(asked, 1)
        clock += 560
        let early = await tokens.token(for: "northside")
        XCTAssertEqual(early, .failure(.noToken(nil)), "within the hour of the last ask, no new ask: the saved copy answers")
        clock += 60
        let fresh = await tokens.token(for: "northside")
        XCTAssertEqual(fresh, .success("ya29.fixture-token"))
        XCTAssertEqual(asked, 2)
    }

    func testARefusalOrNoSignalCostsOneAskAnHour() async {
        let refused = client {
            .reply(try! SeatSupplierWire.encoder().encode(OpenGlasses.SeatSupplierTokenReply(refusal: .notAssigned)))
        }
        let first = await refused.token(for: "northside")
        XCTAssertEqual(first, .failure(.noToken(.notAssigned)))
        let again = await refused.token(for: "northside")
        XCTAssertEqual(again, .failure(.noToken(nil)))
        XCTAssertEqual(asked, 1)
        let offline = client { .unreachable }
        let unreached = await offline.token(for: "southside")
        XCTAssertEqual(unreached, .failure(.unreachable))
        clock += 3_601
        let later = await offline.token(for: "southside")
        XCTAssertEqual(later, .failure(.unreachable))
        XCTAssertEqual(asked, 3)
        let seatless = client { .noSeat }
        let noSeat = await seatless.token(for: "westside")
        XCTAssertEqual(noSeat, .failure(.noSeat))
    }
}

/// The pinned transport's rules, without a network.
final class SupplierSheetTransportTests: XCTestCase {
    private let reference = OpenGlasses.SupplierSheetReference(link: "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideStock000001/edit#gid=42")!

    func testRequestsGoOnlyToTheirPinnedHostsOverHTTPS() throws {
        let csv = try XCTUnwrap(SupplierSheetRequest.csv(reference))
        let wire = try XCTUnwrap(URLSessionSupplierSheetTransport.urlRequest(csv))
        XCTAssertEqual(wire.url?.absoluteString,
                       "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideStock000001/export?format=csv&gid=42")
        XCTAssertNil(wire.value(forHTTPHeaderField: "Authorization"))
        XCTAssertFalse(wire.httpShouldHandleCookies)

        let values = try XCTUnwrap(SupplierSheetRequest.values(reference, tab: "Branch stock", token: "ya29.fixture-token"))
        let api = try XCTUnwrap(URLSessionSupplierSheetTransport.urlRequest(values))
        XCTAssertEqual(api.url?.host, "sheets.googleapis.com")
        XCTAssertEqual(api.url?.absoluteString,
                       "https://sheets.googleapis.com/v4/spreadsheets/1FixtureSheetNorthsideStock000001/values/%27Branch%20stock%27?majorDimension=ROWS&valueRenderOption=FORMATTED_VALUE")
        XCTAssertEqual(api.value(forHTTPHeaderField: "Authorization"), "Bearer ya29.fixture-token")

        let stray = SupplierSheetRequest(route: .supplierSheetLink, url: URL(string: "https://example.test/sheet.csv")!, bearer: nil)
        XCTAssertNil(URLSessionSupplierSheetTransport.urlRequest(stray))
        let plain = SupplierSheetRequest(route: .supplierSheetLink, url: URL(string: "http://docs.google.com/x")!, bearer: nil)
        XCTAssertNil(URLSessionSupplierSheetTransport.urlRequest(plain))
        let tokenOnLink = SupplierSheetRequest(route: .supplierSheetLink, url: csv.url, bearer: "ya29.x")
        XCTAssertNil(URLSessionSupplierSheetTransport.urlRequest(tokenOnLink), "a token never goes to the link host")
    }

    func testOnlyOneHopFromTheLinkHostToGooglesContentHostIsFollowed() {
        let link = URL(string: "https://docs.google.com/spreadsheets/d/x/export?format=csv")!
        let content = URL(string: "https://doc-0s-1c-sheets.googleusercontent.com/export/abc")!
        XCTAssertTrue(SupplierSheetHosts.followsRedirect(original: link, current: link, to: content))
        XCTAssertFalse(SupplierSheetHosts.followsRedirect(original: link, current: content,
                                                          to: URL(string: "https://doc-1.googleusercontent.com/again")!),
                       "a second hop is refused")
        XCTAssertFalse(SupplierSheetHosts.followsRedirect(original: link, current: link,
                                                          to: URL(string: "https://accounts.google.com/ServiceLogin")!))
        XCTAssertFalse(SupplierSheetHosts.followsRedirect(original: link, current: link,
                                                          to: URL(string: "https://evil.example.test/googleusercontent.com")!))
        XCTAssertFalse(SupplierSheetHosts.followsRedirect(original: link, current: link,
                                                          to: URL(string: "http://doc-1.googleusercontent.com/x")!))
        XCTAssertFalse(SupplierSheetHosts.followsRedirect(original: link, current: link,
                                                          to: URL(string: "https://googleusercontent.com/x")!))
        let api = URL(string: "https://sheets.googleapis.com/v4/spreadsheets/x")!
        XCTAssertFalse(SupplierSheetHosts.followsRedirect(original: api, current: api, to: content), "the API never redirects")
        XCTAssertTrue(SupplierSheetHosts.accepts("doc-0s.googleusercontent.com", for: .supplierSheetLink))
        XCTAssertFalse(SupplierSheetHosts.accepts("doc-0s.googleusercontent.com", for: .supplierSheetAPI))
    }

    func testStatusesSayWhatAPersonCanDo() {
        XCTAssertNil(URLSessionSupplierSheetTransport.failure(status: 200, location: nil, route: .supplierSheetLink))
        XCTAssertEqual(URLSessionSupplierSheetTransport.failure(status: 302, location: "https://accounts.google.com/ServiceLogin?x",
                                                                route: .supplierSheetLink), .notShared)
        XCTAssertEqual(URLSessionSupplierSheetTransport.failure(status: 307, location: "https://elsewhere.test/", route: .supplierSheetLink),
                       .redirected)
        XCTAssertEqual(URLSessionSupplierSheetTransport.failure(status: 403, location: nil, route: .supplierSheetAPI), .refused)
        XCTAssertEqual(URLSessionSupplierSheetTransport.failure(status: 429, location: nil, route: .supplierSheetAPI), .rateLimited)
    }

    func testTheLinkAndTokenAreInNoDescription() throws {
        let request = try XCTUnwrap(SupplierSheetRequest.values(reference, tab: "Stock", token: "ya29.secret-token"))
        for text in [String(describing: request), String(reflecting: request), "\(request)"] {
            XCTAssertFalse(text.contains("ya29"), text)
            XCTAssertFalse(text.contains("1FixtureSheet"), text)
        }
        let mirrored = Mirror(reflecting: request).children.map { "\($0.value)" }.joined()
        XCTAssertFalse(mirrored.contains("ya29"))
    }

    func testTheTabALinkMeansIsFoundByItsNumber() {
        let tabs = Data(#"{"sheets":[{"properties":{"sheetId":0,"title":"Prices"}},{"properties":{"sheetId":42,"title":"Branch stock"}}]}"#.utf8)
        XCTAssertEqual(SupplierSheetRequest.tabTitle(fromTabs: tabs, gid: "42"), "Branch stock")
        XCTAssertEqual(SupplierSheetRequest.tabTitle(fromTabs: tabs, gid: nil), "Prices")
        XCTAssertNil(SupplierSheetRequest.tabTitle(fromTabs: tabs, gid: "7"))
    }

    func testTheRoutesDeclareWhatTheySend() {
        XCTAssertEqual(NetworkRoute.supplierSheetLink.dataClasses, [.credential])
        XCTAssertEqual(NetworkRoute.supplierSheetAPI.dataClasses, [.credential])
        XCTAssertEqual(NetworkRoute.supplierSheetLink.owningTypes, ["URLSessionSupplierSheetTransport"])
        XCTAssertTrue(NetworkRoute.supplierSheetLink.medicalPolicy.blocksLocalOnly)
        XCTAssertFalse(NetworkRoute.supplierSheetLink.purpose.contains("docs.google.com/spreadsheets/d/"))
    }
}
