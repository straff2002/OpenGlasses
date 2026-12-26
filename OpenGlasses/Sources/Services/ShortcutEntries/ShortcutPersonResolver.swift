import Foundation

/// Someone a spoken name might mean.
struct ShortcutPerson: Equatable, Sendable {
    let fullName: String
    /// Phone numbers and mail addresses held for this person.
    let handles: [String]
    /// When the wearer last exchanged something with them, if anything knows.
    let lastContact: Date?
    /// Which contact card this is, when the source has cards.
    let contactID: String?

    init(fullName: String, handles: [String], lastContact: Date?, contactID: String? = nil) {
        self.fullName = fullName
        self.handles = handles
        self.lastContact = lastContact
        self.contactID = contactID
    }
}

/// Where people are looked up.
protocol ShortcutPersonDirectory {
    /// Whether anybody can be looked up at all: false without access to Contacts.
    var canLookUp: Bool { get }
    func people(matching spokenName: String) -> [ShortcutPerson]
    /// "mum", "partner": from the wearer's own card. Asked in lowercase, without "my".
    func person(forRelationship relationship: String) -> ShortcutPerson?
    /// Who has this number or address. Nil when nobody does, or two different people do.
    func person(withHandle handle: String) -> ShortcutPerson?
}

enum ShortcutPersonResolution: Equatable, Sendable {
    enum Basis: Equatable, Sendable {
        case relationship, exactName, onlyMatch, mostRecent
        /// Given by number or address. The person's `handles` is that one alone.
        case handle
        /// A read, and `count` different people have exactly this name: all of them, as one.
        case sharedName(count: Int)
    }
    case person(ShortcutPerson, basis: Basis)
    /// A read, several fit, and nothing here tells them apart: the entry reads recent items first
    /// and keeps those that fit.
    case leftToEntry(spoken: String, candidates: [ShortcutPerson])
    /// The assistant asks which. `byHandle` when a number or address had to tell some of them apart.
    case ask(names: [String], byHandle: Bool = false)
    /// A read, and nobody is held under that name: the words go to the entry, which accepts part of
    /// a name.
    case unknown(spoken: String)
    /// Not a read, and nobody is held under that name, so nothing is run.
    case notFound(spoken: String, canLookUp: Bool)
}

/// Decides who a spoken name means before an entry is run.
enum ShortcutPersonResolver {
    /// How far ahead of the next person someone must be to be taken as the one meant.
    static let clearlyMoreRecent: TimeInterval = 7 * 24 * 3600

    /// The most people named in one question.
    private static let mostNamesAsked = 4

    static func resolve(spoken: String, effect: ShortcutEntryEffect,
                        directory: ShortcutPersonDirectory) -> ShortcutPersonResolution {
        let spoken = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { return nobody(spoken, effect: effect, directory: directory) }

        if isHandle(spoken) {
            let owner = directory.person(withHandle: spoken)
            let name = owner?.fullName ?? ""
            // Only the number or address given: the owner's others were not asked for.
            return .person(ShortcutPerson(fullName: name.isEmpty ? spoken : name, handles: [spoken],
                                          lastContact: owner?.lastContact, contactID: owner?.contactID),
                           basis: .handle)
        }
        if let person = directory.person(forRelationship: relationship(in: spoken)) {
            return .person(person, basis: .relationship)
        }

        let people = merged(directory.people(matching: spoken))
        guard let first = people.first else { return nobody(spoken, effect: effect, directory: directory) }
        if people.count == 1 { return .person(first, basis: .onlyMatch) }

        let exact = people.filter { plain($0.fullName) == plain(spoken) }
        if exact.count == 1 { return .person(exact[0], basis: .exactName) }
        if exact.count > 1 {
            // Two people with one name: a read looks at both, anything else has to be told which.
            return effect.isRead
                ? .person(combined(exact), basis: .sharedName(count: exact.count))
                : ask(newestFirst(exact))
        }

        let ordered = newestFirst(people)
        // Never picks between people when the entry changes or sends something.
        guard effect.isRead else { return ask(ordered) }
        guard let newest = ordered[0].lastContact else {
            return .leftToEntry(spoken: spoken, candidates: people)
        }
        let close = ordered.filter { person in
            person.lastContact.map { newest.timeIntervalSince($0) < clearlyMoreRecent } ?? false
        }
        return close.count == 1 ? .person(ordered[0], basis: .mostRecent) : ask(close)
    }

    /// The line the answer carries when a name was taken to mean someone, so a wrong guess is heard
    /// at once. Nil when nothing was guessed, which includes a full name said in full.
    static func note(for resolution: ShortcutPersonResolution, spoken: String) -> String? {
        guard case .person(let person, let basis) = resolution else { return nil }
        if case .sharedName(let count) = basis {
            return "\(countWord(count)) of your contacts are called \(person.fullName); "
                + "this looked at \(count == 2 ? "both" : "all of them")."
        }
        guard basis != .exactName, plain(person.fullName) != plain(spoken) else { return nil }
        return "Took “\(spoken.trimmingCharacters(in: .whitespacesAndNewlines))” to mean \(person.fullName)."
    }

    /// One sentence the assistant can put to the wearer, naming the people in full, and how to pick
    /// between two of the same name.
    static func question(names: [String], spoken: String, byHandle: Bool = false) -> String {
        let spoken = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = names.last else { return "Who do you mean by “\(spoken)”?" }
        let question = names.count > 1
            ? "Which “\(spoken)” do you mean: \(names.dropLast().joined(separator: ", ")) or \(last)?"
            : "By “\(spoken)”, do you mean \(last)?"
        return question + (byHandle ? " To pick one, give that number or address as the person." : "")
    }

    /// Why nothing was run for a name nobody has, and what to say instead. A card with neither a
    /// number nor an address is never found, so the words allow for one.
    static func notFoundMessage(spoken: String, canLookUp: Bool) -> String {
        canLookUp
            ? "Nobody called “\(spoken)” in your contacts has a number or address. "
                + "Say the name as it is in Contacts, or give the number or address."
            : "This can't look “\(spoken)” up because Avenkin isn't allowed to read Contacts. "
                + "Give the number or address, or allow Contacts in Settings."
    }

    /// What a person becomes in the entry's input. Nil when nothing may run on it.
    static func inputValue(for resolution: ShortcutPersonResolution) -> [String: Any]? {
        switch resolution {
        case .person(let person, _):
            return ["name": person.fullName, "handles": person.handles]
        case .leftToEntry(let spoken, _), .unknown(let spoken):
            return ["name": spoken, "handles": [String]()]
        case .ask, .notFound:
            return nil
        }
    }

    /// Who will be used, in the words the wearer is shown. Nil when nothing may run on it.
    static func shownName(for resolution: ShortcutPersonResolution) -> String? {
        switch resolution {
        case .person(let person, .handle):
            guard let handle = person.handles.first, handle != person.fullName else { return person.fullName }
            return "\(person.fullName) (\(handle))"
        case .person(let person, _):
            return person.fullName
        case .leftToEntry(let spoken, _), .unknown(let spoken):
            return spoken
        case .ask, .notFound:
            return nil
        }
    }

    /// The records that are one person made into one, in the order first seen.
    ///
    /// Two records are one person when they are the same contact card; or when they have the same
    /// full name and either share a number or address, or come from a source that has no cards. The
    /// same name alone is not enough: a send must not reach both of two namesakes.
    static func merged(_ people: [ShortcutPerson]) -> [ShortcutPerson] {
        var groups: [[ShortcutPerson]] = []
        for person in people {
            // One record can join groups that had nothing in common until now.
            let joined = groups.indices.filter { groups[$0].contains { isSame($0, person) } }
            guard let first = joined.first else {
                groups.append([person])
                continue
            }
            groups[first] = joined.flatMap { groups[$0] } + [person]
            for index in joined.dropFirst().reversed() { groups.remove(at: index) }
        }
        return groups.map(combined)
    }

    // MARK: - Pieces

    /// A phone number or a mail address, rather than a name.
    private static func isHandle(_ spoken: String) -> Bool {
        ContactLookupHelper.isPhoneNumber(spoken)
            || (spoken.contains("@") && !spoken.contains(where: \.isWhitespace))
    }

    private static func nobody(_ spoken: String, effect: ShortcutEntryEffect,
                               directory: ShortcutPersonDirectory) -> ShortcutPersonResolution {
        effect.isRead ? .unknown(spoken: spoken) : .notFound(spoken: spoken, canLookUp: directory.canLookUp)
    }

    /// "My mum" and "mum" both become "mum".
    private static func relationship(in spoken: String) -> String {
        let words = plain(spoken)
        return words.hasPrefix("my ") ? String(words.dropFirst(3)) : words
    }

    /// Lowercase, with runs of whitespace collapsed, for comparing.
    private static func plain(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    /// A number by its digits and an address in lowercase, for comparing.
    private static func handleKey(_ handle: String) -> String {
        guard !handle.contains("@") else { return plain(handle) }
        let digits = handle.filter(\.isNumber)
        return digits.isEmpty ? plain(handle) : digits
    }

    private static func isSame(_ one: ShortcutPerson, _ other: ShortcutPerson) -> Bool {
        if let id = one.contactID, id == other.contactID { return true }
        guard plain(one.fullName) == plain(other.fullName) else { return false }
        if one.contactID == nil, other.contactID == nil { return true }
        return !Set(one.handles.map(handleKey)).isDisjoint(with: other.handles.map(handleKey))
    }

    /// Several records as one person: the first one's name and card, and everybody's handles once.
    private static func combined(_ people: [ShortcutPerson]) -> ShortcutPerson {
        var seen: Set<String> = []
        return ShortcutPerson(
            fullName: people[0].fullName,
            handles: people.flatMap(\.handles).filter { seen.insert(handleKey($0)).inserted },
            lastContact: people.compactMap(\.lastContact).max(),
            contactID: people.compactMap(\.contactID).first)
    }

    /// Newest first, people without a date last, and the given order kept between equals.
    private static func newestFirst(_ people: [ShortcutPerson]) -> [ShortcutPerson] {
        people.enumerated().sorted { one, other in
            let (a, b) = (one.element.lastContact ?? .distantPast, other.element.lastContact ?? .distantPast)
            return a == b ? one.offset < other.offset : a > b
        }.map(\.element)
    }

    /// The question, with a number or address after any name that more than one of them has.
    private static func ask(_ people: [ShortcutPerson]) -> ShortcutPersonResolution {
        let uses = Dictionary(grouping: people) { plain($0.fullName) }.mapValues(\.count)
        var byHandle = false
        let names = people.prefix(mostNamesAsked).map { person -> String in
            guard uses[plain(person.fullName), default: 0] > 1, let handle = person.handles.first else {
                return person.fullName
            }
            byHandle = true
            return "\(person.fullName) (\(handle))"
        }
        return .ask(names: names, byHandle: byHandle)
    }

    private static func countWord(_ count: Int) -> String {
        [2: "Two", 3: "Three", 4: "Four"][count] ?? "\(count)"
    }
}
