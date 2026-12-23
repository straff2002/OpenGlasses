import Foundation

/// Where a fact goes while a tour is the active project (Plan OK P3): the trip, or everything. Pure.
///
/// A fact about the trip ("our room is 412") is kept in the tour's own namespace and can be let go
/// when the trip is over. A fact about the wearer (an allergy, how they like answers) is kept for
/// every conversation. The assistant chooses with the tag it writes, `[REMEMBER]` for the trip and
/// `[REMEMBER_GLOBAL]` for everything; this holds the cases where the tag is not the last word.
enum TripMemoryScope: Hashable, Sendable {
    case trip
    case everything

    /// The wearer said it is for more than the trip. Read first: "not just for this trip" also
    /// contains "for this trip".
    static let everythingPhrases = [
        "not just for", "not only for", "for everything", "for every conversation",
        "for all conversations", "for all my conversations", "after the trip", "always remember",
    ]

    /// The wearer said it is for the trip.
    static let tripPhrases: [String] = ["trip", "tour", "holiday", "vacation"].flatMap { noun in
        ["for the", "for this", "for our", "for my"].map { "\($0) \(noun)" }
    }

    /// What the wearer's own words say, or nil when they say neither. Whole phrases only: "for the
    /// tourist office" is not "for the tour".
    static func said(in utterance: String?) -> TripMemoryScope? {
        guard let utterance, !utterance.isEmpty else { return nil }
        let words = " " + MemoryTombstone.normalise(utterance) + " "
        if everythingPhrases.contains(where: { words.contains(" \($0) ") }) { return .everything }
        if tripPhrases.contains(where: { words.contains(" \($0) ") }) { return .trip }
        return nil
    }

    /// Where one fact goes, in order:
    /// 1. what the wearer said;
    /// 2. the wearer's own health, kept for everything, so an allergy is never forgotten with a trip;
    /// 3. a fact already kept for everything, and not for the trip, is updated where it is;
    /// 4. an add-on's or an import's fact is not about the trip;
    /// 5. the tag.
    static func decide(tagged: TripMemoryScope, said: TripMemoryScope?, key: String, value: String,
                       origin: MemoryOrigin, keptForEverythingOnly: Bool) -> TripMemoryScope {
        if let said { return said }
        if MemorySensitivity.classify(key: key, value: value).contains(.health),
           MemorySensitivity.subject(key: key, value: value) == .wearer { return .everything }
        if keptForEverythingOnly { return .everything }
        return origin.isAddOnOrImport ? .everything : tagged
    }
}

/// What the app says after keeping a fact during a trip: where it went (decision 5). Written by the
/// app from where the fact was saved, so it can't disagree with it.
enum TripMemoryLines {

    static func kept(_ scopes: Set<TripMemoryScope>) -> String? {
        switch (scopes.contains(.trip), scopes.contains(.everything)) {
        case (true, true):
            return String(localized: "Some of that is kept for this trip, and the rest for all your conversations.",
                          comment: "Appended to a spoken reply when the wearer asked the assistant to remember several things during a trip: some were kept only for the trip, some for good.")
        case (true, false):
            return String(localized: "That's kept for this trip.",
                          comment: "Appended to a spoken reply when the wearer asked the assistant to remember something during a trip, and it was kept only for the trip.")
        case (false, true):
            return String(localized: "That's kept for all your conversations.",
                          comment: "Appended to a spoken reply when the wearer asked the assistant to remember something during a trip, and it was kept for good rather than only for the trip.")
        case (false, false):
            return nil
        }
    }
}
