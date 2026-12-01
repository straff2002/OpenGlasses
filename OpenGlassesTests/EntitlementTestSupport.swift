import Foundation
@testable import OpenGlasses

/// Grants Field Assist unconditionally at `tier` (enterprise by default, so "feature on" means every
/// capability). Feature tests that need the feature *on* say so with this, instead of writing a
/// global preference and relying on a gate to read it back. Pass `.solo` to state the solo condition.
struct AlwaysGrantedEntitlementProvider: FieldAssistEntitlementProvider {
    var tier: FieldAssistTier = .enterprise
    var expiration: Date?

    func evidence() -> FieldAssistEntitlementEvidenceSet {
        switch tier {
        case .personal:
            return FieldAssistEntitlementEvidenceSet(evidence: [
                .verifiedStoreProduct(productID: StoreKitService.myManualsMonthlyId, expiration: expiration)
            ])
        case .solo:
            return FieldAssistEntitlementEvidenceSet(evidence: [
                .verifiedStoreProduct(productID: "com.openglasses.field_assist", expiration: expiration)
            ])
        case .team, .enterprise:
            return FieldAssistEntitlementEvidenceSet(evidence: [
                .verifiedOrganizationLicense(licenseIDHash: "test-grant", expiration: expiration, tier: tier)
            ])
        }
    }
}

/// Denies unconditionally, with a stated reason.
struct DeniedEntitlementProvider: FieldAssistEntitlementProvider {
    var hasUnverifiableLicense = false

    func evidence() -> FieldAssistEntitlementEvidenceSet {
        FieldAssistEntitlementEvidenceSet(hasUnverifiableLicense: hasUnverifiableLicense)
    }
}

/// Returns a fixed evidence set — for stating an exact access condition (expired, forged, revoked).
struct StubEntitlementProvider: FieldAssistEntitlementProvider {
    let set: FieldAssistEntitlementEvidenceSet

    init(_ set: FieldAssistEntitlementEvidenceSet) { self.set = set }

    func evidence() -> FieldAssistEntitlementEvidenceSet { set }
}

extension StubEntitlementProvider {
    /// The store subscription condition: an active (or, with a past date, lapsed) monthly
    /// subscription — since Plan FS the store product that includes vaults of your own.
    static func subscriber(expiring: Date? = nil) -> StubEntitlementProvider {
        StubEntitlementProvider(FieldAssistEntitlementEvidenceSet(evidence: [
            .verifiedStoreProduct(productID: StoreKitService.fieldAssistMonthlyId, expiration: expiring)
        ]))
    }

    /// The *other* solo condition: the retired one-time unlock, which grants the bundled vaults and
    /// nothing else. This is what `AlwaysGrantedEntitlementProvider(tier: .solo)` also produces.
    static func retiredUnlock() -> StubEntitlementProvider {
        StubEntitlementProvider(FieldAssistEntitlementEvidenceSet(evidence: [
            .verifiedStoreProduct(productID: StoreKitService.fieldAssistId, expiration: nil)
        ]))
    }
}

/// Swap the shared entitlement in for the duration of a test, returning the previous provider so
/// `tearDown` can put it back. Kept explicit rather than automatic so a test that forgets to restore
/// is obvious in review.
enum EntitlementTestScope {
    /// The reference vaults recorded before the first `showReferenceVaults`, to put back.
    private static var savedReferenceVaults: (ids: [String]?, isSaved: Bool) = (nil, false)

    /// A Solo phone shows no built-in vault until its user adds it (Plan NN). These tests are about
    /// jobs in one, so the phone has added all three; the list itself has tests of its own.
    static func showReferenceVaults() {
        let defaults = UserDefaults.standard
        if !savedReferenceVaults.isSaved {
            savedReferenceVaults = (defaults.stringArray(forKey: ReferenceVaults.key), true)
        }
        ReferenceVaults.save(["refrigeration", "it_network", "electrical"], defaults)
    }

    static func grant(tier: FieldAssistTier = .enterprise) -> FieldAssistEntitlementProvider {
        showReferenceVaults()
        let previous = FieldAssistEntitlement.shared.provider
        FieldAssistEntitlement.shared.provider = AlwaysGrantedEntitlementProvider(tier: tier)
        return previous
    }

    static func restore(_ provider: FieldAssistEntitlementProvider) {
        if savedReferenceVaults.isSaved {
            if let ids = savedReferenceVaults.ids { UserDefaults.standard.set(ids, forKey: ReferenceVaults.key) }
            else { UserDefaults.standard.removeObject(forKey: ReferenceVaults.key) }
            savedReferenceVaults = (nil, false)
        }
        FieldAssistEntitlement.shared.provider = provider
        FieldAssistEntitlement.shared.clock = Date.init
        #if DEBUG
        FieldAssistEntitlement.shared.setInternalDeveloperGrant(false)
        #endif
    }
}
