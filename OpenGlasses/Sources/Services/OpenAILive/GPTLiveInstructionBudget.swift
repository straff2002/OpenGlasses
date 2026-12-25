import Foundation

/// Fits the app's instruction into what a GPT-Live session may start with. A long job vault can be
/// several times the limit, and a start must not fail because of it: the paragraphs that don't fit
/// are sent once the session is running.
enum GPTLiveInstructionBudget {
    struct Fit: Equatable, Sendable {
        /// Paragraphs from the start of the instruction, in order.
        let kept: String
        /// The rest, in order.
        let overflow: [String]
    }

    /// `maxTokens` is what is left for the instruction itself. The first paragraph that doesn't fit
    /// ends the kept part, so the order the app composed is never changed.
    static func fit(_ instruction: String, maxTokens: Int) -> Fit {
        let all = paragraphs(instruction)
        var tokens = 0
        var count = 0
        for paragraph in all {
            // The blank line between paragraphs counts too.
            tokens += GPTLiveTokens.estimate(paragraph + "\n\n")
            guard tokens <= maxTokens else { break }
            count += 1
        }
        return Fit(kept: all.prefix(count).joined(separator: "\n\n"), overflow: Array(all.dropFirst(count)))
    }

    static func paragraphs(_ text: String) -> [String] {
        text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// The instruction without the closing `suffix`, and whether it had one.
    static func removing(suffix: String, from instruction: String) -> (text: String, hadSuffix: Bool) {
        guard !suffix.isEmpty, instruction.hasSuffix(suffix) else { return (instruction, false) }
        return (String(instruction.dropLast(suffix.count)), true)
    }

    /// The paragraphs of `instruction` that `earlier` didn't have, for a session already running.
    static func added(in instruction: String, since earlier: String) -> [String] {
        let known = Set(paragraphs(earlier))
        return paragraphs(instruction).filter { !known.contains($0) }
    }
}
