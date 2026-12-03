import CryptoKit
import XCTest
@testable import OpenGlasses

/// Plan NN §1, §2 and §6 — the pure rules: which vaults a new job may use, which rules the phone
/// uses, and which phones keep the old fallback. Every vault and company here is invented.
final class JobVaultPolicyTests: XCTestCase {

    private typealias Policy = JobVaultPolicy

    private static let builtIns = ["refrigeration", "it_network", "electrical", "health", "notes"]
    private static let trades = ["refrigeration", "it_network", "electrical"]

    private func decide(_ phone: Policy.Phone, added: [Policy.Vault] = [], locked: Set<String> = ["health"],
                        stored: String? = nil, held: Policy.HeldDefault? = nil, company: String? = nil,
                        kept: String? = nil, reference: Set<String> = Set(JobVaultPolicyTests.trades),
                        choiceIsLocked: Bool = false) -> Policy.Decision {
        let builtIn = Self.builtIns.map { Policy.Vault(id: $0, source: .builtIn, isUnlocked: !locked.contains($0)) }
        return Policy.decide(.init(vaults: builtIn + added, phone: phone, storedChoice: stored, heldDefault: held,
                                   companyDefault: company, keptFallback: kept, referenceVaults: reference,
                                   choiceIsLocked: choiceIsLocked))
    }

    private func vault(_ id: String, _ source: Policy.Source = .imported, unlocked: Bool = true) -> Policy.Vault {
        .init(id: id, source: source, isUnlocked: unlocked)
    }

    // MARK: - What is offered

    func testACompanyPhoneStartsWithNoVault() {
        for phone in [Policy.Phone.enrolled, .licenceOnly] {
            let decision = decide(phone)
            XCTAssertEqual(decision.selection, .none)
            XCTAssertEqual(decision.listed, [])
            XCTAssertEqual(decision.usable, [])
        }
    }

    func testOnlyTheBuiltInVaultsAreHidden() {
        for source in [Policy.Source.company, .pack, .imported] {
            XCTAssertEqual(decide(.enrolled, added: [vault("plant_a", source)]).usable, ["plant_a"])
        }
    }

    func testASoloPhoneThatAddedTheReferenceVaultsHasNoDefault() {
        let decision = decide(.solo)
        XCTAssertEqual(decision.usable, Self.trades)
        XCTAssertEqual(decision.selection, .choose(Self.trades))
        XCTAssertNil(decision.choice)
    }

    func testAStoredOrCompanyNamedBuiltInIsStillOffered() {
        let stored = decide(.enrolled, added: [vault("plant_a", .company)], stored: "electrical")
        XCTAssertEqual(stored.usable, ["electrical", "plant_a"])
        XCTAssertEqual(stored.selection, .use("electrical"))

        let named = decide(.enrolled, added: [vault("plant_a", .company)], stored: "plant_a", company: "it_network")
        XCTAssertEqual(named.usable, ["it_network", "plant_a"], "offered, but the person's choice stands")
        XCTAssertEqual(named.selection, .use("plant_a"))
    }

    func testHealthAndNotesAreNeverJobVaults() {
        for phone in [Policy.Phone.solo, .licenceOnly, .enrolled] {
            for id in ["health", "notes"] {
                let decision = decide(phone, added: [vault("plant_a")], locked: [], stored: id, company: id, kept: id)
                XCTAssertEqual(decision.selection, .unavailable(id, .notForJobs))
                XCTAssertFalse(decision.listed.contains(id))
                XCTAssertFalse(decision.allows(id))
                XCTAssertTrue(decision.allows("plant_a"), "another can be chosen")
            }
        }
    }

    func testAVaultIsOfferedOnce() {
        let decision = decide(.solo, added: [vault("electrical")])
        XCTAssertEqual(decision.listed, Self.trades, "an id the app ships with is the built-in one")
    }

    // MARK: - The default

    func testOneUsableVaultIsWorkedOutAndASecondAsks() {
        let one = decide(.licenceOnly, added: [vault("plant_a")])
        XCTAssertEqual(one.selection, .use("plant_a"))
        XCTAssertTrue(one.isWorkedOut)
        XCTAssertNil(one.choice)

        let two = decide(.licenceOnly, added: [vault("plant_a"), vault("plant_b")])
        XCTAssertEqual(two.selection, .choose(["plant_a", "plant_b"]))
        XCTAssertFalse(two.isWorkedOut)
        XCTAssertTrue(two.selection.mustChoose)
    }

    func testALockedVaultIsListedAndNeverCounts() {
        let decision = decide(.enrolled, added: [vault("plant_a", unlocked: false), vault("plant_b")])
        XCTAssertEqual(decision.listed, ["plant_a", "plant_b"])
        XCTAssertEqual(decision.selection, .use("plant_b"))

        let allLocked = decide(.enrolled, added: [vault("plant_a", unlocked: false)])
        XCTAssertEqual(allLocked.selection, .unavailable("plant_a", .everyVaultLocked))
        XCTAssertEqual(allLocked.usable, [])
    }

    /// Decision 8: a chosen vault that can't be used is never swapped for the only other one.
    func testALockedOrMissingChoiceNeverSwitches() {
        for phone in [Policy.Phone.solo, .licenceOnly, .enrolled] {
            let missing = decide(phone, added: [vault("plant_b")], locked: Set(Self.builtIns), stored: "plant_a")
            XCTAssertEqual(missing.selection, .unavailable("plant_a", .missing))
            XCTAssertEqual(missing.usable, ["plant_b"], "they can choose another")
            XCTAssertEqual(missing.choice, "plant_a", "the old choice stays")

            let locked = decide(phone, added: [vault("plant_a", unlocked: false), vault("plant_b")],
                                locked: Set(Self.builtIns), stored: "plant_a")
            XCTAssertEqual(locked.selection, .unavailable("plant_a", .locked))
        }
    }

    func testAChoiceTheCompanyLockedCantBeReplacedWhileItCantBeUsed() {
        let missing = decide(.enrolled, added: [vault("plant_b")], stored: "plant_a", choiceIsLocked: true)
        XCTAssertEqual(missing.selection, .unavailable("plant_a", .missing))
        XCTAssertEqual(missing.usable, [])
        let waiting = decide(.enrolled, added: [vault("plant_b")], held: .init(vaultId: "plant_a", isExpected: true),
                             choiceIsLocked: true)
        XCTAssertEqual(waiting.selection, .waiting("plant_a"))
        XCTAssertEqual(waiting.usable, [])
        // A lock on the choice doesn't stop a job when the choice can be used, or when there is none.
        XCTAssertEqual(decide(.enrolled, added: [vault("plant_a")], stored: "plant_a", choiceIsLocked: true).usable, ["plant_a"])
        XCTAssertEqual(decide(.enrolled, added: [vault("plant_a"), vault("plant_b")], choiceIsLocked: true).selection,
                       .choose(["plant_a", "plant_b"]))
    }

    func testAnAwaitedCompanyVaultComesFirst() {
        let held = Policy.HeldDefault(vaultId: "plant_a", isExpected: true)
        XCTAssertEqual(decide(.enrolled, held: held).selection, .waiting("plant_a"))
        XCTAssertEqual(decide(.enrolled, added: [vault("plant_b")], held: held).selection, .waiting("plant_a"),
                       "the only other vault never stands in for it")
        XCTAssertEqual(decide(.enrolled, added: [vault("plant_b")], stored: "plant_b", held: held).selection,
                       .waiting("plant_a"))
    }

    func testAVaultTheCompanyNoLongerListsIsNotWaitedFor() {
        let decision = decide(.enrolled, added: [vault("plant_b")], held: .init(vaultId: "plant_a", isExpected: false))
        XCTAssertEqual(decision.selection, .unavailable("plant_a", .notExpected))
        XCTAssertEqual(decision.usable, ["plant_b"])
    }

    func testTheKeptFallbackCountsOnlyOnASoloPhoneAndUnderAStoredChoice() {
        XCTAssertEqual(decide(.solo, kept: "refrigeration").selection, .use("refrigeration"))
        XCTAssertEqual(decide(.solo, stored: "electrical", kept: "refrigeration").selection, .use("electrical"))
        for phone in [Policy.Phone.licenceOnly, .enrolled] {
            let decision = decide(phone, kept: "refrigeration")
            XCTAssertEqual(decision.selection, .none)
            XCTAssertNil(decision.choice)
            XCTAssertEqual(decision.listed, [])
        }
    }

    // MARK: - Reference vaults (§6)

    func testANewSoloPhoneShowsNoBuiltInVaultAndItsOwnIsWorkedOut() {
        XCTAssertEqual(decide(.solo, reference: []).selection, .none)
        let own = decide(.solo, added: [vault("my_rooftops")], reference: [])
        XCTAssertEqual(own.listed, ["my_rooftops"])
        XCTAssertEqual(own.selection, .use("my_rooftops"))
        XCTAssertNil(own.choice, "used because it is the only one, never stored")
    }

    func testOnlyTheAddedReferenceVaultsAreShownAndNeverHealthOrNotes() {
        let decision = decide(.solo, locked: [], reference: ["electrical", "health", "notes"])
        XCTAssertEqual(decision.listed, ["electrical"])
        XCTAssertEqual(decision.selection, .use("electrical"))
    }

    func testAStoredChoiceOrKeptFallbackIsShownWhateverTheListSays() {
        XCTAssertEqual(decide(.solo, stored: "it_network", reference: []).selection, .use("it_network"))
        XCTAssertEqual(decide(.solo, kept: "refrigeration", reference: []).selection, .use("refrigeration"))
        XCTAssertEqual(decide(.solo, stored: "it_network", kept: "refrigeration", reference: []).selection,
                       .use("it_network"))
    }

    func testACompanyPhoneIgnoresTheReferenceList() {
        for phone in [Policy.Phone.enrolled, .licenceOnly] {
            XCTAssertEqual(decide(phone, reference: Set(Self.trades)).listed, [])
        }
    }

    func testOnlyAPhoneThatWasUsingFieldAssistStartsWithThemAll() {
        let all = Set(Self.trades)
        XCTAssertEqual(ReferenceVaults.initial(previous: nil, fieldAssistOn: true, builtIn: all), all)
        XCTAssertEqual(ReferenceVaults.initial(previous: nil, fieldAssistOn: false, builtIn: all), [])
        XCTAssertEqual(ReferenceVaults.initial(previous: [], fieldAssistOn: true, builtIn: all), [],
                       "recorded once: hiding them all isn't undone by the next launch")
    }

    func testSetupIsOfferedOnlyWhereAVaultCanBeMade() {
        let empty = decide(.solo, reference: [])
        XCTAssertEqual(JobVaultAction.actions(for: empty, managerIsLocked: false, canMakeVault: true),
                       [.setUpFirstVault, .addVault, .referenceVaults])
        XCTAssertEqual(JobVaultAction.actions(for: empty, managerIsLocked: false, canMakeVault: false),
                       [.referenceVaults], "a solo phone that can't make a vault is never sent to a starter")
        XCTAssertEqual(JobVaultAction.actions(for: decide(.licenceOnly), managerIsLocked: false, canMakeVault: false),
                       [.addVault])
    }

    // MARK: - Actions

    func testALicenceOnlyPhoneOffersBothWaysToStart() {
        XCTAssertEqual(JobVaultAction.actions(for: decide(.licenceOnly), managerIsLocked: false, canMakeVault: true), [.addVault, .makeVault])
        XCTAssertEqual(JobVaultAction.actions(for: decide(.enrolled), managerIsLocked: false, canMakeVault: true), [.addVault, .checkForUpdates])
        XCTAssertEqual(JobVaultAction.actions(for: decide(.enrolled), managerIsLocked: true, canMakeVault: true), [.checkForUpdates],
                       "never a way past the organisation's lock on the vault manager")
    }

    func testWaitingAndUnavailableOfferAnotherVaultOnlyWhereThatIsAllowed() {
        let held = Policy.HeldDefault(vaultId: "plant_a", isExpected: true)
        XCTAssertEqual(JobVaultAction.actions(for: decide(.enrolled, held: held), managerIsLocked: false, canMakeVault: true), [.checkForUpdates])
        XCTAssertEqual(JobVaultAction.actions(for: decide(.enrolled, added: [vault("plant_b")], held: held),
                                              managerIsLocked: false, canMakeVault: true), [.chooseAnother, .checkForUpdates])
        XCTAssertEqual(JobVaultAction.actions(for: decide(.enrolled, added: [vault("plant_b")], stored: "plant_a",
                                                          choiceIsLocked: true), managerIsLocked: true, canMakeVault: true), [.checkForUpdates])
        XCTAssertEqual(JobVaultAction.actions(for: decide(.solo, stored: "plant_a"), managerIsLocked: false, canMakeVault: true), [.chooseAnother])
        XCTAssertEqual(JobVaultAction.actions(for: decide(.solo), managerIsLocked: false, canMakeVault: true), [])
    }

    // MARK: - Which rules the phone uses (§2)

    func testWhichRulesThePhoneUses() {
        func kind(_ enrolled: Bool, _ licence: JobVaultPhone.Licence, _ purchase: Bool) -> Policy.Phone {
            JobVaultPhone(isEnrolled: enrolled, licence: licence, hasPersonalPurchase: purchase).kind
        }
        XCTAssertEqual(kind(false, .none, false), .solo)
        XCTAssertEqual(kind(false, .none, true), .solo)
        XCTAssertEqual(kind(false, .inForce, false), .licenceOnly)
        XCTAssertEqual(kind(false, .inForce, true), .licenceOnly, "the company rules win over a subscription")
        XCTAssertEqual(kind(false, .expired, false), .licenceOnly, "an expired code still counts")
        XCTAssertEqual(kind(false, .expired, true), .solo, "it can't hide what its owner has bought")
        for licence in [JobVaultPhone.Licence.none, .inForce, .expired] {
            XCTAssertEqual(kind(true, licence, true), .enrolled)
            XCTAssertEqual(kind(true, licence, false), .enrolled)
        }
    }

    @MainActor
    func testTheLicenceIsReadFromTheSignatureAndExpiryAlone() throws {
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func code(_ expires: Date?, seats: Int?, licensee: String) throws -> String {
            try LicenseService.makeCode(
                payload: .init(feature: LicenseService.featureId, licensee: licensee, issued: now.addingTimeInterval(-86_400),
                               expires: expires, tier: "team", plan: "pilot", seats: seats),
                privateKeyBase64: key.rawRepresentation.base64EncodedString())
        }
        for seats in [nil, 1, 40] {
            for licensee in ["A. Person", "Northbridge Mechanical"] {
                XCTAssertEqual(JobVaultPhone.licence(code: try code(nil, seats: seats, licensee: licensee),
                                                     publicKeyBase64: publicKey, now: now), .inForce)
                XCTAssertEqual(JobVaultPhone.licence(code: try code(now, seats: seats, licensee: licensee),
                                                     publicKeyBase64: publicKey, now: now), .expired)
            }
        }
        XCTAssertEqual(JobVaultPhone.licence(code: nil, publicKeyBase64: publicKey, now: now), .none)
        XCTAssertEqual(JobVaultPhone.licence(code: try code(nil, seats: 1, licensee: "A"),
                                             publicKeyBase64: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
                                                .base64EncodedString(), now: now), .none,
                       "a code that doesn't verify counts for nothing")
    }

    func testOnlyAFieldAssistPurchaseInForceIsAPersonalPurchase() {
        let now = Date()
        func purchase(_ id: String, _ expiration: Date?) -> Bool {
            JobVaultPhone.hasPersonalPurchase([.verifiedStoreProduct(productID: id, expiration: expiration)], now: now)
        }
        XCTAssertFalse(purchase("com.openglasses.field_assist", nil), "the one-time unlock retired before release")
        let subscription = StoreKitService.fieldAssistSubscriptionIds.first!
        XCTAssertTrue(purchase(subscription, now.addingTimeInterval(60)))
        XCTAssertFalse(purchase(subscription, now))
        XCTAssertFalse(purchase(StoreKitService.myManualsMonthlyId, now.addingTimeInterval(60)))
        XCTAssertFalse(JobVaultPhone.hasPersonalPurchase(
            [.verifiedOrganizationLicense(licenseIDHash: "h", expiration: nil)], now: now))
    }

    // MARK: - The kept fallback (§6)

    private func fallback(_ previous: KeptFallbackVault.State?, on: Bool = true, stored: String? = nil,
                          enrolled: Bool = false, licence: JobVaultPhone.Licence = .none, purchase: Bool = false,
                          read: Bool = true) -> KeptFallbackVault.State {
        KeptFallbackVault.decide(previous: previous, fieldAssistOn: on, storedChoice: stored,
                                 phone: .init(isEnrolled: enrolled, licence: licence, hasPersonalPurchase: purchase),
                                 purchasesRead: read)
    }

    func testTheFallbackIsKeptOnlyOnAPhoneThatWasUsingIt() {
        XCTAssertEqual(fallback(nil), .kept)
        XCTAssertEqual(fallback(nil, read: false), .kept, "a Solo phone with no code needn't wait for the store")
        XCTAssertEqual(fallback(nil, on: false), .notKept, "a new install, or one that never turned it on")
        XCTAssertEqual(fallback(nil, stored: "electrical"), .notKept)
        XCTAssertEqual(fallback(nil, enrolled: true), .notKept)
        XCTAssertEqual(fallback(nil, licence: .inForce, purchase: true), .notKept)
        XCTAssertEqual(fallback(nil, licence: .expired, purchase: true), .kept)
        XCTAssertEqual(fallback(nil, licence: .expired), .notKept)
    }

    func testAnExpiredCodeWaitsForTheStoreBeforeAnythingIsRecorded() {
        XCTAssertEqual(fallback(nil, licence: .expired, read: false), .undecided)
        XCTAssertEqual(fallback(.undecided, licence: .expired, read: false), .undecided)
        XCTAssertEqual(fallback(.undecided, licence: .expired, purchase: true), .kept)
        XCTAssertEqual(fallback(.undecided, on: false, licence: .expired, purchase: true), .kept,
                       "the switch is read once, as that first launch found it")
        XCTAssertEqual(fallback(.undecided, licence: .expired), .notKept)
        XCTAssertEqual(fallback(.undecided, stored: "electrical", licence: .expired, purchase: true), .notKept)
        XCTAssertEqual(fallback(.undecided, enrolled: true), .notKept)
    }

    func testItIsDecidedOnce() {
        XCTAssertEqual(fallback(.kept, on: false, stored: "electrical", enrolled: true), .kept)
        XCTAssertEqual(fallback(.notKept), .notKept, "turning Field Assist on later doesn't bring it back")
    }

    func testItSurvivesARestart() throws {
        let suite = "job-vault-fallback-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(KeptFallbackVault.load(defaults))
        KeptFallbackVault.save(.kept, defaults)
        XCTAssertEqual(KeptFallbackVault.load(try XCTUnwrap(UserDefaults(suiteName: suite))), .kept)
        XCTAssertNil(defaults.object(forKey: "fieldAssistDefaultVaultId"), "kept apart from the default setting")
    }

    // MARK: - What the model may name

    func testAModelCantStartInAHiddenVaultOrGuessBetweenSeveral() throws {
        let a = VaultManifest(id: "plant_a", name: "Plant A", version: "1", files: [])
        let b = VaultManifest(id: "plant_b", name: "Plant B", version: "1", files: [])
        func resolve(_ requested: String?, _ selection: JobVaultPolicy.Selection) throws -> String {
            try VaultSelection.resolve(requested, selection: selection, manifests: [a, b])
        }
        let choose = JobVaultPolicy.Selection.choose(["plant_a", "plant_b"])
        for requested in [nil, "", "default", "refrigeration", "Refrigeration Service"] {
            XCTAssertThrowsError(try resolve(requested, choose))
        }
        XCTAssertEqual(try resolve("Plant B", choose), "plant_b")
        XCTAssertEqual(try resolve(nil, .use("plant_a")), "plant_a")
        XCTAssertEqual(try resolve("Plant B", .use("plant_a")), "plant_b")
        for blocked in [JobVaultPolicy.Selection.waiting("plant_c"), .unavailable("plant_c", .missing),
                        .unavailable("plant_a", .locked), .unavailable("plant_c", .notExpected), .none] {
            for requested in [nil, "default", "plant_b", "Plant B"] {
                XCTAssertThrowsError(try resolve(requested, blocked),
                                     "a name can be the model's own substitute for the vault that's missing")
            }
        }
    }
}
