import Foundation

/// Someone a spoken name might mean.
struct ShortcutPerson: Equatable, Sendable {
    let fullName: String
    /// Phone numbers and mail addresses held for this person.
    let handles: [String]
    /// When the wearer last exchanged something with them, if anything knows.
    let lastContact: Date?
}

/// Where people are looked up.
protocol ShortcutPersonDirectory {
    func people(matching spokenName: String) -> [ShortcutPerson]
    /// "mum", "partner": from the wearer's own card. Asked in lowercase, without "my".
    func person(forRelationship relationship: String) -> ShortcutPerson?
}

enum ShortcutPersonResolution: Equatable, Sendable {
    enum Basis: String, Sendable { case relationship, exactName, onlyMatch, mostRecent }
    case person(ShortcutPerson, basis: Basis)
    /// A read, several fit, and nothing here tells them apart: the entry reads recent items first
    /// and keeps those that fit.
    case leftToEntry(spoken: String, candidates: [ShortcutPerson])
    /// The assistant asks which.
    case ask(names: [String])
    /// Nobody is held under that name: the words go to the entry, which accepts part of a name.
    case unknown(spoken: String)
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
        guard !spoken.isEmpty else { return .unknown(spoken: "") }

        if let person = directory.person(forRelationship: relationship(in: spoken)) {
            return .person(person, basis: .relationship)
        }

        let people = merged(directory.people(matching: spoken))
        guard let first = people.first else { return .unknown(spoken: spoken) }
        if people.count == 1 { return .person(first, basis: .onlyMatch) }
        if let exact = people.first(where: { plain($0.fullName) == plain(spoken) }) {
            return .person(exact, basis: .exactName)
        }

        let ordered = newestFirst(people)
        // Never picks between people when the entry changes or sends something.
        guard effect.isRead else { return .ask(names: names(of: ordered)) }
        guard let newest = ordered[0].lastContact else {
            return .leftToEntry(spoken: spoken, candidates: people)
        }
        let close = ordered.filter { person in
            person.lastContact.map { newest.timeIntervalSince($0) < clearlyMoreRecent } ?? false
        }
        return close.count == 1 ? .person(ordered[0], basis: .mostRecent) : .ask(names: names(of: close))
    }

    /// The line the answer carries when a name was taken to mean someone, so a wrong guess is heard
    /// at once. Nil when nothing was guessed, which includes a full name said in full.
    static func note(for resolution: ShortcutPersonResolution, spoken: String) -> String? {
        guard case .person(let person, let basis) = resolution, basis != .exactName,
              plain(person.fullName) != plain(spoken) else { return nil }
        return "Took “\(spoken.trimmingCharacters(in: .whitespacesAndNewlines))” to mean \(person.fullName)."
    }

    /// One sentence the assistant can put to the wearer, naming the people in full.
    static func question(names: [String], spoken: String) -> String {
        let spoken = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = names.last else { return "Who do you mean by “\(spoken)”?" }
        guard names.count > 1 else { return "By “\(spoken)”, do you mean \(last)?" }
        return "Which “\(spoken)” do you mean: \(names.dropLast().joined(separator: ", ")) or \(last)?"
    }

    /// What a person becomes in the entry's input. Nil when the wearer has to be asked first.
    static func inputValue(for resolution: ShortcutPersonResolution) -> [String: Any]? {
        switch resolution {
        case .person(let person, _):
            return ["name": person.fullName, "handles": person.handles]
        case .leftToEntry(let spoken, _), .unknown(let spoken):
            return ["name": spoken, "handles": [String]()]
        case .ask:
            return nil
        }
    }

    // MARK: - Pieces

    /// "My mum" and "mum" both become "mum".
    private static func relationship(in spoken: String) -> String {
        let words = plain(spoken)
        return words.hasPrefix("my ") ? String(words.dropFirst(3)) : words
    }

    /// Lowercase, with runs of whitespace collapsed, for comparing.
    private static func plain(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    /// People of the same full name as one, in the order first seen: the wearer could not tell
    /// them apart in a question that names them.
    private static func merged(_ people: [ShortcutPerson]) -> [ShortcutPerson] {
        var result: [ShortcutPerson] = []
        for person in people {
            guard let index = result.firstIndex(where: { plain($0.fullName) == plain(person.fullName) }) else {
                result.append(person)
                continue
            }
            let held = result[index]
            result[index] = ShortcutPerson(
                fullName: held.fullName,
                handles: held.handles + person.handles.filter { !held.handles.contains($0) },
                lastContact: [held.lastContact, person.lastContact].compactMap { $0 }.max())
        }
        return result
    }

    /// Newest first, people without a date last, and the given order kept between equals.
    private static func newestFirst(_ people: [ShortcutPerson]) -> [ShortcutPerson] {
        people.enumerated().sorted { one, other in
            let (a, b) = (one.element.lastContact ?? .distantPast, other.element.lastContact ?? .distantPast)
            return a == b ? one.offset < other.offset : a > b
        }.map(\.element)
    }

    private static func names(of people: [ShortcutPerson]) -> [String] {
        people.prefix(mostNamesAsked).map(\.fullName)
    }
}
