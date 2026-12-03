import XCTest
import Combine
import CoreLocation
import CryptoKit
@testable import OpenGlasses

/// Plan NS P5 — a supplier added from its in-store card: the card read at its address and verified
/// against the pinned keys (an ephemeral key here, and the fixture key of
/// `Contracts/fixtures/supplier-card-v1/`), the review, the on-phone store (links in the Keychain
/// item, never the file), the ten-supplier limit with the company's, the company's switch, the daily
/// refresh and the refetch after a failed read, and a withdrawal said once. The documents are made
/// with the licence core's copy of the contract (compiled into this bundle), so they are the bytes the
/// licence service serves. Invented supplier, branches and links only.
@MainActor
final class SupplierCardTests: XCTestCase {
    private let cardId = "northsidefixturecard234567"
    private let lakeland = "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideLakeland01/edit#gid=42"
    private let prairie = "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsidePrairie001/edit"
    private let key = Curve25519.Signing.PrivateKey()
    private var keys: [String: String] { ["og-profile-fixture": key.publicKey.rawRepresentation.base64EncodedString()] }
    private let secret = Data((0..<32).map { UInt8($0) })
    private var storedSecret: Data?
    private var profile: ConfigProfile?
    private var allowed = true
    private let changes = PassthroughSubject<ConfigProfile?, Never>()
    private var personalData: Data?
    private var directory: URL!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private let transport = FixtureSupplierTransport()
    private let geocoder = FixtureGeocoder()
    private let fetcher = FixtureCardFetcher()
    private var storage = MemoryCardStorage()

    private let csv = """
    Part #,Description,Branch,On hand
    QMX90-12,Condenser fan motor,Eastgate,6
    QMX90-12,Condenser fan motor,Westfield,2
    """

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("supplier-card-\(UUID().uuidString)")
        storedSecret = secret
        storage = MemoryCardStorage()
        profile = nil
        allowed = true
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Fixtures

    /// The card as the licence core makes it (this bundle's copy of the contract).
    private func card(issuedAt: Int64 = 1_800_000_000, withdrawn: Bool = false, name: String = "Northside Supply",
                      lakelandLink: String? = nil) -> SupplierCard {
        SupplierCard(keyId: "og-profile-fixture", cardId: cardId, name: name, supplies: "Condenser fan motors and furnace parts",
                     branches: [.init(name: "Eastgate", address: "12 Fixture Road, Eastgate", city: "Harbourton", region: "Lakeland",
                                      country: "CA"),
                                .init(name: "Westfield", address: "40 Fixture Avenue, Westfield", region: "Lakeland", country: "CA"),
                                .init(name: "Summit", city: "Summit Falls", region: "Prairie North", country: "CA")],
                     sheets: withdrawn ? [] : [.init(link: lakelandLink ?? lakeland, branches: ["Eastgate", "Westfield"]),
                                               .init(link: prairie, tab: "Stock", branches: ["Summit"])],
                     columns: ["quantity": "On hand"], issuedAt: issuedAt, withdrawn: withdrawn)
    }

    private func document(_ card: SupplierCard, signer: Curve25519.Signing.PrivateKey? = nil) throws -> Data {
        let signer = signer ?? key
        return try SupplierCardWire.document(card) { try signer.signature(for: $0) }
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
        seams.cards = SupplierCardStore.inMemory(storage)
        seams.cardFetcher = fetcher
        seams.cardKeys = keys
        seams.cardsAllowed = { self.allowed }
        return SupplierStockService(seams: seams)
    }

    private func companyProfile(count: Int) throws -> ConfigProfile {
        var boxes: [String: String] = [:]
        var entries: [OpenGlasses.SupplierContract.Entry] = []
        for index in 1...count {
            let name = SupplierContract.credentialName(slot: index)
            boxes[name] = try ProfileContract.Credential.seal(lakeland, name: name, profileId: "fixture-co", companySecret: secret)
            entries.append(.init(id: "s\(index)", name: "Supplier \(index)", access: .link, sheets: [.init(slot: index)]))
        }
        return ConfigProfile(keyId: "k", profileId: "fixture-co", organizationName: "Fixture Heating", issued: clock, leaseDays: 30,
                             credentials: ConfigProfile.SealedCredentials(boxes), suppliers: ConfigProfile.Suppliers(entries))
    }

    /// Review and add, every branch.
    @discardableResult
    private func added(_ stock: SupplierStockService, chosen: [String]? = nil) async throws -> SupplierCardIntake.Review {
        fetcher.replies = [.document(try document(card()))]
        let review = try await stock.fetchCardForReview(cardId).get()
        try stock.addCard(review.card, chosenBranches: chosen)
        return review
    }

    // MARK: - Verification

    func testTheGoldenCardVerifiesAgainstItsKeyAndNeverAgainstTheProductionKeys() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Contracts/fixtures/supplier-card-v1")
        let fixtureKey = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("fixture-key.json")))
                                       as? [String: String])
        let pinned = [try XCTUnwrap(fixtureKey["keyId"]): try XCTUnwrap(fixtureKey["publicKey"])]
        let golden = try Data(contentsOf: folder.appendingPathComponent("card-v1.json"))
        let opened = try SupplierCardVerifier.open(golden, expectedCardId: cardId, keys: pinned).get()
        XCTAssertEqual(opened.name, "Northside Supply")
        XCTAssertEqual(opened.sheets.count, 2)
        XCTAssertEqual(SupplierCardVerifier.open(golden, expectedCardId: cardId), .failure(.unknownKey),
                       "a fixture card never verifies against the keys the app ships with")
        XCTAssertEqual(SupplierCardVerifier.open(try Data(contentsOf: folder.appendingPathComponent("card-profile-domain-v1.json")),
                                                 expectedCardId: cardId, keys: pinned), .failure(.badSignature))
        let withdrawn = try SupplierCardVerifier.open(try Data(contentsOf: folder.appendingPathComponent("card-withdrawn-v1.json")),
                                                      expectedCardId: cardId, keys: pinned).get()
        XCTAssertTrue(withdrawn.withdrawn)
    }

    func testTheAppVerifiesWithTheProfileKeysItPins() throws {
        XCTAssertNotNil(ProfileVerification.productionKeys[ProfileVerification.currentKeyId])
        let signed = try document(card())
        XCTAssertNoThrow(try SupplierCardVerifier.open(signed, expectedCardId: cardId, keys: keys).get())
        let otherKey = ["og-profile-fixture": Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()]
        XCTAssertEqual(SupplierCardVerifier.open(signed, expectedCardId: cardId, keys: otherKey), .failure(.badSignature))
    }

    // MARK: - Addresses on the licence host

    func testTheCodeAndTheLinkNameACardOnTheLicenceHost() {
        let host = LicenceHost.baseURL.host ?? ""
        XCTAssertEqual(SupplierCardAddress.cardId(from: "https://\(host)/s/\(cardId)"), cardId)
        XCTAssertEqual(SupplierCardAddress.cardId(from: "avenkin://add-supplier?card=\(cardId)"), cardId)
        XCTAssertNil(SupplierCardAddress.cardId(from: "https://evil.invalid/s/\(cardId)"))
        XCTAssertNil(SupplierCardAddress.cardId(from: lakeland), "a sheet link is not a card")
        XCTAssertEqual(SupplierCardAddress.cardURL(cardId)?.absoluteString, "https://\(host)/s/\(cardId)/card")
        XCTAssertEqual(SupplierCardContract.deepLinkHost, "add-supplier")
    }

    func testTheFetcherAsksTheLicenceHostByTheCardIdAloneAndReadsTheStatus() async {
        final class Asked: @unchecked Sendable { var urls: [URL] = [] }
        let asked = Asked()
        func fetcher(_ status: Int) -> BoundedSupplierCardFetcher {
            BoundedSupplierCardFetcher(get: { url in asked.urls.append(url); return (status, Data("{}".utf8)) })
        }
        let ok = await fetcher(200).fetch(cardId: cardId)
        XCTAssertEqual(ok, .document(Data("{}".utf8)))
        let gone404 = await fetcher(404).fetch(cardId: cardId)
        let gone410 = await fetcher(410).fetch(cardId: cardId)
        let down = await fetcher(503).fetch(cardId: cardId)
        XCTAssertEqual(gone404, .gone)
        XCTAssertEqual(gone410, .gone)
        XCTAssertEqual(down, .unreachable)
        XCTAssertTrue(asked.urls.allSatisfy { $0.absoluteString == "https://\(LicenceHost.baseURL.host ?? "")/s/\(cardId)/card" })
        XCTAssertTrue(asked.urls.allSatisfy { $0.query == nil }, "nothing but the card's id is sent")
        XCTAssertEqual(BoundedHTTPClient.Profile.supplierCard.maximumRedirects, 0)
        XCTAssertTrue(BoundedHTTPClient.Profile.supplierCard.readsOnlyTheStatusOfAnError)
        XCTAssertEqual(BoundedHTTPClient.Profile.supplierCard.maximumBytes, SupplierCardContract.maximumDocumentBytes)
    }

    // MARK: - Review and add

    func testAVerifiedCardIsReviewedAndAddedWithItsLinksInTheKeychainItemOnly() async throws {
        let stock = service()
        stock.start()
        let review = try await added(stock)
        XCTAssertFalse(review.alreadyAdded)
        XCTAssertEqual(stock.suppliers.map(\.name), ["Northside Supply"])
        XCTAssertEqual(stock.suppliers.first?.origin, .card(cardId))
        XCTAssertEqual(stock.suppliers.first?.id, "card-\(cardId)")
        XCTAssertEqual(stock.suppliers.first?.sheets.map(\.slot), [1, 2])
        XCTAssertTrue(stock.isOffered)

        let file = String(decoding: try XCTUnwrap(storage.file), as: UTF8.self)
        XCTAssertFalse(file.contains("docs.google.com"), "no link in the file")
        XCTAssertFalse(file.contains("1FixtureSheet"))
        XCTAssertTrue(file.contains("Northside Supply"))
        let links = try JSONDecoder().decode([String: [String]].self, from: XCTUnwrap(storage.links))
        XCTAssertEqual(links, [cardId: [lakeland, prairie]])

        // Read as a company supplier would be, by its link, nearest first.
        transport.replies["docs.google.com"] = .success(Data(csv.utf8))
        let answer = await stock.forQuestion(stock.suppliers[0])
        XCTAssertEqual(answer.source, .live)
        XCTAssertEqual(transport.sent.map(\.route), [.supplierSheetLink, .supplierSheetLink])
    }

    func testOnlyTheChosenBranchesAndTheirSheetsAreRead() async throws {
        let stock = service()
        stock.start()
        try await added(stock, chosen: ["Eastgate"])
        let supplier = try XCTUnwrap(stock.suppliers.first)
        XCTAssertEqual(supplier.branches.map(\.name), ["Eastgate"])
        XCTAssertEqual(supplier.sheets.map(\.slot), [1], "the Prairie sheet covers no chosen branch")
        XCTAssertEqual(supplier.defaultBranch, "Eastgate")
        transport.replies["docs.google.com"] = .success(Data(csv.utf8))
        let answer = await stock.forQuestion(supplier)
        XCTAssertEqual(answer.snapshot?.lines.map(\.branch), ["Eastgate"], "Westfield's row is not kept")
        XCTAssertEqual(transport.sent.map(\.url.path), ["/spreadsheets/d/1FixtureSheetNorthsideLakeland01/export"])
    }

    func testACardThatFailsVerificationIsRefusedOutrightAndNothingIsKept() async throws {
        let stock = service()
        stock.start()
        fetcher.replies = [.document(try document(card(name: "Trusted Parts Co"), signer: Curve25519.Signing.PrivateKey()))]
        let result = await stock.fetchCardForReview(cardId)
        guard case .failure(let failure) = result else { return XCTFail("a card that doesn't verify is never reviewed") }
        XCTAssertFalse(failure.text.contains("Trusted Parts Co"), "never named by the name it claims")
        XCTAssertTrue(stock.suppliers.isEmpty)
        XCTAssertNil(storage.file)
        XCTAssertNil(storage.links)

        // Read at another card's address: refused too.
        fetcher.replies = [.document(try document(card()))]
        let wrong = await stock.fetchCardForReview("aaaaaaaaaaaaaaaaaaaaaaaaaa")
        XCTAssertNil(try? wrong.get())
        fetcher.replies = [.gone]
        let gone = await stock.fetchCardForReview(cardId)
        XCTAssertNil(try? gone.get())
        fetcher.replies = [.document(try document(card(withdrawn: true)))]
        let withdrawn = await stock.fetchCardForReview(cardId)
        XCTAssertNil(try? withdrawn.get())
    }

    func testTheReviewListsBranchesNearestFirstWhenThePhoneKnowsWhereItIs() async throws {
        let stock = service()
        stock.start()
        geocoder.places = ["12 Fixture Road, Eastgate": .init(latitude: 49.0, longitude: -97.0),
                           "40 Fixture Avenue, Westfield": .init(latitude: 49.9, longitude: -97.1)]
        let here = CLLocation(coordinate: .init(latitude: 49.85, longitude: -97.1), altitude: 0, horizontalAccuracy: 10,
                              verticalAccuracy: 10, timestamp: clock)
        stock.location = { here }
        fetcher.replies = [.document(try document(card()))]
        let review = try await stock.fetchCardForReview(cardId).get()
        XCTAssertEqual(review.branches.map(\.name), ["Westfield", "Eastgate", "Summit"], "placed nearest first, unplaced after")
        XCTAssertEqual(review.card.branches.map(\.name), ["Eastgate", "Westfield", "Summit"])

        stock.location = { nil }
        fetcher.replies = [.document(try document(card()))]
        let unlocated = try await stock.fetchCardForReview(cardId).get()
        XCTAssertEqual(unlocated.branches.map(\.name), ["Eastgate", "Westfield", "Summit"], "the card's order without a location")
        XCTAssertEqual(SupplierCardBranchOrder.regions(unlocated.branches).map(\.region), ["Lakeland", "Prairie North"])
        XCTAssertEqual(SupplierCardBranchOrder.regions(unlocated.branches).first?.names, ["Eastgate", "Westfield"])
    }

    func testTheIntakeTakesACodeAndAddsWithTheBranchesChosen() async throws {
        let stock = service()
        stock.start()
        let intake = SupplierCardIntake(service: { stock })
        XCTAssertFalse(intake.open(lakeland), "a sheet link is left for the paste flow")
        XCTAssertEqual(intake.stage, .idle)
        fetcher.replies = [.document(try document(card()))]
        XCTAssertTrue(intake.open("https://\(LicenceHost.baseURL.host ?? "")/s/\(cardId)"))
        for _ in 0..<50 where intake.stage == .fetching { try await Task.sleep(nanoseconds: 10_000_000) }
        guard case .review = intake.stage else { return XCTFail("expected a review, got \(intake.stage)") }
        XCTAssertEqual(intake.chosen, ["Eastgate", "Westfield", "Summit"], "every branch to start with")
        intake.chosen = ["Summit"]
        intake.add()
        XCTAssertEqual(intake.stage, .added("Northside Supply"))
        XCTAssertEqual(stock.cardSuppliers.first?.chosenBranches, ["Summit"])
        XCTAssertEqual(stock.suppliers.first?.sheets.map(\.slot), [2])
    }

    // MARK: - The ten-supplier limit and the company's switch

    func testCardSuppliersCountTowardTenWithTheCompanys() async throws {
        profile = try companyProfile(count: 10)
        let stock = service()
        stock.start()
        XCTAssertEqual(stock.suppliers.count, 10)
        fetcher.replies = [.document(try document(card()))]
        let review = try await stock.fetchCardForReview(cardId).get()
        XCTAssertThrowsError(try stock.addCard(review.card, chosenBranches: nil)) { error in
            XCTAssertEqual(error as? SupplierCardAddError, .tooMany)
        }

        profile = try companyProfile(count: 9)
        stock.reconcile()
        try stock.addCard(review.card, chosenBranches: nil)
        XCTAssertEqual(stock.suppliers.count, 10)
        XCTAssertEqual(stock.suppliers.last?.name, "Northside Supply")

        // The company adds a tenth of its own: the company's come first, and the card waits.
        profile = try companyProfile(count: 10)
        stock.reconcile()
        XCTAssertEqual(stock.suppliers.count, 10)
        XCTAssertFalse(stock.suppliers.contains { $0.cardId != nil })
        XCTAssertTrue(stock.dropped.contains { $0.hasPrefix("Northside Supply:") })
    }

    func testACompanyThatTurnsCardsOffHidesTheRowRefusesTheCodeAndStopsReadingThem() async throws {
        let stock = service()
        stock.start()
        try await added(stock)
        profile = try companyProfile(count: 1)
        stock.reconcile()
        XCTAssertTrue(stock.cardsAllowedHere)
        XCTAssertEqual(stock.suppliers.count, 2)

        allowed = false
        stock.reconcile()
        XCTAssertFalse(stock.cardsAllowedHere)
        XCTAssertEqual(stock.suppliers.map(\.id), ["s1"])
        XCTAssertEqual(stock.cardSuppliers.count, 1, "kept, not read, so turning it back on restores it")
        let refused = await stock.fetchCardForReview(cardId)
        XCTAssertNil(try? refused.get())
        XCTAssertEqual(fetcher.count, 1, "nothing is fetched while it is off")
        XCTAssertThrowsError(try stock.addCard(card().appCopy, chosenBranches: nil))

        profile = nil
        stock.reconcile()
        XCTAssertTrue(stock.cardsAllowedHere, "a phone with no company always may")
    }

    func testTheSettingIsTheCompanysOwnAndAllowedByDefault() {
        XCTAssertEqual(SettingKey.organizationAllowsSupplierCards.kind, .profileOwned(.bool))
        XCTAssertEqual(ProfileContract.allowList["organizationAllowsSupplierCards"], "owned:bool")
        XCTAssertTrue(ProfileContract.administratorEditableSettings.contains("organizationAllowsSupplierCards"))
        XCTAssertTrue(Config.organizationAllowsSupplierCards, "allowed unless a profile says false")
    }

    // MARK: - Refresh and withdrawal

    func testTheRefreshDecisions() throws {
        let held = CardSupplier(card: card().appCopy, chosenBranches: nil, addedAt: clock)
        XCTAssertEqual(SupplierCardRefresh.decide(.document(try document(card(issuedAt: 1_800_000_100))), held: held, keys: keys),
                       .replace(card(issuedAt: 1_800_000_100).appCopy))
        XCTAssertEqual(SupplierCardRefresh.decide(.document(try document(card())), held: held, keys: keys), .unchanged)
        XCTAssertEqual(SupplierCardRefresh.decide(.document(try document(card(issuedAt: 1_700_000_000))), held: held, keys: keys),
                       .keep(reason: "older"))
        XCTAssertEqual(SupplierCardRefresh.decide(.document(try document(card(issuedAt: 1_800_000_100), signer: .init())), held: held, keys: keys),
                       .keep(reason: "badSignature"))
        XCTAssertEqual(SupplierCardRefresh.decide(.document(try document(card(withdrawn: true))), held: held, keys: keys), .remove)
        XCTAssertEqual(SupplierCardRefresh.decide(.gone, held: held, keys: keys), .remove)
        XCTAssertEqual(SupplierCardRefresh.decide(.unreachable, held: held, keys: keys), .retryLater)
        XCTAssertEqual(SupplierCardRefresh.decide(.blockedLocalOnly, held: held, keys: keys), .retryLater)

        XCTAssertFalse(SupplierCardRefresh.isDue(held, now: clock.addingTimeInterval(3_600)))
        XCTAssertTrue(SupplierCardRefresh.isDue(held, now: clock.addingTimeInterval(86_400)))
    }

    func testAChangedCardReplacesTheOneHeldAndItsLinks() async throws {
        let stock = service()
        stock.start()
        try await added(stock, chosen: ["Eastgate"])
        let moved = "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideMovedTab01/edit"
        fetcher.replies = [.document(try document(card(issuedAt: 1_800_090_000, lakelandLink: moved)))]
        clock = clock.addingTimeInterval(86_400)
        await stock.refreshDueCards()
        XCTAssertEqual(fetcher.count, 2)
        XCTAssertEqual(stock.cardSuppliers.first?.issuedAt, 1_800_090_000)
        XCTAssertEqual(stock.cardSuppliers.first?.chosenBranches, ["Eastgate"], "the person's choice stays")
        let links = try JSONDecoder().decode([String: [String]].self, from: XCTUnwrap(storage.links))
        XCTAssertEqual(links[cardId]?.first, moved)

        // Not due again within the day.
        await stock.refreshDueCards()
        XCTAssertEqual(fetcher.count, 2)
    }

    func testAWithdrawnOrGoneCardRemovesTheSupplierAndIsSaidOnce() async throws {
        let stock = service()
        stock.start()
        try await added(stock)
        transport.replies["docs.google.com"] = .success(Data(csv.utf8))
        _ = await stock.forQuestion(stock.suppliers[0])
        XCTAssertNotNil(stock.copy(for: "card-\(cardId)"))

        fetcher.replies = [.document(try document(card(issuedAt: 1_800_086_400, withdrawn: true)))]
        await stock.refreshCard(cardId)
        XCTAssertTrue(stock.suppliers.isEmpty)
        XCTAssertTrue(stock.cardSuppliers.isEmpty)
        XCTAssertNil(stock.copy(for: "card-\(cardId)"), "its copy goes with it")
        XCTAssertNil(storage.links, "its links go with it")
        XCTAssertFalse(FileManager.default.fileExists(atPath: stock.store.fileURL("card-\(cardId)").path))

        let said = stock.takeWithdrawalNotices()
        XCTAssertEqual(said, ["Northside Supply's stock list was withdrawn by its publisher and removed from this phone."])
        XCTAssertEqual(stock.takeWithdrawalNotices(), [], "said once")

        // A 404 is the same.
        try await added(stock)
        fetcher.replies = [.gone]
        await stock.refreshCard(cardId)
        XCTAssertTrue(stock.cardSuppliers.isEmpty)
        XCTAssertEqual(stock.withdrawnNames, ["Northside Supply"])
    }

    func testACardThatWontVerifyOnRefreshKeepsTheOldOneAndSaysNothing() async throws {
        let stock = service()
        stock.start()
        try await added(stock)
        fetcher.replies = [.document(try document(card(issuedAt: 1_800_090_000, name: "Southside Supply"), signer: .init()))]
        await stock.refreshCard(cardId)
        XCTAssertEqual(stock.cardSuppliers.first?.name, "Northside Supply")
        XCTAssertEqual(stock.cardSuppliers.first?.issuedAt, 1_800_000_000)
        XCTAssertEqual(stock.takeWithdrawalNotices(), [])
        let links = try JSONDecoder().decode([String: [String]].self, from: XCTUnwrap(storage.links))
        XCTAssertEqual(links[cardId], [lakeland, prairie])
    }

    func testAFailedSheetReadFetchesTheCardAgainOncePerStreak() async throws {
        let stock = service()
        stock.start()
        try await added(stock)
        XCTAssertEqual(fetcher.count, 1)
        transport.replies["docs.google.com"] = .failure(.notShared)
        fetcher.replies = [.document(try document(card()))]
        _ = await stock.test(stock.suppliers[0])
        for _ in 0..<50 where fetcher.count < 2 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(fetcher.count, 2, "fetched again at once")
        _ = await stock.test(stock.suppliers[0])
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(fetcher.count, 2, "not again in the same streak")

        transport.replies["docs.google.com"] = .success(Data(csv.utf8))
        _ = await stock.test(stock.suppliers[0])
        transport.replies["docs.google.com"] = .failure(.notFound)
        _ = await stock.test(stock.suppliers[0])
        for _ in 0..<50 where fetcher.count < 3 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(fetcher.count, 3, "a new streak fetches again")

        transport.replies["docs.google.com"] = .success(Data(csv.utf8))
        _ = await stock.test(stock.suppliers[0])
        transport.replies["docs.google.com"] = .failure(.unreachable)
        _ = await stock.test(stock.suppliers[0])
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(fetcher.count, 3, "the network failing is not the card's doing")
    }

    func testTheToolSaysAWithdrawalOnceBeforeItsAnswer() async throws {
        profile = try companyProfile(count: 1)
        let stock = service()
        stock.start()
        try await added(stock)
        fetcher.replies = [.gone]
        await stock.refreshCard(cardId)
        let tool = SupplierStockTool(service: stock)
        transport.replies["docs.google.com"] = .success(Data(csv.utf8))
        let first = try await tool.execute(args: ["action": "check", "part": "QMX90-12"])
        XCTAssertTrue(first.hasPrefix("Northside Supply's stock list was withdrawn by its publisher and removed from this phone."), first)
        let second = try await tool.execute(args: ["action": "check", "part": "QMX90-12"])
        XCTAssertFalse(second.contains("withdrawn"), second)
    }

    // MARK: - The store

    func testTheDeviceFileIsProtectedExcludedFromBackupAndHoldsNoLink() throws {
        var store = SupplierCardStore.device(directory: directory)
        let memory = MemoryCardStorage()
        store.readLinks = { memory.links }
        store.writeLinks = { memory.links = $0 }
        var file = SupplierCardFile()
        file.suppliers = [CardSupplier(card: card().appCopy, chosenBranches: nil, addedAt: clock)]
        try store.save(file, links: [cardId: [lakeland, prairie], "aaaaaaaaaaaaaaaaaaaaaaaaaa": [prairie]])
        let url = directory.appendingPathComponent("supplier-cards/cards.v1.json")
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("docs.google.com"))
        XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(store.load(), file)
        XCTAssertEqual(store.links().keys.sorted(), [cardId], "a link with no card is dropped")
        store.removeEverything()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNil(memory.links)
    }

    func testTheStoresAreRegistered() {
        XCTAssertEqual(SensitiveStore.supplierCardLinks.record.protection, .keychainAfterFirstUnlockThisDeviceOnly)
        XCTAssertEqual(SensitiveStore.supplierCardSuppliers.record.protection, .completeUntilFirstUserAuthentication)
        XCTAssertTrue(SensitiveStore.supplierCardSuppliers.record.backupExcluded)
        XCTAssertEqual(SupplierCardStore.keychainAccount, "supplierStock.cards")
    }

    // MARK: - The app's link

    func testTheAppsLinkRaisesAReviewAndActsOnNothingByItself() throws {
        let link = try XCTUnwrap(URL(string: "avenkin://add-supplier?card=\(cardId)"))
        XCTAssertTrue(DeepLinkScheme.isApp(link))
        XCTAssertEqual(link.host, SupplierCardContract.deepLinkHost)
        XCTAssertEqual(privacyRoute(for: link), .addSupplier)
        XCTAssertFalse(DeepLinkTrust.requiresTrustedCaller(host: link.host, action: link.lastPathComponent),
                       "a code scanned in a shop can't carry the widgets' token; the review is the control")
        let app = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources/App/OpenGlassesApp.swift"), encoding: .utf8)
        XCTAssertTrue(app.contains("url.host == SupplierCardContract.deepLinkHost"))
        XCTAssertTrue(app.contains("SupplierCardIntake.shared.open("))
        XCTAssertTrue(app.contains("SupplierCardIntakeHost(intake: SupplierCardIntake.shared)"))
    }

    // MARK: - The route

    func testTheRouteIsTheLicenceHostsAndCarriesNothingAboutThePerson() {
        XCTAssertEqual(NetworkRoute.supplierCard.dataClasses, [.telemetryFree])
        XCTAssertEqual(NetworkRoute.supplierCard.endpointClass, .firstPartyCloud)
        XCTAssertEqual(NetworkRoute.supplierCard.boundedClientSender, "BoundedSupplierCardFetcher")
        XCTAssertEqual(NetworkRoute.supplierCard.medicalPolicy, .blockedWhenLocalOnly)
    }
}

// MARK: - Test doubles

extension SupplierCard {
    /// The app's own copy of a card the core made: the same bytes, decoded by the app.
    var appCopy: OpenGlasses.SupplierCard {
        // swiftlint:disable:next force_try
        try! JSONDecoder().decode(OpenGlasses.SupplierCard.self, from: SupplierCardWire.encoder().encode(self))
    }
}

/// The card store's two halves in memory.
final class MemoryCardStorage: @unchecked Sendable {
    var file: Data?
    var links: Data?
}

extension SupplierCardStore {
    static func inMemory(_ storage: MemoryCardStorage) -> SupplierCardStore {
        SupplierCardStore(readFile: { storage.file }, writeFile: { storage.file = $0 },
                          readLinks: { storage.links }, writeLinks: { storage.links = $0 })
    }
}

/// Answers card fetches in order, the last answer repeating; counts them.
final class FixtureCardFetcher: SupplierCardFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [SupplierCardFetch] = []
    private var asked = 0
    var replies: [SupplierCardFetch] {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
    var count: Int { lock.withLock { asked } }

    func fetch(cardId: String) async -> SupplierCardFetch {
        lock.withLock {
            asked += 1
            guard !stored.isEmpty else { return .unreachable }
            return stored.count > 1 ? stored.removeFirst() : stored[0]
        }
    }
}
