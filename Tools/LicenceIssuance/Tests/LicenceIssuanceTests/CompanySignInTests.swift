import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import LicenceIssuance

/// Plan QB: a company's Microsoft directory matched to its licence. Made-up ids and ephemeral keys only.
final class CompanySignInTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let directory = "11111111-2222-3333-4444-555555555555"
    static let otherDirectory = "99999999-2222-3333-4444-555555555555"
    static let objectId = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    let audience = "77777777-0000-0000-0000-000000000001"
    let client = "77777777-0000-0000-0000-000000000002"

    var seatService: EntraExpectation { .seatService(audience: audience, scope: "Seat.Use", clients: [client]) }

    func claims(_ change: (inout EntraClaims) -> Void = { _ in }) -> EntraClaims {
        var c = EntraClaims(aud: audience, iss: EntraSignIn.issuer(directoryId: Self.directory), exp: t0.timeIntervalSince1970 + 3_600,
                            nbf: t0.timeIntervalSince1970, tid: Self.directory, oid: Self.objectId, ver: "2.0", scp: "Seat.Use openid",
                            azp: client, nonce: nil, acct: 0, wids: nil, name: "Sam Field", preferredUsername: "sam@example.com")
        change(&c)
        return c
    }

    func person(_ object: String = CompanySignInTests.objectId, in directory: String = CompanySignInTests.directory, guest: Bool? = false) -> SignedInPerson {
        SignedInPerson(directoryId: directory, objectId: object, isGuest: guest, name: "Sam Field", workEmail: "sam@example.com")
    }

    func connected(_ mode: CompanySignInMode = .allowed, guests: Bool = false, directory: String = CompanySignInTests.directory) -> CompanyDirectory {
        CompanyDirectory(directoryId: directory, connectedAt: t0, connectedBy: "company:c-1", mode: mode, allowsGuests: guests)
    }

    func licence(_ seats: Int = 2, seatCheck: Bool = true, expires: Date? = nil) -> SeatLicence {
        SeatLicence(licenseIDHash: "0123456789abcdef", seats: seats, seatCheck: seatCheck, expires: expires)
    }

    func claim(_ phone: String, replaceMine: Bool? = nil) -> SeatClaimRequest {
        SeatClaimRequest(build: "970", devicePublicKey: "key-" + phone, enrolmentId: "a1b2c3d4", profileId: "p-1", replaceMine: replaceMine)
    }

    /// Claims for `phone`, applying what the service would store.
    @discardableResult
    func take(_ phone: String, _ signIn: SeatSignIn, _ directory: CompanyDirectory?, _ seats: inout [SeatRecord], licence: SeatLicence? = nil,
              replaceMine: Bool? = nil, at now: Date? = nil) -> SeatPolicy.Outcome {
        let now = now ?? t0
        let result = SeatPolicy.claim(claim(phone, replaceMine: replaceMine), signIn: signIn, directory: directory, deviceKeyHash: phone,
                                      licence: licence ?? self.licence(), seats: seats, now: now)
        for hash in result.frees {
            for i in seats.indices where seats[i].deviceKeyHash == hash && seats[i].freedAt == nil { seats[i].freedAt = now }
        }
        if case .grant(let seat, _) = result.outcome {
            if let i = seats.firstIndex(where: { $0.deviceKeyHash == phone && $0.freedAt == nil }) { seats[i] = seat } else { seats.append(seat) }
        }
        return result.outcome
    }

    func renew(_ phone: String, _ signIn: SeatSignIn, _ directory: CompanyDirectory?, _ seats: [SeatRecord], at now: Date) -> SeatPolicy.Outcome {
        let lease = SeatLeasePayload(deviceKeyHash: phone, enrolmentId: "a1b2c3d4", issued: t0, licenseIDHash: "0123456789abcdef", notAfter: t0)
        return SeatPolicy.renew(lease, signIn: signIn, directory: directory, build: "970", profileId: "p-1", licence: licence(), seats: seats, now: now)
    }

    // MARK: Tokens

    func testAGoodTokenNamesItsPerson() {
        XCTAssertEqual(EntraSignIn.person(claims(), for: seatService, now: t0), .success(person()))
    }

    func testEveryWrongClaimIsRefusedByName() {
        let cases: [(CompanySignInProblem, (inout EntraClaims) -> Void)] = [
            (.wrongAudience, { $0.aud = "00000003-0000-0000-c000-000000000000" }),
            (.wrongIssuer, { $0.iss = EntraSignIn.issuer(directoryId: Self.otherDirectory) }),
            (.wrongIssuer, { $0.tid = Self.otherDirectory }),
            (.wrongIssuer, { $0.iss = "https://login.microsoftonline.com.example/\(Self.directory)/v2.0" }),
            (.wrongVersion, { $0.ver = "1.0" }), (.wrongVersion, { $0.ver = nil }),
            (.expired, { $0.exp = self.t0.timeIntervalSince1970 }),
            (.notYetValid, { $0.nbf = self.t0.timeIntervalSince1970 + 61 }),
            (.wrongApp, { $0.azp = "77777777-0000-0000-0000-000000000009" }), (.wrongApp, { $0.azp = nil }),
            // An app acting for itself has no `scp`.
            (.missingScope, { $0.scp = nil }), (.missingScope, { $0.scp = "Seat.UseAll" }),
            (.malformedIdentity, { $0.oid = "" }), (.malformedIdentity, { $0.tid = "example.com" }),
            (.malformedIdentity, { $0.tid = Self.directory.uppercased().replacingOccurrences(of: "1", with: "A") }),
            (.personalAccount, { $0.tid = EntraSignIn.personalAccountsDirectory
                                 $0.iss = EntraSignIn.issuer(directoryId: EntraSignIn.personalAccountsDirectory) }),
        ]
        for (problem, change) in cases {
            XCTAssertEqual(EntraSignIn.person(claims(change), for: seatService, now: t0), .failure(problem), "\(problem)")
        }
    }

    func testAnEmptyExpectationAcceptsNothing() {
        XCTAssertEqual(EntraSignIn.person(claims { $0.aud = "" }, for: .seatService(audience: "", scope: "Seat.Use", clients: [client]), now: t0),
                       .failure(.wrongAudience))
        XCTAssertEqual(EntraSignIn.person(claims { $0.aud = client; $0.nonce = "" }, for: .connecting(clientID: client, nonce: ""), now: t0),
                       .failure(.wrongNonce))
    }

    func testConnectingNeedsItsOwnNonceAndAudience() {
        let id = claims { $0.aud = client; $0.nonce = "n-1"; $0.scp = nil; $0.azp = nil }
        XCTAssertEqual(EntraSignIn.person(id, for: .connecting(clientID: client, nonce: "n-1"), now: t0), .success(person()))
        XCTAssertEqual(EntraSignIn.person(id, for: .connecting(clientID: client, nonce: "n-2"), now: t0), .failure(.wrongNonce))
        // A phone's token does not connect a directory, nor the other way round.
        XCTAssertEqual(EntraSignIn.person(claims(), for: .connecting(clientID: client, nonce: "n-1"), now: t0), .failure(.wrongAudience))
        XCTAssertEqual(EntraSignIn.person(id, for: seatService, now: t0), .failure(.wrongAudience))
    }

    func testClaimsDecodeAndDisplayTextIsBounded() throws {
        let json = #"{"aud":"a","iss":"i","exp":1,"tid":"t","oid":"o","preferred_username":"sam@example.com","acct":1,"extra":[1]}"#
        let decoded = try JSONDecoder().decode(EntraClaims.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.preferredUsername, "sam@example.com")
        XCTAssertEqual(decoded.acct, 1)
        XCTAssertEqual(EntraSignIn.shown(" Sam\n\u{0}Field "), "SamField")
        XCTAssertNil(EntraSignIn.shown(" \n"))
        XCTAssertEqual(EntraSignIn.shown(String(repeating: "x", count: 500))?.count, 120)
    }

    // MARK: Connecting

    func testOnlyADirectoryAdministratorConnectsADirectoryNobodyElseHas() {
        let admin = ["62e90394-69f5-4237-9190-012177145e10"]
        func connect(_ p: SignedInPerson, _ roles: [String], current: CompanyDirectory? = nil, others: [CompanyDirectory] = [],
                     byVendor: Bool = false) -> Result<CompanyDirectory, CompanyDirectoryRefusal> {
            CompanyDirectoryPolicy.connect(p, roles: roles, current: current, others: others, byVendor: byVendor, connectedBy: "company:c-1", now: t0)
        }
        XCTAssertEqual(connect(person(), admin), .success(connected()))
        XCTAssertEqual(connect(person(), []), .failure(.notDirectoryAdministrator))
        XCTAssertEqual(connect(person(), ["11111111-69f5-4237-9190-012177145e10"]), .failure(.notDirectoryAdministrator))
        XCTAssertEqual(connect(person(guest: true), admin), .failure(.notDirectoryAdministrator))
        XCTAssertEqual(connect(person(guest: nil), admin), .failure(.notDirectoryAdministrator))
        XCTAssertEqual(connect(person(), admin, others: [connected(.off)]), .failure(.connectedElsewhere))
        XCTAssertEqual(connect(person(), admin, others: [connected()], byVendor: true), .success(connected()))
        // Again keeps what the company chose.
        XCTAssertEqual(connect(person(), admin, current: connected(.required, guests: true)), .success(connected(.required, guests: true)))
    }

    // MARK: Seats

    func testWithoutADirectoryOrWithItOffNothingChanges() {
        for directory in [nil, connected(.off)] as [CompanyDirectory?] {
            for signIn in [SeatSignIn.none, .refused, .checked(person())] {
                let old = SeatPolicy.claim(claim("a"), deviceKeyHash: "a", licence: licence(), seats: [], now: t0)
                let new = SeatPolicy.claim(claim("a"), signIn: signIn, directory: directory, deviceKeyHash: "a", licence: licence(), seats: [], now: t0)
                XCTAssertEqual(new.outcome, old)
                XCTAssertEqual(new.frees, [])
            }
        }
    }

    func testASignedInSeatNamesItsPersonAndHasTheShorterLease() {
        var seats: [SeatRecord] = []
        guard case .grant(let seat, let lease) = take("a", .checked(person()), connected(), &seats) else { return XCTFail() }
        XCTAssertEqual(seat.person, SeatPerson(person()))
        XCTAssertEqual(lease.notAfter, t0 + 7 * 86_400)
        XCTAssertEqual(seat.leaseNotAfter, lease.notAfter)
        guard case .grant(let keySeat, let keyLease) = take("b", .none, connected(), &seats) else { return XCTFail() }
        XCTAssertNil(keySeat.person)
        XCTAssertEqual(keyLease.notAfter, t0 + 30 * 86_400)
    }

    func testRequiredRefusesANewSeatByKeyAndKeepsTheOnesAlreadyHeld() {
        var seats: [SeatRecord] = []
        take("old", .none, nil, &seats)
        XCTAssertEqual(take("new", .none, connected(.required), &seats), .refuse(.signInRequired))
        guard case .grant = take("old", .none, connected(.required), &seats) else { return XCTFail("a held seat is kept") }
        guard case .grant = renew("old", .none, connected(.required), seats, at: t0 + 86_400) else { return XCTFail("and renews") }
    }

    func testABadTokenIsNeverTreatedAsNoToken() {
        var seats: [SeatRecord] = []
        XCTAssertEqual(take("a", .refused, connected(), &seats), .refuse(.signInRefused))
        XCTAssertEqual(take("a", .checked(person(in: Self.otherDirectory)), connected(), &seats), .refuse(.signInRefused))
        XCTAssertEqual(take("a", .checked(person(guest: true)), connected(), &seats), .refuse(.signInRefused))
        XCTAssertEqual(take("a", .checked(person(guest: nil)), connected(), &seats), .refuse(.signInRefused))
        guard case .grant = take("a", .checked(person(guest: true)), connected(guests: true), &seats) else { return XCTFail() }
    }

    func testSomeoneWhoLeftCannotRenewOrClaimAgainWithTheKey() {
        var seats: [SeatRecord] = []
        take("a", .checked(person()), connected(), &seats)
        let later = t0 + 86_400
        XCTAssertEqual(renew("a", .none, connected(), seats, at: later), .refuse(.signInRequired))
        XCTAssertEqual(renew("a", .refused, connected(), seats, at: later), .refuse(.signInRefused))
        XCTAssertEqual(take("a", .none, connected(), &seats, at: later), .refuse(.signInRequired))
        // Freed by the administrator: the phone asks again by itself, and still has to sign in.
        seats[0].freedAt = later
        XCTAssertEqual(renew("a", .none, connected(), seats, at: later), .refuse(.freed))
        XCTAssertEqual(take("a", .none, connected(), &seats, at: later), .refuse(.signInRequired))
        // Lapsed unheard.
        seats[0].freedAt = nil
        XCTAssertEqual(take("a", .none, connected(), &seats, at: t0 + 60 * 86_400), .refuse(.signInRequired))
        guard case .grant(let seat, _) = renew("a", .checked(person()), connected(), seats, at: later) else { return XCTFail() }
        XCTAssertEqual(seat.leaseNotAfter, later + 7 * 86_400)
    }

    func testTurningSignInOffForgetsThePeople() {
        var seats: [SeatRecord] = []
        take("a", .checked(person()), connected(), &seats)
        guard case .grant(let seat, let lease) = renew("a", .none, connected(.off), seats, at: t0) else { return XCTFail() }
        XCTAssertNil(seat.person)
        XCTAssertEqual(lease.notAfter, t0 + 30 * 86_400)
    }

    func testSomeoneWithANewPhoneMayMoveTheirOwnSeatAndNobodyElses() {
        let other = person("bbbbbbbb-bbbb-cccc-dddd-eeeeeeeeeeee")
        var seats: [SeatRecord] = []
        take("mine", .checked(person()), connected(), &seats)
        take("theirs", .checked(other), connected(), &seats)
        XCTAssertEqual(take("new", .checked(person()), connected(), &seats), .refuse(.full, seats: 2, yours: 1))
        XCTAssertEqual(take("new", .checked(person("cccccccc-bbbb-cccc-dddd-eeeeeeeeeeee")), connected(), &seats, replaceMine: true), .refuse(.full, seats: 2))
        XCTAssertEqual(take("new", .none, connected(), &seats, replaceMine: true), .refuse(.full, seats: 2))
        guard case .grant = take("new", .checked(person()), connected(), &seats, replaceMine: true) else { return XCTFail() }
        XCTAssertEqual(seats.filter { $0.freedAt == nil }.map(\.deviceKeyHash).sorted(), ["new", "theirs"])
    }

    func testReplacingFreesNothingWhenThereIsRoomOrStillNoRoom() {
        var seats: [SeatRecord] = []
        take("a", .checked(person()), connected(), &seats)
        take("b", .checked(person()), connected(), &seats, replaceMine: true)
        XCTAssertTrue(seats.allSatisfy { $0.freedAt == nil })
        // The licence went down to one seat while two are held: moving one makes no room.
        let result = SeatPolicy.claim(claim("c", replaceMine: true), signIn: .checked(person()), directory: connected(), deviceKeyHash: "c",
                                      licence: licence(1), seats: seats, now: t0)
        XCTAssertEqual(result.outcome, .refuse(.full, seats: 1))
        XCTAssertEqual(result.frees, [])
    }

    // MARK: Wire

    func testWithoutASignInTheRequestsAreTheBytesTheyWere() throws {
        func keys(_ value: some Encodable) throws -> Set<String> {
            Set((try JSONSerialization.jsonObject(with: SeatWire.encoder().encode(value)) as? [String: Any] ?? [:]).keys)
        }
        XCTAssertEqual(try keys(claim("a")), ["build", "devicePublicKey", "enrolmentId", "profileId"])
        XCTAssertEqual(try keys(SeatRenewRequest(build: "1", lease: "l")), ["build", "lease"])
        XCTAssertEqual(try keys(SeatReply(refusal: .full, seats: 2)), ["refusal", "seats"])
        let old = #"{"build":"1","claimedAt":"2027-01-01T00:00:00Z","deviceKeyHash":"d","devicePublicKey":"k","enrolmentId":"e","lastSeenAt":"2027-01-01T00:00:00Z","leaseNotAfter":"2027-01-01T00:00:00Z","profileId":"p"}"#
        XCTAssertNil(try SeatWire.decoder().decode(SeatRecord.self, from: Data(old.utf8)).person)
    }

    func testAJoinOpensOnlyForItsOwnKeyNonceAndAction() throws {
        let phone = P256.Signing.PrivateKey()
        let sealing = Curve25519.KeyAgreement.PrivateKey()
        func envelope(_ request: CompanyJoinRequest, signedFor nonce: String = "n-1", domain: ((String, Data) -> Data)? = nil) throws -> SeatEnvelope {
            let body = try CompanyJoinWire.encoder().encode(request)
            let bytes = domain?(nonce, body) ?? CompanyJoinWire.signedBytes(nonce: nonce, request: body)
            return SeatEnvelope(nonce: "n-1", request: body.base64EncodedString(),
                                signature: try phone.signature(for: bytes).derRepresentation.base64EncodedString())
        }
        func request(_ key: P256.Signing.PrivateKey, token: String = "t", sealingKey: Data? = nil) -> CompanyJoinRequest {
            CompanyJoinRequest(build: "970", devicePublicKey: key.publicKey.x963Representation.base64EncodedString(),
                               sealingKey: (sealingKey ?? sealing.publicKey.rawRepresentation).base64EncodedString(), signIn: token)
        }
        XCTAssertEqual(try SeatWire.openJoin(envelope(request(phone))), request(phone))
        XCTAssertThrowsError(try SeatWire.openJoin(envelope(request(P256.Signing.PrivateKey()))))
        XCTAssertThrowsError(try SeatWire.openJoin(envelope(request(phone), signedFor: "n-2")))
        XCTAssertThrowsError(try SeatWire.openJoin(envelope(request(phone), domain: { SeatWire.signedBytes(action: .claim, nonce: $0, request: $1) })))
        XCTAssertThrowsError(try SeatWire.openJoin(envelope(request(phone, sealingKey: Data(repeating: 1, count: 31)))))
        XCTAssertNoThrow(try SeatWire.openJoin(envelope(request(phone, token: String(repeating: "t", count: 8_000)))))
        XCTAssertThrowsError(try SeatWire.openJoin(envelope(request(phone, token: String(repeating: "t", count: 17_000)))))
    }

    func testOnlyThePhoneThatAskedOpensTheGrant() throws {
        let key = Curve25519.KeyAgreement.PrivateKey()
        let grant = CompanyJoinGrant(licenceCode: "abc.def", companySecret: Data(repeating: 7, count: 32).base64EncodedString())
        let sealed = try CompanyJoinWire.seal(grant, to: key.publicKey.rawRepresentation)
        XCTAssertEqual(try CompanyJoinWire.open(sealed, with: key), grant)
        XCTAssertThrowsError(try CompanyJoinWire.open(sealed, with: Curve25519.KeyAgreement.PrivateKey()))
        var bytes = try XCTUnwrap(Data(base64Encoded: sealed)); bytes[50] ^= 1
        XCTAssertThrowsError(try CompanyJoinWire.open(bytes.base64EncodedString(), with: key))
        XCTAssertThrowsError(try CompanyJoinWire.seal(CompanyJoinGrant(licenceCode: "a", companySecret: "short"), to: key.publicKey.rawRepresentation))
        XCTAssertThrowsError(try CompanyJoinWire.seal(grant, to: Data(repeating: 0, count: 32)), "a key that shares nothing")
    }

    // MARK: Joining

    func candidate(_ id: String, _ name: String, _ directory: CompanyDirectory, office: Bool = false, seatCheck: Bool = true,
                   expires: Date? = nil) -> CompanyJoinPolicy.Candidate {
        .init(profileId: id, name: name, directory: directory, isOffice: office, seatCheck: seatCheck, expires: expires)
    }

    func testADirectoryLeadsToItsCompany() {
        func join(_ p: SignedInPerson, _ companies: [CompanyJoinPolicy.Candidate], chosen: String? = nil) -> CompanyJoinPolicy.Outcome {
            CompanyJoinPolicy.join(p, chosen: chosen, companies: companies, now: t0)
        }
        let a = candidate("p-a", "Acme", connected()), b = candidate("p-b", "Birch", connected(.required))
        let stranger = candidate("p-z", "Zed", connected(directory: Self.otherDirectory))
        XCTAssertEqual(join(person(), [stranger, a]), .join(profileId: "p-a"))
        XCTAssertEqual(join(person(), [stranger]), .refuse(.notConnected))
        XCTAssertEqual(join(person(), [candidate("p-a", "Acme", connected(.off))]), .refuse(.notConnected))
        XCTAssertEqual(join(person(guest: true), [a]), .refuse(.signInRefused))
        XCTAssertEqual(join(person(), [b, a]), .choose([.init(company: "p-a", name: "Acme"), .init(company: "p-b", name: "Birch")]))
        XCTAssertEqual(join(person(), [b, a], chosen: "p-b"), .join(profileId: "p-b"))
        XCTAssertEqual(join(person(), [stranger, a], chosen: "p-z"), .refuse(.notConnected), "only a company this directory belongs to")
        XCTAssertEqual(join(person(), [candidate("p-a", "Acme", connected(), office: true)]), .refuse(.officeCompany))
        XCTAssertEqual(join(person(), [candidate("p-a", "Acme", connected(), seatCheck: false)]), .refuse(.notSeatChecked))
        XCTAssertEqual(join(person(), [candidate("p-a", "Acme", connected(), expires: t0)]), .refuse(.licenceLapsed))
        XCTAssertEqual(join(person(), [candidate("p-a", "Acme", connected(), expires: t0), b]), .join(profileId: "p-b"))
    }

    // MARK: Fixtures shared with the app

    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Contracts/fixtures/company-sign-in-v1")
    /// The fixture's keys are these bytes, repeated: they protect nothing.
    static let fixtureSealingKey = Data(repeating: 0x21, count: 32)

    static func generated() throws -> [(String, Data)] {
        let encoder = SeatWire.encoder()
        func bytes(_ value: some Encodable) throws -> Data { try encoder.encode(value) + Data("\n".utf8) }
        let phone = try P256.Signing.PrivateKey(rawRepresentation: Data(repeating: 0x11, count: 32))
        let sealing = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: fixtureSealingKey)
        let deviceKey = phone.publicKey.x963Representation.base64EncodedString()
        return [
            ("claim.json", try bytes(SeatClaimRequest(build: "970", devicePublicKey: deviceKey, enrolmentId: "a1b2c3d4", profileId: "p-example",
                                                      signIn: "header.claims.signature", replaceMine: true))),
            ("renew.json", try bytes(SeatRenewRequest(build: "970", lease: "payload.signature", profileGeneration: 3, signIn: "header.claims.signature"))),
            ("join.json", try bytes(CompanyJoinRequest(build: "970", devicePublicKey: deviceKey,
                                                       sealingKey: sealing.publicKey.rawRepresentation.base64EncodedString(),
                                                       signIn: "header.claims.signature", company: "p-example"))),
            ("reply-full.json", try bytes(SeatReply(refusal: .full, seats: 2, yours: 1))),
            ("reply-sign-in-required.json", try bytes(SeatReply(refusal: .signInRequired))),
            ("reply-sign-in-refused.json", try bytes(SeatReply(refusal: .signInRefused))),
            ("join-choices.json", try bytes(CompanyJoinReply(choices: [.init(company: "p-a", name: "Acme"), .init(company: "p-b", name: "Birch")]))),
            ("join-sealed.json", try bytes(CompanyJoinReply(sealed: CompanyJoinWire.seal(
                CompanyJoinGrant(licenceCode: "payload.signature", companySecret: Data(repeating: 0x07, count: 32).base64EncodedString()),
                to: sealing.publicKey.rawRepresentation, ephemeral: .init(rawRepresentation: Data(repeating: 0x31, count: 32)),
                nonce: ChaChaPoly.Nonce(data: Data(repeating: 0x41, count: 12)))))),
        ]
    }

    func testTheFixturesAreWhatThisCoreWrites() throws {
        for (name, bytes) in try Self.generated() {
            XCTAssertEqual(try Data(contentsOf: Self.fixtures.appendingPathComponent(name)), bytes, "\(name) differs from what the core writes; regenerate it")
        }
    }

    /// `REGENERATE_COMPANY_SIGN_IN_FIXTURES=1 swift test --package-path Tools/LicenceIssuance --filter CompanySignInTests/testRegenerateFixtures`
    func testRegenerateFixtures() throws {
        guard ProcessInfo.processInfo.environment["REGENERATE_COMPANY_SIGN_IN_FIXTURES"] == "1" else {
            throw XCTSkip("set REGENERATE_COMPANY_SIGN_IN_FIXTURES=1 to rewrite the fixtures")
        }
        try FileManager.default.createDirectory(at: Self.fixtures, withIntermediateDirectories: true)
        for (name, bytes) in try Self.generated() { try bytes.write(to: Self.fixtures.appendingPathComponent(name)) }
    }
}
