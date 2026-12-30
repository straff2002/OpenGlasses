import Foundation

/// Plan PM P0 — a new install in the EEA starts with Blur Bystander Faces on.
///
/// The wearer can turn it off like any other time. Nothing else changes: a phone that already had
/// Avenkin keeps what it had, and so does a new install anywhere else.
///
/// The App Store country arrives a moment after launch, so this is two steps. `noteLaunch` marks a
/// new install before anything writes a preference; `settle` decides once the country is known. The
/// mark outlives the process, so a first launch that ends early is decided at the next one.
enum BystanderBlurRegionDefault {

    /// Present on a new install until its default has been decided.
    static let pendingKey = "bystanderBlurRegionDefaultPending"

    /// No preference from an earlier launch. A delete and reinstall counts: its choice went with it.
    static func isNewInstall(_ provenance: Config.LaunchProvenance) -> Bool {
        !provenance.hasCompletedOnboarding && !provenance.hasLongLivedDefaults
    }

    /// The App Store country decides. The phone's own region is asked only when there is none, as
    /// on TestFlight or with the App Store signed out.
    static func startsOn(storefront: String?, phoneRegion: String?) -> Bool {
        MarketAvailabilityPolicy.isEEA(storefront ?? phoneRegion)
    }

    static func noteLaunch(_ provenance: Config.LaunchProvenance, defaults: UserDefaults = .standard) {
        guard isNewInstall(provenance) else { return }
        defaults.set(true, forKey: pendingKey)
    }

    static func isPending(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: pendingKey)
    }

    /// Decide it, once. Returns whether the blur was turned on. A choice made in the meantime wins.
    ///
    /// Writes the phone's own value, not through `Config`'s setter: an organisation's pin sits over
    /// it, and the phone's value is what is left when the organisation goes.
    @discardableResult
    static func settle(storefront: String?,
                       phoneRegion: String? = Locale.current.region?.identifier,
                       defaults: UserDefaults = .standard) -> Bool {
        guard isPending(defaults: defaults) else { return false }
        defaults.removeObject(forKey: pendingKey)
        guard defaults.object(forKey: Config.privacyFilterKey) == nil,
              startsOn(storefront: storefront, phoneRegion: phoneRegion) else { return false }
        defaults.set(true, forKey: Config.privacyFilterKey)
        return true
    }
}
