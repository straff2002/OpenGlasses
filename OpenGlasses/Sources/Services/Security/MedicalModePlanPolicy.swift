import Foundation

/// Medical Compliance is an add-on on top of Standard (owner 2026-12-30): turning the mode on needs
/// Standard, or a plan that includes it (Field Assist, an organisation's licence or profile).
///
/// Only turning it on. A plan that lapses never turns the mode off: that would drop the app lock and
/// send clinical records back to the cloud tools because a payment failed. Pure.
enum MedicalModePlanPolicy {
    /// Whether the switch can be used: always to turn the mode off, and with a base plan to turn it on.
    static func switchEnabled(isOn: Bool, managed: Bool, hasBasePlan: Bool) -> Bool {
        !managed && (isOn || hasBasePlan)
    }

    /// The line under the switch, or nil when the base plan is held or an organisation decides.
    static func note(isOn: Bool, managed: Bool, hasBasePlan: Bool) -> String? {
        guard !managed, !hasBasePlan else { return nil }
        return isOn
            ? String(localized: "Standard has ended. Medical Compliance stays on so your clinical records stay protected. If you turn it off, you'll need Standard to turn it on again.")
            : String(localized: "Medical Compliance needs Standard. Subscribe to Standard to turn it on.")
    }

    /// Said on the purchase screen in place of Subscribe.
    static var purchaseNote: String {
        String(localized: "Medical Compliance is an add-on to Standard. Subscribe to Standard first, then add Medical Compliance here.")
    }
}
