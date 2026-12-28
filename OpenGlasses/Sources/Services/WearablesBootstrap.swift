import Foundation
#if !AVENKIN_PHONE_ONLY
import MWDATCore
#endif
/// Single owner of `Wearables.configure()`, configuring **on demand at the point of use**.
///
/// # Why this exists
///
/// MWDAT answers *any* `Wearables.shared` access with `fatalError` when the SDK was never
/// configured — not a throw, so there is nothing to catch:
///
/// ```
/// MWDATCore/Wearables.swift: Fatal error: Call `configure()` before attempting to access Wearables!
/// ```
///
/// Configuration used to be gated on `Config.hasCompletedOnboarding`, which was standing in for
/// "the SDK is configured". Those two facts can diverge, and did: onboarding is only *shown* when
/// `Config.needsOnboarding`, which additionally requires that no API key is saved. Save a key
/// before finishing onboarding and neither holds — onboarding stops appearing, nothing calls
/// `configure()`, there is no in-app route back to onboarding, and the first `Wearables.shared`
/// touch kills the process. Tapping Connect was fatal.
///
/// So don't derive it from a flag. Configure where the SDK is actually used, once, and report
/// whether it worked. Callers that can't proceed without it degrade to "Meta SDK not registered",
/// which is the honest state, rather than trapping.
///
/// The deferral this replaces existed for a real reason — `configure()` triggers the Bluetooth
/// permission prompt, and we don't want that on first launch before the user has reached for the
/// glasses. On-demand configuration preserves that: the prompt still waits until something actually
/// needs the SDK. It just no longer depends on two flags staying in sync.
@MainActor
enum WearablesBootstrap {

    struct RegistrationSnapshot { let rawValue: Int }

    static var registrationSnapshot: RegistrationSnapshot {
        #if !AVENKIN_PHONE_ONLY
        guard isConfigured else { return RegistrationSnapshot(rawValue: 0) }
        return RegistrationSnapshot(rawValue: Wearables.shared.registrationState.rawValue)
        #else
        return RegistrationSnapshot(rawValue: 0)
        #endif
    }

    /// Whether `configure()` has succeeded. `false` also covers "not attempted yet" — callers
    /// should go through ``ensureConfigured()`` rather than reading this to decide.
    private(set) static var isConfigured = false

    /// Whether we have already tried. `configure()` runs at most once per process: a second call
    /// is not a supported recovery path, and retrying on every access would re-prompt.
    private static var didAttempt = false

    /// Why configuration failed, for diagnostics surfaces. `nil` before the first attempt and
    /// after a successful one.
    private(set) static var failureReason: String?

    /// Configure the SDK if it hasn't been configured yet, and report whether it is usable.
    ///
    /// Safe to call from anywhere, repeatedly, including paths that may run before onboarding.
    /// Call this before touching `Wearables.shared` — the return value is the permission to.
    @discardableResult
    static func ensureConfigured() -> Bool {
        // Plan JE: the store copy offers no glasses, so the SDK is never configured there — no
        // Bluetooth prompt, no call to Meta, and every glasses path degrades to "unavailable" with
        // a reason that says so. Not counted as an attempt: nothing was tried.
        guard GlassesSupportPolicy.isSupported else {
            failureReason = GlassesSupportPolicy.unavailableReason()
            return false
        }
        if didAttempt { return isConfigured }
        didAttempt = true
        #if !AVENKIN_PHONE_ONLY
        // Before configure(), so the SDK's analytics uploader can never win a race with it.
        // The Info.plist opt-out is what should stop those uploads; this is the backstop that
        // makes it true in code we own. See MetaTelemetryBlock.
        MetaTelemetryBlock.install()
        // Plan HW P1. The SDK keeps a log file in our container with no timestamps in it, so
        // how long it is *now*, before the SDK can write, is what later tells this launch's
        // lines from an older one's. Asks the file its length and reads none of it.
        GlassesTransportProbe.shared.markLaunch()
        do {
            try Wearables.configure()
            isConfigured = true
            failureReason = nil
            PrivacyLog.device(.sdk, .configured)
        } catch {
            isConfigured = false
            // Kept for the on-screen diagnostics surfaces, which the wearer opens deliberately.
            // The device log gets the bounded summary instead: a configure() failure's
            // description names the bundle, the app id and the credential it rejected.
            failureReason = error.localizedDescription
            PrivacyLog.device(.sdk, .unavailable, error: SafeErrorSummary(error))
        }
        #endif
        return isConfigured
    }

    /// One-line state for diagnostics/debug surfaces.
    static var statusDescription: String {
        if !GlassesSupportPolicy.isSupported { return "not in this version (phone-only build)" }
        if isConfigured { return "configured" }
        if let failureReason { return "unavailable — \(failureReason)" }
        return "not configured"
    }

    /// Thrown by callers that cannot degrade any further than "no glasses".
    struct Unavailable: LocalizedError {
        let reason: String?
        var errorDescription: String? {
            #if AVENKIN_PHONE_ONLY
            return reason ?? GlassesSupportPolicy.unavailableReason()
            #else
            guard let reason else { return String(localized: "Meta SDK not registered") }
            return String(localized: "Meta SDK not registered — \(reason)", comment: "The value says why.")
            #endif
        }
    }

    /// Configure, or throw a readable error. For throwing entry points that have no fallback.
    static func requireConfigured() throws {
        guard ensureConfigured() else { throw Unavailable(reason: failureReason) }
    }

    #if DEBUG
    /// Reset for tests. Never call from app code — `configure()` is not re-entrant in production.
    static func resetForTesting() {
        isConfigured = false
        didAttempt = false
        failureReason = nil
    }
    #endif
}
