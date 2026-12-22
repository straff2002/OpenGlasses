import Foundation

/// A trip that is already a tour (Plan NZ P6): which tours an import may join and in what order,
/// which of a trip's conversations a tour already holds, how a second plan's days meet a tour's
/// stops, and taking one join back. Pure and deterministic; the screens and `TourDraftFlow` do the
/// saving.
///
/// **Which tours** (decision 12). Any tour the wearer made or imported, and never one that came
/// from a tour file somebody sent, signed (`TourPlan.provenance`) or not (`TourPlan.receivedOn`):
/// that one is the sender's. A trip can be one leg of a larger tour that never names its place, so
/// every such tour is listed, and a match only orders them:
/// 1. a tour an import made or joined for this trip: for its place (`TourImportRecord.destinations`)
///    or holding one of its conversations. The only kind suggested;
/// 2. a tour whose name or a stop's title names the place (a title word that is the place's name,
///    or starts with it and has at most `ExportSurvey.Rule.destinationEnding` letters more);
/// 3. a tour whose stops' dates overlap the trip's;
/// 4. the rest.
/// Within each, the newest first: the one saved last.
///
/// **Conversations already in.** A conversation is in a tour when the tour's record holds its
/// assistant and its own id (`ExportConversation.exportId`). One the export gives no id is never
/// taken for one already in.
///
/// **Stops** (decision 11). A tour with no stops takes the new plan's days. A tour with stops keeps
/// them unless the wearer picks otherwise: this plan's days instead, or this plan's days added to
/// the tour's stops. Added days go in date order when every stop on both sides has a date, else
/// after the last stop. Stops are never replaced or added without that pick, and nothing is
/// deleted: replaced stops' documents stay in the tour, and the replaced stops are kept in the join
/// so taking it back restores them.
enum TourJoin {

    // MARK: - Which tours

    /// Whether an import may join this tour.
    static func mayJoin(_ plan: TourPlan?) -> Bool {
        guard let plan else { return false }
        return plan.provenance == nil && plan.receivedOn == nil
    }

    /// Why a tour is where it is in the list, likeliest first.
    enum Match: Int, Comparable, Sendable {
        /// An import made or joined it for this trip: its place, or one of its conversations. The
        /// only kind suggested.
        case importedForPlace = 0
        case namesPlace
        case datesOverlap
        case other

        static func < (lhs: Match, rhs: Match) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// One tour a trip may join.
    struct Choice: Equatable, Identifiable {
        let personaId: String
        let name: String
        let plan: TourPlan
        let match: Match
        var id: String { personaId }
    }

    /// Every tour the trip may join, likeliest first. `personas` in the order they were saved, so
    /// the last is the newest. `destinationKey` is the trip's place (`ExportSurvey.Destination.key`);
    /// `tripDates` the first and last day its plan names; `holding` its conversations.
    static func choices(in personas: [Persona], destinationKey: String?, tripDates: ClosedRange<Date>?,
                        holding conversations: [TourImportRecord.Conversation] = [],
                        calendar: Calendar) -> [Choice] {
        let key = destinationKey.map(ExportSurvey.foldedName)?.trimmingCharacters(in: .whitespaces)
        let place = key.flatMap { $0.isEmpty ? nil : $0 }
        let listed = personas.enumerated().compactMap { index, persona -> (choice: Choice, age: Int)? in
            guard let plan = persona.tour, mayJoin(plan) else { return nil }
            let match: Match
            let record = plan.assistantImport
            if let place, record?.destinations.contains(place) == true {
                match = .importedForPlace
            } else if let record, conversations.contains(where: record.holds) {
                match = .importedForPlace
            } else if let place, ([persona.displayName] + plan.stops.map(\.title)).contains(where: { names($0, place: place) }) {
                match = .namesPlace
            } else if let tripDates, let tourDates = dates(of: plan, calendar: calendar),
                      overlap(tourDates, tripDates, calendar: calendar) {
                match = .datesOverlap
            } else {
                match = .other
            }
            return (Choice(personaId: persona.id, name: persona.displayName, plan: plan, match: match), index)
        }
        return listed.sorted { a, b in
            a.choice.match != b.choice.match ? a.choice.match < b.choice.match : a.age > b.age
        }.map(\.choice)
    }

    /// The tour to suggest: the first made or joined by an import for the trip's place.
    static func suggested(in choices: [Choice]) -> Choice? {
        choices.first { $0.match == .importedForPlace }
    }

    /// Whether a title or name names the place: its words, folded, hold the place's words, the
    /// last of them allowed a short ending ("Fenmarrowe" does; "Fenmarrowside", four letters more,
    /// does not).
    static func names(_ text: String, place key: String) -> Bool {
        let place = key.split(separator: " ").map(String.init)
        guard let last = place.last else { return false }
        let words = text.split { !($0.isLetter || $0.isNumber) }.map { ExportSurvey.foldedName(String($0)) }
        guard words.count >= place.count else { return false }
        return (0...(words.count - place.count)).contains { start in
            let part = Array(words[start..<(start + place.count)])
            let end = part[part.count - 1]
            return part.dropLast() == place.dropLast()
                && (end == last || (end.hasPrefix(last) && end.count - last.count <= ExportSurvey.Rule.destinationEnding))
        }
    }

    /// The first and last day a tour's dated stops name, or nil when none has a date.
    static func dates(of plan: TourPlan, calendar: Calendar) -> ClosedRange<Date>? {
        dates(plan.stops.compactMap(\.date), calendar: calendar)
    }

    static func dates(_ dates: [Date], calendar: Calendar) -> ClosedRange<Date>? {
        let days = dates.map { calendar.startOfDay(for: $0) }
        guard let first = days.min(), let last = days.max() else { return nil }
        return first...last
    }

    private static func overlap(_ a: ClosedRange<Date>, _ b: ClosedRange<Date>, calendar: Calendar) -> Bool {
        let a = calendar.startOfDay(for: a.lowerBound)...calendar.startOfDay(for: a.upperBound)
        let b = calendar.startOfDay(for: b.lowerBound)...calendar.startOfDay(for: b.upperBound)
        return a.overlaps(b)
    }

    // MARK: - Conversations already in

    /// The trip's conversations the tour does not hold yet, in the order given.
    static func newConversations(_ conversations: [ExportConversation], source: ExportArchiveReader.Kind,
                                 joining plan: TourPlan) -> [ExportConversation] {
        guard let record = plan.assistantImport else { return conversations }
        return conversations.filter { conversation in
            guard let reference = TourImportRecord.Conversation(conversation, from: source) else { return true }
            return !record.holds(reference)
        }
    }

    /// What a trip row of the survey says about the tours already here.
    enum RowStatus: Equatable {
        /// A tour holds some of the trip's conversations, or an import made it for the trip's place;
        /// joining it adds `conversations` more.
        case adds(personaId: String, name: String, conversations: Int)
        /// A tour already holds every one of them.
        case allIn(personaId: String, name: String)
    }

    /// The tour a survey row of these conversations belongs with, or nil: the one that holds the
    /// most of them (the newest on a tie), else the newest an import made or joined for the place.
    static func status(of conversations: [ExportConversation], source: ExportArchiveReader.Kind,
                       destinationKey: String?, tours personas: [Persona]) -> RowStatus? {
        guard !conversations.isEmpty else { return nil }
        let joinable = personas.filter { mayJoin($0.tour) }
        var best: (persona: Persona, held: Int)?
        for persona in joinable {
            guard let plan = persona.tour else { continue }
            let held = conversations.count - newConversations(conversations, source: source, joining: plan).count
            if held > 0, held >= (best?.held ?? 0) { best = (persona, held) }
        }
        if let best, let plan = best.persona.tour {
            let adding = newConversations(conversations, source: source, joining: plan).count
            return adding == 0 ? .allIn(personaId: best.persona.id, name: best.persona.displayName)
                : .adds(personaId: best.persona.id, name: best.persona.displayName, conversations: adding)
        }
        guard let key = destinationKey.map(ExportSurvey.foldedName),
              let match = joinable.last(where: { $0.tour?.assistantImport?.destinations.contains(key) == true })
        else { return nil }
        return .adds(personaId: match.id, name: match.displayName, conversations: conversations.count)
    }

    // MARK: - Stops

    /// The wearer's pick when a tour that has stops is given a plan by day.
    enum StopChoice: String, CaseIterable, Identifiable, Sendable {
        /// The tour's stops stay; the plan is kept as a document. The default.
        case keep
        /// This plan's days instead; the tour's stops' documents stay in the tour.
        case replace
        /// This plan's days added to the tour's stops, for a leg of a longer trip.
        case add

        var id: String { rawValue }
    }

    /// Whether the wearer is asked: the tour has stops and the new plan has days.
    static func asksForChoice(tour plan: TourPlan, newDays: Int) -> Bool {
        !plan.stops.isEmpty && newDays > 0
    }

    /// Whether the new plan's days become stops: always for a tour with none, else as picked.
    static func usesNewDays(tour plan: TourPlan, newDays: Int, choice: StopChoice) -> Bool {
        guard newDays > 0 else { return false }
        return plan.stops.isEmpty || choice != .keep
    }

    /// The tour's stops after the pick. See the type's notes.
    static func stops(_ existing: [TourStop], adding new: [TourStop], choice: StopChoice) -> [TourStop] {
        guard !existing.isEmpty else { return new }
        switch choice {
        case .keep: return existing
        case .replace: return new.isEmpty ? existing : new
        case .add:
            let allDated = (existing + new).allSatisfy { $0.date != nil }
            guard allDated else { return existing + new }
            // Each new day goes before the first of the tour's own stops that is later, and after
            // the new days put in before it, so neither side's order changes.
            var result = existing
            var addedIds = Set<String>()
            var from = 0
            for stop in new {
                guard let date = stop.date else { continue }
                var index = from
                while index < result.count {
                    let other = result[index]
                    if !addedIds.contains(other.id), let otherDate = other.date, otherDate > date { break }
                    index += 1
                }
                result.insert(stop, at: index)
                addedIds.insert(stop.id)
                from = index + 1
            }
            return result
        }
    }

    // MARK: - Joining and taking back

    /// What one join adds, before its documents are saved: each document with an id of its own,
    /// and the new stops pointing at those ids (empty when the plan's days are not used).
    struct Addition: Equatable {
        var documents: [ProjectBundle.BundledDocument]
        var stops: [TourStop]
    }

    /// The tour once the addition's documents are saved under `newIds` (an addition's id to the id
    /// the store gave its copy; one with no entry was not saved and is left out).
    static func joined(_ plan: TourPlan, adding addition: Addition, newIds: [String: String], choice: StopChoice,
                       conversations: [TourImportRecord.Conversation], destinationKey: String?,
                       source: ExportArchiveReader.Kind, joinId: String, on date: Date) -> TourPlan {
        var joined = plan
        let added = addition.stops.map { stop -> TourStop in
            var moved = stop
            moved.documentIds = stop.documentIds.compactMap { newIds[$0] }
            return moved
        }
        let usesDays = !added.isEmpty && (plan.stops.isEmpty || choice != .keep)
        if usesDays {
            joined.stops = stops(plan.stops, adding: added, choice: plan.stops.isEmpty ? .add : choice)
            if plan.stops.isEmpty { joined.currentStopId = added.first?.id }
        }
        var record = plan.assistantImport ?? TourImportRecord()
        var newConversations: [TourImportRecord.Conversation] = []
        for conversation in conversations where !record.holds(conversation) && !newConversations.contains(conversation) {
            newConversations.append(conversation)
        }
        record.conversations += newConversations
        var newPlaces: [String] = []
        if let key = destinationKey.map(ExportSurvey.foldedName), !key.isEmpty, !record.destinations.contains(key) {
            newPlaces.append(key)
            record.destinations.append(key)
        }
        let savedIds = addition.documents.compactMap { $0.id.flatMap { newIds[$0] } }
        record.joins.append(TourImportRecord.Join(
            id: joinId, addedOn: date, assistant: source.rawValue, conversations: newConversations,
            destinations: newPlaces, documentIds: savedIds, stopIds: usesDays ? added.map(\.id) : [],
            replacedStops: usesDays && choice == .replace && !plan.stops.isEmpty ? plan.stops : nil))
        joined.assistantImport = record
        return joined
    }

    /// The tour without what one join added, and the documents to remove; nil for no such join.
    /// Its stops go, the stops it replaced come back first, and its conversations and places are no
    /// longer the tour's, so the same trip can be added again.
    static func removing(_ joinId: String, from plan: TourPlan) -> (plan: TourPlan, documentIds: [String])? {
        guard var record = plan.assistantImport, let join = record.joins.first(where: { $0.id == joinId }) else {
            return nil
        }
        var result = plan
        let removed = Set(join.stopIds)
        var stops = plan.stops.filter { !removed.contains($0.id) }
        if let replaced = join.replacedStops {
            let here = Set(stops.map(\.id))
            stops = replaced.filter { !here.contains($0.id) } + stops
        }
        result.stops = stops
        for documentId in join.documentIds { result.detachEverywhere(documentId: documentId) }
        if let current = plan.currentStopId, removed.contains(current) {
            result.currentStopId = result.stops.first?.id
        }
        record.joins.removeAll { $0.id == joinId }
        record.conversations.removeAll { join.conversations.contains($0) }
        record.destinations.removeAll { join.destinations.contains($0) }
        result.assistantImport = record == TourImportRecord() ? nil : record
        return (result, join.documentIds)
    }
}
