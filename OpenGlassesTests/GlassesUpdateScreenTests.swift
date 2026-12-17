import XCTest
@testable import OpenGlasses

/// A press of "Update Glasses App" or "Update Glasses Firmware" leaves a line a support report
/// can read: which screen, and whether Meta AI opened. Build 846's report could not tell a wearer
/// who never pressed the button from one whose press opened nothing.
final class GlassesUpdateScreenTests: XCTestCase {

    private struct SDKRefusal: Error {}

    private func line(_ event: PrivacyEvent) -> String { PrivacyEventEncoder.encode(event) }

    func testThePressIsLoggedWithTheScreenItAskedFor() {
        XCTAssertEqual(line(GlassesUpdateScreen.logPress(.glassesApp)),
                       "[device] device surface=glasses event=updateScreenPressed state=glassesApp")
        XCTAssertEqual(line(GlassesUpdateScreen.logPress(.firmware)),
                       "[device] device surface=glasses event=updateScreenPressed state=firmware")
    }

    func testAnOpenedScreenReadsAsASuccess() {
        let opened = line(GlassesUpdateScreen.logOutcome(.glassesApp, .opened))
        XCTAssertEqual(opened, "[device] device surface=glasses event=updateScreenResult "
                       + "state=glassesApp reason=opened success=true")
    }

    func testAnUnconfiguredSDKIsNotAFailureOfMetaAI() {
        let unavailable = line(GlassesUpdateScreen.logOutcome(.firmware, .sdkUnavailable))
        XCTAssertTrue(unavailable.contains("state=firmware reason=sdkUnavailable success=false"),
                      unavailable)
        XCTAssertFalse(unavailable.contains("error="), "nothing was asked of the SDK")
    }

    func testAThrownErrorKeepsItsCaseAndNoMore() {
        let failed = line(GlassesUpdateScreen.logOutcome(.glassesApp,
                                                         .failed(SafeErrorSummary(SDKRefusal()))))
        XCTAssertTrue(failed.contains("state=glassesApp reason=failed success=false error="), failed)
    }
}
