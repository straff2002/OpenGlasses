import Foundation

/// How the survey turns conversations that read like a trip into one suggestion per trip: the
/// place each is about, and which of them belong together. The rules are stated in
/// `ExportSurvey`'s notes; everything here is pure and deterministic.
extension ExportSurvey {

    // MARK: - One conversation, read for a trip

    /// What one conversation says about a trip, once it has passed the first gate (somewhere to
    /// stay, a way of getting there, and day markers or places).
    struct TripReading {
        let conversation: ExportConversation
        /// Distinct day markers, 0 below `Rule.dayHeadings`.
        let days: Int
        /// Every distinct place-like name, whatever their number.
        let places: Set<String>
        /// The travel word groups seen.
        let travel: Set<String>
        let names: NameCounts
        let date: Date?
        /// The time the conversation spans, or nil when the export dates nothing in it.
        let span: ClosedRange<Date>?
    }

    /// The trips in these conversations, each with its timing class (0 upcoming, 1 recent, 2 old),
    /// in no stated order.
    static func trips(in conversations: [ExportConversation], now: Date,
                      calendar: Calendar) -> [(suggestion: Suggestion, timing: Int)] {
        let readings = conversations.compactMap { tripReading($0, calendar: calendar) }
        var names = NameCounts()
        for reading in readings { names.add(reading.names) }

        var alone: [TripReading] = []
        var byPlace: [String: (destination: Destination, readings: [TripReading])] = [:]
        for reading in readings {
            let destination = names.destination(of: reading.conversation.title)
            guard reading.days > 0 || destination != nil || hasTripWord(reading.conversation.title) else { continue }
            if let destination {
                byPlace[destination.key, default: (destination, [])].readings.append(reading)
            } else {
                alone.append(reading)
            }
        }

        var trips = alone.map { trip([$0], named: nil, now: now, calendar: calendar) }
        for (destination, readings) in byPlace.values {
            for members in nearInTime(readings) {
                trips.append(trip(members, named: destination, now: now, calendar: calendar))
            }
        }
        return trips
    }

    /// The first gate. Nil when the conversation is no trip whatever its title says.
    static func tripReading(_ conversation: ExportConversation, calendar: Calendar) -> TripReading? {
        let replies = conversation.turns.filter { $0.role == .assistant }.map(\.text)
        let everything = conversation.turns.map(\.text)

        var markers = Set<String>()
        var places = Set<String>()
        for reply in replies {
            for line in reply.split(whereSeparator: \.isNewline) {
                guard let heading = Heading(String(line)) else { continue }
                markers.insert(heading.marker)
                if let place = heading.place { places.insert(place) }
            }
        }
        for text in everything { places.formUnion(placeNames(in: text)) }
        let travel = travelWords(in: everything)
        guard stayMentions(in: everything) >= Rule.stayMentions,
              travel.intersection(Words.gettingThereGroups).count >= Rule.gettingThere else { return nil }
        let days = markers.count >= Rule.dayHeadings ? markers.count : 0
        guard days > 0 || places.count >= Rule.places else { return nil }

        var names = NameCounts()
        for text in everything { names.add(namesIn: text) }
        let start = conversation.created ?? conversation.turns.compactMap(\.time).min() ?? conversation.lastActivity
        let span = start.flatMap { start in conversation.lastActivity.map { start...max(start, $0) } }
        return TripReading(conversation: conversation, days: days, places: places, travel: travel, names: names,
                           date: tripDate(conversation, calendar: calendar) ?? conversation.lastActivity, span: span)
    }

    /// Whether a title has a word that says it is about a trip (`Words.trip`).
    static func hasTripWord(_ title: String) -> Bool {
        Patterns.tripWord.firstMatch(in: title) != nil
    }

    // MARK: - Trips to one place

    /// Trips to one place, split wherever more than `Rule.sameTripDays` pass between one
    /// conversation's last activity and the next one's start. A conversation with no date at all
    /// is a trip of its own.
    private static func nearInTime(_ readings: [TripReading]) -> [[TripReading]] {
        var groups = readings.filter { $0.span == nil }.map { [$0] }
        var current: [TripReading] = []
        var latest: Date?
        var dated: [(reading: TripReading, span: ClosedRange<Date>)] = []
        for reading in readings {
            if let span = reading.span { dated.append((reading, span)) }
        }
        dated.sort { a, b in
            if a.span.lowerBound != b.span.lowerBound { return a.span.lowerBound < b.span.lowerBound }
            return a.reading.conversation.id < b.reading.conversation.id
        }
        for (reading, span) in dated {
            if let end = latest, span.lowerBound.timeIntervalSince(end) > Double(Rule.sameTripDays) * 86_400 {
                groups.append(current)
                current = []
            }
            current.append(reading)
            latest = max(latest ?? span.upperBound, span.upperBound)
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    /// One suggestion from one conversation, or from several about one trip.
    private static func trip(_ readings: [TripReading], named destination: Destination?, now: Date,
                             calendar: Calendar) -> (suggestion: Suggestion, timing: Int) {
        // Ranked by the trip's rule, as its tour is, so the row and the tour open on one plan.
        let ordered = TourDraftBuilder.bestPlanFirst(readings.map(\.conversation), calendar: calendar, byDay: true)
        let days = readings.first { $0.conversation.id == ordered.first?.id }?.days ?? 0
        let places = readings.reduce(into: Set<String>()) { $0.formUnion($1.places) }.count
        let placeCount = places >= Rule.places ? places : 0
        let travelCount = readings.reduce(into: Set<String>()) { $0.formUnion($1.travel) }.count
        let long = isLong(ordered)

        // The soonest date still to come, else the latest.
        let today = calendar.startOfDay(for: now)
        let dates = readings.compactMap(\.date)
        let date = dates.filter { $0 >= today }.min() ?? dates.max()
        let timing: Int
        if let date, date >= today {
            timing = 0
        } else if let date, date >= now.addingTimeInterval(-Double(Rule.recentDays) * 86_400) {
            timing = 1
        } else {
            timing = 2
        }

        var signals: [Signal] = []
        if days > 0 { signals.append(.dayHeadings(days)) }
        if placeCount > 0 { signals.append(.places(placeCount)) }
        if travelCount > 0 { signals.append(.travelWords(travelCount)) }
        if long { signals.append(.long) }
        if timing == 0 { signals.append(.upcoming) }
        if timing == 1 { signals.append(.recent) }
        let score = 3 * min(days, 10) + 2 * min(placeCount, 10) + 2 * min(travelCount, 8) + (long ? 3 : 0)
        let title = ordered.count > 1 ? destination?.name : ordered.first?.title
        return (Suggestion(kind: .trip, conversationIDs: ordered.map(\.id), title: title ?? "",
                           date: date, signals: signals, score: score, destinationKey: destination?.key), timing)
    }

    // MARK: - Names and destinations

    struct Destination: Equatable {
        /// Case and accents folded, for comparing.
        let key: String
        /// As the conversations write it most often.
        let name: String
    }

    /// How often each place-like name after a place preposition was written: its single words, and
    /// its runs of two or three words, so "New Zealand" can be told from "Zealand".
    struct NameCounts {
        private var words: [String: Int] = [:]
        private var wholes: [[String]: Int] = [:]
        /// Every spelling of a word or a run, for `Destination.name`.
        private var written: [String: [String: Int]] = [:]

        mutating func add(namesIn text: String) {
            for match in Patterns.placeAfterPreposition.matches(in: text) {
                guard let name = match.groups.first else { continue }
                for run in Self.runs(name) { add(run) }
            }
        }

        mutating func add(_ other: NameCounts) {
            words.merge(other.words, uniquingKeysWith: +)
            wholes.merge(other.wholes, uniquingKeysWith: +)
            written.merge(other.written) { $0.merging($1, uniquingKeysWith: +) }
        }

        private mutating func add(_ run: [(key: String, written: String)]) {
            for length in 1...max(1, run.count) where length <= run.count {
                for start in 0...(run.count - length) {
                    let part = run[start..<(start + length)]
                    guard part.contains(where: { Self.canBeDestination($0.key) }) else { continue }
                    let keys = part.map(\.key)
                    if length == 1 { words[keys[0], default: 0] += 1 } else { wholes[keys, default: 0] += 1 }
                    written[keys.joined(separator: " "), default: [:]][part.map(\.written).joined(separator: " "),
                                                                       default: 0] += 1
                }
            }
        }

        /// The place a title names, or nil. See `ExportSurvey`'s notes, "Destination".
        func destination(of title: String) -> Destination? {
            let tokens = Self.tokens(title)
            let capitalised = tokens.flatMap { token in
                [token] + (token.contains("-") ? token.split(separator: "-").map(String.init) : [])
            }.filter { $0.first?.isUppercase == true }.map(ExportSurvey.foldedName)

            let named = words.filter { word, count in
                count >= Rule.destinationMentions && capitalised.contains { Self.titleWord($0, names: word) }
            }
            guard let word = named.min(by: { a, b in a.value == b.value ? a.key < b.key : a.value > b.value })
            else { return nil }

            // The whole name, when the word is mostly written inside it and the title says it whole.
            let folded = tokens.map(ExportSurvey.foldedName)
            let whole = wholes.filter { keys, count in
                keys.contains(word.key) && 2 * count > word.value && Self.title(folded, names: keys)
            }.min { a, b in
                if a.key.count != b.key.count { return a.key.count > b.key.count }
                return a.value == b.value ? a.key.lexicographicallyPrecedes(b.key) : a.value > b.value
            }
            let key = whole?.key.joined(separator: " ") ?? word.key
            let spelling = written[key]?.min { a, b in a.value == b.value ? a.key < b.key : a.value > b.value }
            return Destination(key: key, name: spelling?.key ?? key)
        }

        /// Long enough to be a place's name, and not a word that only describes one ("North").
        private static func canBeDestination(_ key: String) -> Bool {
            key.count >= Rule.destinationLetters && !Words.describesPlaces.contains(key)
        }

        /// A title's word names a place when it is the place's name, or starts with it and has at
        /// most `Rule.destinationEnding` letters more.
        private static func titleWord(_ word: String, names place: String) -> Bool {
            word == place || (word.hasPrefix(place) && word.count - place.count <= Rule.destinationEnding)
        }

        private static func title(_ words: [String], names keys: [String]) -> Bool {
            guard let last = keys.last, words.count >= keys.count else { return false }
            return (0...(words.count - keys.count)).contains { start in
                let part = Array(words[start..<(start + keys.count)])
                return part.dropLast() == keys.dropLast() && titleWord(part[part.count - 1], names: last)
            }
        }

        /// A name's words, broken where one is no part of a place's name (`Words.notPlaces`, a
        /// hotel, an airport, "trip") and after a possessive.
        private static func runs(_ name: String) -> [[(key: String, written: String)]] {
            var runs: [[(key: String, written: String)]] = [[]]
            for word in name.split(separator: " ").map(String.init) {
                let plain = withoutPossessive(word)
                let key = ExportSurvey.foldedName(plain)
                if key.isEmpty || Words.notPlaces.contains(key) || Words.notInAPlaceName.contains(key) {
                    runs.append([])
                    continue
                }
                runs[runs.count - 1].append((key, plain))
                if plain != word { runs.append([]) }
            }
            return runs.filter { !$0.isEmpty }
        }

        private static func tokens(_ title: String) -> [String] {
            title.split { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "'" || $0 == "’") }
                .map { withoutPossessive(String($0)).trimmingCharacters(in: CharacterSet(charactersIn: "-'’")) }
                .filter { !$0.isEmpty }
        }

        private static func withoutPossessive(_ word: String) -> String {
            for ending in ["'s", "’s", "'", "’"] where word.hasSuffix(ending) {
                return String(word.dropLast(ending.count))
            }
            return word
        }
    }

    static func foldedName(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
