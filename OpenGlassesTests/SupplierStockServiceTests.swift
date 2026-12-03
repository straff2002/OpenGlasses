import XCTest
import Combine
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

    private let csv = """
    Part #,Description,Branch,Qty,Price
    QMX90-12,Condenser fan motor,Eastgate,6,189.50
    QMX90-12,Condenser fan motor,Westfield,2,189.50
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
        OpenGlasses.SupplierContract.Entry(id: "northside", name: "Northside Supply", slot: 1, access: .link,
                                           branches: ["Eastgate", "Westfield"], defaultBranch: "Eastgate")
    }

    /// The licence core's copy, compiled into this bundle (the profile the signer writes).
    private var coreNorthside: SupplierContract.Entry {
        SupplierContract.Entry(id: "northside", name: "Northside Supply", slot: 1, access: .link,
                               branches: ["Eastgate", "Westfield"], defaultBranch: "Eastgate")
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
        XCTAssertEqual(resolved.suppliers.first?.origin, .company(slot: 1))
        XCTAssertEqual(resolved.suppliers.first?.defaultBranch, "Eastgate")
        XCTAssertEqual(OrgCredentialSeal.supplierSheet(slot: 3), "supplierSheet3")
    }

    func testAMalformedSupplierIsDroppedWithoutRefusingTheProfile() throws {
        let json = #"{"format":"openglasses.org-profile","schemaVersion":1,"keyId":"k","profileId":"p","organizationName":"P","issued":0,"leaseDays":30,"settings":{},"suppliers":[{"id":"northside","name":"Northside Supply","slot":1,"access":"link"},{"id":"bad id","name":"X","slot":2,"access":"link"},{"nope":1},{"id":"third","name":"Third","slot":1,"access":"link"}]}"#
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
        XCTAssertEqual(answer.snapshot?.lines.count, 2)
        XCTAssertEqual(transport.sent.map(\.route), [.supplierSheetLink])
        XCTAssertEqual(transport.sent.first?.url.path, "/spreadsheets/d/1FixtureSheetNorthsideStock000001/export")
        let file = try String(contentsOf: stock.store.fileURL("northside"), encoding: .utf8)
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
        stock.tokens.exchange = { id in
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
        XCTAssertNotNil(try? await stock.test(stock.suppliers[0]).get())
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
        second.id = "southgate"; second.name = "Southgate Parts"; second.slot = 2
        profile = try companyProfile(suppliers: [northside, second], sealed: [1: link, 2: link])
        stock.reconcile()
        let supplierProperty = (tool.parametersSchema["properties"] as? [String: Any])?["supplier"] as? [String: Any]
        XCTAssertEqual(supplierProperty?["enum"] as? [String], ["Northside Supply", "Southgate Parts"])
        let which = try await tool.execute(args: ["action": "check", "part": "QMX90-12"])
        XCTAssertEqual(which, "Which supplier: Northside Supply or Southgate Parts?")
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
    private var storedSent: [SupplierSheetRequest] = []

    var replies: [String: Result<Data, SupplierStockReadFailure>] {
        get { lock.withLock { storedReplies } }
        set { lock.withLock { storedReplies = newValue } }
    }
    var sent: [SupplierSheetRequest] { lock.withLock { storedSent } }

    func get(_ request: SupplierSheetRequest) async -> Result<Data, SupplierStockReadFailure> {
        guard URLSessionSupplierSheetTransport.urlRequest(request) != nil else { return .failure(.badLink) }
        lock.withLock { storedSent.append(request) }
        let host = request.url.host ?? ""
        let key = host == SupplierSheetHosts.apiHost ? host + (request.url.path.contains("/values/") ? "/values" : "/tabs") : host
        return replies[key] ?? .failure(.unreachable)
    }
}

private extension Result {
    var failureValue: Failure? {
        if case .failure(let failure) = self { return failure }
        return nil
    }
}
