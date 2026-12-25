import XCTest
@testable import OpenGlasses

/// The tables `price_watch` and its check are entered in (Plan IZ P2).
@MainActor
final class PriceWatchSurfacesTests: XCTestCase {

    func testTheToolIsRegisteredAndWrites() throws {
        let wasOn = Config.hipaaMode
        Config.hipaaMode = false
        defer { Config.hipaaMode = wasOn }
        let registry = NativeToolRegistry(locationService: LocationService())
        let tool = try XCTUnwrap(registry.tool(named: "price_watch"))
        XCTAssertNotEqual(ToolEffectClassifier.nativeClass(name: tool.name, args: ["action": "set"],
                                                           semantics: tool.executionSemantics), .readOnly)
        XCTAssertNotNil(registry.tool(named: "product_lookup"))
    }

    func testListingIsAReadAndTheRestAreChanges() {
        XCTAssertTrue(ToolEffectClassifier.isReadAction(tool: "price_watch", args: ["action": "list"]))
        XCTAssertFalse(ToolEffectClassifier.isReadAction(tool: "price_watch", args: ["action": "set"]))
        XCTAssertFalse(ToolEffectClassifier.isReadAction(tool: "price_watch", args: ["action": "stop"]))
    }

    func testTheTrailSaysWhatWasTried() {
        XCTAssertEqual(ActivityTitler.title(tool: "price_watch", actionKey: "set", effectClass: .write)?.title,
                       "Tried to start a price watch for you")
        XCTAssertEqual(ActivityTitler.title(tool: "price_watch", actionKey: "stop", effectClass: .write)?.title,
                       "Tried to stop a price watch")
        XCTAssertNil(ActivityTitler.title(tool: "price_watch", actionKey: "list", effectClass: .write))
    }

    func testAWatchIsTheWearersOwnAskInAPrivateConversation() {
        XCTAssertEqual(PrivateToolRule.kinds["price_watch"], .wearerDirected)
    }

    func testItsOutputIsFramedAsOutsideTextAndItIsOffInHIPAAMode() {
        XCTAssertTrue(PromptInjectionPolicy.untrustedOutputTools.contains("price_watch"),
                      "shop names come from the web")
        XCTAssertTrue(Config.hipaaDisabledTools.contains("price_watch"))
    }

    func testListingAndStoppingWorkOffline() {
        XCTAssertEqual(OfflineToolPolicy.availability(of: "price_watch"), .degraded)
        XCTAssertFalse(Config.internetRequiringTools.contains("price_watch"))
    }

    func testAVaultOnlyJobSealsIt() {
        XCTAssertTrue(VaultOnlyPolicy.isSealed(tool: "price_watch"))
    }

    // MARK: - The digest

    func testAPriceNoticeHasItsOwnTag() {
        XCTAssertEqual(DigestSource.shopping.displayTag, "Price")
        XCTAssertEqual(DigestSource(rawValue: "shopping"), .shopping)
    }

    func testADropRanksAboveAPossibleOne() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let drop = DigestItem(source: .shopping, title: "Price drop: Milk 2L is $4.50 at Countdown, under $5.",
                              createdAt: now, priority: .high)
        let maybe = DigestItem(source: .shopping, title: "Milk 2L may be $4.50 at Newshop, under $5.",
                               createdAt: now, priority: .medium)
        XCTAssertEqual(DigestRanker.ranked([maybe, drop], now: now).map(\.id), [drop.id, maybe.id])
    }

    // MARK: - The ledger

    func testTheLedgerIsKeptAsPlainValues() {
        let keys = ["priceCheckDay", "priceCheckSearches", "priceCheckSlotsRun"]
        let defaults = UserDefaults.standard
        let before = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, before) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }

        keys.forEach(defaults.removeObject(forKey:))
        XCTAssertEqual(Config.priceCheckLedger, .empty)

        let spent = PriceCheckLedger(day: "2026-12-25", searches: 7, slotsRun: [.morning, .evening])
        Config.priceCheckLedger = spent
        XCTAssertEqual(Config.priceCheckLedger, spent)
        Config.priceCheckLedger = PriceCheckLedger(day: "2026-12-26", searches: 1, slotsRun: [.evening])
        XCTAssertEqual(Config.priceCheckLedger.slotsRun, [.evening])
    }

    func testChecksAreOnUntilTheWearerTurnsThemOff() {
        let defaults = UserDefaults.standard
        let before = defaults.object(forKey: "priceChecksEnabled")
        defer {
            if let before { defaults.set(before, forKey: "priceChecksEnabled") } else { defaults.removeObject(forKey: "priceChecksEnabled") }
        }
        defaults.removeObject(forKey: "priceChecksEnabled")
        XCTAssertTrue(Config.priceChecksEnabled)
        Config.priceChecksEnabled = false
        XCTAssertFalse(Config.priceChecksEnabled)
    }
}
