import Foundation

enum AppHelpSection: String, CaseIterable {
    case gettingStarted, conversation, devices, capture, everyday, manuals, field, clinic, privacy, support

    var title: String {
        switch self {
        case .gettingStarted: return String(localized: "Getting started")
        case .conversation: return String(localized: "Voice, AI and offline use")
        case .devices: return String(localized: "Devices and accessibility")
        case .capture: return String(localized: "Camera, translation and recordings")
        case .everyday: return String(localized: "Everyday actions and memory")
        case .manuals: return String(localized: "My Manuals")
        case .field: return String(localized: "Field Assist")
        case .clinic: return String(localized: "Medical use")
        case .privacy: return String(localized: "Access and privacy")
        case .support: return String(localized: "Get help with a problem")
        }
    }
}

struct AppHelpTopic: Identifiable {
    enum Requirement: Equatable {
        case none, fieldAssist, openJob, fieldAssistOrAssisting, clinicalMode, clinicStockCheck, personalManuals, glasses
    }

    let id: String
    let section: AppHelpSection
    let title: String
    let phrases: String
    let explanation: String
    let settingsID: String?
    let requirement: Requirement

    init(_ id: String, _ section: AppHelpSection, _ title: String, _ phrases: String,
         _ explanation: String, setting: String? = nil, requires: Requirement = .none) {
        self.id = id
        self.section = section
        self.title = title
        self.phrases = phrases
        self.explanation = explanation
        self.settingsID = setting
        self.requirement = requires
    }
}

/// Searches the bundled instructions. Chat uses stricter matching than the search screen so a
/// request to do something, or a question for an equipment manual, retains its normal route.
enum AppHelp {
    static let browse = String(localized: "Open Settings, then Help to browse instructions for Avenkin. You can also ask how to use a particular feature.")
    static let missing = String(localized: "I couldn’t find instructions for that. Open Settings, then Help and search for the feature.")

    enum Request: Equatable {
        case browse
        case topic(String)
        case ambiguous
        case unknown
    }

    static func request(_ question: String) -> Request? {
        let words = normalized(question)
        guard !words.isEmpty else { return nil }
        let browsePhrases = String(localized: "help|app help|help me use avenkin|how do i use avenkin|how do i use the app|help using the app|show app help",
                                   comment: "Commands to ask for the built-in Help overview, separated by |")
        if phrases(browsePhrases).contains(words) { return .browse }
        let starters = String(localized: "how do i|how can i|how should i|how would i|how to|where do i|where can i|where is|where are|why can t i|why can i not|why isn t|why is|what do i do if|what happens if|can you tell me how to|can you explain how to|can you show me how to|tell me how to|show me how to|did the|did my",
                               comment: "Beginnings of questions asking for Avenkin instructions, separated by |")
        guard let prefix = phrases(starters).first(where: { words.hasPrefix($0 + " ") }) else { return nil }
        let subject = compact(String(words.dropFirst(prefix.count)))
        let mentionsApp = contains("in avenkin", in: words) || contains("in the app", in: words)
        // A single generic noun should not capture a longer question about a piece of equipment.
        let matches = ranked(subject, forQuestion: true, mentionsApp: mentionsApp)
        if let first = matches.first {
            if matches.dropFirst().first?.score == first.score { return .ambiguous }
            let isExact = first.score >= 100
            let usesKnownSurface = ["on phone", "on glasses", "on watch", "in field assist"]
                .contains { subject.hasSuffix(" " + $0) }
            if isExact || mentionsApp || usesKnownSurface { return .topic(first.topic.id) }
        }
        return mentionsApp ? .unknown : nil
    }

    static func search(_ query: String) -> [AppHelpTopic] {
        let subject = compact(query)
        guard !subject.isEmpty else { return topics }
        return ranked(subject, forQuestion: false).map(\.topic)
    }

    static func topic(_ id: String) -> AppHelpTopic? {
        topics.first { $0.id == id }
    }

    /// The live model may pass a topic name instead of an entire question.
    static func lookup(_ query: String) -> Request {
        if let request = request(query) { return request }
        let matches = ranked(compact(query), forQuestion: true)
        guard let first = matches.first else { return .unknown }
        if matches.dropFirst().first?.score == first.score { return .ambiguous }
        return .topic(first.topic.id)
    }

    private static func ranked(_ query: String, forQuestion: Bool,
                               mentionsApp: Bool = false) -> [(topic: AppHelpTopic, score: Int)] {
        guard !query.isEmpty else { return [] }
        let words = query.split(separator: " ")
        return topics.enumerated().compactMap { index, topic -> (topic: AppHelpTopic, score: Int, index: Int)? in
            let keys = (phrases(topic.phrases) + [topic.title]).map(compact)
            let best = keys.reduce(0) { best, key in
                guard !key.isEmpty else { return best }
                let count = key.split(separator: " ").count
                if query == key { return max(best, 100 + count) }
                if contains(key, in: query), !forQuestion || count > 1 || mentionsApp {
                    return max(best, 10 + count)
                }
                if !forQuestion, words.allSatisfy({ key.contains($0) }) {
                    return max(best, 1)
                }
                return best
            }
            return best > 0 ? (topic, best, index) : nil
        }.sorted {
            $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score
        }.map { ($0.topic, $0.score) }
    }

    private static func contains(_ phrase: String, in text: String) -> Bool {
        (" " + text + " ").contains(" " + phrase + " ")
    }

    private static func phrases(_ list: String) -> [String] {
        list.split(separator: "|").map { normalized(String($0)) }.filter { !$0.isEmpty }
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    private static func compact(_ text: String) -> String {
        let ignored: Set<Substring> = ["a", "an", "the", "my", "your", "our", "this", "that", "to", "for", "please"]
        return normalized(text).split(separator: " ").filter { !ignored.contains($0) }.joined(separator: " ")
    }
}
