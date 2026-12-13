import Foundation

/// What the Custom Vaults screen shows about importing a vault of your own: whether the button
/// works, and the sentence under it when it does not.
///
/// Pure over the capability check, so every state renders in a test without StoreKit, a receipt or
/// a stored code — and so the screen and the importer can never disagree about who may ingest a
/// manual, because both ask the same capability.
enum CustomVaultGateState: Equatable {
    /// Import is available.
    case allowed
    /// Field Assist without vaults of your own: a solo-tier licence. A shipped licence code is never
    /// below team (`LicenseService`), so this is reachable only from a test's solo evidence today.
    case bundledOnly
    /// Every piece of evidence has lapsed. Installed vaults stay readable and removable.
    case lapsed(Date)
    /// A stored licence code did not verify.
    case unverifiableLicence
    /// A seat-checked licence holds no live seat on this phone (Plan JS P2). Installed vaults stay
    /// readable and removable, as for a lapse.
    case seatUnavailable(DeviceSeatHold)
    /// No entitlement at all.
    case locked

    static func resolve(_ check: FieldAssistCapabilityCheck) -> CustomVaultGateState {
        switch check {
        case .granted: return .allowed
        // Holding something without Field Assist — My Manuals alone — is not "bundled only": that
        // person has no reference vaults either, so they see the plain Field Assist line.
        case .notIncluded(let held): return held.contains(.fieldWork) ? .bundledOnly : .locked
        case .denied(.expired(let date)): return .lapsed(date)
        case .denied(.unverifiableLicense): return .unverifiableLicence
        case .denied(.seatUnavailable(let hold)): return .seatUnavailable(hold)
        case .denied(.noEvidence): return .locked
        }
    }

    /// Resolve straight from the app's entitlement. The one call a screen makes.
    @MainActor
    static func current(_ entitlement: FieldAssistEntitlement = .shared) -> CustomVaultGateState {
        resolve(entitlement.check(.ownVaults))
    }

    var allowsImport: Bool { self == .allowed }

    /// The sentence shown under a disabled import button, or nil when there is nothing to explain.
    var explanation: String? {
        switch self {
        case .allowed: return nil
        case .bundledOnly: return FieldAssistPaywallCopy.bundledVaultsOnly
        case .lapsed: return FieldAssistPaywallCopy.ownVaultsLapsed
        case .unverifiableLicence: return FieldAssistPaywallCopy.unverifiable
        case .seatUnavailable(let hold): return hold.message
        case .locked: return FieldAssistPaywallCopy.ownVaultsLocked
        }
    }
}
