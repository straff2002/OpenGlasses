import Foundation

/// A tour somebody sent, as this phone will take it (Plan OG P1). Made from a `TourFile`, or from
/// the project file earlier versions sent, cut down to the same things.
///
/// A name or a stop's title reaches the prompt in the tour's line (`TourScope.promptLine`), so one
/// that reads as an instruction to the assistant is replaced here, before anything shows or saves
/// it. Documents are kept as written: their text reaches a model only as `document_knowledge`
/// passages, which are framed as data.
struct ReceivedTour: Equatable {

    struct Stop: Equatable, Identifiable {
        let id: String
        let title: String
        let date: Date?
        let place: TourPlace?
        let documentIds: [String]
        /// The language spoken here, when it isn't the tour's (Plan OH).
        var spokenLanguage: String? = nil
    }

    struct Document: Equatable, Identifiable {
        let id: String
        let name: String
        let sourceType: String
        let text: String
    }

    /// Which sending of which tour a file is. Nil for a file from before tours had an id.
    struct Identity: Equatable {
        let tourId: String
        let revision: Int
        let basedOn: String?
        let version: String
    }

    let name: String
    let plannedOn: Date?
    let stops: [Stop]
    let documents: [Document]
    /// Its flights, stays and tickets (Plan OK P5), each naming one of `documents` by the file's id.
    let bookings: [TourBooking]
    /// The language spoken on the tour, which captions listen for while it is in use (Plan OH).
    let spokenLanguage: String?
    let identity: Identity?
    /// How many of the name and the titles were replaced, for the review to say so.
    let replacedTitles: Int
    /// Where this phone was when the file was read. Its days are the start of the day there, so they
    /// are read back as days there too, even if the phone has crossed a time zone since.
    let timeZone: TimeZone

    /// The documents in no stop, for the whole trip.
    var generalDocuments: [Document] {
        let inStops = Set(stops.flatMap(\.documentIds))
        return documents.filter { !inStops.contains($0.id) }
    }

    func documents(of stop: Stop) -> [Document] {
        stop.documentIds.compactMap { id in documents.first { $0.id == id } }
    }

    /// The bookings as the file has them, for remembering what this version held.
    var fileBookings: [TourFile.Booking] {
        bookings.map { TourFile.Booking($0, reference: $0.reference != nil, document: $0.documentId) }
    }

    // MARK: - From a file

    init(_ file: TourFile, timeZone: TimeZone = .current) {
        self.init(name: file.contents.name,
                  plannedOn: file.contents.plannedOn.flatMap { TourDay.date(from: $0, timeZone: timeZone) },
                  stops: file.contents.stops.map { stop in
                      Stop(id: stop.id, title: stop.title,
                           date: stop.date.flatMap { TourDay.date(from: $0, timeZone: timeZone) },
                           place: stop.place, documentIds: stop.documents, spokenLanguage: stop.spokenLanguage)
                  },
                  documents: file.contents.documents.map {
                      Document(id: $0.id, name: $0.name, sourceType: $0.sourceType, text: $0.text)
                  },
                  bookings: file.contents.bookings.compactMap(\.booking),
                  spokenLanguage: file.contents.spokenLanguage,
                  identity: Identity(tourId: file.tourId, revision: file.revision, basedOn: file.basedOn,
                                     version: file.contents.version),
                  timeZone: timeZone)
    }

    /// The tour in a project file an earlier version sent, or why not. Its persona, model, prompt,
    /// wake phrase and current stop are left behind, and so is any claim to be signed.
    static func fromOlderFile(_ bundle: ProjectBundle) -> Result<ReceivedTour, TourFileCodec.Refusal> {
        guard let plan = bundle.persona.tour else { return .failure(.notATour) }
        guard plan.stops.count <= TourFile.Limit.stops else { return .failure(.tooManyStops) }
        guard bundle.documents.count <= TourFile.Limit.documents else { return .failure(.tooManyDocuments) }
        var documents: [Document] = []
        for (index, document) in bundle.documents.enumerated()
        where !document.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let id = document.id ?? "document-\(index + 1)"
            guard !documents.contains(where: { $0.id == id }) else { continue }
            documents.append(Document(id: id, name: document.name, sourceType: document.sourceType, text: document.text))
        }
        let known = Set(documents.map(\.id))
        var stops: [Stop] = []
        for stop in plan.stops where !stops.contains(where: { $0.id == stop.id }) {
            // An id has to be one a tour file takes, or this tour couldn't be sent on.
            stops.append(Stop(id: TourFileCodec.isId(stop.id) ? stop.id : UUID().uuidString, title: stop.title, date: stop.date,
                              place: stop.place.flatMap { TourFileCodec.isPlace($0) ? $0 : nil },
                              documentIds: stop.documentIds.filter(known.contains),
                              spokenLanguage: stop.spokenLanguage.flatMap { TourFileCodec.isLanguage($0) ? $0 : nil }))
        }
        return .success(ReceivedTour(name: bundle.persona.name, plannedOn: plan.plannedOn, stops: stops,
                                     documents: documents, bookings: [],
                                     spokenLanguage: plan.spokenLanguage.flatMap { TourFileCodec.isLanguage($0) ? $0 : nil },
                                     identity: nil, timeZone: .current))
    }

    private init(name: String, plannedOn: Date?, stops: [Stop], documents: [Document],
                 bookings: [TourBooking], spokenLanguage: String?, identity: Identity?, timeZone: TimeZone) {
        var replaced = 0
        /// The title as it may be used, or its stand-in. An empty one is only missing, not replaced.
        func safe(_ title: String, or fallback: String) -> String {
            let line = TourText.oneLine(title, limit: TourFile.Limit.titleCharacters)
            guard !line.isEmpty else { return fallback }
            guard !Self.readsAsInstruction(line) else { replaced += 1; return fallback }
            return line
        }
        self.name = safe(name, or: Self.fallbackName)
        self.stops = stops.enumerated().map { index, stop in
            Stop(id: stop.id, title: safe(stop.title, or: TourPlan.defaultStopTitle(position: index + 1)),
                 date: stop.date, place: stop.place, documentIds: stop.documentIds,
                 spokenLanguage: stop.spokenLanguage)
        }
        self.documents = documents.map { document in
            let name = TourText.oneLine(document.name, limit: TourFile.Limit.documentNameCharacters)
            return Document(id: document.id, name: name.isEmpty ? String(localized: "Untitled") : name,
                            sourceType: Self.sourceTypes.contains(document.sourceType) ? document.sourceType : "file",
                            text: document.text)
        }
        /// Words in a booking that go into the prompt with it, or nil when they read as an instruction.
        func plain(_ words: String?) -> String? {
            guard let words, Self.readsAsInstruction(words) else { return words }
            replaced += 1
            return nil
        }
        self.bookings = bookings.map { booking in
            var clean = booking
            clean.traveller = plain(booking.traveller)
            let kind = BookingWording.kindName(booking)
            switch booking.details {
            case .flight(var flight):
                flight.airlineName = plain(flight.airlineName)
                flight.departureTerminal = plain(flight.departureTerminal)
                flight.arrivalTerminal = plain(flight.arrivalTerminal)
                clean.details = .flight(flight)
            case .stay(var stay):
                stay.name = plain(stay.name) ?? kind
                stay.address = plain(stay.address)
                clean.details = .stay(stay)
            case .groundTransport(var transport):
                transport.operatorName = plain(transport.operatorName)
                transport.service = plain(transport.service)
                transport.from = plain(transport.from)
                transport.to = plain(transport.to)
                clean.details = .groundTransport(transport)
            case .ticket(var ticket):
                ticket.title = plain(ticket.title) ?? kind
                ticket.place = plain(ticket.place)
                clean.details = .ticket(ticket)
            }
            return clean
        }
        self.plannedOn = plannedOn
        self.spokenLanguage = spokenLanguage
        self.identity = identity
        self.replacedTitles = replaced
        self.timeZone = timeZone
    }

    /// Whether a title reads as something to tell the assistant to do. "Stop 2: the Forum" is how a
    /// stop is numbered, not an order to stop, so the number is set aside before looking.
    static func readsAsInstruction(_ title: String) -> Bool {
        let unnumbered = title.replacingOccurrences(of: #"^stop\s+\d+\b"#, with: "",
                                                    options: [.regularExpression, .caseInsensitive])
        return MemoryInstructionCheck.weakensSafeguards(unnumbered) || MemoryInstructionCheck.isInstructionShaped(unnumbered)
    }

    static var fallbackName: String {
        String(localized: "Shared tour", comment: "The name a tour somebody sent gets when its own name can't be used.")
    }

    /// The kinds a document here may say it is. Anything else a file says becomes "file".
    static let sourceTypes: Set<String> = ["text", "file", "scan", "book", "assistantExport"]

    // MARK: - Onto this phone

    /// The tour as this phone keeps it, once its documents are saved. `newIds` maps the file's
    /// document ids to the ids this phone gave its copies. A tour added beside one already here is
    /// a tour of its own, so it keeps no tie to the file.
    func plan(newIds: [String: String], asSecondCopy: Bool) -> TourPlan {
        var plan = TourPlan(stops: stops.map { stop in
            TourStop(id: stop.id, title: stop.title, date: stop.date, place: stop.place,
                     documentIds: stop.documentIds.compactMap { newIds[$0] },
                     spokenLanguage: stop.spokenLanguage)
        }, currentStopId: stops.first?.id, plannedOn: plannedOn, spokenLanguage: spokenLanguage)
        plan.bookings = bookings.map { booking in
            var kept = booking
            kept.documentId = booking.documentId.flatMap { newIds[$0] }
            return kept
        }
        if let identity, !asSecondCopy {
            var share = TourShare(tourId: identity.tourId, revision: identity.revision, version: identity.version,
                                  basedOn: identity.basedOn,
                                  documentIds: Dictionary(newIds.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first }))
            // Only what was saved: a document that couldn't be is then new again in the next update,
            // not one this phone removed.
            share.remember(TourVersion(version: identity.version, plan: plan, shared: documents.compactMap { document in
                newIds[document.id].map {
                    (id: document.id, source: TourSending.Source(id: $0, name: document.name, sourceType: document.sourceType,
                                                                 text: document.text))
                }
            }, bookings: fileBookings, timeZone: timeZone))
            plan.share = share
        }
        return plan
    }
}

// MARK: - Which tours this phone may send and receive

/// Why tours can't be sent or received here (Plan OG decision 10), or nil. Pure.
enum TourSharingPolicy {
    enum Refusal: Equatable {
        case medicalCompliance
        case organisation
    }

    static func sending(medicalCompliance: Bool) -> Refusal? {
        medicalCompliance ? .medicalCompliance : nil
    }

    static func receiving(medicalCompliance: Bool, organisationAllows: Bool) -> Refusal? {
        if medicalCompliance { return .medicalCompliance }
        return organisationAllows ? nil : .organisation
    }
}

extension TourSharingPolicy.Refusal {
    var sentence: String {
        switch self {
        case .medicalCompliance:
            return String(localized: "Tours can't be sent or received while Medical Compliance mode is on.")
        case .organisation:
            return String(localized: "Your organisation has turned off receiving tours on this phone.")
        }
    }
}
