import Foundation

/// Something the wearer asked to be told about (Plan JO): news on a topic, or a thing they are
/// waiting for. The words are theirs. What was found is somebody else's text and is only shown.
struct Watcher: Codable, Equatable, Identifiable, Sendable {

    enum Kind: String, Codable, Sendable {
        /// News headlines that name every word of it.
        case topic
        /// Something awaited, looked for in the calendar and Reminders, and in the email and
        /// notifications the wearer's own Shortcuts hand over.
        case expectation
    }

    /// The most there can be, of both kinds together. Each topic is a news search a few times a day.
    static let limit = 20
    /// The most findings kept for one watcher, newest last.
    static let findingLimit = 20
    /// The most fingerprints kept of what an expectation has already met.
    static let seenLimit = 500
    static let wordsLength = 120
    /// How long an expectation runs before the wearer is asked, once, whether they still wait.
    static let stillWaitingAfter: TimeInterval = 30 * 24 * 60 * 60

    let id: UUID
    let kind: Kind
    /// "Fat Freddy's Drop", "a letter from the council".
    let words: String
    let createdAt: Date
    var isPaused = false
    var lastChecked: Date?
    /// When the next check is due. Nil means now.
    var nextCheck: Date?
    /// The sources that have been read once. The first reading of one is where it starts from, and
    /// tells nothing.
    var started: Set<WatchSource> = []
    /// Headlines published, and emails that came, up to here are done with.
    var toldThrough: Date
    /// Expectations: fingerprints of the entries already met.
    var seen: [String] = []
    /// What was told, oldest first.
    var findings: [WatchFinding] = []
    var askedStillWaiting = false

    init(id: UUID = UUID(), kind: Kind, words: String, createdAt: Date) {
        self.id = id
        self.kind = kind
        self.words = words
        self.createdAt = createdAt
        toldThrough = createdAt
    }

    /// The same thing asked for twice is one watcher.
    func isSame(as other: Watcher) -> Bool {
        kind == other.kind && WatchWords.tokens(words) == WatchWords.tokens(other.words)
    }

    /// Record a finding, keeping the newest.
    mutating func add(_ finding: WatchFinding) {
        findings = Array((findings + [finding]).suffix(Self.findingLimit))
    }
}

/// Where a finding came from.
enum WatchSource: String, Codable, Hashable, Sendable, CaseIterable {
    case news, calendar, reminders, email, notification

    /// Handed over by the wearer's own Shortcut rather than read by the app. Only that something was
    /// found, where and when is kept: no words, and nothing made from them.
    var isMessage: Bool { self == .email || self == .notification }
}

/// One thing told to the wearer, or tried to be.
struct WatchFinding: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let at: Date
    /// Nil for the question after 30 days, which was found nowhere.
    let source: WatchSource?
    /// The headline or the entry's title: text from outside. Empty for an email or a notification.
    let text: String
    /// Who published the headline, as the news feed names them.
    var publisher: String?
    /// When the headline came out, or the entry's own day.
    var date: Date?
    /// The date has a time of day.
    var hasTime = false
    /// Other headlines on it since the last one told.
    var others = 0
    /// Every word the wearer gave is there.
    var isCertain = true
    /// It was said aloud and heard.
    var wasHeard = false
    /// It was put in the digest.
    var isFiled = false
    /// The digest, or the evening check-in's list, has shown it.
    var wasSeen = false

    var isStillWaiting: Bool { source == nil }
    /// What they were waiting for, by every word they gave.
    var isUrgent: Bool { source != nil && source != .news && isCertain }
}

/// The wearer's words as they are compared.
enum WatchWords {

    /// Words too common to say what is awaited, in the languages where they are longer than two
    /// letters. Shorter ones are dropped by length.
    private static let common: Set<String> = [
        "the", "and", "for", "from", "with", "about", "that", "this", "some", "any", "our", "your", "his", "her",
        "their", "its", "les", "des", "une", "aux", "pour", "avec", "dans", "sur", "mon", "mes", "der", "die", "das",
        "den", "dem", "ein", "eine", "einen", "einem", "von", "vom", "und", "fur", "mit", "auf", "mein", "meine",
        "los", "las", "del", "una", "por", "para", "con", "het", "een", "van", "voor", "met", "dal", "della", "dei",
        "gli", "uma", "dos", "das",
    ]

    /// Folded for case, accents and width, and split into words. "Freddy's" is "freddy".
    static func tokens(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "['’]s\\b", with: "", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    /// The words that say what is awaited: the small ones are left out, unless there are no others.
    static func telling(_ text: String) -> [String] {
        let all = tokens(text)
        let kept = all.filter { ($0.count > 2 || isUnspaced($0) || $0.contains(where: \.isNumber)) && !common.contains($0) }
        return kept.isEmpty ? all : kept
    }

    /// Whether `word` stands in `text` as a word of its own: "art" is not in "party". Scripts written
    /// without spaces have no word edges to look for, so there it only has to be in it.
    static func contains(_ word: String, in text: Text) -> Bool {
        text.words.contains(word) || (isUnspaced(word) && text.joined.contains(word))
    }

    /// Text ready to be looked in.
    struct Text {
        let words: Set<String>
        let joined: String

        init(_ text: String) {
            let tokens = WatchWords.tokens(text)
            words = Set(tokens)
            joined = tokens.joined(separator: " ")
        }
    }

    /// Chinese, Japanese, Thai, Lao, Khmer and Burmese.
    static func isUnspaced(_ word: String) -> Bool {
        word.unicodeScalars.contains {
            switch $0.value {
            case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3040...0x30FF, 0x3400...0x4DBF,
                 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF: return true
            default: return false
            }
        }
    }
}
