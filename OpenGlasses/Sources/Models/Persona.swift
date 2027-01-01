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
    /// A shipped mode also answers to its phrases in the recogniser's language and in Chinese,
    /// added here rather than stored, so modes installed before them answer too.
    var allPhrases: [String] { phrases(heardIn: SpeechLocaleResolver.current.identifier) }

    /// `allPhrases` for a recogniser of `language`. One that answers to the app's name also answers
    /// to the ways it is heard, added here for the same reason.
    func phrases(heardIn language: String) -> [String] {
        let typed = ([wakePhrase] + alternativeWakePhrases).filter { !$0.isEmpty }
        let own = typed + WakePhraseAlternatives.heardSpellings(for: wakePhrase).filter { !typed.contains($0) }
        guard isBuiltIn == true, !wakePhrase.isEmpty else { return own }
        let shipped = ShippedNames.modePhrases(modeId: id, language: language)
            + ShippedNames.chinesePhrases(modeId: id)
        return own + shipped.filter { !own.contains($0) }
    }

    /// Alternatives typed as a list. A Chinese keyboard types "，" or "、" where an English one types
    /// ",", so all three separate phrases; otherwise the whole list was saved as one long phrase.
    static func alternativePhrases(from typed: String) -> [String] {
        typed.split(whereSeparator: { ",，、;；".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
    }

    /// The alternatives a screen lists. A shipped mode's phrases in the phone's language come first,
    /// Chinese in the phone's script: they are the ones its wearer can say.
    func listedAlternatives(languageCode: String = Config.preferredLanguageCode,
                            script: Config.ChineseScript = Config.preferredChineseScript) -> [String] {
        guard isBuiltIn == true else { return alternativeWakePhrases }
        guard languageCode == "zh", let phrases = ShippedNames.chineseModePhrases[id] else {
            return ShippedNames.modePhrases(modeId: id, language: languageCode) + alternativeWakePhrases
        }
        return (script == .simplified ? phrases.simplified : phrases.traditional) + alternativeWakePhrases
    }

    /// The wake phrase in quotes as a list shows it, or that there is none.
    var wakePhraseLine: String {
        wakePhrase.isEmpty ? String(localized: "No wake phrase") : "\"\(wakePhrase)\""
    }
}
