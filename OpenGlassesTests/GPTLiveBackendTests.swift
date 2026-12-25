import Combine
import UIKit
import XCTest
@testable import OpenGlasses

/// Plan OQ — GPT-Live behind the live session manager's own surface, over a fake peer connection.
@MainActor
final class GPTLiveBackendTests: XCTestCase {

    @MainActor
    private final class Rig {
        var transports: [FakeGPTLiveTransport] = []
        let timers = FakeGPTLiveSchedule()
        let http: FakeGPTLiveHTTP
        let frames = PassthroughSubject<UIImage, Never>()
        var camera = GPTLiveCameraState()
        var time: TimeInterval = 100
        var presetID = "standard"
        var events: [String] = []
        var calls: [GPTLiveFunctionCall] = []
        private(set) var backend: GPTLiveBackend!

        var transport: FakeGPTLiveTransport { transports[transports.count - 1] }

        init(model: String = "gpt-live-1.2", answer: String = GPTLiveSDPFixture.answer, hasCamera: Bool = true) {
            http = FakeGPTLiveHTTP(answer: answer)
            camera.isOn = hasCamera
            let config = RealtimeModelConfig(id: "m", name: "OpenAI", providerID: "openai",
                                             profileID: RealtimeProtocolProfile.openAILiveV1.rawValue,
                                             endpoint: GPTLiveSessionRequest.endpoint, apiKey: "test-key",
                                             model: model, voice: "marin")
            backend = GPTLiveBackend(model: config, seams: seams())
            backend.cameraSource = GPTLiveCameraSource(frames: frames) { [weak self] in
                self?.camera ?? GPTLiveCameraState()
            }
            backend.onUserSpeechStarted = { [weak self] in self?.events.append("speech") }
            backend.onInputTranscription = { [weak self] in self?.events.append("in:" + $0) }
            backend.onOutputTranscription = { [weak self] in self?.events.append("out:" + $0) }
            backend.onTurnComplete = { [weak self] in self?.events.append("turn") }
            backend.onInterrupted = { [weak self] in self?.events.append("interrupted") }
            backend.onDisconnected = { [weak self] in
                self?.events.append("disconnected:\(self?.backend.reconnecting ?? false):" + ($0 ?? ""))
            }
            backend.onReconnected = { [weak self] in self?.events.append("reconnected") }
            backend.onReconnectExhausted = { [weak self] in self?.events.append("exhausted") }
            backend.onSpokenNotice = { [weak self] in self?.events.append("say:" + $0) }
            backend.onToolCall = { [weak self] in self?.calls.append($0) }
        }

        func seams() -> GPTLiveBackend.Seams {
            let http = http
            let timers = timers
            return GPTLiveBackend.Seams(
                transport: { [weak self] in
                    let transport = FakeGPTLiveTransport()
                    self?.transports.append(transport)
                    return transport
                },
                http: { try await http.send($0) }, gate: { _ in nil },
                schedule: { timers.schedule($0, $1) },
                clock: { [weak self] in self?.time ?? 0 },
                presetID: { [weak self] in self?.presetID ?? "standard" })
        }

        func configure(_ instruction: String = "BASE.", recovered: String? = nil) {
            let tools: [[String: Any]] = [
                ["type": "function", "name": "weather", "description": "Tells the weather. Needs a place."],
                ["type": "function", "name": "look_closely", "description": "Takes a sharp picture."],
            ]
            backend.configure(systemInstruction: instruction, declarations: tools, recovered: recovered)
        }

        func connect() async -> Bool {
            let backend = backend!
            let count = transports.count
            let connecting = Task { await backend.connect() }
            await waitForGPTLive({ self.transports.count > count && self.transport.appliedAnswer != nil }, "the answer")
            transport.startSession()
            return await connecting.value
        }

        func start() async {
            configure()
            let connected = await connect()
            XCTAssertTrue(connected)
        }

        /// The contents of one kind of append, in order.
        func appended(_ kind: String) -> [String] {
            transport.sent.filter { $0["type"] as? String == "session.\(kind).append" }
                .compactMap { $0["content"] as? String }
        }

        func say(_ who: String, _ text: String, from start: Int, to end: Int) {
            transport.receive(#"{"type":"session.\#(who)_transcript.delta","delta":"\#(text)","start_ms":\#(start),"end_ms":\#(end)}"#)
        }

        func session() throws -> [String: Any] {
            let request = try XCTUnwrap(http.requests.last)
            let body = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
            return try XCTUnwrap(body?["session"] as? [String: Any])
        }
    }

    private let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in }

    // MARK: - Starting

    func testAStartPostsTheTwoPromptsAndTheTools() async throws {
        let rig = Rig()
        rig.presetID = "silent"
        rig.backend.toolRules = "TOOL RULES"
        await rig.start()
        XCTAssertEqual(rig.backend.connectionState, .ready)

        let session = try rig.session()
        XCTAssertEqual(session["model"] as? String, "gpt-live-1.2")
        XCTAssertEqual(session["speech_eagerness"] as? String, "low")
        let instructions = try XCTUnwrap(session["instructions"] as? String)
        XCTAssertTrue(instructions.hasPrefix(BlindAssistanceContract.presetPrefix + "BASE."))
        XCTAssertTrue(instructions.contains("- weather: Tells the weather."))
        XCTAssertTrue(instructions.contains(GPTLivePromptComposer.liveVideoLine))
        XCTAssertFalse(instructions.contains("TOOL RULES"))

        let delegation = try XCTUnwrap(session["delegation"] as? [String: Any])
        let responses = try XCTUnwrap(delegation["responses"] as? [String: Any])
        XCTAssertEqual(responses["model"] as? String, "gpt-6-luna")
        let rules = try XCTUnwrap(responses["instructions"] as? String)
        XCTAssertTrue(rules.hasPrefix("TOOL RULES"))
        XCTAssertTrue(rules.hasSuffix(PromptInjectionPolicy.systemPromptPolicy))
        let tools = try XCTUnwrap(responses["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.compactMap { $0["name"] as? String }, ["weather"], "no tool that needs a still picture")
    }

    func testARefusedKeyEndsTheStartWithItsReason() async {
        let rig = Rig()
        rig.http.status = 401
        rig.http.body = "{}"
        rig.configure()
        let connected = await rig.backend.connect()
        XCTAssertFalse(connected)
        XCTAssertEqual(rig.backend.connectionState, .error(GPTLiveStartFailure.keyRejected.spokenReason))
        XCTAssertFalse(rig.backend.reconnecting)
        XCTAssertEqual(rig.events, [])
    }

    func testStoppingDuringAStartEndsIt() async {
        let rig = Rig()
        rig.configure()
        let backend = rig.backend!
        let connecting = Task { await backend.connect() }
        await waitForGPTLive({ rig.transports.last?.appliedAnswer != nil }, "the answer")
        backend.disconnect()
        let connected = await connecting.value
        XCTAssertFalse(connected)
        XCTAssertEqual(backend.connectionState, .disconnected)
        XCTAssertEqual(rig.transport.closeCount, 1)
    }

    func testAReconfigureSendsOnlyWhatIsNew() async {
        let rig = Rig()
        await rig.start()
        rig.configure("BASE.\n\nVISION: look.")
        XCTAssertEqual(rig.appended("instructions"), ["VISION: look."])
        XCTAssertTrue(rig.transport.sentTypes.contains("session.update"))
        rig.configure("BASE.\n\nVISION: look.")
        XCTAssertEqual(rig.appended("instructions"), ["VISION: look."])
        XCTAssertEqual(rig.transports.count, 1)
    }

    func testALongInstructionIsFinishedAfterTheStart() async throws {
        let rig = Rig()
        let vault = (0..<200).map { "Section \($0). " + String(repeating: "word ", count: 80) }
        rig.configure((["BASE."] + vault).joined(separator: "\n\n") + PromptInjectionPolicy.systemPromptPolicy)
        let connected = await rig.connect()
        XCTAssertTrue(connected)
        let instructions = try XCTUnwrap(try rig.session()["instructions"] as? String)
        XCTAssertLessThanOrEqual(GPTLiveTokens.estimate(instructions), 16_384)
        XCTAssertFalse(instructions.contains("Section 199."))
        let sent = rig.appended("instructions")
        XCTAssertTrue(sent.joined().contains("Section 199."))
        XCTAssertTrue(sent.allSatisfy { GPTLiveTokens.estimate($0) <= 500 })
    }

    // MARK: - Turns

    func testAQuestionAndItsAnswerArriveInOrder() async {
        let rig = Rig(hasCamera: false)
        await rig.start()
        rig.say("input", "What is", from: 0, to: 400)
        XCTAssertTrue(rig.backend.isUserSpeaking)
        rig.say("input", " this?", from: 400, to: 800)
        rig.say("output", "A lamp", from: 1200, to: 1500)
        XCTAssertEqual(rig.events, ["speech"], "the answer waits for the question")
        rig.timers.fire(1.5)
        XCTAssertEqual(rig.events, ["speech", "in:What is this?", "out:A lamp", "turn"])
        XCTAssertFalse(rig.backend.isUserSpeaking)
        XCTAssertFalse(rig.backend.isModelSpeaking)
    }

    func testAWearerWhoCutsTheAnswerOffInterruptsIt() {
        var mapper = GPTLiveTurnMapper()
        XCTAssertEqual(mapper.fragment(.model, "The first"), [.output("The first")])
        XCTAssertEqual(mapper.fragment(.wearer, "Stop"), [])
        XCTAssertEqual(mapper.ended(.model(text: "The first", startMs: 0, endMs: 1)),
                       [.interrupted, .turnComplete, .speechStarted])
        XCTAssertEqual(mapper.fragment(.model, "Yes?"), [])
        XCTAssertEqual(mapper.ended(.wearer(text: "Stop", startMs: 1, endMs: 2)), [.input("Stop"), .output("Yes?")])
        XCTAssertEqual(mapper.ended(.model(text: "Yes?", startMs: 3, endMs: 4)), [.turnComplete])
    }

    func testAModelThatTalksOnAnswersTheWearersWords() {
        var mapper = GPTLiveTurnMapper()
        _ = mapper.fragment(.model, "It is")
        _ = mapper.fragment(.wearer, "Louder")
        XCTAssertEqual(mapper.fragment(.model, " a lamp"), [.output(" a lamp")])
        XCTAssertEqual(mapper.ended(.wearer(text: "Louder", startMs: 1, endMs: 2)),
                       [.turnComplete, .speechStarted, .input("Louder")])
        XCTAssertEqual(mapper.fragment(.model, "IT IS"), [.output("IT IS")])
        XCTAssertEqual(mapper.ended(.model(text: "", startMs: 0, endMs: 4)), [.turnComplete])
    }

    // MARK: - Tools, text and mute

    func testAToolCallGoesOutAndItsResultComesBackOnce() async {
        let rig = Rig(hasCamera: false)
        await rig.start()
        rig.transport.receive(#"{"type":"response.event","delegation_id":"d","event":{"type":"response.created","response":{"id":"r"}}}"#)
        rig.transport.receive(#"{"type":"response.event","delegation_id":"d","event":{"type":"response.output_item.done","item":{"type":"function_call","call_id":"c","name":"weather","arguments":"{}"}}}"#)
        rig.transport.receive(#"{"type":"response.event","delegation_id":"d","event":{"type":"response.completed","response":{"id":"r"}}}"#)
        XCTAssertEqual(rig.calls.map(\.callID), ["c"])
        rig.backend.toolFinished(callID: "c", output: "Sunny")
        rig.backend.toolFinished(callID: "c", output: "Sunny")
        XCTAssertEqual(rig.transport.sentTypes, ["response.item.create", "response.create"])
        rig.backend.disconnect()
        let sent = rig.transport.sent.count
        rig.backend.toolFinished(callID: "c", output: "late")
        XCTAssertEqual(rig.transport.sent.count, sent)
    }

    func testTextGoesInAsWhatItIs() async {
        let rig = Rig(hasCamera: false)
        await rig.start()
        rig.backend.inform("Battery is low.")
        rig.backend.sendText("What time is it?", completeTurn: true, toolsAllowed: true)
        rig.backend.sendText("Say the timer ended.", completeTurn: true, toolsAllowed: false)
        XCTAssertEqual(rig.appended("thinking"),
                       ["Battery is low.", "The wearer typed \"What time is it?\". Reply aloud now."])
        XCTAssertEqual(rig.appended("instructions"), ["Say the timer ended."])
    }

    func testMuteReachesTheMicrophoneAndTheSession() async {
        let rig = Rig(hasCamera: false)
        await rig.start()
        rig.backend.startAudio()
        rig.backend.setMuted(true)
        rig.backend.setMuted(true)
        XCTAssertFalse(rig.transport.isMicrophoneEnabled)
        rig.backend.setMuted(false)
        XCTAssertTrue(rig.transport.isMicrophoneEnabled)
        XCTAssertEqual(rig.transport.sentTypes, ["session.input_audio.mute", "session.input_audio.unmute"])
    }

    // MARK: - A reply the app stops

    /// A session whose model is part-way through a reply that has just been stopped.
    private func stoppedReply() async -> Rig {
        let rig = Rig(hasCamera: false)
        await rig.start()
        rig.say("output", "It is safe", from: 0, to: 400)
        XCTAssertFalse(rig.transport.isOutputSilenced)
        rig.backend.cancelResponse()
        XCTAssertTrue(rig.transport.isOutputSilenced)
        XCTAssertEqual(rig.appended("instructions").count, 1)
        return rig
    }

    func testAStoppedReplyIsSilentUntilItsTurnEnds() async {
        let rig = await stoppedReply()
        rig.say("output", " to cross.", from: 400, to: 800)
        XCTAssertTrue(rig.transport.isOutputSilenced, "the rest of the same reply")
        rig.timers.fire(1.5)
        XCTAssertFalse(rig.transport.isOutputSilenced)
        XCTAssertFalse(rig.timers.waiting.contains(GPTLiveBackend.silenceLimit))
    }

    func testTheModelIsHeardAgainWhenTheWearerSpeaks() async {
        let rig = await stoppedReply()
        rig.say("input", "What?", from: 600, to: 900)
        XCTAssertFalse(rig.transport.isOutputSilenced)
        XCTAssertFalse(rig.timers.waiting.contains(GPTLiveBackend.silenceLimit))
    }

    func testAStoppedReplyNeverSilencesForLongerThanTheLimit() async {
        let rig = await stoppedReply()
        rig.backend.cancelResponse()
        XCTAssertEqual(rig.timers.waiting.filter { $0 == 8 }.count, 1, "one wait, however often it is stopped")
        rig.timers.fire(8)
        XCTAssertFalse(rig.transport.isOutputSilenced)
    }

    /// The reply check can also stop a reply as its turn ends, with its last words still playing.
    func testAReplyStoppedAsItEndsIsSilenced() async {
        let rig = Rig(hasCamera: false)
        await rig.start()
        rig.backend.onTurnComplete = { [weak rig] in rig?.backend.cancelResponse() }
        rig.say("output", "It is safe", from: 0, to: 400)
        rig.timers.fire(1.5)
        XCTAssertTrue(rig.transport.isOutputSilenced)
        rig.timers.fire(8)
        XCTAssertFalse(rig.transport.isOutputSilenced)
    }

    func testAReplacementSessionIsNeverSilent() async {
        let rig = await stoppedReply()
        rig.transport.onDisconnected?()
        XCTAssertFalse(rig.timers.waiting.contains(8))
        rig.timers.fire(1)
        await waitForGPTLive({ rig.transports.count == 2 && rig.transport.appliedAnswer != nil }, "a second session")
        rig.transport.startSession()
        await waitForGPTLive({ rig.events.last == "reconnected" }, "reconnected")
        XCTAssertFalse(rig.transport.isOutputSilenced)
        rig.backend.cancelResponse()
        XCTAssertTrue(rig.transport.isOutputSilenced, "and it can be stopped in its turn")
    }

    // MARK: - Camera

    func testTheCameraIsSentWhileItIsOnAndTheModelIsToldWhenItGoes() async {
        let rig = Rig()
        await rig.start()
        XCTAssertTrue(rig.transport.isCameraAttached)
        rig.frames.send(image)
        XCTAssertEqual(rig.transport.frames.count, 1)

        rig.camera.isOn = false
        rig.timers.fire(1)
        XCTAssertFalse(rig.transport.isCameraAttached)
        rig.time += 1
        rig.frames.send(image)
        XCTAssertEqual(rig.transport.frames.count, 1)

        rig.camera.isOn = true
        rig.timers.fire(1)
        XCTAssertTrue(rig.transport.isCameraAttached)
        XCTAssertEqual(rig.appended("instructions"),
                       [GPTLiveCameraNotes.View.off.note, GPTLiveCameraNotes.View.on.note])
        XCTAssertEqual(rig.backend.videoFramesSent, 1)
    }

    func testAPinHoldsItsFrameAndIsSaidOnce() async {
        let rig = Rig()
        await rig.start()
        rig.camera.pinned = image
        rig.timers.fire(1)
        rig.time += 1
        rig.frames.send(image)
        rig.timers.fire(1)
        XCTAssertEqual(rig.transport.frames.count, 2, "the held frame twice, and no live one")
        rig.camera.pinned = nil
        rig.timers.fire(1)
        XCTAssertEqual(rig.appended("instructions"),
                       [GPTLiveCameraNotes.View.pinned.note, GPTLiveCameraNotes.View.on.note])
    }

    func testALockedPhoneWithTheBlurOnIsSaidOnceAndTheViewComesBack() async {
        let rig = Rig()
        await rig.start()
        rig.camera.isBlurOn = true
        rig.camera.isPhoneActive = false
        rig.time += 3
        rig.timers.fire(1)
        XCTAssertEqual(rig.events, ["say:The camera view is paused while the phone is locked."])
        XCTAssertFalse(rig.transport.isCameraAttached)
        rig.camera.isPhoneActive = true
        rig.time += 1
        rig.frames.send(image)
        XCTAssertTrue(rig.transport.isCameraAttached)
        XCTAssertEqual(rig.transport.frames.count, 1)
        XCTAssertEqual(rig.appended("instructions"),
                       [GPTLiveCameraNotes.View.withheld.note, GPTLiveCameraNotes.View.on.note])
        rig.camera.isPhoneActive = false
        rig.time += 3
        rig.timers.fire(1)
        XCTAssertEqual(rig.events.count, 1)
    }

    func testAToolUsingTheCameraIsNotAGapInTheView() async {
        let rig = Rig()
        await rig.start()
        rig.backend.setCameraHeld(true)
        rig.time += 20
        rig.timers.fire(1)
        rig.backend.setCameraHeld(false)
        rig.timers.fire(1)
        XCTAssertEqual(rig.appended("instructions"), [])
        rig.time += 3
        rig.timers.fire(1)
        XCTAssertEqual(rig.appended("instructions"), [GPTLiveCameraNotes.View.off.note])
        XCTAssertEqual(rig.events, [], "nothing is said to the wearer for an ordinary gap")
    }

    func testARefusedCameraLeavesAVoiceConversation() async {
        let rig = Rig(answer: GPTLiveSDPFixture.answerWithoutVideo)
        await rig.start()
        XCTAssertEqual(rig.backend.connectionState, .ready)
        XCTAssertEqual(rig.appended("instructions"), [GPTLivePromptComposer.cameraOffLine])
        XCTAssertEqual(rig.events, ["say:This conversation has no camera view."])
        rig.frames.send(image)
        XCTAssertEqual(rig.transport.frames.count, 0)
    }

    func testAModelWithoutVideoIsNeverOfferedAny() async throws {
        let rig = Rig(model: "gpt-live-1.1")
        await rig.start()
        XCTAssertEqual(rig.transport.offeredVideo, false)
        let instructions = try XCTUnwrap(try rig.session()["instructions"] as? String)
        XCTAssertTrue(instructions.contains(GPTLivePromptComposer.cameraOffLine))
        XCTAssertFalse(rig.transport.cameraWasTouched)
    }

    // MARK: - What the manager says about the camera

    /// The live session manager's own instruction, with and without pictures.
    private func managerInstruction(pictures: Bool) -> String {
        let manager = RealtimeSessionManager()
        manager.useModelForTesting(RealtimeModelConfig(
            id: "m", name: "OpenAI", providerID: "openai", profileID: RealtimeProtocolProfile.openAILiveV1.rawValue,
            endpoint: GPTLiveSessionRequest.endpoint, apiKey: "test-key", model: "gpt-live-1.2", voice: "marin"))
        manager.isCameraStreaming = true
        manager.isCameraStreaming = pictures
        return manager.systemInstructionForTesting()
    }

    private func startedWithPictures() async -> Rig {
        let rig = Rig()
        rig.configure(managerInstruction(pictures: true))
        let connected = await rig.connect()
        XCTAssertTrue(connected)
        XCTAssertEqual(rig.appended("instructions"), [])
        return rig
    }

    func testPicturesThatStopAndReturnAreToldEachTime() async throws {
        let audioOnly = Config.audioOnlyMode
        Config.setAudioOnlyMode(false)
        defer { Config.setAudioOnlyMode(audioOnly) }
        let rig = await startedWithPictures()
        let gone = "You are not receiving camera images now."
        let here = "You can see through their camera"

        rig.configure(managerInstruction(pictures: false))
        rig.configure(managerInstruction(pictures: true))
        var sent = rig.appended("instructions")
        XCTAssertEqual(sent.count, 2)
        guard sent.count == 2 else { return }
        XCTAssertTrue(sent[0].contains(gone))
        XCTAssertTrue(sent[1].contains(here))
        XCTAssertFalse(sent[1].contains(gone))

        rig.configure(managerInstruction(pictures: false))
        sent = rig.appended("instructions")
        XCTAssertEqual(sent.count, 3)
        XCTAssertEqual(sent.last, sent.first)
        for text in sent {
            XCTAssertTrue(text.hasSuffix(GPTLiveCameraNotes.quietly))
            XCTAssertLessThanOrEqual(GPTLiveTokens.estimate(text), GPTLiveContextChunker.maxTokensPerAppend)
        }
    }

    func testTheSameCameraStateIsToldOnce() async {
        let audioOnly = Config.audioOnlyMode
        Config.setAudioOnlyMode(false)
        defer { Config.setAudioOnlyMode(audioOnly) }
        let rig = await startedWithPictures()
        rig.configure(managerInstruction(pictures: true))
        XCTAssertEqual(rig.appended("instructions"), [])
        rig.configure(managerInstruction(pictures: false))
        rig.configure(managerInstruction(pictures: false))
        XCTAssertEqual(rig.appended("instructions").count, 1)
    }

    private let sees = "BASE.\n\nVISION:\nYou can see."
    private let blind = "BASE.\n\nVISION:\nYou have no images."

    /// The manager counts frames before the blur; the track carries them only after it.
    func testReturningPicturesNeverPromiseAViewTheTrackDoesNotCarry() async {
        let rig = Rig()
        rig.configure(sees)
        let connected = await rig.connect()
        XCTAssertTrue(connected)
        rig.camera.isBlurOn = true
        rig.camera.isPhoneActive = false
        rig.time += 3
        rig.timers.fire(1)
        rig.configure(blind)
        rig.configure(sees)
        XCTAssertEqual(rig.appended("instructions").last,
                       "VISION:\nYou can see.\n" + GPTLiveCameraNotes.View.withheld.note)
    }

    func testASessionWhoseCameraWasRefusedIsNeverToldItCanSee() async {
        let rig = Rig(answer: GPTLiveSDPFixture.answerWithoutVideo)
        rig.configure(blind)
        let connected = await rig.connect()
        XCTAssertTrue(connected)
        rig.configure(sees)
        XCTAssertEqual(rig.appended("instructions"), [GPTLivePromptComposer.cameraOffLine])
    }

    func testAVaultParagraphThatLooksLikeTheCameraIsAnOrdinaryFact() async {
        let rig = Rig()
        rig.configure(sees)
        let connected = await rig.connect()
        XCTAssertTrue(connected)
        rig.configure(sees + "\n\nVISION:\nYou need goggles.")
        rig.configure(sees + "\n\nVISION:\nYou need goggles.")
        XCTAssertEqual(rig.appended("instructions"), ["VISION:\nYou need goggles."])
    }

    // MARK: - Ending

    private func replace(_ rig: Rig) async {
        let count = rig.transports.count
        rig.transport.onDisconnected?()
        rig.timers.fire(1)
        await waitForGPTLive({ rig.transports.count > count && rig.transport.appliedAnswer != nil }, "a replacement")
        rig.events = []
        rig.transport.startSession()
        await waitForGPTLive({ rig.events.last == "reconnected" }, "reconnected")
    }

    /// A camera refresh carries the handover inside the instruction and doesn't mark it.
    func testARefreshNeitherRepeatsTheHandoverNorKeepsItForTheNextSession() async throws {
        let rig = Rig()
        rig.configure(sees)
        let connected = await rig.connect()
        XCTAssertTrue(connected)
        await replace(rig)
        let first = "EARLIER: a lamp."
        rig.configure(sees + "\n\n" + first, recovered: first)
        rig.configure(blind + "\n\n" + first)
        rig.configure(sees + "\n\n" + first)
        XCTAssertEqual(rig.appended("instructions").filter { $0.contains(first) }.count, 1)
        XCTAssertEqual(rig.appended("instructions").count, 3)

        await replace(rig)
        let instructions = try XCTUnwrap(try rig.session()["instructions"] as? String)
        XCTAssertFalse(instructions.contains(first), "the replacement gets a newer one")
        let second = "EARLIER: a lamp, then a door."
        rig.configure(sees + "\n\n" + second, recovered: second)
        rig.configure(blind + "\n\n" + second)
        XCTAssertEqual(rig.appended("instructions").filter { $0.contains(second) }.count, 1)
        XCTAssertFalse(rig.appended("instructions").contains { $0.contains(first) })
    }

    /// A conversation carried over from another assistant comes in with the start, unmarked.
    func testAHandoverTheSessionStartedWithIsNotSentAgain() async throws {
        let rig = Rig()
        let carried = "\n\nEARLIER: a lamp."
        rig.configure(sees + carried)
        let connected = await rig.connect()
        XCTAssertTrue(connected)
        let instructions = try XCTUnwrap(try rig.session()["instructions"] as? String)
        XCTAssertTrue(instructions.contains("EARLIER: a lamp."))
        rig.configure(blind + carried)
        rig.configure(sees + carried)
        XCTAssertEqual(rig.appended("instructions").count, 2)
        XCTAssertFalse(rig.appended("instructions").contains { $0.contains("EARLIER") })
    }

    func testALostSessionIsReplacedAndTheHandoverIsSentOnce() async throws {
        let rig = Rig(hasCamera: false)
        await rig.start()
        rig.transport.onDisconnected?()
        XCTAssertTrue(rig.backend.reconnecting)
        XCTAssertEqual(rig.events, ["disconnected:true:"])
        rig.timers.fire(1)
        await waitForGPTLive({ rig.transports.count == 2 && rig.transport.appliedAnswer != nil }, "a second session")
        rig.transport.startSession()
        await waitForGPTLive({ rig.events.last == "reconnected" }, "reconnected")
        XCTAssertFalse(rig.backend.reconnecting)
        XCTAssertEqual(rig.backend.connectionState, .ready)

        rig.configure("BASE.\n\nEARLIER: they asked about a lamp.", recovered: "EARLIER: they asked about a lamp.")
        XCTAssertEqual(rig.appended("instructions"), ["EARLIER: they asked about a lamp."])

        rig.transport.onDisconnected?()
        rig.timers.fire(1)
        await waitForGPTLive({ rig.transports.count == 3 && rig.transport.appliedAnswer != nil }, "a third session")
        let instructions = try XCTUnwrap(try rig.session()["instructions"] as? String)
        XCTAssertFalse(instructions.contains("EARLIER"), "an old handover is not started with again")
    }

    func testAReplacementThatIsRefusedGivesUp() async {
        let rig = Rig(hasCamera: false)
        await rig.start()
        rig.transport.onDisconnected?()
        rig.http.status = 401
        rig.http.body = "{}"
        rig.timers.fire(1)
        await waitForGPTLive({ rig.events.last == "exhausted" }, "the end of the ladder")
        XCTAssertFalse(rig.backend.reconnecting)
    }

    func testAContentEndIsSaidAndNeverRetried() async {
        let rig = Rig(hasCamera: false)
        await rig.start()
        rig.transport.receive(#"{"type":"session.closed","reason":"content","usage":{"seconds":9}}"#)
        XCTAssertEqual(rig.events, ["say:OpenAI ended this conversation.",
                                    "disconnected:false:OpenAI ended this conversation."])
        XCTAssertEqual(rig.transports.count, 1)
        XCTAssertEqual(rig.timers.waiting, [])
    }

    func testStoppingWaitsForTheGoodbyeInTheBackground() async {
        let rig = Rig()
        await rig.start()
        rig.backend.startAudio()
        rig.frames.send(image)
        rig.transport.answersClose = false
        rig.backend.disconnect()
        XCTAssertEqual(rig.backend.connectionState, .disconnected)
        XCTAssertFalse(rig.transport.isAudioRunning)
        XCTAssertFalse(rig.transport.isCameraAttached)
        XCTAssertEqual(rig.transport.sentTypes.last, "session.close")
        XCTAssertEqual(rig.transport.closeCount, 0)
        rig.transport.receive(#"{"type":"session.closed","reason":"close_requested","usage":{"seconds":60,"video_seconds":30}}"#)
        XCTAssertEqual(rig.transport.closeCount, 1)
        XCTAssertEqual(rig.events, [])
        let last = GPTLiveSessionFigures.shared.last
        XCTAssertEqual(last?.usage?.seconds, 60)
        XCTAssertEqual(last?.framesSent, 1)
        XCTAssertEqual(last?.closeReason, "close_requested")
        XCTAssertEqual(last?.isUsageConfirmed, true)
    }

    // MARK: - Behind the provider session

    func testTheProviderSessionRoutesToolsBothWays() async {
        let rig = Rig(hasCamera: false)
        let model = RealtimeModelConfig(id: "m", name: "OpenAI", providerID: "openai",
                                        profileID: RealtimeProtocolProfile.openAILiveV1.rawValue,
                                        endpoint: GPTLiveSessionRequest.endpoint, apiKey: "test-key",
                                        model: "gpt-live-1.2", voice: "")
        let session = RealtimeProviderSession(model: model, liveSeams: rig.seams())
        var names: [String] = []
        session.onToolCall = { names += $0.functionCalls.map(\.name) }
        let connecting = Task { await session.connect() }
        await waitForGPTLive({ rig.transports.last?.appliedAnswer != nil }, "the answer")
        rig.transport.startSession()
        let connected = await connecting.value
        XCTAssertTrue(connected)
        XCTAssertFalse(session.inputTranscriptionIsDelta)
        rig.transport.receive(#"{"type":"response.event","delegation_id":"d","event":{"type":"response.output_item.done","item":{"type":"function_call","call_id":"c","name":"weather","arguments":"{}"}}}"#)
        XCTAssertEqual(names, ["weather"])
        let response: [String: Any] = ["id": "c", "name": "weather", "response": ["result": "Sunny"]]
        session.sendToolResponse(["toolResponse": ["functionResponses": [response]]])
        XCTAssertEqual(rig.transport.sentTypes, ["response.item.create"])
        session.disconnect()
        XCTAssertEqual(session.connectionState, .disconnected)
    }
}

/// Plan OQ — when a GPT-Live session has a view.
final class GPTLiveCameraPolicyTests: XCTestCase {
    private func view(on: Bool = true, pinned: Bool = false, blur: Bool = false, active: Bool = true,
                      quiet: TimeInterval = 0) -> GPTLiveCameraNotes.View {
        GPTLiveCameraPolicy.view(isOn: on, isPinned: pinned, isBlurOn: blur, isPhoneActive: active,
                                 secondsWithoutFrame: quiet)
    }

    func testTheView() {
        XCTAssertEqual(view(), .on)
        XCTAssertEqual(view(on: false, pinned: true), .off)
        XCTAssertEqual(view(pinned: true, quiet: 60), .pinned)
        XCTAssertEqual(view(quiet: 2.9), .on)
        XCTAssertEqual(view(quiet: 3), .off)
        XCTAssertEqual(view(blur: true, active: false, quiet: 3), .withheld)
        XCTAssertEqual(view(blur: true, active: true, quiet: 3), .off)
        XCTAssertEqual(view(blur: false, active: false, quiet: 3), .off)
    }
}
