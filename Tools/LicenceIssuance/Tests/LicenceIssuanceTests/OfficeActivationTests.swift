import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto // swift-crypto: the same API on Linux (the service's containers)
#endif
@testable import LicenceIssuance

/// Plan NU P0c — an Avenkin Office activating online, on `CustomerTests`' and `OfficeCustomerTests`' fixtures.
extension CustomerTests {
    func officeRequest(_ administrator: Curve25519.Signing.PrivateKey, organization: String = "fixture-org",
                       profile: String = "fixture-profile", requestId: String = "request-1",
                       settings: [String: ProfileContract.Setting]? = nil) -> OfficeActivationRequest {
        let authority = ProfileContract.OfficeAuthority(organizationID: organization,
                                                        administratorPublicKey: administrator.publicKey.rawRepresentation.base64EncodedString(),
                                                        transportPolicy: "automatic")
        let asked = settings ?? [
            "organizationDisplayName": .init(value: .string("Fixture Office"), disposition: "default"),
            "organizationRequiresSignedJobFiles": .init(value: .bool(true), disposition: "ceiling"),
            "privacyFilterEnabled": .init(value: .bool(true), disposition: "ceiling"),
        ]
        return OfficeActivationRequest(requestId: requestId, profileRequest: .init(profileId: profile, licenceCode: nil,
                                                                                    officeAuthority: authority, settings: asked))
    }
    func activate(_ book: inout SalesBook, _ code: String, file: String, _ request: OfficeActivationRequest,
                  day: Int = 2) throws -> OfficeActivationResult {
        try book.activateOffice(code: code, activationFile: file, request: request, preset: officePreset, grant: officeGrant,
                                operatorId: "office", now: date(day))
    }
    func refusal(_ body: () throws -> Any) -> OfficeActivationRefusal? {
        do { _ = try body(); return nil } catch { return error as? OfficeActivationRefusal }
    }

    func testAnOfficeActivatesOnceAndEveryLaterProfileCarriesItsAuthority() throws {
        var book = try SalesBook(); let s = try signUpOffice(&book)
        let office = Curve25519.Signing.PrivateKey()
        let first = try activate(&book, s.code.code, file: s.customer.activationFile, officeRequest(office))
        XCTAssertTrue(first.changed)
        XCTAssertEqual(book.ledger.customerChanges.last?.kind, .officeActivated)
        // The same office again with the same request: nothing new is recorded.
        let rows = book.ledger.entries.count
        XCTAssertFalse(try activate(&book, s.code.code, file: s.customer.activationFile, officeRequest(office)).changed)
        XCTAssertEqual(book.ledger.entries.count, rows)

        var code = s.code.code
        func document() throws -> ProfileContract.Document {
            try profile(book.profileDocument(customerId: "c1", code: code, preset: officePreset, grant: officeGrant,
                                             keyID: "fixture-profile", issued: date(3), signer: profileKey.signature(for:)))
        }
        var doc = try document()
        XCTAssertEqual(doc.schemaVersion, 2)
        XCTAssertEqual(doc.officeAuthority?.organizationID, "fixture-org")
        XCTAssertEqual(doc.officeAuthority?.administratorPublicKey, office.publicKey.rawRepresentation.base64EncodedString())
        XCTAssertEqual(doc.officeEdition, "knowledge")
        // The office's settings fill what the preset leaves open; the preset's own value stands.
        XCTAssertEqual(doc.settings["organizationDisplayName"], .init(value: .string("Fixture Office"), disposition: "default"))
        XCTAssertEqual(doc.settings["privacyFilterEnabled"], officePreset.settings["privacyFilterEnabled"])

        // A payment replaces the code, and the profile with the paid code still names the office.
        code = try XCTUnwrap(pay(&book)).code
        doc = try document()
        XCTAssertEqual(doc.licenceCode, code)
        XCTAssertEqual(doc.officeAuthority?.administratorPublicKey, office.publicKey.rawRepresentation.base64EncodedString())
        // As does a change of edition.
        var upgraded = book.ledger.customers["c1"]!.selection; upgraded.officeEdition = "complete"
        try book.changePreset(customerId: "c1", to: officePreset, selection: upgraded, grant: officeGrant, operatorId: "fixture", now: date(4))
        doc = try document()
        XCTAssertEqual(doc.officeEdition, "complete")
        XCTAssertNotNil(doc.officeAuthority)
        // An older code of the company still finds it, and the ledger reads back whole.
        XCTAssertEqual(try book.officeCustomer(forCode: s.code.code, now: date(5)).customerId, "c1")
        let reopened = try IssuanceWire.decoder().decode(Ledger.self, from: IssuanceWire.encoder().encode(book.ledger))
        XCTAssertNoThrow(try reopened.verify(expectedHead: book.ledger.entries.last?.rowHash))
        XCTAssertEqual(reopened.customers["c1"]?.office, book.ledger.customers["c1"]?.office)
    }

    func testTheSameOfficeMaySendNewSettingsAndAnotherOfficeIsRefused() throws {
        var book = try SalesBook(); let s = try signUpOffice(&book)
        let office = Curve25519.Signing.PrivateKey()
        _ = try activate(&book, s.code.code, file: s.customer.activationFile, officeRequest(office))
        let again = officeRequest(office, requestId: "request-2",
                                  settings: ["organizationDisplayName": .init(value: .string("Renamed Office"), disposition: "default")])
        XCTAssertTrue(try activate(&book, s.code.code, file: s.customer.activationFile, again).changed)
        XCTAssertEqual(book.ledger.customers["c1"]?.office?.requestId, "request-2")
        XCTAssertEqual(refusal { try self.activate(&book, s.code.code, file: s.customer.activationFile,
                                                   self.officeRequest(Curve25519.Signing.PrivateKey())) },
                       .alreadyActivatedElsewhere)
    }

    func testTheLicenceIsCheckedFirstThenTheKeyThenTheOfficeThenTheSettings() throws {
        var book = try SalesBook(); let s = try signUpOffice(&book)
        let office = Curve25519.Signing.PrivateKey(), file = s.customer.activationFile
        XCTAssertEqual(refusal { try self.activate(&book, "not.a-code", file: file, self.officeRequest(office)) }, .licenceInvalid)
        // Every check after the licence is passed over until the licence is good.
        XCTAssertEqual(refusal { try self.activate(&book, "not.a-code", file: "wrong", self.officeRequest(office, organization: "x")) },
                       .licenceInvalid)
        XCTAssertEqual(refusal { try self.activate(&book, s.code.code, file: "wrong", self.officeRequest(office, organization: "x")) },
                       .activationKeyWrong)
        XCTAssertEqual(refusal { try self.activate(&book, s.code.code, file: file, self.officeRequest(office, organization: "other-org")) },
                       .settingsRefused("officeAuthority names another organisation than this licence's"))
        XCTAssertEqual(refusal { try self.activate(&book, s.code.code, file: file, self.officeRequest(office, profile: "other-profile")) },
                       .settingsRefused("the request names another profile than this licence's"))
        if case .settingsRefused(let words)? = refusal({
            try self.activate(&book, s.code.code, file: file, self.officeRequest(office, settings: [
                "organizationAllowsUnsignedVaults": .init(value: .bool(true), disposition: "ceiling")]))
        }) {
            XCTAssertTrue(words.contains("organizationAllowsUnsignedVaults"), words)
        } else { XCTFail("an unsafe setting is refused with the contract's words") }
        if case .settingsRefused? = refusal({ try self.activate(&book, s.code.code, file: file, self.officeRequest(office, settings: [
            "notASetting": .init(value: .bool(true), disposition: "default")])) }) {} else { XCTFail("an unknown setting is refused") }
        XCTAssertNil(book.ledger.customers["c1"]?.office, "nothing refused is kept")
    }

    func testALapsedRevokedOrNonOfficeCodeActivatesNothing() throws {
        // The provisional code lapses unpaid.
        var book = try SalesBook(); let s = try signUpOffice(&book)
        let office = Curve25519.Signing.PrivateKey()
        XCTAssertEqual(refusal { try self.activate(&book, s.code.code, file: s.customer.activationFile, self.officeRequest(office), day: 400) },
                       .licenceExpired)
        // Credited away.
        try book.credit(CreditNote(id: "cn1", invoiceNumber: "INV-000001", amountMinor: 200, issuedAt: date(2), reason: "fixture"), now: date(2))
        XCTAssertEqual(refusal { try self.activate(&book, s.code.code, file: s.customer.activationFile, self.officeRequest(office), day: 3) },
                       .licenceRevoked)
        // A company without an Office.
        var phones = try SalesBook(); let p = try signUp(&phones)
        XCTAssertEqual(refusal {
            try phones.activateOffice(code: p.code.code, activationFile: p.customer.activationFile, request: self.officeRequest(office),
                                      preset: self.officePreset, grant: self.officeGrant, operatorId: "office", now: self.date(2))
        }, .notDesktopLicence)
    }

    func testARotatedKeyActivatesAndTheRetiredOneDoesNot() throws {
        var book = try SalesBook(); let s = try signUpOffice(&book)
        let rotation = try book.rotateActivationKey(customerId: "c1", currentCode: s.code.code, companySecret: s.companySecret,
                                                    operatorId: "fixture", now: date(1))
        let office = Curve25519.Signing.PrivateKey()
        XCTAssertEqual(refusal { try self.activate(&book, s.code.code, file: s.customer.activationFile, self.officeRequest(office)) },
                       .activationKeyWrong)
        XCTAssertTrue(try activate(&book, s.code.code, file: rotation.customer.activationFile, officeRequest(office)).changed)
        // The binding survives the rotation that came before it and any after it.
        _ = try book.rotateActivationKey(customerId: "c1", currentCode: s.code.code, companySecret: s.companySecret,
                                         operatorId: "fixture", now: date(3))
        XCTAssertNotNil(book.ledger.customers["c1"]?.office)
    }

    func testACustomerNoOfficeHasActivatedEncodesAsItDid() throws {
        var book = try SalesBook(); _ = try signUpOffice(&book)
        let customer = String(decoding: try IssuanceWire.encoder().encode(XCTUnwrap(book.ledger.customers["c1"])), as: UTF8.self)
        XCTAssertFalse(customer.contains("\"office\":"), customer)
        XCTAssertFalse(String(decoding: try IssuanceWire.encoder().encode(book.ledger), as: UTF8.self).contains("officeActivated"))
    }
}
