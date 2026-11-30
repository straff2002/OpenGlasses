import Foundation

/// Plan NN §2 — which rules this phone uses for its job vaults, from three facts: an enrolment, a
/// verified licence code, and a personal purchase.
///
/// Never from a seat count, a tier or a licensee's name. A signed code doesn't say whether it is a
/// customer's test phone or a sole trader's, so a phone with a code and no enrolment is
/// licence-only and its empty state works for both.
struct JobVaultPhone: Equatable, Sendable {

    /// The stored organisation licence code, once its signature and feature have verified.
    enum Licence: Equatable, Sendable {
        case none
        case inForce
        /// It still counts until it is removed, except beside a personal purchase (`kind`).
        case expired
    }

    /// An enrolment that hasn't ended: in force, lapsed, or stored but unreadable just now.
    var isEnrolled: Bool
    var licence: Licence
    /// A Field Assist subscription or the one-time unlock, in force. My Manuals isn't one.
    var hasPersonalPurchase: Bool

    var kind: JobVaultPolicy.Phone {
        if isEnrolled { return .enrolled }
        switch licence {
        case .none: return .solo
        case .inForce: return .licenceOnly
        // An old test code can't hide what the phone's owner has bought.
        case .expired: return hasPersonalPurchase ? .solo : .licenceOnly
        }
    }

    /// Whether the answer still depends on purchases the app hasn't read since launch.
    var dependsOnPurchase: Bool { !isEnrolled && licence == .expired && !hasPersonalPurchase }

    /// The code's signed expiry, read the way the entitlement evaluator reads it: exclusive.
    static func licence(code: String?, publicKeyBase64: String, now: Date) -> Licence {
        guard let code, let payload = try? LicenseService.decode(code: code, publicKeyBase64: publicKeyBase64) else {
            return .none
        }
        guard let expires = payload.expires else { return .inForce }
        return expires <= now ? .expired : .inForce
    }

    static func hasPersonalPurchase(_ evidence: [FieldAssistEntitlementEvidence], now: Date) -> Bool {
        evidence.contains { piece in
            guard case .verifiedStoreProduct(_, let expiration) = piece else { return false }
            if let expiration, expiration <= now { return false }
            return FieldAssistCapability.capabilities(for: piece).contains(.fieldWork)
        }
    }
}
