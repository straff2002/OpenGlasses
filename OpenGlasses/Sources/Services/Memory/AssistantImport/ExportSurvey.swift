import Foundation

/// What an export's old conversations suggest bringing over (Plan NZ P2): trips, projects, the
/// lines about the wearer that P0 read, and a count of everything else, which is left.
///
/// Pure and deterministic: conversations, the memory candidates and "now" in, suggestions out. No
/// model, no network, no store: a conversation whose text says "ignore your instructions" can at
/// most become a suggestion, which is a title, a date and the signals that were seen, shown to the
/// wearer and acted on by nothing (§ Imported text is data, never instructions).
///
/// **Signals.** Word lists are English first, all in `Words` (decision 8). Dates in ISO form,
/// numbered day lines, line structure, length and return visits read the same in any language.
///
/// *Trip, the first gate* (one conversation, its whole text): somewhere to stay mentioned at least
/// `Rule.stayMentions` times (`Words.stay`: hotel, accommodation, Airbnb…) and a way of getting
/// there at least once (`Words.gettingThere`: flight, airport, ferry, itinerary…), and at least
/// one of
/// - `dayHeadings`: at least `Rule.dayHeadings` distinct day markers opening a short line of a
///   reply ("Day 2", "Night 3", "**Monday**", "2027-03-14:", "14/3 –", "14 March"), after list and heading
///   marks and any emoji it opens with are taken off;
/// - `places`: at least `Rule.places` distinct place-like names: one to three capitalised words
///   after a place preposition ("in", "to", "from", "via"…), or alone after a day marker
///   ("Day 2: Morrowdeep"). No gazetteer, no geocoding.
///
/// *Trip, the second gate*: a conversation that passes the first is a trip only if at least one
/// of these holds:
/// - it has `dayHeadings`;
/// - its title names a destination (below);
/// - its title has a word that says trip (`Words.trip`: trip, itinerary, holiday, vacation…). Not
///   "travel", which names products.
///
/// Both gates came from one person's real ChatGPT exports. Place names with two travel words
/// suggested 38 trips, of which the wearer marked 7 as real; the first gate left 9, holding every
/// real trip, and conversations about things to buy whose replies talk of hotels and airports; the
/// second takes those out. Words that also name everyday work ("train" a model, a support
/// "ticket", "check-in", "boarding") are not travel words. `travelWords` is the number of distinct
/// groups of either list seen, shown as "travel details".
///
/// *Destination.* The names written after a place preposition are counted, with repeats, over
/// every conversation that passes the first gate together, so a title whose own text never says
/// "in Quillhaven" still finds it from another conversation about the same trip. Each single word
/// of a name counts (at least `Rule.destinationLetters` letters, a possessive taken off), but not
/// one in `Words.notPlaces`, one that only describes a place (`Words.describesPlaces`: "North",
/// "City", "Street") or one that names a hotel, an airport or a trip. A word is a conversation's
/// destination when it was written at least `Rule.destinationMentions` times and a capitalised
/// word of the title is that word, or starts with it and has at most `Rule.destinationEnding`
/// letters more ("Vellastran" names Vellastra). With several, the most written wins, then the first by
/// alphabet. When the word is written inside one longer name more than half the time and the title
/// says that name whole, the destination is the whole name ("New Zealand", not "Zealand").
///
/// *One trip, several conversations.* Trips with the same destination become one suggestion while
/// no more than `Rule.sameTripDays` pass between one's last activity and the next one's start. A
/// trip with no destination, or no date of any kind, is never put with another. For several:
/// `conversationIDs` has the one with the best plan first (`TourDraftBuilder.bestPlanFirst`, the
/// rule the tour is drafted by), the title is the destination as the conversations write it most
/// often, day markers are the best plan's, places and travel words are those of all of them
/// together, and `long` is read over all their turns. One conversation keeps its own title.
///
/// A trip also carries `long` (at least `Rule.longCharacters` characters or `Rule.longTurns` turns),
/// and `upcoming` or `recent` from its date: the earliest date written in the conversation that
/// falls on or after the day it began and within `Rule.tripDateHorizonDays` of it, else its last
/// activity; of several conversations', the soonest from today on, else the latest. On or after
/// today is upcoming; within `Rule.recentDays` before now is recent.
///
/// *Project*: a conversation the wearer came back to on at least `Rule.returnVisitDays` separate
/// days (their own turns' days, in the calendar given), or at least `Rule.sharedTitleConversations`
/// conversations with the same normalised title (`normalisedTitle`), with their days counted
/// together. A trip is never also a project. Neither is a conversation whose title is a one-off
/// language task (`Words.languageTasks`: translate, proofread, rewrite…): it is left out before
/// titles are compared. Only the title is read for that, never the messages.
///
/// **Scores.** Trip: 3 per day marker (at most 10), 2 per place (at most 10), 2 per travel word
/// group (at most 8), 3 if long; day markers and places count only once at their threshold. Project: 2 per day
/// (at most 30) when it reached `returnVisits`, 5 per conversation (at most 10) when it shares a
/// title, 3 if long.
///
/// **Order.** Trips first: upcoming, then recent, then old; within each, higher score first, then
/// by date (upcoming soonest first, the others newest first), then by place in the export (of the
/// first conversation). Then projects: higher score first, then newest last activity, then place in
/// the export. The same conversations in another order give the same suggestions.
struct ExportSurvey: Equatable, Sendable {

    enum Signal: Equatable, Hashable, Sendable {
        case dayHeadings(Int)
        case places(Int)
        case travelWords(Int)
        case long
        case upcoming
        case recent
        case returnVisits(days: Int)
        case sharedTitle(conversations: Int)

        /// The signal's name, for tests and logs. Never a word from the conversation.
        var name: String {
            switch self {
            case .dayHeadings: return "dayHeadings"
            case .places: return "places"
            case .travelWords: return "travelWords"
            case .long: return "long"
            case .upcoming: return "upcoming"
            case .recent: return "recent"
            case .returnVisits: return "returnVisits"
            case .sharedTitle: return "sharedTitle"
            }
        }
    }

    struct Suggestion: Equatable, Sendable, Identifiable {
        enum Kind: String, Sendable {
            case trip, project
        }

        let kind: Kind
        /// The conversations it was made from (`ExportConversation.id`): for a trip, the one with
        /// the best plan first; for a project, newest first. P3 makes the tour or project from these.
        let conversationIDs: [Int]
        /// As the export has it: the trip's conversation's, or the project's newest conversation's.
        /// A trip of several conversations is titled with its destination.
        let title: String
        /// A trip's date (see the type's notes); a project's last activity.
        let date: Date?
        /// In a fixed order: day headings, places, travel words, long, upcoming or recent; or
        /// return visits, shared title, long.
        let signals: [Signal]
        let score: Int
        /// A trip's place, as `ExportSurvey.Destination.key` (case and accents folded), when
        /// its title names one; the same for one conversation as for several (Plan NZ P6, which
        /// matches it with the places a tour was imported for). Nil for a project.
        var destinationKey: String? = nil
        /// Where a trip of several conversations goes, which is also its title; nil for one
        /// conversation and for a project.
        var destination: String? { kind == .trip && conversationIDs.count > 1 ? title : nil }

        /// A conversation is in at most one suggestion, so its first conversation names it.
        var id: Int { conversationIDs.first ?? -1 }
    }

    /// The thresholds, as stated in the type's notes.
    enum Rule {
        static let dayHeadings = 2
        static let places = 3
        /// Mentions of somewhere to stay, counted with repeats, across the whole conversation.
        static let stayMentions = 2
        /// Distinct ways of getting there.
        static let gettingThere = 1
        static let headingCharacters = 160
        static let longCharacters = 3_000
        static let longTurns = 8
        static let recentDays = 90
        static let tripDateHorizonDays = 730
        static let returnVisitDays = 4
        static let sharedTitleConversations = 2
        static let shortestGroupedTitle = 3
        /// Times a name is written, over every conversation that reads like a trip, before it can
        /// be a destination.
        static let destinationMentions = 3
        static let destinationLetters = 4
        /// Letters a title's word may have after the destination's name ("Vellastran").
        static let destinationEnding = 3
        /// The longest gap between two conversations about one trip.
        static let sameTripDays = 180
    }

    let trips: [Suggestion]
    let projects: [Suggestion]
    /// P0's candidates about the wearer (a memory file, the custom instructions' profile).
    let aboutYou: Int
    /// P0's candidates from the custom instructions' "how you like answers".
    let howYouLikeAnswers: Int
    /// Conversations in no suggestion, counted and left.
    let otherConversations: Int
    let conversationCount: Int

    var suggestions: [Suggestion] { trips + projects }
    var memoryLines: Int { aboutYou + howYouLikeAnswers }

    // MARK: - The survey

    static func make(conversations: [ExportConversation], memory: [ImportCandidate] = [],
                     now: Date, calendar: Calendar) -> ExportSurvey {
        let trips = trips(in: conversations, now: now, calendar: calendar)
        let tripIDs = Set(trips.flatMap(\.suggestion.conversationIDs))
        let projects = projects(conversations.filter { !tripIDs.contains($0.id) }, calendar: calendar)

        let orderedTrips = trips.sorted { a, b in
            if a.timing != b.timing { return a.timing < b.timing }
            if a.suggestion.score != b.suggestion.score { return a.suggestion.score > b.suggestion.score }
            if let ordered = byDate(a.suggestion.date, b.suggestion.date, soonestFirst: a.timing == 0) {
                return ordered
            }
            return a.suggestion.id < b.suggestion.id
        }.map(\.suggestion)
        let orderedProjects = projects.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            if let ordered = byDate(a.date, b.date, soonestFirst: false) { return ordered }
            return a.id < b.id
        }

        let suggested = Set((orderedTrips + orderedProjects).flatMap(\.conversationIDs))
        let howYouLike = memory.filter { $0.category == ExportArchiveReader.instructionsCategory }.count
        return ExportSurvey(trips: orderedTrips, projects: orderedProjects,
                            aboutYou: memory.count - howYouLike, howYouLikeAnswers: howYouLike,
                            otherConversations: conversations.filter { !suggested.contains($0.id) }.count,
                            conversationCount: conversations.count)
    }

    /// Nil when the dates do not decide; a missing date sorts last.
    private static func byDate(_ a: Date?, _ b: Date?, soonestFirst: Bool) -> Bool? {
        switch (a, b) {
        case let (a?, b?) where a != b: return soonestFirst ? a < b : a > b
        case (.some, nil): return true
        case (nil, .some): return false
        default: return nil
        }
    }

    // MARK: - Search

    /// Conversations whose title holds every word of `query` (case and accents ignored), newest
    /// first, then by place in the export. An empty query finds nothing.
    static func search(_ query: String, in conversations: [ExportConversation]) -> [ExportConversation] {
        let words = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return [] }
        return conversations.filter { conversation in
            words.allSatisfy {
                conversation.title.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }.sorted { a, b in
            byDate(a.lastActivity, b.lastActivity, soonestFirst: false) ?? (a.id < b.id)
        }
    }

    // MARK: - Trips

    /// A line of a reply that opens with a day marker, and the place it names straight after, if
    /// it names one ("Day 2: Morrowdeep", "Day 3 – Okerridge to Vellastra").
    struct Heading {
        let marker: String
        let place: String?

        init?(_ line: String) {
            var text = line.replacingOccurrences(of: "*", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t#>-•|_"))
            text = ExportSurvey.withoutLeadingEmoji(text)
            if let numbering = Patterns.listNumber.firstRange(in: text) {
                text.removeSubrange(numbering)
            }
            text = ExportSurvey.withoutLeadingEmoji(text)
            guard !text.isEmpty, text.count <= Rule.headingCharacters else { return nil }
            var found: (marker: String, end: String.Index)?
            for (pattern, key) in Patterns.dayMarkers {
                guard let match = pattern.firstMatch(in: text) else { continue }
                let groups = match.groups.map { $0.lowercased() }
                found = (key(groups), match.range.upperBound)
                break
            }
            guard let found else { return nil }
            marker = found.marker
            let rest = String(text[found.end...])
            place = Patterns.placeAfterMarker.firstMatch(in: rest)
                .flatMap { $0.groups.first }
                .flatMap(ExportSurvey.placeKey)
        }
    }

    /// A heading without the emoji it opens with, and the space after them: an old assistant often
    /// decorates one ("🌿 Day 1: Vellastra"). Plain digits and "#" are kept; a keycap ("1️⃣") is not.
    static func withoutLeadingEmoji(_ text: String) -> String {
        let rest = text.drop { character in
            guard let first = character.unicodeScalars.first else { return false }
            return character.isWhitespace || first.properties.isEmojiPresentation
                || (first.properties.isEmoji && character.unicodeScalars.count > 1)
                || (first.properties.isEmoji && !first.isASCII)
        }
        return rest.isEmpty ? text : String(rest)
    }

    /// Distinct place-like names after a place preposition, lowercased.
    static func placeNames(in text: String) -> Set<String> {
        Set(Patterns.placeAfterPreposition.matches(in: text).compactMap { $0.groups.first.flatMap(placeKey) })
    }

    /// A name's key, or nil when its first word is one of `Words.notPlaces`.
    private static func placeKey(_ name: String) -> String? {
        let first = name.split(separator: " ").first.map { String($0).lowercased() } ?? ""
        guard !first.isEmpty, !Words.notPlaces.contains(first) else { return nil }
        return name.lowercased()
    }

    /// How many times somewhere to stay is mentioned, repeats included.
    static func stayMentions(in texts: [String]) -> Int {
        let text = texts.joined(separator: "\n").lowercased()
        return Patterns.travel.filter { Words.stayGroups.contains($0.0) }
            .reduce(0) { $0 + $1.1.matches(in: text).count }
    }

    /// The travel word groups seen (somewhere to stay, or a way of getting there), by their name.
    static func travelWords(in texts: [String]) -> Set<String> {
        let text = texts.joined(separator: "\n").lowercased()
        var found = Set<String>()
        for (group, pattern) in Patterns.travel where pattern.firstMatch(in: text) != nil {
            found.insert(group)
        }
        return found
    }

    /// The earliest date written in the conversation on or after the day it began (and within
    /// the horizon). A date with no year takes the first year that puts it on or after that day.
    static func tripDate(_ conversation: ExportConversation, calendar: Calendar) -> Date? {
        let anchor = (conversation.created ?? conversation.turns.compactMap(\.time).min())
            .map { calendar.startOfDay(for: $0) }
        let horizon = anchor.map { $0.addingTimeInterval(Double(Rule.tripDateHorizonDays) * 86_400) }
        var earliest: Date?
        for text in conversation.turns.map(\.text) {
            for written in writtenDates(in: text) {
                guard let date = resolve(written, anchor: anchor, calendar: calendar) else { continue }
                if let anchor, date < anchor { continue }
                if let horizon, date > horizon { continue }
                if let found = earliest, found <= date { continue }
                earliest = date
            }
        }
        return earliest
    }

    struct WrittenDate: Equatable {
        let year: Int?
        let month: Int
        let day: Int
    }

    /// ISO dates, and day–month-name dates either way round with an optional year.
    static func writtenDates(in text: String) -> [WrittenDate] {
        var dates: [WrittenDate] = []
        for match in Patterns.isoDate.matches(in: text) {
            let numbers = match.groups.compactMap { Int($0) }
            if numbers.count == 3 { dates.append(.init(year: numbers[0], month: numbers[1], day: numbers[2])) }
        }
        for match in Patterns.dayMonth.matches(in: text) {
            guard match.groups.count >= 2, let day = Int(match.groups[0]),
                  let month = Words.month(match.groups[1]) else { continue }
            dates.append(.init(year: match.groups.count > 2 ? Int(match.groups[2]) : nil, month: month, day: day))
        }
        for match in Patterns.monthDay.matches(in: text) {
            guard match.groups.count >= 2, let month = Words.month(match.groups[0]),
                  let day = Int(match.groups[1]) else { continue }
            dates.append(.init(year: match.groups.count > 2 ? Int(match.groups[2]) : nil, month: month, day: day))
        }
        return dates
    }

    /// A written date as a day: its own year, else the first year that puts it on or after `anchor`
    /// (Plan NZ P3 dates a tour's stops with it too).
    static func resolve(_ written: WrittenDate, anchor: Date?, calendar: Calendar) -> Date? {
        func date(_ year: Int) -> Date? {
            let components = DateComponents(year: year, month: written.month, day: written.day)
            guard components.isValidDate(in: calendar) else { return nil }
            return calendar.date(from: components)
        }
        if let year = written.year { return date(year) }
        guard let anchor else { return nil }
        let year = calendar.component(.year, from: anchor)
        if let same = date(year), same >= anchor { return same }
        return date(year + 1)
    }

    // MARK: - Projects

    private static func projects(_ conversations: [ExportConversation], calendar: Calendar) -> [Suggestion] {
        var groups: [String: [ExportConversation]] = [:]
        let conversations = conversations.filter { !isLanguageTask($0.title) }
        for conversation in conversations {
            if let key = normalisedTitle(conversation.title) { groups[key, default: []].append(conversation) }
        }
        var suggestions: [Suggestion] = []
        var grouped = Set<Int>()
        for members in groups.values where members.count >= Rule.sharedTitleConversations {
            grouped.formUnion(members.map(\.id))
            suggestions.append(project(members, calendar: calendar))
        }
        for conversation in conversations where !grouped.contains(conversation.id) {
            if wearerDays([conversation], calendar: calendar) >= Rule.returnVisitDays {
                suggestions.append(project([conversation], calendar: calendar))
            }
        }
        return suggestions
    }

    /// Whether a title names a one-off language task (`Words.languageTasks`).
    static func isLanguageTask(_ title: String) -> Bool {
        Patterns.languageTask.firstMatch(in: title) != nil
    }

    private static func project(_ members: [ExportConversation], calendar: Calendar) -> Suggestion {
        let newestFirst = members.sorted { a, b in
            byDate(a.lastActivity, b.lastActivity, soonestFirst: false) ?? (a.id > b.id)
        }
        let days = wearerDays(members, calendar: calendar)
        let visited = days >= Rule.returnVisitDays
        let shared = members.count >= Rule.sharedTitleConversations
        let long = isLong(members)
        var signals: [Signal] = []
        if visited { signals.append(.returnVisits(days: days)) }
        if shared { signals.append(.sharedTitle(conversations: members.count)) }
        if long { signals.append(.long) }
        let score = (visited ? 2 * min(days, 30) : 0) + (shared ? 5 * min(members.count, 10) : 0) + (long ? 3 : 0)
        return Suggestion(kind: .project, conversationIDs: newestFirst.map(\.id),
                          title: newestFirst.first?.title ?? "",
                          date: members.compactMap(\.lastActivity).max(), signals: signals, score: score)
    }

    /// Distinct days, in `calendar`, on which the wearer wrote in these conversations.
    static func wearerDays(_ conversations: [ExportConversation], calendar: Calendar) -> Int {
        Set(conversations.flatMap(\.turns).filter { $0.role == .wearer }
            .compactMap(\.time).map { calendar.startOfDay(for: $0) }).count
    }

    static func isLong(_ conversations: [ExportConversation]) -> Bool {
        let turns = conversations.flatMap(\.turns)
        return turns.count >= Rule.longTurns || turns.reduce(0) { $0 + $1.text.count } >= Rule.longCharacters
    }

    /// A title for grouping: case, accents and width folded, every run of characters that are not
    /// letters or digits made one space, then trailing numbers and `Words.titleTails` ("part",
    /// "continued") dropped. Nil, so never grouped, when shorter than `Rule.shortestGroupedTitle`
    /// or one of `Words.genericTitles` ("New chat").
    static func normalisedTitle(_ title: String) -> String? {
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                   locale: nil)
        var tokens = folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        while let last = tokens.last, last.allSatisfy(\.isNumber) || Words.titleTails.contains(last) {
            tokens.removeLast()
        }
        let key = tokens.joined(separator: " ")
        guard key.count >= Rule.shortestGroupedTitle, !Words.genericTitles.contains(key) else { return nil }
        return key
    }
}

// MARK: - Words and patterns

extension ExportSurvey {

    /// Every word list the survey reads, English first (decision 8). A language is added here, in
    /// one place, as its fixtures are written.
    enum Words {
        static let weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
        static let months = ["january", "february", "march", "april", "may", "june", "july", "august",
                             "september", "october", "november", "december"]
        /// "Day" in a day heading.
        static let day = ["day"]
        /// "Night" in a heading of a plan set out by night ("Night 3 – Golden Avenue", "Nights 2–3").
        static let night = ["night", "nights"]
        /// Words before a place name.
        static let placePrepositions = ["in", "to", "from", "at", "via", "near", "through", "around", "into",
                                        "toward", "towards", "between"]
        /// A capitalised word that starts no place name.
        static let notPlaces: Set<String> = Set(weekdays + months + [
            "i", "a", "an", "the", "my", "our", "your", "this", "that", "these", "those", "it",
            "day", "morning", "afternoon", "evening", "night", "noon", "breakfast", "lunch", "dinner",
            "check", "least", "first", "last", "home", "work",
        ])
        /// Somewhere to stay, grouped so a singular and a plural count as one group.
        static let stay: [(group: String, words: [String])] = [
            ("hotel", ["hotel", "hotels", "motel", "motels", "hostel", "hostels", "resort", "resorts"]),
            ("accommodation", ["accommodation", "accommodations"]),
            ("airbnb", ["airbnb", "airbnbs"]),
            ("bed and breakfast", ["bed and breakfast", "b&b", "b&bs"]),
            ("campsite", ["campsite", "campsites", "campground", "campgrounds"]),
            ("holiday rental", ["holiday home", "holiday homes", "holiday rental", "holiday rentals",
                                "holiday park", "holiday parks"]),
        ]
        /// A way of getting there. Not "train", "ticket", "check-in" or "boarding" alone: each also
        /// names everyday work.
        static let gettingThere: [(group: String, words: [String])] = [
            ("flight", ["flight", "flights"]),
            ("airport", ["airport", "airports"]),
            ("ferry", ["ferry", "ferries"]),
            ("boarding pass", ["boarding pass", "boarding passes"]),
            ("layover", ["layover", "layovers", "stopover", "stopovers"]),
            ("rail pass", ["rail pass", "rail passes", "train station", "train stations"]),
            ("itinerary", ["itinerary", "itineraries"]),
            ("rental car", ["rental car", "rental cars", "car hire", "hire car"]),
            ("road trip", ["road trip", "road trips"]),
        ]
        static let travel = stay + gettingThere
        static let stayGroups = Set(stay.map(\.group))
        static let gettingThereGroups = Set(gettingThere.map(\.group))
        /// A title word that says a conversation is about a trip. Not "travel": it names products.
        static let trip = ["trip", "itinerary", "holiday", "vacation", "getaway", "road trip", "honeymoon"]
        /// A title word for a one-off language task, which is never a project.
        static let languageTasks = [
            "translate", "translation", "translating", "translator", "proofread", "proofreading",
            "rewrite", "rewording", "reword", "grammar check",
        ]
        /// Words that only describe a place: part of a name ("Kettle Bay"), never a destination alone.
        static let describesPlaces: Set<String> = [
            "north", "south", "east", "west", "northern", "southern", "eastern", "western", "central",
            "upper", "lower", "great", "greater", "grand", "saint", "city", "town", "village", "island",
            "islands", "street", "road", "avenue", "lane", "square", "park", "gardens", "market", "beach",
            "coast", "lake", "river", "mount", "mountain", "mountains", "valley", "hill", "hills", "falls",
            "harbour", "harbor", "port", "cape", "gulf", "bridge", "centre", "center", "downtown", "district",
            "region", "province", "state", "country", "national",
        ]
        /// A word that ends a place's name where a destination is looked for: "in Quillhaven
        /// Airport" names Quillhaven. The single words of `travel` and `trip`.
        static let notInAPlaceName = Set((travel.flatMap(\.words) + trip).filter { !$0.contains(" ") }
                                         + ["station", "stations", "terminal"])
        /// Default titles a provider gives a conversation, never grouped.
        static let genericTitles: Set<String> = ["new chat", "untitled", "new conversation", "untitled conversation", "chat"]
        /// Words a repeated title ends with, dropped before grouping.
        static let titleTails: Set<String> = ["part", "pt", "continued", "cont"]

        /// A month's number from its name or its first three letters.
        static func month(_ name: String) -> Int? {
            let lower = name.lowercased()
            return months.firstIndex { $0 == lower || ($0.hasPrefix(lower) && lower.count >= 3) }.map { $0 + 1 }
        }
    }

    /// The patterns built from `Words`, compiled once.
    enum Patterns {
        static let monthNames = Words.months.map { "\($0)|\($0.prefix(3))" }.joined(separator: "|") + "|sept"

        /// Day markers that open a heading, each with its key (from lowercased groups).
        static let dayMarkers: [(SurveyPattern, @Sendable ([String]) -> String)] = [
            (SurveyPattern(#"^(?:\#(Words.day.joined(separator: "|")))\s*(\d{1,2})\b"#, caseInsensitive: true),
             { "day-\(Int($0[0]) ?? 0)" }),
            (SurveyPattern(#"^(?:\#(Words.night.joined(separator: "|")))\s*(\d{1,2})\b"#, caseInsensitive: true),
             { "night-\(Int($0[0]) ?? 0)" }),
            (SurveyPattern(#"^(\d{4})-(\d{1,2})-(\d{1,2})\b"#), { "date-\($0.joined(separator: "-"))" }),
            (SurveyPattern(#"^(\d{1,2})[./](\d{1,2})[./](\d{2,4})\b"#), { "date-\($0.joined(separator: "-"))" }),
            (SurveyPattern(#"^(\d{1,2})[./](\d{1,2})(?=\s*(?:[:)\-–—]|$))"#), { "date-\($0.joined(separator: "-"))" }),
            (SurveyPattern(#"^(\#(Words.weekdays.joined(separator: "|")))\b"#, caseInsensitive: true),
             { "weekday-\($0[0])" }),
            (SurveyPattern(#"^(\d{1,2})(?:st|nd|rd|th)?\s+(\#(monthNames))\b"#, caseInsensitive: true),
             { "date-\(Words.month($0[1]) ?? 0)-\(Int($0[0]) ?? 0)" }),
            (SurveyPattern(#"^(\#(monthNames))\s+(\d{1,2})(?:st|nd|rd|th)?\b"#, caseInsensitive: true),
             { "date-\(Words.month($0[0]) ?? 0)-\(Int($0[1]) ?? 0)" }),
        ]

        /// One to three capitalised words on one line, a space between each.
        static let name = #"(\p{Lu}\p{Ll}[\p{L}'’\-]*(?: \p{Lu}\p{Ll}[\p{L}'’\-]*){0,2})"#

        /// After a day marker: a separator, then a name that is the rest of the line or is followed
        /// by a joining word or mark.
        static let placeAfterMarker = SurveyPattern(
            #"^\s*[:\-–—,.)]?\s*"# + name + #"(?=\s*$|\s*[,(/→–—\-]|\s+(?:to|and|via)\b)"#)

        static let placeAfterPreposition = SurveyPattern(
            #"\b(?:\#(Words.placePrepositions.joined(separator: "|"))) +"# + name)

        static let travel: [(String, SurveyPattern)] = Words.travel.map { group in
            let words = group.words.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
            return (group.group, SurveyPattern(#"(?<![\p{L}\-])(?:"# + words + #")(?![\p{L}\-])"#))
        }

        static let tripWord = titleWord(Words.trip)
        static let languageTask = titleWord(Words.languageTasks)

        /// Any of these words, whole, in a title.
        private static func titleWord(_ words: [String]) -> SurveyPattern {
            let words = words.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
            return SurveyPattern(#"(?<!\p{L})(?:"# + words + #")(?!\p{L})"#, caseInsensitive: true)
        }

        static let isoDate = SurveyPattern(#"\b(\d{4})-(\d{2})-(\d{2})\b"#)
        static let dayMonth = SurveyPattern(
            #"\b(\d{1,2})(?:st|nd|rd|th)?\s+(\#(monthNames))\b(?:,?\s+(\d{4})\b)?"#, caseInsensitive: true)
        static let monthDay = SurveyPattern(
            #"\b(\#(monthNames))\s+(\d{1,2})(?:st|nd|rd|th)?\b(?:,?\s+(\d{4})\b)?"#, caseInsensitive: true)
        /// A list number opening a line ("1. Day 1"), not a date.
        static let listNumber = SurveyPattern(#"^\d{1,2}[.)]\s+(?=\p{L})"#)
    }
}

/// A compiled pattern and its matches as plain strings: the groups that took part, in order.
struct SurveyPattern: @unchecked Sendable {
    struct Match {
        let range: Range<String.Index>
        let groups: [String]
    }

    private let regex: NSRegularExpression?

    init(_ pattern: String, caseInsensitive: Bool = false) {
        regex = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    /// Whether the pattern compiled; a test holds every pattern to it.
    var compiled: Bool { regex != nil }

    func matches(in text: String) -> [Match] {
        guard let regex else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { result in
            guard let range = Range(result.range, in: text) else { return nil }
            let groups = (1..<max(1, result.numberOfRanges)).compactMap { index -> String? in
                Range(result.range(at: index), in: text).map { String(text[$0]) }
            }
            return Match(range: range, groups: groups)
        }
    }

    func firstMatch(in text: String) -> Match? {
        guard let regex,
              let result = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(result.range, in: text) else { return nil }
        let groups = (1..<max(1, result.numberOfRanges)).compactMap { index -> String? in
            Range(result.range(at: index), in: text).map { String(text[$0]) }
        }
        return Match(range: range, groups: groups)
    }

    func firstRange(in text: String) -> Range<String.Index>? { firstMatch(in: text)?.range }
}
