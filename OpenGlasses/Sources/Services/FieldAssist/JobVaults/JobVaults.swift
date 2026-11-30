import Combine
import Foundation

/// Plan NN — reads what `JobVaultPolicy` needs and holds its answer for every way to start a job.
///
/// Reading decides nothing and stores nothing. The one write here is `choose`, which a person asks
/// for; the company's default is written by `OrgProfileManager`.
@MainActor
final class JobVaults: ObservableObject {

    struct Seams {
        var manifests: @MainActor () -> [VaultManifest] = { VaultRegistry.shared.allManifests }
        var isUnlocked: @MainActor (VaultManifest) -> Bool = { VaultRegistry.shared.isUnlocked($0) }
        var source: @MainActor (_ vaultId: String) -> JobVaultPolicy.Source = JobVaults.source
        var storedChoice: @MainActor () -> String? = { Config.fieldAssistDefaultVaultId }
        var storeChoice: @MainActor (String) -> Void = { Config.setFieldAssistDefaultVaultId($0) }
        var manager: @MainActor () -> OrgProfileManager = { .shared }
        var licence: @MainActor () -> JobVaultPhone.Licence = {
            JobVaultPhone.licence(code: LicenseService.shared.storedCode,
                                  publicKeyBase64: LicenseService.productionPublicKeyBase64,
                                  now: FieldAssistEntitlement.shared.clock())
        }
        var hasPersonalPurchase: @MainActor () -> Bool = {
            JobVaultPhone.hasPersonalPurchase(FieldAssistEntitlement.shared.provider.evidence().evidence,
                                              now: FieldAssistEntitlement.shared.clock())
        }
        var choiceIsLocked: @MainActor () -> Bool = { AdminGate.shared.lock(.fieldAssist).isLocked }
        var loadFallback: @MainActor () -> KeptFallbackVault.State? = { KeptFallbackVault.load() }
        var saveFallback: @MainActor (KeptFallbackVault.State) -> Void = { KeptFallbackVault.save($0) }
        var fieldAssistOn: @MainActor () -> Bool = { Config.fieldAssistEnabled }
    }

    static let shared = JobVaults()

    var seams: Seams

    init(seams: Seams = Seams()) {
        self.seams = seams
    }

    // MARK: - The decision

    /// Which rules this phone uses, and why.
    var phone: JobVaultPhone {
        JobVaultPhone(isEnrolled: seams.manager().hasEnrolment, licence: seams.licence(),
                      hasPersonalPurchase: seams.hasPersonalPurchase())
    }

    func decision() -> JobVaultPolicy.Decision {
        let manager = seams.manager()
        let decision = JobVaultPolicy.decide(.init(
            vaults: seams.manifests().map {
                .init(id: $0.id, source: seams.source($0.id), isUnlocked: seams.isUnlocked($0))
            },
            phone: phone.kind,
            storedChoice: seams.storedChoice(),
            heldDefault: manager.heldDefaultTakingPriority,
            companyDefault: manager.companyDefaultVaultId,
            keptFallback: seams.loadFallback() == .kept ? KeptFallbackVault.vaultId : nil,
            choiceIsLocked: seams.choiceIsLocked()))
        if self === Self.shared { Self.lastSettled.set(decision.selection.vaultId) }
        return decision
    }

    /// The vault new jobs start on, or nil when it isn't settled. What reads a default for anything
    /// but starting a job (a brief, dictation, trade tiles, the recorder) uses this, and none when
    /// there is none.
    var settledVaultId: String? { decision().selection.vaultId }

    /// The vaults this phone's lists show, locked ones included, in the registry's order.
    func listedManifests() -> [VaultManifest] { manifests(decision().listed) }

    /// The vaults a new job may start in.
    func jobVaults() -> [VaultManifest] { manifests(decision().usable) }

    private func manifests(_ ids: [String]) -> [VaultManifest] {
        let all = seams.manifests()
        return ids.compactMap { id in all.first { $0.id == id } }
    }

    func name(_ vaultId: String) -> String {
        seams.manifests().first { $0.id == vaultId }?.name ?? vaultId
    }

    /// The vault a job with no vault named starts on, or why none does.
    func vaultToStartOn() throws -> String {
        let decision = decision()
        guard let id = decision.selection.vaultId else { throw JobVaultRefusal(message(for: decision.selection)) }
        return id
    }

    // MARK: - Choosing

    /// The person chose the vault for new jobs. Refused while their organisation holds the choice,
    /// and for a vault no job may start in.
    @discardableResult
    func choose(_ vaultId: String) -> Bool {
        let current = decision()
        guard !current.choiceIsLocked, current.allows(vaultId) else { return false }
        objectWillChange.send()
        seams.storeChoice(vaultId)
        if vaultId != KeptFallbackVault.vaultId { seams.saveFallback(.notKept) }
        seams.manager().noteDefaultVaultChosen()
        return true
    }

    /// The installed vaults changed, whichever route brought or removed one.
    func vaultsDidChange() {
        objectWillChange.send()
        seams.manager().applyHeldDefaultVault()
    }

    /// Plan NN §6: record once whether this phone was using the old fallback. Run at launch, and
    /// again when the store has answered, which settles a phone that depended on it.
    func recordKeptFallback(purchasesRead: Bool) {
        let previous = seams.loadFallback()
        let next = KeptFallbackVault.decide(previous: previous, fieldAssistOn: seams.fieldAssistOn(),
                                            storedChoice: seams.storedChoice(), phone: phone,
                                            purchasesRead: purchasesRead)
        guard next != previous else { return }
        objectWillChange.send()
        seams.saveFallback(next)
    }

    // MARK: - Starts with no screen of their own

    /// Show the vault's name before a job starts from the tile or by voice. A screen that starts a
    /// job shows it already.
    func showVault(_ vaultId: String) {
        NoticeCenter.shared.post(String(localized: "Vault for this job: \(name(vaultId))"),
                                 severity: .advisory, source: .jobVault)
    }

    /// What `quick_action` answers instead of running the Field Assist tile, when the tile would
    /// start a job and no vault is settled. Nil for every other action.
    func tileRefusal(for action: QuickAction, sessions: FieldSessionService? = nil) -> String? {
        guard action.id == QuickAction.fieldAssist.id, Config.fieldAssistActive,
              (sessions ?? .shared).activeSession == nil, settledVaultId == nil else { return nil }
        return "No job was started. " + toolSummary()
    }

    // MARK: - A procedure started on the lens

    /// Start procedure `id` from the lens, in the open job or a new one. With no vault settled it
    /// starts nothing and says what to do, in the few words a lens has room for.
    func startProcedureFromLens(_ id: String, sessions: FieldSessionService,
                                showVault: (_ name: String) -> Void = { _ in }) throws {
        if sessions.activeSession == nil {
            let selection = decision().selection
            guard let vaultId = selection.vaultId else { throw JobVaultRefusal(lensMessage(for: selection)) }
            showVault(name(vaultId))
            try sessions.startSession(vaultId: vaultId, assetId: nil)
        }
        _ = try sessions.startProcedure(id: id)
    }

    // MARK: - Reading it

    static func source(_ vaultId: String) -> JobVaultPolicy.Source {
        if VaultRegistry.builtInManifest(id: vaultId) != nil { return .builtIn }
        if OrgProfileManager.shared.record?.companyVaults?.vaults[vaultId] != nil { return .company }
        return VaultImporter.installedPack(for: vaultId) == nil ? .imported : .pack
    }

    /// `shared.settledVaultId` for a reader that isn't on the main actor: the trade tiles and tool
    /// gating are built from wherever they are asked for. Off the main thread it is the last answer.
    nonisolated static func settledVaultIdAnywhere() -> String? {
        guard Thread.isMainThread else { return lastSettled.value }
        return MainActor.assumeIsolated { shared.settledVaultId }
    }

    private nonisolated static let lastSettled = LastSettled()

    private final class LastSettled: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: String?

        var value: String? {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }

        func set(_ value: String?) {
            lock.lock()
            defer { lock.unlock() }
            stored = value
        }
    }
}

/// A job that can't start because no vault is settled, in the words the person is shown.
struct JobVaultRefusal: LocalizedError, Equatable {
    let message: String

    init(_ message: String) { self.message = message }

    var errorDescription: String? { message }
}
