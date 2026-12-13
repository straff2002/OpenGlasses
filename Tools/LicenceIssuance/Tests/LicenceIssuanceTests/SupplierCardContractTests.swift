import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import LicenceIssuance

/// Plan NS P5 — the in-store supplier card: its rules, its addresses, and the signed document the
/// licence host serves and the phone reads. Ephemeral keys, and the fixture key of
/// `Contracts/fixtures/supplier-card-v1/` (derived from a public label, with no authority). Invented
/// supplier, branches and links only.
final class SupplierCardContractTests: XCTestCase {
    private let host = "licence.fixture.invalid"
    private let cardId = "northsidefixturecard234567"
    private let key = Curve25519.Signing.PrivateKey()

    private func card(withdrawn: Bool = false) -> SupplierCard {
        SupplierCard(keyId: "og-profile-fixture", cardId: cardId, name: "Northside Supply",
                     supplies: "Condenser fan motors and furnace parts",
                     branches: [.init(name: "Eastgate", address: "12 Fixture Road, Eastgate", city: "Harbourton",
                                      region: "Lakeland", country: "CA"),
                                .init(name: "Summit", region: "Prairie North", country: "CA")],
                     sheets: withdrawn ? [] : [
                        .init(link: "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideLakeland01/edit#gid=42",
                              branches: ["Eastgate"]),
                        .init(link: "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsidePrairie001/edit", tab: "Stock",
                              branches: ["Summit"]),
                     ],
                     issuedAt: 1_800_000_000, withdrawn: withdrawn)
    }

    private func verifier(_ publicKey: Curve25519.Signing.PublicKey, keyId: String = "og-profile-fixture")
        -> (String) -> ((Data, Data) -> Bool)? {
        { id in id == keyId ? { message, signature in publicKey.isValidSignature(signature, for: message) } : nil }
    }

    private func signed(_ card: SupplierCard) throws -> Data {
        try SupplierCardWire.document(card) { try self.key.signature(for: $0) }
    }

    // MARK: - Signing and reading

    func testASignedCardOpensAtItsOwnAddressOnly() throws {
        let document = try signed(card())
        XCTAssertEqual(try SupplierCardWire.open(document, expectedCardId: cardId, verifier: verifier(key.publicKey)).get(), card())
        XCTAssertEqual(SupplierCardWire.open(document, expectedCardId: "aaaaaaaaaaaaaaaaaaaaaaaaaa", verifier: verifier(key.publicKey)),
                       .failure(.wrongCard))
        XCTAssertEqual(SupplierCardWire.open(document, expectedCardId: cardId,
                                             verifier: verifier(Curve25519.Signing.PrivateKey().publicKey)),
                       .failure(.badSignature))
        XCTAssertEqual(SupplierCardWire.open(document, expectedCardId: cardId, verifier: { _ in nil }), .failure(.unknownKey))
    }

    func testTheSignatureCoversTheCardDomainThenThePayload() throws {
        let document = try signed(card())
        let envelope = try JSONDecoder().decode(SupplierCardWire.Envelope.self, from: document)
        let payload = try XCTUnwrap(Data(base64Encoded: envelope.payload))
        let signature = try XCTUnwrap(Data(base64Encoded: envelope.signature))
        XCTAssertTrue(key.publicKey.isValidSignature(signature, for: Data("openglasses.supplier-card.v1\n".utf8) + payload))
        XCTAssertFalse(key.publicKey.isValidSignature(signature, for: payload))
        XCTAssertFalse(key.publicKey.isValidSignature(signature, for: Data("openglasses.org-profile.v1\n".utf8) + payload))
        XCTAssertEqual(SupplierCardContract.signingDomain, "openglasses.supplier-card.v1\n")
        XCTAssertEqual(SupplierCardContract.format, "openglasses.supplier-card")
    }

    func testAProfileSignatureNeverReadsAsACard() throws {
        let payload = try SupplierCardWire.encoder().encode(card())
        let signature = try key.signature(for: Data("openglasses.org-profile.v1\n".utf8) + payload)
        let document = try JSONEncoder().encode(SupplierCardWire.Envelope(payload: payload.base64EncodedString(),
                                                                         signature: signature.base64EncodedString()))
        XCTAssertEqual(SupplierCardWire.open(document, expectedCardId: cardId, verifier: verifier(key.publicKey)), .failure(.badSignature))
    }

    func testAnAlteredPayloadAnUnknownFieldOrALargeDocumentIsRefused() throws {
        var envelope = try JSONDecoder().decode(SupplierCardWire.Envelope.self, from: signed(card()))
        var payload = try XCTUnwrap(Data(base64Encoded: envelope.payload))
        payload = Data(String(decoding: payload, as: UTF8.self).replacingOccurrences(of: "Northside", with: "Southside").utf8)
        envelope = .init(payload: payload.base64EncodedString(), signature: envelope.signature)
        XCTAssertEqual(SupplierCardWire.open(try JSONEncoder().encode(envelope), expectedCardId: cardId, verifier: verifier(key.publicKey)),
                       .failure(.badSignature))

        // A signed card with a field the contract doesn't have.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: SupplierCardWire.encoder().encode(card())) as? [String: Any])
        object["comment"] = "extra"
        let stray = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let straySigned = try JSONEncoder().encode(SupplierCardWire.Envelope(
            payload: stray.base64EncodedString(),
            signature: try key.signature(for: SupplierCardWire.signedBytes(payload: stray)).base64EncodedString()))
        XCTAssertEqual(SupplierCardWire.open(straySigned, expectedCardId: cardId, verifier: verifier(key.publicKey)), .failure(.malformed))

        XCTAssertEqual(SupplierCardWire.open(Data(repeating: 32, count: SupplierCardContract.maximumDocumentBytes + 1),
                                             expectedCardId: cardId, verifier: verifier(key.publicKey)), .failure(.tooLarge))
        XCTAssertEqual(SupplierCardWire.open(Data("not json".utf8), expectedCardId: cardId, verifier: verifier(key.publicKey)),
                       .failure(.malformed))
    }

    func testANewerVersionIsRefusedAsUnsupported() throws {
        var newer = card()
        newer.version = 2
        let payload = try SupplierCardWire.encoder().encode(newer)
        let document = try JSONEncoder().encode(SupplierCardWire.Envelope(
            payload: payload.base64EncodedString(),
            signature: try key.signature(for: SupplierCardWire.signedBytes(payload: payload)).base64EncodedString()))
        XCTAssertEqual(SupplierCardWire.open(document, expectedCardId: cardId, verifier: verifier(key.publicKey)),
                       .failure(.unsupportedVersion(2)))
    }

    func testTheServiceRefusesToSignACardAgainstTheRules() {
        var bad = card()
        bad.sheets[0].link = "https://example.invalid/stock.csv"
        XCTAssertThrowsError(try signed(bad))
        XCTAssertThrowsError(try SupplierCardWire.document(card()) { _ in Data(count: 10) }, "a signature must be 64 bytes")
    }

    // MARK: - The rules

    func testTheRules() {
        XCTAssertNil(card().problem)
        XCTAssertNil(card(withdrawn: true).problem)
        var c = card()
        c.cardId = "Northsidefixturecard234567"; XCTAssertNotNil(c.problem, "upper case")
        c = card(); c.cardId = "northside"; XCTAssertNotNil(c.problem, "too short")
        c = card(); c.cardId = "northsidefixturecard234561"; XCTAssertNotNil(c.problem, "1 is not base32")
        c = card(); c.name = ""; XCTAssertNotNil(c.problem)
        c = card(); c.name = "Northside\nSupply"; XCTAssertNotNil(c.problem)
        c = card(); c.supplies = "see https://example.invalid"; XCTAssertNotNil(c.problem)
        c = card(); c.sheets = []; XCTAssertNotNil(c.problem, "a card in force has a sheet")
        c = card(); c.sheets = Array(repeating: c.sheets[0], count: 21); XCTAssertNotNil(c.problem, "at most 20 sheets")
        c = card(); c.sheets[0].branches = ["Northgate"]; XCTAssertNotNil(c.problem, "a sheet covers the card's branches")
        c = card(); c.sheets[0].branches = []; XCTAssertNotNil(c.problem)
        c = card(); c.sheets[0].link = "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideLakeland01/edit #gid=42"
        XCTAssertNotNil(c.problem, "no spaces")
        c = card(); c.branches.append(c.branches[0]); XCTAssertNotNil(c.problem, "a branch once")
        c = card(); c.branches = (0..<51).map { .init(name: "Branch \($0)", region: "Lakeland") }; c.sheets[0].branches = nil
        c.sheets[1].branches = nil; XCTAssertNotNil(c.problem, "at most 50 branches")
        c = card(); c.columns = ["price": "Price"]; XCTAssertNotNil(c.problem, "never a price column")
        c = card(); c.issuedAt = 0; XCTAssertNotNil(c.problem)
        c = card(); c.keyId = "Key ID"; XCTAssertNotNil(c.problem)
        c = card(withdrawn: true); c.sheets = card().sheets; XCTAssertNotNil(c.problem, "a withdrawn card carries no sheets")
        c = card(); c.branches = []; c.sheets[0].branches = ["Eastgate"]; c.sheets[1].branches = nil
        XCTAssertNil(c.problem, "with no branches on the card, a sheet's branch list isn't checked against it")
    }

    func testANewCardIdIsACardId() {
        let ids = Set((0..<50).map { _ in SupplierCardContract.newCardId() })
        XCTAssertEqual(ids.count, 50)
        XCTAssertTrue(ids.allSatisfy(SupplierCardContract.isCardId))
    }

    // MARK: - Addresses

    func testTheThreeAddresses() throws {
        XCTAssertEqual(SupplierCardContract.pageURL(host: host, cardId: cardId)?.absoluteString,
                       "https://licence.fixture.invalid/s/northsidefixturecard234567")
        XCTAssertEqual(SupplierCardContract.cardURL(host: host, cardId: cardId)?.absoluteString,
                       "https://licence.fixture.invalid/s/northsidefixturecard234567/card")
        XCTAssertEqual(SupplierCardContract.deepLink(cardId: cardId)?.absoluteString,
                       "avenkin://add-supplier?card=northsidefixturecard234567")
        XCTAssertNil(SupplierCardContract.pageURL(host: host, cardId: "nope"))
        XCTAssertNil(SupplierCardContract.cardURL(host: "Bad Host", cardId: cardId))
    }

    func testReadingAPrintedCodesAddress() {
        let page = "https://licence.fixture.invalid/s/northsidefixturecard234567"
        XCTAssertEqual(SupplierCardContract.cardId(fromPage: page, host: host), cardId)
        XCTAssertEqual(SupplierCardContract.cardId(fromPage: page + "/", host: host), cardId)
        XCTAssertEqual(SupplierCardContract.cardId(fromPage: "  " + page + "\n", host: host), cardId)
        XCTAssertEqual(SupplierCardContract.cardId(fromPage: "https://LICENCE.fixture.invalid/s/northsidefixturecard234567", host: host), cardId)
        for bad in ["http://licence.fixture.invalid/s/northsidefixturecard234567",
                    "https://licence.fixture.invalid.example/s/northsidefixturecard234567",
                    "https://evil.invalid/s/northsidefixturecard234567",
                    "https://user@licence.fixture.invalid/s/northsidefixturecard234567",
                    "https://licence.fixture.invalid:8443/s/northsidefixturecard234567",
                    "https://licence.fixture.invalid/s/northsidefixturecard234567/card",
                    "https://licence.fixture.invalid/s/northsidefixturecard234567?x=1",
                    "https://licence.fixture.invalid/s/northsidefixturecard234567#x",
                    "https://licence.fixture.invalid/p/northsidefixturecard234567",
                    "https://licence.fixture.invalid/s/NORTHSIDEFIXTURECARD234567",
                    "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideLakeland01/edit"] {
            XCTAssertNil(SupplierCardContract.cardId(fromPage: bad, host: host), bad)
        }
    }

    func testReadingTheAppsLink() {
        XCTAssertEqual(SupplierCardContract.cardId(fromDeepLink: "avenkin://add-supplier?card=northsidefixturecard234567"), cardId)
        XCTAssertEqual(SupplierCardContract.cardId(fromDeepLink: "openglasses://add-supplier?card=northsidefixturecard234567"), cardId)
        for bad in ["avenkin://add-supplier", "avenkin://add-supplier?card=", "avenkin://add-supplier?card=nope",
                    "avenkin://add-supplier?card=northsidefixturecard234567&card=northsidefixturecard234567",
                    "avenkin://add-supplier?card=northsidefixturecard234567&link=https://docs.google.com/x",
                    "avenkin://add-supplier/x?card=northsidefixturecard234567",
                    "avenkin://vault?card=northsidefixturecard234567",
                    "https://add-supplier?card=northsidefixturecard234567",
                    "other://add-supplier?card=northsidefixturecard234567"] {
            XCTAssertNil(SupplierCardContract.cardId(fromDeepLink: bad), bad)
        }
        XCTAssertEqual(SupplierCardContract.cardId(from: "avenkin://add-supplier?card=northsidefixturecard234567", host: host), cardId)
        XCTAssertEqual(SupplierCardContract.cardId(from: "https://licence.fixture.invalid/s/northsidefixturecard234567", host: host), cardId)
    }

    func testTheAppSiteAssociationClaimsOnlyThePrintedCodesPath() throws {
        let data = SupplierCardContract.appSiteAssociation(appIDs: ["TEAMID1234.com.example.fixture"])
        XCTAssertEqual(String(decoding: data, as: UTF8.self),
                       #"{"applinks":{"details":[{"appIDs":["TEAMID1234.com.example.fixture"],"components":[{"/":"/s/*/card","comment":"The signed card is for the app to read, not to open","exclude":true},{"/":"/s/*","comment":"A supplier's in-store code"}]}]}}"#)
        XCTAssertEqual(SupplierCardContract.appSiteAssociationPath, "/.well-known/apple-app-site-association")
    }

    // MARK: - The golden fixtures

    private static var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Contracts/fixtures/supplier-card-v1")
    }

    private func fixture(_ name: String) throws -> Data { try Data(contentsOf: Self.fixtures.appendingPathComponent(name)) }

    private func fixtureVerifier() throws -> (String) -> ((Data, Data) -> Bool)? {
        let key = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("fixture-key.json")) as? [String: String])
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: XCTUnwrap(Data(base64Encoded: XCTUnwrap(key["publicKey"]))))
        return verifier(publicKey, keyId: try XCTUnwrap(key["keyId"]))
    }

    func testTheGoldenCardsReadAsTheContractSays() throws {
        let check = try fixtureVerifier()
        let opened = try SupplierCardWire.open(fixture("card-v1.json"), expectedCardId: cardId, verifier: check).get()
        XCTAssertEqual(opened.name, "Northside Supply")
        XCTAssertEqual(opened.branches.map(\.name), ["Eastgate", "Westfield", "Summit"])
        XCTAssertEqual(opened.sheets.map(\.branches), [["Eastgate", "Westfield"], ["Summit"]])
        XCTAssertEqual(opened.columns, ["quantity": "On hand"])
        XCTAssertFalse(opened.withdrawn)
        let withdrawn = try SupplierCardWire.open(fixture("card-withdrawn-v1.json"), expectedCardId: cardId, verifier: check).get()
        XCTAssertTrue(withdrawn.withdrawn)
        XCTAssertTrue(withdrawn.sheets.isEmpty)
        XCTAssertGreaterThan(withdrawn.issuedAt, opened.issuedAt)
        XCTAssertEqual(SupplierCardWire.open(try fixture("card-profile-domain-v1.json"), expectedCardId: cardId, verifier: check),
                       .failure(.badSignature))
        XCTAssertEqual(SupplierCardWire.open(try fixture("card-unknown-field-v1.json"), expectedCardId: cardId, verifier: check),
                       .failure(.malformed))
    }

    // MARK: - The endpoint and its count (decision 13)

    func testTheEndpointStatusesAndTheAnonymousDailyCount() {
        XCTAssertEqual(SupplierCardEndpoint.Status.card.rawValue, 200)
        XCTAssertEqual(SupplierCardEndpoint.Status.unknown.rawValue, 404)
        XCTAssertEqual(SupplierCardEndpoint.Status.gone.rawValue, 410)
        let t = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15 08:00 UTC
        XCTAssertEqual(SupplierCardEndpoint.day(of: t), "2027-01-15")
        var counts = SupplierCardEndpoint.counting([], cardId: cardId, at: t)
        counts = SupplierCardEndpoint.counting(counts, cardId: cardId, at: t.addingTimeInterval(3_600))
        counts = SupplierCardEndpoint.counting(counts, cardId: cardId, at: t.addingTimeInterval(86_400))
        XCTAssertEqual(counts, [.init(cardId: cardId, day: "2027-01-15", fetches: 2), .init(cardId: cardId, day: "2027-01-16", fetches: 1)])
        // Counts only: the record has a card, a day and a number, and nothing else.
        let keys = Set((try? JSONSerialization.jsonObject(with: JSONEncoder().encode(counts[0])) as? [String: Any])?.keys.map { $0 } ?? [])
        XCTAssertEqual(keys, ["cardId", "day", "fetches"])
    }
}
