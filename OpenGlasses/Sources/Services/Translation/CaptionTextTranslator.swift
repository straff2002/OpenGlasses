import Foundation

/// Turns words the phone heard into the caption's language.
@MainActor
protocol CaptionTextTranslator: AnyObject {
    func translate(_ text: String, from source: String?, to target: String) async throws -> String
}

extension AppleTranslationEngine: CaptionTextTranslator {}

/// A saved model as the translator (Plan OH P1). It is sent the words and nothing else. One that
/// fails, answers with nothing or takes too long is replaced, for that line, by the fallback.
@MainActor
final class ModelTextTranslator: CaptionTextTranslator {
    enum Failure: Error { case empty, timedOut }

    nonisolated static let timeout: TimeInterval = 8

    /// (text, system prompt) → the model's answer.
    private let complete: @MainActor (String, String) async throws -> String
    private let fallback: (any CaptionTextTranslator)?
    private let timeout: TimeInterval

    init(fallback: (any CaptionTextTranslator)?, timeout: TimeInterval = ModelTextTranslator.timeout,
         complete: @escaping @MainActor (String, String) async throws -> String) {
        self.fallback = fallback
        self.timeout = timeout
        self.complete = complete
    }

    func translate(_ text: String, from source: String?, to target: String) async throws -> String {
        do {
            let answer = try await ask(text, system: TranslationPromptBuilder.textInstruction(from: source, to: target))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty else { throw Failure.empty }
            return answer
        } catch {
            PrivacyLog.speech(.liveTranslation, .translationUnavailable, detail: PrivacyToken("model"),
                              error: SafeErrorSummary(error))
            guard let fallback else { throw error }
            return try await fallback.translate(text, from: source, to: target)
        }
    }

    private func ask(_ text: String, system: String) async throws -> String {
        let complete = complete
        let limit = timeout
        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await complete(text, system) }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
                throw Failure.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw Failure.empty }
            return first
        }
    }
}

/// Lines waiting for a translator, in the order they were said (Plan OH). While one is being
/// translated, the ones behind it are joined into a single request, so a slow translator falls
/// behind by one request and not by one per sentence. Pure.
struct TranslationBacklog: Equatable {
    private(set) var waiting: [String] = []
    private(set) var isBusy = false

    /// The text to translate now, or nil when it has to wait.
    mutating func add(_ text: String) -> String? {
        waiting.append(text)
        return isBusy ? nil : next()
    }

    /// The last request came back: the next one, or nil when there is nothing waiting.
    mutating func finished() -> String? {
        isBusy = false
        return next()
    }

    private mutating func next() -> String? {
        guard !waiting.isEmpty else { return nil }
        let text = waiting.joined(separator: " ")
        waiting = []
        isBusy = true
        return text
    }
}
