import Foundation

/// Saves one fact in the wearer's own words, with no model in between ("Remember Something" by voice,
/// or the action in Shortcuts).
///
/// It is held to the same rules as a fact saved from a conversation: the memory switch, a private
/// conversation, and `MemoryWriteGate` with the words counted as told by the wearer. Every path says
/// what happened, and nothing is reported as saved unless the store saved it.
@MainActor
struct DirectFactWriter {
    let store: SemanticMemoryStore
    var memoryEnabled: () -> Bool = { Config.userMemoryEnabled }
    var isPrivate: () -> Bool = { PrivateConversationGate.isActive }

    /// Longer than this is a note, not a fact.
    static let maxCharacters = 500

    /// Saves `words` and returns the line to say.
    func save(_ words: String) -> String {
        guard memoryEnabled() else {
            return String(localized: "Saved memory is turned off, so I haven't saved that.",
                          comment: "Spoken when the wearer asks to save a fact and the memory setting is off.")
        }
        guard !isPrivate() else {
            return String(localized: "This conversation is private, so I haven't saved that.",
                          comment: "Spoken when the wearer asks to save a fact while a private conversation is open.")
        }
        if Self.asksForAReminder(words) {
            return String(localized: "I haven't saved that. Memory can't alert you, so ask me for a reminder instead.",
                          comment: "Spoken when the wearer asks to save something to do, such as “remember to call Sam”, as a fact.")
        }
        let fact = Self.fact(in: words)
        guard !fact.isEmpty else {
            return String(localized: "I didn't catch anything to remember.",
                          comment: "Spoken when the wearer asks to save a fact and says nothing.")
        }
        guard fact.count <= Self.maxCharacters else {
            return String(localized: "That's too long to save as one fact. Try a shorter version.",
                          comment: "Spoken when the wearer asks to save a very long text as a fact.")
        }

        let saved = store.entries(namespace: "global")
        guard !saved.contains(where: { $0.value.caseInsensitiveCompare(fact) == .orderedSame }) else {
            return String(localized: "I already have that saved.",
                          comment: "Spoken when the wearer asks to save a fact that is already saved word for word.")
        }
        // For everything, even during a trip: a trip's facts go when the trip does.
        switch store.storeFact(Self.freeKey(for: fact, taken: Set(saved.map(\.keyName))),
                               value: fact, origin: .toldMe, global: true) {
        case .saved:
            return String(localized: "Saved: \(fact)",
                          comment: "Spoken after a fact is saved. The placeholder is the wearer's own words.")
        case .declined(let decision):
            return decision.declinedCategory.map(MemoryRefusalNotice.sentence(for:))
                ?? SemanticMemoryStore.saveFailedNotice
        case .failed:
            return SemanticMemoryStore.saveFailedNotice
        }
    }

    // MARK: - The words

    /// The fact itself: "remember that the keys are upstairs" is "The keys are upstairs".
    nonisolated static func fact(in words: String) -> String {
        let oneLine = words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let fact = oneLine.replacingOccurrences(of: #"^(please )?remember\b[ ,:]*(that\b(?!['’])[ ,:]*)?"#, with: "",
                                                options: [.regularExpression, .caseInsensitive])
        return fact.prefix(1).uppercased() + fact.dropFirst()
    }

    /// "Remember to call Sam". Not a bare "to …": that also begins an instruction worth keeping ("To
    /// reset the boiler, hold the red button"), and in Polish and Czech "to" means "this".
    nonisolated static func asksForAReminder(_ words: String) -> Bool {
        words.range(of: #"^\s*(please )?remember to "#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// What the fact is about, for its heading in Memory: the words before "is" or "are", or the first few.
    nonisolated static func subject(of fact: String) -> String {
        var words = fact.lowercased().split(separator: " ").map(String.init)
        if let verb = words.firstIndex(where: { ["is", "are", "was", "were"].contains($0) }), (1...6).contains(verb) {
            words = Array(words[..<verb])
            if words.count > 1, ["the", "a", "an", "my", "our"].contains(words[0]) { words.removeFirst() }
        }
        return String(words.prefix(6).joined(separator: " ").prefix(40))
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    /// A key no saved fact has. Two facts about one thing are both kept: with no model to say which one
    /// is a correction, neither may replace the other.
    nonisolated static func freeKey(for fact: String, taken: Set<String>) -> String {
        let subject = subject(of: fact)
        let base = subject.isEmpty ? "fact" : subject
        guard taken.contains(base) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }
}
