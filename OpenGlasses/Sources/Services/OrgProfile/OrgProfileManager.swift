import Foundation
import Combine

/// Plan CT PR 2 — what is stored about the enrolled profile.
///
/// The **document** is kept, not the decoded profile: it is re-verified on every launch, so what
/// storage holds is evidence rather than a verdict — the rule Plan DP set for licence codes.
struct OrgEnrolmentRecord: Codable, Equatable, Sendable {
    /// The signed document exactly as it was verified. Replaced by each renewal.
    var document: String
    /// Plan ND P3: a phone enrolled by key whose MDM then delivers the same company's profile keeps
    /// its enrolment, and its source becomes `.managedConfig`.
    var source: ProfileSource
    /// A random id for this enrolment, shown on the managed row. Plan CT PR 4 revokes by it.
    let enrolmentId: String
    let enrolledAt: Date
    /// The person's own value for each starting value the profile wrote, to put back on removal.
    /// A key listed in `wroteStartingKeys` but absent here was unset before.
    var priorStartingValues: [String: ProfileValue]
    var wroteStartingKeys: [String]
    /// Whether the licence code in `LicenseService`'s slot was put there by this profile — so
    /// removal clears it only then, and never a code somebody typed by hand.
    var activatedLicence: Bool
    /// The licence code enrolment activated, when it was not the profile's own — a licence key
    /// entered by hand whose `profile` claim named this profile (Plan CT 3a). Nil means the profile's.
    var activatedLicenceCode: String?

    // Plan CT PR 2b — the lease. All optional, so a record written before the lease existed reads.

    /// Where the profile is hosted; renewal re-fetches it. Nil when it arrived without one — such a
    /// phone renews only by opening the organisation's link again.
    var profileURL: URL?
    /// When a verified copy was last fetched. The lease runs from here; nil means `enrolledAt`.
    var lastRenewedAt: Date?
    /// When renewal was last tried, so it is tried at most once a day.
    var lastRenewalAttempt: Date?
    /// The latest time the app has seen, so a clock wound back past it is noticed.
    var clockHighWater: Date?
    /// Set when the organisation revoked this phone. Its settings no longer apply and its content
    /// stays locked; erasing that content is Plan CT PR 4.
    var revoked: Bool?
    /// Persisted lease lock, including legacy deferred-job state that is no longer honoured.
    var leaseLock: ProfileLease.Lock?

    // Plan CT PR 3b — the vault pack enrolment installs.

    /// The pack the profile names, while it is not yet installed. Enrolment does not wait on the
    /// download — the ceiling and the licence are the safety half — so it is retried until it lands.
    var pendingPackId: String?
    /// Why the last attempt failed, for the managed row.
    var packInstallError: String?
    /// Starting values held back until the pack is installed: switching Field Assist on (which
    /// would open a home screen with nothing behind it). A default vault waits in
    /// `heldDefaultVault`; a record from before that kept it here, and launch moves it.
    var heldStartingValues: [String: ProfileValue]?

    // Plan CT 3a — the organisation's AI model.

    /// The `ModelConfig` enrolment created from the profile's `aiModel`. It is the organisation's —
    /// its key too, whoever typed it — so removal deletes it. The person's own configs are untouched.
    var modelConfigId: String?
    /// The profile names a model that still needs its key (or its sign-in): Field Assist says the
    /// administrator needs to finish setting up this phone.
    var modelSetupPending: Bool?

    // Plan CT PR 4 — the organisation's opt-in erasure after a lapse heard offline.

    /// When the firm's content was erased because the lease had lapsed for `eraseAfterLapseDays`.
    /// Cleared by the renewal that brings the phone back, which reinstalls the pack.
    var lapseErasedAt: Date?

    // Plan LR — the company's own vaults and manuals.

    /// What this phone holds of the company's vaults, and the catalog generation high-water mark.
    /// Nil on every record from before company vaults, and on a phone that has none.
    var companyVaults: CompanyVaultState?

    // Plan ND — company settings from the portal.

    /// The highest `profileGeneration` applied here. A lower one, or none after one was seen, is
    /// refused (`ProfileGenerationGate`). Nil until a profile with a generation is applied.
    var profileGenerationHighWater: Int?
    /// For each starting value, the value the profile last wrote on this phone — so a renewal can
    /// tell a default the person never touched (it follows the company) from one they chose (it
    /// stays). Nil on records from before ND (`StartingValueFollow.migratedLastWritten`).
    var lastWrittenStartingValues: [String: ProfileValue]?
    /// A verified newer generation that arrived while a job was open. Applied when the job closes;
    /// the lease renewed from it already.
    var heldProfileDocument: String?
    /// When the profile's address was last asked whether it changed (`ProfileRefreshPolicy`).
    var lastConditionalCheck: Date?

    // Plan NN — a default vault that isn't on the phone yet.

    /// The company's default vault, waiting for that vault to arrive from a pack, the company's
    /// list or an import.
    var heldDefaultVault: HeldDefaultVault?
}

/// What the person holding the phone is shown before a profile is applied: who it is from, what it
/// turns on, what it takes away, and what this version of the app could not use.
struct OrgProfileReview: Identifiable, Equatable {
    let id = UUID()
    let document: String
    let source: ProfileSource
    let profile: ConfigProfile
    let result: ProfileApplier.Result
    /// Whether this replaces the same organisation's profile already in force (a renewal).
    let replacesCurrent: Bool
    /// Where the document was fetched from; the lease renews against it.
    var sourceURL: URL? = nil
    /// The licence enrolment will activate, when it is the entered key rather than the profile's
    /// own code (Plan CT 3a: the later-issued of the two).
    var licenceToActivate: String? = nil
    /// Set when the profile is another organisation's than the one in force: applying it moves the
    /// phone, removing the current profile exactly as Remove Profile does and then enrolling.
    var move: Move? = nil

    /// The organisation a move takes the phone away from, as it stood when the review was built.
    struct Move: Equatable {
        let organizationName: String
        /// The enrolment being left. Applying refuses if a different one is in force by then.
        let enrolmentId: String
        /// When it began: the job records from then on are that organisation's.
        let enrolledAt: Date
        /// Both profiles name the same vault pack, so leaving does not erase it only to install it
        /// again.
        let keepsPack: Bool
    }

    var organizationName: String { profile.organizationName }

    /// What the profile takes away or pins, one line per locked setting.
    var lockLines: [String] {
        result.ceilings.keys.sorted { $0.rawValue < $1.rawValue }.map { $0.ceilingDescription }
    }

    /// What the profile sets as a starting point the person may change afterwards.
    var startingValueLines: [String] {
        result.startingValues.sorted { $0.key.rawValue < $1.key.rawValue }
            .map { $0.key.startingValueDescription($0.value) }
    }

    /// Organisation details the profile supplies (its name on the sign-off sheet, its report route).
    var organizationLines: [String] {
        result.owned.sorted { $0.key.rawValue < $1.key.rawValue }.map { $0.key.ownedDescription($0.value) }
    }

    /// Entries this version of the app could not use, named.
    var dropLines: [String] {
        result.drops.map { "\($0.key) — \($0.reason.explanation)" }
    }

    var carriesLicence: Bool { (licenceToActivate ?? profile.licenceCode) != nil }

    /// The vault pack enrolment will install, if the profile names one.
    var packId: String? { profile.vaultPack?.packId }

    /// What the edition changes and how administrator settings open (Plan CT 3b).
    var adminLines: [String] {
        guard let policy = result.adminPolicy else { return [] }
        var lines: [String]
        switch policy.edition {
        case .fieldAssist: lines = [String(localized: "Shows Field Assist, Job and Settings, with most settings locked")]
        }
        lines.append(contentsOf: policy.lockdown.reviewLines)
        switch policy.credentials.method {
        case .card: lines.append(String(localized: "Administrator settings open with your organisation's admin card"))
        case .passcode: lines.append(String(localized: "Administrator settings open with your organisation's passcode"))
        case .cardOrPasscode: lines.append(String(localized: "Administrator settings open with the admin card or passcode"))
        case .notIssued: lines.append(String(localized: "No admin card or passcode, so administrator settings don't open on this phone"))
        }
        return lines
    }

    /// Plan ND decision 9: the company seals the key for the provider it pinned, so the person
    /// types none. Whether this phone can open it is known only once the enrolment is applied.
    var suppliesModelKey: Bool {
        result.aiModel?.access == .key && profile.credentials?.boxes[OrgCredentialSeal.aiModel] != nil
    }

    /// The AI model the profile names, and where its prompts go when that is not the provider's own
    /// address. The key is entered on the next page, unless the company sealed it (`suppliesModelKey`).
    var aiModelLines: [String] {
        guard let model = result.aiModel else { return [] }
        var lines = [String(localized: "AI model: \(model.summary)")]
        if let host = model.host { lines.append(String(localized: "Prompts go to \(host)")) }
        return lines
    }

    static func == (lhs: OrgProfileReview, rhs: OrgProfileReview) -> Bool { lhs.id == rhs.id }
}

/// Plan CT PR 2 — enrolling, loading and removing the organisation profile.
///
/// The order is load-bearing and follows the plan's enrolment sequence: verify (both clocks), then
/// activate the licence the profile carries, then write the starting values and raise the ceiling.
/// Activation failing stops everything before a single setting is written. Every seam is injected,
/// so the sequence runs headless: no `UserDefaults`, no `LicenseService`, no clock of its own.
@MainActor
final class OrgProfileManager: ObservableObject {

    enum Refusal: Error, Equatable, LocalizedError {
        case verification(ProfileVerification.Failure)
        case revocation
        /// A different organisation's profile is already in force; it has to be removed first.
        case managedByAnother(String)
        /// A different organisation's profile is in force, and device management applied it, so it
        /// cannot be removed — or moved away from — on the phone.
        case managedByDevice(String)
        /// The organisation a move was reviewed against is no longer the one in force.
        case moveChanged
        /// The licence key entered and the profile it points at name different organisations.
        case differentOrganisation(entered: String, profile: String)
        case licence(String)
        case officePackage
        case notRemovable
        /// Joining an office by its code chose an enrolment identifier before the profile arrived,
        /// and this phone's enrolment no longer matches it.
        case enrolmentChanged
        /// Plan ND: a copy of the profile in force older than the one already applied here.
        case staleProfile
        /// The organisation withdrew this phone's enrolment.
        case enrolmentRevoked

        var errorDescription: String? {
            switch self {
            case .verification(let failure): return failure.errorDescription
            case .revocation: return String(localized: "That link carries a revocation, not a profile. There is nothing to apply.")
            case .managedByAnother(let name): return String(localized: "This phone is already managed by \(name). Remove that first, from Settings.")
            case .managedByDevice(let name): return String(localized: "This phone is managed by \(name) through your organisation's device management, so it can only be moved to another organisation there.")
            case .moveChanged: return String(localized: "The organisation managing this phone changed while you were reviewing the move. Enter the key again.")
            case .differentOrganisation(let entered, let profile):
                return String(localized: "This licence is for \(entered), but the profile it points to is for \(profile). Ask your organisation for a new key.")
            case .licence(let message): return message
            case .officePackage: return String(localized: "The office licence and profile do not verify as one organisation. Ask your organisation for a new setup package.")
            case .notRemovable: return String(localized: "Your organisation's device management applied this profile, so it can only be removed there.")
            case .enrolmentChanged: return String(localized: "This phone's organisation setup changed while it was joining the office. Scan the office's code again.")
            case .enrolmentRevoked: return String(localized: "Your organisation withdrew this phone's access, so the profile wasn't applied.")
            case .staleProfile: return String(localized: "This is an older copy of your organisation's profile than the one on this phone, so nothing in it was applied.")
            }
        }
    }

    struct Seams {
        var verificationKeys: [String: String] = ProfileVerification.productionKeys
        var licenceKey: String = LicenseService.productionPublicKeyBase64
        var now: () -> Date = Date.init
        var resolvableVaultIds: @MainActor () -> Set<String> = { Set(VaultRegistry.shared.allManifests.map(\.id)) }
        var loadRecord: () -> OrgEnrolmentRecord? = OrgProfileManager.loadStoredRecord
        var saveRecord: (OrgEnrolmentRecord?) -> Void = OrgProfileManager.saveStoredRecord
        /// Plan NN: an enrolment is stored but can't be read. False by default, so a test never
        /// reads the device's own; `production` wires it.
        var hasUnreadableRecord: () -> Bool = { false }
        var readSetting: (SettingKey) -> ProfileValue? = OrgProfileManager.readDefaults
        var writeSetting: (SettingKey, ProfileValue?) -> Void = OrgProfileManager.writeDefaults
        var activateLicence: @MainActor (String) throws -> Void = { code in _ = try LicenseService.shared.activate(code: code) }
        var storedLicenceCode: () -> String? = { UserDefaults.standard.string(forKey: LicenseService.storageKey) }
        var clearLicence: @MainActor () -> Void = { LicenseService.shared.clear() }
        var installEnvelope: (ProfileApplier.Result, String) -> Void = { PolicyEnvelope.install($0, organizationName: $1) }
        var clearEnvelope: () -> Void = { PolicyEnvelope.clear() }
        var newEnrolmentId: () -> String = { String(UUID().uuidString.prefix(8)).lowercased() }
        var fetch: (URL) async throws -> Data = OrgEnrolmentService.boundedFetch
        /// Plan ND: ask the profile's address whether its copy is still this generation (`304`).
        var fetchIfChanged: (URL, Int) async -> ProfileConditionalFetch = OrgEnrolmentService.boundedConditionalFetch
        var activeJobId: @MainActor () -> String? = { FieldSessionService.shared.activeSession?.id }
        var closeManagedAccess: @MainActor (_ enrolledAt: Date) -> Void = { _ in }
        var withholdLicence: (String?) -> Void = { PolicyEnvelope.withholdLicence($0) }
        var installPack: @MainActor (String) async -> OrgPackInstaller.Outcome = { await OrgPackInstaller.install(packId: $0) }
        var loadModels: () -> [ModelConfig] = { Config.savedModels }
        /// False when the list could not be stored; whatever it was for is then still to do.
        var saveModels: ([ModelConfig]) -> Bool = { Config.setSavedModels($0) }
        /// The wearer's choice: what a removed model is compared with, never a turn's borrowed one.
        var activeModelId: () -> String = { Config.chosenModelId }
        /// The organisation's model, or the one left when it goes, becomes the assistant's: stored
        /// on the main assistant too, so its wake phrase doesn't put an older model back.
        var setActiveModelId: (String) -> Void = { Config.chooseAssistantModel($0) }
        var newModelConfigId: () -> String = { UUID().uuidString }
        /// Plan CT 3b: an administrator phone's kept card goes with the enrolment it belonged to.
        var forgetAdminCard: @MainActor () -> Void = { AdminGate.shared.stopBeingAdministratorPhone() }
        /// Plan CT PR 4: the phone has left the firm. Does nothing by default — erasure is too
        /// consequential to be a default a test inherits; `production` wires it.
        var beginDeparture: @MainActor (OrgDeparture.Reason, OrgEnrolmentRecord, ConfigProfile?) -> Void = { _, _, _ in }
        /// A renewal heard after a lapse erasure: the phone is the firm's again, so the records
        /// still owed from that erasure are no longer to be erased.
        var endLapseDeparture: @MainActor (_ enrolmentId: String) -> Void = { _ in }
        /// Plan JS P2: claim or renew this phone's seat on a seat-checked licence (`force` on
        /// enrolment), and give it back on removal. No-ops by default — `production` wires them.
        var seatCheckIn: @MainActor (_ enrolment: DeviceSeatEnrolment, _ force: Bool) async -> Void = { _, _ in }
        var releaseSeat: @MainActor () -> Void = {}
        /// Plan JS P2 review follow-up: a renewal is about to replace the licence code in force;
        /// the seat lease issued for the old code is honoured until its own end or the next
        /// check-in. No-op by default — `production` wires it.
        var noteLicenceReplaced: @MainActor (_ previousCode: String, _ enrolment: DeviceSeatEnrolment) -> Void = { _, _ in }
        /// The profile's sealed company credentials into the Keychain, on every apply, renewal and
        /// launch (`OrgCredentialSync`). Does nothing by default; `production` wires it.
        var syncCredentials: @MainActor (ConfigProfile) -> Void = { _ in }
        /// Plan ND decision 9: the key the profile seals for its pinned provider, opened with the
        /// company secret. None by default; `production` wires `OrgCredentialSeal.modelKey`.
        var sealedModelKey: @MainActor (ConfigProfile) -> String? = { _ in nil }
        /// Plan LR: the company vault pass, after every renewal attempt (`.routine`) and on Check
        /// for Updates. Does nothing by default; `production` wires `CompanyVaultService`.
        var syncCompanyVaults: @MainActor (_ reason: CompanyVaultSyncReason) async -> Void = { _ in }
        /// Plan LR P1: bring the profile's public-catalog pack up to the catalog's version, between
        /// jobs. Does nothing by default; `production` wires `OrgPackInstaller`.
        var updatePack: @MainActor (String) async -> OrgPackInstaller.Outcome? = { _ in nil }
        /// Plan NN: whether the company's vault list names a vault, for a default waiting for it.
        /// Unknown by default; `production` wires `CompanyVaultService`.
        var companyVaultListing: @MainActor (String) -> CompanyVaultListing = { _ in .unknown(problem: nil) }

        /// The app's seams: every default above, and the departure wired to `OrgDepartureService`.
        static var production: Seams {
            var seams = Seams()
            seams.closeManagedAccess = { since in
                let sessions = FieldSessionService.shared
                let ids = sessions.managedRecordIDs(since: since)
                for id in ids {
                    try? sessions.closeManagedRecordForDeparture(id: id,
                        reason: "Organisational access ended. Automatically closed for handover; outstanding checks remain unverified.")
                }
                sessions.lockManagedRecords(ids: Set(ids))
            }
            seams.endLapseDeparture = { OrgDepartureService.shared.cancelLapse(enrolmentId: $0) }
            seams.seatCheckIn = { await DeviceSeatService.shared.checkIn($0, force: $1) }
            seams.releaseSeat = { DeviceSeatService.shared.release() }
            seams.noteLicenceReplaced = { DeviceSeatService.shared.noteLicenceReplaced(previousCode: $0, enrolment: $1) }
            seams.syncCredentials = { OrgCredentialSync.shared.apply($0) }
            seams.sealedModelKey = { OrgCredentialSeal.modelKey(in: $0) }
            seams.syncCompanyVaults = { await CompanyVaultService.shared.sync($0) }
            seams.updatePack = { await OrgPackInstaller.install(packId: $0) }
            seams.companyVaultListing = { CompanyVaultService.shared.listing(of: $0) }
            seams.hasUnreadableRecord = {
                UserDefaults.standard.data(forKey: OrgProfileManager.recordKey) != nil
                    && OrgProfileManager.loadStoredRecord() == nil
            }
            seams.beginDeparture = { reason, record, profile in
                AppStateProvider.shared?.workiz.remove()
                AppStateProvider.shared?.stockSystem.removeAll()
                OrgCredentialSync.shared.forget()
                PilotReportStore.shared.clear()
                AppStateProvider.shared?.pilotReportDays = []
                AppStateProvider.shared?.closeReports()
                Task { @MainActor in
                    await OrgDepartureService.shared.begin(
                        reason, organizationName: profile?.organizationName ?? "your organisation",
                        enrolmentId: record.enrolmentId, enrolledAt: record.enrolledAt,
                        packId: profile?.vaultPack?.packId,
                        undeliveredEraseDays: profile?.undeliveredEraseDays,
                        companyVaultIds: (record.companyVaults?.vaults.keys).map { $0.sorted() } ?? [])
                }
            }
            return seams
        }
    }

    /// The app's one manager. `PolicyEnvelope` is process-wide, so there is only ever one
    /// enrolment in force; tests build their own instance over injected seams instead.
    static let shared = OrgProfileManager(seams: .production)

    @Published private(set) var record: OrgEnrolmentRecord?
    @Published private(set) var profile: ConfigProfile?
    /// Set when the stored profile failed re-verification at launch. The phone runs unmanaged and
    /// the managed row says why, rather than trusting a document that no longer verifies.
    @Published private(set) var loadProblem: String?
    /// Where the lease stands, as of the last evaluation. Nil on an unmanaged phone.
    @Published private(set) var lease: ProfileLease.Status?
    /// Whether the organisation's content is locked right now (the lease is not in force and no
    /// job is holding the lock off).
    @Published private(set) var contentLocked = false

    private var seams: Seams
    private var jobObservation: AnyCancellable?
    private var leaseExpiryTask: Task<Void, Never>?

    init(seams: Seams = Seams()) {
        self.seams = seams
    }

    var isManaged: Bool { profile != nil }

    // MARK: - Launch

    /// Re-verify the stored document and put its ceiling back in force. Starting values are not
    /// re-written: they were starting values, and the person may have changed them since.
    func loadAtLaunch() {
        guard let stored = seams.loadRecord() else {
            record = nil
            profile = nil
            loadProblem = nil
            return
        }
        record = stored
        do {
            guard case .profile(let verified) = try ProfileVerification.verify(stored.document,
                                                                               keys: seams.verificationKeys) else {
                throw Refusal.revocation
            }
            profile = verified
            loadProblem = nil
            if stored.revoked == true {
                seams.clearEnvelope()
            } else {
                let result = ProfileApplier.apply(profile: verified, resolvableVaultIds: seams.resolvableVaultIds())
                seams.installEnvelope(result, verified.organizationName)
                seams.syncCredentials(verified)
                restoreHeldDefaultVault(verified)
            }
        } catch {
            profile = nil
            loadProblem = String(localized: "The stored organisation profile no longer verifies, so none of its settings are in force. Ask your organisation for a new code.")
            seams.clearEnvelope()
        }
        evaluateLease()
    }

    /// Re-evaluate the lease whenever a job starts or ends; an open job never extends the lease.
    func observeJobs() {
        jobObservation = FieldSessionService.shared.$activeSession
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    // Plan ND: a generation held for the job applies once it has closed.
                    self?.applyHeldProfileIfFree()
                    self?.evaluateLease()
                }
            }
    }

    // MARK: - Enrolment

    /// Verify a fetched document and build what the person is shown. Nothing is written.
    ///
    /// Another organisation's profile is refused while one is in force, unless `allowingMove`: then
    /// the review is a move (`OrgProfileReview.move`) and applying it leaves the current
    /// organisation first. Only a review sheet that shows the move passes it. A profile device
    /// management applied is never moved away from here, since it cannot be removed here.
    func review(document: String, source: ProfileSource,
                sourceURL: URL? = nil, enteredLicence: String? = nil,
                allowingMove: Bool = false) -> Result<OrgProfileReview, Refusal> {
        let verified: ConfigProfile
        do {
            switch try ProfileVerification.verify(document, keys: seams.verificationKeys) {
            case .profile(let profile): verified = profile
            case .revocation: return .failure(.revocation)
            }
        } catch let failure as ProfileVerification.Failure {
            return .failure(.verification(failure))
        } catch {
            return .failure(.verification(.malformed))
        }
        if let refusal = ProfileVerification.enrolmentRefusal(for: verified, now: seams.now(),
                                                              licenceKey: seams.licenceKey) {
            return .failure(.verification(refusal))
        }
        if source == .office {
            guard let enteredLicence,
                  (try? OfficeInlineEntitlement.verify(
                    profileDocument: document, licenceCode: enteredLicence,
                    profileKeys: seams.verificationKeys, licenceKey: seams.licenceKey,
                    now: seams.now())) != nil else { return .failure(.officePackage) }
        }
        var move: OrgProfileReview.Move?
        if let current = profile, current.profileId != verified.profileId {
            // Device management's own profile is moved away from only by device management.
            if let currentRecord = record, !currentRecord.source.isLocallyRemovable, source != .managedConfig {
                return .failure(.managedByDevice(current.organizationName))
            }
            guard allowingMove, let currentRecord = record else {
                return .failure(.managedByAnother(current.organizationName))
            }
            let keepsPack = current.vaultPack?.packId != nil
                && current.vaultPack?.packId == verified.vaultPack?.packId
            move = OrgProfileReview.Move(organizationName: current.organizationName,
                                         enrolmentId: currentRecord.enrolmentId,
                                         enrolledAt: currentRecord.enrolledAt,
                                         keepsPack: keepsPack)
        }
        // A licence key that pointed here must name the same organisation as the profile's own
        // licence, and the later-issued of the two is the one activated — so a renewal re-minted at
        // the same address wins over an older code entered from an email.
        var licenceToActivate: String?
        if let entered = enteredLicence,
           let enteredPayload = try? LicenseService.decode(code: entered, publicKeyBase64: seams.licenceKey) {
            if let own = verified.licenceCode,
               let ownPayload = try? LicenseService.decode(code: own, publicKeyBase64: seams.licenceKey) {
                guard ownPayload.licensee == enteredPayload.licensee else {
                    return .failure(.differentOrganisation(entered: enteredPayload.licensee,
                                                           profile: ownPayload.licensee))
                }
                if enteredPayload.issued > ownPayload.issued { licenceToActivate = entered }
            } else {
                licenceToActivate = entered
            }
        }
        if let refusal = revocationRefusal(for: verified, document: document, source: source) {
            return .failure(refusal)
        }
        let result = ProfileApplier.apply(profile: verified,
                                          resolvableVaultIds: resolvableIncludingExpected(verified))
        return .success(OrgProfileReview(document: document, source: source, profile: verified,
                                         result: result, replacesCurrent: profile != nil && move == nil,
                                         sourceURL: sourceURL, licenceToActivate: licenceToActivate,
                                         move: move))
    }

    /// A revoked enrolment is not restored by enrolling the same organisation's profile again, and
    /// a profile that names the identifier this phone would keep applies nothing. Device
    /// management cannot remove its profile here, so a different document from it is how the
    /// organisation lets the phone back in.
    private func revocationRefusal(for incoming: ConfigProfile, document: String,
                                   source: ProfileSource, preset: String? = nil) -> Refusal? {
        // A move takes a new identifier, and its profile is another organisation's.
        if let current = profile, current.profileId != incoming.profileId { return nil }
        if record?.revoked == true, profile?.profileId == incoming.profileId,
           !(source == .managedConfig && document != record?.document) {
            return .enrolmentRevoked
        }
        if let kept = record?.enrolmentId ?? preset,
           incoming.revokedEnrolmentIds?.contains(kept) == true {
            return .enrolmentRevoked
        }
        return nil
    }

    /// The enrolment identifier a phone joining an office by its code names in its redemption
    /// (Contracts/commissioning.md §2.2), before the profile arrives: the enrolment in force, kept
    /// across a renewal as `apply` keeps it, or a new one. The office's approval and its peer
    /// binding must name this value; nothing they carry can choose it.
    func enrolmentIDForCommissioning() -> String {
        record?.enrolmentId ?? seams.newEnrolmentId()
    }

    /// Apply a reviewed profile: licence first, then settings, then the ceiling.
    ///
    /// `enrolmentID` is the identifier chosen up front when an office was joined by its code
    /// (`enrolmentIDForCommissioning`). It must still be this phone's own: an enrolment already in
    /// force keeps its identifier, so a preset that differs from it is refused before anything is
    /// written.
    ///
    /// A move (`review.move`) activates the new licence, then removes the profile in force exactly
    /// as `remove()` does — its licence is cleared only if it is still the stored one, so the new
    /// licence stays — and then enrols as on an unmanaged phone. Nothing is removed unless every
    /// check before it has passed and the new licence has activated.
    func apply(_ review: OrgProfileReview, enrolmentID preset: String? = nil) -> Result<Void, Refusal> {
        if let preset {
            guard OfficeManualAssignment.safeIdentifier(preset),
                  record.map({ $0.enrolmentId == preset }) ?? true else { return .failure(.enrolmentChanged) }
        }
        if review.source == .office {
            guard let officeLicence = review.licenceToActivate ?? review.profile.licenceCode,
                  (try? OfficeInlineEntitlement.verify(
                    profileDocument: review.document, licenceCode: officeLicence,
                    profileKeys: seams.verificationKeys, licenceKey: seams.licenceKey,
                    now: seams.now())) != nil else { return .failure(.officePackage) }
        }
        // The clock may have moved while the sheet was open.
        if let refusal = ProfileVerification.enrolmentRefusal(for: review.profile, now: seams.now(),
                                                              licenceKey: seams.licenceKey) {
            return .failure(.verification(refusal))
        }

        if let refusal = revocationRefusal(for: review.profile, document: review.document,
                                           source: review.source, preset: preset) {
            return .failure(refusal)
        }

        // Plan ND: an older copy of the profile already in force applies nothing.
        if let current = profile, current.profileId == review.profile.profileId,
           ProfileGenerationGate.judge(incoming: review.profile.profileGeneration,
                                       highWater: record?.profileGenerationHighWater) == .stale {
            return .failure(.staleProfile)
        }

        // Another organisation's profile is in force: only a reviewed move replaces it, and only
        // the enrolment it was reviewed against.
        var leaving: OrgEnrolmentRecord?
        if let current = profile, current.profileId != review.profile.profileId {
            if let currentRecord = record, !currentRecord.source.isLocallyRemovable, review.source != .managedConfig {
                return .failure(.managedByDevice(current.organizationName))
            }
            guard let move = review.move, let currentRecord = record else {
                return .failure(.managedByAnother(current.organizationName))
            }
            guard preset == nil, move.enrolmentId == currentRecord.enrolmentId else {
                return .failure(.moveChanged)
            }
            leaving = currentRecord
        }

        var activatedLicence = leaving == nil ? (record?.activatedLicence ?? false) : false
        let licence = review.licenceToActivate ?? review.profile.licenceCode
        if let code = licence {
            do {
                try seams.activateLicence(code)
                activatedLicence = true
            } catch {
                return .failure(.licence(error.localizedDescription))
            }
        }

        if let leaving {
            leave(leaving, keepingPackFor: review.profile)
        }

        // Step 3 before step 4: with a pack still to install, the Field Assist switch waits for it.
        // A default vault that isn't here waits for its vault, however that arrives (Plan NN §4).
        // Everything else is written now.
        // (The installer returns at once for a pack that is already on the phone.)
        var pendingPack: String?
        var held: [String: ProfileValue] = [:]
        var writable = review.result
        if let packId = review.profile.vaultPack?.packId {
            pendingPack = packId
            if let value = writable.startingValues.removeValue(forKey: .fieldAssistEnabled) {
                held[SettingKey.fieldAssistEnabled.rawValue] = value
            }
        }
        var heldDefault: HeldDefaultVault?
        writable.startingValues[.fieldAssistDefaultVaultId] = nil
        if let vaultId = Self.namedDefaultVault(review.profile) {
            if seams.resolvableVaultIds().contains(vaultId) {
                writable.startingValues[.fieldAssistDefaultVaultId] = .string(vaultId)
            } else {
                heldDefault = HeldDefaultVault(vaultId: vaultId,
                                               storedWhenHeld: seams.readSetting(.fieldAssistDefaultVaultId),
                                               replacesEarlierChoice: true, personChose: false)
            }
        }

        var priors = record?.priorStartingValues ?? [:]
        var wrote = Set(record?.wroteStartingKeys ?? [])
        var lastWritten = record?.lastWrittenStartingValues ?? [:]
        writeStartingValues(writable, onlyNewKeys: false, priors: &priors, wrote: &wrote, lastWritten: &lastWritten)

        let now = seams.now()
        var newRecord = OrgEnrolmentRecord(
            document: review.document,
            source: review.source,
            enrolmentId: record?.enrolmentId ?? preset ?? seams.newEnrolmentId(),
            enrolledAt: record?.enrolledAt ?? now,
            priorStartingValues: priors,
            wroteStartingKeys: wrote.sorted(),
            activatedLicence: activatedLicence)
        newRecord.profileURL = review.sourceURL ?? record?.profileURL
        newRecord.lastRenewedAt = now
        newRecord.lastRenewalAttempt = now
        newRecord.clockHighWater = max(record?.clockHighWater ?? now, now)
        newRecord.activatedLicenceCode = review.licenceToActivate
        newRecord.pendingPackId = pendingPack
        newRecord.heldStartingValues = held.isEmpty ? nil : held
        newRecord.heldDefaultVault = heldDefault
        newRecord.modelConfigId = record?.modelConfigId
        newRecord.modelSetupPending = record?.modelSetupPending
        // The same company's vaults stay; a move's went with the organisation it left.
        newRecord.companyVaults = leaving == nil ? record?.companyVaults : nil
        newRecord.lastWrittenStartingValues = lastWritten
        newRecord.profileGenerationHighWater = ProfileGenerationGate.raised(
            leaving == nil ? record?.profileGenerationHighWater : nil, by: review.profile.profileGeneration)
        reconcileModel(review.result.aiModel, organizationName: review.profile.organizationName,
                       sealedKey: seams.sealedModelKey(review.profile), record: &newRecord)
        seams.saveRecord(newRecord)
        record = newRecord
        profile = review.profile
        loadProblem = nil
        seams.installEnvelope(review.result, review.profile.organizationName)
        seams.syncCredentials(review.profile)
        evaluateLease()
        if let enrolment = seatEnrolment {
            // Plan JS P2: a seat-checked licence claims its seat now; nothing else does anything.
            let checkIn = seams.seatCheckIn
            Task { @MainActor in await checkIn(enrolment, true) }
        }
        return .success(())
    }

    /// The enrolment a seat is claimed for: this phone's enrolment in the profile in force.
    var seatEnrolment: DeviceSeatEnrolment? {
        guard let record, let profile, record.revoked != true else { return nil }
        return DeviceSeatEnrolment(profileId: profile.profileId, enrolmentId: record.enrolmentId)
    }

    /// The vaults a review may count as resolvable: those installed now, plus the default vault the
    /// profile names when it also names a pack or the company's vaults, which are expected to
    /// provide it. The default is written only once that vault is really here.
    private func resolvableIncludingExpected(_ profile: ConfigProfile) -> Set<String> {
        var ids = seams.resolvableVaultIds()
        if profile.vaultPack != nil || profile.companyVaults != nil, let vaultId = Self.namedDefaultVault(profile) {
            ids.insert(vaultId)
        }
        return ids
    }

    // MARK: - A default vault that isn't here yet (Plan NN §4)

    /// The default vault `profile` names, installed or not. As in the applier, an entry that isn't
    /// text, or isn't a default, names nothing.
    nonisolated static func namedDefaultVault(_ profile: ConfigProfile) -> String? {
        guard let entry = profile.settings[SettingKey.fieldAssistDefaultVaultId.rawValue],
              entry.disposition == ProfileDisposition.default.rawValue,
              case .string(let vaultId)? = entry.value, !vaultId.isEmpty else { return nil }
        return vaultId
    }

    /// Whether this phone has an enrolment that hasn't ended: in force, lapsed, stored with a
    /// profile that doesn't verify, or stored but unreadable. A revoked one has ended.
    var hasEnrolment: Bool {
        if let record { return record.revoked != true }
        return seams.hasUnreadableRecord()
    }

    /// The default vault the profile in force names. Nil on an unmanaged or revoked phone.
    var companyDefaultVaultId: String? {
        guard let profile, let record, record.revoked != true else { return nil }
        return Self.namedDefaultVault(profile)
    }

    /// The held default, while no other vault may stand in for it.
    var heldDefaultTakingPriority: JobVaultPolicy.HeldDefault? {
        guard profile != nil, let record, record.revoked != true, let hold = record.heldDefaultVault else { return nil }
        let name = SettingKey.fieldAssistDefaultVaultId.rawValue
        guard hold.takesPriority(stored: seams.readSetting(.fieldAssistDefaultVaultId),
                                 lastWritten: lastWrittenValues(record)[name],
                                 wroteBefore: record.wroteStartingKeys.contains(name)) else { return nil }
        return JobVaultPolicy.HeldDefault(vaultId: hold.vaultId, isExpected: isExpected(hold.vaultId))
    }

    /// A pack still to install may provide it; otherwise the company's list decides, once there is
    /// a verified list as new as the profile asks for. A vault neither will bring is never awaited.
    private func isExpected(_ vaultId: String) -> Bool {
        if record?.pendingPackId != nil { return true }
        guard profile?.companyVaults != nil else { return false }
        return seams.companyVaultListing(vaultId) != .notListed
    }

    /// The awaited vault's name, once the company's list gives one, and why it isn't here yet.
    func awaitedVault(_ vaultId: String) -> (name: String?, reason: String?) {
        let packError = record?.pendingPackId == nil ? nil : record?.packInstallError
        guard profile?.companyVaults != nil else { return (nil, packError) }
        switch seams.companyVaultListing(vaultId) {
        case .listed(let name, let status): return (name, status ?? packError)
        case .unknown(let problem): return (nil, problem ?? packError)
        case .notListed: return (nil, packError)
        }
    }

    /// The person chose a default vault. A default still waiting for its vault leaves it alone.
    func noteDefaultVaultChosen() {
        guard var current = record, current.heldDefaultVault != nil else { return }
        current.heldDefaultVault?.personChose = true
        guard current != record else { return }
        seams.saveRecord(current)
        record = current
    }

    /// Write the held default if its vault is here now. Checked after each company vault step, each
    /// pack install and any other change to the installed vaults, and at launch.
    func applyHeldDefaultVault() {
        guard profile != nil, var current = record, current.revoked != true else { return }
        landHeldDefaultVault(&current)
        guard current != record else { return }
        seams.saveRecord(current)
        record = current
    }

    private func landHeldDefaultVault(_ current: inout OrgEnrolmentRecord) {
        guard let hold = current.heldDefaultVault, seams.resolvableVaultIds().contains(hold.vaultId) else { return }
        var priors = current.priorStartingValues
        var wrote = Set(current.wroteStartingKeys)
        var lastWritten = lastWrittenValues(current)
        land(hold, priors: &priors, wrote: &wrote, lastWritten: &lastWritten)
        current.priorStartingValues = priors
        current.wroteStartingKeys = wrote.sorted()
        // Left unset when nothing was written, so a record from before ND still migrates whole.
        if current.lastWrittenStartingValues != nil || !lastWritten.isEmpty {
            current.lastWrittenStartingValues = lastWritten
        }
        current.heldDefaultVault = nil
    }

    /// What the profile last wrote here, worked out for a record from before that was kept.
    private func lastWrittenValues(_ record: OrgEnrolmentRecord) -> [String: ProfileValue] {
        record.lastWrittenStartingValues ?? StartingValueFollow.migratedLastWritten(
            wroteKeys: record.wroteStartingKeys,
            profileInForce: profile.map { ProfileApplier.apply(profile: $0, resolvableVaultIds: seams.resolvableVaultIds()).startingValues } ?? [:])
    }

    private func land(_ hold: HeldDefaultVault, priors: inout [String: ProfileValue], wrote: inout Set<String>,
                      lastWritten: inout [String: ProfileValue]) {
        let key = SettingKey.fieldAssistDefaultVaultId
        var single = ProfileApplier.Result()
        single.startingValues[key] = .string(hold.vaultId)
        switch hold.landing(stored: seams.readSetting(key)) {
        case .replace:
            writeStartingValues(single, onlyNewKeys: false, priors: &priors, wrote: &wrote, lastWritten: &lastWritten)
        case .follow:
            followStartingValues(single, priors: &priors, wrote: &wrote, lastWritten: &lastWritten)
        case .keep:
            // They may have chosen the company's earlier default again. Left as the last value
            // written, the next renewal would read that choice as one they never touched.
            if wrote.contains(key.rawValue) { lastWritten[key.rawValue] = .string(hold.vaultId) }
        }
    }

    /// A renewal's default vault: written or followed now if its vault is here, held if it isn't,
    /// and no longer held when the profile stops naming one.
    private func followDefaultVault(_ profile: ConfigProfile, record current: inout OrgEnrolmentRecord,
                                    priors: inout [String: ProfileValue], wrote: inout Set<String>,
                                    lastWritten: inout [String: ProfileValue]) {
        guard let vaultId = Self.namedDefaultVault(profile) else {
            current.heldDefaultVault = nil
            return
        }
        var hold = current.heldDefaultVault ?? HeldDefaultVault(
            vaultId: vaultId, storedWhenHeld: seams.readSetting(.fieldAssistDefaultVaultId),
            replacesEarlierChoice: false, personChose: false)
        hold.vaultId = vaultId
        if seams.resolvableVaultIds().contains(vaultId) {
            land(hold, priors: &priors, wrote: &wrote, lastWritten: &lastWritten)
            current.heldDefaultVault = nil
        } else {
            current.heldDefaultVault = hold
        }
    }

    /// At launch: carry over a default an older build was holding for a pack, or dropped because
    /// its vault wasn't here, then write it if the vault has arrived.
    private func restoreHeldDefaultVault(_ profile: ConfigProfile) {
        guard var current = record else { return }
        let key = SettingKey.fieldAssistDefaultVaultId
        if case .string(let vaultId)? = current.heldStartingValues?.removeValue(forKey: key.rawValue) {
            // That build wrote it over whatever was stored, so this does too.
            current.heldDefaultVault = current.heldDefaultVault ?? HeldDefaultVault(
                vaultId: vaultId, storedWhenHeld: seams.readSetting(key),
                replacesEarlierChoice: true, personChose: false)
            if current.heldStartingValues?.isEmpty == true { current.heldStartingValues = nil }
        } else if current.heldDefaultVault == nil, !current.wroteStartingKeys.contains(key.rawValue),
                  let vaultId = Self.namedDefaultVault(profile) {
            // Nothing says whether a stored value came before or after enrolment, so it stays.
            current.heldDefaultVault = HeldDefaultVault(vaultId: vaultId, storedWhenHeld: seams.readSetting(key),
                                                        replacesEarlierChoice: false, personChose: false)
        }
        landHeldDefaultVault(&current)
        guard current != record else { return }
        seams.saveRecord(current)
        record = current
    }

    // MARK: - The vault pack (Plan CT PR 3b)

    /// Install the pack the profile names, then write the starting values that were waiting for it.
    ///
    /// Called right after enrolment and again at launch and on every foreground until it succeeds. A
    /// failure is recorded, named on the managed row, and retried; the ceiling and the licence were in
    /// force from the moment the profile was applied, so nothing about the device's bounds waits on
    /// this download. The default vault is written only once a vault with that id resolves
    /// (`applyHeldDefaultVault`), so a pack that turns out to provide a different vault leaves the
    /// default where it was, rather than pointing it at nothing.
    func completePendingPack() async {
        guard let current = record, let packId = current.pendingPackId, current.revoked != true,
              current.lapseErasedAt == nil else { return }
        let outcome = await seams.installPack(packId)
        guard var latest = record, latest.enrolmentId == current.enrolmentId,
              latest.pendingPackId == packId else { return }
        switch outcome {
        case .failed(let reason):
            latest.packInstallError = reason
        case .installed:
            var ready = ProfileApplier.Result()
            for (name, value) in latest.heldStartingValues ?? [:] {
                guard let key = SettingKey(rawValue: name), key != .fieldAssistDefaultVaultId else { continue }
                ready.startingValues[key] = value
            }
            var priors = latest.priorStartingValues
            var wrote = Set(latest.wroteStartingKeys)
            var lastWritten = latest.lastWrittenStartingValues ?? [:]
            writeStartingValues(ready, onlyNewKeys: false, priors: &priors, wrote: &wrote, lastWritten: &lastWritten)
            latest.priorStartingValues = priors
            latest.wroteStartingKeys = wrote.sorted()
            latest.lastWrittenStartingValues = lastWritten
            latest.pendingPackId = nil
            latest.packInstallError = nil
            latest.heldStartingValues = nil
        }
        seams.saveRecord(latest)
        record = latest
        applyHeldDefaultVault()
    }

    /// Plan LR P1: a pack the profile names and the phone already has is brought up to the public
    /// catalog's version after a renewal — between jobs only, so nothing changes under an open one.
    /// A failure is named on the managed row and tried again at the next renewal.
    private func updateInstalledPack() async {
        guard let current = record, current.pendingPackId == nil, current.revoked != true,
              let packId = profile?.vaultPack?.packId, seams.activeJobId() == nil,
              let outcome = await seams.updatePack(packId) else { return }
        guard var latest = record, latest.enrolmentId == current.enrolmentId, latest.pendingPackId == nil else { return }
        switch outcome {
        case .installed: latest.packInstallError = nil
        case .failed(let reason): latest.packInstallError = reason
        }
        guard latest != record else { return }
        seams.saveRecord(latest)
        record = latest
    }

    /// Write the profile's starting values. Priors are recorded once, the first time a key is
    /// written — a renewal must not record the organisation's own earlier value as the person's —
    /// and a renewal writes only keys it has never written, so it does not undo what the person
    /// changed since.
    private func writeStartingValues(_ result: ProfileApplier.Result, onlyNewKeys: Bool,
                                     priors: inout [String: ProfileValue], wrote: inout Set<String>,
                                     lastWritten: inout [String: ProfileValue]) {
        for (key, value) in result.startingValues {
            let isNew = !wrote.contains(key.rawValue)
            if onlyNewKeys && !isNew { continue }
            if isNew {
                if let prior = seams.readSetting(key) { priors[key.rawValue] = prior }
                wrote.insert(key.rawValue)
            }
            seams.writeSetting(key, value)
            lastWritten[key.rawValue] = value
        }
    }

    /// Plan ND — a renewal's starting values: a default the person never touched follows the
    /// company, one they chose stays theirs (`StartingValueFollow`). Priors are still recorded only
    /// the first time a key is written, so removal puts back what the person had before enrolment.
    private func followStartingValues(_ result: ProfileApplier.Result, priors: inout [String: ProfileValue],
                                      wrote: inout Set<String>, lastWritten: inout [String: ProfileValue]) {
        for key in result.startingValues.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            guard let value = result.startingValues[key] else { continue }
            let name = key.rawValue
            let stored = seams.readSetting(key)
            let decision = StartingValueFollow.decide(profileValue: value, lastWritten: lastWritten[name],
                                                      wroteBefore: wrote.contains(name), stored: stored)
            switch decision {
            case .write(let new), .adopt(let new):
                if !wrote.contains(name) {
                    if let stored { priors[name] = stored }
                    wrote.insert(name)
                }
                if case .write = decision { seams.writeSetting(key, new) }
                lastWritten[name] = new
            case .keepPersonsChoice, .nothing:
                break
            }
        }
    }

    // MARK: - Company settings the person changed (Plan ND)

    /// The starting values the person set differently from the company's default, for the managed
    /// page. Values still waiting for the pack are not listed.
    var keptChoices: [StartingValueFollow.KeptChoice] {
        guard let profile, let record, record.revoked != true else { return [] }
        var company = ProfileApplier.apply(profile: profile, resolvableVaultIds: seams.resolvableVaultIds()).startingValues
        for name in (record.heldStartingValues ?? [:]).keys {
            if let key = SettingKey(rawValue: name) { company.removeValue(forKey: key) }
        }
        return StartingValueFollow.keptChoices(companyValues: company, stored: seams.readSetting)
    }

    /// *Use company default* on a kept choice: write the company's value, and let the key follow the
    /// company from here.
    func useCompanyDefault(_ key: SettingKey) {
        guard var current = record, current.revoked != true, let profile else { return }
        let company = ProfileApplier.apply(profile: profile, resolvableVaultIds: seams.resolvableVaultIds()).startingValues
        guard let value = company[key] else { return }
        var priors = current.priorStartingValues
        var wrote = Set(current.wroteStartingKeys)
        var lastWritten = current.lastWrittenStartingValues ?? [:]
        var single = ProfileApplier.Result()
        single.startingValues[key] = value
        writeStartingValues(single, onlyNewKeys: false, priors: &priors, wrote: &wrote, lastWritten: &lastWritten)
        current.priorStartingValues = priors
        current.wroteStartingKeys = wrote.sorted()
        current.lastWrittenStartingValues = lastWritten
        seams.saveRecord(current)
        record = current
    }

    /// The generation in force, for the managed page ("Company settings version 13").
    var profileGeneration: Int? { record?.profileGenerationHighWater }

    /// The generation waiting for the open job to close, if one is.
    var heldGeneration: Int? {
        guard let text = record?.heldProfileDocument,
              case .profile(let held)? = try? ProfileVerification.verify(text, keys: seams.verificationKeys) else { return nil }
        return held.profileGeneration
    }

    // MARK: - The organisation's AI model (Plan CT 3a)

    /// The model the profile in force names, checked. Nil when it names none it can use.
    var organizationModel: OrgAIModel? {
        profile?.aiModel.flatMap { try? OrgAIModel.resolve($0).get() }
    }

    /// The edition in force and how its administrator gets past it (Plan CT 3b). Nil on an
    /// unmanaged or revoked phone: a revocation lifts the organisation's rules, its view included.
    var adminPolicy: AdminPolicy? {
        guard let profile, record?.revoked != true else { return nil }
        return ProfileApplier.apply(profile: profile, resolvableVaultIds: []).adminPolicy
    }

    /// The profile names a model that still waits for its key or sign-in — the "administrator
    /// needs to finish setting up this phone" state.
    var needsModelSetup: Bool {
        guard let record, record.revoked != true else { return false }
        return record.modelSetupPending == true && organizationModel != nil
    }

    /// Bring the organisation's model config in line with the profile's `aiModel`.
    ///
    /// - The same provider as the config enrolment already made: the model, address and label
    ///   follow the profile and **the key stays** — a renewal that moves to a newer model needs no
    ///   one to re-enter anything.
    /// - A provider with nothing to enter (on-device): the config is made now.
    /// - A key provider whose key the company sealed into the profile (Plan ND decision 9): the
    ///   config is made now with that key, and a replaced key replaces the one in the config. A
    ///   profile that stops sealing one leaves the key in place until removal, as it leaves the model.
    /// - Otherwise the phone waits for the key, and the config already in place (if any) stays in
    ///   use meanwhile, so a technician is never dropped into a provider with no key.
    /// - A profile that stops naming a model changes nothing: the config stays until removal.
    private func reconcileModel(_ model: OrgAIModel?, organizationName: String, sealedKey: String?,
                                record: inout OrgEnrolmentRecord) {
        guard let model else {
            record.modelSetupPending = nil
            return
        }
        let companyKey = model.access == .key && sealedKey.map({ model.keyProblem($0) == nil }) == true ? sealedKey : nil
        var models = seams.loadModels()
        if let id = record.modelConfigId, let index = models.firstIndex(where: { $0.id == id }),
           models[index].provider == model.provider.rawValue {
            let updated = model.makeConfig(id: id, apiKey: companyKey ?? models[index].apiKey,
                                           organizationName: organizationName)
            if models[index] != updated {
                models[index].name = updated.name
                models[index].model = updated.model
                models[index].baseURL = updated.baseURL
                models[index].apiKey = updated.apiKey
                guard seams.saveModels(models) else { return }
            }
            record.modelSetupPending = nil
            return
        }
        if model.access == .onDevice {
            installModel(model, apiKey: "", organizationName: organizationName, record: &record)
        } else if let companyKey {
            installModel(model, apiKey: companyKey, organizationName: organizationName, record: &record)
        } else {
            record.modelSetupPending = true
        }
    }

    /// Run the model step again against the profile in force: the company secret has just been
    /// kept (an activation key's enrolment), so the key the profile seals can now be opened.
    func reconcileOrganizationModel() {
        guard var current = record, current.revoked != true, let profile,
              evaluateLease()?.isInForce == true else { return }
        reconcileModel(organizationModel, organizationName: profile.organizationName,
                       sealedKey: seams.sealedModelKey(profile), record: &current)
        guard current != record else { return }
        seams.saveRecord(current)
        record = current
    }

    /// Save the organisation's model with the key the person entered (or none, after a sign-in),
    /// make it the active model, and replace the config an earlier profile made. The caller has
    /// run `OrgAIModel.keyProblem` on the key.
    @discardableResult
    func completeModelSetup(apiKey: String) -> Bool {
        guard evaluateLease()?.isInForce == true else { return false }
        guard var current = record, current.revoked != true, let profile, let model = organizationModel else {
            return false
        }
        if model.access == .key && model.keyProblem(apiKey) != nil { return false }
        guard installModel(model, apiKey: apiKey, organizationName: profile.organizationName, record: &current) else {
            return false
        }
        seams.saveRecord(current)
        record = current
        return true
    }

    /// Returns false, with the record as it was, when the model could not be stored.
    @discardableResult
    private func installModel(_ model: OrgAIModel, apiKey: String, organizationName: String,
                              record: inout OrgEnrolmentRecord) -> Bool {
        var models = seams.loadModels()
        if let previous = record.modelConfigId { models.removeAll { $0.id == previous } }
        let config = model.makeConfig(id: seams.newModelConfigId(), apiKey: apiKey,
                                      organizationName: organizationName)
        models.append(config)
        guard seams.saveModels(models) else { return false }
        seams.setActiveModelId(config.id)
        record.modelConfigId = config.id
        record.modelSetupPending = nil
        return true
    }

    // MARK: - The lease (Plan CT PR 2b)

    /// Where the lease stands now, and lock or unlock the organisation's content to match.
    @discardableResult
    func evaluateLease() -> ProfileLease.Status? {
        guard var current = record, let profile else {
            leaseExpiryTask?.cancel()
            lease = nil
            contentLocked = false
            seams.withholdLicence(nil)
            return nil
        }
        let now = seams.now()
        let leaseDays = min(max(profile.leaseDays, ConfigProfile.leaseDaysRange.lowerBound),
                            ConfigProfile.leaseDaysRange.upperBound)
        let status = ProfileLease.status(leaseDays: leaseDays,
                                         lastRenewed: current.lastRenewedAt ?? current.enrolledAt,
                                         policyExpiry: profile.policyExpiry,
                                         clockHighWater: current.clockHighWater,
                                         revoked: current.revoked ?? false,
                                         now: now)
        if status != .clockWoundBack {
            current.clockHighWater = max(current.clockHighWater ?? now, now)
        }
        var lock = current.leaseLock ?? ProfileLease.Lock()
        let locked = lock.isLocked(status: status, activeJob: seams.activeJobId())
        current.leaseLock = lock
        if locked, let id = current.modelConfigId {
            let remaining = seams.loadModels().filter { $0.id != id }
            // Not stored: the id stays on the record, so the next look at the lease tries again.
            if seams.saveModels(remaining) {
                if seams.activeModelId() == id, let next = remaining.first { seams.setActiveModelId(next.id) }
                current.modelConfigId = nil
                current.modelSetupPending = organizationModel != nil ? true : nil
            }
        }
        // Plan CT PR 4: the organisation's opt-in — erase its content once the lease has been lapsed
        // this long without a renewal. Jobs are already closed when access locks.
        // No network is needed; the pack is reinstalled if a renewal is ever heard.
        var erasingForLapse: OrgEnrolmentRecord?
        if case .lapsed(let since) = status, locked, current.lapseErasedAt == nil,
           let days = profile.eraseAfterLapseDays, ConfigProfile.erasureDaysRange.contains(days),
           now >= since.addingTimeInterval(TimeInterval(days) * 86_400) {
            current.lapseErasedAt = now
            if let packId = profile.vaultPack?.packId { current.pendingPackId = packId }
            // The departure erases the company vaults this record names; the record then holds
            // none, so the renewal that brings the phone back installs them again (Plan LR).
            erasingForLapse = current
            current.companyVaults?.forgetInstalled()
        }
        if current != record {
            seams.saveRecord(current)
            record = current
        }
        lease = status
        contentLocked = locked
        seams.withholdLicence(locked && current.activatedLicence
                              ? (current.activatedLicenceCode ?? profile.licenceCode) : nil)
        if locked { seams.closeManagedAccess(current.enrolledAt) }
        leaseExpiryTask?.cancel()
        switch status {
        case .live(let end), .renewSoon(let end):
            let delay = max(0, end.timeIntervalSince(seams.now()))
            leaseExpiryTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                _ = self?.evaluateLease()
            }
        default: break
        }
        if let departing = erasingForLapse { seams.beginDeparture(.lapsed, departing, profile) }
        return status
    }

    /// Re-fetch the profile's URL and renew the lease, at most once a day unless `force`d.
    ///
    /// **Only a signed answer changes anything.** A fetch that fails — no signal, a timeout, a
    /// server error, a 404 from a host migration somebody got wrong — only fails to renew: an
    /// unsigned HTTP status is not a decision anybody made. A signed revocation document for this
    /// profile, or this enrolment's id in the profile's revoked list, revokes; the same profile,
    /// verified, renews.
    func renewIfDue(force: Bool = false) async {
        await renewProfileIfDue(force: force)
        // Plan LR: the company's vaults follow the profile they were listed in. The pass itself
        // decides whether there is anything to do: a new generation, or work still waiting.
        if isManaged { await seams.syncCompanyVaults(.routine) }
        // Plan JS P2: the seat lease rides the same pass, after any new licence the profile carried.
        if let enrolment = seatEnrolment { await seams.seatCheckIn(enrolment, force) }
    }

    /// What follows a successful `apply`, off the sheet: the profile's pack, if it names one, then
    /// the company's vaults and manuals. `apply` records a renewal attempt, so the next foreground's
    /// routine pass would not refetch the profile, and before this the vaults waited for the app to
    /// be backgrounded and brought back.
    func completeEnrolment() async {
        await completePendingPack()
        if isManaged { await seams.syncCompanyVaults(.enrolled) }
    }

    /// *Check for Updates* under *Managed by ⟨org⟩*: renew the profile now, then fetch the company's
    /// vault list whatever its generation, and install what is due.
    func checkForUpdates() async {
        await renewProfileIfDue(force: true)
        if isManaged { await seams.syncCompanyVaults(.checkForUpdates) }
        if let enrolment = seatEnrolment { await seams.seatCheckIn(enrolment, true) }
    }

    /// Store what the company vault pass found, for this enrolment only: an answer that arrives
    /// after the phone left or re-enrolled changes nothing.
    func saveCompanyVaults(_ state: CompanyVaultState, enrolmentId: String) {
        guard var current = record, current.enrolmentId == enrolmentId, current.revoked != true else { return }
        current.companyVaults = state
        if current != record {
            seams.saveRecord(current)
            record = current
        }
        // The pass saves after each step, so a default lands as soon as its vault does.
        applyHeldDefaultVault()
    }

    private func renewProfileIfDue(force: Bool) async {
        await completePendingPack()
        guard var current = record, let url = current.profileURL, let profile,
              current.revoked != true else {
            evaluateLease()
            return
        }
        let now = seams.now()
        let action = ProfileRefreshPolicy.action(trigger: force ? .forced : .routine,
                                                 lastFullAttempt: current.lastRenewalAttempt,
                                                 lastConditionalCheck: current.lastConditionalCheck,
                                                 knownGeneration: current.profileGenerationHighWater, now: now)
        let data: Data?
        switch action {
        case .skip:
            applyHeldProfileIfFree()
            evaluateLease()
            return
        case .conditional(let generation):
            current.lastConditionalCheck = now
            seams.saveRecord(current)
            record = current
            switch await seams.fetchIfChanged(url, generation) {
            case .document(let body):
                data = body
                // A whole copy came back: it is the lease's fetch too.
                if var latest = record, latest.enrolmentId == current.enrolmentId {
                    latest.lastRenewalAttempt = now
                    seams.saveRecord(latest)
                    record = latest
                }
            case .notModified:
                PrivacyLog.transfer(.companyProfile, .notModified, version: PrivacyToken(String(generation)))
                applyHeldProfileIfFree()
                evaluateLease()
                return
            case .unavailable:
                applyHeldProfileIfFree()
                evaluateLease()
                return
            }
        case .full:
            current.lastRenewalAttempt = now
            seams.saveRecord(current)
            record = current
            data = try? await seams.fetch(url)
        }

        // The phone may have been un-managed or re-enrolled while the fetch was out.
        guard record?.enrolmentId == current.enrolmentId, self.profile?.profileId == profile.profileId,
              let data, let text = String(data: data, encoding: .utf8),
              let document = try? ProfileVerification.verify(text, keys: seams.verificationKeys) else {
            applyHeldProfileIfFree()
            evaluateLease()
            return
        }
        switch document {
        case .revocation(let revocation) where revocation.profileId == profile.profileId:
            markRevoked()
        case .profile(let renewed) where renewed.profileId == profile.profileId:
            let highWater = record?.profileGenerationHighWater
            let verdict = ProfileGenerationGate.judge(incoming: renewed.profileGeneration, highWater: highWater)
            if verdict == .stale {
                // Nothing in an older copy is used: not its settings, not its revocations, not its lease.
                PrivacyLog.transfer(.companyProfile, .staleRefused,
                                    version: PrivacyToken(renewed.profileGeneration.map(String.init) ?? "none"))
                break
            }
            if (renewed.revokedEnrolmentIds ?? []).contains(current.enrolmentId) {
                markRevoked()
            } else if verdict == .newer, seams.activeJobId() != nil, record?.lapseErasedAt == nil {
                // A change the company made waits for the open job; the lease renews from it now.
                holdForJob(text, generation: renewed.profileGeneration)
            } else {
                renew(with: renewed, document: text)
                // A renewal after a lapse erasure reinstalls the pack now, not at the next pass.
                if record?.pendingPackId != nil { await completePendingPack() } else { await updateInstalledPack() }
            }
        default:
            break
        }
        evaluateLease()
    }

    /// Keep a verified newer generation until the open job closes, and renew the lease from it.
    private func holdForJob(_ document: String, generation: Int?) {
        guard var current = record else { return }
        current.heldProfileDocument = document
        current.lastRenewedAt = seams.now()
        current.leaseLock = nil
        seams.saveRecord(current)
        record = current
        PrivacyLog.transfer(.companyProfile, .held, version: PrivacyToken(generation.map(String.init) ?? "none"))
    }

    /// Apply a generation held for a job, once no job is open. It is verified again, and applied only
    /// if it is still at least the generation in force.
    func applyHeldProfileIfFree() {
        guard let current = record, let text = current.heldProfileDocument else { return }
        guard seams.activeJobId() == nil else { return }
        var cleared = current
        cleared.heldProfileDocument = nil
        seams.saveRecord(cleared)
        record = cleared
        guard current.revoked != true, let profile,
              case .profile(let held)? = try? ProfileVerification.verify(text, keys: seams.verificationKeys),
              held.profileId == profile.profileId,
              ProfileGenerationGate.judge(incoming: held.profileGeneration,
                                          highWater: current.profileGenerationHighWater) != .stale,
              !(held.revokedEnrolmentIds ?? []).contains(current.enrolmentId) else { return }
        let renewedAt = current.lastRenewedAt
        renew(with: held, document: text)
        // The held copy was fetched when the job was open; the lease runs from that fetch, not now.
        if var latest = record, let renewedAt {
            latest.lastRenewedAt = renewedAt
            seams.saveRecord(latest)
            record = latest
        }
    }

    private func markRevoked() {
        guard var current = record else { return }
        current.revoked = true
        current.heldDefaultVault = nil
        seams.saveRecord(current)
        record = current
        // A revoked administrator phone is no longer one — re-enrolling must not quietly restore it.
        seams.forgetAdminCard()
        // Plan CT PR 4: the firm's content goes, and its records go to it first.
        seams.beginDeparture(.revoked, current, profile)
        // Its rules lift with the revocation; its content stays locked (the lease is not in force).
        seams.clearEnvelope()
    }

    /// Apply a renewed copy of the same profile without asking: it is the organisation's own policy
    /// for a phone it already manages, so it may tighten, loosen or re-issue the licence — but it
    /// writes only starting values it has never written, so the person's own changes stand.
    private func renew(with renewed: ConfigProfile, document: String) {
        guard var current = record else { return }
        if let code = renewed.licenceCode, code != profile?.licenceCode {
            // A seat-checked phone's lease names the code in force; tell the seat check which code
            // this enrolment's lease belongs to before it is replaced, so the phone is not locked
            // until its next check-in (Plan JS P2 review follow-up).
            if let previous = seams.storedLicenceCode(), previous != code, let enrolment = seatEnrolment {
                seams.noteLicenceReplaced(previous, enrolment)
            }
            if (try? seams.activateLicence(code)) != nil {
                current.activatedLicence = true
                // The profile's own code is now the one in force, not a key entered by hand.
                current.activatedLicenceCode = nil
            }
        }
        let result = ProfileApplier.apply(profile: renewed, resolvableVaultIds: seams.resolvableVaultIds())
        // Values still waiting for the pack keep waiting: a renewal must not write them early.
        var writable = result
        if current.pendingPackId != nil {
            for name in (current.heldStartingValues ?? [:]).keys {
                if let key = SettingKey(rawValue: name) { writable.startingValues.removeValue(forKey: key) }
            }
        }
        // The default vault may be one that isn't here yet, so it has its own step below.
        writable.startingValues[.fieldAssistDefaultVaultId] = nil
        var priors = current.priorStartingValues
        var wrote = Set(current.wroteStartingKeys)
        var lastWritten = lastWrittenValues(current)
        followStartingValues(writable, priors: &priors, wrote: &wrote, lastWritten: &lastWritten)
        followDefaultVault(renewed, record: &current, priors: &priors, wrote: &wrote, lastWritten: &lastWritten)

        // The record is updated in place, so nothing a later phase added to it — the pack still
        // pending, the licence entered by hand — is lost on renewal.
        current.document = document
        current.priorStartingValues = priors
        current.wroteStartingKeys = wrote.sorted()
        current.lastWrittenStartingValues = lastWritten
        current.profileGenerationHighWater = ProfileGenerationGate.raised(current.profileGenerationHighWater,
                                                                          by: renewed.profileGeneration)
        current.heldProfileDocument = nil
        current.lastRenewedAt = seams.now()
        current.revoked = false
        current.leaseLock = nil
        if current.lapseErasedAt != nil {
            // Back in touch after a lapse erasure: the firm's again. Its pack is reinstalled by the
            // next pending-pack pass, and the records owed from the erasure stay.
            current.lapseErasedAt = nil
            seams.endLapseDeparture(current.enrolmentId)
        }
        reconcileModel(result.aiModel, organizationName: renewed.organizationName,
                       sealedKey: seams.sealedModelKey(renewed), record: &current)
        seams.saveRecord(current)
        record = current
        profile = renewed
        seams.installEnvelope(result, renewed.organizationName)
        // A replaced or removed Workiz key arrives here, silently.
        seams.syncCredentials(renewed)
    }

    // MARK: - An office's renewal and removal (Contracts/office-check-in.md)

    /// The office renewed this phone's binding in answer to a check-in, so the lease runs from
    /// now, on this phone's own clock: exactly what a re-fetched hosted profile does for a phone
    /// enrolled from one. `binding` is the renewed binding as the pairing gate verified it, for
    /// this enrolment; `OfficePairingService.renew(withResult:waiting:)` is the only caller, after
    /// it has committed that binding. The lease still ends at the earlier of `leaseDays` from now
    /// and the profile's own term. Returns false, changing nothing, for any other phone.
    func renewLease(officeBinding binding: OfficePeerBinding.Verified) -> Bool {
        guard var current = record, current.source == .office, current.revoked != true, profile != nil,
              current.enrolmentId == binding.payload.enrolmentID else { return false }
        current.lastRenewedAt = seams.now()
        current.leaseLock = nil
        seams.saveRecord(current)
        record = current
        evaluateLease()
        return true
    }

    /// The office removed this phone. `removal` verified against the administrator key of this
    /// phone's vendor-verified profile and names this enrolment, so it is treated exactly as a
    /// signed revocation heard from a hosted profile: the enrolment is revoked, the organisation's
    /// rules lift, its content stays locked, and the leaving rules take over what is still owed.
    /// An exact repeat changes nothing. Returns false for any other phone.
    func revoke(officeRemoval removal: OfficeCheckIn.VerifiedRemoval) -> Bool {
        guard let current = record, current.source == .office, let profile,
              profile.profileId == removal.payload.profileID,
              current.enrolmentId == removal.payload.enrolmentID else { return false }
        if current.revoked != true { markRevoked() }
        evaluateLease()
        return true
    }

    // MARK: - Removal

    /// Remove the profile: lift the ceiling, put back the person's own starting values, and clear
    /// the licence only if this profile put it there. The caller has already obtained the device
    /// owner's grant. (Erasing the organisation's content on the way out is Plan CT PR 4.)
    // MARK: - Device management (Plan ND P3)

    /// What became of a profile device management delivered.
    enum ManagedDeliveryOutcome: Equatable {
        /// A new enrolment, on a phone no company managed.
        case enrolled
        /// The managed layer won over another company's profile, which was left first. Reported.
        case moved(from: String)
        /// The company's profile in force, renewed from the delivery (or adopted as device-managed).
        case renewed
        /// A newer generation, held for the open job; the lease renewed from it.
        case held
        /// The delivery is the copy already in force.
        case unchanged
        /// The delivery revoked this phone.
        case revoked
        case refused(Refusal)
    }

    /// Whether `delivery` is what device management already put in force, so it need not be fetched
    /// or verified again: the same address (which then renews like a link), or the same document.
    func managedDeliveryIsInForce(_ delivery: ProfileDelivery) -> Bool {
        guard let current = record, current.source == .managedConfig, profile != nil else { return false }
        switch delivery {
        case .pointer(let url): return current.profileURL == url
        case .inline(let text): return current.document == text || current.heldProfileDocument == text
        }
    }

    /// A profile device management delivered: verified and applied without a review sheet, since
    /// the company's device management is the company's own decision for this phone. Verification
    /// and apply are the ones every other path uses.
    ///
    /// - The same company's profile keeps the enrolment in force, whatever path made it, and its
    ///   source becomes `.managedConfig`; it then renews exactly as a fetched copy does (the
    ///   generation gate, the hold for an open job, the follow rule).
    /// - Another company's profile wins (Plan CT precedence): the one in force is left first, as a
    ///   move, and the outcome says so.
    /// - An inline document has no address: the lease runs from each push of a new one.
    func receiveManagedDelivery(_ document: String, sourceURL: URL?,
                                enteredLicence: String? = nil) -> ManagedDeliveryOutcome {
        if let current = record, current.source == .managedConfig, profile != nil,
           current.document == document || current.heldProfileDocument == document,
           sourceURL == nil || sourceURL == current.profileURL {
            return .unchanged
        }
        let verified: ProfileVerification.Document
        do {
            verified = try ProfileVerification.verify(document, keys: seams.verificationKeys)
        } catch let failure as ProfileVerification.Failure {
            return .refused(.verification(failure))
        } catch {
            return .refused(.verification(.malformed))
        }
        let incoming: ConfigProfile
        switch verified {
        case .revocation(let revocation):
            guard let profile, revocation.profileId == profile.profileId, record?.revoked != true else {
                return .refused(.revocation)
            }
            markRevoked()
            evaluateLease()
            return .revoked
        case .profile(let profile):
            incoming = profile
        }

        if var current = record, let inForce = profile, inForce.profileId == incoming.profileId {
            guard current.revoked != true else { return .unchanged }
            let verdict = ProfileGenerationGate.judge(incoming: incoming.profileGeneration,
                                                      highWater: current.profileGenerationHighWater)
            if verdict == .stale {
                PrivacyLog.transfer(.companyProfile, .staleRefused,
                                    version: PrivacyToken(incoming.profileGeneration.map(String.init) ?? "none"))
                return .refused(.staleProfile)
            }
            if (incoming.revokedEnrolmentIds ?? []).contains(current.enrolmentId) {
                markRevoked()
                evaluateLease()
                return .revoked
            }
            current.source = .managedConfig
            if let sourceURL { current.profileURL = sourceURL }
            seams.saveRecord(current)
            record = current
            if verdict == .newer, seams.activeJobId() != nil, current.lapseErasedAt == nil {
                holdForJob(document, generation: incoming.profileGeneration)
                evaluateLease()
                return .held
            }
            renew(with: incoming, document: document)
            evaluateLease()
            return .renewed
        }

        switch review(document: document, source: .managedConfig, sourceURL: sourceURL,
                      enteredLicence: enteredLicence, allowingMove: true) {
        case .failure(let refusal):
            return .refused(refusal)
        case .success(let reviewed):
            switch apply(reviewed) {
            case .failure(let refusal): return .refused(refusal)
            case .success: return reviewed.move.map { .moved(from: $0.organizationName) } ?? .enrolled
            }
        }
    }

    /// Device management took its profile away, and `ManagedConfigAbsence` confirmed it: leave the
    /// company exactly as removal does (its records delivered first). Nothing else may call this —
    /// *Remove Profile* is still refused for a device-managed profile.
    @discardableResult
    func leaveDeviceManagement() -> Bool {
        guard let current = record, current.source == .managedConfig else { return false }
        leave(current, keepingPackFor: nil)
        return true
    }

    /// Whether an activation key's licence belongs to the company in force, so the company secret
    /// that came with it may be kept: the same licensee as the profile's own licence, or as the
    /// licence its enrolment activated.
    func acceptsCompanySecret(forLicence code: String) -> Bool {
        guard let profile, let current = record, current.revoked != true,
              let entered = try? LicenseService.decode(code: code, publicKeyBase64: seams.licenceKey) else {
            return false
        }
        for candidate in [profile.licenceCode, current.activatedLicenceCode, seams.storedLicenceCode()] {
            guard let candidate,
                  let payload = try? LicenseService.decode(code: candidate, publicKeyBase64: seams.licenceKey) else { continue }
            return payload.licensee == entered.licensee
        }
        return false
    }

    func remove() -> Result<Void, Refusal> {
        guard let current = record else { return .success(()) }
        guard current.source.isLocallyRemovable else { return .failure(.notRemovable) }
        leave(current, keepingPackFor: nil)
        return .success(())
    }

    /// Removal itself, shared by Remove Profile and a move. A move passes the profile it moves to:
    /// when that installs the same vault pack, the departure leaves the pack in place rather than
    /// erasing it from under the new enrolment.
    private func leave(_ current: OrgEnrolmentRecord, keepingPackFor next: ConfigProfile?) {
        // Plan JS P2: give the seat back while the licence naming the seat service is still stored.
        seams.releaseSeat()
        for name in current.wroteStartingKeys {
            guard let key = SettingKey(rawValue: name) else { continue }
            seams.writeSetting(key, current.priorStartingValues[name])
        }
        if current.activatedLicence,
           let code = current.activatedLicenceCode ?? profile?.licenceCode ?? storedProfileLicence(current),
           seams.storedLicenceCode() == code.trimmingCharacters(in: .whitespacesAndNewlines) {
            seams.clearLicence()
        }
        if let id = current.modelConfigId {
            var models = seams.loadModels()
            models.removeAll { $0.id == id }
            if seams.saveModels(models), seams.activeModelId() == id, let next = models.first { seams.setActiveModelId(next.id) }
        }
        seams.forgetAdminCard()
        // Removal is treated exactly as revocation, or removing would be the way to keep the
        // firm's manuals.
        var departing = profile
        if let packId = departing?.vaultPack?.packId, packId == next?.vaultPack?.packId {
            departing?.vaultPack = nil
        }
        seams.beginDeparture(.removed, current, departing)
        seams.saveRecord(nil)
        record = nil
        profile = nil
        loadProblem = nil
        lease = nil
        contentLocked = false
        seams.withholdLicence(nil)
        seams.clearEnvelope()
    }

    /// The licence inside a stored document that no longer verifies — read without trusting it,
    /// only to recognise the code this profile activated so removal can clear it.
    private func storedProfileLicence(_ record: OrgEnrolmentRecord) -> String? {
        let parts = record.document.split(separator: ".")
        guard let first = parts.first, let payload = Data(base64Encoded: String(first)),
              let decoded = try? ProfileVerification.decoder.decode(ConfigProfile.self, from: payload) else {
            return nil
        }
        return decoded.licenceCode
    }

    // MARK: - Production seams

    nonisolated static let recordKey = "orgProfileEnrolment"

    nonisolated static func loadStoredRecord() -> OrgEnrolmentRecord? {
        guard let data = UserDefaults.standard.data(forKey: recordKey) else { return nil }
        return try? ProfileVerification.decoder.decode(OrgEnrolmentRecord.self, from: data)
    }

    nonisolated static func saveStoredRecord(_ record: OrgEnrolmentRecord?) {
        guard let record, let data = try? ProfileVerification.encoder.encode(record) else {
            UserDefaults.standard.removeObject(forKey: recordKey)
            return
        }
        UserDefaults.standard.set(data, forKey: recordKey)
    }

    /// Starting-value keys are `UserDefaults` keys verbatim.
    nonisolated static func readDefaults(_ key: SettingKey) -> ProfileValue? {
        switch UserDefaults.standard.object(forKey: key.rawValue) {
        case let flag as Bool: return .bool(flag)
        case let text as String: return .string(text)
        case let list as [String]: return .strings(list)
        default: return nil
        }
    }

    nonisolated static func writeDefaults(_ key: SettingKey, _ value: ProfileValue?) {
        switch value {
        case .bool(let flag)?: UserDefaults.standard.set(flag, forKey: key.rawValue)
        case .string(let text)?: UserDefaults.standard.set(text, forKey: key.rawValue)
        case .strings(let list)?: UserDefaults.standard.set(list, forKey: key.rawValue)
        case nil: UserDefaults.standard.removeObject(forKey: key.rawValue)
        }
    }
}

// MARK: - Review copy

extension SettingKey {
    /// One line for a ceiling, as the review sheet shows it.
    var ceilingDescription: String {
        switch self {
        case .organizationFieldServiceRoute: return String(localized: "Your office connects to Workiz for you")
        case .organizationAllowsUnsignedVaults: return String(localized: "Vaults from a link must be signed")
        case .organizationRequiresSignedJobFiles: return String(localized: "Job files must be signed by your organisation")
        case .organizationRequiresCustomerSignOff: return String(localized: "Every job asks for the customer's signature")
        case .organizationForbidsCustomerTranscript: return String(localized: "Transcripts go only to the office addresses it set up")
        case .organizationForbidsJobRecording: return String(localized: "Jobs can't be recorded")
        case .organizationForbidsVanStock: return String(localized: "Van stock is off")
        case .organizationForbidsAddOns: return String(localized: "Add-ons are off")
        case .organizationForbidsCommunityAddOns: return String(localized: "Only signed add-ons can be installed")
        case .organizationAllowsOnlyOrganisationAddOns: return String(localized: "Only your organisation's add-ons can be installed")
        case .organizationForbidsSelfBuiltAddOns: return String(localized: "The assistant can't build add-ons")
        case .organizationRequiresBlurBeforeOfficeSync: return String(localized: "Faces must be blurred before a job recording goes to the office")
        case .organizationForbidsRecordingSyncOnCellular: return String(localized: "Job recordings are never sent over mobile data")
        case .organizationRequiresTableChecks: return String(localized: "A table read from a picture gives no value until it is checked")
        case .organizationRunsProceduresWithoutAssistant: return String(localized: "Procedures run without the assistant")
        case .privacyFilterEnabled: return String(localized: "Bystander face blur is always on")
        case .remoteInvokeObserveEnabled: return String(localized: "Remote status requests are off")
        case .remoteInvokeOutputEnabled: return String(localized: "Remote speak-and-display requests are off")
        case .remoteInvokeCaptureEnabled: return String(localized: "Remote camera, recording and transcript requests are off")
        #if AVENKIN_PHONE_ONLY
        case .mcpServerEnabled: return String(localized: "The MCP server is off")
        #else
        case .mcpServerEnabled: return String(localized: "The MCP glasses server is off")
        #endif
        case .agentModeEnabled: return String(localized: "Avenkin can't work on its own")
        case .aiConnectionCueEnabled: return String(localized: "Voice startup always says it is connecting to Avenkin AI")
        case .teamLearningReviewerDevice: return String(localized: "This phone can't approve team learnings")
        case .cloudDictationEnabled: return String(localized: "Cloud dictation is off")
        case .interpreterEnabled: return String(localized: "The spoken interpreter is off")
        case .instantReplayEnabled: return String(localized: "Instant Replay is off")
        case .preparedCardCustomerTexts: return String(localized: "My Day cards don't offer to text customers")
        case .conversationDigestsEnabled: return String(localized: "Notes of finished conversations are off")
        case .privateConversationsAllowed: return String(localized: "Private conversations are off")
        case .memoryImportAllowed: return String(localized: "Bringing memory from another assistant is off", comment: "Organisation profile summary line: the organisation does not allow memory to be imported from another AI assistant on its phones.")
        case .hipaaMode: return String(localized: "Medical Compliance mode is always on")
        case .hipaaLocalOnly: return String(localized: "Medical Compliance keeps every AI request on this phone")
        case .hipaaRetentionDays: return String(localized: "Medical Compliance keeps transcripts and recordings no longer than your organisation sets")
        default: return rawValue
        }
    }

    /// One line for organisation details the profile supplies.
    var ownedDescription: String {
        switch self {
        case .organizationDisplayName: return String(localized: "Its name on the customer sign-off sheet")
        case .organizationJobSigningKey: return String(localized: "The key its job files are signed with")
        case .organizationJobReportChannel: return String(localized: "Where a spoken \"send it\" goes")
        case .organizationReportRecipients: return String(localized: "Who job reports are addressed to")
        case .organizationReportTranscriptInternal: return String(localized: "Whether reports to the office carry the transcript")
        case .organizationAccentColor: return String(localized: "The app's accent colour")
        case .technicianFullName: return String(localized: "Your full name on reports")
        case .technicianID: return String(localized: "Your technician ID on internal reports")
        case .technicianDisplayName: return String(localized: "Your name, as your team sees it")
        case .organizationToolDefinitionsMode: return String(localized: "When the assistant looks up tool definitions on demand")
        case .organizationManualSearchModel: return String(localized: "The model Field Assist searches your manuals with")
        case .organizationExperts: return String(localized: "The experts you can call for help on a job")
        case .expertHandoverTranscript: return String(localized: "Whether a job sent to an expert carries the conversation")
        case .expertHandoverIncludesAddress: return String(localized: "Whether a job sent to its own staff experts carries the site's address")
        case .expertHandoverRetentionDays: return String(localized: "How long an expert's app keeps a job sent to them")
        case .customerReportShowsExpertTime: return String(localized: "Whether the customer's report shows an expert's time and name")
        case .organizationStockPlace: return String(localized: "Where stock is kept")
        case .organizationStockClinical: return String(localized: "Whether the stock list is a clinic's")
        case .organizationTeamLearningsInPortal: return String(localized: "Whether team learnings go to your company's administrator in the portal")
        case .organizationAllowsSupplierCards: return String(localized: "Whether a supplier's stock list may be added from the supplier's code on this phone")
        case .organizationAllowsReceivedTours: return String(localized: "Whether a tour somebody sends may be added on this phone")
        case .organizationAllowsNeuTTS: return String(localized: "Whether the on-device NeuTTS voice may be used on this phone")
        case .stockSystemEnabled: return String(localized: "Whether this phone connects to the business's stock system")
        case .stockSystemConnector: return String(localized: "Which stock system the business uses")
        case .stockSystemSendBack: return String(localized: "Whether parts used are sent back to the stock system")
        case .stockSystemAdjustmentReason: return String(localized: "The reason parts used are written off under")
        default: return rawValue
        }
    }

    /// One line for organisation details, with the value where the line says it: "Stock is kept
    /// in the store" (Plan MK §2). Every other key reads as `ownedDescription`.
    func ownedDescription(_ value: ProfileValue) -> String {
        switch (self, value) {
        case (.organizationStockPlace, .string(let raw)):
            return StockPlace.Kind(strict: raw).map(StockPlaceScreenText.profileSummary) ?? ownedDescription
        case (.organizationStockClinical, .bool(let clinical)):
            return StockPlaceScreenText.clinicalProfileSummary(clinical)
        default:
            return ownedDescription
        }
    }

    /// One line for a starting value.
    func startingValueDescription(_ value: ProfileValue) -> String {
        switch (self, value) {
        case (.fieldAssistEnabled, .bool(let on)): return on ? String(localized: "Field Assist is turned on") : String(localized: "Field Assist is turned off")
        case (.fieldAssistDefaultVaultId, .string(let id)): return String(localized: "Field Assist opens with the \(id) vault")
        case (.supportReportEmail, .string(let address)): return String(localized: "Support reports are emailed to \(address)")
        case (.accentColorName, .string): return String(localized: "The app starts in your organisation's accent colour")
        case (.refrigerationUnits, .string(let raw)):
            return RefrigerationUnits(encoded: raw).map { String(localized: "Refrigeration answers start in \($0.spokenList)") }
                ?? rawValue
        case (.fieldAssistDefaultTrades, .strings(let raw)):
            let trades = FieldTrade.known(raw)
            return trades.isEmpty
                ? String(localized: "Field Assist starts with no trade tiles")
                : String(localized: "Field Assist starts with the \(trades.map(\.title).joined(separator: " and ")) tiles")
        case (.fieldAssistDefaultMode, .string):
            // Whatever the profile names (`Config.fieldAssistStartingMode`).
            return String(localized: "Field Assist starts in AI-only mode")
        default: return rawValue
        }
    }
}

extension ProfileApplier.Drop.Reason {
    var explanation: String {
        switch self {
        case .unknownKey: return String(localized: "not a setting this version of the app lets a profile set")
        case .retired: return String(localized: "the feature it set is no longer in the app, so there is nothing to set")
        case .unreadableValue: return String(localized: "its value could not be read")
        case .wrongType: return String(localized: "its value is the wrong kind")
        case .wrongDirection: return String(localized: "a profile may only tighten this setting")
        case .unknownDisposition: return String(localized: "it says neither default nor ceiling")
        case .dispositionNotAllowed(let disposition):
            return disposition == .ceiling ? String(localized: "this setting cannot be locked") : String(localized: "this setting can only be locked")
        case .invalidValue(let problem): return problem
        }
    }
}
