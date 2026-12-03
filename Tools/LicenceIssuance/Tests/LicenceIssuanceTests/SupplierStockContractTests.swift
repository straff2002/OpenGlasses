import XCTest
@testable import LicenceIssuance

/// Plan NS: the profile's `suppliers` section, the sealed sheet links, the sheet link's reading and
/// the `supplier-token` seat action. Invented fixtures only.
final class SupplierStockContractTests: XCTestCase {
    private let link = "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideStock000001/edit#gid=42"
    private var secret: Data { Data((0..<32).map { UInt8($0) }) }

    private func northside(access: SupplierContract.Access = .link) -> SupplierContract.Entry {
        SupplierContract.Entry(id: "northside", name: "Northside Supply", access: access, sheets: [.init(slot: 1)],
                               branches: [.init(name: "Eastgate", address: "12 Fixture Road, Eastgate", city: "Harbourton",
                                                region: "Lakeland", country: "CA"),
                                          .init(name: "Westfield", region: "Lakeland", country: "CA")],
                               defaultBranch: "Eastgate")
    }

    private func input(suppliers: [SupplierContract.Entry]?, sealed: [String]) throws -> ProfileContract.Input {
        var boxes: [String: String] = [:]
        for name in sealed {
            boxes[name] = try ProfileContract.Credential.seal(link, name: name, profileId: "fixture-co", companySecret: secret)
        }
        return ProfileContract.Input(profileId: "fixture-co", organizationName: "Fixture Heating", leaseDays: 30,
                                     credentials: boxes.isEmpty ? nil : boxes, suppliers: suppliers)
    }

    // MARK: - The profile section

    func testEverySheetNeedsItsSlotsSealedLinkAndNoLinkIsSealedForNobody() throws {
        XCTAssertNoThrow(try ProfileContract.check(input(suppliers: [northside()], sealed: ["supplierSheet1"]),
                                                   adminPasscode: false, now: Date()))
        XCTAssertThrowsError(try ProfileContract.check(input(suppliers: [northside()], sealed: []), adminPasscode: false, now: Date()))
        XCTAssertThrowsError(try ProfileContract.check(input(suppliers: [northside()], sealed: ["supplierSheet1", "supplierSheet2"]),
                                                       adminPasscode: false, now: Date()))
        XCTAssertThrowsError(try ProfileContract.check(input(suppliers: nil, sealed: ["supplierSheet3"]), adminPasscode: false, now: Date()))
        XCTAssertThrowsError(try ProfileContract.check(input(suppliers: [], sealed: []), adminPasscode: false, now: Date()))
    }

    func testTheLinkSealsUnderItsSlotsNameAndFitsTheCredentialRule() throws {
        XCTAssertEqual(SupplierContract.credentialNames.count, 20)
        XCTAssertTrue(SupplierContract.credentialNames.contains("supplierSheet20"))
        XCTAssertFalse(SupplierContract.credentialNames.contains("supplierSheet21"))
        XCTAssertTrue(ProfileContract.Credential.names.isSuperset(of: SupplierContract.credentialNames))
        XCTAssertTrue(ProfileContract.Credential.isAcceptableValue(link))
        let box = try ProfileContract.Credential.seal(link, name: "supplierSheet2", profileId: "fixture-co", companySecret: secret)
        XCTAssertFalse(box.contains("1FixtureSheet"))
        XCTAssertEqual(try ProfileContract.Credential.open(box, name: "supplierSheet2", profileId: "fixture-co", companySecret: secret), link)
        XCTAssertThrowsError(try ProfileContract.Credential.open(box, name: "supplierSheet1", profileId: "fixture-co", companySecret: secret))
    }

    func testUpToTenSuppliersAndTwentySheetLinksEachSlotOnce() throws {
        let ten = (1...10).map { SupplierContract.Entry(id: "s\($0)", name: "Supplier \($0)", access: .link,
                                                         sheets: [.init(slot: $0 * 2 - 1), .init(slot: $0 * 2)]) }
        XCTAssertNil(SupplierContract.problem(ten, sealedNames: SupplierContract.credentialNames))
        var eleven = ten
        eleven.append(SupplierContract.Entry(id: "s11", name: "Supplier 11", access: .link, sheets: [.init(slot: 1)]))
        XCTAssertNotNil(SupplierContract.problem(eleven, sealedNames: SupplierContract.credentialNames))
        var sameSlot = Array(ten.prefix(2))
        sameSlot[1].sheets[0].slot = 1
        XCTAssertNotNil(SupplierContract.problem(sameSlot, sealedNames: SupplierContract.credentialNames))
        var sameId = Array(ten.prefix(2))
        sameId[1].id = "s1"
        XCTAssertNotNil(SupplierContract.problem(sameId, sealedNames: SupplierContract.credentialNames))
        var noSheet = northside(); noSheet.sheets = []
        XCTAssertNotNil(SupplierContract.entryProblem(noSheet))
        var slot21 = northside(); slot21.sheets = [.init(slot: 21)]
        XCTAssertNotNil(SupplierContract.entryProblem(slot21))
    }

    func testAnEntrysNamesBranchesAndColumnsAreChecked() {
        XCTAssertNil(SupplierContract.entryProblem(northside()))
        var entry = northside()
        entry.id = "Northside Supply"
        XCTAssertNotNil(SupplierContract.entryProblem(entry), "an id is lower-case letters, digits, - and _")
        entry = northside(); entry.name = "Northside\nSupply"
        XCTAssertNotNil(SupplierContract.entryProblem(entry))
        entry = northside(); entry.defaultBranch = "Harbour"
        XCTAssertNotNil(SupplierContract.entryProblem(entry), "the default branch is one of the branches")
        entry = northside(); entry.defaultBranch = "  eastgate "
        XCTAssertNotNil(SupplierContract.entryProblem(entry), "plain text: no spaces around")
        entry = northside(); entry.defaultBranch = "EASTGATE"
        XCTAssertNil(SupplierContract.entryProblem(entry), "matched without regard to case")
        entry = northside(); entry.branches = [.init(name: "Eastgate", region: "Lakeland"), .init(name: "east  gate", region: "Lakeland")]
        entry.defaultBranch = nil
        XCTAssertNil(SupplierContract.entryProblem(entry), "different words")
        entry.branches?.append(.init(name: "EASTGATE", region: "Lakeland"))
        XCTAssertNotNil(SupplierContract.entryProblem(entry), "the same branch twice")
        entry = northside(); entry.branches = (1...51).map { .init(name: "Branch \($0)", region: "Lakeland") }; entry.defaultBranch = nil
        XCTAssertNotNil(SupplierContract.entryProblem(entry), "fifty branches at most")
        for bad in ["", String(repeating: "a", count: 201), "see https://maps.example.test/x", "line one\nline two"] {
            entry = northside(); entry.branches = [.init(name: "Eastgate", address: bad, region: "Lakeland")]
            XCTAssertNotNil(SupplierContract.entryProblem(entry), bad)
        }
        entry = northside(); entry.branches = [.init(name: "Eastgate", region: "")]
        XCTAssertNotNil(SupplierContract.entryProblem(entry), "a region is required")
        entry = northside(); entry.branches = [.init(name: "Eastgate", region: "Lakeland", country: "can")]
        XCTAssertNotNil(SupplierContract.entryProblem(entry))
        entry = northside(); entry.branches = [.init(name: "Eastgate", region: "Lakeland", tags: ["a", "b", "c", "d", "e", "f"])]
        XCTAssertNotNil(SupplierContract.entryProblem(entry), "five tags at most")
        entry = northside(); entry.supplies = "Condensing units and their parts"
        XCTAssertNil(SupplierContract.entryProblem(entry))
        for bad in ["", String(repeating: "x", count: 81), "Units, see https://example.test", "www.example.test parts",
                    "ask parts@example.test", "two\nlines"] {
            entry = northside(); entry.supplies = bad
            XCTAssertNotNil(SupplierContract.entryProblem(entry), bad)
        }
        entry = northside(); entry.sheets = [.init(slot: 1, connection: "east-file")]
        XCTAssertNotNil(SupplierContract.entryProblem(entry), "a link sheet names no connection")
        entry = northside(access: .serviceAccount); entry.sheets = [.init(slot: 1, connection: "east-file")]
        XCTAssertNil(SupplierContract.entryProblem(entry))
        entry = northside(); entry.columns = ["quantity": "Avail"]
        XCTAssertNil(SupplierContract.entryProblem(entry))
        entry = northside(); entry.columns = ["price": "Cost"]
        XCTAssertNotNil(SupplierContract.entryProblem(entry), "a price column is never read, so never named")
    }

    func testTheRegionLabelFollowsTheCountry() {
        XCTAssertEqual(SupplierContract.RegionLabel.forCountry("CA").rawValue, "Province")
        XCTAssertEqual(SupplierContract.RegionLabel.forCountry("US").rawValue, "State")
        XCTAssertEqual(SupplierContract.RegionLabel.forCountry("AU").rawValue, "State")
        XCTAssertEqual(SupplierContract.RegionLabel.forCountry("nz").rawValue, "Region")
        XCTAssertEqual(SupplierContract.RegionLabel.forCountry("GB").rawValue, "State or region")
        XCTAssertEqual(SupplierContract.RegionLabel.forCountry(nil).rawValue, "State or region")
    }

    func testACompanyGetsOnlyItsBranchesAndTheSheetsCoveringThem() throws {
        let partner = SupplierContract.PartnerSupplier(
            id: "northside", name: "Northside Supply", supplies: "Condensing units", access: .serviceAccount,
            branches: [.init(name: "Eastgate", region: "Lakeland", country: "CA", tags: ["harbour district"]),
                       .init(name: "Westfield", region: "Lakeland", country: "CA"),
                       .init(name: "Summit", region: "Highmoor", country: "CA")],
            sheets: [.init(id: "lakeland-file", branches: ["Eastgate", "Westfield"], connection: "lakeland"),
                     .init(id: "highmoor-file", branches: ["Summit"], connection: "highmoor"),
                     .init(id: "all-branches-summary")])
        let resolved = try SupplierContract.resolve([(partner, .init(branches: ["eastgate"], defaultBranch: "EASTGATE"))])
        let entry = try XCTUnwrap(resolved.entries.first)
        XCTAssertEqual(entry.branches?.map(\.name), ["Eastgate"])
        XCTAssertEqual(entry.defaultBranch, "Eastgate")
        XCTAssertEqual(entry.sheets, [.init(slot: 1, branches: ["Eastgate"], connection: "lakeland"), .init(slot: 2)])
        XCTAssertEqual(resolved.seal[1], .init(supplierId: "northside", sheetId: "lakeland-file"))
        XCTAssertEqual(resolved.seal[2], .init(supplierId: "northside", sheetId: "all-branches-summary"))
        XCTAssertNil(resolved.seal[3], "the other region's file is not given to this company")

        XCTAssertThrowsError(try SupplierContract.resolve([(partner, .init(branches: ["Nowhere"]))]))
        XCTAssertThrowsError(try SupplierContract.resolve([(partner, .init(branches: []))]))
        let many = SupplierContract.PartnerSupplier(id: "many", name: "Many Sheets", access: .link,
                                                    branches: [.init(name: "One", region: "Lakeland")],
                                                    sheets: (1...21).map { .init(id: "s\($0)") })
        XCTAssertThrowsError(try SupplierContract.resolve([(many, .init(branches: ["One"]))]), "twenty sealed links at most")
    }

    func testTheCompanySeesOnlyRowsForItsBranches() {
        let branches: [SupplierContract.Branch] = [.init(name: "East Gate", region: "Lakeland")]
        XCTAssertTrue(SupplierContract.isCompanyBranch("east  gate", branches: branches))
        XCTAssertFalse(SupplierContract.isCompanyBranch("Summit", branches: branches))
        XCTAssertTrue(SupplierContract.isCompanyBranch(nil, branches: branches), "a row with no branch is the one list")
        XCTAssertTrue(SupplierContract.isCompanyBranch("Summit", branches: nil))
    }

    func testTheSignedDocumentCarriesSuppliersOnlyWhenThereAreSome() throws {
        let with = ProfileContract.document(try input(suppliers: [northside()], sealed: ["supplierSheet1"]),
                                            keyId: "k", issued: Date(timeIntervalSince1970: 0), adminPasscode: nil)
        let text = String(decoding: try JSONEncoder().encode(with), as: UTF8.self)
        XCTAssertTrue(text.contains("\"suppliers\""))
        XCTAssertTrue(text.contains("Northside Supply"))
        XCTAssertFalse(text.contains("docs.google.com"), "the link travels only sealed")
        XCTAssertFalse(text.contains("1FixtureSheet"))
        let without = ProfileContract.document(try input(suppliers: nil, sealed: []), keyId: "k",
                                               issued: Date(timeIntervalSince1970: 0), adminPasscode: nil)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(without), as: UTF8.self).contains("suppliers"))
    }

    func testAnAdministratorMayMoveOnlyTheCompanysDefaultBranch() throws {
        let before = try input(suppliers: [northside()], sealed: ["supplierSheet1"])
        var after = before
        after.suppliers?[0].defaultBranch = "Westfield"
        XCTAssertNoThrow(try ProfileContract.checkAdministratorEdit(from: before, to: after))
        after = before
        after.suppliers?[0].name = "Somebody Else"
        XCTAssertThrowsError(try ProfileContract.checkAdministratorEdit(from: before, to: after))
        after = before
        after.suppliers = nil
        XCTAssertThrowsError(try ProfileContract.checkAdministratorEdit(from: before, to: after))
    }

    // MARK: - The link

    func testASheetLinkIsReadForItsIdAndTab() throws {
        let reference = try XCTUnwrap(SupplierSheetReference(link: link))
        XCTAssertEqual(reference.kind, .document)
        XCTAssertEqual(reference.key, "1FixtureSheetNorthsideStock000001")
        XCTAssertEqual(reference.gid, "42")
        XCTAssertEqual(reference.csvExportPath, "/spreadsheets/d/1FixtureSheetNorthsideStock000001/export?format=csv&gid=42")
        XCTAssertTrue(reference.readableByAPI)

        let queried = try XCTUnwrap(SupplierSheetReference(link: "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideStock000001/edit?gid=7"))
        XCTAssertEqual(queried.gid, "7")
        let plain = try XCTUnwrap(SupplierSheetReference(link: "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideStock000001"))
        XCTAssertNil(plain.gid)
        XCTAssertEqual(plain.csvExportPath, "/spreadsheets/d/1FixtureSheetNorthsideStock000001/export?format=csv")

        let published = try XCTUnwrap(SupplierSheetReference(link: "https://docs.google.com/spreadsheets/d/e/2PACX-1FixturePublishedNorthside/pubhtml?gid=3"))
        XCTAssertEqual(published.kind, .published)
        XCTAssertEqual(published.csvExportPath, "/spreadsheets/d/e/2PACX-1FixturePublishedNorthside/pub?output=csv&gid=3&single=true")
        XCTAssertFalse(published.readableByAPI)
    }

    func testAnythingButAGoogleSheetsLinkIsRefused() {
        for bad in ["http://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideStock000001/edit",
                    "https://docs.google.com.example.test/spreadsheets/d/1FixtureSheetNorthsideStock000001",
                    "https://user:pw@docs.google.com/spreadsheets/d/1FixtureSheetNorthsideStock000001",
                    "https://docs.google.com:444/spreadsheets/d/1FixtureSheetNorthsideStock000001",
                    "https://docs.google.com/document/d/1FixtureSheetNorthsideStock000001/edit",
                    "https://docs.google.com/spreadsheets/d/short/edit",
                    "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideStock000001/edit#gid=4x",
                    "not a link"] {
            XCTAssertNil(SupplierSheetReference(link: bad), bad)
        }
    }

    // MARK: - The seat action

    func testTheTokenActionIsSignedUnderTheSeatDomainWithItsOwnName() {
        XCTAssertEqual(SeatSupplierWire.Action.supplierToken.path, "/seats/supplier-token")
        XCTAssertEqual(SeatSupplierWire.requestDomain, SeatWire.requestDomain)
        let body = Data("{}".utf8)
        XCTAssertEqual(SeatSupplierWire.signedBytes(action: .supplierToken, nonce: "n1", request: body),
                       Data("openglasses.seat-request.v1\nsupplier-token\nn1\n{}".utf8))
        XCTAssertNotEqual(SeatSupplierWire.signedBytes(action: .supplierToken, nonce: "n1", request: body),
                          SeatWire.signedBytes(action: .renew, nonce: "n1", request: body))
        XCTAssertEqual(SeatSupplierWire.scope, "https://www.googleapis.com/auth/spreadsheets.readonly")
    }

    func testTheRequestAndReplyEncodeToFixedBytes() throws {
        let request = SeatSupplierTokenRequest(lease: "lease.sig", supplierId: "northside")
        XCTAssertEqual(String(decoding: try SeatSupplierWire.encoder().encode(request), as: UTF8.self),
                       #"{"lease":"lease.sig","supplierId":"northside"}"#)
        let reply = SeatSupplierTokenReply(accessToken: "ya29.fixture-token", expiresAt: 1_800_003_600)
        XCTAssertEqual(String(decoding: try SeatSupplierWire.encoder().encode(reply), as: UTF8.self),
                       #"{"accessToken":"ya29.fixture-token","expiresAt":1800003600}"#)
        let refusal = SeatSupplierTokenReply(refusal: .notAssigned)
        XCTAssertEqual(String(decoding: try SeatSupplierWire.encoder().encode(refusal), as: UTF8.self), #"{"refusal":"notAssigned"}"#)
        XCTAssertEqual(SeatSupplierTokenCheck.problem(request), nil)
        XCTAssertEqual(SeatSupplierTokenCheck.problem(SeatSupplierTokenRequest(lease: "l", supplierId: "Not An Id")), .badRequest)
    }

    func testAPhoneTakesOnlyAWellFormedUnexpiredToken() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let good = SeatSupplierTokenReply(accessToken: "ya29.fixture-token", expiresAt: 1_800_003_000)
        XCTAssertEqual(SeatSupplierTokenCheck.grant(good, now: now)?.token, "ya29.fixture-token")
        XCTAssertNil(SeatSupplierTokenCheck.grant(SeatSupplierTokenReply(accessToken: "ya29.x", expiresAt: 1_799_999_999), now: now))
        XCTAssertNil(SeatSupplierTokenCheck.grant(SeatSupplierTokenReply(accessToken: "has space", expiresAt: 1_800_003_000), now: now))
        XCTAssertNil(SeatSupplierTokenCheck.grant(SeatSupplierTokenReply(accessToken: "ya29.x", expiresAt: 1_800_003_000,
                                                                         refusal: .tooMany), now: now))
        let long = SeatSupplierTokenReply(accessToken: "ya29.x", expiresAt: 1_900_000_000)
        XCTAssertEqual(SeatSupplierTokenCheck.grant(long, now: now)?.expires, now.addingTimeInterval(3_660),
                       "a token never lasts longer than an hour on the phone")
    }

    // MARK: - Who gets a token

    func testOnlyAnAssignedCompanyGetsATokenAndOnlyForAServiceAccount() {
        let shared = SupplierConnectionRecord(supplierId: "northside", access: .serviceAccount,
                                              assignedProfileIds: ["fixture-co", "other-co"],
                                              source: .keyFile(keyId: "key-a1b2", clientEmail: "stock@fixture.invalid"))
        XCTAssertEqual(SupplierTokenGrant.decide(supplierId: "northside", profileId: "fixture-co", connections: [shared]),
                       .mint(.keyFile(keyId: "key-a1b2", clientEmail: "stock@fixture.invalid")))
        let regional = SupplierConnectionRecord(supplierId: "northside", connectionId: "highmoor", access: .serviceAccount,
                                                assignedProfileIds: ["other-co"],
                                                source: .keyFile(keyId: "key-c3d4", clientEmail: "highmoor@fixture.invalid"))
        XCTAssertEqual(SupplierTokenGrant.decide(supplierId: "northside", connection: "highmoor", profileId: "fixture-co",
                                                 connections: [shared, regional]), .refuse(.notAssigned),
                       "a regional file's account reads only for the companies given it")
        XCTAssertEqual(SupplierTokenGrant.decide(supplierId: "northside", connection: "highmoor", profileId: "other-co",
                                                 connections: [shared, regional]),
                       .mint(.keyFile(keyId: "key-c3d4", clientEmail: "highmoor@fixture.invalid")))
        XCTAssertEqual(SupplierTokenGrant.decide(supplierId: "northside", profileId: "third-co", connections: [shared]),
                       .refuse(.notAssigned))
        XCTAssertEqual(SupplierTokenGrant.decide(supplierId: "southside", profileId: "fixture-co", connections: [shared]),
                       .refuse(.notAssigned))
        let link = SupplierConnectionRecord(supplierId: "northside", access: .link, assignedProfileIds: ["fixture-co"])
        XCTAssertEqual(SupplierTokenGrant.decide(supplierId: "northside", profileId: "fixture-co", connections: [link]),
                       .refuse(.linkOnly))
        let keyless = SupplierConnectionRecord(supplierId: "northside", access: .serviceAccount, assignedProfileIds: ["fixture-co"])
        XCTAssertEqual(SupplierTokenGrant.decide(supplierId: "northside", profileId: "fixture-co", connections: [keyless]),
                       .refuse(.noKey))
    }

    func testACompanysOwnConnectionIsNeverAnotherCompanys() {
        let own = SupplierConnectionRecord(supplierId: "own-sheet", access: .serviceAccount, ownerProfileId: "fixture-co",
                                           source: .keyFile(keyId: "k", clientEmail: "own@fixture.invalid"))
        XCTAssertNil(own.problem)
        XCTAssertEqual(SupplierTokenGrant.decide(supplierId: "own-sheet", profileId: "other-co", connections: [own]),
                       .refuse(.notAssigned))
        var leaked = own
        leaked.assignedProfileIds = ["other-co"]
        XCTAssertNotNil(leaked.problem)
        XCTAssertEqual(SupplierTokenGrant.decide(supplierId: "own-sheet", profileId: "other-co", connections: [leaked]),
                       .refuse(.notAssigned))
    }

    func testTheImpersonationSourceIsASeamThatRefuses() async {
        do {
            _ = try await ImpersonationSupplierTokenMinter().mint(.impersonation(serviceAccount: "stock@fixture.invalid"),
                                                                 scope: SeatSupplierWire.scope, lifetime: 3_600, now: Date())
            XCTFail("not built")
        } catch {
            XCTAssertEqual(error as? SupplierTokenMintFailure, .sourceUnavailable)
            XCTAssertEqual((error as? SupplierTokenMintFailure)?.refusal, .sourceUnavailable)
        }
        let token = SupplierAccessToken(token: "ya29.x", expires: Date(timeIntervalSince1970: 1_800_000_000.7))
        XCTAssertEqual(token.reply, SeatSupplierTokenReply(accessToken: "ya29.x", expiresAt: 1_800_000_000))
    }
}
