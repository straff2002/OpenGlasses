import Foundation

/// Plan NN §6 — the Refrigeration vault a Solo phone used because nothing was stored.
///
/// The app used to read a missing default as `refrigeration`. The first launch of the build that
/// stopped records, once, whether this phone was already relying on that. It is kept apart from the
/// default setting on purpose: it says "this phone already used Refrigeration" and not "somebody
/// chose it", so it never counts as a person's choice and means nothing on a company phone.
/// Choosing another vault ends it.
enum KeptFallbackVault {
    static let vaultId = "refrigeration"
    static let key = "fieldAssistKeptFallback"

    enum State: String, Equatable, Sendable {
        case kept
        case notKept
        /// Whether this is a Solo phone depends on a purchase the store hasn't answered for yet.
        case undecided
    }

    /// - Parameters:
    ///   - previous: what is recorded; nil only on this build's first launch.
    ///   - fieldAssistOn: Field Assist's own switch, as that first launch found it.
    static func decide(previous: State?, fieldAssistOn: Bool, storedChoice: String?,
                       phone: JobVaultPhone, purchasesRead: Bool) -> State {
        switch previous {
        case .kept, .notKept:
            return previous ?? .notKept
        case .undecided:
            // The switch was on when this was first asked; only the purchase was unknown.
            guard storedChoice == nil else { return .notKept }
        case nil:
            guard fieldAssistOn, storedChoice == nil else { return .notKept }
        }
        if phone.kind == .solo { return .kept }
        return phone.dependsOnPurchase && !purchasesRead ? .undecided : .notKept
    }

    static func load(_ defaults: UserDefaults = .standard) -> State? {
        defaults.string(forKey: key).flatMap(State.init(rawValue:))
    }

    static func save(_ state: State, _ defaults: UserDefaults = .standard) {
        defaults.set(state.rawValue, forKey: key)
    }
}
