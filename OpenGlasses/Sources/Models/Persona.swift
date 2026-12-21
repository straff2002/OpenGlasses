import Foundation

/// A persona bundles a wake word, AI model, and system prompt.
/// Multiple personas can be active simultaneously — each wake word routes to its own model+prompt.
struct Persona: Codable, Identifiable, Equatable {
    var id: String
    var name: String                      // "Claude", "Jarvis", "Computer"
    var wakePhrase: String                // "hey claude"
    var alternativeWakePhrases: [String]   // ["hey cloud", "hey claud"]
    var modelId: String                   // References ModelConfig.id
    var presetId: String                  // References PromptPreset.id
    var enabled: Bool
    /// SF Symbol icon name for display in persona picker / mode cards.
    var icon: String?
    /// Whether this is a built-in preset persona (shipped with the app).
    var isBuiltIn: Bool?

    // MARK: - Agentic Capabilities (optional)

    /// Custom soul.md content for this persona. When set, overrides the global soul.
    var soulOverride: String?

    /// Chattiness level for this persona (nil = use global setting).
    /// Raw string matching Config.AgentChattiness: "quiet", "normal", "chatty".
    var chattinessRaw: String?

    /// Specific tools this persona can use (nil = all tools). Restrict to subset for focused agents.
    var allowedTools: [String]?

    /// Scheduled task IDs this persona owns. Tasks only run when this persona is active.
    var ownedTaskIds: [String]?

    /// The project's tour (Plan NV): ordered stops with their documents, and the current stop.
    /// Nil for a project that isn't one. Optional, so personas saved before it decode unchanged.
    var tour: TourPlan?

    /// All phrases this persona responds to (primary + alternatives). None when its wake phrase is
    /// empty, as a received tour's is when another persona already has the phrase (Plan OG).
    var allPhrases: [String] {
        ([wakePhrase] + alternativeWakePhrases).filter { !$0.isEmpty }
    }

    /// The wake phrase in quotes as a list shows it, or that there is none.
    var wakePhraseLine: String {
        wakePhrase.isEmpty ? String(localized: "No wake phrase") : "\"\(wakePhrase)\""
    }
}
