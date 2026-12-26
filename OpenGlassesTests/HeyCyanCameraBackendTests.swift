// The backends and the BLE session are left out of the phone-only build.
#if !AVENKIN_PHONE_ONLY
import Combine
import Foundation
import XCTest
@testable import OpenGlasses

/// Plan IG P4 — the HeyCyan camera and microphone backends: declared capabilities and what the
/// feature gate makes of them, readiness, the no-live-video refusal, exclusivity, and the backend
/// choice. Meta's backend is untouched; its own tests stay as they are.
@MainActor
final class HeyCyanCameraBackendTests: XCTestCase {

    private var now: TimeInterval = 0
    private var transport: RecordingHeyCyanTransport!
    private var session: HeyCyanGlassesSession!

    override func setUp() async throws {
        now = 0
        transport = RecordingHeyCyanTransport()
        session = HeyCyanGlassesSession(transport: transport, clock: { [unowned self] in self.now }, autoTick: false)
    }

    private func open() {
        session.connect(to: UUID())
        transport.onEvent?(.connected)
        transport.onEvent?(.serialChannelReady(writeType: .withoutResponse, maximumWriteLength: 244))
        while now < 1 {
            now += 0.05
            session.tick()
        }
    }

    func testDeclaredCapabilities() {
        let backend = HeyCyanCameraBackend(session: session)
        XCTAssertEqual(backend.capabilities, CameraCapabilities(
            liveFrames: false, stillCapture: true, stillLatency: .seconds,
            concurrentWithMic: false, hardwareEvents: true
        ))
        XCTAssertTrue(backend.judgesItsOwnLink, "readiness is the BLE session's own, not Meta's link")
        XCTAssertFalse(MetaCameraBackendStandIn().judgesItsOwnLink, "the protocol default keeps Meta's rule")
    }

    func testTheFeatureGate() {
        let capabilities = HeyCyanCameraBackend.declaredCapabilities
        let photo = CameraFeatureGate.availability(of: .photoCapture, given: capabilities)
        guard case .degraded(let note) = photo else { return XCTFail("photos work, slowly: \(photo)") }
        XCTAssertFalse(note.isEmpty)
        for feature in [CameraDependentFeature.livePreview, .videoRecording, .broadcast, .expertStream,
                        .signLanguage, .sceneNarration] {
            XCTAssertFalse(CameraFeatureGate.availability(of: feature, given: capabilities).isUsable, "\(feature)")
        }
    }

    func testReadyOnlyWhenConnectedAndNotLocked() {
        let backend = HeyCyanCameraBackend(session: session)
        XCTAssertFalse(backend.isReady(configuringIfNeeded: true), "never connects by itself")
        XCTAssertTrue(transport.connects.isEmpty)
        open()
        XCTAssertTrue(backend.isReady(configuringIfNeeded: false), "an unknown lock counts as ready")
        transport.reply(0x41, [0x03])
        XCTAssertFalse(backend.isReady(configuringIfNeeded: false))
        transport.reply(0x41, [0x02, 0x04, 0, 0, 0, 0, 0, 0])
        XCTAssertTrue(backend.isReady(configuringIfNeeded: false))
    }

    func testNoLiveVideo() async {
        let backend = HeyCyanCameraBackend(session: session)
        do {
            try await backend.startStreaming()
            XCTFail("these glasses stream nothing")
        } catch {
            XCTAssertEqual(error as? HeyCyanCameraBackendError, .noLiveVideo)
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
    }

    func testCaptureWhenNotConnectedIsATypedError() async {
        let backend = HeyCyanCameraBackend(session: session)
        do {
            _ = try await backend.capturePhoto()
            XCTFail("not connected")
        } catch {
            XCTAssertEqual(error as? HeyCyanCaptureError, .notConnected)
        }
    }

    func testTheLockInstructionIsAnnouncedAsANotice() {
        let backend = HeyCyanCameraBackend(session: session)
        var notices: [String] = []
        let token = backend.events.sink { event in
            if case .transientNotice(let text) = event { notices.append(text) }
        }
        open()
        transport.reply(0x41, [0x03])
        XCTAssertEqual(notices, [HeyCyanLockState.instruction])
        token.cancel()
    }

    func testMicrophoneExclusivityThroughTheBackends() async throws {
        let camera = HeyCyanCameraBackend(session: session)
        let microphone = HeyCyanMicrophoneBackend(session: session)
        XCTAssertEqual(microphone.capabilities.encoding, .opus16kMono)
        XCTAssertTrue(microphone.capabilities.streamsWearerAudio)
        XCTAssertFalse(microphone.isAvailable)
        open()
        XCTAssertTrue(microphone.isAvailable)

        var frames = 0
        microphone.onAudioFrame = { _ in frames += 1 }
        try await microphone.startCapture()
        do {
            _ = try await camera.capturePhoto()
            XCTFail("the microphone holds the camera")
        } catch {
            XCTAssertEqual(error as? HeyCyanCaptureError, .microphoneOpen)
        }
        transport.reply(0x59, [UInt8](repeating: 0x4B, count: 120))
        XCTAssertEqual(frames, 3)
        await microphone.stopCapture()
        XCTAssertFalse(session.microphoneOpen)
    }

    func testTheBackendChoiceDefaultsToMeta() {
        let key = "cameraBackend"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(Config.cameraBackend, .metaRayBan)
        Config.cameraBackend = .heyCyan
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "heyCyan")
        UserDefaults.standard.set("something else", forKey: key)
        XCTAssertEqual(Config.cameraBackend, .metaRayBan)
        XCTAssertEqual(CameraBackendChoice.allCases, [.metaRayBan, .heyCyan, .eyevue, .rokidRV101, .evenG2, .voiceOnly])
    }
}

/// The smallest backend that takes every protocol default: proves the default without building
/// Meta's real backend (which would touch the SDK).
@MainActor
private final class MetaCameraBackendStandIn: GlassesCameraBackend {
    let capabilities = CameraCapabilities.meta
    let events = PassthroughSubject<CameraBackendEvent, Never>()
    var permissionGranted = true
    func isReady(configuringIfNeeded: Bool) -> Bool { true }
    func ensurePermission() async throws {}
    func capturePhoto() async throws -> Data { Data() }
    func startStreaming() async throws {}
    func stopStreaming() async {}
    func tearDown() async {}
}
#endif
