import XCTest
@testable import OpenGlasses

/// What a native local turn may stream to speech before its reply has been checked (Plan MQ).
final class LocalClaimStreamGateTests: XCTestCase {

    /// Streams `text` in chunks of `size` through a gate with the loop's own claim check.
    private func streamed(_ text: String, size: Int, executed: [LocalToolLoop.Executed] = []) -> String {
        let gate = LocalClaimStreamGate {
            LocalToolLoop.unbackedClaim(in: $0, executed: executed, assistantName: "Avenkin") != nil
        }
        var out = ""
        var rest = Substring(text)
        while !rest.isEmpty {
            out += gate.ingest(String(rest.prefix(size)))
            rest = rest.dropFirst(size)
        }
        return out + gate.flush()
    }

    func testAReplyThatClaimsNothingStreamsWhole() {
        let text = "Low is 0.68 in. w.c. Check error_codes.md!\n\nWhat does the display show?  "
        for size in [1, 3, 7, 200] { XCTAssertEqual(streamed(text, size: size), text, "\(size)") }
    }

    func testAFalseClaimAndWhatFollowsItAreNeverStreamed() {
        let text = "Sure. I have set the job reference to Gemma 4 E2B test 01. What next?"
        for size in [1, 3, 7, 200] { XCTAssertEqual(streamed(text, size: size), "Sure. ", "\(size)") }
        XCTAssertEqual(streamed("I have noted the unit you mentioned.", size: 4), "", "the last sentence is checked too")
    }

    func testAClaimARoutedCallBacksStreams() {
        let set = LocalToolLoop.Executed(
            call: .init(id: "call_1", name: "field_session",
                        arguments: ["action": "set_job_reference", "job_reference": "1005"]),
            result: .init(text: "Job reference 1005 is recorded."), routed: true)
        let text = "I have set the job number to 1005."
        XCTAssertEqual(streamed(text, size: 5, executed: [set]), text)
        XCTAssertEqual(streamed(text, size: 5), "")
    }

    func testASentenceIsReleasedAsSoonAsTheNextBegins() {
        let gate = LocalClaimStreamGate { _ in false }
        XCTAssertEqual(gate.ingest("Turn the power off."), "")
        XCTAssertEqual(gate.ingest(" "), "")
        XCTAssertEqual(gate.ingest("Then"), "Turn the power off. ")
        XCTAssertEqual(gate.flush(), "Then")
    }
}
