import Foundation

/// The names of the modes and prompts the app ships, in the app's language.
///
/// Storage keeps the English name a mode shipped with (`Persona.name`), so changing the phone's
/// language changes what is shown and never what is saved. Screens, spoken lines and menus read
/// `displayName`; `name` is for storage, files and comparisons.
///
/// The literals here are what puts these names in the string catalog. A mode or prompt added to
/// `Config` without a line here fails `ShippedNamesTests`.
enum ShippedNames {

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

    /// The live modes (`LiveAIMode.builtIn`, then `LiveAIMode.watchModes`), by id.
    static let liveModes: [String: LocalizedStringResource] = [
        "standard": "Standard",
        "museum": "Museum Guide",
        "accessibility": "Blind Assistant",
        "reading": "Reading Assistant",
        "translator": "Live Translator",
        "interpreter": "Interpreter",
        "tutor": "Language Tutor",
        "golf": "Golf Caddy",
        "observation": "Observation",
        "audioDescription": "Audio Description",
        "findSomething": "Find Something",
        "silent": "Silent",
    ]

    /// What a Chinese speaker can say to start a shipped mode: a short "… 模式" and the mode's
    /// Chinese name, in Traditional then Simplified.
    ///
    /// The listener runs a recogniser in the wearer's language, and a Chinese one writes Han, so
    /// "hey museum" is only matched when it happens to come out in Latin letters. These are matched
    /// whatever language the app is in, as the recogniser may be Chinese when the app is not. The
    /// matcher compares text, and the two scripts differ (館/馆), so both are listed. Each is four
    /// characters or more, above the matcher's three-character floor inside a sentence.
    static let chineseModePhrases: [String: (traditional: [String], simplified: [String])] = [
        "mode-museum-guide": (["博物館模式", "博物館導覽"], ["博物馆模式", "博物馆导览"]),
        "mode-reading-assistant": (["閱讀模式", "閱讀助手"], ["阅读模式", "阅读助手"]),
        "mode-accessibility": (["無障礙模式", "無障礙助手"], ["无障碍模式", "无障碍助手"]),
        "mode-travel-guide": (["旅遊模式", "旅遊導覽"], ["旅游模式", "旅游导览"]),
        "mode-shopping-assistant": (["購物模式", "購物助手"], ["购物模式", "购物助手"]),
        "mode-nature-guide": (["自然模式", "自然導覽"], ["自然模式", "自然导览"]),
        "mode-meeting-assistant": (["會議模式", "會議助手"], ["会议模式", "会议助手"]),
        "mode-language-tutor": (["語言模式", "語言導師"], ["语言模式", "语言导师"]),
        "mode-cooking-assistant": (["烹飪模式", "烹飪助手", "做菜模式"], ["烹饪模式", "烹饪助手", "做菜模式"]),
        "mode-wine-sommelier": (["品酒模式", "侍酒師模式"], ["品酒模式", "侍酒师模式"]),
        "mode-clinical-assistant": (["臨床模式", "臨床助手"], ["临床模式", "临床助手"]),
        "mode-nutrition-analyzer": (["營養模式", "營養分析"], ["营养模式", "营养分析"]),
        "mode-fitness-coach": (["健身模式", "健身教練"], ["健身模式", "健身教练"]),
        "mode-golf-caddy": (["高爾夫模式", "高爾夫桿弟"], ["高尔夫模式", "高尔夫球童"]),
        "mode-feynman": (["研究模式", "研究員模式"], ["研究模式", "研究员模式"]),
    ]

    /// What a speaker of a recogniser's language other than English or Chinese can say to start a
    /// shipped mode: "modo museo", "guía de museo". Only that language's: a recogniser writes one
    /// language, and close words in another ("modo viagem") would only add false wakes.
    static func modePhrases(modeId: String, language: String) -> [String] {
        ShippedModePhrases.byLanguage[CommandPhrases.languageCode(language)]?[modeId] ?? []
    }

    /// A shipped mode's Chinese phrases, both scripts, with the phone's script first; none for
    /// any other persona.
    static func chinesePhrases(modeId: String,
                               script: Config.ChineseScript = Config.preferredChineseScript) -> [String] {
        guard let phrases = chineseModePhrases[modeId] else { return [] }
        let ordered = script == .simplified
            ? phrases.simplified + phrases.traditional
            : phrases.traditional + phrases.simplified
        var seen = Set<String>()
        return ordered.filter { seen.insert($0).inserted }
    }

    /// A mode's name to show. Translated only while the stored name is the shipped one: a renamed
    /// mode keeps its id, and a persona the wearer made has an id of its own, so in both cases
    /// what they typed is returned untouched.
    static func mode(id: String, name: String, bundle: Bundle = .main) -> String {
        guard let shipped = modes[id], shipped.key == name else { return name }
        return bundle.localizedString(forKey: shipped.key, value: shipped.key, table: nil)
    }

    /// A live mode's name to show, in the app's language.
    static func liveMode(_ mode: LiveAIMode, bundle: Bundle = .main) -> String {
        guard let shipped = liveModes[mode.id] else { return mode.name }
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
    var displayName: String { ShippedNames.mode(id: id, name: name) }

    /// What a shipped mode is for, in the app's language; nil for any other persona.
    var summary: String? { ShippedNames.modeSummary(id: id) }

    /// Takes a name edited on screen. The field starts from `displayName`, so a name left as it
    /// was shown is not a rename, and the stored one stays.
    mutating func rename(to typed: String) {
        let trimmed = typed.trimmingCharacters(in: .whitespaces)
        guard trimmed != displayName else { return }
        name = trimmed
    }
}

extension LiveAIMode {
    /// The name to show or speak, in the app's language.
    var displayName: String { ShippedNames.liveMode(self) }
}

extension PromptPreset {
    /// The name to show: a shipped prompt's in the app's language, any other as typed.
    var displayName: String { ShippedNames.preset(self) }
}
