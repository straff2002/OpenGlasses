import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// A generation Apple's framework failed with an error that isn't one of its own types, kept with
/// the errors inside it.
///
/// On build 808 (iOS 26.5.2) three turns ended in `unknown(NSError)#-1`. The framework can throw a
/// plain `NSError` with code -1 rather than a `GenerationError`, so no `catch` for that type sees
/// it, and the reason is in the errors nested inside. The summary kept neither the domain nor
/// those, so that report can't say what failed. This keeps each one's domain and code. Their
/// descriptions can carry the request, so they are never read.
struct AppleModelFailure: LocalizedError {

    struct Cause: Equatable {
        /// The last part of the error's domain ("ModelManagerError"): whole ones can be longer
        /// than a token may be.
        let domain: PrivacyToken
        let code: Int

        init(_ error: Error) {
            let bridged = error as NSError
            domain = PrivacyToken(bridged.domain.split(separator: ".").last.map(String.init) ?? "")
            code = bridged.code
        }

        var summary: SafeErrorSummary { SafeErrorSummary(category: .onDeviceModelFailed, detail: domain, code: code) }
    }

    /// Outermost first, never empty.
    let causes: [Cause]

    init(_ error: Error) {
        causes = Self.chain(error).map(Cause.init)
    }

    /// The innermost error: the one that says what failed.
    var summary: SafeErrorSummary { causes[causes.count - 1].summary }

    var errorDescription: String? {
        let cause = causes[causes.count - 1]
        let reason = "\(cause.domain.description) \(cause.code)"
        return String(localized: "Apple Intelligence error: \(reason)")
    }

    /// `error` and the errors nested in it, outermost first, at most `limit` of them.
    static func chain(_ error: Error, limit: Int = 6) -> [Error] {
        var found: [Error] = []
        var next: [Error] = [error]
        while !next.isEmpty, found.count < limit {
            let current = next.removeFirst()
            found.append(current)
            next += (current as NSError).underlyingErrors
        }
        return found
    }

    #if canImport(FoundationModels)
    /// The app's error for the first of Apple's own errors in `error`'s chain, or nil when there is
    /// none. iOS 27 replaces `GenerationError` with the types below, so both are read.
    @available(iOS 26.0, *)
    static func known(_ error: Error) -> LLMError? {
        if isUnnamedFullWindow(error) { return .contextOverflow(provider: "Apple Intelligence", toolsRan: false) }
        for cause in chain(error) {
            if let generation = cause as? LanguageModelSession.GenerationError {
                return LLMService.appleGenerationFailure(generation)
            }
            #if compiler(>=6.4)
            if #available(iOS 27.0, *), let mapped = known27(cause) { return mapped }
            #endif
        }
        return nil
    }

    /// On iOS 27.3 the two turns where the window filled failed at once with a private
    /// `GenerativeError` 4050000, where the run before had recovered with a shorter history. It
    /// isn't in the SDK, so it is read as a full window only to retry with less history: if nothing
    /// is left to drop, `LLMService.appleRespond` throws it as itself, so the report names it.
    static func isUnnamedFullWindow(_ error: Error) -> Bool {
        chain(error).map(Cause.init).contains { $0.domain.description == "GenerativeError" && $0.code == 4_050_000 }
    }

    #if compiler(>=6.4)
    @available(iOS 27.0, *)
    private static func known27(_ error: Error) -> LLMError? {
        let busy = LLMError.invalidResponse(String(localized: "Apple Intelligence is busy — try again in a moment"))
        let unreadable = LLMError.invalidResponse(
            String(localized: "Apple Intelligence returned something the app could not read"))
        if let model = error as? LanguageModelError {
            switch model {
            case .contextSizeExceeded: return .contextOverflow(provider: "Apple Intelligence", toolsRan: false)
            case .guardrailViolation, .refusal: return .modelDeclined(provider: "Apple Intelligence")
            case .rateLimited: return busy
            case .timeout: return .slowResponse(provider: "Apple Intelligence")
            case .unsupportedLanguageOrLocale:
                return .invalidConfiguration(String(localized: "Apple Intelligence doesn't support this language yet — choose a cloud model in Settings → Assistant → AI Models"))
            case .unsupportedGenerationGuide: return unreadable
            // Faults in what the app sent: reported by name (`AppleModelFailure`), not as the model's.
            case .unsupportedCapability, .unsupportedTranscriptContent: return nil
            @unknown default: return nil
            }
        }
        if error is LanguageModelSession.Error { return busy }
        if error is GeneratedContent.ParsingError { return unreadable }
        if error is SystemLanguageModel.Error {
            return .onDeviceUnavailable(reason: "assetsUnavailable", message: String(localized: "Apple Intelligence isn't available right now — try again in a moment, or add an API key in Settings → Assistant → AI Models"))
        }
        return nil
    }
    #endif
    #endif
}
