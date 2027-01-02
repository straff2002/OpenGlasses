import XCTest
import CryptoKit
@testable import OpenGlasses

// Plan JS P2 — device seats, headless: ephemeral keys, an in-memory phone, and a stub seat service
// that runs the licence core's own rules (`SeatPolicy`, `SeatWire`, compiled into this bundle), so
// the phone and the service are held to one contract.

/// A software P-256 key in place of the Secure Enclave.
final class EphemeralSeatKeyStore: DeviceSeatKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var held: P256.Signing.PrivateKey?
    var created = 0
    /// The Keychain cannot be read (before first unlock): `existing()` throws.
    var unreadable = false

    struct Key: DeviceSeatKey, @unchecked Sendable {
        let software: P256.Signing.PrivateKey
        var publicKeyX963: Data { software.publicKey.x963Representation }
        func sign(_ data: Data) throws -> Data { try software.signature(for: data).derRepresentation }
    }

    struct Unreadable: Error {}
    func existing() throws -> DeviceSeatKey? {
        try lock.withLock {
            if unreadable { throw Unreadable() }
            return held.map(Key.init(software:))
        }
    }
    func create() throws -> DeviceSeatKey {
        lock.withLock {
            let made = P256.Signing.PrivateKey()
            held = made
            created += 1
            return Key(software: made)
        }
    }
    func remove() { lock.withLock { held = nil } }
}

/// The seat service, reduced to the core's rules and an in-memory ledger.
actor StubSeatService: DeviceSeatServer {
    let leaseKey = Curve25519.Signing.PrivateKey()
    var licence: SeatLicence
    var profileId: String
    var seats: [SeatRecord] = []
    var nonces: Set<String> = []
    var now: Date
    var reachable = true
    /// Every request the phone sent, as the JSON it signed.
    var received: [(DeviceSeatLease.Action, Data)] = []
    /// Answer every nonce request with a stale one first, to exercise the retry.
    var staleNonceOnce = false
    /// Run once, while the next request is out (before its answer), to race the phone against itself.
    var whileOut: (@Sendable () async -> Void)?
    /// Answer the next request with this reply instead (a replayed or forged answer).
    var replayOnce: DeviceSeatLease.Reply?
    /// Plan QB: the company's directory, and the people whose tokens pass.
    var directory: CompanyDirectory?
    var people: [String: SignedInPerson] = [:]
    var joinReply: ((Data) -> OpenGlasses.CompanyJoinReply)?
    var joins: [Data] = []

    func set(directory: CompanyDirectory?, people: [String: SignedInPerson]) { self.directory = directory; self.people = people }
    func set(joinReply: @escaping @Sendable (Data) -> OpenGlasses.CompanyJoinReply) { self.joinReply = joinReply }

    private func signIn(_ token: String?) -> SeatSignIn {
        guard let token else { return .none }
        return people[token].map(SeatSignIn.checked) ?? .refused
    }

    func sendJoin(envelope: DeviceSeatLease.Envelope, origin: URL) async throws -> OpenGlasses.CompanyJoinReply {
        guard reachable else { throw URLError(.notConnectedToInternet) }
        guard nonces.remove(envelope.nonce) != nil else { return OpenGlasses.CompanyJoinReply(refusal: .badNonce) }
        let wire = SeatEnvelope(nonce: envelope.nonce, request: envelope.request, signature: envelope.signature)
        guard let body = Data(base64Encoded: envelope.request), (try? SeatWire.openJoin(wire)) != nil else {
            return OpenGlasses.CompanyJoinReply(refusal: .badRequest)
        }
        joins.append(body)
        return joinReply?(body) ?? OpenGlasses.CompanyJoinReply(refusal: .notConnected)
    }

    init(licence: SeatLicence, profileId: String, now: Date) {
        self.licence = licence
        self.profileId = profileId
        self.now = now
    }

    var leasePublicKey: String { leaseKey.publicKey.rawRepresentation.base64EncodedString() }
    func set(now: Date) { self.now = now }
    func set(reachable: Bool) { self.reachable = reachable }
    func set(licence: SeatLicence) { self.licence = licence }
    func set(staleNonceOnce: Bool) { self.staleNonceOnce = staleNonceOnce }
    func set(whileOut: (@Sendable () async -> Void)?) { self.whileOut = whileOut }
    func set(replayOnce: DeviceSeatLease.Reply?) { self.replayOnce = replayOnce }
    /// A lease the service's key signs, for any payload: what an old answer replayed looks like.
    func signedLease(_ payload: SeatLeasePayload) throws -> String { try SeatWire.lease(payload, signer: leaseKey.signature(for:)) }
    func free(all: Bool = true) { for i in seats.indices { seats[i].freedAt = now } }
    func occupy(_ count: Int) {
        for _ in 0..<count {
            let other = P256.Signing.PrivateKey().publicKey.x963Representation
            seats.append(SeatRecord(profileId: profileId, deviceKeyHash: SeatWire.deviceKeyHash(publicKeyX963: other),
                                    devicePublicKey: other.base64EncodedString(), enrolmentId: "other000",
                                    claimedAt: now, leaseNotAfter: now.addingTimeInterval(SeatWire.leaseLength),
                                    lastSeenAt: now, build: "660"))
        }
    }

    func nonce(origin: URL) async throws -> String {
        guard reachable else { throw URLError(.notConnectedToInternet) }
        let nonce = UUID().uuidString
        if staleNonceOnce { staleNonceOnce = false; return "stale-" + nonce }
        nonces.insert(nonce)
        return nonce
    }

    func send(_ action: DeviceSeatLease.Action, envelope: DeviceSeatLease.Envelope, origin: URL) async throws -> DeviceSeatLease.Reply {
        guard reachable else { throw URLError(.notConnectedToInternet) }
        guard nonces.remove(envelope.nonce) != nil else { return reply(.refuse(.badNonce)) }
        let wire = SeatEnvelope(nonce: envelope.nonce, request: envelope.request, signature: envelope.signature)
        guard let body = Data(base64Encoded: envelope.request), let coreAction = SeatWire.Action(rawValue: action.rawValue) else {
            return reply(.refuse(.badRequest))
        }
        received.append((action, body))
        if let replay = replayOnce {
            replayOnce = nil
            return replay
        }
        if let hook = whileOut {
            whileOut = nil
            await hook()
        }
        let decoder = SeatWire.decoder()
        switch coreAction {
        case .claim:
            guard let claim = try? decoder.decode(SeatClaimRequest.self, from: body),
                  let key = try? SeatWire.devicePublicKey(of: claim),
                  (try? SeatWire.openEnvelope(wire, action: .claim, publicKeyX963: key)) != nil else { return reply(.refuse(.badRequest)) }
            let claimed = SeatPolicy.claim(claim, signIn: signIn(claim.signIn), directory: directory,
                                           deviceKeyHash: SeatWire.deviceKeyHash(publicKeyX963: key),
                                           licence: licence, seats: seats, now: now)
            for hash in claimed.frees {
                for index in seats.indices where seats[index].deviceKeyHash == hash && seats[index].freedAt == nil { seats[index].freedAt = now }
            }
            return record(claimed.outcome)
        case .renew:
            guard let renew = try? decoder.decode(SeatRenewRequest.self, from: body),
                  let lease = try? SeatWire.openLease(renew.lease, publicKeys: [leaseKey.publicKey]) else { return reply(.refuse(.badRequest)) }
            guard let seat = seats.last(where: { $0.deviceKeyHash == lease.deviceKeyHash }),
                  let key = Data(base64Encoded: seat.devicePublicKey),
                  (try? SeatWire.openEnvelope(wire, action: .renew, publicKeyX963: key)) != nil else { return reply(.refuse(.freed)) }
            return record(SeatPolicy.renew(lease, signIn: signIn(renew.signIn), directory: directory, build: renew.build, profileId: profileId, licence: licence, seats: seats, now: now,
                                           vaults: renew.vaults, profileGeneration: renew.profileGeneration))
        case .release:
            guard let release = try? decoder.decode(SeatReleaseRequest.self, from: body),
                  let lease = try? SeatWire.openLease(release.lease, publicKeys: [leaseKey.publicKey]),
                  let index = seats.lastIndex(where: { $0.deviceKeyHash == lease.deviceKeyHash }),
                  let key = Data(base64Encoded: seats[index].devicePublicKey),
                  (try? SeatWire.openEnvelope(wire, action: .release, publicKeyX963: key)) != nil else { return reply(.refuse(.badRequest)) }
            seats[index].freedAt = now
            seats[index].freedBy = "phone"
            return DeviceSeatLease.Reply(lease: nil, refusal: nil, seats: nil)
        }
    }

    /// Plan NG: the team-learning actions, verified the way the service does — the lease opens, the
    /// seat it names signed this action over this nonce, and the request passes the core's checks.
    var learningRequests: [(SeatLearningWire.Action, Data)] = []
    var learningHeld: [String: SeatLearningCandidate] = [:]

    func sendLearning(_ action: OpenGlasses.SeatLearningWire.Action, envelope: DeviceSeatLease.Envelope,
                      origin: URL) async throws -> Data {
        guard reachable else { throw URLError(.notConnectedToInternet) }
        let encoder = SeatLearningWire.encoder(), decoder = SeatLearningWire.decoder()
        func refuse(_ code: SeatLearningRefusal) -> Data { (try? encoder.encode(SeatLearningCandidateReply(refusal: code))) ?? Data() }
        guard nonces.remove(envelope.nonce) != nil else { return refuse(.badNonce) }
        guard let coreAction = SeatLearningWire.Action(rawValue: action.rawValue),
              let body = Data(base64Encoded: envelope.request) else { return refuse(.badRequest) }
        struct LeaseOnly: Decodable { let lease: String }
        guard let leaseText = try? decoder.decode(LeaseOnly.self, from: body).lease,
              let lease = try? SeatWire.openLease(leaseText, publicKeys: [leaseKey.publicKey]),
              let seat = seats.last(where: { $0.deviceKeyHash == lease.deviceKeyHash && $0.freedAt == nil }),
              let key = Data(base64Encoded: seat.devicePublicKey) else { return refuse(.freed) }
        let wire = SeatEnvelope(nonce: envelope.nonce, request: envelope.request, signature: envelope.signature)
        guard (try? SeatWire.openLearningEnvelope(wire, action: coreAction, publicKeyX963: key)) != nil else { return refuse(.badRequest) }
        learningRequests.append((coreAction, body))
        switch coreAction {
        case .learningCandidate:
            guard let request = try? decoder.decode(SeatLearningCandidateRequest.self, from: body),
                  (try? SeatLearningCheck.check(request)) != nil,
                  request.candidate.seatID == lease.deviceKeyHash, request.candidate.profileId == profileId
            else { return refuse(.badRequest) }
            let kept = SeatLearningIntake.keep(request.candidate, held: learningHeld[request.candidate.candidateID])
            learningHeld[kept.candidateID] = kept
            let status = SeatLearningStatus(candidateID: kept.candidateID, revision: kept.revision, profileId: profileId,
                                            seatID: lease.deviceKeyHash, status: .received,
                                            issuedAt: Int64(now.timeIntervalSince1970))
            return try encoder.encode(SeatLearningCandidateReply(status: status))
        case .learningStatus:
            guard let request = try? decoder.decode(SeatLearningStatusRequest.self, from: body) else { return refuse(.badRequest) }
            let statuses = learningHeld.values.map {
                SeatLearningStatus(candidateID: $0.candidateID, revision: $0.revision, profileId: profileId,
                                   seatID: lease.deviceKeyHash, status: .received, issuedAt: Int64(now.timeIntervalSince1970))
            }
            return try encoder.encode(SeatLearningIntake.page(statuses, after: request.after))
        }
    }

    /// Plan NS: `/seats/supplier-token`, verified the way the service does — the lease opens, the
    /// seat it names signed this action over this nonce — then granted by the core's assignment rule.
    var supplierRequests: [Data] = []
    var supplierConnections: [SupplierConnectionRecord] = []

    func set(supplierConnections: [SupplierConnectionRecord]) { self.supplierConnections = supplierConnections }

    func sendSupplierToken(envelope: DeviceSeatLease.Envelope, origin: URL) async throws -> Data {
        guard reachable else { throw URLError(.notConnectedToInternet) }
        let encoder = SeatSupplierWire.encoder()
        func refuse(_ code: SeatSupplierTokenRefusal) -> Data { (try? encoder.encode(SeatSupplierTokenReply(refusal: code))) ?? Data() }
        guard nonces.remove(envelope.nonce) != nil else { return refuse(.badNonce) }
        guard let body = Data(base64Encoded: envelope.request),
              let request = try? SeatSupplierWire.decoder().decode(SeatSupplierTokenRequest.self, from: body),
              SeatSupplierTokenCheck.problem(request) == nil else { return refuse(.badRequest) }
        guard let lease = try? SeatWire.openLease(request.lease, publicKeys: [leaseKey.publicKey]),
              let seat = seats.last(where: { $0.deviceKeyHash == lease.deviceKeyHash && $0.freedAt == nil }),
              let key = Data(base64Encoded: seat.devicePublicKey),
              let keyObject = try? P256.Signing.PublicKey(x963Representation: key),
              let signature = Data(base64Encoded: envelope.signature),
              let ecdsa = try? P256.Signing.ECDSASignature(derRepresentation: signature),
              keyObject.isValidSignature(ecdsa, for: SeatSupplierWire.signedBytes(action: .supplierToken, nonce: envelope.nonce,
                                                                                  request: body))
        else { return refuse(.freed) }
        supplierRequests.append(body)
        switch SupplierTokenGrant.decide(supplierId: request.supplierId, connection: request.connection, profileId: profileId,
                                         connections: supplierConnections) {
        case .refuse(let code): return refuse(code)
        case .mint:
            return try encoder.encode(SeatSupplierTokenReply(accessToken: "ya29.fixture-token",
                                                             expiresAt: Int64(now.timeIntervalSince1970) + 3_600))
        }
    }

    private func record(_ outcome: SeatPolicy.Outcome) -> DeviceSeatLease.Reply {
        if case .grant(let seat, _) = outcome {
            if let index = seats.firstIndex(where: { $0.deviceKeyHash == seat.deviceKeyHash && $0.freedAt == nil }) {
                seats[index] = seat
            } else {
                seats.append(seat)
            }
        }
        return reply(outcome)
    }

    private func reply(_ outcome: SeatPolicy.Outcome) -> DeviceSeatLease.Reply {
        switch outcome {
        case .grant(_, let payload):
            return DeviceSeatLease.Reply(lease: try? SeatWire.lease(payload, signer: leaseKey.signature(for:)), refusal: nil, seats: nil)
        case .refuse(let code, let seats, let yours):
            return DeviceSeatLease.Reply(lease: nil, refusal: DeviceSeatLease.Refusal(rawValue: code.rawValue), seats: seats, yours: yours)
        }
    }
}

/// A clock and a record the `@Sendable` seams can share.
final class SeatWorld: @unchecked Sendable {
    private let lock = NSLock()
    private var storedRecord: DeviceSeatRecord?
    private var storedNow: Date
    private var storedCode: String?
    private var storedEnrolmentId: String?
    private var storedSignIn = CompanySignInService.SeatToken.none
    /// Plan QB: what a check-in is told about the signed-in person.
    var signIn: CompanySignInService.SeatToken {
        get { lock.withLock { storedSignIn } }
        set { lock.withLock { storedSignIn = newValue } }
    }
    init(now: Date) { storedNow = now }
    /// The organisation enrolment in force, as the gate reads it; nil falls back to the record's.
    var enrolmentId: String? {
        get { lock.withLock { storedEnrolmentId } }
        set { lock.withLock { storedEnrolmentId = newValue } }
    }
    var record: DeviceSeatRecord? {
        get { lock.withLock { storedRecord } }
        set { lock.withLock { storedRecord = newValue } }
    }
    var now: Date {
        get { lock.withLock { storedNow } }
        set { lock.withLock { storedNow = newValue } }
    }
    var code: String? {
        get { lock.withLock { storedCode } }
        set { lock.withLock { storedCode = newValue } }
    }
}

@MainActor
final class DeviceSeatTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let licenceKey = Curve25519.Signing.PrivateKey()
    private let enrolment = DeviceSeatEnrolment(profileId: "p-fixture", enrolmentId: "a1b2c3d4")
    private var world: SeatWorld!
    private var keys: EphemeralSeatKeyStore!
    private var server: StubSeatService!
    private var leaseKeys: [String] = []

    private var licenceKeyBase64: String { licenceKey.publicKey.rawRepresentation.base64EncodedString() }

    override func setUp() async throws {
        world = SeatWorld(now: t0)
        keys = EphemeralSeatKeyStore()
        world.code = try code()
        server = StubSeatService(licence: SeatLicence(licenseIDHash: SeatWire.licenseIDHash(code: world.code!), seats: 2,
                                                      seatCheck: true, expires: t0.addingTimeInterval(365 * 86_400)),
                                 profileId: enrolment.profileId, now: t0)
        leaseKeys = [await server.leasePublicKey]
    }

    private func code(seatCheck: Bool = true, seats: Int? = 2, expires: Date? = nil,
                      profile: String? = "https://licence.example.test/p/p-fixture") throws -> String {
        let payload = LicenseService.LicensePayload(feature: "field_assist", licensee: "Fixture Ltd", issued: t0,
                                                    expires: expires ?? t0.addingTimeInterval(365 * 86_400),
                                                    seats: seats, profile: profile, seatCheck: seatCheck ? true : nil)
        return try LicenseService.makeCode(payload: payload, privateKeyBase64: licenceKey.rawRepresentation.base64EncodedString())
    }

    private func service() -> DeviceSeatService { DeviceSeatService(seams: seatSeams()) }

    private func seatSeams() -> DeviceSeatService.Seams {
        var seams = DeviceSeatService.Seams()
        seams.server = server
        seams.keys = keys
        let world = world!
        seams.loadRecord = { world.record }
        seams.saveRecord = { world.record = $0 }
        seams.leaseKeys = leaseKeys
        seams.licenceKey = licenceKeyBase64
        seams.storedCode = { world.code }
        seams.build = { "660" }
        seams.now = { world.now }
        seams.entitlementChanged = {}
        seams.installedCompanyVaults = { [] }
        seams.appliedProfileGeneration = { nil }
        seams.signInToken = { world.signIn }
        seams.forgetSignIn = { world.signIn = .none }
        return seams
    }

    private func decision() -> FieldAssistEntitlementDecision {
        let world = world!, keys = keys!
        let provider = LiveFieldAssistEntitlementProvider(
            storePurchases: VerifiedStorePurchaseRecorder(), licensePublicKeyBase64: licenceKeyBase64,
            licenseCode: { world.code },
            seat: .init(record: { world.record }, deviceKeyHash: { keys.currentKeyHash() },
                        enrolmentId: { world.enrolmentId }, leaseKeys: leaseKeys, now: { world.now }))
        return FieldAssistEntitlementEvaluator.decide(provider.evidence(), now: world.now)
    }

    private func advance(days: Double) async {
        world.now = world.now.addingTimeInterval(days * 86_400)
        await server.set(now: world.now)
    }

    // MARK: - Codes without the claim

    func testALicenceWithoutSeatCheckGrantsWithNoLeaseExactlyAsToday() throws {
        world.code = try code(seatCheck: false)
        XCTAssertTrue(decision().isGranted)
        XCTAssertNil(world.record)
    }

    func testALicenceWithoutSeatCheckNeverCallsTheSeatService() async throws {
        world.code = try code(seatCheck: false)
        await service().checkIn(enrolment, force: true)
        let received = await server.received
        XCTAssertTrue(received.isEmpty)
        XCTAssertEqual(keys.created, 0, "no key is made for a licence that counts nothing")
    }

    // MARK: - Claiming

    func testASeatCheckedLicenceWithNoLeaseIsLockedUntilItChecksIn() {
        guard case .seatUnavailable(let hold)? = decision().denial else {
            return XCTFail("expected a seat hold, got \(decision())")
        }
        XCTAssertEqual(hold.kind, .checkIn)
        XCTAssertTrue(hold.message.contains("Fixture Ltd"))
        XCTAssertTrue(FieldAssistCapability.capabilities(for: provider().evidence(), now: world.now).isEmpty,
                      "no capability is granted on a held licence")
    }

    private func provider() -> LiveFieldAssistEntitlementProvider {
        let world = world!, keys = keys!
        return LiveFieldAssistEntitlementProvider(
            storePurchases: VerifiedStorePurchaseRecorder(), licensePublicKeyBase64: licenceKeyBase64,
            licenseCode: { world.code },
            seat: .init(record: { world.record }, deviceKeyHash: { keys.currentKeyHash() },
                        enrolmentId: { world.enrolmentId }, leaseKeys: leaseKeys, now: { world.now }))
    }

    func testClaimingOnEnrolmentUnlocksTheLicence() async {
        await service().checkIn(enrolment, force: true)
        XCTAssertTrue(decision().isGranted)
        let lease = try? XCTUnwrap(world.record?.lease.flatMap { DeviceSeatLease.open($0, keys: leaseKeys) })
        XCTAssertEqual(lease?.enrolmentId, enrolment.enrolmentId)
        XCTAssertEqual(lease?.notAfter, t0.addingTimeInterval(30 * 86_400))
        XCTAssertEqual(lease?.deviceKeyHash, keys.currentKeyHash())
        XCTAssertEqual(world.record?.origin, "https://licence.example.test")
    }

    func testTheClaimCarriesNoFieldBeyondTheFourListed() async throws {
        await service().checkIn(enrolment, force: true)
        let received = await server.received
        let claim = try XCTUnwrap(received.first { $0.0 == .claim }?.1)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: claim) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["profileId", "enrolmentId", "devicePublicKey", "build"])
        XCTAssertEqual(object["build"] as? String, "660")
        XCTAssertEqual(object["profileId"] as? String, enrolment.profileId)
    }

    func testAFullLicenceSaysAllSeatsAreInUse() async {
        await server.occupy(2)
        await service().checkIn(enrolment, force: true)
        guard case .seatUnavailable(let hold)? = decision().denial else { return XCTFail("expected a seat hold") }
        XCTAssertEqual(hold.message, "All 2 seats for Fixture Ltd are in use. Ask your administrator to free one.")
        XCTAssertEqual(FieldAssistEntitlementStatus.make(decision: decision(), now: world.now), .seatUnavailable(hold))
    }

    func testAStaleNonceIsAskedForAgain() async {
        await server.set(staleNonceOnce: true)
        await service().checkIn(enrolment, force: true)
        XCTAssertTrue(decision().isGranted)
    }

    // MARK: - The lease, offline

    func testALeaseNamingAnotherPhonesKeyFails() async {
        await service().checkIn(enrolment, force: true)
        XCTAssertTrue(decision().isGranted)
        keys.remove()
        _ = try? keys.create()   // the record copied to a phone with a different key
        XCTAssertFalse(decision().isGranted)
    }

    func testALeasePastNotAfterPlusGraceFails() async {
        await service().checkIn(enrolment, force: true)
        await server.set(reachable: false)
        world.now = t0.addingTimeInterval(44 * 86_400 - 60)
        XCTAssertTrue(decision().isGranted, "inside the grace a phone out of signal keeps working")
        world.now = t0.addingTimeInterval(44 * 86_400)
        guard case .seatUnavailable(let hold)? = decision().denial else { return XCTFail("expected a seat hold") }
        XCTAssertEqual(hold.kind, .checkIn)
    }

    func testALeaseSignedByAnotherKeyOrUnderAnotherDomainFails() async throws {
        let stranger = Curve25519.Signing.PrivateKey()
        let payload = SeatLeasePayload(deviceKeyHash: try keys.create().publicKeyX963.sha256Hex, enrolmentId: enrolment.enrolmentId,
                                       issued: t0, licenseIDHash: SeatWire.licenseIDHash(code: world.code!),
                                       notAfter: t0.addingTimeInterval(30 * 86_400))
        var record = DeviceSeatRecord(enrolmentId: enrolment.enrolmentId, profileId: enrolment.profileId)
        record.lease = try SeatWire.lease(payload, signer: stranger.signature(for:))
        world.record = record
        XCTAssertFalse(decision().isGranted, "signed by a key the app does not embed")
        // The right key, but a licence-code signature (no domain): not a lease.
        let leaseKey = await server.leaseKey
        record.lease = try IssuanceWire.sign(SeatWire.encoder().encode(payload), signer: leaseKey.signature(for:))
        world.record = record
        XCTAssertFalse(decision().isGranted)
        record.lease = try SeatWire.lease(payload, signer: leaseKey.signature(for:))
        world.record = record
        XCTAssertTrue(decision().isGranted, "the same payload under the seat domain and key")
    }

    func testWindingTheClockBackDoesNotStretchALease() async {
        await service().checkIn(enrolment, force: true)
        world.now = t0.addingTimeInterval(10 * 86_400)
        await service().checkIn(enrolment)   // records the high-water mark
        world.now = t0.addingTimeInterval(-5 * 86_400)
        XCTAssertFalse(decision().isGranted)
    }

    func testAnExpiredSeatCheckedLicenceReadsAsExpiredNotAsASeat() throws {
        let expiry = t0.addingTimeInterval(86_400)
        world.code = try code(expires: expiry)
        world.now = t0.addingTimeInterval(2 * 86_400)
        XCTAssertEqual(decision().denial, .expired(expiry))
    }

    // MARK: - Renewal

    func testRenewalExtendsNotAfter() async {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        await advance(days: 2)
        await seats.checkIn(enrolment)
        let lease = world.record?.lease.flatMap { DeviceSeatLease.open($0, keys: leaseKeys) }
        XCTAssertEqual(lease?.notAfter, t0.addingTimeInterval(32 * 86_400))
        let received = await server.received
        XCTAssertEqual(received.map(\.0), [.claim, .renew])
    }

    /// Plan LR P2: the renewal names the company vaults installed on the phone, by id and version,
    /// and the service keeps them on the seat for the fleet view. The claim carries none.
    func testTheRenewalReportsTheInstalledCompanyVaults() async throws {
        var seams = seatSeams()
        seams.installedCompanyVaults = { [.init(vaultId: "lennox", version: "4")] }
        let seats = DeviceSeatService(seams: seams)
        await seats.checkIn(enrolment, force: true)
        await advance(days: 2)
        await seats.checkIn(enrolment)
        let received = await server.received
        let claim = try XCTUnwrap(JSONSerialization.jsonObject(with: received[0].1) as? [String: Any])
        XCTAssertNil(claim["vaults"])
        let renew = try SeatWire.decoder().decode(SeatRenewRequest.self, from: received[1].1)
        XCTAssertEqual(renew.vaults, [SeatInstalledVault(vaultId: "lennox", version: "4")])
        let held = await server.seats
        XCTAssertEqual(SeatPolicy.fleetVersions(held, profileId: enrolment.profileId, now: world.now), ["lennox": ["4": 1]])
    }

    /// Plan ND P4 (decision 14): the renewal names the highest settings version the phone has
    /// applied, and the service keeps it on the seat for "7 of 9 phones on version 13". The claim
    /// carries none, and a later renewal without one keeps what the seat last reported.
    func testTheRenewalReportsTheAppliedSettingsVersion() async throws {
        var seams = seatSeams()
        var applied: Int? = 13
        seams.appliedProfileGeneration = { applied }
        let seats = DeviceSeatService(seams: seams)
        await seats.checkIn(enrolment, force: true)
        await advance(days: 2)
        await seats.checkIn(enrolment)
        let received = await server.received
        let claim = try XCTUnwrap(JSONSerialization.jsonObject(with: received[0].1) as? [String: Any])
        XCTAssertNil(claim["profileGeneration"])
        let renew = try SeatWire.decoder().decode(SeatRenewRequest.self, from: received[1].1)
        XCTAssertEqual(renew.profileGeneration, 13)
        var fleet = SeatPolicy.fleetGenerations(await server.seats, profileId: enrolment.profileId, now: world.now)
        XCTAssertEqual(fleet, .init(held: 1, byGeneration: [13: 1]))
        XCTAssertEqual(fleet.onOrAfter(13), 1)
        XCTAssertEqual(fleet.onOrAfter(14), 0)

        applied = nil
        await advance(days: 2)
        await seats.checkIn(enrolment)
        let later = await server.received
        let third = try XCTUnwrap(JSONSerialization.jsonObject(with: later[2].1) as? [String: Any])
        XCTAssertNil(third["profileGeneration"])
        fleet = SeatPolicy.fleetGenerations(await server.seats, profileId: enrolment.profileId, now: world.now)
        XCTAssertEqual(fleet.byGeneration, [13: 1], "a renewal without a version keeps the seat's last one")
    }

    func testARenewalWithNoCompanyVaultsIsTheBytesItWas() async throws {
        var seams = seatSeams()
        seams.installedCompanyVaults = { [] }
        let seats = DeviceSeatService(seams: seams)
        await seats.checkIn(enrolment, force: true)
        await advance(days: 2)
        await seats.checkIn(enrolment)
        let received = await server.received
        let renew = try XCTUnwrap(JSONSerialization.jsonObject(with: received[1].1) as? [String: Any])
        XCTAssertEqual(Set(renew.keys), ["build", "lease"])
    }

    func testALiveLeaseIsRenewedAtMostOnceADay() async {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        await advance(days: 0.5)
        await seats.checkIn(enrolment)
        let received = await server.received
        XCTAssertEqual(received.count, 1)
    }

    func testARefusalNeverTakesAwayALiveLease() async {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        await server.free()
        await server.occupy(2)
        await advance(days: 2)
        await seats.checkIn(enrolment)
        XCTAssertTrue(decision().isGranted, "freed, and no room to claim again: the lease it holds still runs")
        XCTAssertEqual(world.record?.refusal, .full)
        let received = await server.received
        XCTAssertEqual(received.map(\.0), [.claim, .renew, .claim])
        await advance(days: 43)
        guard case .seatUnavailable(let hold)? = decision().denial else { return XCTFail("expected a seat hold") }
        XCTAssertEqual(hold.kind, .full(seats: 2))
    }

    /// The paid full-term code arrives in the profile, replacing the code the lease names.
    private func replaceCode(noting seats: DeviceSeatService?) async throws {
        let old = try XCTUnwrap(world.code)
        seats?.noteLicenceReplaced(previousCode: old, enrolment: enrolment)
        world.code = try code(expires: t0.addingTimeInterval(400 * 86_400))
        await server.set(licence: SeatLicence(licenseIDHash: SeatWire.licenseIDHash(code: world.code!), seats: 2,
                                              seatCheck: true, expires: t0.addingTimeInterval(400 * 86_400)))
    }

    // Review follow-up 2026-11-10: a renewal or a seat increase must not lock the phone until its
    // next check-in. The lease for the replaced code stays honoured until a new lease replaces it.
    func testANewLicenceCodeIsRenewedOntoTheSameSeat() async throws {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        try await replaceCode(noting: seats)
        XCTAssertTrue(decision().isGranted, "the lease for the replaced code still runs")
        XCTAssertNotNil(world.record?.previousLicenseIDHash)
        await advance(days: 0.01)
        await seats.checkIn(enrolment)   // not yet a day, but the lease is for the old code: retried
        XCTAssertTrue(decision().isGranted)
        let lease = world.record?.lease.flatMap { DeviceSeatLease.open($0, keys: leaseKeys) }
        XCTAssertEqual(lease?.licenseIDHash, SeatWire.licenseIDHash(code: world.code!), "renewed onto the new code")
        XCTAssertNil(world.record?.previousLicenseIDHash, "the bridge ends with the new lease")
        let held = await server.seats.filter { $0.freedAt == nil }.count
        XCTAssertEqual(held, 1, "renewed onto the seat it had, not a second one")
    }

    func testACodeReplacedOutsideARenewalOfThisEnrolmentStillWaitsForACheckIn() async throws {
        await service().checkIn(enrolment, force: true)
        try await replaceCode(noting: nil)
        XCTAssertFalse(decision().isGranted, "only the profile's own renewal bridges the old lease")
    }

    func testACodeReplacedWhileTheSeatServiceIsDownRunsToTheLeasesOwnEnd() async throws {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        try await replaceCode(noting: seats)
        await server.set(reachable: false)
        await advance(days: 10)
        await seats.checkIn(enrolment, force: true)
        XCTAssertTrue(decision().isGranted, "no answer, and the old code's lease still runs")
        world.now = t0.addingTimeInterval(44 * 86_400 - 60)
        XCTAssertTrue(decision().isGranted, "to the end of its own grace")
        world.now = t0.addingTimeInterval(44 * 86_400)
        guard case .seatUnavailable(let hold)? = decision().denial else { return XCTFail("expected a seat hold") }
        XCTAssertEqual(hold.kind, .checkIn, "and not a second longer: nothing was extended")
    }

    func testTheBridgeIsNeverNotedForAnUnrelatedCodeOrAnotherEnrolment() async throws {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        // An unrelated code named as the one replaced: the lease does not name it, nothing is noted.
        seats.noteLicenceReplaced(previousCode: try code(seats: 9), enrolment: enrolment)
        XCTAssertNil(world.record?.previousLicenseIDHash)
        // Another enrolment's renewal: not this record.
        seats.noteLicenceReplaced(previousCode: try XCTUnwrap(world.code),
                                  enrolment: DeviceSeatEnrolment(profileId: enrolment.profileId, enrolmentId: "e5f6a7b8"))
        XCTAssertNil(world.record?.previousLicenseIDHash)
        try await replaceCode(noting: nil)
        XCTAssertFalse(decision().isGranted, "a lease for an unrelated code is refused")
    }

    func testTheBridgeStillNeedsThisEnrolmentAndThisPhonesKey() async throws {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        try await replaceCode(noting: seats)
        world.enrolmentId = enrolment.enrolmentId
        XCTAssertTrue(decision().isGranted)
        world.enrolmentId = "e5f6a7b8"
        XCTAssertFalse(decision().isGranted, "a lease for another enrolment is refused")
        world.enrolmentId = enrolment.enrolmentId
        keys.remove()
        _ = try keys.create()
        XCTAssertFalse(decision().isGranted, "and one naming another phone's key")
    }

    func testARecordWrittenBeforeTheBridgeStillReads() throws {
        let json = #"{"enrolmentId":"a1b2c3d4","profileId":"p-fixture","lease":"x.y","clockHighWater":"2027-01-15T08:00:00Z"}"#
        let record = try LicenseService.decoder.decode(DeviceSeatRecord.self, from: Data(json.utf8))
        XCTAssertEqual(record.enrolmentId, "a1b2c3d4")
        XCTAssertNil(record.previousLicenseIDHash)
    }

    func testTheGateChecksTheEnrolmentInForceNotTheRecordAgainstItself() async {
        await service().checkIn(enrolment, force: true)
        world.enrolmentId = enrolment.enrolmentId
        XCTAssertTrue(decision().isGranted)
        world.enrolmentId = "e5f6a7b8"
        XCTAssertFalse(decision().isGranted, "the phone re-enrolled; the lease is for the enrolment it left")
        world.enrolmentId = nil
        XCTAssertTrue(decision().isGranted, "no enrolment record readable: the seat record's own, as before")
    }

    // MARK: - The clock mark (review follow-up 2026-11-10)

    func testAnOlderLeaseReplayedWithTheClockWoundBackNeverLowersTheMark() async throws {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        await advance(days: 10)
        await seats.checkIn(enrolment)   // renewed: the stored lease was issued at t0 + 10 days
        let mark = try XCTUnwrap(world.record?.clockHighWater)
        XCTAssertEqual(mark, t0.addingTimeInterval(10 * 86_400))
        // An answer from day one, replayed, with the phone's clock wound back to fit inside it.
        let old = SeatLeasePayload(deviceKeyHash: try XCTUnwrap(keys.currentKeyHash()), enrolmentId: enrolment.enrolmentId,
                                   issued: t0.addingTimeInterval(86_400), licenseIDHash: SeatWire.licenseIDHash(code: world.code!),
                                   notAfter: t0.addingTimeInterval(31 * 86_400))
        let replayed = try await server.signedLease(old)
        await server.set(replayOnce: DeviceSeatLease.Reply(lease: replayed, refusal: nil, seats: nil))
        world.now = t0.addingTimeInterval(2 * 86_400)
        await seats.checkIn(enrolment, force: true)
        XCTAssertEqual(world.record?.clockHighWater, mark, "a lease no newer than the stored one keeps the mark")
        XCTAssertFalse(decision().isGranted, "the wound-back clock is still caught")
        // The replay was not stored, so a second one — newer than the first, older than the lease
        // held — cannot walk the mark down a step at a time.
        let held = try XCTUnwrap(world.record?.lease)
        let later = SeatLeasePayload(deviceKeyHash: try XCTUnwrap(keys.currentKeyHash()), enrolmentId: enrolment.enrolmentId,
                                     issued: t0.addingTimeInterval(5 * 86_400), licenseIDHash: SeatWire.licenseIDHash(code: world.code!),
                                     notAfter: t0.addingTimeInterval(35 * 86_400))
        await server.set(replayOnce: DeviceSeatLease.Reply(lease: try await server.signedLease(later), refusal: nil, seats: nil))
        world.now = t0.addingTimeInterval(6 * 86_400)
        await seats.checkIn(enrolment, force: true)
        XCTAssertEqual(world.record?.lease, held, "an older lease never replaces the one held")
        XCTAssertEqual(world.record?.clockHighWater, mark)
        XCTAssertFalse(decision().isGranted)
    }

    func testANewerLeaseCorrectsAMarkAClockSetAheadRaised() async {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        await advance(days: 2)
        world.now = t0.addingTimeInterval(12 * 86_400)   // the phone's clock jumps ten days ahead
        await seats.checkIn(enrolment, force: true)       // renewed at the service's own time
        XCTAssertEqual(world.record?.clockHighWater, t0.addingTimeInterval(2 * 86_400))
        world.now = t0.addingTimeInterval(2 * 86_400 + 3_600)   // corrected
        XCTAssertTrue(decision().isGranted)
    }

    // MARK: - A release while a renewal is out (review follow-up 2026-11-10)

    func testAFreedRenewalDoesNotReclaimAfterTheReleaseThatHappenedWhileItWasOut() async throws {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        await advance(days: 2)
        await server.free()   // the administrator freed it: the renewal will be told .freed
        await server.set(whileOut: { await MainActor.run { _ = seats.release() } })
        await seats.checkIn(enrolment)
        for _ in 0..<20 { await Task.yield() }
        let claims = await server.received.filter { $0.0 == .claim }.count
        XCTAssertEqual(claims, 1, "the phone let the seat go; no claim undoes that")
        XCTAssertNil(world.record)
    }

    // MARK: - Release

    func testRemovalSendsAReleaseAndForgetsTheKey() async throws {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        let task = try XCTUnwrap(seats.release())
        await task.value
        XCTAssertNil(world.record)
        XCTAssertNil(try keys.existing())
        let received = await server.received
        XCTAssertEqual(received.last?.0, .release)
        let freed = await server.seats.first?.freedAt
        XCTAssertNotNil(freed)
    }

    // MARK: - Races and failures (review findings)

    func testAReleaseWhileACheckInIsOutIsNotUndoneByItsAnswer() async throws {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        await advance(days: 2)
        await server.set(whileOut: { await MainActor.run { _ = seats.release() } })
        await seats.checkIn(enrolment)
        XCTAssertNil(world.record, "the renewal's answer arrived after the release, and is dropped")
        XCTAssertNil(try keys.existing())
    }

    func testAForcedClaimAskedForWhileOneIsOutStillRuns() async throws {
        let seats = service()
        let other = DeviceSeatEnrolment(profileId: enrolment.profileId, enrolmentId: "e5f6a7b8")
        await server.set(whileOut: { await seats.checkIn(other, force: true) })
        await seats.checkIn(enrolment, force: true)
        let claims = await server.received.filter { $0.0 == .claim }.compactMap {
            (try? JSONSerialization.jsonObject(with: $0.1) as? [String: Any])?["enrolmentId"] as? String
        }
        XCTAssertEqual(claims, ["a1b2c3d4", "e5f6a7b8"], "the second, asked for mid-flight, ran after the first")
        XCTAssertEqual(world.record?.enrolmentId, "e5f6a7b8")
    }

    func testAnUnreadableKeychainNeverReplacesTheSeatKey() async throws {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        let original = try XCTUnwrap(keys.currentKeyHash())
        keys.unreadable = true
        await advance(days: 2)
        await seats.checkIn(enrolment, force: true)
        keys.unreadable = false
        XCTAssertEqual(keys.created, 1)
        XCTAssertEqual(keys.currentKeyHash(), original)
        let received = await server.received
        XCTAssertEqual(received.count, 1, "nothing is sent without the key")
    }

    func testAPhoneWhoseClockRanAheadRecoversOnItsNextLease() async {
        let seats = service()
        world.now = t0.addingTimeInterval(10 * 86_400)   // the phone's clock, ten days ahead of the service's
        await seats.checkIn(enrolment, force: true)
        world.now = t0.addingTimeInterval(3_600)         // corrected
        XCTAssertTrue(decision().isGranted, "the lease the service signed at its own time is the high-water mark")
    }

    func testAMoveWaitsForItsReleaseBeforeClaimingOnAFullLicence() async throws {
        await server.set(licence: SeatLicence(licenseIDHash: SeatWire.licenseIDHash(code: world.code!), seats: 1,
                                              seatCheck: true, expires: t0.addingTimeInterval(365 * 86_400)))
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        seats.release()
        await seats.checkIn(DeviceSeatEnrolment(profileId: enrolment.profileId, enrolmentId: "e5f6a7b8"), force: true)
        XCTAssertTrue(decision().isGranted, "the release reached the service first, so the one seat was free")
    }

    // MARK: - Contract with the licence core

    func testTheAppsLeaseReaderAndRequestBytesMatchTheCore() throws {
        XCTAssertEqual(DeviceSeatLease.leaseDomain, SeatWire.leaseDomain)
        XCTAssertEqual(DeviceSeatLease.requestDomain, SeatWire.requestDomain)
        XCTAssertEqual(DeviceSeatLease.graceDays, SeatWire.graceDays)
        XCTAssertEqual(DeviceSeatLease.noncePath, SeatWire.noncePath)
        for action in DeviceSeatLease.Action.allCases {
            XCTAssertEqual(action.path, SeatWire.Action(rawValue: action.rawValue)?.path)
            XCTAssertEqual(DeviceSeatLease.signedBytes(action: action, nonce: "n", request: Data("{}".utf8)),
                           SeatWire.signedBytes(action: SeatWire.Action(rawValue: action.rawValue)!, nonce: "n", request: Data("{}".utf8)))
        }
        let app = DeviceSeatLease.ClaimRequest(build: "660", devicePublicKey: "k", enrolmentId: "e", profileId: "p")
        let core = SeatClaimRequest(build: "660", devicePublicKey: "k", enrolmentId: "e", profileId: "p")
        XCTAssertEqual(try DeviceSeatLease.encode(app), try SeatWire.encoder().encode(core))
        let signedApp = DeviceSeatLease.ClaimRequest(build: "660", devicePublicKey: "k", enrolmentId: "e", profileId: "p", signIn: "a.b.c", replaceMine: true)
        let signedCore = SeatClaimRequest(build: "660", devicePublicKey: "k", enrolmentId: "e", profileId: "p", signIn: "a.b.c", replaceMine: true)
        XCTAssertEqual(try DeviceSeatLease.encode(signedApp), try SeatWire.encoder().encode(signedCore))
        XCTAssertEqual(try DeviceSeatLease.encode(DeviceSeatLease.renewRequest(build: "660", lease: "l", vaults: [], signIn: "a.b.c")),
                       try SeatWire.encoder().encode(SeatRenewRequest(build: "660", lease: "l", signIn: "a.b.c")))
        XCTAssertEqual(DeviceSeatLease.signedInLease, TimeInterval(SeatWire.signedInLeaseDays * 86_400))
        let key = Curve25519.Signing.PrivateKey()
        let payload = SeatLeasePayload(deviceKeyHash: "d", enrolmentId: "e", issued: t0, licenseIDHash: "l", notAfter: t0)
        let lease = try SeatWire.lease(payload, signer: key.signature(for:))
        let opened = try XCTUnwrap(DeviceSeatLease.open(lease, keys: [key.publicKey.rawRepresentation.base64EncodedString()]))
        XCTAssertEqual(opened.notAfter, payload.notAfter)
        XCTAssertEqual(opened.deviceKeyHash, payload.deviceKeyHash)
        XCTAssertEqual(DeviceSeatLease.deviceKeyHash(publicKeyX963: Data([1, 2, 3])), SeatWire.deviceKeyHash(publicKeyX963: Data([1, 2, 3])))
        XCTAssertEqual(LiveFieldAssistEntitlementProvider.licenseIDHash(for: "abc"), SeatWire.licenseIDHash(code: "abc"))
        for refusal in ["full", "freed", "licenceLapsed", "notSeatChecked", "unknownProfile", "badNonce", "badRequest",
                        "signInRequired", "signInRefused"] {
            XCTAssertNotNil(DeviceSeatLease.Refusal(rawValue: refusal))
            XCTAssertNotNil(SeatRefusalCode(rawValue: refusal))
        }
    }

    func testTheProductionLeaseKeyIsAValidKeyAndNotTheLicenceOrProfileKey() throws {
        for key in DeviceSeatLease.productionPublicKeys {
            XCTAssertNotNil(try? Curve25519.Signing.PublicKey(rawRepresentation: try XCTUnwrap(Data(base64Encoded: key))))
            XCTAssertNotEqual(key, LicenseService.productionPublicKeyBase64)
            XCTAssertFalse(ProfileVerification.productionKeys.values.contains(key))
        }
    }

    func testTheSeatServiceIsTheOriginOfTheSignedProfileAddress() {
        XCTAssertEqual(DeviceSeatLease.seatOrigin(profileAddress: "https://licence.example.test/p/p-1")?.absoluteString,
                       "https://licence.example.test")
        XCTAssertNil(DeviceSeatLease.seatOrigin(profileAddress: "http://licence.example.test/p/p-1"))
        XCTAssertNil(DeviceSeatLease.seatOrigin(profileAddress: "https://user:pw@licence.example.test/p"))
        XCTAssertNil(DeviceSeatLease.seatOrigin(profileAddress: "https://licence.example.test:8443/p"))
        XCTAssertNil(DeviceSeatLease.seatOrigin(profileAddress: nil))
    }

    // MARK: - Treated exactly like a lapse

    func testAHeldLicenceLocksFieldAssistAndTeamFeaturesWithTheSeatMessage() {
        guard case .seatUnavailable(let hold)? = decision().denial else { return XCTFail("expected a seat hold") }
        let check = FieldAssistCapabilityCheck.resolve(.ownVaults, capabilities: [], decision: decision())
        XCTAssertEqual(CustomVaultGateState.resolve(check), .seatUnavailable(hold))
        XCTAssertEqual(CustomVaultGateState.resolve(check).explanation, hold.message)
    }

    // MARK: - Signed in with a work account (Plan QB)

    private static let directoryId = "11111111-2222-3333-4444-555555555555"
    private func person(_ letter: String = "a") -> SignedInPerson {
        SignedInPerson(directoryId: Self.directoryId, objectId: String(repeating: letter, count: 8) + "-bbbb-cccc-dddd-eeeeeeeeeeee",
                       isGuest: false, name: "Sam Field", workEmail: "sam@fixture.invalid")
    }
    private func connect(_ mode: CompanySignInMode = .allowed, people: [String: SignedInPerson]) async {
        await server.set(directory: CompanyDirectory(directoryId: Self.directoryId, connectedAt: t0, connectedBy: "fixture", mode: mode, allowsGuests: false),
                         people: people)
    }

    func testASignedInPhoneHoldsAShorterLeaseAndRenewsItWithAFreshToken() async throws {
        await connect(people: ["one": person(), "two": person()])
        world.signIn = .token("one")
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        XCTAssertTrue(decision().isGranted)
        XCTAssertTrue(seats.holdsSeatInPersonsName)
        let first = try XCTUnwrap(world.record?.lease.flatMap { DeviceSeatLease.open($0, keys: leaseKeys) })
        XCTAssertEqual(first.notAfter, t0.addingTimeInterval(7 * 86_400))
        await advance(days: 1)
        world.signIn = .token("two")
        await seats.checkIn(enrolment)
        let received = await server.received
        let renewal = try XCTUnwrap(received.last)
        XCTAssertEqual(renewal.0, .renew)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: renewal.1) as? [String: Any])?["signIn"] as? String, "two")
        XCTAssertEqual(world.record?.lease.flatMap { DeviceSeatLease.open($0, keys: leaseKeys) }?.notAfter, t0.addingTimeInterval(8 * 86_400))
    }

    func testSomeoneWhoseAccountIsClosedKeepsWorkingUntilTheLeaseEndsThenIsAskedToSignIn() async {
        await connect(people: ["one": person()])
        world.signIn = .token("one")
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        await advance(days: 2)
        world.signIn = .none
        await seats.checkIn(enrolment)
        XCTAssertTrue(decision().isGranted)
        XCTAssertEqual(seats.personalAction, .signIn(until: t0.addingTimeInterval(21 * 86_400)))
        await advance(days: 19)
        guard case .seatUnavailable(let hold)? = decision().denial else { return XCTFail("expected a seat hold") }
        XCTAssertEqual(hold.kind, .signIn)
        XCTAssertEqual(seats.personalAction, .signIn(until: nil))
    }

    func testWhenMicrosoftCannotBeAskedNothingIsSentAndNothingIsSaid() async {
        await connect(people: ["one": person()])
        world.signIn = .token("one")
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        let sent = await server.received.count
        await advance(days: 2)
        world.signIn = .unavailable
        await seats.checkIn(enrolment)
        let after = await server.received.count
        XCTAssertEqual(after, sent)
        XCTAssertNil(world.record?.refusal)
        XCTAssertNil(seats.personalAction)
    }

    func testAPersonMovesTheirSeatFromTheirOtherPhoneOnlyWhenTheyAsk() async throws {
        await connect(people: ["one": person()])
        world.signIn = .token("one")
        await service().checkIn(enrolment, force: true)
        await server.occupy(1)
        // Their new phone.
        world.record = nil
        keys.remove()
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        guard case .seatUnavailable(let hold)? = decision().denial else { return XCTFail("expected a seat hold") }
        XCTAssertTrue(hold.canMoveSeat)
        XCTAssertTrue(hold.message.contains("your other phone"))
        XCTAssertEqual(seats.personalAction, .moveSeat)
        await seats.checkIn(enrolment, force: true, replaceMine: true)
        XCTAssertTrue(decision().isGranted)
        XCTAssertNil(seats.personalAction)
    }

    func testLeavingForgetsTheSignIn() async {
        world.signIn = .token("one")
        await service().checkIn(enrolment, force: true)
        await service().release()?.value
        XCTAssertEqual(world.signIn, .none)
    }

    func testJoiningOpensOnlyWhatWasSealedToThisRequest() async throws {
        let secret = Data(repeating: 7, count: 32).base64EncodedString()
        await server.set(joinReply: { body in
            guard let request = try? OpenGlasses.CompanyJoinWire.decoder().decode(OpenGlasses.CompanyJoinRequest.self, from: body),
                  let key = Data(base64Encoded: request.sealingKey) else { return OpenGlasses.CompanyJoinReply(refusal: .badRequest) }
            let grant = OpenGlasses.CompanyJoinGrant(licenceCode: "code-" + request.signIn, companySecret: secret)
            return OpenGlasses.CompanyJoinReply(sealed: try? OpenGlasses.CompanyJoinWire.seal(grant, to: key))
        })
        await server.set(staleNonceOnce: true)
        let origin = try XCTUnwrap(URL(string: "https://licence.example.test"))
        let joined = await service().join(token: "one", company: nil, origin: origin)
        XCTAssertEqual(joined, .joined(OpenGlasses.CompanyJoinGrant(licenceCode: "code-one", companySecret: secret)))
        XCTAssertNil(world.record, "joining takes no seat")
        let stranger = try OpenGlasses.CompanyJoinWire.seal(OpenGlasses.CompanyJoinGrant(licenceCode: "x", companySecret: nil),
                                                            to: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation)
        await server.set(joinReply: { _ in OpenGlasses.CompanyJoinReply(sealed: stranger) })
        let other = await service().join(token: "one", company: nil, origin: origin)
        XCTAssertEqual(other, .unreachable)
        await server.set(joinReply: { _ in OpenGlasses.CompanyJoinReply(refusal: .notConnected) })
        let refused = await service().join(token: "one", company: nil, origin: origin)
        XCTAssertEqual(refused, .refused(.notConnected))
    }

    // MARK: - Team learnings over the seat (Plan NG)

    private func learningCandidate(revision: Int = 1) -> LearningCandidate {
        LearningCandidate(id: String(repeating: "c", count: 32), revision: revision, sessionId: "session-1", jobReference: "J-7",
                          taskId: nil, vaultId: "fixture-crew-units", equipment: nil, spokenModel: "QXRT 990",
                          finding: "The harness at the plug, not the switch.", symptom: nil, fix: nil,
                          evidence: .init(readings: 1), author: "Fixture Technician",
                          createdAt: t0, redactions: [])
    }

    private func sendLearning(_ seats: DeviceSeatService, _ candidate: LearningCandidate) async -> DeviceSeatService.LearningExchange {
        await seats.learningExchange(.learningCandidate) { lease, seatID, profileId in
            try? OpenGlasses.SeatLearningWire.encoder().encode(OpenGlasses.SeatLearningCandidateRequest(
                lease: lease, candidate: LearningPortalOutbox.wire(candidate, profileId: profileId, seatID: seatID)))
        }
    }

    func testALearningIsSignedByTheSeatAndCarriesOnlyTheContractsFields() async throws {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        guard case .reply(let data) = await sendLearning(seats, learningCandidate()) else { return XCTFail("expected a reply") }
        let reply = try SeatLearningWire.decoder().decode(SeatLearningCandidateReply.self, from: data)
        XCTAssertEqual(reply.status?.status, .received)
        XCTAssertEqual(reply.status?.seatID, keys.currentKeyHash(), "the seat id is the lease's device key hash")
        let sent = await server.learningRequests
        XCTAssertEqual(sent.map(\.0), [.learningCandidate])
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: sent[0].1) as? [String: Any])
        XCTAssertEqual(Set(request.keys), ["lease", "candidate"])
        let candidate = try XCTUnwrap(request["candidate"] as? [String: Any])
        XCTAssertEqual(Set(candidate.keys), ["version", "kind", "candidateID", "revision", "withdrawn", "profileId", "seatID",
                                             "jobSessionID", "jobNumber", "createdAt", "author", "vaultID", "spokenModel",
                                             "finding", "evidence", "redactions"],
                       "the contract's fields and no other: no photo, reading value, customer, site or transcript")
        XCTAssertNotEqual(candidate["jobSessionID"] as? String, "session-1", "the job session id is hashed")
        // A duplicate revision is the same received; a status fetch then answers for this seat only.
        guard case .reply(let again) = await sendLearning(seats, learningCandidate()) else { return XCTFail("expected a reply") }
        XCTAssertEqual(try SeatLearningWire.decoder().decode(SeatLearningCandidateReply.self, from: again).status?.revision, 1)
        let held = await server.learningHeld
        XCTAssertEqual(held.count, 1)
        let fetched = await seats.learningExchange(.learningStatus) { lease, _, _ in
            try? OpenGlasses.SeatLearningWire.encoder().encode(OpenGlasses.SeatLearningStatusRequest(lease: lease))
        }
        guard case .reply(let page) = fetched else { return XCTFail("expected a page") }
        XCTAssertEqual(try SeatLearningWire.decoder().decode(SeatLearningStatusReply.self, from: page).statuses?.count, 1)
    }

    func testWithoutALiveLeaseNoLearningIsSent() async throws {
        let seats = service()
        let outcome = await sendLearning(seats, learningCandidate())
        XCTAssertEqual(outcome, .noSeat, "no claim yet: no seat to sign with")
        XCTAssertEqual(keys.created, 0, "a learning never makes a seat key")
        await seats.checkIn(enrolment, force: true)
        await advance(days: 45)
        let lapsed = await sendLearning(seats, learningCandidate())
        XCTAssertEqual(lapsed, .noSeat, "a lease past its grace signs nothing")
        let sent = await server.learningRequests
        XCTAssertTrue(sent.isEmpty)
    }

    func testAStaleNonceIsAskedForOnceMoreForALearning() async throws {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        await server.set(staleNonceOnce: true)
        guard case .reply(let data) = await sendLearning(seats, learningCandidate()) else { return XCTFail("expected a reply") }
        XCTAssertEqual(try SeatLearningWire.decoder().decode(SeatLearningCandidateReply.self, from: data).status?.status, .received)
    }

    /// Plan NG: the new egress is its own route — the technician's words beside the seat's
    /// identifier — riding the seat client's transport, refused under Medical Local Only, and
    /// declared in the manifest.
    func testTheTeamLearningRouteDisclosesUserContentLinkedToTheSeat() {
        XCTAssertEqual(NetworkRoute.teamLearningPortal.dataClasses, [.transcript, .deviceIdentifier])
        XCTAssertEqual(NetworkRoute.teamLearningPortal.transportDelegatedTo, .licenceSeatLease)
        XCTAssertEqual(NetworkRoute.teamLearningPortal.endpointClass, .firstPartyCloud)
        XCTAssertTrue(NetworkRoute.teamLearningPortal.medicalPolicy.blocksLocalOnly)
        XCTAssertTrue(NetworkRouteRegistry.requiredPrivacyManifestTypes.contains("NSPrivacyCollectedDataTypeOtherUserContent"))
        XCTAssertEqual(NetworkRoute.licenceSeatLease.dataClasses,
                       [.deviceIdentifier, .credential, .workName, .workEmail, .workAccountID],
                       "the seat check itself still sends only its identifiers, and who signed in (Plan QB)")
    }

    /// A device identifier, and for a person who joined with their work account (Plan QB) the token
    /// that names them. Nothing else.
    func testTheNetworkRouteDisclosesTheDeviceIdentifierAndTheSignedInPerson() {
        XCTAssertEqual(NetworkRoute.licenceSeatLease.dataClasses,
                       [.deviceIdentifier, .credential, .workName, .workEmail, .workAccountID])
        XCTAssertEqual(NetworkRoute.licenceSeatLease.owningTypes, ["DeviceSeatHTTPClient"])
        XCTAssertTrue(NetworkRouteRegistry.requiredPrivacyManifestTypes.contains("NSPrivacyCollectedDataTypeDeviceID"))
    }

    // MARK: - Supplier tokens over the seat (Plan NS)

    func testASupplierTokenIsAskedForUnderTheSeatAndOnlyForAnAssignedSupplier() async throws {
        let seats = service()
        guard case .noSeat = await seats.supplierTokenExchange(supplierId: "northside") else {
            return XCTFail("no claim yet: no seat to sign with")
        }
        await seats.checkIn(enrolment, force: true)
        await server.set(supplierConnections: [
            SupplierConnectionRecord(supplierId: "northside", access: .serviceAccount, assignedProfileIds: [enrolment.profileId],
                                     source: .keyFile(keyId: "key-a1b2", clientEmail: "stock@fixture.invalid")),
        ])
        guard case .reply(let data) = await seats.supplierTokenExchange(supplierId: "northside") else {
            return XCTFail("expected a reply")
        }
        let reply = try SeatSupplierWire.decoder().decode(SeatSupplierTokenReply.self, from: data)
        XCTAssertEqual(reply.accessToken, "ya29.fixture-token")
        let sent = await server.supplierRequests
        XCTAssertEqual(sent.count, 1)
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: sent[0]) as? [String: Any])
        XCTAssertEqual(Set(request.keys), ["lease", "supplierId"], "the lease and the supplier's id, and nothing else")

        guard case .reply(let refused) = await seats.supplierTokenExchange(supplierId: "southside") else {
            return XCTFail("expected a reply")
        }
        XCTAssertEqual(try SeatSupplierWire.decoder().decode(SeatSupplierTokenReply.self, from: refused).refusal, .notAssigned)
    }

    func testAStaleNonceIsAskedForOnceMoreForASupplierToken() async throws {
        let seats = service()
        await seats.checkIn(enrolment, force: true)
        await server.set(supplierConnections: [
            SupplierConnectionRecord(supplierId: "northside", access: .serviceAccount, assignedProfileIds: [enrolment.profileId],
                                     source: .keyFile(keyId: "k", clientEmail: "stock@fixture.invalid")),
        ])
        await server.set(staleNonceOnce: true)
        guard case .reply(let data) = await seats.supplierTokenExchange(supplierId: "northside") else {
            return XCTFail("expected a reply")
        }
        XCTAssertNotNil(try SeatSupplierWire.decoder().decode(SeatSupplierTokenReply.self, from: data).accessToken)
    }

    func testTheSupplierTokenRouteRidesTheSeatTransport() {
        XCTAssertEqual(NetworkRoute.supplierSheetToken.dataClasses, [.deviceIdentifier])
        XCTAssertEqual(NetworkRoute.supplierSheetToken.transportDelegatedTo, .licenceSeatLease)
        XCTAssertEqual(NetworkRoute.supplierSheetToken.endpointClass, .firstPartyCloud)
        XCTAssertTrue(NetworkRoute.supplierSheetToken.medicalPolicy.blocksLocalOnly)
    }
}

/// Plan JS P2 — enrolment claims, removal releases, through `OrgProfileManager`'s seams.
@MainActor
final class OrgProfileSeatSeamTests: XCTestCase {
    private let key = Curve25519.Signing.PrivateKey()
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private var stored: OrgEnrolmentRecord?
    private var licence: String?
    private var events: [String] = []
    private var licenceEvents: [String] = []
    private var fetched: Data?

    private func manager() -> OrgProfileManager {
        var seams = OrgProfileManager.Seams()
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        seams.verificationKeys = ["k": publicKey]
        seams.licenceKey = publicKey
        let fixed = now
        seams.now = { fixed }
        seams.resolvableVaultIds = { [] }
        seams.loadRecord = { [unowned self] in self.stored }
        seams.saveRecord = { [unowned self] in self.stored = $0 }
        seams.readSetting = { _ in nil }
        seams.writeSetting = { _, _ in }
        seams.activateLicence = { [unowned self] in self.licenceEvents.append("activate"); self.licence = $0 }
        seams.fetch = { [unowned self] _ in
            guard let data = self.fetched else { throw URLError(.notConnectedToInternet) }
            return data
        }
        seams.noteLicenceReplaced = { [unowned self] previous, enrolment in
            self.licenceEvents.append("replaced \(previous == self.licence) \(enrolment.enrolmentId)")
        }
        seams.storedLicenceCode = { [unowned self] in self.licence }
        seams.clearLicence = { [unowned self] in self.events.append("clearLicence"); self.licence = nil }
        seams.installEnvelope = { _, _ in }
        seams.clearEnvelope = {}
        seams.newEnrolmentId = { "enrol123" }
        seams.withholdLicence = { _ in }
        seams.seatCheckIn = { [unowned self] enrolment, force in
            self.events.append("checkIn \(enrolment.profileId) \(enrolment.enrolmentId) \(force)")
        }
        seams.releaseSeat = { [unowned self] in self.events.append("release") }
        return OrgProfileManager(seams: seams)
    }

    func testEnrolmentClaimsAtOnceAndRemovalReleasesBeforeTheLicenceIsCleared() async throws {
        let payload = LicenseService.LicensePayload(feature: "field_assist", licensee: "Fixture Ltd", issued: now,
                                                    expires: now.addingTimeInterval(365 * 86_400), seats: 2,
                                                    profile: "https://licence.example.test/p/fixture", seatCheck: true)
        let code = try LicenseService.makeCode(payload: payload, privateKeyBase64: key.rawRepresentation.base64EncodedString())
        let profile = ConfigProfile(keyId: "k", profileId: "fixture", organizationName: "Fixture Ltd",
                                    issued: now, leaseDays: 60, licenceCode: code, settings: [:])
        let document = try ProfileVerification.makeDocument(profile, privateKeyBase64: key.rawRepresentation.base64EncodedString())
        let manager = manager()
        let review = try manager.review(document: document, source: .link).get()
        try manager.apply(review).get()
        for _ in 0..<20 where events.isEmpty { await Task.yield() }
        XCTAssertEqual(events, ["checkIn fixture enrol123 true"])
        try manager.remove().get()
        XCTAssertEqual(events.suffix(2), ["release", "clearLicence"])
    }

    private func seatCheckedCode(days: Double) throws -> String {
        let payload = LicenseService.LicensePayload(feature: "field_assist", licensee: "Fixture Ltd", issued: now,
                                                    expires: now.addingTimeInterval(days * 86_400), seats: 2,
                                                    profile: "https://licence.example.test/p/fixture", seatCheck: true)
        return try LicenseService.makeCode(payload: payload, privateKeyBase64: key.rawRepresentation.base64EncodedString())
    }

    private func document(code: String) throws -> String {
        let profile = ConfigProfile(keyId: "k", profileId: "fixture", organizationName: "Fixture Ltd",
                                    issued: now, leaseDays: 60, licenceCode: code, settings: [:])
        return try ProfileVerification.makeDocument(profile, privateKeyBase64: key.rawRepresentation.base64EncodedString())
    }

    // Review follow-up 2026-11-10: the seat check learns which code the lease was for before the
    // renewal replaces it, so the phone is not locked until its next check-in.
    func testARenewalThatReplacesTheCodeTellsTheSeatCheckFirst() async throws {
        let manager = manager()
        let review = try manager.review(document: try document(code: try seatCheckedCode(days: 30)), source: .link,
                                        sourceURL: URL(string: "https://licence.example.test/p/fixture")).get()
        try manager.apply(review).get()
        licenceEvents = []
        fetched = Data(try document(code: try seatCheckedCode(days: 400)).utf8)
        await manager.renewIfDue(force: true)
        XCTAssertEqual(licenceEvents, ["replaced true enrol123", "activate"])

        licenceEvents = []
        await manager.renewIfDue(force: true)   // the same code again: nothing replaced
        XCTAssertEqual(licenceEvents, [])
    }
}

private extension Data {
    var sha256Hex: String { DeviceSeatLease.deviceKeyHash(publicKeyX963: self) }
}
