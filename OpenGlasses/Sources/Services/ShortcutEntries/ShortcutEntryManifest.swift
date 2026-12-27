import Foundation

/// One ready-made Shortcut the wearer can add, as the bundled manifest describes it.
///
/// The app cannot look inside a Shortcut, so everything it knows about an entry (what to pass it,
/// what it touches, which version is current) comes from this record.
struct ShortcutEntry: Codable, Equatable, Sendable, Identifiable {
    /// Ours: lowercase a–z, 0–9 and "_", starting with a letter, 3 to 40 characters. The tool name
    /// is built from it.
    let id: String
    /// The fixed name the Shortcut is run by. Starts with "Avenkin " and is at most 60 characters.
    /// Never translated.
    let shortcutName: String
    /// English, for the screen. 1 to 60 characters.
    let title: String
    /// What it does, written for the model to choose from. 1 to 400 characters.
    let description: String
    /// What it reaches: a lowercase token such as "messages" or "focus".
    let group: String
    /// The named inputs the assistant fills in, at most 8. A bare word is read as the first.
    let inputs: [ShortcutEntryInput]
    /// What it reads or changes, as a class.
    let effect: ShortcutEntryEffect
    /// What it reads or changes, in one line for the wearer. 1 to 200 characters.
    let touches: String
    /// The version on offer: the day its steps last changed, 20261226 for 2026.12.26.
    let version: Int
    /// The lowest iOS it needs, "26.0" or "27".
    let minimumOS: String
    /// Where to get it.
    let source: ShortcutEntrySource
    /// Whether a run with the phone locked is expected to work.
    let runsLocked: Bool
    /// Whether what it hands back is one header line and then dated lines the app puts in order.
    /// Absent in the manifest means no.
    var newestFirst: Bool? = nil
    /// What Set Up gives an entry that reads, by input name, when it would do nothing without one.
    var setUpInput: [String: String]? = nil
}

/// An entry's version: the day its steps last changed, as one number, so that a later one is higher.
/// It does not follow the app's version. An entry whose steps did not change keeps its date, because a
/// new one means the wearer has to delete it, add it and answer Shortcuts' questions again.
enum ShortcutEntryVersion {
    /// Whether the number is a real day, written as year, month and day.
    static func isDate(_ version: Int) -> Bool {
        guard (1000_01_01...9999_12_31).contains(version) else { return false }
        return DateComponents(calendar: Calendar(identifier: .gregorian), year: version / 10_000,
                              month: version / 100 % 100, day: version % 100).isValidDate
    }

    /// "2026.12.26", as the Shortcut's own comment has it.
    static func text(_ version: Int) -> String {
        String(format: "%04d.%02d.%02d", version / 10_000, version / 100 % 100, version % 100)
    }
}

extension ShortcutEntry {
    /// `minimumOS` as numbers, or nil when it is not "major" or "major.minor" in plain digits.
    var minimumOSVersion: (major: Int, minor: Int)? {
        let parts = minimumOS.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let major = Int(parts[0]), major > 0,
              let minor = parts.count == 2 ? Int(parts[1]) : 0
        else { return nil }
        return (major, minor)
    }

    /// Whether the entry can be used on this iOS. An unreadable `minimumOS` supports nothing.
    func isSupported(onMajor major: Int, minor: Int) -> Bool {
        guard let needed = minimumOSVersion else { return false }
        return (major, minor) >= needed
    }
}

/// One named input of an entry.
struct ShortcutEntryInput: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case text, person, number, boolean, date, choice }

    /// Lowercase a–z, 0–9 and "_", starting with a letter, at most 30 characters.
    let name: String
    let kind: Kind
    /// One line, 1 to 160 characters.
    let meaning: String
    /// Absent in the manifest means false.
    let required: Bool
    /// Only, and always, for `.choice`: 2 to 12 distinct values.
    let choices: [String]?
}

extension ShortcutEntryInput {
    // In an extension so the memberwise initialiser is kept.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try container.decode(String.self, forKey: .name),
                  kind: try container.decode(Kind.self, forKey: .kind),
                  meaning: try container.decode(String.self, forKey: .meaning),
                  required: try container.decodeIfPresent(Bool.self, forKey: .required) ?? false,
                  choices: try container.decodeIfPresent([String].self, forKey: .choices))
    }
}

/// What an entry reads or changes, as a class.
enum ShortcutEntryEffect: String, Codable, Sendable, CaseIterable {
    /// Reads the phone's own state: Focus, battery, network.
    case readsPhoneState
    /// Reads private text: messages, mail, notes. What comes back is other people's words.
    case readsPrivateText
    /// Changes something that can be undone: a switch, a Focus, an alarm.
    case changes
    /// Sends, in the wearer's name.
    case sends
    /// Never carried: the reader refuses any entry with this effect.
    case deletes

    /// Whether an entry with this effect may be in the manifest at all. Only deleting is refused.
    var isCarried: Bool { self != .deletes }

    /// Whether the entry only reads, so running it twice does no harm.
    var isRead: Bool { self == .readsPhoneState || self == .readsPrivateText }

    /// Whether what comes back was written by other people, and must be treated as untrusted.
    var returnsOthersWords: Bool { self == .readsPrivateText }
}

/// Where the wearer gets an entry. In the manifest: `{"link": "https://…"}` or
/// `{"file": "Name.shortcut"}`.
enum ShortcutEntrySource: Codable, Equatable, Sendable {
    /// An https link that opens the entry in Shortcuts.
    case link(URL)
    /// A file shipped with the app or on the site: a plain file name ending ".shortcut".
    case file(String)

    private enum CodingKeys: String, CodingKey { case link, file }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let link = try container.decodeIfPresent(URL.self, forKey: .link)
        let file = try container.decodeIfPresent(String.self, forKey: .file)
        switch (link, file) {
        case (let link?, nil): self = .link(link)
        case (nil, let file?): self = .file(file)
        default:
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Expected either a link or a file."))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .link(let url): try container.encode(url, forKey: .link)
        case .file(let name): try container.encode(name, forKey: .file)
        }
    }
}

/// Reads the manifest and leaves out every entry that breaks a rule, saying which and why.
enum ShortcutEntryManifestReader {
    static let supportedFormatVersion = 1

    struct Loaded: Equatable, Sendable {
        /// The valid entries only, in file order.
        let entries: [ShortcutEntry]
        /// Everything wrong, each naming its entry.
        let problems: [Problem]
    }

    struct Problem: Equatable, Sendable {
        enum Subject: Equatable, Sendable {
            /// The manifest as a whole.
            case manifest
            /// An entry by its place in the file, and by its id when that could be read.
            case entry(index: Int, id: String?)
        }

        /// A closed set of fixed tokens, so a problem can be recorded without any manifest text.
        enum Kind: String, CaseIterable, Sendable {
            case unreadable, unsupportedFormat
            case badID, duplicateID
            case badShortcutName, duplicateShortcutName
            case emptyTitle, badTitle
            case emptyDescription, descriptionTooLong
            case badGroup
            case tooManyInputs, badInputName, duplicateInputName, emptyMeaning, badMeaning, badChoices
            case deletes
            case emptyTouches, badTouches
            case badVersion, badMinimumOS, badSource
        }

        let subject: Subject
        let kind: Kind
    }

    static func read(_ data: Data) -> Loaded {
        let decoder = JSONDecoder()
        // The format is read by itself first: another format may shape its entries differently.
        guard let header = try? decoder.decode(Header.self, from: data) else {
            return Loaded(entries: [], problems: [Problem(subject: .manifest, kind: .unreadable)])
        }
        guard header.formatVersion == supportedFormatVersion else {
            return Loaded(entries: [], problems: [Problem(subject: .manifest, kind: .unsupportedFormat)])
        }
        guard let body = try? decoder.decode(Body.self, from: data) else {
            return Loaded(entries: [], problems: [Problem(subject: .manifest, kind: .unreadable)])
        }

        var entries: [ShortcutEntry] = []
        var problems: [Problem] = []
        var usedIDs: Set<String> = []
        var usedNames: Set<String> = []
        for (index, attempt) in body.entries.enumerated() {
            guard let entry = attempt.entry else {
                problems.append(Problem(subject: .entry(index: index, id: attempt.id), kind: .unreadable))
                continue
            }
            var kinds = problemKinds(in: entry)
            // The first entry to use an id or a name keeps it, even if something else is wrong with it.
            if !usedIDs.insert(entry.id.lowercased()).inserted { kinds.append(.duplicateID) }
            if !usedNames.insert(entry.shortcutName.lowercased()).inserted { kinds.append(.duplicateShortcutName) }
            if kinds.isEmpty {
                entries.append(entry)
            } else {
                problems += kinds.map { Problem(subject: .entry(index: index, id: entry.id), kind: $0) }
            }
        }
        return Loaded(entries: entries, problems: problems)
    }

    // MARK: - Decoding

    private struct Header: Decodable { let formatVersion: Int }

    private struct Body: Decodable { let entries: [Attempt] }

    /// One element of the list. It never throws, so one unreadable entry does not take the rest.
    private struct Attempt: Decodable {
        let entry: ShortcutEntry?
        let id: String?

        private enum CodingKeys: String, CodingKey { case id }

        init(from decoder: Decoder) {
            entry = try? ShortcutEntry(from: decoder)
            id = entry?.id ?? (try? decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .id))
        }
    }

    // MARK: - Rules for one entry

    /// Each kind at most once, however many inputs share the fault.
    private static func problemKinds(in entry: ShortcutEntry) -> [Problem.Kind] {
        var kinds: [Problem.Kind] = []
        func check(_ isFine: Bool, _ kind: Problem.Kind) {
            if !isFine, !kinds.contains(kind) { kinds.append(kind) }
        }

        check(isIdentifier(entry.id, length: 3...40), .badID)
        check(isShortcutName(entry.shortcutName), .badShortcutName)
        check(!isBlank(entry.title), .emptyTitle)
        check(isOneLine(entry.title, atMost: 60), .badTitle)
        check(!isBlank(entry.description), .emptyDescription)
        check(entry.description.count <= 400, .descriptionTooLong)
        check(!entry.group.isEmpty && entry.group.utf8.allSatisfy { isLowercaseLetter($0) || $0 == underscore },
              .badGroup)

        check(entry.inputs.count <= 8, .tooManyInputs)
        check(Set(entry.inputs.map(\.name)).count == entry.inputs.count, .duplicateInputName)
        for input in entry.inputs {
            check(isIdentifier(input.name, length: 1...30), .badInputName)
            check(!isBlank(input.meaning), .emptyMeaning)
            check(isOneLine(input.meaning, atMost: 160), .badMeaning)
            check(hasRightChoices(input), .badChoices)
        }

        check(entry.effect.isCarried, .deletes)
        check(!isBlank(entry.touches), .emptyTouches)
        check(isOneLine(entry.touches, atMost: 200), .badTouches)
        check(ShortcutEntryVersion.isDate(entry.version), .badVersion)
        check(entry.minimumOSVersion != nil, .badMinimumOS)
        check(isUsable(entry.source), .badSource)
        return kinds
    }

    private static let underscore = UInt8(ascii: "_")

    private static func isLowercaseLetter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
    }

    private static func isIdentifier(_ text: String, length: ClosedRange<Int>) -> Bool {
        guard length.contains(text.utf8.count), let first = text.utf8.first, isLowercaseLetter(first) else { return false }
        return text.utf8.allSatisfy {
            isLowercaseLetter($0) || $0 == underscore || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
        }
    }

    private static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

    private static func isOneLine(_ text: String, atMost limit: Int) -> Bool {
        text.count <= limit && !text.contains(where: \.isNewline)
    }

    /// "Avenkin " and at least one more word, in single spaces, since the entry is run by
    /// this name and it must not be one of the wearer's own.
    private static func isShortcutName(_ name: String) -> Bool {
        let words = name.split(whereSeparator: \.isWhitespace)
        return name.count <= 60 && words.count >= 2 && words[0] == "Avenkin"
            && words.joined(separator: " ") == name
    }

    /// Choices are matched without regard to case or surrounding space, so they must differ by more.
    private static func hasRightChoices(_ input: ShortcutEntryInput) -> Bool {
        guard input.kind == .choice else { return input.choices == nil }
        guard let choices = input.choices, (2...12).contains(choices.count) else { return false }
        return choices.allSatisfy { !$0.isEmpty && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            && Set(choices.map { $0.lowercased() }).count == choices.count
    }

    private static func isUsable(_ source: ShortcutEntrySource) -> Bool {
        switch source {
        case .link(let url):
            return url.scheme?.lowercased() == "https" && !(url.host ?? "").isEmpty
        case .file(let name):
            return name.hasSuffix(".shortcut") && !name.hasPrefix(".")
                && !name.contains(where: { $0 == "/" || $0 == "\\" || $0.isNewline })
        }
    }
}
