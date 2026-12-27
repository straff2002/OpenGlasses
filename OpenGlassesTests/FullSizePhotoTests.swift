import Combine
import UIKit
import XCTest
@testable import OpenGlasses

/// Plan OX: which photos are taken at full size, how one is taken, and what stands in when it is not.
/// The channel to Meta's experimental capture is a fake here; the real one is compiled only in a
/// flagged project (`MetaFullSizePhotoChannelTests`).
final class FullSizePhotoPolicyTests: XCTestCase {

    private typealias Policy = FullSizePhotoPolicy

    func testOnlyTheWearersOwnPhotoIsFullSize() {
        XCTAssertEqual(Policy.choice(wearersPhoto: true, offered: true, videoInUse: false), .fullSize)
        XCTAssertEqual(Policy.choice(wearersPhoto: false, offered: true, videoInUse: false),
                       .quick(.notTheWearersShot), "a photo that answers a question stays quick")
    }

    func testVideoSomebodyIsUsingIsNeverStoppedForAPhoto() {
        XCTAssertEqual(Policy.choice(wearersPhoto: true, offered: true, videoInUse: true), .quick(.videoInUse))
    }

    func testABuildOrASwitchThatDoesNotOfferItWinsFirst() {
        for explicit in [true, false] {
            for inUse in [true, false] {
                XCTAssertEqual(Policy.choice(wearersPhoto: explicit, offered: false, videoInUse: inUse),
                               .quick(.notOffered))
            }
        }
    }

    func testWhoseVideoCountsAsInUse() {
        XCTAssertFalse(Policy.videoInUse(unclaimedConsumers: false, holders: []))
        XCTAssertTrue(Policy.videoInUse(unclaimedConsumers: true, holders: []),
                      "a recording, a broadcast, a call or a live session")
        for holder in [CameraStreamClaims.Owner.sceneNarration, .fingerspelling, .liveSession, .jobClip,
                       .jobRecording, .broadcast, .readinessCheck] {
            XCTAssertTrue(Policy.videoInUse(unclaimedConsumers: false, holders: [holder]), holder.id)
        }
        XCTAssertFalse(Policy.videoInUse(unclaimedConsumers: false, holders: [.smartCamera]),
                       "a follow-up window nobody is watching")
        XCTAssertTrue(Policy.videoInUse(unclaimedConsumers: false, holders: [.smartCamera, .jobRecording]))
    }

    func testAQuickFailureTakesTheOrdinaryPhotoAndALateOneUsesTheMoment() {
        XCTAssertEqual(Policy.fallback(after: .seconds(1), hasMomentFrame: true), .quickPhoto)
        XCTAssertEqual(Policy.fallback(after: .seconds(1), hasMomentFrame: false), .quickPhoto)
        XCTAssertEqual(Policy.fallback(after: .seconds(20), hasMomentFrame: true), .momentFrame,
                       "a photo taken 20 seconds late is a photo of something else")
        XCTAssertEqual(Policy.fallback(after: .seconds(20), hasMomentFrame: false), .fail)
        XCTAssertEqual(Policy.fallback(after: Policy.quickPhotoWindow, hasMomentFrame: false), .fail)
    }
}

@MainActor
final class FullSizePhotoExchangeTests: XCTestCase {

    /// A still capture that answers as scripted, and writes down what it was asked in order.
    private final class FakeChannel: FullSizePhotoChannel {
        var steps: [String] = []
        /// What each `start()` is answered with, first to last; the last is repeated.
        var onStart: [[FullSizePhotoEvent]] = [[.ready]]
        var onTake: [FullSizePhotoEvent] = []
        var send: (FullSizePhotoEvent) -> Void = { _ in }
        private var starts = 0

        func start() {
            steps.append("start")
            let answer = onStart[min(starts, onStart.count - 1)]
            starts += 1
            answer.forEach(send)
        }
        func takePhoto() {
            steps.append("take")
            onTake.forEach(send)
        }
        func close() async { steps.append("close") }
    }

    private static let quick = FullSizePhotoExchange.Limits(
        ready: .milliseconds(500), startAttempts: 2, startRetryDelay: .milliseconds(5),
        silence: .milliseconds(500), total: .seconds(5), poll: .milliseconds(5))

    private var channel: FakeChannel!
    private var exchange: FullSizePhotoExchange!

    override func setUp() async throws {
        let exchange = FullSizePhotoExchange(limits: Self.quick)
        let channel = FakeChannel()
        channel.send = { exchange.receive($0) }
        self.exchange = exchange
        self.channel = channel
    }

    private func jpeg(width: Int = 6, height: Int = 8) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
            .jpegData(withCompressionQuality: 0.9) { context in
                UIColor.red.setFill()
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
    }

    private func take() async throws -> Data {
        let channel = try XCTUnwrap(self.channel)
        return try await exchange.run(on: channel) { channel.steps.append("videoAside") }
    }

    private func assertFails(_ expected: FullSizePhotoFailure, file: StaticString = #filePath,
                             line: UInt = #line) async {
        do {
            _ = try await take()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? FullSizePhotoFailure, expected, file: file, line: line)
        }
    }

    /// The still capture cannot wake the camera and is refused while video runs, so it comes up
    /// first, then the video stops, then the photo is asked for.
    func testTheVideoStepsAsideOnlyOnceTheCaptureIsUp() async throws {
        let photo = jpeg()
        channel.onTake = [.photo(photo)]
        let taken = try await take()
        XCTAssertEqual(taken, photo, "the bytes come back exactly as they arrived")
        XCTAssertEqual(channel.steps, ["start", "videoAside", "take"])
    }

    func testAVideoIsNeverStoppedForACaptureThatDoesNotComeUp() async {
        channel.onStart = [[]]
        await assertFails(.neverReady)
        XCTAssertEqual(channel.steps, ["start"])
    }

    func testASetupThatFailsOnceIsTriedAgain() async throws {
        let photo = jpeg()
        channel.onStart = [[.failed(.setupFailed), .closed], [.ready]]
        channel.onTake = [.photo(photo)]
        let taken = try await take()
        XCTAssertEqual(taken, photo)
        XCTAssertEqual(channel.steps, ["start", "start", "videoAside", "take"])
    }

    func testASetupThatKeepsFailingIsNotTriedForEver() async {
        channel.onStart = [[.failed(.setupFailed)]]
        await assertFails(.setupFailed)
        XCTAssertEqual(channel.steps, ["start", "start"])
    }

    func testAnyOtherRefusalToStartIsNotRetried() async {
        channel.onStart = [[.failed(.deviceHealth)]]
        await assertFails(.deviceHealth)
        XCTAssertEqual(channel.steps, ["start"])
    }

    func testTheGlassesOwnFailureEndsTheWaitAtOnce() async {
        channel.onTake = [.failed(.captureFailed), .closed]
        await assertFails(.captureFailed)
    }

    func testACaptureThatClosesUnderTheShotEndsTheWait() async {
        channel.onTake = [.closed]
        await assertFails(.closed)
    }

    /// The wearer's own shutter press arrives the same way. One from before the shot is not it.
    func testAPhotoFromBeforeTheShotIsNotThisPhoto() async throws {
        let photo = jpeg(width: 10, height: 10)
        channel.onStart = [[.ready, .photo(jpeg())]]
        channel.onTake = [.photo(photo)]
        let taken = try await take()
        XCTAssertEqual(taken, photo)
    }

    func testBytesThatAreNotAPictureAreNotAPhoto() async {
        channel.onTake = [.photo(Data([0x01, 0x02, 0x03]))]
        await assertFails(.unreadable)
    }

    func testSilenceEndsTheWait() async {
        await assertFails(.timedOut)
    }

    /// A big photo takes a while to cross. As long as more of it keeps arriving it is waited for,
    /// well past the silence limit.
    func testAPhotoThatKeepsArrivingIsWaitedFor() async throws {
        let photo = jpeg()
        let exchange = try XCTUnwrap(self.exchange), channel = try XCTUnwrap(self.channel)
        let sender = Task { @MainActor in
            while !channel.steps.contains("take") { try await Task.sleep(for: .milliseconds(5)) }
            for part in 1...6 {
                try await Task.sleep(for: .milliseconds(120))
                exchange.receive(.progress(received: UInt64(part), total: 6))
            }
            exchange.receive(.photo(photo))
        }
        let taken = try await take()
        XCTAssertEqual(taken, photo)
        try await sender.value
    }

    /// The same count again is not movement.
    func testProgressThatDoesNotMoveIsSilence() async throws {
        let exchange = try XCTUnwrap(self.exchange)
        let sender = Task { @MainActor in
            for _ in 1...200 {
                exchange.receive(.progress(received: 5, total: 10))
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        await assertFails(.timedOut)
        sender.cancel()
    }

    // MARK: - The file

    func testAPhotosFileIsReadForItsSizeAndName() throws {
        let facts = try XCTUnwrap(PhotoFileFacts(jpeg(width: 30, height: 40)))
        XCTAssertEqual(facts.width, 30)
        XCTAssertEqual(facts.height, 40)
        XCTAssertEqual(facts.fileExtension, "jpg")
        XCTAssertNil(PhotoFileFacts(Data([0xDE, 0xAD])))
        XCTAssertNil(PhotoFileFacts(Data()))
        XCTAssertEqual(PhotoFileFacts.fileExtension(forType: "public.heic"), "heic")
    }
}

/// `CameraService`'s half: which of the backend's two stills a capture asks for.
@MainActor
final class FullSizePhotoRoutingTests: XCTestCase {

    private func make(offered: Bool = true) -> (CameraService, MockCameraBackend) {
        let backend = MockCameraBackend(isReady: true)
        backend.takesFullSizePhotos = offered
        // Not decodable as images on purpose: keeps the photo-library write out of a unit test.
        backend.captureResult = .success(Data([0x01]))
        backend.fullSizeResult = .success(Data([0x02]))
        return (CameraService(backend: backend, phoneCamera: MockPhoneCamera()), backend)
    }

    private func explicitPhoto(_ service: CameraService) async throws -> Data {
        try await CaptureLibraryScope.$explicitPhoto.withValue(true) { try await service.capturePhoto() }
    }

    func testTheWearersOwnPhotoAsksForFullSize() async throws {
        let (service, backend) = make()
        let data = try await explicitPhoto(service)
        XCTAssertEqual(data, Data([0x02]))
        XCTAssertEqual(backend.fullSizeCount, 1)
        XCTAssertEqual(backend.captureCount, 0)
        XCTAssertEqual(service.lastCaptureSource, .glasses)
        XCTAssertFalse(service.isCaptureInProgress)
    }

    /// "Take a picture" and the Photo button: a photo the wearer asked for, which Avenkin describes.
    func testAPhotoTheWearerAskedForAndHearsAboutIsFullSizeToo() async throws {
        let (service, backend) = make()
        _ = try await WearersPhotoScope.$isActive.withValue(true) { try await service.capturePhoto() }
        XCTAssertEqual(backend.fullSizeCount, 1)
        XCTAssertEqual(backend.captureCount, 0)
    }

    /// Every way the wearer takes a photo is marked as theirs, and a question's photo is not. A
    /// source check, because these turns need the whole app.
    func testEveryWayToTakeAPhotoIsMarkedAndAQuestionIsNot() throws {
        let app = try XCTUnwrap(SourceTree.appSource("App/OpenGlassesApp.swift")).text
        func body(of declaration: String) throws -> Substring {
            let start = try XCTUnwrap(app.range(of: declaration), declaration)
            let rest = app[start.upperBound...]
            let end = try XCTUnwrap(rest.range(of: "\n    }\n"), declaration)
            return rest[..<end.lowerBound]
        }
        for name in ["func captureAndSharePhoto(", "func capturePhotoSilently(", "func capturePhotoFromGlasses("] {
            XCTAssertTrue(try body(of: name).contains("CaptureLibraryScope.$explicitPhoto.withValue(true)"), name)
        }
        for name in ["func captureAndAnalyzePhoto(", "private func postStoreHandlers("] {
            XCTAssertTrue(try body(of: name).contains("WearersPhotoScope.$isActive.withValue(true)"), name)
        }
        for name in ["func capturePhotoAndSend(", "func talkAboutViewStill("] {
            XCTAssertFalse(try body(of: name).contains("WearersPhotoScope"), "\(name) answers a question")
        }
    }

    func testAPhotoForAnAnswerDoesNot() async throws {
        let (service, backend) = make()
        let data = try await service.capturePhoto()
        XCTAssertEqual(data, Data([0x01]))
        XCTAssertEqual(backend.fullSizeCount, 0)
    }

    func testABuildWithoutItTakesTheOrdinaryPhoto() async throws {
        let (service, backend) = make(offered: false)
        _ = try await explicitPhoto(service)
        XCTAssertEqual(backend.captureCount, 1)
        XCTAssertEqual(backend.fullSizeCount, 0)
    }

    func testARecordingKeepsItsVideo() async throws {
        let (service, backend) = make()
        service.otherStreamConsumersActive = { true }
        _ = try await explicitPhoto(service)
        XCTAssertEqual(backend.fullSizeCount, 0)
        XCTAssertEqual(backend.captureCount, 1)
    }

    func testAWalkingAidKeepsItsVideoAndTheSmartCamerasHoldDoesNotCount() async throws {
        let (service, backend) = make()
        try await service.claimStream(for: .smartCamera)
        _ = try await explicitPhoto(service)
        XCTAssertEqual(backend.fullSizeCount, 1)
        try await service.claimStream(for: .sceneNarration)
        _ = try await explicitPhoto(service)
        XCTAssertEqual(backend.fullSizeCount, 1, "narration is walking the wearer down a corridor")
        XCTAssertEqual(backend.captureCount, 1)
    }

    /// A camera with one kind of still never offers the other, and answers with the one it has.
    func testTheDefaultIsTheOrdinaryStill() async throws {
        let backend = PlainBackend()
        XCTAssertFalse(backend.takesFullSizePhotos)
        let data = try await backend.captureFullSizePhoto()
        XCTAssertEqual(data, Data([0x07]))
    }

    #if !AVENKIN_PHONE_ONLY
    /// Nothing puts the shutter in place but the experimental lane, and only while the wearer's switch is on.
    func testTheMetaCameraOffersItOnlyWhereTheLaneAndTheSwitchDo() {
        let backend = MetaCameraBackend()
        XCTAssertEqual(MetaCameraBackend.fullSizeShutter != nil, DATExperimentalPolicy.isCompiledIn)
        XCTAssertEqual(backend.takesFullSizePhotos,
                       DATExperimentalPolicy.current(.fullSizePhotos) == .runs)
    }
    #endif
}

@MainActor
private final class PlainBackend: GlassesCameraBackend {
    let capabilities = CameraCapabilities.meta
    let events = PassthroughSubject<CameraBackendEvent, Never>()
    var permissionGranted = false
    func isReady(configuringIfNeeded: Bool) -> Bool { true }
    func ensurePermission() async throws {}
    func capturePhoto() async throws -> Data { Data([0x07]) }
    func startStreaming() async throws {}
    func stopStreaming() async {}
    func tearDown() async {}
}
