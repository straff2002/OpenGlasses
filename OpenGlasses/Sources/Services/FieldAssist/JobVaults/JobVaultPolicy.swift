import Foundation

/// Plan NN — which vaults a new job may use on this phone, and which one it starts on.
///
/// Every picker and every way to start a job asks this one function: the Job tab, the Field Assist
/// tab and tile, settings, upcoming jobs, `field_session` and a procedure started on the lens. It is
/// pure and **it never stores anything**. A default it works out must stay unstored: a stored value
/// is the person's choice to `StartingValueFollow`, and the company's default could then never
/// replace it.
///
/// It decides new jobs only. Open, paused and past jobs, manuals, reviews and exports find any vault
/// through `VaultRegistry.allManifests`.
enum JobVaultPolicy {

    /// Never job vaults, whatever is stored or named. Each has its own editor in Settings.
    static let neverJobVaults: Set<String> = ["health", "notes"]

    /// Where a vault came from.
    enum Source: Equatable, Sendable {
        /// Compiled into the app.
        case builtIn
        /// Delivered by the company (Plan LR).
        case company
        /// A signed pack.
        case pack
        /// Imported or made on this phone.
        case imported
    }

    /// Which rules the phone uses (`JobVaultPhone`).
    enum Phone: Equatable, Sendable {
        /// Enrolled with an organisation, lapsed or not.
        case enrolled
        /// A verified organisation licence code, and no enrolment.
        case licenceOnly
        case solo

        /// Hide the built-in vaults that nobody chose, whatever Reference vaults says.
        var usesCompanyRules: Bool { self != .solo }
    }

    struct Vault: Equatable, Sendable {
        let id: String
        let source: Source
        let isUnlocked: Bool
    }

    /// The company's default, not on the phone yet, where it comes before any other vault
    /// (`HeldDefaultVault.takesPriority`).
    struct HeldDefault: Equatable, Sendable {
        let vaultId: String
        /// False once the company no longer lists it, so nothing waits for it.
        let isExpected: Bool
    }

    struct Input: Equatable, Sendable {
        /// Every vault on the phone, in the registry's order.
        var vaults: [Vault]
        var phone: Phone
        /// The stored choice: the person's, or the company's default once it has been written.
        var storedChoice: String?
        var heldDefault: HeldDefault?
        /// The vault the company's profile in force names, whether or not it is the choice.
        var companyDefault: String?
        /// The built-in vault this phone used through the old fallback (`KeptFallbackVault`).
        var keptFallback: String?
        /// The built-in vaults a Solo phone shows (`ReferenceVaults`). A company phone ignores it.
        var referenceVaults: Set<String> = []
        /// The organisation locked Field Assist's settings, so the choice isn't the technician's.
        var choiceIsLocked: Bool = false
    }

    enum Unavailable: Equatable, Sendable {
        case locked
        case missing
        /// `health` or `notes`, stored by a picker that used to list them.
        case notForJobs
        /// The company's default, which it no longer lists for this phone.
        case notExpected
        /// Nothing is chosen, and every vault is locked.
        case everyVaultLocked
    }

    enum Selection: Equatable, Sendable {
        /// New jobs start on this vault.
        case use(String)
        /// Several can be used and none is chosen: the technician chooses for each job.
        case choose([String])
        /// The company's vault hasn't arrived. No other vault stands in for it.
        case waiting(String)
        case unavailable(String, Unavailable)
        /// There is no vault to offer.
        case none

        /// The vault new jobs start on, when it is settled.
        var vaultId: String? {
            if case .use(let id) = self { return id }
            return nil
        }

        /// The technician chooses for this job.
        var mustChoose: Bool {
            if case .choose = self { return true }
            return false
        }

        /// No vault can be used until something changes: each has a reason to show.
        var isBlocked: Bool { vaultId == nil && !mustChoose }
    }

    struct Decision: Equatable, Sendable {
        /// The vaults this phone's lists show for jobs, locked ones included.
        let listed: [String]
        /// The vaults a new job may start in. Empty while the choice is locked and can't be used.
        let usable: [String]
        let selection: Selection
        let phone: Phone
        let choiceIsLocked: Bool
        /// The choice in force: stored, or kept from the old fallback. Nil for a default worked out.
        let choice: String?

        func allows(_ vaultId: String) -> Bool { usable.contains(vaultId) }

        /// The only usable vault, in use without anybody having chosen it.
        var isWorkedOut: Bool { selection.vaultId != nil && choice == nil }
    }

    static func decide(_ input: Input) -> Decision {
        var seen = Set<String>()
        // Only the built-in vaults are ever hidden, and never one chosen here or named by the company.
        var shownBuiltIns = Set([input.storedChoice, input.companyDefault].compactMap { $0 })
        if !input.phone.usesCompanyRules {
            shownBuiltIns.formUnion(input.referenceVaults)
            if let kept = input.keptFallback { shownBuiltIns.insert(kept) }
        }
        let offered = input.vaults.filter { vault in
            guard !neverJobVaults.contains(vault.id), seen.insert(vault.id).inserted else { return false }
            return vault.source != .builtIn || shownBuiltIns.contains(vault.id)
        }
        let usable = offered.filter(\.isUnlocked).map(\.id)
        // The kept fallback never counts on a company phone.
        let choice = input.storedChoice ?? (input.phone == .solo ? input.keptFallback : nil)
        let selection = select(input, offered: offered, usable: usable, choice: choice)

        // A locked choice that can't be used isn't the technician's to get round.
        let blocked: Bool
        switch selection {
        case .waiting, .unavailable: blocked = input.choiceIsLocked
        case .use, .choose, .none: blocked = false
        }
        return Decision(listed: offered.map(\.id), usable: blocked ? [] : usable, selection: selection,
                        phone: input.phone, choiceIsLocked: input.choiceIsLocked, choice: choice)
    }

    private static func select(_ input: Input, offered: [Vault], usable: [String], choice: String?) -> Selection {
        if let held = input.heldDefault {
            return held.isExpected ? .waiting(held.vaultId) : .unavailable(held.vaultId, .notExpected)
        }
        if let choice {
            if neverJobVaults.contains(choice) { return .unavailable(choice, .notForJobs) }
            guard let vault = offered.first(where: { $0.id == choice }) else { return .unavailable(choice, .missing) }
            return vault.isUnlocked ? .use(choice) : .unavailable(choice, .locked)
        }
        if usable.count == 1 { return .use(usable[0]) }
        if !usable.isEmpty { return .choose(usable) }
        if let first = offered.first { return .unavailable(first.id, .everyVaultLocked) }
        return .none
    }
}
