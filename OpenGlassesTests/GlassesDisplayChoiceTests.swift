#if !AVENKIN_PHONE_ONLY
import XCTest
@testable import OpenGlasses

/// Camera-only glasses are not shown with a display, and None can be chosen.
final class GlassesDisplayChoiceTests: XCTestCase {

    private static let keys = ["cameraBackend", "displayBackend", "displayDeclined", "displayGlassesSeen",
                               "displayOfferAnswered", "glassesDisplayEnabled"]
    private var saved: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        for key in Self.keys {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for key in Self.keys { UserDefaults.standard.set(saved[key], forKey: key) }
        saved = [:]
        super.tearDown()
    }

    func testCameraOnlyGlassesShowNoDisplay() {
        XCTAssertEqual(Config.glassesDisplayChoice, .none)
        XCTAssertEqual(Config.displayBackend, .metaRayBan, "display glasses are still recognised when they connect")
    }

    func testDisplayGlassesShowWithoutBeingChosen() {
        Config.displayGlassesSeen = true
        XCTAssertEqual(Config.glassesDisplayChoice, .metaRayBan)
    }

    func testRokidOnlyDefaultRespectsExplicitDisplayAndDecline() {
        func choice(_ stored: DisplayBackendChoice?, declined: Bool = false) -> GlassesDisplayChoice {
            .shown(stored: stored, declined: declined, displaySeen: false, displayEnabled: false, defaultRokid: true)
        }
        XCTAssertEqual(choice(nil), .rokidRV101)
        XCTAssertEqual(choice(.evenG2), .evenG2)
        XCTAssertEqual(choice(.metaRayBan), .metaRayBan)
        XCTAssertEqual(choice(nil, declined: true), .none)
        Config.cameraBackend = .rokidRV101
        XCTAssertEqual(Config.displayBackend, RokidSession.included ? .rokidRV101 : .metaRayBan)
        XCTAssertFalse(Config.glassesDisplayEnabled)
    }

    /// Even G2 glasses are nothing but a display, so choosing them chooses it (Plan OP).
    func testEvenDefaultRespectsExplicitDisplayAndDecline() {
        Config.cameraBackend = .evenG2
        XCTAssertEqual(Config.displayBackend, .evenG2)
        XCTAssertEqual(Config.glassesDisplayChoice, .evenG2)
        XCTAssertFalse(Config.glassesDisplayEnabled, "the display switch stays the wearer's")
        Config.chooseGlassesDisplay(.metaRayBan)
        XCTAssertEqual(Config.displayBackend, .metaRayBan)
        XCTAssertEqual(Config.glassesDisplayChoice, .metaRayBan)
        Config.chooseGlassesDisplay(.none)
        XCTAssertEqual(Config.glassesDisplayChoice, .none)
    }

    func testAChoiceIsKept() {
        Config.chooseGlassesDisplay(.metaRayBan)
        XCTAssertEqual(Config.glassesDisplayChoice, .metaRayBan)
        Config.chooseGlassesDisplay(.evenG2)
        XCTAssertEqual(Config.glassesDisplayChoice, .evenG2)
        XCTAssertEqual(Config.displayBackend, .evenG2)
        Config.chooseGlassesDisplay(.rokidRV101)
        XCTAssertEqual(Config.glassesDisplayChoice, .rokidRV101)
        XCTAssertEqual(Config.displayBackend, .rokidRV101)
    }

    func testNoneSwitchesTheDisplayOffAndIsKept() {
        Config.setGlassesDisplayEnabled(true)
        Config.chooseGlassesDisplay(.none)
        XCTAssertEqual(Config.glassesDisplayChoice, .none)
        XCTAssertFalse(Config.glassesDisplayEnabled)
        XCTAssertFalse(Config.displayOfferAnswered, "display glasses bought later are still offered their display")
    }

    func testNoneIsKeptWithDisplayGlassesUntilTheDisplayIsSwitchedOn() {
        Config.displayGlassesSeen = true
        Config.chooseGlassesDisplay(.none)
        XCTAssertEqual(Config.glassesDisplayChoice, .none)
        XCTAssertTrue(Config.displayOfferAnswered, "they said no; don't ask again")
        Config.setGlassesDisplayEnabled(true)
        Config.setGlassesDisplayEnabled(false)
        XCTAssertEqual(Config.glassesDisplayChoice, .metaRayBan)
    }
}
#endif
