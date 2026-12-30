import XCTest
@testable import OpenGlasses

/// Plan PM P0 — a new install in the EEA starts with Blur Bystander Faces on, and nobody else's
/// phone changes. Its own defaults suite throughout: no StoreKit, no launch.
final class BystanderBlurRegionDefaultTests: XCTestCase {

    private typealias Default = BystanderBlurRegionDefault
    private let suite = "BystanderBlurRegionDefaultTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    private func provenance(completed: Bool = false, earlier: Bool = false,
                            credentials: Bool = false) -> Config.LaunchProvenance {
        .init(hasCompletedOnboarding: completed, hasLongLivedDefaults: earlier, hasSavedCredentials: credentials)
    }

    private var stored: Bool? { defaults.object(forKey: Config.privacyFilterKey) as? Bool }

    private func launch(_ provenance: Config.LaunchProvenance, storefront: String?, phoneRegion: String? = "NZ") -> Bool {
        Default.noteLaunch(provenance, defaults: defaults)
        return Default.settle(storefront: storefront, phoneRegion: phoneRegion, defaults: defaults)
    }

    func testANewInstallInTheEEAStartsWithTheBlurOn() {
        for country in MarketAvailabilityPolicy.eeaStorefronts {
            defaults.removePersistentDomain(forName: suite)
            XCTAssertTrue(launch(provenance(), storefront: country), country)
            XCTAssertEqual(stored, true, country)
        }
    }

    func testANewInstallElsewhereIsUnchanged() {
        for country in ["NZ", "US", "GB", "CH"] {
            XCTAssertFalse(launch(provenance(), storefront: country), country)
            XCTAssertNil(stored, country)
        }
    }

    /// An update, and a setup quit half way, both carry defaults from an earlier launch.
    func testAPhoneThatAlreadyHadTheAppIsUnchanged() {
        XCTAssertFalse(launch(provenance(completed: true, earlier: true), storefront: "NL"))
        XCTAssertFalse(launch(provenance(earlier: true), storefront: "NL"))
        XCTAssertFalse(launch(provenance(completed: true), storefront: "NL"))
        XCTAssertNil(stored)
    }

    /// The app's preferences went with the delete, the old choice among them.
    func testAReinstallCountsAsNew() {
        XCTAssertTrue(launch(provenance(credentials: true), storefront: "NL"))
    }

    func testAChoiceMadeBeforeTheCountryArrivesWins() {
        Default.noteLaunch(provenance(), defaults: defaults)
        defaults.set(false, forKey: Config.privacyFilterKey)
        XCTAssertFalse(Default.settle(storefront: "NL", phoneRegion: "NL", defaults: defaults))
        XCTAssertEqual(stored, false)
    }

    /// TestFlight can report no App Store country.
    func testThePhonesRegionStandsInOnlyForAMissingCountry() {
        XCTAssertTrue(Default.startsOn(storefront: nil, phoneRegion: "NL"))
        XCTAssertFalse(Default.startsOn(storefront: nil, phoneRegion: "NZ"))
        XCTAssertFalse(Default.startsOn(storefront: nil, phoneRegion: nil))
        XCTAssertFalse(Default.startsOn(storefront: "NZ", phoneRegion: "NL"))
        XCTAssertTrue(Default.startsOn(storefront: "NL", phoneRegion: "NZ"))
    }

    /// Turning it off sticks: the default is never applied a second time.
    func testItIsDecidedOnce() {
        XCTAssertTrue(launch(provenance(), storefront: "NL"))
        defaults.set(false, forKey: Config.privacyFilterKey)
        XCTAssertFalse(launch(provenance(earlier: true), storefront: "NL"))
        XCTAssertEqual(stored, false)
    }

    /// The first launch ended before the country arrived; the next one isn't new, and still decides.
    func testAnUndecidedFirstLaunchIsDecidedAtTheNext() {
        Default.noteLaunch(provenance(), defaults: defaults)
        XCTAssertTrue(launch(provenance(earlier: true), storefront: "NL"))
        XCTAssertEqual(stored, true)
    }
}
