import XCTest
import Combine
import CoreLocation
@testable import OpenGlasses

/// Plan NS P1/P2: the suppliers come from the company's profile with their links sealed (or, on a
/// phone with no company, one pasted link), each is read through the pinned transport, its copy is
/// kept and deleted when it leaves, and `supplier_stock` is offered only while one is set. The core's
/// own sealing (compiled into this bundle) makes the boxes, so they are the ones the licence service
/// writes. Invented fixtures only.
@MainActor
final class SupplierStockServiceTests: XCTestCase {
    private let link = "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideStock000001/edit#gid=42"
    private let secret = Data((0..<32).map { UInt8($0) })
    private var storedSecret: Data?
    private var profile: ConfigProfile?
    private let changes = PassthroughSubject<ConfigProfile?, Never>()
    private var personalData: Data?
    private var directory: URL!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private let transport = FixtureSupplierTransport()
    private let geocoder = FixtureGeocoder()

    private let csv = """
    Part #,Description,Branch,Qty,Price
    QMX90-12,Condenser fan motor,Eastgate,6,189.50
    QMX90-12,Condenser fan motor,Westfield,2,189.50
    QMX90-12,Condenser fan motor,Summit,40,189.50
    """

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("supplier-stock-\(UUID().uuidString)")
        storedSecret = secret
        transport.replies = [:]
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func companyProfile(suppliers: [OpenGlasses.SupplierContract.Entry], sealed: [Int: String]) throws -> ConfigProfile {
        var boxes: [String: String] = [:]
        for (slot, value) in sealed {
            let name = SupplierContract.credentialName(slot: slot)
            boxes[name] = try ProfileContract.Credential.seal(value, name: name, profileId: "fixture-co", companySecret: secret)
        }
        return ConfigProfile(keyId: "k", profileId: "fixture-co", organizationName: "Fixture Heating", issued: clock, leaseDays: 30,
                             credentials: ConfigProfile.SealedCredentials(boxes),
                             suppliers: ConfigProfile.Suppliers(suppliers))
    }

    /// The app's copy of the entry (the profile the phone decodes).
    private var northside: OpenGlasses.SupplierContract.Entry {
        OpenGlasses.SupplierContract.Entry(id: "northside", name: "Northside Supply", access: .link, sheets: [.init(slot: 1)],
                                           branches: [.init(name: "Eastgate", address: "12 Fixture Road, Eastgate", region: "Lakeland",
                                                            country: "CA"),
                                                      .init(name: "Westfield", region: "Lakeland", country: "CA")],
                                           defaultBranch: "Eastgate")
    }

    /// The licence core's copy, compiled into this bundle (the profile the signer writes).
    private var coreNorthside: SupplierContract.Entry {
        SupplierContract.Entry(id: "northside", name: "Northside Supply", access: .link, sheets: [.init(slot: 1)],
                               branches: [.init(name: "Eastgate", address: "12 Fixture Road, Eastgate", region: "Lakeland",
                                                country: "CA"),
                                          .init(name: "Westfield", region: "Lakeland", country: "CA")],
                               defaultBranch: "Eastgate")
    }

    private func service() -> SupplierStockService {
        var seams = SupplierStockService.Seams()
        seams.profile = { self.profile }
        seams.profileChanges = { self.changes.eraseToAnyPublisher() }
        seams.personal = SupplierPersonalLinkStore(read: { self.personalData }, write: { self.personalData = $0 },
                                                   erase: { self.personalData = nil })
        seams.secrets = CompanySecretStore(read: { self.storedSecret }, write: { self.storedSecret = $0 }, erase: { self.storedSecret = nil })
        seams.transport = transport
        seams.now = { self.clock }
        seams.directory = directory
        seams.geocoder = geocoder
        seams.cards = SupplierCardStore.inMemory(MemoryCardStorage())
        return SupplierStockService(seams: seams)
    }

    // MARK: - The profile

    func testTheSignedSuppliersReachThePhoneAndTheLinkOnlyOpensWithTheCompanySecret() throws {
        profile = try companyProfile(suppliers: [northside], sealed: [1: link])
        let document = try JSONEncoder().encode(profile)
        let text = String(decoding: document, as: UTF8.self)
        XCTAssertFalse(text.contains("docs.google.com"), "the profile carries no link in clear")
        let decoded = try JSONDecoder().decode(ConfigProfile.self, from: document)
        XCTAssertEqual(decoded.suppliers?.entries.first??.name, "Northside Supply")
        XCTAssertEqual(OrgCredentialSeal.supplierLink(slot: 1, in: decoded, secrets: .init(read: { self.secret })), link)
        XCTAssertNil(OrgCredentialSeal.supplierLink(slot: 1, in: decoded, secrets: .init(read: { Data(repeating: 9, count: 32) })))
        XCTAssertNil(OrgCredentialSeal.supplierLink(slot: 2, in: decoded, secrets: .init(read: { self.secret })))
    }

    func testTheContractsDocumentDecodesAsTheAppsProfile() throws {
        let box = try ProfileContract.Credential.seal(link, name: "supplierSheet1", profileId: "fixture-co", companySecret: secret)
        let input = ProfileContract.Input(profileId: "fixture-co", organizationName: "Fixture Heating", leaseDays: 30,
                                          credentials: ["supplierSheet1": box], suppliers: [coreNorthside])
        try ProfileContract.check(input, adminPasscode: false, now: clock)
        let document = ProfileContract.document(input, keyId: "k", issued: clock, adminPasscode: nil)
        let app = try JSONDecoder().decode(ConfigProfile.self, from: JSONEncoder().encode(document))
        let resolved = SupplierStockSetup.resolve(profile: app, personal: nil)
        XCTAssertEqual(resolved.suppliers.map(\.id), ["northside"])
        XCTAssertEqual(resolved.suppliers.first?.origin, .company)
        XCTAssertEqual(resolved.suppliers.first?.sheets.map(\.slot), [1])
        XCTAssertEqual(resolved.suppliers.first?.defaultBranch, "Eastgate")
        XCTAssertEqual(OrgCredentialSeal.supplierSheet(slot: 3), "supplierSheet3")
    }

    func testAMalformedSupplierIsDroppedWithoutRefusingTheProfile() throws {
        let json = #"{"format":"openglasses.org-profile","schemaVersion":1,"keyId":"k","profileId":"p","organizationName":"P","issued":0,"leaseDays":30,"settings":{},"suppliers":[{"id":"northside","name":"Northside Supply","sheets":[{"slot":1}],"access":"link"},{"id":"bad id","name":"X","sheets":[{"slot":2}],"access":"link"},{"nope":1},{"id":"third","name":"Third","sheets":[{"slot":1}],"access":"link"}]}"#
        let decoded = try JSONDecoder().decode(ConfigProfile.self, from: Data(json.utf8))
        let resolved = SupplierStockSetup.resolve(profile: decoded, personal: nil)
        XCTAssertEqual(resolved.suppliers.map(\.id), ["northside"])
        XCTAssertEqual(resolved.dropped.count, 3)
        let notAList = try JSONDecoder().decode(ConfigProfile.self, from: Data(#"{"format":"openglasses.org-profile","schemaVersion":1,"keyId":"k","profileId":"p","organizationName":"P","issued":0,"leaseDays":30,"settings":{},"suppliers":{"x":1}}"#.utf8))
        XCTAssertEqual(SupplierStockSetup.resolve(profile: notAList, personal: nil).suppliers, [])
    }

    // MARK: - Reading

    func testALinkSupplierIsReadAsCSVAndKeptWithoutItsLinkOrPrices() async throws {
        profile = try companyProfile(suppliers: [northside], sealed: [1: link])
        transport.replies["docs.google.com"] = .success(Data(csv.utf8))
        let stock = service()
        stock.start()
        XCTAssertEqual(stock.suppliers.map(\.name), ["Northside Supply"])
        let answer = await stock.forQuestion(stock.suppliers[0])
        XCTAssertEqual(answer.source, .live)
        XCTAssertEqual(answer.snapshot?.lines.count, 2, "the row for a branch the company wasn't given is ignored")
        XCTAssertFalse(answer.snapshot?.lines.contains { $0.branch == "Summit" } ?? true)
        XCTAssertEqual(transport.sent.map(\.route), [.supplierSheetLink])
        XCTAssertEqual(transport.sent.first?.url.path, "/spreadsheets/d/1FixtureSheetNorthsideStock000001/export")
        let file = try String(contentsOf: stock.store.fileURL("northside"), encoding: .utf8)
        XCTAssertFalse(file.contains("Summit"), "another branch's row is never kept")
        XCTAssertFalse(file.contains("docs.google.com"))
        XCTAssertFalse(file.contains("1FixtureSheet"))
        XCTAssertFalse(file.contains("189.50"))
    }

    func testAServiceAccountSupplierIsReadThroughTheAPIWithAToken() async throws {
        var entry = northside
        entry.access = .serviceAccount
        profile = try companyProfile(suppliers: [entry], sealed: [1: link])
        transport.replies["sheets.googleapis.com/tabs"] = .success(Data(#"{"sheets":[{"properties":{"sheetId":42,"title":"Branch stock"}}]}"#.utf8))
        transport.replies["sheets.googleapis.com/values"] = .success(Data(#"{"range":"x","majorDimension":"ROWS","values":[["Part #","Description","Branch","Qty"],["QMX90-12","Condenser fan motor","Eastgate","6"]]}"#.utf8))
        let stock = service()
        var asked: [String] = []
        stock.tokens.exchange = { id, _ in
            asked.append(id)
            return .reply(try! SeatSupplierWire.encoder().encode(OpenGlasses.SeatSupplierTokenReply(
                accessToken: "ya29.fixture-token", expiresAt: Int64(self.clock.timeIntervalSince1970) + 3_600)))
        }
        stock.start()
        let read = await stock.test(stock.suppliers[0])
        XCTAssertEqual(try read.get().lines.first?.figure, .count(6))
        XCTAssertEqual(asked, ["northside"])
        XCTAssertEqual(transport.sent.map(\.route), [.supplierSheetAPI, .supplierSheetAPI])
        XCTAssertEqual(transport.sent.map(\.bearer), ["ya29.fixture-token", "ya29.fixture-token"])
        // Within the hour the token and the tab's title are reused.
        clock += 120
        _ = await stock.test(stock.suppliers[0])
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(transport.sent.count, 3)
    }

    func testASupplierThatLeavesTheProfileLosesItsCopy() async throws {
        profile = try companyProfile(suppliers: [northside], sealed: [1: link])
        transport.replies["docs.google.com"] = .success(Data(csv.utf8))
        let stock = service()
        stock.start()
        _ = await stock.test(stock.suppliers[0])
        XCTAssertNotNil(stock.copy(for: "northside"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stock.store.fileURL("northside").path))
        profile = ConfigProfile(keyId: "k", profileId: "fixture-co", organizationName: "Fixture Heating", issued: clock, leaseDays: 30)
        changes.send(profile)
        for _ in 0..<20 where !stock.suppliers.isEmpty { await Task.yield() }
        stock.reconcile()
        XCTAssertTrue(stock.suppliers.isEmpty)
        XCTAssertNil(stock.copy(for: "northside"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stock.store.fileURL("northside").path))
        // Forgetting the profile leaves nothing either.
        profile = nil
        stock.reconcile()
        XCTAssertTrue(stock.suppliers.isEmpty)
    }

    func testAPhoneThatCannotOpenTheLinkReadsNothing() async throws {
        profile = try companyProfile(suppliers: [northside], sealed: [1: link])
        storedSecret = nil
        let stock = service()
        stock.start()
        let read = await stock.test(stock.suppliers[0])
        XCTAssertEqual(read.failureValue, .noLink)
        XCTAssertTrue(transport.sent.isEmpty)
        XCTAssertEqual(stock.outcomes["northside"]?.failure, .noLink)
    }

    // MARK: - A phone with no company (decision 6)

    func testAPhoneWithNoCompanyMayPasteOneLinkAndACompanyPhoneMayNot() async throws {
        let stock = service()
        stock.start()
        XCTAssertThrowsError(try stock.savePersonal(PersonalSupplier(name: "Northside Supply", link: "https://example.test/x")))
        try stock.savePersonal(PersonalSupplier(name: "Northside Supply", link: link, branch: "Eastgate"))
        XCTAssertEqual(stock.suppliers.map(\.id), [PersonalSupplier.id])
        XCTAssertEqual(stock.suppliers.first?.access, .link)
        XCTAssertNotNil(personalData)
        transport.replies["docs.google.com"] = .success(Data(csv.utf8))
        let pasted = await stock.test(stock.suppliers[0])
        XCTAssertNotNil(try? pasted.get())
        stock.removePersonal()
        XCTAssertNil(personalData)
        XCTAssertTrue(stock.suppliers.isEmpty)
        XCTAssertNil(stock.copy(for: PersonalSupplier.id))

        profile = try companyProfile(suppliers: [northside], sealed: [1: link])
        let company = service()
        XCTAssertThrowsError(try company.savePersonal(PersonalSupplier(name: "Mine", link: link))) {
            XCTAssertEqual($0 as? PersonalSupplierError, .companyPhone)
        }
    }

    // MARK: - The tool

    func testTheToolIsOfferedOnlyWithASupplierAndItsDefinitionFollowsTheSuppliers() async throws {
        let stock = service()
        stock.start()
        let tool = SupplierStockTool(service: stock)
        XCTAssertFalse(tool.isOfferedNow)
        let before = tool.description

        profile = try companyProfile(suppliers: [northside], sealed: [1: link])
        stock.reconcile()
        XCTAssertTrue(tool.isOfferedNow)
        XCTAssertTrue(tool.description.contains("Northside Supply"))
        XCTAssertNotEqual(tool.description, before, "a supplier added changes the definition the cache keys on")
        XCTAssertNil((tool.parametersSchema["properties"] as? [String: Any])?["supplier"])

        var second = northside
        second.id = "southgate"; second.name = "Southgate Parts"; second.sheets = [.init(slot: 2)]; second.supplies = "Furnaces and furnace parts"
        profile = try companyProfile(suppliers: [northside, second], sealed: [1: link, 2: link])
        stock.reconcile()
        let supplierProperty = (tool.parametersSchema["properties"] as? [String: Any])?["supplier"] as? [String: Any]
        XCTAssertEqual(supplierProperty?["enum"] as? [String], ["Northside Supply", "Southgate Parts"])
        XCTAssertTrue(tool.description.contains("Southgate Parts (Furnaces and furnace parts)"), tool.description)
    }

    /// The owner's change of 2026-12-03: with no supplier named, every list is read at once and only
    /// the suppliers whose list has the part are named; when none has it, the answer names them all.
    func testWithNoSupplierNamedEveryListIsReadAndOnlyThoseWithThePartAreNamed() async throws {
        var second = northside
        second.id = "southgate"; second.name = "Southgate Parts"; second.sheets = [.init(slot: 2)]; second.defaultBranch = nil
        second.branches = nil
        let other = "https://docs.google.com/spreadsheets/d/1FixtureSheetSouthgateStock0000002/edit"
        profile = try companyProfile(suppliers: [northside, second], sealed: [1: link, 2: other])
        transport.byPath["/spreadsheets/d/1FixtureSheetNorthsideStock000001/export"] = .success(Data(csv.utf8))
        transport.byPath["/spreadsheets/d/1FixtureSheetSouthgateStock0000002/export"] =
            .success(Data("Part,Description,Qty\nFRN-80,Furnace igniter,3\n".utf8))
        let stock = service()
        stock.start()
        let tool = SupplierStockTool(service: stock)

        let motor = try await tool.execute(args: ["action": "check", "part": "QMX90-12"])
        XCTAssertTrue(motor.hasPrefix("Northside Supply's Eastgate branch list shows 6"), motor)
        XCTAssertFalse(motor.contains("Southgate"), "a supplier whose list doesn't have it isn't named")
        XCTAssertEqual(transport.sent.count, 2, "both lists were read")

        let igniter = try await tool.execute(args: ["action": "check", "part": "FRN-80"])
        XCTAssertTrue(igniter.hasPrefix("Southgate Parts' list shows 3 of FRN-80"), igniter)
        XCTAssertFalse(igniter.contains("Northside"))

        let none = try await tool.execute(args: ["action": "check", "part": "ZZT77-01"])
        XCTAssertTrue(none.hasPrefix("None of your suppliers lists ZZT77-01"), none)
        XCTAssertTrue(none.contains("Northside Supply") && none.contains("Southgate Parts"), none)

        let sentBefore = transport.sent.count
        clock += 120
        let named = try await tool.execute(args: ["action": "check", "part": "FRN-80", "supplier": "Southgate Parts"])
        XCTAssertTrue(named.contains("Southgate Parts"))
        XCTAssertEqual(transport.sent.count, sentBefore + 1, "a named supplier's list alone is read")
    }

    func testTheToolAnswersLiveThenFromTheCopyWithItsTime() async throws {
        profile = try companyProfile(suppliers: [northside], sealed: [1: link])
        transport.replies["docs.google.com"] = .success(Data(csv.utf8))
        let stock = service()
        stock.start()
        let tool = SupplierStockTool(service: stock)
        let live = try await tool.execute(args: ["action": "check", "part": "QMX90-12"])
        XCTAssertEqual(live, "Northside Supply's Eastgate branch list shows 6 of QMX90-12, Condenser fan motor. That's their list, not a hold.")

        clock += 600
        transport.replies["docs.google.com"] = .failure(.unreachable)
        let saved = try await tool.execute(args: ["action": "check", "part": "QMX90-12"])
        XCTAssertTrue(saved.contains("showed 6"), saved)
        XCTAssertTrue(saved.contains("as of"), saved)
        XCTAssertTrue(saved.contains("That's their list, not a hold."))
        XCTAssertTrue(saved.contains("couldn't be read just now"))
    }

    /// The owner's change of 2026-12-03: with a recent location, branches with the part go nearest
    /// first; each address is placed once.
    func testWithARecentLocationTheNearestBranchWithThePartComesFirst() async throws {
        profile = try companyProfile(suppliers: [northside], sealed: [1: link])
        transport.replies["docs.google.com"] = .success(Data(csv.utf8))
        geocoder.places["12 Fixture Road, Eastgate"] = .init(latitude: -36.90, longitude: 174.80)
        let stock = service()
        stock.start()
        await stock.placeBranches()
        await stock.placeBranches()
        XCTAssertEqual(geocoder.asked, ["12 Fixture Road, Eastgate"], "an address is placed once")
        let here = CLLocation(coordinate: .init(latitude: -36.85, longitude: 174.76), altitude: 0, horizontalAccuracy: 30,
                              verticalAccuracy: 10, timestamp: Date())
        let tool = SupplierStockTool(service: stock, location: { here })
        let said = try await tool.execute(args: ["action": "check", "part": "QMX90-12"])
        XCTAssertTrue(said.hasPrefix("QMX90-12, Condenser fan motor, nearest in stock: Northside Supply's Eastgate branch, about"), said)
        XCTAssertTrue(said.contains("; Northside Supply's Westfield branch shows 2."), "a branch with no place comes after")
        XCTAssertTrue(said.contains("Straight-line distances."))

        let stale = CLLocation(coordinate: here.coordinate, altitude: 0, horizontalAccuracy: 30, verticalAccuracy: 10,
                               timestamp: Date().addingTimeInterval(-3_600))
        let fallback = try await SupplierStockTool(service: stock, location: { stale }).execute(args: ["action": "check", "part": "QMX90-12"])
        XCTAssertTrue(fallback.hasPrefix("Northside Supply's Eastgate branch list shows 6"), fallback)
    }

    /// The owner's change of 2026-12-03: ten suppliers, read at once within one three-second wait,
    /// the slow ones falling back to their own copies.
    func testTenSuppliersAreReadAtOnceWithinOneWait() async throws {
        var entries: [OpenGlasses.SupplierContract.Entry] = []
        var sealed: [Int: String] = [:]
        for index in 1...10 {
            let key = "1FixtureSheetSupplier\(String(format: "%02d", index))Stock00"
            sealed[index] = "https://docs.google.com/spreadsheets/d/\(key)/edit"
            entries.append(.init(id: "s\(index)", name: "Supplier \(index)", access: .link, sheets: [.init(slot: index)]))
            let path = "/spreadsheets/d/\(key)/export"
            let part = index == 3 ? "FRN-80" : "OTH-\(index)0"
            transport.byPath[path] = .success(Data("Part,Description,Qty\n\(part),Thing \(index),\(index)\n".utf8))
            if [5, 8, 9].contains(index) { transport.slowPaths.insert(path) }
        }
        profile = try companyProfile(suppliers: entries, sealed: sealed)
        let stock = service()
        stock.start()
        XCTAssertEqual(stock.suppliers.count, 10)
        stock.reads.sleep = { _ in try? await Task.sleep(nanoseconds: 400_000_000) }
        let tool = SupplierStockTool(service: stock)
        let started = Date()
        let said = try await tool.execute(args: ["action": "check", "part": "FRN-80"])
        let took = Date().timeIntervalSince(started)
        XCTAssertLessThan(took, 1.5, "one wait for all ten, not ten waits")
        XCTAssertTrue(said.hasPrefix("Supplier 3's list shows 3 of FRN-80"), said)
        XCTAssertFalse(said.contains("Supplier 1's"), "a supplier whose list doesn't have it isn't named")
        XCTAssertTrue(said.contains("Supplier 5's list couldn't be read"), said)
    }

    func testTheOnDeviceModelGetsNamesOnlyBeyondFiveSuppliers() {
        let six = (1...6).map { index in
            SupplierDefinition(id: "s\(index)", name: "Supplier \(index)", supplies: "Furnaces \(index)", access: .link,
                               sheets: [.init(slot: index)], branches: [], defaultBranch: nil, columns: .init(), origin: .company)
        }
        XCTAssertTrue(SupplierStockTool.description(for: six, compact: false).contains("Supplier 6 (Furnaces 6)"))
        XCTAssertFalse(SupplierStockTool.description(for: six, compact: true).contains("Furnaces"))
        XCTAssertTrue(SupplierStockTool.description(for: Array(six.prefix(5)), compact: true).contains("(Furnaces 5)"))
    }

    func testTheToolIsAReadAndRegisteredAsAFieldTool() {
        XCTAssertEqual(OfflineToolPolicy.table["supplier_stock"], .degraded)
        XCTAssertTrue(FieldToolProfile.names.contains("supplier_stock"))
        XCTAssertEqual(SupplierStockTool(service: service()).executionSemantics, .read())
    }
}

/// Answers by host (and, for the API, by which call), and remembers what was sent.
final class FixtureSupplierTransport: SupplierSheetTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var storedReplies: [String: Result<Data, SupplierStockReadFailure>] = [:]
    private var storedByPath: [String: Result<Data, SupplierStockReadFailure>] = [:]
    private var storedSent: [SupplierSheetRequest] = []

    var replies: [String: Result<Data, SupplierStockReadFailure>] {
        get { lock.withLock { storedReplies } }
        set { lock.withLock { storedReplies = newValue } }
    }
    var byPath: [String: Result<Data, SupplierStockReadFailure>] {
        get { lock.withLock { storedByPath } }
        set { lock.withLock { storedByPath = newValue } }
    }
    var sent: [SupplierSheetRequest] { lock.withLock { storedSent } }
    private var storedSlow: Set<String> = []
    var slowPaths: Set<String> {
        get { lock.withLock { storedSlow } }
        set { lock.withLock { storedSlow = newValue } }
    }

    func get(_ request: SupplierSheetRequest) async -> Result<Data, SupplierStockReadFailure> {
        guard URLSessionSupplierSheetTransport.urlRequest(request) != nil else { return .failure(.badLink) }
        lock.withLock { storedSent.append(request) }
        let host = request.url.host ?? ""
        let key = host == SupplierSheetHosts.apiHost ? host + (request.url.path.contains("/values/") ? "/values" : "/tabs") : host
        if slowPaths.contains(request.url.path) { try? await Task.sleep(nanoseconds: 2_000_000_000) }
        if let reply = byPath[request.url.path] { return reply }
        return replies[key] ?? .failure(.unreachable)
    }
}

private extension Result {
    var failureValue: Failure? {
        if case .failure(let failure) = self { return failure }
        return nil
    }
}

final class FixtureGeocoder: SupplierBranchGeocoding, @unchecked Sendable {
    private let lock = NSLock()
    private var storedPlaces: [String: CLLocationCoordinate2D] = [:]
    private var storedAsked: [String] = []
    var places: [String: CLLocationCoordinate2D] {
        get { lock.withLock { storedPlaces } }
        set { lock.withLock { storedPlaces = newValue } }
    }
    var asked: [String] { lock.withLock { storedAsked } }
    func coordinate(of address: String) async -> CLLocationCoordinate2D? {
        lock.withLock { storedAsked.append(address); return storedPlaces[address] }
    }
}
