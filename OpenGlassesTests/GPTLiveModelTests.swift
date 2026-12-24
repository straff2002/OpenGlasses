import XCTest
@testable import OpenGlasses

/// Plan OQ — which ids are GPT-Live session models, and what each can do.
final class GPTLiveModelTests: XCTestCase {

    func testLiveSessionModelsAreRead() {
        for id in ["gpt-live-1", "gpt-live-1.1", "gpt-live-1.2", "gpt-live-2", "gpt-live-1.2-2026-12-01",
                   " GPT-Live-1.2 \n"] {
            XCTAssertTrue(GPTLiveModel.isLiveSessionModel(id), id)
        }
    }

    func testOtherModelsAreNot() {
        for id in ["gpt-live-transcribe", "gpt-live-1.2-transcribe", "gpt-live-1.2-translate", "gpt-live-whisper",
                   "gpt-realtime-2.1", "gpt-realtime-translate", "gpt-live", "gpt-live-", "gpt-live-1.",
                   "gpt-live-2026-12-01", "gpt-5.4-mini", "my-gpt-live-1.2", ""] {
            XCTAssertFalse(GPTLiveModel.isLiveSessionModel(id), id)
            XCTAssertFalse(GPTLiveModel.isReachable(id), id)
            XCTAssertFalse(GPTLiveModel.takesVideo(id), id)
        }
    }

    func testVersionsAreComparedByNumber() {
        XCTAssertEqual(GPTLiveModel.version("gpt-live-1.2-2026-12-01"), GPTLiveModel.Version(major: 1, minor: 2))
        XCTAssertEqual(GPTLiveModel.version("gpt-live-2"), GPTLiveModel.Version(major: 2, minor: 0))
        XCTAssertLessThan(GPTLiveModel.Version(major: 1, minor: 9), GPTLiveModel.Version(major: 1, minor: 10))
    }

    func testReachIsFromOnePointOneAndVideoFromOnePointTwo() {
        XCTAssertFalse(GPTLiveModel.isReachable("gpt-live-1"))
        XCTAssertTrue(GPTLiveModel.isReachable("gpt-live-1.1"))
        XCTAssertFalse(GPTLiveModel.takesVideo("gpt-live-1.1"))
        for id in ["gpt-live-1.2", "gpt-live-1.10", "gpt-live-2", GPTLiveModel.preferred] {
            XCTAssertTrue(GPTLiveModel.isReachable(id), id)
            XCTAssertTrue(GPTLiveModel.takesVideo(id), id)
        }
    }

    func testTokensAreCountedByTheKindOfCharacter() {
        XCTAssertEqual(GPTLiveTokens.estimate(""), 0)
        XCTAssertEqual(GPTLiveTokens.estimate("abc"), 1)
        XCTAssertEqual(GPTLiveTokens.estimate("abcd"), 2)
        XCTAssertEqual(GPTLiveTokens.estimate("你好吗"), 3)
        XCTAssertEqual(GPTLiveTokens.estimate("abc你好"), 3)
        XCTAssertEqual(GPTLiveTokens.prefix(of: "你好吗", maxTokens: 2), "你好")
        XCTAssertEqual(GPTLiveTokens.prefix(of: "你", maxTokens: 0), "你", "never nothing, or a split never ends")
    }
}
