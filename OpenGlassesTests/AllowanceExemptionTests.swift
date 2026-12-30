import XCTest
@testable import OpenGlasses

/// Plan NH §2 — each exemption alone, and combined. The baseline is a store build with nothing
/// paid and nothing on, which is the one case that is metered.
final class AllowanceExemptionTests: XCTestCase {

    private var metered: AllowanceExemption.Inputs {
        var inputs = AllowanceExemption.Inputs()
        inputs.isStoreBuild = true
        return inputs
    }

    func testAStoreBuildWithNothingPaidIsMetered() {
        XCTAssertFalse(AllowanceExemption.isExempt(metered))
        XCTAssertEqual(AllowanceExemption.reasons(metered), [])
    }

    func testEachExemptionAlone() {
        let cases: [(WritableKeyPath<AllowanceExemption.Inputs, Bool>, AllowanceExemption.Reason)] = [
            (\.standardActive, .paidTier),
            (\.fieldAssistGranted, .paidTier),
            (\.organisationProfile, .paidTier),
            (\.purchasesUnread, .purchasesUnread),
            (\.quickHelpTurn, .quickHelp),
            (\.firstAidTurn, .firstAid),
            (\.firstAidSessionActive, .firstAid),
        ]
        for (key, reason) in cases {
            var inputs = metered
            inputs[keyPath: key] = true
            XCTAssertTrue(AllowanceExemption.isExempt(inputs), "\(key)")
            XCTAssertEqual(AllowanceExemption.reasons(inputs), [reason], "\(key)")
        }
    }

    /// Owner 2026-12-30: My Manuals is an add-on and leaves the daily limit in place. Its subscription
    /// is Field Assist evidence at the personal tier, so asking "is anything granted?" would lift it.
    @MainActor
    func testMyManualsAloneDoesNotCountAsFieldAssist() {
        for product in StoreKitService.myManualsSubscriptionIds {
            let previous = FieldAssistEntitlement.shared.provider
            defer { FieldAssistEntitlement.shared.provider = previous }
            FieldAssistEntitlement.shared.provider = StubEntitlementProvider(.init(evidence: [
                .verifiedStoreProduct(productID: product, expiration: nil)
            ]))
            XCTAssertTrue(FieldAssistEntitlement.shared.isGranted, product)
            XCTAssertFalse(AllowanceService.productionInputs().fieldAssistGranted, product)
        }
        let previous = EntitlementTestScope.grant(tier: .solo)
        defer { EntitlementTestScope.restore(previous) }
        XCTAssertTrue(AllowanceService.productionInputs().fieldAssistGranted)
    }

    /// The install channel can be slow to read at launch. Until StoreKit has read the purchases
    /// nobody is metered, so it isn't asked for; afterwards a simulator build says it isn't the store's.
    @MainActor
    func testTheInstallChannelWaitsForThePurchases() {
        let inputs = AllowanceService.productionInputs()
        XCTAssertEqual(inputs.isStoreBuild, inputs.purchasesUnread)
        var launching = AllowanceExemption.Inputs()
        launching.purchasesUnread = true
        launching.isStoreBuild = true
        XCTAssertEqual(AllowanceExemption.reasons(launching), [.purchasesUnread])
    }

    func testTestFlightAndXcodeBuildsAreUnmeteredUnlessTheDeveloperSettingIsOn() {
        var inputs = AllowanceExemption.Inputs()
        inputs.isStoreBuild = false
        XCTAssertEqual(AllowanceExemption.reasons(inputs), [.unmeteredBuild])
        inputs.meterAsStoreBuild = true
        XCTAssertFalse(AllowanceExemption.isExempt(inputs), "metered as a store build")
        inputs.isStoreBuild = true
        XCTAssertFalse(AllowanceExemption.isExempt(inputs), "the setting changes nothing on a store build")
    }

    func testCombinedExemptionsReportEveryReasonInOrder() {
        var inputs = AllowanceExemption.Inputs()
        inputs.standardActive = true
        inputs.fieldAssistGranted = true
        inputs.quickHelpTurn = true
        inputs.firstAidTurn = true
        XCTAssertEqual(AllowanceExemption.reasons(inputs), [.paidTier, .quickHelp, .firstAid, .unmeteredBuild])
        XCTAssertTrue(AllowanceExemption.isExempt(inputs))
    }

    func testMeteringATestBuildDoesNotUndoAnyOtherExemption() {
        var inputs = AllowanceExemption.Inputs()
        inputs.meterAsStoreBuild = true
        inputs.quickHelpTurn = true
        XCTAssertEqual(AllowanceExemption.reasons(inputs), [.quickHelp])
        inputs.quickHelpTurn = false
        inputs.firstAidSessionActive = true
        XCTAssertEqual(AllowanceExemption.reasons(inputs), [.firstAid])
    }
}
