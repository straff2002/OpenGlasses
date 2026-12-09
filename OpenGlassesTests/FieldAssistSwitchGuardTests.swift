import XCTest
@testable import OpenGlasses

/// The Field Assist switch is the wearer's choice; an entitlement read never writes it.
///
/// The settings screen used to save the switch as off whenever a StoreKit read found no Field
/// Assist evidence. After a new install the first read can come back empty, so every new build
/// left a subscriber's switch off — and with it their own vaults — after the subscription had come
/// back. A lapse is already enforced by `Config.fieldAssistActive` (switched on AND entitled).
@MainActor
final class FieldAssistSwitchGuardTests: XCTestCase {
    private var savedSwitch: Any?
    private var savedProvider: FieldAssistEntitlementProvider!

    override func setUp() {
        super.setUp()
        savedSwitch = UserDefaults.standard.object(forKey: "fieldAssistEnabled")
        savedProvider = FieldAssistEntitlement.shared.provider
    }

    override func tearDown() {
        if let savedSwitch { UserDefaults.standard.set(savedSwitch, forKey: "fieldAssistEnabled") }
        else { UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled") }
        EntitlementTestScope.restore(savedProvider)
        super.tearDown()
    }

    func testAMissedReadLocksFieldAssistAndTheReturnRestoresItWithoutTouchingTheSwitch() {
        Config.setFieldAssistEnabled(true)
        let subscription = FieldAssistEntitlementEvidence.verifiedStoreProduct(
            productID: StoreKitService.fieldAssistMonthlyId, expiration: Date().addingTimeInterval(86_400))

        FieldAssistEntitlement.shared.provider = StubEntitlementProvider(.init(evidence: []))
        XCTAssertFalse(Config.fieldAssistActive, "no evidence: Field Assist is locked")
        XCTAssertTrue(Config.fieldAssistEnabled, "the lock is the entitlement's, not a write to the switch")

        FieldAssistEntitlement.shared.provider = StubEntitlementProvider(.init(evidence: [subscription]))
        XCTAssertTrue(Config.fieldAssistActive, "the subscription is back, so Field Assist is back on its own")
        XCTAssertTrue(FieldAssistEntitlement.shared.check(.ownVaults).isGranted)
    }

    func testNoSourceWritesTheSwitchOffFromAnEntitlementCheck() throws {
        let entitlementReads = ["fieldAssistUnlocked", "hasCheckedEntitlements", "isFieldAssistPurchased"]
        var offenders: [String] = []
        // An offending line reads the entitlement, so a file that never names it has none.
        for file in SourceTree.appSources() where entitlementReads.contains(where: file.mentions) {
            let path = file.path
            for (index, line) in file.lines.enumerated() {
                let code = line.components(separatedBy: "//").first ?? ""
                let checksEntitlement = code.contains("fieldAssistUnlocked") || code.contains("hasCheckedEntitlements")
                    || code.contains("isFieldAssistPurchased")
                let writesOff = code.range(of: #"\benabled\s*=\s*false"#, options: .regularExpression) != nil
                    || code.contains("setFieldAssistEnabled(false")
                    || code.contains("set(false, forKey: \"fieldAssistEnabled\"")
                if checksEntitlement && writesOff { offenders.append("\(path):\(index + 1)") }
            }
        }
        XCTAssertEqual(offenders, [], "an entitlement read must never write the Field Assist switch off")
    }
}
