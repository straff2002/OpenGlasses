import XCTest
import Speech
@testable import OpenGlasses

/// Memory rewind keeps the last minutes of everything the microphone hears, other people included.
/// The wearer starts it, never the model alone; Medical Compliance mode and a private conversation
/// refuse it; and a rewind is transcribed on the phone or not at all.
@MainActor
final class MemoryRewindPrivacyTests: XCTestCase {

    private var service: MemoryRewindService!

    override func setUp() {
        super.setUp()
        service = MemoryRewindService()
        service.medicalCompliance = { false }
        service.privateConversation = { false }
    }

    override func tearDown() {
        service.stop()
        service = nil
        super.tearDown()
    }

    // MARK: - The wearer confirms a start

    func testStartIsAlwaysConfirmedByThePerson() {
        for agentMode in [false, true] {
            for spelling in ["start", " Start "] {
                let call = ResolvedToolCall.root(name: "memory_rewind", arguments: ["action": spelling],
                                                 origin: .model)
                guard case .confirm(let summary) = ToolAuthorizationPolicy.evaluate(
                    .init(call: call, agentModeEnabled: agentMode)) else {
                    return XCTFail("agentMode=\(agentMode) \(spelling): a start asks first")
                }
                XCTAssertTrue(summary.contains("Start memory rewind"), summary)
            }
        }
    }

    func testRewindStatusAndStopDoNotAsk() {
        let calls: [ToolArguments] = [[:], ["action": "rewind"], ["action": "rewind", "minutes": 2],
                                      ["action": "status"], ["action": "stop"]]
        for args in calls {
            let call = ResolvedToolCall.root(name: "memory_rewind", arguments: args, origin: .model)
            XCTAssertEqual(ToolAuthorizationPolicy.evaluate(.init(call: call, agentModeEnabled: false)),
                           .allow, "\(args)")
        }
        // The Siri and App Intent path: the wearer's own rewind.
        let siri = ResolvedToolCall.root(name: "memory_rewind", arguments: ["action": "rewind"], origin: .user)
        XCTAssertEqual(ToolAuthorizationPolicy.evaluate(.init(call: siri, agentModeEnabled: false)), .allow)
    }

    func testTheToolIsClassifiedByItsStart() {
        let tool = MemoryRewindTool(rewindService: service)
        XCTAssertEqual(tool.executionSemantics.effect, .localMutation)
        XCTAssertEqual(ToolEffectClassifier.nativeClass(name: tool.name, args: ["action": "start"],
                                                        semantics: tool.executionSemantics), .write)
        XCTAssertTrue(ToolEffectClassifier.isReadAction(tool: "memory_rewind", args: ["action": "rewind"]))
        XCTAssertTrue(ToolEffectClassifier.isReadAction(tool: "memory_rewind", args: ["action": "status"]))
        XCTAssertFalse(ToolEffectClassifier.isReadAction(tool: "memory_rewind", args: ["action": "start"]))
        XCTAssertFalse(ToolEffectClassifier.isReadAction(tool: "memory_rewind", args: ["action": "stop"]))
    }

    func testTheDescriptionSaysTheUserStartsIt() {
        let tool = MemoryRewindTool(rewindService: service)
        XCTAssertTrue(tool.description.contains("Never start it on your own initiative"), tool.description)
    }

    // MARK: - Medical Compliance

    func testMedicalComplianceWithholdsTheTool() {
        XCTAssertTrue(Config.hipaaDisabledTools.contains("memory_rewind"))
    }

    func testStartRefusesInMedicalCompliance() {
        service.medicalCompliance = { true }
        XCTAssertEqual(service.start(), .medicalCompliance)
        XCTAssertFalse(service.isActive)
    }

    func testTheToolSaysWhyAStartWasRefused() async throws {
        service.medicalCompliance = { true }
        let tool = MemoryRewindTool(rewindService: service)
        let reply = try await tool.execute(args: ["action": "start"])
        XCTAssertTrue(reply.contains("Medical Compliance"), reply)
        XCTAssertFalse(service.isActive)
    }

    func testARunningBufferStopsOnceMedicalComplianceIsOn() {
        XCTAssertNil(service.start())
        XCTAssertTrue(service.isActive)
        service.medicalCompliance = { true }
        XCTAssertEqual(service.start(), .medicalCompliance)
        XCTAssertFalse(service.isActive, "a refused start stops and clears a running buffer")
    }

    func testTheRefusalIsPure() {
        XCTAssertNil(MemoryRewindService.startRefusal(medicalCompliance: false, privateConversation: false))
        XCTAssertEqual(MemoryRewindService.startRefusal(medicalCompliance: true, privateConversation: false),
                       .medicalCompliance)
        XCTAssertEqual(MemoryRewindService.startRefusal(medicalCompliance: false, privateConversation: true),
                       .privateConversation)
        XCTAssertEqual(MemoryRewindService.startRefusal(medicalCompliance: true, privateConversation: true),
                       .medicalCompliance)
    }

    // MARK: - Private conversation

    func testAPrivateConversationRefusesStartAndRewind() {
        XCTAssertEqual(PrivateToolRule.kind(of: "memory_rewind"), .memoryLike)
        for args in [["action": "start"], ["action": "rewind"], [:]] as [[String: Any]] {
            XCTAssertEqual(PrivateToolRule.decision(tool: "memory_rewind", args: args),
                           .refuse(reason: PrivateToolRule.refusalReason), "\(args)")
        }
        for action in ["status", "stop", " STOP "] {
            XCTAssertEqual(PrivateToolRule.decision(tool: "memory_rewind", args: ["action": action]), .run, action)
        }
    }

    func testTheServiceRefusesToStartInAPrivateConversation() {
        service.privateConversation = { true }
        XCTAssertEqual(service.start(), .privateConversation)
        XCTAssertFalse(service.isActive)
    }

    // MARK: - On the phone only

    func testTheRecognitionRequestStaysOnThePhone() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rewind-test.wav")
        let request = try XCTUnwrap(MemoryRewindService.recognitionRequest(
            for: url, supportsOnDeviceRecognition: true))
        XCTAssertTrue(request.requiresOnDeviceRecognition)
        XCTAssertFalse(request.shouldReportPartialResults)
    }

    func testNoRequestWithoutOnDeviceRecognition() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rewind-test.wav")
        XCTAssertNil(MemoryRewindService.recognitionRequest(for: url, supportsOnDeviceRecognition: false),
                     "never a server request in its place")
        XCTAssertTrue(MemoryRewindService.onDeviceUnavailableMessage.contains("never sent"))
    }
}
