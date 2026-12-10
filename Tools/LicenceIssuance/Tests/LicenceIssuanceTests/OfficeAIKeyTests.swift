import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto // swift-crypto: the same API on Linux (the service's containers)
#endif
@testable import LicenceIssuance

/// The company AI key at an Avenkin Office (`Contracts/office-ai-key.md`). The vectors in
/// `Contracts/fixtures/office-ai-key-v1/` are written by the office (`company_ai_key` in its core) and checked here.
final class OfficeAIKeyTests: XCTestCase {
    static var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Contracts/fixtures/office-ai-key-v1", isDirectory: true)
    }
    func fixture(_ name: String) throws -> Data { try Data(contentsOf: Self.fixtures.appendingPathComponent(name)) }
    func vectors() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: try fixture("vectors.json")) as? [String: Any])
    }
    func bytes(_ v: [String: Any], _ name: String) throws -> Data {
        try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(v[name] as? String)))
    }

    func testTheOfficeBoxIsReproducedByteForByte() throws {
        let v = try vectors()
        let office = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: try bytes(v, "officeSealingPublicKey"))
        let ephemeral = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: try bytes(v, "ephemeralSecret"))
        let nonce = try ChaChaPoly.Nonce(data: try bytes(v, "boxNonce"))
        let box = try ProfileContract.OfficeCredential.seal(v["testKey"] as! String, name: "officeAiModel",
                                                            profileId: v["profileId"] as! String, to: office,
                                                            ephemeral: ephemeral, nonce: nonce)
        XCTAssertEqual(box, v["officeBox"] as? String)
    }

    func testTheServiceOpensTheBoxSealedToIt() throws {
        let v = try vectors()
        let service = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: try bytes(v, "serviceSealingSecret"))
        XCTAssertEqual(service.publicKey.rawRepresentation.base64EncodedString(), v["serviceSealingPublicKey"] as? String)
        let profileId = v["profileId"] as! String
        let opened = try ProfileContract.OfficeCredential.open(v["serviceBox"] as! String, name: "aiModel", profileId: profileId,
                                                               with: service)
        XCTAssertEqual(opened, v["testKey"] as? String)
        // Another profile, another name or another key does not open it.
        XCTAssertThrowsError(try ProfileContract.OfficeCredential.open(v["serviceBox"] as! String, name: "aiModel",
                                                                       profileId: "another-profile", with: service))
        XCTAssertThrowsError(try ProfileContract.OfficeCredential.open(v["serviceBox"] as! String, name: "officeAiModel",
                                                                       profileId: profileId, with: service))
        XCTAssertThrowsError(try ProfileContract.OfficeCredential.open(v["serviceBox"] as! String, name: "aiModel",
                                                                       profileId: profileId, with: .init()))
    }

    func testTheOfficesSignedRequestsRead() throws {
        let v = try vectors()
        for entry in try XCTUnwrap(v["requests"] as? [[String: Any]]) {
            let request = try OfficeAIKey.read(try fixture(entry["file"] as! String)).get()
            XCTAssertEqual(request.action.rawValue, entry["action"] as? String)
            XCTAssertEqual(request.administratorPublicKey, v["administratorPublicKey"] as? String)
            XCTAssertEqual(request.sealingPublicKey, v["officeSealingPublicKey"] as? String)
            XCTAssertEqual(request.basedOnGeneration, v["basedOnGeneration"] as? Int)
            XCTAssertEqual(request.issuedAt, v["issuedAt"] as? Int)
            XCTAssertEqual(request.sealedKey != nil, request.action == .set)
        }
    }

    func testAChangedFieldIsRefusedAndABadShapeIsABadRequest() throws {
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: try fixture("set.request.json")) as? [String: Any])
        func read(_ change: (inout [String: Any]) -> Void) -> OfficeAIKey.Refusal? {
            var copy = original; change(&copy)
            guard case .failure(let refusal) = OfficeAIKey.read(try! JSONSerialization.data(withJSONObject: copy)) else { return nil }
            return refusal
        }
        XCTAssertNil(read { _ in })
        XCTAssertEqual(read { $0["basedOnGeneration"] = 8 }, .signatureInvalid)
        XCTAssertEqual(read { $0["issuedAt"] = 1_800_000_001 }, .signatureInvalid)
        XCTAssertEqual(read { $0["format"] = "other" }, .badRequest)
        XCTAssertEqual(read { $0["extra"] = 1 }, .badRequest)
        XCTAssertEqual(read { $0["sealedKey"] = nil }, .badRequest)
        XCTAssertEqual(read { $0["action"] = "remove" }, .badRequest)
        XCTAssertEqual(read { $0["profileId"] = "../escape" }, .badRequest)
        XCTAssertEqual(read { $0["version"] = true }, .badRequest)
        XCTAssertEqual(OfficeAIKey.read(Data(repeating: 32, count: OfficeAIKey.maxRequestBytes + 1)), .failure(.badRequest))
    }

    func testRefusalBodiesAreTheOfficesByteForByte() throws {
        let v = try vectors()
        for entry in try XCTUnwrap(v["refusals"] as? [[String: Any]]) {
            let refusal = try XCTUnwrap(OfficeAIKey.Refusal(rawValue: entry["refusal"] as! String))
            XCTAssertEqual(refusal.status, entry["status"] as? Int)
            XCTAssertEqual(refusal.body, try fixture(entry["file"] as! String))
        }
        XCTAssertEqual(OfficeAIKey.Refusal.allCases.count, (v["refusals"] as? [Any])?.count)
    }

    func testAProfileMayCarryTheOfficeBoxOnlyWithAKeyTakingModel() throws {
        let v = try vectors()
        let box = v["officeBox"] as! String
        XCTAssertNoThrow(try ProfileContract.Credential.checkBoxes(["officeAiModel": box]))
        XCTAssertThrowsError(try ProfileContract.Credential.checkBoxes(["officeAiModel": "c2hvcnQ="]))
        // The phones' box shape is not an office box.
        let phones = try ProfileContract.Credential.seal("sk-test-0123456789abcdef", name: "aiModel", profileId: "p",
                                                         companySecret: Data(repeating: 7, count: 32))
        XCTAssertThrowsError(try ProfileContract.Credential.checkBoxes(["officeAiModel": phones]))
    }

    func testTheOfficesCompanySecretBoxIsReproducedByteForByte() throws {
        let v = try XCTUnwrap(JSONSerialization.jsonObject(with: try fixture("company-secret.vectors.json")) as? [String: Any])
        XCTAssertEqual(v["name"] as? String, ProfileContract.OfficeCredential.companySecretName)
        let office = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: try bytes(v, "officeSealingPublicKey"))
        let box = try ProfileContract.OfficeCredential.seal(
            v["companySecret"] as! String, name: ProfileContract.OfficeCredential.companySecretName,
            profileId: v["profileId"] as! String, to: office,
            ephemeral: Curve25519.KeyAgreement.PrivateKey(rawRepresentation: try bytes(v, "ephemeralSecret")),
            nonce: ChaChaPoly.Nonce(data: try bytes(v, "boxNonce")))
        XCTAssertEqual(box, v["box"] as? String)
        XCTAssertNoThrow(try ProfileContract.Credential.checkBoxes([ProfileContract.OfficeCredential.companySecretName: box]))
    }

    func testTheCompanySecretBoxHoldsExactly32Bytes() throws {
        let office = Curve25519.KeyAgreement.PrivateKey()
        XCTAssertThrowsError(try ProfileContract.OfficeCredential.sealCompanySecret(Data(repeating: 1, count: 31), profileId: "p",
                                                                                     to: office.publicKey))
        // A value that is not base64 of 32 bytes is never sealed under the secret's name.
        XCTAssertThrowsError(try ProfileContract.OfficeCredential.seal("sk-test-0123456789abcdef", name: "officeCompanySecret",
                                                                       profileId: "p", to: office.publicKey))
        let secret = Data((0..<32).map { UInt8($0) })
        let box = try ProfileContract.OfficeCredential.sealCompanySecret(secret, profileId: "p", to: office.publicKey)
        XCTAssertEqual(try ProfileContract.OfficeCredential.openCompanySecret(box, profileId: "p", with: office), secret)
        XCTAssertNoThrow(try ProfileContract.Credential.checkBoxes(["officeCompanySecret": box]))
        // The same secret, office and profile give the same box; any other gives another.
        XCTAssertEqual(try ProfileContract.OfficeCredential.sealCompanySecret(secret, profileId: "p", to: office.publicKey), box)
        XCTAssertNotEqual(try ProfileContract.OfficeCredential.sealCompanySecret(secret, profileId: "q", to: office.publicKey), box)
        XCTAssertNotEqual(try ProfileContract.OfficeCredential.sealCompanySecret(Data(repeating: 3, count: 32), profileId: "p",
                                                                                 to: office.publicKey), box)
        XCTAssertNotEqual(try ProfileContract.OfficeCredential.sealCompanySecret(secret, profileId: "p",
                                                                                 to: Curve25519.KeyAgreement.PrivateKey().publicKey), box)
    }
}

/// The rules that tie a request to the company's bound office, on `CustomerTests`' fixtures.
extension CustomerTests {
    func signedAIKeyRequest(_ administrator: Curve25519.Signing.PrivateKey, sealing: Curve25519.KeyAgreement.PrivateKey,
                            action: OfficeAIKey.Action = .register, profile: String = "fixture-profile",
                            issuedAt: Date? = nil) throws -> OfficeAIKey.Request {
        let unsigned = OfficeAIKey.Request(profileId: profile,
                                           administratorPublicKey: administrator.publicKey.rawRepresentation.base64EncodedString(),
                                           sealingPublicKey: sealing.publicKey.rawRepresentation.base64EncodedString(),
                                           action: action, sealedKey: nil, issuedAt: Int((issuedAt ?? date(3)).timeIntervalSince1970),
                                           nonce: Data(repeating: 1, count: 16).base64EncodedString(), basedOnGeneration: 1)
        let signature = try administrator.signature(for: OfficeAIKey.signatureDomain + Data(unsigned.signedText.utf8))
        var object: [String: Any] = [
            "format": OfficeAIKey.requestFormat, "version": 1, "profileId": unsigned.profileId,
            "administratorPublicKey": unsigned.administratorPublicKey, "sealingPublicKey": unsigned.sealingPublicKey,
            "action": unsigned.action.rawValue, "issuedAt": unsigned.issuedAt, "nonce": unsigned.nonce,
            "basedOnGeneration": unsigned.basedOnGeneration, "signature": signature.base64EncodedString(),
        ]
        if let sealed = unsigned.sealedKey { object["sealedKey"] = sealed }
        return try OfficeAIKey.read(try JSONSerialization.data(withJSONObject: object)).get()
    }

    func testOnlyTheBoundOfficeMayActAndItsSealingKeyIsKeptAndUsed() throws {
        var book = try SalesBook(); let s = try signUpOffice(&book)
        let administrator = Curve25519.Signing.PrivateKey(), sealing = Curve25519.KeyAgreement.PrivateKey()
        let request = try signedAIKeyRequest(administrator, sealing: sealing)
        // No office bound yet.
        XCTAssertThrowsError(try book.officeForAIKey(request, now: date(3))) { XCTAssertEqual($0 as? OfficeAIKey.Refusal, .notThisOffice) }
        _ = try activate(&book, s.code.code, file: s.customer.activationFile, officeRequest(administrator))
        let customer = try book.officeForAIKey(request, now: date(3))
        XCTAssertEqual(customer.customerId, "c1")
        // Another administrator, another company, a stale clock.
        let stranger = try signedAIKeyRequest(.init(), sealing: sealing)
        XCTAssertThrowsError(try book.officeForAIKey(stranger, now: date(3))) { XCTAssertEqual($0 as? OfficeAIKey.Refusal, .notThisOffice) }
        let elsewhere = try signedAIKeyRequest(administrator, sealing: sealing, profile: "another-profile")
        XCTAssertThrowsError(try book.officeForAIKey(elsewhere, now: date(3))) { XCTAssertEqual($0 as? OfficeAIKey.Refusal, .notThisOffice) }
        XCTAssertThrowsError(try book.officeForAIKey(request, now: date(4))) { XCTAssertEqual($0 as? OfficeAIKey.Refusal, .requestExpired) }

        // Before registering, nothing is sealed to the office; after, the box opens with the office's key.
        XCTAssertNil(try book.sealForOffice("sk-test-0123456789abcdef", customerId: "c1"))
        XCTAssertTrue(try book.registerOfficeSealingKey(customerId: "c1", sealingPublicKey: request.sealingPublicKey,
                                                        operatorId: "office", now: date(3)))
        XCTAssertEqual(book.ledger.customerChanges.last?.kind, .officeSealingKeyRegistered)
        XCTAssertFalse(try book.registerOfficeSealingKey(customerId: "c1", sealingPublicKey: request.sealingPublicKey,
                                                         operatorId: "office", now: date(3)))
        let box = try XCTUnwrap(try book.sealForOffice("sk-test-0123456789abcdef", customerId: "c1"))
        XCTAssertEqual(try ProfileContract.OfficeCredential.open(box, name: "officeAiModel", profileId: "fixture-profile", with: sealing),
                       "sk-test-0123456789abcdef")

        // The company secret is sealed to the office too, opens to the same 32 bytes, and only the customer's own.
        let secretBox = try XCTUnwrap(try book.sealSecretForOffice(s.companySecret, customerId: "c1"))
        XCTAssertEqual(try ProfileContract.OfficeCredential.openCompanySecret(secretBox, profileId: "fixture-profile", with: sealing),
                       s.companySecret)
        XCTAssertThrowsError(try ProfileContract.OfficeCredential.openCompanySecret(secretBox, profileId: "another-profile", with: sealing))
        XCTAssertThrowsError(try ProfileContract.OfficeCredential.open(secretBox, name: "officeAiModel", profileId: "fixture-profile",
                                                                       with: sealing))
        XCTAssertThrowsError(try ProfileContract.OfficeCredential.openCompanySecret(secretBox, profileId: "fixture-profile",
                                                                                    with: .init()))
        XCTAssertThrowsError(try book.sealSecretForOffice(Data(repeating: 9, count: 32), customerId: "c1")) {
            XCTAssertEqual($0 as? CustomerRefusal, .companySecretMismatch)
        }
        XCTAssertNoThrow(try ProfileContract.Credential.checkBoxes(["officeCompanySecret": secretBox]))

        // The same office activating again keeps the sealing key.
        _ = try activate(&book, s.code.code, file: s.customer.activationFile, officeRequest(administrator, requestId: "request-2"))
        XCTAssertEqual(book.ledger.customers["c1"]?.office?.sealingPublicKey, request.sealingPublicKey)
    }

    func testABindingWithoutASealingKeyEncodesAsBefore() throws {
        let binding = OfficeBinding(administratorPublicKey: "a", transportPolicy: "automatic", settings: [:], requestId: "r")
        let text = String(decoding: try JSONEncoder().encode(binding), as: UTF8.self)
        XCTAssertFalse(text.contains("sealingPublicKey"))
    }
}
