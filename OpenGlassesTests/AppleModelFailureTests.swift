import XCTest
#if canImport(FoundationModels)
import FoundationModels
#endif
@testable import OpenGlasses

/// An error from Apple's framework that isn't one of its own types: build 808 reported three of
/// them as `unknown(NSError)#-1`, which says nothing.
final class AppleModelFailureTests: XCTestCase {

    private func error(_ domain: String, _ code: Int, _ inner: [Error] = []) -> NSError {
        var info: [String: Any] = [NSLocalizedDescriptionKey: "Error e207, what the technician said"]
        if !inner.isEmpty { info[NSMultipleUnderlyingErrorsKey] = inner }
        return NSError(domain: domain, code: code, userInfo: info)
    }

    func testTheCauseIsTheInnermostError() {
        let failure = AppleModelFailure(error("FoundationModels.LanguageModelSession.GenerationError", -1, [
            error("ModelManagerServices.ModelManagerError", 1026),
        ]))
        XCTAssertEqual(failure.causes.map(\.summary.description),
                       ["unknown(GenerationError)#-1", "unknown(ModelManagerError)#1026"])
        XCTAssertEqual(SafeErrorSummary(failure).description, "unknown(ModelManagerError)#1026")
    }

    /// A whole domain can be longer than a token: that would read "unnamed".
    func testALongDomainKeepsItsName() {
        let failure = AppleModelFailure(error("com.apple.GenerativeFunctionsFoundation.GenerativeError", 5_040_000))
        XCTAssertEqual(SafeErrorSummary(failure).description, "unknown(GenerativeError)#5040000")
    }

    func testNothingAnErrorSaysIsKept() {
        let failure = AppleModelFailure(error("Outer.Error", -1, [error("what the technician said", 2)]))
        let kept = failure.causes.map(\.summary.description).joined() + (failure.errorDescription ?? "")
        XCTAssertFalse(kept.contains("technician"), kept)
        XCTAssertFalse(kept.contains("e207"), kept)
    }

    func testAChainStops() {
        var nested = error("Deep.Error", 0)
        for code in 1...20 { nested = error("Deep.Error", code, [nested]) }
        XCTAssertEqual(AppleModelFailure(nested).causes.count, 6)
    }

    func testTheWearerIsNotToldEveryModelIsUnavailable() {
        let phrase = ModelSwitchNarrator.exhaustionPhrase(lastError: AppleModelFailure(error("A.B", -1)))
        XCTAssertEqual(phrase, "I couldn't get a response — Apple Intelligence stopped before it answered.")
        XCTAssertEqual(ModelFallbackChain.classify(AppleModelFailure(error("A.B", -1))), .retryOtherModel)
    }

    #if canImport(FoundationModels)
    func testAnErrorOfApplesOwnInsideIsHandledAsItself() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Foundation Models needs iOS 26") }
        XCTAssertNil(AppleModelFailure.known(error("FoundationModels.LanguageModelSession.GenerationError", -1)),
                     "the domain's name is not the type")
        let context = LanguageModelSession.GenerationError.Context(debugDescription: "test")
        for wrapped in [LanguageModelSession.GenerationError.exceededContextWindowSize(context) as Error,
                        error("Outer.Error", -1, [LanguageModelSession.GenerationError.exceededContextWindowSize(context)])] {
            guard case .contextOverflow? = AppleModelFailure.known(wrapped) else { return XCTFail("\(wrapped)") }
        }
    }

    #if compiler(>=6.4)
    func testIOS27sErrorsAreRead() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("These types are iOS 27's") }
        let full = LanguageModelError.contextSizeExceeded(.init(contextSize: 4096, tokenCount: 5000, debugDescription: "test"))
        guard case .contextOverflow? = AppleModelFailure.known(full) else { return XCTFail() }
        let refused = LanguageModelError.guardrailViolation(.init(debugDescription: "test"))
        guard case .modelDeclined? = AppleModelFailure.known(refused) else { return XCTFail() }
        XCTAssertNil(AppleModelFailure.known(LanguageModelError.unsupportedTranscriptContent(
            .init(unsupportedContent: [], debugDescription: "test"))), "ours to fix, so it's reported by name")
        guard case .invalidResponse? = AppleModelFailure.known(LanguageModelSession.Error.concurrentRequests) else {
            return XCTFail()
        }
    }
    #endif
    #endif
}
