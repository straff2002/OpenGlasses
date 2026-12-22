import Foundation

/// Pure decisions for searching a tour's documents (Plan NV P0).
///
/// A question is searched across the whole project once, then ranked so the current stop's
/// passages lead when they are about as relevant as anything else. A passage from another stop is
/// still returned, labelled with its stop, so a question only another day's plan answers is not
/// lost ("that's on your Thursday plan"). Documents outside the project are never searched; that
/// is the namespace's job, not this one's.
enum TourScope {

    /// How much a current-stop passage's similarity is raised for ranking only. Small on purpose:
    /// it decides between passages that are close, and never lets a weak current-stop passage
    /// push out a clearly better one from another stop.
    static let currentStopBonus: Float = 0.05

    /// How many passages to fetch across the project before ranking, for a result of `limit`.
    static func fetchLimit(for limit: Int) -> Int {
        min(max(limit, 1) * 3, 30)
    }

    /// The ids of the current stop's documents.
    static func currentDocumentIds(in plan: TourPlan) -> Set<String> {
        Set(plan.currentStop?.documentIds ?? [])
    }

    /// Ranks items so current-stop documents lead among close matches, and keeps `limit`. Stable:
    /// items that tie keep the order they came in.
    static func rank<Item>(_ items: [Item], limit: Int, in plan: TourPlan,
                           documentId: (Item) -> String, similarity: (Item) -> Float) -> [Item] {
        let current = currentDocumentIds(in: plan)
        func score(_ item: Item) -> Float {
            similarity(item) + (current.contains(documentId(item)) ? currentStopBonus : 0)
        }
        return items.enumerated()
            .sorted { a, b in
                let sa = score(a.element), sb = score(b.element)
                return sa != sb ? sa > sb : a.offset < b.offset
            }
            .prefix(max(limit, 0))
            .map(\.element)
    }

    /// The stop label for a document, or nil when the document belongs to no stop. A document in
    /// the current stop says so; one in several stops names them in tour order.
    static func label(forDocument id: String, in plan: TourPlan) -> String? {
        let current = plan.currentStop?.id
        let stops = plan.stops.filter { $0.documentIds.contains(id) }
        guard !stops.isEmpty else { return nil }
        if let current, stops.contains(where: { $0.id == current }) {
            return "current stop: \(plan.currentStop?.title ?? "")"
        }
        return "stop: " + stops.map(\.title).joined(separator: ", ")
    }

    /// How old a plan from an old conversation (`TourPlan.plannedOn`, Plan NZ P3) may be before
    /// the prompt line says its age: past this, prices, opening times and bookings in it are said
    /// as planned then, not as current.
    static let planAgeNoticeWeeks = 4

    /// One line for the prompt naming the tour and its current stop, or nil with no stops. A plan
    /// written more than `planAgeNoticeWeeks` before `now` adds its age, and a tour with bookings
    /// adds today's or the next one (Plan OK P1, `bookingsLine`). A tour with bookings and no stops
    /// says its bookings alone. `hasDocuments` false leaves out how to answer from the stops'
    /// documents, since there are none.
    static func promptLine(projectName: String, plan: TourPlan, hasDocuments: Bool = true,
                           now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let stop = plan.currentStop, let position = plan.currentPosition else {
            return bookingsLine(plan: plan, now: now, calendar: calendar)
                .map { "This project is a tour, \"\(projectName)\". " + $0 }
        }
        let count = plan.stops.count
        let noun = count == 1 ? "stop" : "stops"
        var line = "This project is a tour, \"\(projectName)\", with \(count) \(noun). The current stop is " +
            "\(position) of \(count): \"\(stop.title)\"."
        if hasDocuments {
            line += " Answer from the current stop's documents first; when a passage comes from another stop, say which."
        }
        if let age = planAge(plan.plannedOn, now: now) {
            line += " The plan was written \(age) ago in a conversation with another assistant: give its " +
                "prices, opening times and bookings as planned then, not as current."
        }
        if let bookings = bookingsLine(plan: plan, now: now, calendar: calendar) { line += " " + bookings }
        return line
    }

    /// How many named people's next bookings the line adds.
    static let othersInPrompt = 4

    /// Today's bookings, or the next one when today has none, without references or seats
    /// (decision 6), or nil when the tour has none ahead. "Today" is the phone's day; each booking's
    /// time is on its own clock and said as booked. A flight that left before today and lands today is
    /// said too, and so is the next booking of anyone who has none in the line yet (Plan OK P5),
    /// so "when does Mum land?" has an answer while the wearer's own bookings come first.
    static func bookingsLine(plan: TourPlan, now: Date = Date(), calendar: Calendar = .current) -> String? {
        let today = TourDay.string(from: now, timeZone: calendar.timeZone)
        let bookings = plan.bookings.sorted(by: BookingPlacement.startsBefore)
        let todays = bookings.filter { $0.startsAt.dayString == today }
        let ahead = bookings.filter { $0.startsAt.dayString > today }
        let staying = bookings.filter { booking in
            guard let stay = booking.stay, let checkOut = stay.checkOut else { return false }
            return stay.checkIn.dayString < today && checkOut.dayString >= today
        }
        let landing = bookings.filter { $0.startsAt.dayString < today && $0.flight?.arrival?.dayString == today }
        var said: [TourBooking] = []
        var parts: [String] = []
        if !todays.isEmpty {
            parts.append("Today's bookings: " + todays.map(BookingWording.promptPhrase).joined(separator: "; ") + ".")
            said += todays
        }
        // The wearer's own room before anybody else's.
        if let booking = staying.first(where: { $0.travellerKey == nil }) ?? staying.first,
           let stay = booking.stay, let checkOut = stay.checkOut {
            parts.append("Staying at \"\(BookingWording.quotedFree(stay.name))\" until \(checkOut.dayString)\(BookingWording.forWhom(booking)).")
            if booking.traveller != nil { said.append(booking) }
        }
        if todays.isEmpty, let next = ahead.first {
            parts.append("Next booking, on \(next.startsAt.dayString): \(BookingWording.promptPhrase(next)).")
            said.append(next)
        }
        if !landing.isEmpty {
            parts.append("Landing today: " + landing.map { "\(BookingWording.promptPhrase($0)), left on \($0.startsAt.dayString)" }
                .joined(separator: "; ") + ".")
            said += landing
        }
        // One for each person with nothing said yet, the wearer first.
        var people = Set((todays + landing + (todays.isEmpty ? Array(ahead.prefix(1)) : [])).map(\.travellerKey))
        let next = ahead.filter { people.insert($0.travellerKey).inserted }
        let others = next.filter { $0.travellerKey == nil } + next.filter { $0.travellerKey != nil }.prefix(othersInPrompt)
        if !others.isEmpty {
            parts.append("Also ahead: " + others.map { "on \($0.startsAt.dayString), \(BookingWording.promptPhrase($0))" }
                .joined(separator: "; ") + ".")
            said += others
        }
        guard !parts.isEmpty else { return nil }
        if said.contains(where: { $0.traveller != nil }) {
            parts.append("The name after \"for\" is who a booking is for, and one without a name is the wearer's own or everyone's: "
                + "say it when asked about that booking, or to tell two people's bookings apart.")
        }
        parts.append("Times are as booked, on the local clock where each happens; for any change, suggest checking with the airline or the provider.")
        // Decision 1: the wearer's own question may be searched; nothing is looked up unasked.
        if said.contains(where: { $0.kind == .flight }) {
            parts.append("When asked whether a flight is on time, delayed or at which gate, search the web for its flight " +
                "number with today's recency, say which source said so, and say so when it can't be confirmed for today's flight.")
        }
        return parts.joined(separator: " ")
    }

    /// "5 weeks", "3 months", "2 years": the plan's age when it is past `planAgeNoticeWeeks`, else
    /// nil. English, like the rest of the prompt line.
    static func planAge(_ plannedOn: Date?, now: Date) -> String? {
        guard let plannedOn else { return nil }
        let days = Int(now.timeIntervalSince(plannedOn) / 86_400)
        guard days > planAgeNoticeWeeks * 7 else { return nil }
        func counted(_ value: Int, _ unit: String) -> String { "\(value) \(unit)\(value == 1 ? "" : "s")" }
        if days < 9 * 7 { return counted(days / 7, "week") }
        if days < 730 { return counted(days / 30, "month") }
        return counted(days / 365, "year")
    }
}
