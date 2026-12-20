import Foundation

/// A language captions can listen for (Plan OH): one Apple can hear and can translate.
struct SpokenLanguage: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case available
        case downloading
        case installed
    }

    /// The recogniser's locale, such as "vi-VN".
    let id: String
    /// The language in the wearer's own language.
    let name: String
    /// The language in itself, so someone can find it for a person beside them.
    let nativeName: String
    let englishName: String
    var state: State

    var isInstalled: Bool { state == .installed }
}

/// Which languages are offered, how they are named, and what a search finds. Pure.
enum SpokenLanguageCatalog {

    /// A language without its region, keeping the script where it changes the language
    /// ("zh-Hans-CN" and "zh-CN" agree; "zh-TW" does not).
    static func key(_ identifier: String) -> String {
        let language = Locale.Language(identifier: identifier)
        let full = Locale.Language(identifier: language.maximalIdentifier)
        let code = full.languageCode?.identifier ?? identifier
        return full.script.map { "\(code)-\($0.identifier)" } ?? code
    }

    /// Whether two identifiers are the same language to a reader, whatever the region.
    static func sameLanguage(_ a: String, _ b: String) -> Bool { key(a) == key(b) }

    /// Languages heard by the recogniser that can also be translated, sorted by name. `speech` is
    /// the recogniser's locales, `translatable` the translator's languages.
    static func languages(speech: [String], translatable: [String], installed: Set<String>,
                          downloading: Set<String> = [], display: Locale = .current) -> [SpokenLanguage] {
        let readable = Set(translatable.map(key))
        var seen = Set<String>()
        return speech
            .filter { readable.contains(key($0)) && seen.insert($0).inserted }
            .map { id in
                SpokenLanguage(id: id, name: name(id, in: display),
                               nativeName: name(id, in: Locale(identifier: id)),
                               englishName: name(id, in: Locale(identifier: "en")),
                               state: installed.contains(id) ? .installed
                                    : downloading.contains(id) ? .downloading : .available)
            }
            .sorted { $0.name.compare($1.name, options: [.caseInsensitive, .diacriticInsensitive],
                                      range: nil, locale: display) == .orderedAscending }
    }

    static func name(_ identifier: String, in locale: Locale = .current) -> String {
        let raw = locale.localizedString(forIdentifier: identifier) ?? identifier
        return raw.prefix(1).uppercased(with: locale) + raw.dropFirst()
    }

    /// A short name for a button: the language without its region.
    static func shortName(_ identifier: String, in locale: Locale = .current) -> String {
        guard let code = Locale.Language(identifier: identifier).languageCode?.identifier,
              let raw = locale.localizedString(forLanguageCode: code) else { return name(identifier, in: locale) }
        return raw.prefix(1).uppercased(with: locale) + raw.dropFirst()
    }

    static func search(_ query: String, in languages: [SpokenLanguage]) -> [SpokenLanguage] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return languages }
        return languages.filter { language in
            [language.name, language.englishName, language.nativeName, language.id].contains {
                $0.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }
}

/// Whose choice of language wins (Plan OH §7, §8). Pure.
enum HeardLanguagePolicy {
    struct Choice: Equatable, Sendable {
        /// Nil listens by detecting the language.
        var language: String?
        /// Only a tour asked for translation: it may run on the phone and nowhere else.
        var phoneOnly: Bool
    }

    /// The word for "detect it" in an override, where nil means there is no override.
    static let detect = "detect"

    /// Nil when captions are not to be translated at all.
    static func choice(translateOn: Bool, setting: String?, tour: String?, override: String?) -> Choice? {
        guard translateOn || tour != nil else { return nil }
        let language: String?
        if let override {
            language = override == detect ? nil : override
        } else {
            language = tour ?? setting
        }
        return Choice(language: language, phoneOnly: !translateOn)
    }
}
