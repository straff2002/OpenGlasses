import XCTest
@testable import OpenGlasses

@MainActor
final class RokidCameraBackendTests: XCTestCase {
    func testPhotosWithNoMetaRegistrationOrConnection() async throws {
        let sdk = TestRokidClient()
        let session = sdk.makeSession()
        let service = CameraService(backend: RokidCameraBackend(session: session))
        service.captureLibrarySink = { _ in }
        service.isGlassesLinkUp = { XCTFail("Rokid must not consult Meta"); return false }
        XCTAssertFalse(service.waitsForMetaLink)
        XCTAssertTrue(service.hasPhotoLink)
        XCTAssertTrue(service.activeCapabilities?.stillCapture == true)
        let data = try await service.capturePhoto(allowPhoneFallback: false)
        XCTAssertEqual(data, sdk.photo)
        XCTAssertEqual(service.lastCaptureSource, .glasses)
        session.disconnect()
        XCTAssertFalse(service.hasPhotoLink)
        XCTAssertNil(service.activeCapabilities)
    }

    func testCameraUsesItsOwnLinkAndGrant() async throws {
        let sdk = TestRokidClient()
        let session = sdk.makeSession(camera: false)
        let camera = RokidCameraBackend(session: session)
        XCTAssertTrue(camera.judgesItsOwnLink)
        XCTAssertFalse(camera.capabilities.liveFrames)
        XCTAssertTrue(camera.capabilities.stillCapture)
        XCTAssertEqual(camera.capabilities.stillLatency, .seconds)
        camera.permissionGranted = true
        XCTAssertFalse(camera.isReady(configuringIfNeeded: true))
        do { try await camera.ensurePermission(); XCTFail("Permission required") }
        catch { XCTAssertEqual(error as? RokidError, .cameraDenied) }
        sdk.cameraAllowed = true
        XCTAssertTrue(camera.isReady(configuringIfNeeded: false))
        let data = try await camera.capturePhoto()
        XCTAssertEqual(data, sdk.photo)
        await camera.tearDown()
        XCTAssertTrue(session.isConnected)
        do { try await camera.startStreaming(); XCTFail("No live video") }
        catch { XCTAssertEqual(error as? RokidCameraError, .liveFramesUnavailable) }
    }
}
