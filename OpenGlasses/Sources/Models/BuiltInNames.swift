import Foundation

/// The names of the modes and prompts the app ships, in the app's language.
///
/// Storage keeps the English name a mode shipped with (`Persona.name`), so changing the phone's
/// language changes what is shown and never what is saved. Screens, spoken lines and menus read
/// `displayName`; `name` is for storage, files and comparisons.
///
/// The literals here are what puts these names in the string catalog. A mode or prompt added to
/// `Config` without a line here fails `BuiltInNamesTests`.
enum BuiltInNames {

    static let modes: [String: LocalizedStringResource] = [
        "mode-museum-guide": "Museum Guide",
        "mode-reading-assistant": "Reading Assistant",
        "mode-accessibility": "Accessibility Assistant",
        "mode-travel-guide": "Travel Guide",
        "mode-shopping-assistant": "Shopping Assistant",
        "mode-nature-guide": "Nature Guide",
        "mode-meeting-assistant": "Meeting Assistant",
        "mode-language-tutor": "Language Tutor",
        "mode-cooking-assistant": "Cooking Assistant",
        "mode-wine-sommelier": "Wine Sommelier",
        "mode-clinical-assistant": "Clinical Assistant",
        "mode-nutrition-analyzer": "Nutrition Analyzer",
        "mode-fitness-coach": "Fitness Coach",
        "mode-golf-caddy": "Golf Caddy",
        "mode-feynman": "Researcher",
    ]

    /// What each mode is for, in a few words: the gallery says this instead of a wake phrase to learn.
    static let modeSummaries: [String: LocalizedStringResource] = [
        "mode-museum-guide": "Explains art and exhibits",
        "mode-reading-assistant": "Reads text aloud and translates it",
        "mode-accessibility": "Describes what's around you",
        "mode-travel-guide": "Tells you about the places you see",
        "mode-shopping-assistant": "Reads labels and compares products",
        "mode-nature-guide": "Names plants, birds and animals",
        "mode-meeting-assistant": "Keeps notes and action items",
        "mode-language-tutor": "Conversation practice in another language",
        "mode-cooking-assistant": "Walks you through recipes",
        "mode-wine-sommelier": "Reads wine labels and suggests pairings",
        "mode-clinical-assistant": "Notes observations during patient visits",
        "mode-nutrition-analyzer": "Estimates what's in your food",
        "mode-fitness-coach": "Counts reps and coaches your workout",
        "mode-golf-caddy": "Helps choose clubs and keeps score",
        "mode-feynman": "Answers with sources and says how sure it is",
    ]

    static let presets: [String: LocalizedStringResource] = [
        "preset-default": "Default",
        "preset-tokens": "Tokens Saver",
        "preset-concise": "Concise",
        "preset-technical": "Technical",
        "preset-creative": "Creative",
        "preset-navigation": "Navigation Aid",
        "preset-ultra-concise": "Ultra-Concise",
        "preset-museum-guide": "Museum Guide",
        "preset-reading-assistant": "Reading Assistant",
        "preset-accessibility": "Accessibility Assistant",
        "preset-travel-guide": "Travel Guide",
        "preset-shopping-assistant": "Shopping Assistant",
        "preset-nature-guide": "Nature Guide",
        "preset-meeting-assistant": "Meeting Assistant",
        "preset-language-tutor": "Language Tutor",
        "preset-cooking-assistant": "Cooking Assistant",
        "preset-wine-sommelier": "Wine Sommelier",
        "preset-clinical-assistant": "Clinical Assistant",
        "preset-nutrition-analyzer": "Nutrition Analyzer",
        "preset-fitness-coach": "Fitness Coach",
        "preset-golf-caddy": "Golf Caddy",
    ]

    /// A mode's name to show. Translated only while the stored name is the shipped one: a renamed
    /// mode keeps its id, and a persona the wearer made has an id of its own, so in both cases
    /// what they typed is returned untouched.
    static func mode(id: String, name: String, bundle: Bundle = .main) -> String {
        guard let shipped = modes[id], shipped.key == name else { return name }
        return bundle.localizedString(forKey: shipped.key, value: shipped.key, table: nil)
    }

    /// What a shipped mode is for, in the app's language; nil for any other persona.
    static func modeSummary(id: String, bundle: Bundle = .main) -> String? {
        modeSummaries[id].map { bundle.localizedString(forKey: $0.key, value: $0.key, table: nil) }
    }

    /// A prompt's name to show. Editing a shipped prompt clears `isBuiltIn`, so the flag is enough.
    static func preset(_ preset: PromptPreset, bundle: Bundle = .main) -> String {
        guard preset.isBuiltIn, let shipped = presets[preset.id] else { return preset.name }
        return bundle.localizedString(forKey: shipped.key, value: shipped.key, table: nil)
    }
}

extension Persona {
    /// The name to show or speak: a shipped mode's in the app's language, any other as typed.
    var displayName: String { BuiltInNames.mode(id: id, name: name) }

    /// What a shipped mode is for, in the app's language; nil for any other persona.
    var summary: String? { BuiltInNames.modeSummary(id: id) }

    /// Takes a name edited on screen. The field starts from `displayName`, so a name left as it
    /// was shown is not a rename, and the stored one stays.
    mutating func rename(to typed: String) {
        let trimmed = typed.trimmingCharacters(in: .whitespaces)
        guard trimmed != displayName else { return }
        name = trimmed
    }
}

extension PromptPreset {
    /// The name to show: a shipped prompt's in the app's language, any other as typed.
    var displayName: String { BuiltInNames.preset(self) }
}
