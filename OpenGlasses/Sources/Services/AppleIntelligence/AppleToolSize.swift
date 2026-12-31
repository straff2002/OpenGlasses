import Foundation

/// What a tool's definition really costs in Apple's on-device window (Plan PO P0).
///
/// Fitted to the framework's own count (`SystemLanguageModel.tokenCount(for:)`) of 136 of the app's
/// tools on 2026-12-31, on macOS 27.4: within 13 tokens a tool on average. It is what a test can
/// use, because CI has no Apple model. The phone counts for itself and logs the number, which is
/// what says whether this rule still holds.
///
/// The choice of tools still uses `OnDeviceToolSchema.estimatedTokens` and its 1,500, which are
/// about a third too low. Holding today's wording to this count would drop a third of the everyday
/// tools, so the choice moves over when the short definitions do (Plan PO P1).
enum AppleToolSize {

    /// Paid once, for having any tool at all.
    static let sharedTokens = 193

    /// The on-device model's window. The phone reads its own (`contextSize`).
    static let windowTokens = 4_096

    /// One tool's definition, without the shared part.
    static func tokens(name: String, description: String, root: OnDeviceToolSchema.Node) -> Int {
        let size = OnDeviceToolSchema.size(name: name, description: description, root: root)
        return Int((Double(size.characters) / 3.94 + 14.5 * Double(size.fields) + 10.8).rounded())
    }

    /// A tool as the app holds it, condensed the way this path sends it.
    static func tokens(name: String, fullDescription: String, parameters: [String: Any]) -> Int {
        tokens(name: name, description: OnDeviceToolSchema.toolDescription(fullDescription),
               root: OnDeviceToolSchema.root(toolName: name, parameters: parameters))
    }

    /// A whole offered set.
    static func total(_ tools: [Int]) -> Int {
        tools.isEmpty ? 0 : sharedTokens + tools.reduce(0, +)
    }
}
