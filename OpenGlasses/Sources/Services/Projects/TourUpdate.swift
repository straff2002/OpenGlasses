import Foundation

/// A tour that came back, set beside the copy already here (Plan OG P2). Pure: it works out what
/// would change, for the review to list, and the plan to save. Nothing is written here.
///
/// Per stop and per document: changed only by them, take theirs. Changed only here, keep mine.
/// Changed by both, keep mine and add theirs beside it. Removed by them and not changed here, remove
/// it. Removed here, leave it removed.
///
/// **Always the receiver's own:** the tour's name and settings, its conversations, the stop they are
/// at, and documents and bookings they added themselves (`TourBookingMerge`).
struct TourUpdate: Equatable {

    enum Mode: Equatable {
        case keepingMine
        /// Their copy wherever the two differ. Documents this phone added are still kept.
        case replacingMine
    }

    /// One line of the review's list.
    struct Change: Equatable {
        enum Kind: Equatable {
            case newStop, changedStop, removedStop, newOrder
            /// The language spoken on the tour. `name` is its locale, or empty for none.
            case newLanguage
            case newDocument, changedDocument, removedDocument
            /// Changed on both phones: mine stays and theirs is added.
            case bothStops, bothDocuments
            case newBooking, changedBooking, removedBooking
            /// Changed on both phones: mine stays, and `detail` says what theirs is.
            case bothBookings
        }
        let kind: Kind
        let name: String
        /// For a booking, what is different.
        var detail: String? = nil
    }

    /// A document to save before the plan is switched. Until it is, `plan` names it by `token`.
    struct Incoming: Equatable {
        let token: String
        let document: ReceivedTour.Document
    }

    let changes: [Change]
    /// Whether the copy here has changes of its own, so replacing it would lose something.
    let editedHere: Bool
    let incoming: [Incoming]
    /// This phone's documents to forget once the plan is switched.
    let outgoing: [String]
    /// Bookings in this phone's calendar that the update changes or removes.
    let changedEvents: [TourBooking]
    let removedEvents: [TourBooking]
    private let plan: TourPlan

    /// The plan to save, once every incoming document has an id here.
    func plan(savedAs ids: [String: String]) -> TourPlan {
        var saved = plan.remapping { ids[$0] ?? $0 }
        guard var share = saved.share else { return saved }
        share.documentIds = Dictionary(share.documentIds.map { (ids[$0.key] ?? $0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        share.known = share.known?.map { version in
            var copy = version
            copy.documents = version.documents.map { document in
                var moved = document
                moved.localId = document.localId.map { ids[$0] ?? $0 }
                return moved
            }
            return copy
        }
        saved.share = share
        return saved
    }

    // MARK: - How the file stands to the copy here

    enum Standing: Equatable {
        /// Nothing in the file that isn't here.
        case same
        /// The copy here was made from this file, or from something later than it.
        case newerHere
        case update(TourUpdate)
    }

    /// `documents` is every document the tour holds here.
    static func standing(of tour: ReceivedTour, against plan: TourPlan, documents: [TourSending.Source],
                         timeZone: TimeZone = .current) -> Standing {
        guard let identity = tour.identity, let share = plan.share, share.tourId == identity.tourId else { return .same }
        if identity.version == share.version {
            let edited = share.known?.last.map {
                isEdited(plan, documents: documents, since: $0, timeZone: timeZone)
            } ?? false
            return edited ? .newerHere : .same
        }
        // A version is its contents, so a tour put back as it was has an old version and a new revision.
        if identity.revision <= share.revision, share.knows(identity.version) { return .newerHere }
        // Older than this one, and from nothing this phone remembers.
        if identity.revision < share.revision, !(identity.basedOn.map(share.knows) ?? false) { return .newerHere }
        let update = make(from: tour, onto: plan, documents: documents, mode: .keepingMine, timeZone: timeZone)
        return update.changes.isEmpty ? .same : .update(update)
    }

    /// Whether a shared stop or document was changed here since `version`. A document this phone
    /// added isn't such a change: no update touches it.
    static func isEdited(_ plan: TourPlan, documents: [TourSending.Source], since version: TourVersion,
                         timeZone: TimeZone = .current) -> Bool {
        let mine = Mine(plan: plan, documents: documents, timeZone: timeZone)
        for document in version.documents {
            guard let source = mine.shared[document.id], mine.isUnchanged(source, since: document) else { return true }
        }
        for known in version.bookings ?? [] {
            guard let booking = plan.bookings.first(where: { $0.id == known.id }),
                  TourFile.Booking(booking).fingerprint == known.fingerprint else { return true }
        }
        guard plan.stops.map(\.id) == version.stops.map(\.id),
              TourFileCodec.language(plan.spokenLanguage) == version.spokenLanguage else { return true }
        return plan.stops.contains { stop in
            version.stop(stop.id).map { !mine.isUnchanged(stop, since: $0, in: version) } ?? true
        }
    }

    // MARK: - The copy here

    /// This phone's copy, under the ids other phones know.
    private struct Mine {
        let plan: TourPlan
        let timeZone: TimeZone
        /// This phone's document ids to the shared ones, for documents that are still here.
        let sharedIds: [String: String]
        let shared: [String: TourSending.Source]

        init(plan: TourPlan, documents: [TourSending.Source], timeZone: TimeZone) {
            self.plan = plan
            self.timeZone = timeZone
            let here = Set(documents.map(\.id))
            sharedIds = (plan.share?.documentIds ?? [:]).filter { here.contains($0.key) }
            var shared: [String: TourSending.Source] = [:]
            for document in documents {
                if let id = sharedIds[document.id] { shared[id] = document }
            }
            self.shared = shared
        }

        func title(_ stop: TourStop) -> String { TourText.oneLine(stop.title, limit: TourFile.Limit.titleCharacters) }
        func day(_ stop: TourStop) -> String? { plan.day(of: stop, timeZone: timeZone) }
        func place(_ stop: TourStop) -> TourPlace? { stop.place.flatMap { TourFileCodec.isPlace($0) ? $0 : nil } }
        func language(_ stop: TourStop) -> String? { TourFileCodec.language(stop.spokenLanguage) }

        func isUnchanged(_ source: TourSending.Source, since document: TourVersion.Document) -> Bool {
            document.localId == source.id
                || document.fingerprint == TourVersion.fingerprint(name: source.name, text: source.text)
        }

        func isUnchanged(_ stop: TourStop, since known: TourVersion.Stop, in version: TourVersion) -> Bool {
            // Only documents that version had: one shared since, or left out of it, isn't in it.
            let documents = Set(stop.documentIds.compactMap { sharedIds[$0] }.filter { version.document($0) != nil })
            return title(stop) == known.title && day(stop) == known.date && place(stop) == known.place
                && language(stop) == known.spokenLanguage
                && documents == Set(known.documents)
        }
    }

    // MARK: - The merge

    /// What `tour` does to `plan`. The version both started from decides who changed what. When the
    /// file says it came from one this phone never saw, nothing is removed: a later one is read
    /// against the last version here, and any other keeps both wherever the two differ.
    static func make(from tour: ReceivedTour, onto plan: TourPlan, documents: [TourSending.Source], mode: Mode,
                     timeZone: TimeZone = .current) -> TourUpdate {
        let share = plan.share ?? TourShare(tourId: "", revision: 0, version: "", basedOn: nil, documentIds: [:])
        let known = share.known ?? []
        let replacing = mode == .replacingMine
        let common = tour.identity?.basedOn.flatMap { id in known.last { $0.version == id } }
        let isLater = (tour.identity?.revision ?? 0) > share.revision
        let base = common ?? (isLater ? known.last : nil)
        let mayRemove = common != nil
        let mine = Mine(plan: plan, documents: documents, timeZone: timeZone)

        var stopChanges: [Change] = []
        var documentChanges: [Change] = []

        // Documents: what each shared id becomes here.
        var incoming: [Incoming] = []
        var outgoing: [String] = []
        /// Shared id to this phone's copy of it, or the token of one to be saved.
        var resolved: [String: String] = [:]
        /// Shared id to the token of theirs, where both were changed.
        var besides: [String: String] = [:]
        /// Documents that end up with exactly the text in the file.
        var asTheirs: Set<String> = []
        let theirs = Set(tour.documents.map(\.id))

        func wasHere(document id: String) -> Bool {
            base?.document(id) != nil || known.last?.document(id) != nil
        }
        func take(_ document: ReceivedTour.Document) -> String {
            let token = "incoming:" + document.id
            incoming.append(Incoming(token: token, document: document))
            return token
        }

        for document in tour.documents {
            let print = TourVersion.fingerprint(name: document.name, text: document.text)
            let before = base?.document(document.id)
            guard let source = mine.shared[document.id] else {
                // It was here and isn't now: this phone removed it, so it stays removed.
                if !replacing, wasHere(document: document.id) { continue }
                resolved[document.id] = take(document)
                asTheirs.insert(document.id)
                documentChanges.append(Change(kind: .newDocument, name: document.name))
                continue
            }
            if print == TourVersion.fingerprint(name: source.name, text: source.text) {
                resolved[document.id] = source.id
                asTheirs.insert(document.id)
            } else if !replacing, let before, before.fingerprint == print {
                resolved[document.id] = source.id
                if mine.isUnchanged(source, since: before) { asTheirs.insert(document.id) }
            } else if replacing || before.map({ mine.isUnchanged(source, since: $0) }) ?? false {
                resolved[document.id] = take(document)
                outgoing.append(source.id)
                asTheirs.insert(document.id)
                documentChanges.append(Change(kind: .changedDocument, name: document.name))
            } else {
                resolved[document.id] = source.id
                besides[document.id] = take(document.renamed(Self.fromTheUpdate(document.name)))
                documentChanges.append(Change(kind: .bothDocuments, name: source.name))
            }
        }
        for source in documents {
            guard let id = mine.sharedIds[source.id], !theirs.contains(id) else { continue }
            let leftOut = share.leftOut.contains(source.id)
            let removedByThem = mayRemove && (base?.document(id)).map { mine.isUnchanged(source, since: $0) } ?? false
            if removedByThem || (replacing && !leftOut) {
                outgoing.append(source.id)
                documentChanges.append(Change(kind: .removedDocument, name: source.name))
            } else {
                resolved[id] = source.id
            }
        }
        let gone = Set(outgoing)

        // Stops.
        var stops: [String: TourStop] = [:]
        var copies: [String: TourStop] = [:]
        /// Stops whose day here is the day in the file, with the date as stored here.
        var storedDates: [String: Date] = [:]

        func theirDocuments(_ stop: ReceivedTour.Stop) -> [String] {
            stop.documentIds.flatMap { [resolved[$0], besides[$0]].compactMap { $0 } }
        }
        func asReceived(_ stop: ReceivedTour.Stop) -> TourStop {
            TourStop(id: stop.id, title: stop.title, date: stop.date, place: stop.place, documentIds: theirDocuments(stop),
                     spokenLanguage: stop.spokenLanguage)
        }

        for stop in tour.stops {
            let before = base?.stop(stop.id)
            guard let current = plan.stops.first(where: { $0.id == stop.id }) else {
                if !replacing, before != nil || known.last?.stop(stop.id) != nil { continue }
                stops[stop.id] = asReceived(stop)
                stopChanges.append(Change(kind: .newStop, name: stop.title))
                continue
            }
            var merged = current
            var conflict = false
            let day = stop.date.map { TourDay.string(from: $0, timeZone: tour.timeZone) }
            /// Whether to take theirs for one thing a stop says.
            func takesTheirs<Value: Equatable>(_ ours: Value, _ theirs: Value, _ before: Value?) -> Bool {
                if ours == theirs || (!replacing && before == theirs) { return false }
                if replacing || before == ours { return true }
                conflict = true
                return false
            }
            if takesTheirs(mine.title(current), stop.title, before?.title) { merged.title = stop.title }
            // Optionals inside: "no date" is something a stop can say, and nil is "not known before".
            if takesTheirs(mine.day(current), day, before.map(\.date)) { merged.date = stop.date }
            if takesTheirs(mine.place(current), stop.place, before.map(\.place)) { merged.place = stop.place }
            if takesTheirs(mine.language(current), stop.spokenLanguage, before.map(\.spokenLanguage)) {
                merged.spokenLanguage = stop.spokenLanguage
            }
            if day == (merged.date == current.date ? mine.day(current) : day), let date = merged.date { storedDates[stop.id] = date }

            // Documents in the stop: theirs to add and take out, and this phone's.
            var inStop: [String] = []
            var movedOut = false
            var heldHere: Set<String> = []
            for local in current.documentIds {
                guard let id = mine.sharedIds[local] else { inStop.append(local); continue }
                heldHere.insert(id)
                let theyHoldIt = stop.documentIds.contains(id)
                let theyTookItOut = theirs.contains(id) && !theyHoldIt
                    && (replacing || (mayRemove && before?.documents.contains(id) == true))
                if theyTookItOut { movedOut = true; continue }
                guard let here = resolved[id] else { continue }
                inStop.append(here)
                if theyHoldIt, let beside = besides[id] { inStop.append(beside) }
            }
            var movedIn = false
            for id in stop.documentIds where !heldHere.contains(id) {
                // In the stop before and not now: taken out here, so it stays out.
                if !replacing, (before ?? known.last?.stop(stop.id))?.documents.contains(id) == true { continue }
                guard let here = resolved[id] else { continue }
                inStop.append(here)
                if let beside = besides[id] { inStop.append(beside) }
                if mine.shared[id] != nil { movedIn = true }
            }
            merged.documentIds = inStop
            stops[stop.id] = merged
            if merged.title != current.title || merged.date != current.date || merged.place != current.place
                || merged.spokenLanguage != current.spokenLanguage || movedIn || movedOut {
                stopChanges.append(Change(kind: .changedStop, name: merged.title))
            }
            if conflict {
                var copy = asReceived(stop)
                // The same each time it is worked out, so a review can be checked before it is saved.
                copy.id = String(TourFile.digest(Data((stop.id + (tour.identity?.version ?? "")).utf8)).prefix(32))
                copy.title = Self.fromTheUpdate(stop.title)
                copies[stop.id] = copy
                stopChanges.append(Change(kind: .bothStops, name: merged.title))
            }
        }
        for stop in plan.stops where !tour.stops.contains(where: { $0.id == stop.id }) {
            let holdsOwn = stop.documentIds.contains { mine.sharedIds[$0] == nil }
            let removedByThem = mayRemove && !holdsOwn
                && (base?.stop(stop.id)).map { mine.isUnchanged(stop, since: $0, in: base!) } ?? false
            if replacing || removedByThem {
                stopChanges.append(Change(kind: .removedStop, name: stop.title))
            } else {
                var kept = stop
                // A shared one may have new text; one that was removed is gone from the stop too.
                kept.documentIds = stop.documentIds.compactMap { local in
                    guard let id = mine.sharedIds[local] else { return local }
                    return resolved[id]
                }
                stops[stop.id] = kept
            }
        }

        // Order: theirs when they moved stops and this phone didn't.
        let myOrder = plan.stops.map(\.id), theirOrder = tour.stops.map(\.id)
        let first: [String], second: [String]
        if replacing || (base.map { !Self.reordered(myOrder, from: $0) && Self.reordered(theirOrder, from: $0) } ?? false) {
            (first, second) = (theirOrder, myOrder)
        } else {
            (first, second) = (myOrder, theirOrder)
        }
        let order = Self.joined(first.filter { stops[$0] != nil }, second.filter { stops[$0] != nil })
        let stayed = myOrder.filter { stops[$0] != nil }
        if order.filter(Set(stayed).contains) != stayed { stopChanges.append(Change(kind: .newOrder, name: "")) }

        var result = plan
        result.stops = order.flatMap { id in [stops[id], copies[id]].compactMap { $0 } }
        result.currentStopId = Self.currentStop(of: plan, among: Set(result.stops.map(\.id))) ?? result.stops.first?.id
        let myPlanned = plan.plannedOn.map { TourDay.string(from: $0, timeZone: timeZone) }
        if replacing || (base.map { $0.plannedOn == myPlanned } ?? (plan.plannedOn == nil)) { result.plannedOn = tour.plannedOn }
        // The tour's language: theirs when it changed there and not here. Changed on both, mine stays.
        let myLanguage = TourFileCodec.language(plan.spokenLanguage)
        if myLanguage != tour.spokenLanguage,
           replacing || (base.map { $0.spokenLanguage == myLanguage && $0.spokenLanguage != tour.spokenLanguage } ?? (myLanguage == nil)) {
            result.spokenLanguage = tour.spokenLanguage
            stopChanges.append(Change(kind: .newLanguage, name: tour.spokenLanguage ?? ""))
        }

        // Bookings. One that named a replaced document names what took its place.
        let merge = TourBookingMerge(
            theirs: tour.bookings, mine: plan.bookings,
            versions: .init(base: base, known: known, mayRemove: mayRemove, replacing: replacing,
                            leftOut: Set(share.leftOutBookings ?? [])),
            document: { resolved[$0] })
        result.bookings = merge.bookings.map { booking in
            guard let local = booking.documentId, gone.contains(local) else { return booking }
            var moved = booking
            moved.documentId = mine.sharedIds[local].flatMap { resolved[$0] }
            return moved
        }

        if let identity = tour.identity {
            var ids = mine.sharedIds.filter { !gone.contains($0.key) }
            for (id, here) in resolved { ids[here] = id }
            var next = share
            next.documentIds = ids
            next.leftOut = share.leftOut.filter { !gone.contains($0) }
            let version = TourVersion(
                version: identity.version, plannedOn: tour.plannedOn.map { TourDay.string(from: $0, timeZone: tour.timeZone) },
                spokenLanguage: tour.spokenLanguage,
                stops: tour.stops.map { stop in
                    TourVersion.Stop(id: stop.id, title: stop.title, date: stop.date.map { TourDay.string(from: $0, timeZone: tour.timeZone) },
                                     storedDate: storedDates[stop.id] ?? stop.date, place: stop.place,
                                     spokenLanguage: stop.spokenLanguage, documents: stop.documentIds)
                },
                documents: tour.documents.map {
                    TourVersion.Document(id: $0.id, fingerprint: TourVersion.fingerprint(name: $0.name, text: $0.text),
                                         localId: asTheirs.contains($0.id) ? resolved[$0.id] : nil)
                },
                bookings: tour.fileBookings.map(TourVersion.Booking.init))
            // An older line of changes is taken in, and the tour here stays the newer one.
            if identity.revision >= share.revision {
                next.revision = identity.revision
                next.version = identity.version
                next.basedOn = identity.basedOn
                next.remember(version)
            } else {
                next.remember(version, asNewest: false)
            }
            result.share = next
        }

        let edited = known.last.map { isEdited(plan, documents: documents, since: $0, timeZone: timeZone) } ?? true
        return TourUpdate(changes: stopChanges + documentChanges + merge.changes, editedHere: edited, incoming: incoming,
                          outgoing: outgoing, changedEvents: merge.changedEvents, removedEvents: merge.removedEvents,
                          plan: result)
    }

    // MARK: - Order and the current stop

    private static func reordered(_ ids: [String], from version: TourVersion) -> Bool {
        let before = version.stops.map(\.id)
        let common = Set(ids).intersection(before)
        return ids.filter(common.contains) != before.filter(common.contains)
    }

    /// `first`, with each id only `second` has put after the one it follows there.
    private static func joined(_ first: [String], _ second: [String]) -> [String] {
        var all = first
        for (index, id) in second.enumerated() where !all.contains(id) {
            let before = index > 0 ? all.firstIndex(of: second[index - 1]) : nil
            all.insert(id, at: before.map { $0 + 1 } ?? 0)
        }
        return all
    }

    /// The stop the person is at, or the nearest one left: the next, else the one before.
    private static func currentStop(of plan: TourPlan, among remaining: Set<String>) -> String? {
        guard let current = plan.currentStop, let index = plan.stops.firstIndex(where: { $0.id == current.id }) else { return nil }
        let after = plan.stops[index...].first { remaining.contains($0.id) }
        return (after ?? plan.stops[..<index].last { remaining.contains($0.id) })?.id
    }

    private static func fromTheUpdate(_ name: String) -> String {
        String(localized: "\(name) (from the update)", comment: "A stop or document changed on both phones: this is the other person's, kept beside yours. The value is its name.")
    }
}

private extension ReceivedTour.Document {
    func renamed(_ name: String) -> ReceivedTour.Document {
        ReceivedTour.Document(id: id, name: name, sourceType: sourceType, text: text)
    }
}

extension TourPlan {
    /// The same tour with every document id put through `map`.
    func remapping(_ map: (String) -> String) -> TourPlan {
        var copy = self
        copy.stops = stops.map { stop in
            var moved = stop
            moved.documentIds = stop.documentIds.map(map)
            return moved
        }
        copy.bookings = bookings.map { booking in
            var moved = booking
            moved.documentId = booking.documentId.map(map)
            return moved
        }
        return copy
    }
}
