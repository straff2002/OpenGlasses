import XCTest
@testable import OpenGlasses

/// The session card's status row as VoiceOver reads it.
final class SessionCardSpokenStatusTests: XCTestCase {

    private func camera(_ phase: CameraReadiness.Phase) -> String {
        CameraReadiness(phase: phase, frameAge: nil, session: 1, userWantsStream: true).statusPhrase
    }

    private func line(_ label: String, state: String = "Listening...", modelID: String? = nil,
                      liveMode: String? = nil, camera phase: CameraReadiness.Phase) -> String {
        SessionCardSpokenStatus.line(state: state, modeLabel: label,
                                     live: .init(modelID: modelID, liveModeName: liveMode, camera: camera(phase)))
    }

    func testDirectSaysTheStateAndTheModelAndNoCamera() {
        XCTAssertEqual(SessionCardSpokenStatus.line(state: "Ready", modeLabel: "Voice \u{00B7} Claude", live: nil),
                       "Ready, Voice, Claude")
    }

    func testGeminiLiveInEachCameraState() {
        XCTAssertEqual(line("Gemini Live", camera: .ready), "Listening, Gemini Live, \(camera(.ready))")
        XCTAssertEqual(line("Gemini Live", camera: .paused), "Listening, Gemini Live, \(camera(.paused))")
        XCTAssertEqual(line("Gemini Live", camera: .stopped), "Listening, Gemini Live, \(camera(.stopped))")
    }

    func testOpenAIRealtimeNamesItsModelThenTheLiveModeThenTheCamera() {
        for phase in [CameraReadiness.Phase.ready, .paused, .stopped] {
            XCTAssertEqual(line("OpenAI", modelID: "gpt-realtime-2.1", liveMode: "Blind Assistant", camera: phase),
                           "Listening, OpenAI, gpt-realtime-2.1, Blind Assistant, \(camera(phase))")
            XCTAssertEqual(line("OpenAI", modelID: "gpt-realtime-2.1", camera: phase),
                           "Listening, OpenAI, gpt-realtime-2.1, \(camera(phase))")
        }
    }

    func testAModelAlreadyInTheNameIsSaidOnce() {
        XCTAssertEqual(line("GPT-Realtime-2.1", modelID: "gpt-realtime-2.1", camera: .ready),
                       "Listening, GPT-Realtime-2.1, \(camera(.ready))")
        XCTAssertEqual(line("My server", modelID: "", camera: .ready), "Listening, My server, \(camera(.ready))")
    }

    func testTheEllipsisIsNotRead() {
        XCTAssertEqual(line("Gemini Live", state: "Connecting\u{2026}", camera: .stopped),
                       "Connecting, Gemini Live, \(camera(.stopped))")
    }

    /// The three states a wearer has to tell apart by ear.
    func testTheCameraPhrasesDiffer() {
        XCTAssertEqual(Set([camera(.ready), camera(.paused), camera(.stopped)]).count, 3)
        XCTAssertFalse(camera(.stopped).isEmpty)
    }
}
