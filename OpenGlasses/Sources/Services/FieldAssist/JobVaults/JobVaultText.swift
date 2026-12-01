import Foundation

/// What can be done about a phone with no vault settled for jobs (Plan NN §1–§2).
enum JobVaultAction: String, Identifiable, Sendable {
    case chooseAnother
    case addVault
    /// A licence-only phone's way into the same setup.
    case makeVault
    case setUpFirstVault
    case referenceVaults
    case checkForUpdates

    var id: String { rawValue }

    /// - Parameter managerIsLocked: the organisation locked the settings the vault manager is in.
    ///   A button here must not be a way past that lock.
    /// - Parameter canMakeVault: this phone's access includes vaults of its own. Without it, nothing
    ///   here leads to a vault it couldn't make or open.
    static func actions(for decision: JobVaultPolicy.Decision, managerIsLocked: Bool,
                        canMakeVault: Bool) -> [JobVaultAction] {
        let enrolled = decision.phone == .enrolled
        var actions: [JobVaultAction] = []
        switch decision.selection {
        case .use, .choose:
            return []
        case .waiting:
            if !decision.usable.isEmpty { actions.append(.chooseAnother) }
            actions.append(.checkForUpdates)
            return actions
        case .unavailable:
            if !decision.usable.isEmpty { actions.append(.chooseAnother) }
        case .none:
            break
        }
        if actions.isEmpty {
            switch decision.phone {
            case .enrolled:
                if !managerIsLocked { actions.append(.addVault) }
            case .licenceOnly:
                // It could be a customer's test phone or a sole trader's: both ways are there.
                if !managerIsLocked {
                    actions.append(.addVault)
                    if canMakeVault { actions.append(.makeVault) }
                }
            case .solo:
                if canMakeVault, !managerIsLocked { actions += [.setUpFirstVault, .addVault] }
                actions.append(.referenceVaults)
            }
        }
        if enrolled { actions.append(.checkForUpdates) }
        return actions
    }
}

extension JobVaults {

    /// Why no vault is settled, for the phone's screens and spoken answers. Empty when one is.
    func message(for selection: JobVaultPolicy.Selection) -> String {
        switch selection {
        case .use:
            return ""
        case .choose:
            return String(localized: "Choose a vault for this job.")
        case .waiting(let id):
            let awaited = seams.manager().awaitedVault(id)
            let line = awaited.name.map { String(localized: "Your company's vault, \($0), isn't on this phone yet.") }
                ?? String(localized: "Your company's vault isn't on this phone yet.")
            return [line, awaited.reason].compactMap { $0 }.joined(separator: " ")
        case .unavailable(let id, .locked):
            return String(localized: "\(name(id)) is locked. Unlock it under Settings → Field Assist before starting a job.")
        case .unavailable(let id, .missing):
            return String(localized: "The vault chosen for new jobs, \(name(id)), isn't on this phone.")
        case .unavailable(let id, .notForJobs):
            return String(localized: "\(name(id)) can't be used for jobs.")
        case .unavailable(let id, .notExpected):
            return String(localized: "Your company's default vault, \(name(id)), isn't available for this phone.")
        case .unavailable(_, .everyVaultLocked):
            return String(localized: "Every vault on this phone is locked. Unlock one under Settings → Field Assist before starting a job.")
        case .none:
            return String(localized: "Add a vault to start a job.")
        }
    }

    func lensMessage(for selection: JobVaultPolicy.Selection) -> String {
        if case .choose = selection { return String(localized: "Choose a vault on your phone") }
        return message(for: selection)
    }

    /// What `field_session` tells the model about the vaults a new job may use. English, like every
    /// tool result. A hidden vault is never named, and no list is given while nothing can start, so
    /// there is nothing for the model to put in place of the right one.
    func toolSummary() -> String {
        let decision = decision()
        let choices = seams.manifests().filter { decision.listed.contains($0.id) }.map { manifest in
            "• \(manifest.name) [\(manifest.id)]" + (seams.isUnlocked(manifest) ? "" : " (locked)")
        }
        let list = "Vaults for jobs:\n" + choices.joined(separator: "\n")
        switch decision.selection {
        case .use(let id):
            return decision.isWorkedOut
                ? "No default is set. New jobs use the only vault available: \(name(id)) [\(id)]. " + list
                : "Configured default for new jobs: \(name(id)) [\(id)]. " + list
        case .choose:
            return "No default vault is set. Ask the technician which vault to use for this job; never pick one for them. " + list
        case .waiting, .unavailable, .none:
            return "No job can start by voice now: \(message(for: decision.selection)) The technician can sort this out on the phone."
        }
    }
}
