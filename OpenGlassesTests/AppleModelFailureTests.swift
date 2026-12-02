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
                       ["onDeviceModelFailed(GenerationError)#-1", "onDeviceModelFailed(ModelManagerError)#1026"])
        XCTAssertEqual(SafeErrorSummary(failure).description, "onDeviceModelFailed(ModelManagerError)#1026")
    }

    /// A whole domain can be longer than a token: that would read "unnamed".
    func testALongDomainKeepsItsName() {
        let failure = AppleModelFailure(error("com.apple.GenerativeFunctionsFoundation.GenerativeError", 5_040_000))
        XCTAssertEqual(SafeErrorSummary(failure).description, "onDeviceModelFailed(GenerativeError)#5040000")
    }

    func testNothingAnErrorSaysIsKept() {
        let failure = AppleModelFailure(error("Outer.Error", -1, [error("what the technician said", 2)]))
        let kept = failure.causes.map(\.summary.description).joined() + (failure.errorDescription ?? "")
        XCTAssertFalse(kept.contains("technician"), kept)
        XCTAssertFalse(kept.contains("e207"), kept)
    }

    /// Technical details print an `unknown` model error's name as `custom`, since it may be a
    /// server's word. That would hide the one thing this keeps.
    func testAReportsTechnicalDetailsNameTheCause() {
        let failure = AppleModelFailure(error("FoundationModels.LanguageModelSession.GenerationError", -1, [
            error("ModelManagerServices.ModelManagerError", 1026),
        ]))
        for cause in failure.causes {
            let line = "[model] model event=requestFailed provider=appleOnDevice detail=cause error=\(cause.summary)"
            XCTAssertEqual(TechnicalEventLine.safeLine(line), line)
        }
        XCTAssertEqual(TechnicalEventLine.serviceError(SafeErrorSummary(failure)),
                       "onDeviceModelFailed(ModelManagerError)#1026")
        // The refused call's tool is one of the app's own.
        let refused = "[model] model event=appleCallRefused provider=appleOnDevice count=2 detail=reading reason=notSaid"
        XCTAssertEqual(TechnicalEventLine.safeLine(refused), refused)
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

    /// iOS 27.3 failed the two turns that filled the window with this, at once.
    func testAnUnnamedFullWindowIsRetried() throws {
        XCTAssertTrue(AppleModelFailure.isUnnamedFullWindow(error("com.apple.GenerativeFunctionsFoundation.GenerativeError", 4_050_000)))
        XCTAssertTrue(AppleModelFailure.isUnnamedFullWindow(error("Outer.Error", -1, [
            error("com.apple.GenerativeFunctionsFoundation.GenerativeError", 4_050_000),
        ])))
        // A request that hung for minutes on a Mac: not a full window.
        XCTAssertFalse(AppleModelFailure.isUnnamedFullWindow(error("com.apple.GenerativeFunctionsFoundation.GenerativeError", 5_040_000)))
        XCTAssertFalse(AppleModelFailure.isUnnamedFullWindow(error("Other.Error", 4_050_000)))
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else { throw XCTSkip("Foundation Models needs iOS 26") }
        guard case .contextOverflow? = AppleModelFailure.known(error("GenerativeError", 4_050_000)) else { return XCTFail() }
        XCTAssertNil(AppleModelFailure.known(error("GenerativeError", 5_040_000)))
        #endif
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
