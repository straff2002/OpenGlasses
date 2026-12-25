#if DAT_EXPERIMENTAL && canImport(MWDATCamera)
import MWDATCamera
import XCTest
@testable import OpenGlasses

/// The SDK's still capture in the app's words (Plan OW). Compiled only in a flagged project; nothing
/// here opens a session.
final class MetaFullSizePhotoChannelTests: XCTestCase {

    func testEveryFailureKeepsItsName() {
        let cases: [(PhotoError, FullSizePhotoFailure)] = [
            (.notReady, .notReady),
            (.captureFailure(underlying: nil), .captureFailed),
            (.sessionSetupFailed(underlying: nil), .setupFailed),
            (.busy, .busy),
            (.serviceUnavailable, .serviceUnavailable),
            (.permissionDenied, .permissionDenied),
            (.deviceHealthCritical, .deviceHealth),
            (.deviceDisconnected, .disconnected),
        ]
        for (error, expected) in cases {
            XCTAssertEqual(MetaFullSizePhotoChannel.failure(error), expected, expected.rawValue)
        }
    }

    func testItAsksForTheLargestAndTheBest() {
        XCTAssertEqual(FullSizePhotoConfiguration.resolution, .full)
        XCTAssertEqual(FullSizePhotoConfiguration.quality, .high)
    }

    @MainActor
    func testTheLanePutsTheShutterInPlaceAndTheSwitchDecides() throws {
        let shutter = try XCTUnwrap(MetaCameraBackend.fullSizeShutter, "the app's start-up installs it")
        XCTAssertEqual(shutter.isOn(), DATExperimentalPolicy.current(.fullSizePhotos) == .runs)
    }
}
#endif
