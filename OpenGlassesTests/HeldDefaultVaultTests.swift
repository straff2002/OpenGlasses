import CryptoKit
import XCTest
@testable import OpenGlasses

/// Plan NN §4 — a company default that names a vault not yet on the phone: held, written once when
/// the vault arrives, and never over a choice the person made while it was awaited. In-memory
/// seams and an invented company; `JobVaults` reads the same state, so each case also checks what a
/// new job would do.
@MainActor
final class HeldDefaultVaultTests: XCTestCase {

    private let key = SettingKey.fieldAssistDefaultVaultId
    private let keyName = SettingKey.fieldAssistDefaultVaultId.rawValue
    private let url = URL(string: "https://licence.fixture.example/p/northbridge")!

    private var signingKey: Curve25519.Signing.PrivateKey!
    private var now = Date()
    private var stored: OrgEnrolmentRecord?
    private var settings: [SettingKey: ProfileValue] = [:]
    /// The imported and company vaults on the phone; the built-in ones are always there.
    private var installed: [String] = []
    private var listing: CompanyVaultListing = .unknown(problem: nil)
    private var served: String?
    private var fetches = 0
    private var packOutcome: OrgPackInstaller.Outcome = .failed("offline")
    private var fallback: KeptFallbackVault.State? = .notKept
    private var choiceIsLocked = false
    private var enrolments = 0

    override func setUp() {
        super.setUp()
        signingKey = Curve25519.Signing.PrivateKey()
        now = Date(timeIntervalSince1970: 1_790_000_000)
        stored = nil
        settings = [:]
        installed = []
        listing = .unknown(problem: nil)
        served = nil
        fetches = 0
        packOutcome = .failed("offline")
        fallback = .notKept
        choiceIsLocked = false
        enrolments = 0
    }

    private func makeManager() -> OrgProfileManager {
        var seams = OrgProfileManager.Seams()
        seams.verificationKeys = ["k": signingKey.publicKey.rawRepresentation.base64EncodedString()]
        seams.now = { [unowned self] in self.now }
        seams.resolvableVaultIds = { [unowned self] in Set(self.installed + ["refrigeration", "electrical"]) }
        seams.loadRecord = { [unowned self] in self.stored }
        seams.saveRecord = { [unowned self] in self.stored = $0 }
        seams.readSetting = { [unowned self] in self.settings[$0] }
        seams.writeSetting = { [unowned self] in self.settings[$0] = $1 }
        seams.activateLicence = { _ in }
        seams.storedLicenceCode = { nil }
        seams.clearLicence = {}
        seams.installEnvelope = { _, _ in }
        seams.clearEnvelope = {}
        seams.newEnrolmentId = { [unowned self] in self.enrolments += 1; return "enrol-\(self.enrolments)" }
        seams.fetch = { [unowned self] _ in
            self.fetches += 1
            guard let served = self.served else { throw URLError(.notConnectedToInternet) }
            return Data(served.utf8)
        }
        seams.activeJobId = { nil }
        seams.withholdLicence = { _ in }
        seams.installPack = { [unowned self] _ in
            if case .installed(let id) = self.packOutcome { self.installed.append(id) }
            return self.packOutcome
        }
        seams.companyVaultListing = { [unowned self] _ in self.listing }
        seams.forgetAdminCard = {}
        seams.loadModels = { [] }
        seams.saveModels = { _ in true }
        seams.activeModelId = { "" }
        return OrgProfileManager(seams: seams)
    }

    /// What a new job would do, over the same settings and enrolment.
    private func jobVaults(_ manager: OrgProfileManager) -> JobVaults {
        var seams = JobVaults.Seams()
        seams.manifests = { [unowned self] in
            (["refrigeration", "electrical"] + self.installed).map { .init(id: $0, name: $0, version: "1", files: []) }
        }
        seams.isUnlocked = { _ in true }
        seams.source = { ["refrigeration", "electrical"].contains($0) ? .builtIn : .company }
        seams.storedChoice = { [unowned self] in
            if case .string(let id)? = self.settings[self.key] { return id }
            return nil
        }
        seams.storeChoice = { [unowned self] in self.settings[self.key] = .string($0) }
        seams.manager = { manager }
        seams.licence = { .none }
        seams.hasPersonalPurchase = { false }
        seams.choiceIsLocked = { [unowned self] in self.choiceIsLocked }
        seams.loadFallback = { [unowned self] in self.fallback }
        seams.saveFallback = { [unowned self] in self.fallback = $0 }
        seams.fieldAssistOn = { true }
        seams.loadReferenceVaults = { ["refrigeration", "electrical"] }
        seams.saveReferenceVaults = { _ in }
        return JobVaults(seams: seams)
    }

    private func document(_ vault: String?, generation: Int = 1, pack: String? = nil, listsVaults: Bool = true,
                          disposition: ProfileDisposition = .default, value: ProfileValue? = nil) throws -> String {
        var entries: [String: RawSetting] = ["refrigerationUnits": RawSetting(.string("kPa,C,kg"), .default)]
        if let value = value ?? vault.map({ .string($0) }) { entries[keyName] = RawSetting(value, disposition) }
        let profile = ConfigProfile(
            keyId: "k", profileId: "northbridge", organizationName: "Northbridge", issued: now, leaseDays: 365,
            vaultPack: pack.map { ConfigProfile.VaultPackReference(packId: $0) },
            companyVaults: listsVaults ? .init(catalog: "https://licence.fixture.example/c/vaults.json",
                                               generation: generation, minAppBuild: nil) : nil,
            profileGeneration: generation, settings: entries)
        return try ProfileVerification.makeDocument(
            profile, privateKeyBase64: signingKey.rawRepresentation.base64EncodedString())
    }

    private func enrol(_ manager: OrgProfileManager, _ text: String) throws {
        try manager.apply(try manager.review(document: text, source: .link, sourceURL: url).get()).get()
    }

    private func renew(_ manager: OrgProfileManager, _ text: String) async {
        served = text
        now = now.addingTimeInterval(2 * 86_400)
        await manager.renewIfDue(force: true)
    }

    /// The company's vault arrives, as the pass records it: no renewal is involved.
    private func arrive(_ id: String, _ manager: OrgProfileManager) throws {
        installed.append(id)
        var state = CompanyVaultState()
        state.vaults[id] = .init(packId: "pack." + id, name: id, version: "1", updatedAt: now)
        manager.saveCompanyVaults(state, enrolmentId: try XCTUnwrap(manager.record?.enrolmentId))
    }

    // MARK: - First setup

    func testTheDefaultIsInForceAsSoonAsItsVaultLandsWithNoRenewal() throws {
        let manager = makeManager()
        let vaults = jobVaults(manager)
        let review = try manager.review(document: try document("plant_a"), source: .link, sourceURL: url).get()
        XCTAssertEqual(review.result.startingValues[key], .string("plant_a"), "the company's list is expected to bring it")
        XCTAssertTrue(review.dropLines.isEmpty)
        try manager.apply(review).get()
        XCTAssertNil(settings[key], "never pointed at a vault that isn't here")
        XCTAssertEqual(settings[.refrigerationUnits], .string("kPa,C,kg"), "everything else is written now")
        XCTAssertEqual(vaults.decision().selection, .waiting("plant_a"))

        try arrive("plant_a", manager)
        XCTAssertEqual(settings[key], .string("plant_a"))
        XCTAssertEqual(vaults.decision().selection, .use("plant_a"))
        XCTAssertEqual(fetches, 0, "no renewal was needed")
        XCTAssertNil(stored?.heldDefaultVault)
        XCTAssertTrue(stored?.wroteStartingKeys.contains(keyName) == true)
        XCTAssertEqual(stored?.lastWrittenStartingValues?[keyName], .string("plant_a"), "so a later renewal follows")
        XCTAssertNil(stored?.priorStartingValues[keyName])
    }

    func testAnotherVaultOnThePhoneNeverStandsInForIt() throws {
        installed = ["plant_b"]
        let manager = makeManager()
        try enrol(manager, try document("plant_a"))
        XCTAssertEqual(jobVaults(manager).decision().selection, .waiting("plant_a"))
        XCTAssertNil(settings[key])
    }

    func testItReplacesAChoiceMadeBeforeEnrolmentAndRemovalPutsThatBack() throws {
        settings[key] = .string("electrical")
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document("plant_a"))
        XCTAssertEqual(settings[key], .string("electrical"))
        XCTAssertEqual(vaults.decision().selection, .waiting("plant_a"))

        try arrive("plant_a", manager)
        XCTAssertEqual(settings[key], .string("plant_a"))
        XCTAssertEqual(stored?.priorStartingValues[keyName], .string("electrical"))
        try manager.remove().get()
        XCTAssertEqual(settings[key], .string("electrical"))
    }

    func testAChoiceMadeWhileWaitingIsThePersonsAndTheCompanysIsOffered() async throws {
        installed = ["plant_b"]
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document("plant_a"))
        XCTAssertTrue(vaults.choose("plant_b"))
        XCTAssertEqual(vaults.decision().selection, .use("plant_b"))

        try arrive("plant_a", manager)
        XCTAssertEqual(settings[key], .string("plant_b"))
        XCTAssertNil(stored?.heldDefaultVault)
        XCTAssertEqual(manager.keptChoices, [.init(key: key, personsValue: .string("plant_b"), companyValue: .string("plant_a"))])
        await renew(manager, try document("plant_a", generation: 2))
        XCTAssertEqual(settings[key], .string("plant_b"), "nor does the next renewal")
        manager.useCompanyDefault(key)
        XCTAssertEqual(vaults.decision().selection, .use("plant_a"))
    }

    /// Choosing the vault that was already stored is still a choice, which its value can't show.
    func testChoosingTheSameVaultAgainWhileWaitingCounts() throws {
        settings[key] = .string("electrical")
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document("plant_a"))
        XCTAssertTrue(vaults.choose("electrical"))
        XCTAssertEqual(vaults.decision().selection, .use("electrical"))
        try arrive("plant_a", manager)
        XCTAssertEqual(settings[key], .string("electrical"))
    }

    func testTheOrganisationsLockRefusesAnotherChoiceWhileWaiting() throws {
        installed = ["plant_b"]
        choiceIsLocked = true
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document("plant_a"))
        XCTAssertFalse(vaults.choose("plant_b"))
        XCTAssertNil(settings[key])
        XCTAssertFalse(vaults.decision().allows("plant_b"))
        XCTAssertEqual(stored?.heldDefaultVault?.personChose, false)
    }

    func testAnEntryThatIsntATextDefaultHoldsNothing() throws {
        for text in [try document(nil, disposition: .ceiling, value: .string("plant_a")),
                     try document(nil, value: .bool(true)), try document(nil, value: .string(""))] {
            stored = nil
            let manager = makeManager()
            try enrol(manager, text)
            XCTAssertNil(stored?.heldDefaultVault)
            XCTAssertNil(manager.companyDefaultVaultId)
        }
    }

    // MARK: - Renewal

    func testARenewalThatNamesANewVaultHoldsItAndFollows() async throws {
        installed = ["plant_a"]
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document("plant_a"))
        XCTAssertEqual(settings[key], .string("plant_a"))

        await renew(manager, try document("plant_b", generation: 2))
        XCTAssertEqual(settings[key], .string("plant_a"), "still stored until the new one lands")
        XCTAssertEqual(vaults.decision().selection, .waiting("plant_b"), "and no new job starts in it")
        let before = fetches
        try arrive("plant_b", manager)
        XCTAssertEqual(settings[key], .string("plant_b"))
        XCTAssertEqual(stored?.lastWrittenStartingValues?[keyName], .string("plant_b"))
        XCTAssertEqual(fetches, before)
        XCTAssertEqual(vaults.decision().selection, .use("plant_b"))
    }

    func testARenewalNeverWaitsOverThePersonsOwnChoice() async throws {
        installed = ["plant_a"]
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document("plant_a"))
        XCTAssertTrue(vaults.choose("plant_a"), "already the company's")
        settings[key] = .string("electrical")
        await renew(manager, try document("plant_b", generation: 2))
        XCTAssertEqual(vaults.decision().selection, .use("electrical"))
        try arrive("plant_b", manager)
        XCTAssertEqual(settings[key], .string("electrical"))
        XCTAssertNil(stored?.heldDefaultVault)
    }

    /// The old default, chosen again while the new one is awaited, reads the same as one nobody
    /// touched. It must not be taken back when the new vault lands, nor at any renewal after.
    func testTheOldDefaultChosenAgainWhileWaitingStaysChosen() async throws {
        installed = ["plant_a"]
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document("plant_a"))
        await renew(manager, try document("plant_b", generation: 2))
        XCTAssertTrue(vaults.choose("plant_a"))
        XCTAssertEqual(vaults.decision().selection, .use("plant_a"))
        try arrive("plant_b", manager)
        XCTAssertEqual(settings[key], .string("plant_a"))
        await renew(manager, try document("plant_b", generation: 3))
        XCTAssertEqual(settings[key], .string("plant_a"))
        installed.append("plant_c")
        await renew(manager, try document("plant_c", generation: 4))
        XCTAssertEqual(settings[key], .string("plant_a"))
    }

    /// The exit rule the whole design rests on.
    func testADefaultTheAppWorkedOutIsNeverAPersonsChoice() async throws {
        installed = ["plant_a"]
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document(nil))
        XCTAssertEqual(vaults.decision().selection, .use("plant_a"))
        XCTAssertTrue(vaults.decision().isWorkedOut)
        XCTAssertEqual(try vaults.vaultToStartOn(), "plant_a")
        _ = vaults.toolSummary()
        XCTAssertNil(settings[key], "using it stored nothing")

        installed.append("plant_b")
        XCTAssertEqual(vaults.decision().selection, .choose(["plant_a", "plant_b"]))
        await renew(manager, try document("plant_b", generation: 2))
        XCTAssertEqual(settings[key], .string("plant_b"), "so the company's default still applies")
        XCTAssertTrue(manager.keptChoices.isEmpty)
    }

    func testAnotherVaultNamedBeforeTheFirstArrivesIsStillTheFirstDefault() async throws {
        settings[key] = .string("electrical")
        installed = ["plant_b"]
        let manager = makeManager()
        try enrol(manager, try document("plant_a"))
        await renew(manager, try document("plant_b", generation: 2))
        XCTAssertEqual(settings[key], .string("plant_b"), "the choice was made before enrolment")
        XCTAssertEqual(stored?.priorStartingValues[keyName], .string("electrical"))
        XCTAssertNil(stored?.heldDefaultVault)
    }

    // MARK: - Clearing

    func testTheHoldEndsWhenTheProfileStopsNamingAVault() async throws {
        installed = ["plant_b"]
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document("plant_a"))
        await renew(manager, try document(nil, generation: 2))
        XCTAssertNil(stored?.heldDefaultVault)
        XCTAssertEqual(vaults.decision().selection, .use("plant_b"))
        try arrive("plant_a", manager)
        XCTAssertNil(settings[key])
    }

    func testAVaultTheCompanyStopsListingIsSaidAndAnotherCanBeChosen() throws {
        installed = ["plant_b"]
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document("plant_a"))
        listing = .listed(name: "Plant A", status: "Installing.")
        XCTAssertEqual(vaults.decision().selection, .waiting("plant_a"))
        XCTAssertEqual(vaults.message(for: .waiting("plant_a")),
                       "Your company's vault, Plant A, isn't on this phone yet. Installing.")
        listing = .notListed
        XCTAssertEqual(vaults.decision().selection, .unavailable("plant_a", .notExpected))
        XCTAssertTrue(vaults.choose("plant_b"))
        XCTAssertEqual(vaults.decision().selection, .use("plant_b"))
    }

    func testWaitingGivesItsReason() throws {
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document("plant_a"))
        listing = .unknown(problem: "The list couldn't be reached.")
        XCTAssertEqual(vaults.message(for: vaults.decision().selection),
                       "Your company's vault isn't on this phone yet. The list couldn't be reached.")
    }

    func testAVaultNothingWillBringIsNeverWaitedFor() throws {
        let manager = makeManager()
        let vaults = jobVaults(manager)
        let review = try manager.review(document: try document("plant_a", listsVaults: false), source: .link).get()
        XCTAssertFalse(review.dropLines.isEmpty, "the review still says no vault has that id")
        try manager.apply(review).get()
        XCTAssertEqual(vaults.decision().selection, .unavailable("plant_a", .notExpected))
        // A partner adds it by hand, and the default applies at once.
        installed.append("plant_a")
        vaults.vaultsDidChange()
        XCTAssertEqual(settings[key], .string("plant_a"))
    }

    func testLeavingDropsTheHoldAndReEnrollingStartsAgain() throws {
        settings[key] = .string("electrical")
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document("plant_a"))
        try manager.remove().get()
        XCTAssertNil(stored)
        XCTAssertEqual(settings[key], .string("electrical"))
        XCTAssertEqual(vaults.decision().phone, .solo)
        XCTAssertEqual(vaults.decision().selection, .use("electrical"))
        installed.append("plant_a")
        vaults.vaultsDidChange()
        XCTAssertEqual(settings[key], .string("electrical"), "nothing is held after leaving")

        installed = []
        XCTAssertTrue(vaults.choose("refrigeration"))
        try enrol(manager, try document("plant_a"))
        XCTAssertEqual(manager.record?.enrolmentId, "enrol-2")
        XCTAssertEqual(vaults.decision().selection, .waiting("plant_a"), "a choice made between the two is replaced")
        try arrive("plant_a", manager)
        XCTAssertEqual(settings[key], .string("plant_a"))
        XCTAssertEqual(stored?.priorStartingValues[keyName], .string("refrigeration"))
    }

    func testARevokedEnrolmentHasEndedAndHoldsNothing() async throws {
        let manager = makeManager()
        try enrol(manager, try document("plant_a"))
        let revocation = try ProfileVerification.makeDocument(
            ProfileRevocation(keyId: "k", profileId: "northbridge", issued: now),
            privateKeyBase64: signingKey.rawRepresentation.base64EncodedString())
        await renew(manager, revocation)
        XCTAssertFalse(manager.hasEnrolment)
        XCTAssertNil(stored?.heldDefaultVault)
        XCTAssertNil(manager.heldDefaultTakingPriority)
    }

    // MARK: - Restart

    func testTheHoldSurvivesARestartAndTheDefaultLandsAtLaunch() throws {
        settings[key] = .string("electrical")
        try enrol(makeManager(), try document("plant_a"))
        // Through storage, as a real restart would.
        let data = try ProfileVerification.encoder.encode(try XCTUnwrap(stored))
        stored = try ProfileVerification.decoder.decode(OrgEnrolmentRecord.self, from: data)

        let waiting = makeManager()
        waiting.loadAtLaunch()
        XCTAssertEqual(jobVaults(waiting).decision().selection, .waiting("plant_a"))
        XCTAssertEqual(settings[key], .string("electrical"))

        installed.append("plant_a")
        let landed = makeManager()
        landed.loadAtLaunch()
        XCTAssertEqual(settings[key], .string("plant_a"))
        XCTAssertEqual(stored?.priorStartingValues[keyName], .string("electrical"))
        XCTAssertEqual(jobVaults(landed).decision().selection, .use("plant_a"))
    }

    func testAChoiceMadeWhileWaitingSurvivesARestart() throws {
        settings[key] = .string("electrical")
        let manager = makeManager()
        try enrol(manager, try document("plant_a"))
        XCTAssertTrue(jobVaults(manager).choose("electrical"))
        let restarted = makeManager()
        restarted.loadAtLaunch()
        XCTAssertEqual(jobVaults(restarted).decision().selection, .use("electrical"))
        installed.append("plant_a")
        restarted.applyHeldDefaultVault()
        XCTAssertEqual(settings[key], .string("electrical"))
    }

    /// Updating a phone whose company default an older build dropped because its vault wasn't here.
    func testADefaultAnOlderBuildDroppedIsPickedUpAtLaunch() throws {
        try enrol(makeManager(), try document("plant_a"))
        stored?.heldDefaultVault = nil
        let waiting = makeManager()
        waiting.loadAtLaunch()
        XCTAssertEqual(jobVaults(waiting).decision().selection, .waiting("plant_a"))

        stored?.heldDefaultVault = nil
        settings[key] = .string("electrical")
        let chosen = makeManager()
        chosen.loadAtLaunch()
        installed = ["plant_a"]
        chosen.applyHeldDefaultVault()
        XCTAssertEqual(settings[key], .string("electrical"), "what is stored may be a choice made since")
    }

    /// Writing the default must not stop a record from before `lastWritten` migrating whole.
    func testLandingOnAnOlderRecordKeepsItsOtherDefaultsFollowing() async throws {
        try enrol(makeManager(), try document("plant_a"))
        stored?.lastWrittenStartingValues = nil
        let manager = makeManager()
        manager.loadAtLaunch()
        try arrive("plant_a", manager)
        XCTAssertEqual(stored?.lastWrittenStartingValues?["refrigerationUnits"], .string("kPa,C,kg"))
        XCTAssertEqual(stored?.lastWrittenStartingValues?[keyName], .string("plant_a"))
    }

    // MARK: - Packs share the hold

    func testAPacksVaultAndAnUpdatedPhonesOldHoldLandTheSameWay() async throws {
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document("plant_a", pack: "plant_pack", listsVaults: false))
        await manager.completePendingPack()
        XCTAssertEqual(vaults.decision().selection, .waiting("plant_a"))
        XCTAssertEqual(vaults.message(for: .waiting("plant_a")), "Your company's vault isn't on this phone yet. offline")

        // A record an older build left: the default held beside the Field Assist switch.
        stored?.heldDefaultVault = nil
        stored?.heldStartingValues = [keyName: .string("plant_a"), "fieldAssistEnabled": .bool(true)]
        let updated = makeManager()
        updated.loadAtLaunch()
        XCTAssertEqual(stored?.heldDefaultVault?.vaultId, "plant_a")
        XCTAssertEqual(stored?.heldStartingValues, ["fieldAssistEnabled": .bool(true)])
        packOutcome = .installed(vaultId: "plant_a")
        await updated.completePendingPack()
        XCTAssertEqual(settings[key], .string("plant_a"))
        XCTAssertEqual(settings[.fieldAssistEnabled], .bool(true))
        XCTAssertNil(stored?.heldDefaultVault)
    }

    func testAPackThatBringsAnotherVaultLeavesNothingWaiting() async throws {
        let manager = makeManager()
        let vaults = jobVaults(manager)
        try enrol(manager, try document("plant_a", pack: "plant_pack", listsVaults: false))
        packOutcome = .installed(vaultId: "plant_b")
        await manager.completePendingPack()
        XCTAssertNil(settings[key])
        XCTAssertEqual(vaults.decision().selection, .unavailable("plant_a", .notExpected))
        XCTAssertTrue(vaults.choose("plant_b"))
    }

    // MARK: - The kept fallback and a company

    func testTheKeptFallbackNeverCountsAsAChoiceInACompany() async throws {
        fallback = .kept
        let manager = makeManager()
        let vaults = jobVaults(manager)
        XCTAssertEqual(vaults.decision().selection, .use("refrigeration"))
        XCTAssertNil(settings[key])

        try enrol(manager, try document(nil))
        XCTAssertEqual(vaults.decision().selection, .none)
        installed = ["plant_a"]
        await renew(manager, try document("plant_a", generation: 2))
        XCTAssertEqual(settings[key], .string("plant_a"), "the company's default applies as if nothing was stored")
        XCTAssertNil(stored?.priorStartingValues[keyName])
        XCTAssertEqual(fallback, .kept)
        try manager.remove().get()
        XCTAssertEqual(vaults.decision().selection, .use("refrigeration"))
    }

    func testChoosingAnotherVaultEndsTheKeptFallback() {
        fallback = .kept
        let vaults = jobVaults(makeManager())
        XCTAssertTrue(vaults.choose("refrigeration"))
        XCTAssertEqual(fallback, .kept)
        XCTAssertTrue(vaults.choose("electrical"))
        XCTAssertEqual(fallback, .notKept)
        settings[key] = nil
        XCTAssertEqual(vaults.decision().selection, .choose(["refrigeration", "electrical"]))
    }

    func testTheFallbackIsRecordedOnceAndNeverForACompanyPhone() throws {
        fallback = nil
        let vaults = jobVaults(makeManager())
        vaults.recordKeptFallback(purchasesRead: false)
        XCTAssertEqual(fallback, .kept)
        XCTAssertNil(settings[key])
        settings[key] = .string("electrical")
        vaults.recordKeptFallback(purchasesRead: true)
        XCTAssertEqual(fallback, .kept, "decided once")

        fallback = nil
        settings[key] = nil
        let company = makeManager()
        try enrol(company, try document(nil))
        jobVaults(company).recordKeptFallback(purchasesRead: true)
        XCTAssertEqual(fallback, .notKept)
    }

    func testAnEnrolmentThatCantBeReadStillUsesTheCompanyRules() {
        var seams = OrgProfileManager.Seams()
        seams.loadRecord = { nil }
        seams.hasUnreadableRecord = { true }
        let unreadable = OrgProfileManager(seams: seams)
        unreadable.loadAtLaunch()
        XCTAssertTrue(unreadable.hasEnrolment)
        XCTAssertEqual(jobVaults(unreadable).decision().phone, .enrolled)
    }

    func testALapsedOrUnverifiableEnrolmentStillUsesTheCompanyRules() throws {
        let manager = makeManager()
        try enrol(manager, try document(nil))
        now = now.addingTimeInterval(800 * 86_400)
        manager.evaluateLease()
        XCTAssertTrue(manager.contentLocked)
        XCTAssertEqual(jobVaults(manager).decision().phone, .enrolled)
        XCTAssertEqual(jobVaults(manager).decision().listed, [], "a lapse never brings the built-in vaults back")

        stored?.document = "not.a-document"
        let reopened = makeManager()
        reopened.loadAtLaunch()
        XCTAssertNil(reopened.profile)
        XCTAssertEqual(jobVaults(reopened).decision().phone, .enrolled)
    }
}
