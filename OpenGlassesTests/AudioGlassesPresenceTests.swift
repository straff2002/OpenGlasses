import AVFoundation
import Combine
import XCTest
@testable import OpenGlasses

/// Plan MF P0: glasses that are a Bluetooth headset and nothing more. The presence reading, the
/// monitor that feeds it, the words for it, and the report line that leaves the name out.
final class AudioGlassesPresenceTests: XCTestCase {

    private func port(_ name: String, _ type: AVAudioSession.Port = .bluetoothHFP) -> BluetoothAudioPort {
        BluetoothAudioPort(name: name, type: type)
    }

    // MARK: - Presence

    func testGlassesAreKnownByTheirNameOrByTheWearersAnswer() {
        XCTAssertEqual(AudioGlassesPresence.resolve(ports: [port("Sam's Glasses")], chosenName: nil,
                                                    metaLinkConnected: false), .audioOnly(portName: "Sam's Glasses"))
        // A name that says nothing is not guessed at; the wearer's answer is what counts.
        let plain = [port("AirPods Pro"), port("XR-1042")]
        XCTAssertEqual(AudioGlassesPresence.resolve(ports: plain, chosenName: nil, metaLinkConnected: false), .none)
        XCTAssertEqual(AudioGlassesPresence.resolve(ports: plain, chosenName: "XR-1042", metaLinkConnected: false),
                       .audioOnly(portName: "XR-1042"))
        XCTAssertEqual(AudioGlassesPresence.resolve(ports: [port("AirPods Pro")], chosenName: "XR-1042",
                                                    metaLinkConnected: false), .none, "the picked pair is away")
        XCTAssertEqual(AudioGlassesPresence.resolve(ports: [], chosenName: nil, metaLinkConnected: false), .none)
    }

    func testThePickedPairComesBeforeANameMatch() {
        XCTAssertEqual(AudioGlassesPresence.resolve(ports: [port("Old Glasses"), port("XR-1042")],
                                                    chosenName: "XR-1042", metaLinkConnected: false),
                       .audioOnly(portName: "XR-1042"))
    }

    /// Meta's glasses are audio devices too. While their link is up they are more than voice, and
    /// this reading has nothing to say.
    func testMetasLinkWins() {
        XCTAssertEqual(AudioGlassesPresence.resolve(ports: [port("My Glasses")], chosenName: "My Glasses",
                                                    metaLinkConnected: true), .none)
    }

    func testEachDeviceIsOfferedOnceAndThePickedOneStaysWhileAway() {
        let ports = [port("XR-1042"), port("XR-1042", .bluetoothA2DP), port("AirPods Pro")]
        XCTAssertEqual(AudioGlassesPresence.candidates(ports: ports, chosenName: nil), ["XR-1042", "AirPods Pro"])
        XCTAssertEqual(AudioGlassesPresence.candidates(ports: ports, chosenName: "XR-1042"), ["XR-1042", "AirPods Pro"])
        XCTAssertEqual(AudioGlassesPresence.candidates(ports: [port("AirPods Pro")], chosenName: "XR-1042"),
                       ["AirPods Pro", "XR-1042"])
        XCTAssertEqual(AudioGlassesPresence.candidates(ports: [], chosenName: nil), [])
    }

    // MARK: - The monitor

    @MainActor
    private final class Session {
        var ports: [BluetoothAudioPort]
        init(_ ports: [BluetoothAudioPort]) { self.ports = ports }
    }

    @MainActor
    func testTheMonitorFollowsRouteChanges() async {
        let center = NotificationCenter()
        let session = Session([port("AirPods Pro")])
        let monitor = BluetoothAudioPortMonitor(center: center, read: { session.ports })
        XCTAssertEqual(monitor.ports.map(\.name), ["AirPods Pro"])

        session.ports = [port("XR-1042")]
        let changed = expectation(description: "ports published")
        let watch = monitor.$ports.dropFirst().sink { _ in changed.fulfill() }
        center.post(name: AVAudioSession.routeChangeNotification, object: nil)
        await fulfillment(of: [changed], timeout: 5)
        watch.cancel()
        XCTAssertEqual(monitor.ports.map(\.name), ["XR-1042"])
    }

    // MARK: - Words

    /// Not in view isn't "away": other earbuds may only be playing in front of them.
    func testThePillIsShownOnlyWhileAPairIsInView() throws {
        XCTAssertNil(GlassesFamilyStatus.voiceOnlyPill(.none, couldDoMore: false, glassesSupported: true))
        let present = AudioGlassesPresence.audioOnly(portName: "Sam's Glasses")
        XCTAssertNil(GlassesFamilyStatus.voiceOnlyPill(present, couldDoMore: false, glassesSupported: false))
        for couldDoMore in [false, true] {
            let pill = try XCTUnwrap(GlassesFamilyStatus.voiceOnlyPill(present, couldDoMore: couldDoMore,
                                                                       glassesSupported: true))
            XCTAssertEqual(pill.word, "Voice-only glasses")
            XCTAssertEqual(pill.action, .hint, "iOS connects them, so there is nothing to disconnect here")
            XCTAssertFalse((pill.hint ?? "").isEmpty)
        }
    }

    func testTheSettingsRowAndTheMicrophoneNote() {
        let row = GlassesFamilyStatus.voiceOnlyRow(.audioOnly(portName: "Sam's Glasses"))
        XCTAssertEqual(row.status, "Connected for voice")
        XCTAssertEqual(row.detail, "Sam's Glasses")
        XCTAssertNil(row.action)
        XCTAssertEqual(GlassesFamilyStatus.voiceOnlyRow(.none).detail, GlassesFamilyStatus.voiceOnlyNotSeenDetail)

        XCTAssertNil(GlassesFamilyStatus.voiceOnlyMicrophoneNote(.glasses))
        for route in [MicRoute.phone, .headset] {
            XCTAssertTrue(GlassesFamilyStatus.voiceOnlyMicrophoneNote(route)?.contains(route.label) == true)
        }
    }

    // MARK: - The support report

    private func record(_ ports: [BluetoothAudioPort], chosen: String? = nil, family: Bool = true,
                        meta: Bool = false) -> AudioGlassesReportRecord? {
        AudioGlassesReportRecord(ports: ports, chosenName: chosen, familyChosen: family, metaLinkConnected: meta)
    }

    func testTheReportSaysHowTheyWereKnownAndNeverTheirName() {
        XCTAssertEqual(record([port("Sam's Glasses"), port("Sam's Glasses", .bluetoothA2DP)])?.line,
                       "Voice-only glasses: in view, known by name, hands-free, playback only")
        XCTAssertEqual(record([port("Sam XR", .bluetoothLE)], chosen: "Sam XR")?.line,
                       "Voice-only glasses: in view, picked by the wearer, LE Audio")
        XCTAssertEqual(record([port("AirPods Pro")])?.line, "Voice-only glasses: none in view")
        for ports in [[port("Sam's Glasses")], [port("AirPods Pro")], []] {
            XCTAssertFalse(record(ports)?.line.contains("Sam") == true)
            XCTAssertFalse(record(ports)?.line.contains("AirPods") == true)
        }
    }

    func testTheReportIsSilentWhenThereIsNothingToSay() {
        XCTAssertNil(record([], family: false))
        XCTAssertNil(record([port("AirPods Pro")], family: false))
        XCTAssertNil(record([port("My Glasses")], family: false, meta: true))
        XCTAssertNotNil(record([port("My Glasses")], family: false))
    }

    // MARK: - No camera

    #if !AVENKIN_PHONE_ONLY
    /// Never ready, so a photo falls back to the phone's camera; asked anyway, it says why.
    @MainActor
    func testTheCameraIsNeverReadyAndSaysWhy() async {
        let camera = VoiceOnlyCameraBackend()
        XCTAssertTrue(camera.judgesItsOwnLink)
        XCTAssertFalse(camera.isReady(configuringIfNeeded: true))
        XCTAssertEqual(camera.capabilities, GlassesFamily.voiceOnly.descriptor.capabilities)
        do {
            _ = try await camera.capturePhoto()
            XCTFail("these glasses have no camera we can reach")
        } catch {
            XCTAssertEqual((error as? CameraError)?.errorDescription, VoiceOnlyCameraBackend.noCamera.errorDescription)
        }
        do {
            try await camera.startStreaming()
            XCTFail("no live video")
        } catch {
            XCTAssertNotNil((error as? CameraError)?.errorDescription)
        }
    }
    #endif
}
