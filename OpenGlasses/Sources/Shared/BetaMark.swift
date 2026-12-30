import Foundation

/// The "(Beta)" mark on a feature's name on screen (owner decision, 2026-12-30). Only for text people
/// read: never a stored value, an id, a spoken phrase or a tool's name.
enum BetaMark {
    /// The name with the mark. One phrase, so each language places it once.
    static func name(_ name: String) -> String { String(localized: "\(name) (Beta)") }
}
