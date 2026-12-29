import Foundation

/// A tool that settles who or what a call is about before anyone is asked, so the question names
/// it and the run uses exactly what was shown.
///
/// `NativeToolRouter` calls `prepare` once, before the policy decides, and hands the result to
/// `execute` through `ToolPreparationScope`. `prepare` only looks things up: it changes nothing.
protocol PreparingTool: NativeTool {
    @MainActor func prepare(args: [String: Any]) -> ToolCallPreparation
}

enum ToolCallPreparation: Sendable, Equatable {
    /// `input` is what the tool will be run with; `summary` is the line the wearer is asked about.
    /// `notes` are lines the answer carries about how the call was read.
    case ready(input: String, notes: [String], summary: String)
    /// Nothing can run yet. The text says what is needed, and is the call's answer.
    case answer(String)

    /// The line to ask with, or nil when there is nothing to ask about.
    var summary: String? {
        guard case .ready(_, _, let summary) = self else { return nil }
        return summary
    }

    /// Whether the call will only answer, and run nothing.
    var onlyAnswers: Bool {
        guard case .answer = self else { return false }
        return true
    }
}

enum ToolPreparationScope {
    /// What the router settled for the call now executing. Nil outside the router.
    @TaskLocal static var current: ToolCallPreparation?
}
