import XCTest
@testable import OpenGlasses

/// Plan OQ — the data channel's messages, on the examples in OpenAI's reference.
final class GPTLiveEventTests: XCTestCase {

    private func decode(_ text: String) throws -> GPTLiveEvent {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        return GPTLiveEvent.decode(json)
    }

    func testTheSessionsOwnEvents() throws {
        XCTAssertEqual(try decode(#"{"type":"session.started","event_id":"e","session":{"id":"live_123","speech_eagerness":"medium"}}"#),
                       .started(sessionID: "live_123", eagerness: "medium"))
        XCTAssertEqual(try decode(#"{"type":"session.input_transcript.delta","delta":"What is","start_ms":1000,"end_ms":1200}"#),
                       .inputTranscript(text: "What is", startMs: 1000, endMs: 1200))
        XCTAssertEqual(try decode(#"{"type":"session.output_transcript.delta","delta":" It is","start_ms":1500,"end_ms":1700}"#),
                       .outputTranscript(text: " It is", startMs: 1500, endMs: 1700))
        XCTAssertEqual(try decode(#"{"type":"session.paused"}"#), .paused)
        XCTAssertEqual(try decode(#"{"type":"session.resumed"}"#), .resumed)
        XCTAssertEqual(try decode(#"{"type":"session.input_audio.muted","client_event_id":"mute_1"}"#),
                       .muted(clientEventID: "mute_1"))
        XCTAssertEqual(try decode(#"{"type":"session.input_audio.unmuted"}"#), .unmuted(clientEventID: nil))
        XCTAssertEqual(try decode(#"{"type":"session.updated","client_event_id":"u1","session":{}}"#),
                       .updated(clientEventID: "u1"))
    }

    func testUsageKeepsWhatWasGiven() throws {
        let full = #"{"type":"session.usage.updated","usage":{"seconds":12,"active_seconds":10,"paused_seconds":2,"video_seconds":6},"context_window":{"usage_ratio":0.42}}"#
        XCTAssertEqual(try decode(full), .usage(GPTLiveUsage(seconds: 12, activeSeconds: 10, pausedSeconds: 2,
                                                             videoSeconds: 6, contextRatio: 0.42)))
        XCTAssertEqual(try decode(#"{"type":"session.usage.updated","usage":{"seconds":12.5}}"#),
                       .usage(GPTLiveUsage(seconds: 12.5)))
    }

    func testClosingSaysWhy() throws {
        let reasons: [(String, GPTLiveEvent.CloseReason)] = [
            ("close_requested", .closeRequested), ("expired", .expired), ("content", .content),
            ("remote_hangup", .remoteHangup), ("connection_lost", .connectionLost), ("something_new", .unknown),
        ]
        for (raw, reason) in reasons {
            XCTAssertEqual(try decode(#"{"type":"session.closed","reason":"\#(raw)","usage":{"seconds":90}}"#),
                           .closed(reason: reason, usage: GPTLiveUsage(seconds: 90)), raw)
        }
        XCTAssertEqual(try decode(#"{"type":"session.closed"}"#), .closed(reason: .unknown, usage: nil))
    }

    func testAcknowledgements() throws {
        XCTAssertEqual(try decode(#"{"type":"session.thinking.appended","client_event_id":"c1","start_ms":0}"#),
                       .acknowledged(.thinking, clientEventID: "c1"))
        XCTAssertEqual(try decode(#"{"type":"session.commentary.appended"}"#),
                       .acknowledged(.commentary, clientEventID: nil))
        XCTAssertEqual(try decode(#"{"type":"session.instructions.appended","client_event_id":"i"}"#),
                       .acknowledged(.instructions, clientEventID: "i"))
    }

    /// The reference doesn't show which side carries the response id.
    func testADelegationsResponseIDIsReadFromEitherPlace() throws {
        XCTAssertEqual(try decode(#"{"type":"session.delegation.created","delegation":{"id":"item_abc","type":"delegation","target":"client"}}"#),
                       .delegationCreated(id: "item_abc", target: "client", responseID: nil))
        let inside = #"{"type":"session.delegation.created","delegation":{"id":"d","target":"responses","response_id":"resp_1"}}"#
        let beside = #"{"type":"session.delegation.created","response_id":"resp_1","delegation":{"id":"d","target":"responses"}}"#
        for text in [inside, beside] {
            XCTAssertEqual(try decode(text), .delegationCreated(id: "d", target: "responses", responseID: "resp_1"))
        }
    }

    func testADelegationsPictureIsDropped() throws {
        let event = try decode(#"{"type":"session.delegation.video.delta","delegation_id":"d","frame_index":0,"mime_type":"image/jpeg","delta":"QUJD"}"#)
        XCTAssertEqual(event, .delegationVideoFrame(delegationID: "d"))
        XCTAssertFalse(String(describing: event).contains("QUJD"))
    }

    func testTheBackendsEvents() throws {
        XCTAssertEqual(try decode(#"{"type":"response.event","delegation_id":"d","event":{"type":"response.created","response":{"id":"resp_1"}}}"#),
                       .responseCreated(delegationID: "d", responseID: "resp_1"))
        let call = #"{"type":"response.event","delegation_id":"d","event":{"type":"response.output_item.done","output_index":0,"item":{"type":"function_call","id":"fc_1","call_id":"call_123","name":"get_weather","arguments":"{\"city\":\"Paris\"}"}}}"#
        XCTAssertEqual(try decode(call),
                       .functionCall(GPTLiveFunctionCall(delegationID: "d", callID: "call_123", name: "get_weather",
                                                         argumentsJSON: #"{"city":"Paris"}"#)))
        let completed = #"{"type":"response.event","delegation_id":"d","event":{"type":"response.completed","response":{"id":"resp_1","output":[],"usage":{"input_tokens":120,"output_tokens":30}}}}"#
        XCTAssertEqual(try decode(completed), .responseCompleted(delegationID: "d", responseID: "resp_1",
                                                                 inputTokens: 120, outputTokens: 30))
    }

    func testOtherBackendEventsKeepTheirType() throws {
        for type in ["response.output_text.delta", "response.function_call_arguments.done"] {
            XCTAssertEqual(try decode(#"{"type":"response.event","delegation_id":"d","event":{"type":"\#(type)","delta":"x"}}"#),
                           .otherResponseEvent(delegationID: "d", responseID: nil, type: type))
        }
        let message = #"{"type":"response.event","event":{"type":"response.output_item.done","item":{"type":"message"}}}"#
        XCTAssertEqual(try decode(message),
                       .otherResponseEvent(delegationID: nil, responseID: nil, type: "response.output_item.done"))
    }

    func testErrorsAndUnknownEventsNeverFail() throws {
        XCTAssertEqual(try decode(#"{"type":"error","error":{"type":"invalid_request_error","code":"immutable_field_update","message":"m","param":"session.delegation.type","client_event_id":"event_update"}}"#),
                       .error(code: "immutable_field_update", message: "m", param: "session.delegation.type",
                              clientEventID: "event_update"))
        XCTAssertEqual(try decode(#"{"type":"error"}"#), .error(code: nil, message: nil, param: nil, clientEventID: nil))
        XCTAssertEqual(try decode(#"{"type":"session.something.new","code":"x"}"#), .unknown(type: "session.something.new"))
        XCTAssertEqual(GPTLiveEvent.decode([:]), .unknown(type: ""))
        XCTAssertEqual(try decode(#"{"type":"session.started"}"#), .started(sessionID: nil, eagerness: nil))
        XCTAssertEqual(try decode(#"{"type":"session.input_transcript.delta"}"#),
                       .inputTranscript(text: "", startMs: 0, endMs: 0))
    }
}

/// Plan OQ — what the app sends on the data channel.
final class GPTLiveCommandTests: XCTestCase {

    private func assertJSON(_ command: GPTLiveCommand, _ expected: String, line: UInt = #line) throws {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(expected.utf8)) as? NSDictionary)
        XCTAssertEqual(command.json as NSDictionary, json, line: line)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(command.json), line: line)
    }

    func testEveryCommandMatchesTheReference() throws {
        try assertJSON(.instructionsAppend(content: "a", delegationID: nil, eventID: "e1"),
                       #"{"type":"session.instructions.append","event_id":"e1","delegation_id":null,"content":"a"}"#)
        try assertJSON(.thinkingAppend(content: "b", delegationID: nil, eventID: "e2"),
                       #"{"type":"session.thinking.append","event_id":"e2","delegation_id":null,"content":"b"}"#)
        try assertJSON(.commentaryAppend(content: "c", delegationID: "item_abc", eventID: "e3"),
                       #"{"type":"session.commentary.append","event_id":"e3","delegation_id":"item_abc","content":"c"}"#)
        try assertJSON(.mute(eventID: "mute_1"), #"{"type":"session.input_audio.mute","event_id":"mute_1"}"#)
        try assertJSON(.unmute(eventID: "unmute_1"), #"{"type":"session.input_audio.unmute","event_id":"unmute_1"}"#)
        try assertJSON(.toolResult(callID: "call_123", output: "ok", eventID: "r1"),
                       #"{"type":"response.item.create","event_id":"r1","item":{"type":"function_call_output","call_id":"call_123","output":"ok"}}"#)
        try assertJSON(.continueBackend(eventID: "c1"), #"{"type":"response.create","event_id":"c1"}"#)
        try assertJSON(.close, #"{"type":"session.close"}"#)
    }

    func testABackendUpdateCarriesOnlyWhatChanged() throws {
        try assertJSON(.updateBackend(instructions: "x", tools: nil, model: nil, eventID: "u1"),
                       #"{"type":"session.update","event_id":"u1","session":{"delegation":{"responses":{"instructions":"x"}}}}"#)
        try assertJSON(.updateBackend(instructions: nil, tools: [["type": "function", "name": "t"]], model: "m", eventID: "u2"),
                       #"{"type":"session.update","event_id":"u2","session":{"delegation":{"responses":{"model":"m","tools":[{"type":"function","name":"t"}]}}}}"#)
    }

    // MARK: - Splitting

    func testShortTextStaysWhole() {
        XCTAssertEqual(GPTLiveContextChunker.chunks("One. Two."), ["One. Two."])
        XCTAssertEqual(GPTLiveContextChunker.chunks(" \n "), [])
    }

    func testLongTextBreaksAtSentencesAndLines() {
        // Ten tokens are thirty characters.
        XCTAssertEqual(GPTLiveContextChunker.chunks("The first sentence. The second one is here.", maxTokens: 10),
                       ["The first sentence.", "The second one is here."])
        XCTAssertEqual(GPTLiveContextChunker.chunks("a line without a stop\nanother line without", maxTokens: 10),
                       ["a line without a stop", "another line without"])
    }

    func testNoChunkIsOverTheLimitAndNoWordIsLost() {
        let sentence = "The quick brown fox jumps over the lazy dog, 3.5 metres away. "
        let endless = String(repeating: "word ", count: 900)
        let text = String(repeating: sentence, count: 80) + endless + String(repeating: "x", count: 4000)
        let chunks = GPTLiveContextChunker.chunks(text)
        XCTAssertGreaterThan(chunks.count, 3)
        for chunk in chunks {
            XCTAssertLessThanOrEqual(GPTLiveTokens.estimate(chunk), GPTLiveContextChunker.maxTokensPerAppend)
        }
        let bare: (String) -> String = { $0.filter { !$0.isWhitespace } }
        XCTAssertEqual(bare(chunks.joined()), bare(text))
    }

    func testTextWithoutSpacesIsCountedByTheCharacter() {
        let text = String(repeating: "漢", count: 1200)
        let chunks = GPTLiveContextChunker.chunks(text)
        XCTAssertEqual(chunks.map(\.count), [500, 500, 200])
        XCTAssertEqual(chunks.joined(), text)
    }
}
