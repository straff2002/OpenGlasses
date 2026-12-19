import Foundation

/// What the Translation role is set to (Plan OH P1).
enum TranslationRoleChoice: Hashable, Sendable {
    case automatic
    /// Apple's translation, on the phone.
    case onPhone
    /// Gemini Live hears and translates by itself.
    case geminiLive
    /// A saved model, sent the words the phone heard.
    case model(String)

    var stored: String {
        switch self {
        case .automatic: return "auto"
        case .onPhone: return "phone"
        case .geminiLive: return "gemini"
        case .model(let id): return "model:\(id)"
        }
    }

    init(stored: String?) {
        switch stored {
        case "phone": self = .onPhone
        case "gemini": self = .geminiLive
        case let value? where value.hasPrefix("model:") && value.count > 6: self = .model(String(value.dropFirst(6)))
        default: self = .automatic
        }
    }
}

/// How one caption session translates.
enum TranslationRoute: Equatable {
    enum Listener: Equatable {
        /// Apple's recogniser, listening for one downloaded language.
        case language(String)
        /// The downloaded recogniser that works out which of its few languages it hears.
        case detecting
    }
    enum Translator: Equatable {
        case apple
        case model(String)
    }

    case geminiLive
    case phone(Listener, Translator)
    case unavailable(TranslationUnavailable)
}

enum TranslationUnavailable: Equatable {
    case notDownloaded(String)
    /// The language is here, but listening for it just failed.
    case couldNotListen(String)
    case nothingToListenWith
    case twoWayNeedsDetection
}

/// Picks the route (Plan OH §3–§6, §9). Pure.
enum TranslationRoutePolicy {
    struct Inputs: Equatable {
        var hipaa = false
        var offline = false
        /// Only a tour asked for translation (`HeardLanguagePolicy.Choice.phoneOnly`).
        var phoneOnly = false
        var twoWay = false
        var choice: TranslationRoleChoice = .automatic
        /// The language to listen for, or nil to detect it.
        var language: String?
        var languageInstalled = false
        /// The language's recogniser has just failed, so it isn't tried again straight away.
        var languageFailed = false
        var geminiConfigured = false
        var detectorReady = false
    }

    static func route(_ inputs: Inputs) -> TranslationRoute {
        let staysOnPhone = inputs.hipaa || inputs.offline || inputs.phoneOnly
        let gemini = inputs.geminiConfigured && !staysOnPhone
        if inputs.choice == .geminiLive, gemini { return .geminiLive }

        var translator = TranslationRoute.Translator.apple
        if case .model(let id) = inputs.choice, !staysOnPhone { translator = .model(id) }

        // One recogniser hears one language, so a two-way conversation has to detect.
        if !inputs.twoWay, let language = inputs.language, inputs.languageInstalled, !inputs.languageFailed {
            return .phone(.language(language), translator)
        }
        if inputs.choice == .automatic, gemini { return .geminiLive }
        // Detecting in place of a chosen language that isn't here would caption it as another one.
        if inputs.detectorReady, inputs.twoWay || inputs.language == nil { return .phone(.detecting, translator) }
        if inputs.twoWay { return .unavailable(.twoWayNeedsDetection) }
        guard let language = inputs.language else { return .unavailable(.nothingToListenWith) }
        // Saying "isn't downloaded" about one that is sends the wearer to fix the wrong thing.
        return .unavailable(inputs.languageInstalled ? .couldNotListen(language) : .notDownloaded(language))
    }
}
