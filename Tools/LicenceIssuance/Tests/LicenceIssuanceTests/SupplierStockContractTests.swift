import XCTest
@testable import LicenceIssuance

/// Plan NS: the profile's `suppliers` section, the sealed sheet links, the sheet link's reading and
/// the `supplier-token` seat action. Invented fixtures only.
final class SupplierStockContractTests: XCTestCase {
    private let link = "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideStock000001/edit#gid=42"
    private var secret: Data { Data((0..<32).map { UInt8($0) }) }

    private func northside(slot: Int = 1, access: SupplierContract.Access = .link) -> SupplierContract.Entry {
        SupplierContract.Entry(id: "northside", name: "Northside Supply", slot: slot, access: access,
                               branches: ["Eastgate", "Westfield"], defaultBranch: "Eastgate")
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

    func testASupplierNeedsItsSlotsSealedLinkAndNoLinkIsSealedForNobody() throws {
        XCTAssertNoThrow(try ProfileContract.check(input(suppliers: [northside()], sealed: ["supplierSheet1"]),
                                                   adminPasscode: false, now: Date()))
        XCTAssertThrowsError(try ProfileContract.check(input(suppliers: [northside()], sealed: []), adminPasscode: false, now: Date()))
        XCTAssertThrowsError(try ProfileContract.check(input(suppliers: [northside()], sealed: ["supplierSheet1", "supplierSheet2"]),
                                                       adminPasscode: false, now: Date()))
        XCTAssertThrowsError(try ProfileContract.check(input(suppliers: nil, sealed: ["supplierSheet3"]), adminPasscode: false, now: Date()))
        XCTAssertThrowsError(try ProfileContract.check(input(suppliers: [], sealed: []), adminPasscode: false, now: Date()))
    }

    func testTheLinkSealsUnderItsSlotsNameAndFitsTheCredentialRule() throws {
        XCTAssertEqual(SupplierContract.credentialNames, ["supplierSheet1", "supplierSheet2", "supplierSheet3"])
        XCTAssertTrue(ProfileContract.Credential.names.isSuperset(of: SupplierContract.credentialNames))
        XCTAssertTrue(ProfileContract.Credential.isAcceptableValue(link))
        let box = try ProfileContract.Credential.seal(link, name: "supplierSheet2", profileId: "fixture-co", companySecret: secret)
        XCTAssertFalse(box.contains("1FixtureSheet"))
        XCTAssertEqual(try ProfileContract.Credential.open(box, name: "supplierSheet2", profileId: "fixture-co", companySecret: secret), link)
        XCTAssertThrowsError(try ProfileContract.Credential.open(box, name: "supplierSheet1", profileId: "fixture-co", companySecret: secret))
    }

    func testUpToThreeSuppliersEachWithItsOwnIdAndSlot() throws {
        let three = (1...3).map { SupplierContract.Entry(id: "s\($0)", name: "Supplier \($0)", slot: $0, access: .link) }
        XCTAssertNil(SupplierContract.problem(three, sealedNames: SupplierContract.credentialNames))
        var four = three
        four.append(SupplierContract.Entry(id: "s4", name: "Supplier 4", slot: 1, access: .link))
        XCTAssertNotNil(SupplierContract.problem(four, sealedNames: SupplierContract.credentialNames))
        var sameSlot = three
        sameSlot[1].slot = 1
        XCTAssertNotNil(SupplierContract.problem(sameSlot, sealedNames: SupplierContract.credentialNames))
        var sameId = three
        sameId[1].id = "s1"
        XCTAssertNotNil(SupplierContract.problem(sameId, sealedNames: SupplierContract.credentialNames))
    }

    func testAnEntrysNamesBranchesAndColumnsAreChecked() {
        XCTAssertNil(SupplierContract.entryProblem(northside()))
        var entry = northside()
        entry.id = "Northside Supply"
        XCTAssertNotNil(SupplierContract.entryProblem(entry), "an id is lower-case letters, digits, - and _")
        entry = northside(); entry.name = "Northside\nSupply"
        XCTAssertNotNil(SupplierContract.entryProblem(entry))
        entry = northside(); entry.slot = 4
        XCTAssertNotNil(SupplierContract.entryProblem(entry))
        entry = northside(); entry.defaultBranch = "Harbour"
        XCTAssertNotNil(SupplierContract.entryProblem(entry), "the default branch is one of the branches")
        entry = northside(); entry.branches = ["Eastgate", "eastgate"]
        XCTAssertNotNil(SupplierContract.entryProblem(entry))
        entry = northside(); entry.branches = nil; entry.defaultBranch = "Harbour"
        XCTAssertNil(SupplierContract.entryProblem(entry), "with no branch list, any branch the sheet names")
        entry = northside(); entry.columns = ["quantity": "Avail"]
        XCTAssertNil(SupplierContract.entryProblem(entry))
        entry = northside(); entry.columns = ["price": "Cost"]
        XCTAssertNotNil(SupplierContract.entryProblem(entry), "a price column is never read, so never named")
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
