import CoreLocation
import MapKit
import UIKit
import XCTest
@testable import OpenGlasses

/// Plan IW, "What a call came to": the camera, recording, reading and guidance tools title their own
/// call by what it did. A camera that gave no picture never reads as one that was taken.
/// Each call goes through the real router. Every name here is invented.
@MainActor
final class CameraAndRecordingTrailTests: XCTestCase {

    private final class Camera: FilteredStillProviding {
        var result: FilteredStillResult = .unavailable(.filterUnavailable)
        func filteredStill(for scope: PrivacyFilterScope,
                           source: FilteredStillSource) async -> FilteredStillResult { result }
        func cameraRefusalNotice() async -> String? { nil }

        func seesSomething() {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            }
            result = .still(FilteredStill(image: image, scope: .toolPhotoCapture))
        }
    }

    private var probe: TrailProbe!
    private var root: URL!
    private var camera: Camera!
    private var accessibility = false

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CameraAndRecordingTrailTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        probe = TrailProbe()
        camera = Camera()
        accessibility = Config.accessibilityModeEnabled
        Config.setAccessibilityModeEnabled(true)
    }

    override func tearDown() {
        Config.setAccessibilityModeEnabled(accessibility)
        probe.cleanUp()
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    @discardableResult
    private func expect(_ title: String?, _ tool: any NativeTool, _ args: [String: Any], _ note: String = "",
                        file: StaticString = #filePath, line: UInt = #line) async -> String {
        let (reply, made) = await probe.run(tool, args, file: file, line: line)
        XCTAssertEqual(made, title, "\(tool.name) \(args) \(note): \(reply.prefix(200))", file: file, line: line)
        return reply
    }

    // MARK: - The camera

    func testNoPictureIsNotAPhoto() async {
        await expect("Didn't take a photo", CapturePhotoTool(cameraService: camera), [:])
        await expect("Didn't take a picture of a banknote", MoneyIdentifierTool(cameraService: camera), [:])
        await expect("Didn't read a medication label", MedicationIdentifierTool(cameraService: camera), [:])
        await expect("Didn't capture any details with the camera", SmartCaptureTool(cameraService: camera),
                     ["mode": "contact"])
        await expect("Didn't read anything with the camera", ReadingAccessibilityTool(cameraService: camera),
                     ["mode": "read"])
        await expect(nil, ReadingAccessibilityTool(cameraService: camera), ["mode": "define", "term": "frond"],
                     "a word to explain, with no picture")
        camera.seesSomething()
        await expect("Took a photo for you", CapturePhotoTool(cameraService: camera), [:])
        await expect("Took a picture to check a banknote", MoneyIdentifierTool(cameraService: camera), [:])
        await expect("Didn't capture any details with the camera", SmartCaptureTool(cameraService: camera),
                     ["mode": "contact"], "a picture with no words in it")
    }

    func testRememberScene() async {
        let memory = SemanticMemoryStore(directory: root)
        var on = false
        let tool = RememberSceneTool(cameraService: camera, memoryStore: memory, recognize: { _ in "Fern care" },
                                     describe: { _ in "A plant label." }, memoryEnabled: { on },
                                     offlineModeEnabled: { false }, now: { Date(timeIntervalSince1970: 0) })
        await expect("Didn't remember a scene", tool, [:], "memory is off")
        on = true
        await expect("Didn't remember a scene", tool, [:], "no picture")
        camera.seesSomething()
        await expect("Remembered a scene for you", tool, [:])
        XCTAssertEqual(memory.allEntries().count, 1)
    }

    func testLookClosely() async {
        func tool(_ injector: LookCloselyToolTests.FakeInjector?) -> LookCloselyTool {
            LookCloselyTool(
                captureSharpStill: { identity in
                    .captured(jpeg: Data(count: 1024),
                              report: LookCloselyToolTests.usableReport(bytes: 1024, identity: identity))
                },
                injectorProvider: { injector }, cameraSession: { 0 }, posture: { .normal },
                recognizeText: { _ in OCRService.Result(text: "", blocks: []) },
                manualPageContext: { .init() }, utterance: { nil })
        }
        await expect("Didn't get a closer look with the camera", tool(nil), [:], "no live session")
        await expect("Took a closer look with the camera",
                     tool(LookCloselyToolTests.FakeInjector(recorder: .init())), [:])
    }

    // MARK: - Recording

    func testRecordingsThatAreNotRunning() async {
        let audio = AudioRecordingService()
        let tool = AudioRecordingTool(audioRecorder: audio)
        await expect("Didn't stop an audio recording", tool, ["action": "stop"])
        await expect(nil, tool, ["action": "status"])
        withExtendedLifetime(audio) {}

        let video = VideoRecordingService()
        let glasses = CameraService()
        let export = MedicalExportService()
        let recorder = VideoRecordingTool(cameraService: glasses, videoRecorder: video, medicalExportService: export)
        await expect("Didn't stop a video recording", recorder, ["action": "stop"])
        await expect(nil, recorder, ["action": "status"])
        withExtendedLifetime((video, glasses, export)) {}
    }

    func testJobClips() async {
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        let previous = EntitlementTestScope.grant(tier: .team)
        defer {
            UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled")
            EntitlementTestScope.restore(previous)
        }
        var recording = false
        func tool(_ start: Result<TimeInterval, JobClipRecorder.StartRefusal>) -> RecordClipTool {
            RecordClipTool(seams: .init(start: { _, _ in start }, stop: { nil }, isRecording: { recording },
                                        elapsed: { 3 }))
        }
        await expect("Didn't record a clip", tool(.failure(.noOpenJob)), [:])
        await expect("Started recording a clip", tool(.success(30)), [:])
        await expect("Didn't stop a clip", tool(.success(30)), ["action": "stop"])
        await expect(nil, tool(.success(30)), ["action": "status"])
        recording = true
        await expect("Stopped a clip, but it wasn't saved", tool(.success(30)), ["action": "stop"])
    }

    func testInstantReplay() async {
        var saves = false
        let tool = InstantReplayTool(seams: .init(
            save: { request in
                guard saves else { return ReplaySaveOutcome(result: .refused(.couldNotSave)) }
                return ReplaySaveOutcome(result: .saved(destination: request.destination,
                                                        askedSeconds: request.seconds, keptSeconds: request.seconds,
                                                        cappedForJob: false, photosLanded: nil))
            },
            status: { "Keeping the last 40 seconds." }))
        await expect(nil, tool, ["action": "status"])
        await expect("Didn't keep a replay", tool, [:])
        saves = true
        await expect("Kept a replay for you", tool, ["seconds": 30])
    }

    func testMemoryRewind() async {
        let service = MemoryRewindService()
        defer { service.stop() }
        service.privateConversation = { false }
        service.medicalCompliance = { true }
        let tool = MemoryRewindTool(rewindService: service)
        await expect(nil, tool, ["action": "status"])
        await expect("Didn't stop memory rewind", tool, ["action": "stop"], "it was not running")
        await expect("Didn't start memory rewind", tool, ["action": "start"], "Medical Compliance refuses it")
        service.medicalCompliance = { false }
        await expect("Started memory rewind", tool, ["action": "start"])
        await expect("Didn't start memory rewind", tool, ["action": "start"], "it was already running")
        await expect("Stopped memory rewind", tool, ["action": "stop"])
    }

    func testMeetingSummary() async {
        let captions = AmbientCaptionService()
        await expect("Didn't save a meeting summary", MeetingSummaryTool(captionService: captions), [:],
                     "nothing was said")
        captions.insertVisualNote("Planting plan, slide 1")
        await expect(nil, MeetingSummaryTool(captionService: captions), ["save": false], "only told to the wearer")
        LatestMeetingSummary.shared.clear()
    }

    // MARK: - Reading, listening and guidance

    func testReadingSession() async {
        let service = ReadingCompanionService()
        service.store = ReadingSessionStore(directory: root)
        service.ocr = { _ in "text" }
        let tool = ReadingSessionTool(service: service)
        await expect("Didn't change your reading session", tool, ["action": "pause"], "none is open")
        await expect("Didn't change your reading session", tool, ["action": "start"], "no book was named")
        await expect("Started a reading session", tool, ["action": "start", "book": "The Fern Gully Almanac"])
        await expect("Paused your reading session", tool, ["action": "pause"])
        await expect("Didn't change your reading session", tool, ["action": "pause"], "it is already paused")
        await expect("Picked your reading session back up", tool, ["action": "resume"])
        await expect(nil, tool, ["action": "status"])
        await expect("Finished a reading session", tool, ["action": "end"])
        await expect("Didn't change your reading session", tool, ["action": "end"], "it is already over")
    }

    func testTeleprompter() async {
        let service = TeleprompterService(store: TeleprompterScriptStore(directory: root))
        let tool = TeleprompterTool(service: service)
        await expect(nil, tool, ["action": "list"])
        await expect("Didn't change the teleprompter", tool, ["action": "stop"], "it is not running")
        await expect("Didn't start the teleprompter", tool, ["action": "start"], "nothing to read")
        await expect("Didn't save a teleprompter script", tool, ["action": "save"])
        await expect("Saved a teleprompter script", tool,
                     ["action": "save", "title": "Welcome", "text": "Welcome to the glasshouse."])
        await expect("Started the teleprompter", tool,
                     ["action": "start", "text": "Welcome.\nThese are ferns.\nMind the step.", "mode": "voice"])
        await expect("Didn't change the teleprompter", tool, ["action": "back"], "it is at the top")
        await expect("Moved the teleprompter on", tool, ["action": "next"])
        await expect("Moved the teleprompter back", tool, ["action": "back"])
        await expect("Didn't change the teleprompter", tool, ["action": "resume"], "it was not paused")
        await expect("Paused the teleprompter", tool, ["action": "pause"])
        await expect("Resumed the teleprompter", tool, ["action": "resume"])
        await expect("Stopped the teleprompter", tool, ["action": "stop"])
    }

    func testLiveTranslation() async {
        var tool = LiveTranslationTool()
        tool.startConversation = { _ in "The interpreter can't do that language." }
        await expect("Didn't start the interpreter", tool, ["action": "start", "mode": "conversation"])
        let service = LiveTranslationService()
        tool.translationService = service
        await expect(nil, tool, [:], "status is the default")
        await expect("Didn't stop live translation", tool, ["action": "stop"], "it was not running")
        await expect("Didn't change live translation", tool, ["action": "set_language", "target_language": "fr"])
        withExtendedLifetime(service) {}
    }

    func testWalkingGuidanceWithNothingRunning() async {
        NavigationAssistService.shared.stop()
        await expect("Didn't stop walking guidance", NavigationAssistTool(), ["action": "stop"])
        await expect(nil, NavigationAssistTool(), [:], "status is the default")
    }

    func testRing() async {
        let ring = TrailRing()
        let tool = RingTool(backend: { ring }, enabled: { true },
                            deliveryInputs: {
                                .init(activeModelIsLocal: false, shareHealthWithAI: true, hipaaMode: false,
                                      medicalLocalOnly: false)
                            },
                            speaker: { _ in .completed }, clock: { Date() }, locale: Locale(identifier: "en_US"),
                            measurementWait: 5)
        await expect(nil, tool, ["action": "battery"])
        await expect("Didn't measure your blood oxygen", tool, ["action": "oxygen"], "no reading came")
        ring.outcome = .heartRate(72)
        await expect("Measured your heart rate with your ring", tool, ["action": "heart_rate"])
        ring.outcome = .oxygen(97)
        await expect("Measured your blood oxygen with your ring", tool, ["action": "oxygen"])
        await expect("Didn't light up your ring", tool, ["action": "find"], "it did not answer")
        ring.lights = true
        await expect("Lit up your ring", tool, ["action": "find"])
        await expect("Asked your ring to sync", tool, ["action": "sync"])
        ring.isConnected = false
        await expect("Didn't sync your ring", tool, ["action": "sync"], "out of reach")
    }

    func testSafetyChecks() async {
        // Offered only with Field Assist on.
        let fieldAssist = UserDefaults.standard.object(forKey: "fieldAssistEnabled")
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        let entitlement = EntitlementTestScope.grant(tier: .team)
        defer {
            EntitlementTestScope.restore(entitlement)
            UserDefaults.standard.set(fieldAssist, forKey: "fieldAssistEnabled")
        }
        let service = SafetyAssessmentService.shared
        let (store, analyze, vision) = (service.store, service.analyze, service.structuredVision)
        let appCamera = service.camera
        defer {
            service.store = store
            service.analyze = analyze
            service.structuredVision = vision
            service.camera = appCamera
        }
        service.camera = camera
        service.store = SafetyAssessmentStore(directory: root)
        service.structuredVision = StructuredVisionService()
        await expect(nil, SafetyAssessmentTool(), ["action": "history"])
        await expect(nil, SafetyAssessmentTool(), ["action": "score"])
        await expect("Didn't run a safety check", SafetyAssessmentTool(), [:], "no camera view")
    }

    func testDocumentLibrary() async {
        let store = DocumentStore(directory: root)
        var tool = DocumentRAGTool()
        tool.documentStore = store
        await expect(nil, tool, [:], "asking is the default")
        await expect(nil, tool, ["action": "list"])
        await expect("Didn't change your library", tool, ["action": "ingest_text"], "no text")
        await expect("Didn't change your library", tool, ["action": "forget", "name": "Ferns"], "no such document")
        await expect("Added a document to your library", tool,
                     ["action": "ingest_text", "name": "Ferns", "text": "Ferns like shade and damp soil."])
        await expect("Removed a document from your library", tool, ["action": "forget", "name": "Ferns"])
        withExtendedLifetime(store) {}
    }
}

@MainActor
private final class TrailRing: RingToolBackend {
    var isPaired = true
    var isConnected = true
    var battery: Int? = 64
    var lastSync: Date?
    var freshHeartRate: Int?
    var outcome: RingService.MeasurementOutcome = .noReading
    var lights = false
    func measure(_ measurement: RingMeasurement) async -> RingService.MeasurementOutcome { outcome }
    func findRing() async -> Bool { lights }
    func syncNow() {}
}
