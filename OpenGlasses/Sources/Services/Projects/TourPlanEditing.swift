import Foundation

/// The edits the tour setup screens make (Plan NV P1), kept pure so each one is tested without a
/// screen. Every edit leaves the tour valid: a current stop that exists, or none when there are no
/// stops.
extension TourPlan {

    /// The title a new stop gets before the person names it, "Stop 3".
    static func defaultStopTitle(position: Int) -> String {
        String(localized: "Stop \(position)", comment: "Tour setup: the name a new stop gets until it is renamed. The number is its position.")
    }

    /// Adds a stop at the end and returns its id. The first stop added becomes the current one.
    @discardableResult
    mutating func addStop(title: String? = nil, date: Date? = nil) -> String {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let stop = TourStop(title: trimmed.isEmpty ? Self.defaultStopTitle(position: stops.count + 1) : trimmed,
                            date: date)
        stops.append(stop)
        if currentStopId == nil || !stops.contains(where: { $0.id == currentStopId }) {
            currentStopId = stops.first?.id
        }
        return stop.id
    }

    /// Removes a stop. When it was the current one, the stop that takes its place becomes current
    /// (the next, else the previous); with none left there is no current stop.
    mutating func removeStop(id: String) {
        guard let index = stops.firstIndex(where: { $0.id == id }) else { return }
        let wasCurrent = currentStop?.id == id
        stops.remove(at: index)
        if wasCurrent {
            currentStopId = stops.indices.contains(index) ? stops[index].id : stops.last?.id
        }
    }

    /// Renames a stop. A blank name is refused and the old one kept.
    mutating func renameStop(id: String, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = stops.firstIndex(where: { $0.id == id }) else { return }
        stops[index].title = trimmed
    }

    mutating func setDate(_ date: Date?, forStop id: String) {
        guard let index = stops.firstIndex(where: { $0.id == id }) else { return }
        stops[index].date = date
    }

    /// Makes a stop the current one. An id no stop has changes nothing.
    mutating func setCurrent(id: String) {
        guard stops.contains(where: { $0.id == id }) else { return }
        currentStopId = id
    }

    /// Puts a document in a stop. Attaching it twice leaves it once.
    mutating func attach(documentId: String, toStop id: String) {
        guard let index = stops.firstIndex(where: { $0.id == id }),
              !stops[index].documentIds.contains(documentId) else { return }
        stops[index].documentIds.append(documentId)
    }

    /// Takes a document out of one stop. It stays in the project and in any other stop.
    mutating func detach(documentId: String, fromStop id: String) {
        guard let index = stops.firstIndex(where: { $0.id == id }) else { return }
        stops[index].documentIds.removeAll { $0 == documentId }
    }

    /// Whether a document is in no stop, which makes it the whole trip's.
    func isForWholeTrip(documentId: String) -> Bool {
        !stops.contains { $0.documentIds.contains(documentId) }
    }

    /// Takes a document out of every stop, as when it is deleted from the project.
    mutating func detachEverywhere(documentId: String) {
        for index in stops.indices { stops[index].documentIds.removeAll { $0 == documentId } }
    }

    /// The tour with its current stop moved by `delta` places, held at the first and last stop
    /// (it never wraps: "next" on the last stop is still the last stop).
    func stepped(by delta: Int) -> TourPlan {
        guard let current = currentStop, let index = stops.firstIndex(where: { $0.id == current.id }) else { return self }
        let target = min(max(index + delta, 0), stops.count - 1)
        var copy = self
        copy.currentStopId = stops[target].id
        return copy
    }

    /// Notes that the current stop was just chosen by hand, so today's planned date leaves it be.
    mutating func markHandMoved(on day: Date = Date()) { handMovedOn = day }

    /// The tour with the stop planned for `today` made current, unless the person already moved the
    /// current stop by hand today, or no stop is planned for today (Plan NV P2). With several stops
    /// planned for the same day the first of them is chosen.
    func applyingToday(_ today: Date, calendar: Calendar = .current) -> TourPlan {
        if let moved = handMovedOn, calendar.isDate(moved, inSameDayAs: today) { return self }
        guard let planned = stops.first(where: { $0.date.map { calendar.isDate($0, inSameDayAs: today) } ?? false }),
              planned.id != currentStop?.id else { return self }
        var copy = self
        copy.currentStopId = planned.id
        return copy
    }

    /// The stop a spoken name or number means, or nil when none fits. Tried in turn: the whole
    /// title, ignoring case and accents; a title that contains the words (or that they contain);
    /// a title that has every meaningful word; then a number, "2", "stop two" or "day 2", as the
    /// stop's position.
    func stopMatching(_ spoken: String) -> TourStop? {
        func fold(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        }
        let query = fold(spoken)
        guard !query.isEmpty else { return nil }
        if let exact = stops.first(where: { fold($0.title) == query }) { return exact }
        let contained = stops.filter { stop in
            let title = fold(stop.title)
            return !title.isEmpty && (title.contains(query) || query.contains(title))
        }
        if contained.count == 1 { return contained[0] }
        // Every meaningful word spoken is in the title ("the Pantheon" for "Day 3, Pantheon").
        let filler: Set<String> = ["the", "a", "an", "to", "go", "at", "stop", "next", "please"]
        let spokenWords = query.split(separator: " ").map(String.init).filter { !filler.contains($0) }
        if !spokenWords.isEmpty {
            let byWords = stops.filter { stop in
                let title = fold(stop.title)
                return spokenWords.allSatisfy { title.contains($0) }
            }
            if byWords.count == 1 { return byWords[0] }
        }
        let words: [String: Int] = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
                                    "seven": 7, "eight": 8, "nine": 9, "ten": 10,
                                    "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5]
        for token in query.split(separator: " ").reversed() {
            let number = Int(token) ?? words[String(token)]
            if let number, stops.indices.contains(number - 1) { return stops[number - 1] }
        }
        return contained.first
    }

    var canStepBack: Bool { (currentPosition ?? 1) > 1 }
    var canStepForward: Bool { (currentPosition ?? stops.count) < stops.count }
}

extension Persona {
    /// A new tour project: a persona that answers as the built-in Travel Guide, with one empty stop
    /// to start from (Plan NV P1). Its wake phrase is "hey" and its name, which the person can
    /// change in the persona editor. `modelId` is the model in use now, as an installed mode gets.
    static func makeTour(named name: String, modelId: String, id: String = UUID().uuidString) -> Persona {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? String(localized: "My tour", comment: "Tour setup: the name a new tour gets when none is typed.") : trimmed
        var persona = Persona(id: id, name: title, wakePhrase: "hey " + title.lowercased(),
                              alternativeWakePhrases: [], modelId: modelId,
                              presetId: "preset-travel-guide", enabled: true)
        persona.icon = "map"
        var plan = TourPlan()
        plan.addStop()
        persona.tour = plan
        return persona
    }
}

extension TourStop {
    /// The same stop with one document id swapped for another, in the same place.
    func replacingDocument(_ old: String, with new: String) -> TourStop {
        var swapped = self
        swapped.documentIds = documentIds.map { $0 == old ? new : $0 }
        return swapped
    }
}

extension TourPlan {
    /// The same tour with one document id swapped for another in every stop that held it, as when a
    /// document is replaced or its text edited. Order within a stop is kept.
    func replacingDocument(_ old: String, with new: String) -> TourPlan {
        var copy = self
        copy.stops = stops.map { $0.replacingDocument(old, with: new) }
        for index in copy.bookings.indices where copy.bookings[index].documentId == old {
            copy.bookings[index].documentId = new
        }
        // It is the same document with new text, so it keeps the id other phones know it by, and
        // stays left out of the file if it was (Plan OG).
        if var share {
            if let shared = share.documentIds.removeValue(forKey: old) { share.documentIds[new] = shared }
            share.leftOut = share.leftOut.map { $0 == old ? new : $0 }
            copy.share = share
        }
        // An import that joined the tour still counts it as its own, so taking that import back
        // takes the new copy too, and the stops it would bring back hold it (Plan NZ P6).
        copy.assistantImport = assistantImport?.replacingDocument(old, with: new)
        return copy
    }
}
