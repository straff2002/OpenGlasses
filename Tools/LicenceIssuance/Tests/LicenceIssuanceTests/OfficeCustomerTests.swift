import XCTest
@testable import LicenceIssuance

/// Plan NU — office presets, the Office edition and desktop licences, on `CustomerTests`' fixtures.
extension CustomerTests {
    var officePreset: ProfilePreset {
        var p = preset
        p = ProfilePreset(id: "office", version: 1, edition: p.edition, leaseDays: p.leaseDays, settings: p.settings, choices: p.choices,
                          office: true)
        return p
    }
    var officeGrant: PartnerGrant { var g = grant; g.officeAllowed = true; return g }
    func officeCustomer(_ edition: String? = "knowledge") -> NewCustomer {
        var c = newCustomer; c.selection.officeEdition = edition; return c
    }
    func signUpOffice(_ book: inout SalesBook, _ new: NewCustomer? = nil, grant g: PartnerGrant? = nil,
                      preset p: ProfilePreset? = nil) throws -> SignUp {
        try book.signUp(new ?? officeCustomer(), orderId: "o1", order: .init(seats: 2, termDays: 365, packs: ["hvac"], reference: "partner-ref"),
                        preset: p ?? officePreset, profileBase: "https://fixture.invalid", grant: g ?? officeGrant, catalog: catalog,
                        bankDetails: "FIXTURE BANK", operatorId: "fixture-partner-user", now: now, signer: key.signature(for:))
    }

    func testAnOfficeCompanyGetsDesktopLicencesThroughPaymentRenewalAndIncrease() throws {
        var book = try SalesBook(); let s = try signUpOffice(&book)
        XCTAssertTrue(s.customer.hasOffice)
        for payload in [s.code.payload] {
            XCTAssertEqual(payload.organizationID, "fixture-org"); XCTAssertEqual(payload.profileID, "fixture-profile")
        }
        let paid = try XCTUnwrap(pay(&book))
        XCTAssertEqual(paid.payload.organizationID, "fixture-org"); XCTAssertEqual(paid.payload.profileID, "fixture-profile")
        try book.increaseSeats(id: "more", customerId: "c1", additionalSeats: 1, grant: officeGrant, catalog: catalog,
                               bankDetails: "FIXTURE BANK", operatorId: "fixture", now: date(100))
        let raised = try XCTUnwrap(pay(&book, "INV-000002", amount: 73, day: 110, id: "p2"))
        XCTAssertEqual(raised.payload.organizationID, "fixture-org"); XCTAssertEqual(raised.payload.profileID, "fixture-profile")
        XCTAssertNil(try book.order(id: "renewal", customerId: "c1", order: .init(seats: 3, termDays: 365, packs: ["hvac"], reference: "r"),
                                    renewalOf: "more", grant: officeGrant, catalog: catalog, bankDetails: "FIXTURE BANK",
                                    operatorId: "fixture", now: date(300), signer: key.signature(for:)))
        let renewed = try XCTUnwrap(pay(&book, "INV-000003", amount: 300, day: 301, id: "p3"))
        XCTAssertEqual(renewed.payload.organizationID, "fixture-org"); XCTAssertEqual(renewed.payload.profileID, "fixture-profile")
        // The ledger still verifies when read back.
        let reopened = try IssuanceWire.decoder().decode(Ledger.self, from: IssuanceWire.encoder().encode(book.ledger))
        XCTAssertNoThrow(try reopened.verify(expectedHead: book.ledger.entries.last?.rowHash))
    }

    func testEveryOtherCompanyKeepsItsCodesAndBytesAsTheyWere() throws {
        var book = try SalesBook(); let s = try signUp(&book)
        XCTAssertFalse(s.customer.hasOffice)
        XCTAssertNil(s.code.payload.organizationID); XCTAssertNil(s.code.payload.profileID)
        let ledger = String(decoding: try IssuanceWire.encoder().encode(book.ledger), as: UTF8.self)
        for absent in ["officeAllowed", "officeEdition", "organizationID\":\"fixture-org\",\"plan", "\"office\""] {
            XCTAssertFalse(ledger.contains(absent), absent)
        }
        let presetBytes = String(decoding: try IssuanceWire.encoder(profile: true).encode(preset), as: UTF8.self)
        XCTAssertFalse(presetBytes.contains("office"))
        let doc = try book.profileDocument(customerId: "c1", code: s.code.code, preset: preset, grant: grant, keyID: "fixture-profile",
                                           issued: date(1), signer: profileKey.signature(for:))
        XCTAssertNil(try payload(ofProfile: doc)["officeEdition"])
    }

    func testTheOfficeEditionIsSignedIntoTheProfile() throws {
        var book = try SalesBook(); let s = try signUpOffice(&book)
        let doc = try book.profileDocument(customerId: "c1", code: s.code.code, preset: officePreset, grant: officeGrant,
                                           keyID: "fixture-profile", issued: date(1), signer: profileKey.signature(for:))
        XCTAssertEqual(try payload(ofProfile: doc)["officeEdition"] as? String, "knowledge")
        XCTAssertEqual(try profile(doc).officeEdition, "knowledge")
    }

    func testOnlyAPartnerAllowedOfficeSignsAnOfficeCompanyUpOrChangesItsEdition() throws {
        var book = try SalesBook()
        XCTAssertThrowsError(try signUpOffice(&book, grant: grant)) { XCTAssertEqual($0 as? PresetRefusal, .officeNotAllowed) }
        var off = officeGrant; off.officeAllowed = false
        XCTAssertThrowsError(try signUpOffice(&book, grant: off)) { XCTAssertEqual($0 as? PresetRefusal, .officeNotAllowed) }
        let s = try signUpOffice(&book)
        var upgraded = s.customer.selection; upgraded.officeEdition = "complete"
        // Switched off: the company keeps working and its profile still publishes, but its edition cannot change.
        XCTAssertNoThrow(try book.profileDocument(customerId: "c1", code: s.code.code, preset: officePreset, grant: grant,
                                                  keyID: "fixture-profile", issued: date(1), signer: profileKey.signature(for:)))
        XCTAssertNoThrow(try book.changePreset(customerId: "c1", to: officePreset, selection: s.customer.selection, grant: grant,
                                               operatorId: "fixture", now: date(1)))
        XCTAssertThrowsError(try book.changePreset(customerId: "c1", to: officePreset, selection: upgraded, grant: grant,
                                                   operatorId: "fixture", now: date(1))) {
            XCTAssertEqual($0 as? PresetRefusal, .officeNotAllowed)
        }
        try book.changePreset(customerId: "c1", to: officePreset, selection: upgraded, grant: officeGrant, operatorId: "fixture", now: date(2))
        XCTAssertEqual(book.ledger.customers["c1"]?.selection.officeEdition, "complete")
    }

    func testAnOfficePresetNeedsAnEditionAndNoOtherPresetTakesOne() throws {
        var book = try SalesBook()
        for missing in [nil, "enterprise", "Complete"] as [String?] {
            XCTAssertThrowsError(try signUpOffice(&book, officeCustomer(missing))) {
                XCTAssertEqual($0 as? PresetRefusal, .officeEditionRequired, String(describing: missing))
            }
        }
        XCTAssertThrowsError(try signUpOffice(&book, officeCustomer("connect"), preset: preset)) {
            XCTAssertEqual($0 as? PresetRefusal, .officeEditionNotOffered)
        }
        _ = try signUpOffice(&book)
        // An office company stays on office presets, and a phone-only company stays off them.
        XCTAssertThrowsError(try book.changePreset(customerId: "c1", to: preset, selection: newCustomer.selection, grant: officeGrant,
                                                   operatorId: "fixture", now: date(1))) {
            XCTAssertEqual($0 as? PresetRefusal, .officeChange)
        }
        var other = newCustomer; other.customerId = "c2"; other.organizationID = "other-org"; other.profileId = "other-profile"
        _ = try book.signUp(other, orderId: "o2", order: .init(seats: 1, termDays: 365, packs: ["hvac"], reference: "two"),
                            preset: preset, profileBase: "https://fixture.invalid", grant: officeGrant, catalog: catalog,
                            bankDetails: "FIXTURE BANK", operatorId: "fixture", now: now, signer: key.signature(for:))
        var toOffice = other.selection; toOffice.officeEdition = "connect"
        XCTAssertThrowsError(try book.changePreset(customerId: "c2", to: officePreset, selection: toOffice, grant: officeGrant,
                                                   operatorId: "fixture", now: date(1))) {
            XCTAssertEqual($0 as? PresetRefusal, .officeChange)
        }
    }

    func testADesktopLicenceNamesBothSafeIdentifiersBesideItsProfile() {
        func check(_ org: String?, _ id: String?, profile: String? = "https://fixture.invalid/p/x") -> IssuanceRefusal? {
            let r = IssuanceRequest(licensee: "Probe", seats: 1, termDays: 365, reference: "probe", profile: profile,
                                    organizationID: org, profileID: id)
            if case .failure(let refusal) = IssuancePolicy.validate(r, grant: grant, ledger: Ledger(), catalog: catalog, now: now) { return refusal }
            return nil
        }
        XCTAssertNil(check(nil, nil)); XCTAssertNil(check("org-1", "p-1"))
        XCTAssertEqual(check("org-1", nil), .invalidRequest); XCTAssertEqual(check(nil, "p-1"), .invalidRequest)
        XCTAssertEqual(check("org 1", "p-1"), .invalidRequest); XCTAssertEqual(check("org-1", "p-1", profile: nil), .invalidRequest)
    }

    func testAGrantWithoutTheSwitchEncodesAsItDid() throws {
        let plain = String(decoding: try IssuanceWire.encoder().encode(grant), as: UTF8.self)
        XCTAssertFalse(plain.contains("officeAllowed"))
        let decoded = try IssuanceWire.decoder().decode(PartnerGrant.self, from: Data(plain.utf8))
        XCTAssertEqual(decoded, grant); XCTAssertFalse(decoded.allowsOffice)
        let allowed = try IssuanceWire.decoder().decode(PartnerGrant.self, from: IssuanceWire.encoder().encode(officeGrant))
        XCTAssertTrue(allowed.allowsOffice)
    }

    func testTheProfileContractKnowsTheThreeEditionsAndKeepsThemFromAdministrators() throws {
        let base = ProfileContract.Input(profileId: "p", organizationName: "Fixture Ltd", leaseDays: 365)
        for edition in ProfileContract.officeEditions {
            var input = base; input.officeEdition = edition
            XCTAssertNoThrow(try ProfileContract.check(input, adminPasscode: false, now: now))
            XCTAssertThrowsError(try ProfileContract.checkAdministratorEdit(from: base, to: input)) {
                XCTAssertEqual(($0 as? ProfileContract.Invalid)?.message, "officeEdition is set by the vendor, not the company's administrator")
            }
        }
        var unknown = base; unknown.officeEdition = "enterprise"
        XCTAssertThrowsError(try ProfileContract.check(unknown, adminPasscode: false, now: now))
        let plain = ProfileContract.document(base, keyId: "k", issued: now, adminPasscode: nil)
        XCTAssertFalse(String(decoding: try IssuanceWire.encoder(profile: true).encode(plain), as: UTF8.self).contains("officeEdition"))
    }
}
