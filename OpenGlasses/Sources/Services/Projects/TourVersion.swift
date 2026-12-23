import Foundation

/// What a shared tour held the last time it was sent or received (Plan OG P2): its stops, and a
/// digest of each document's text. Kept with the tour, so an update can tell "they changed this"
/// from "I changed this" without keeping a second copy of anything anyone wrote.
struct TourVersion: Codable, Equatable {

    struct Stop: Codable, Equatable {
        var id: String
        var title: String
        /// The day as the file says it.
        var date: String?
        /// The same day as this phone stored it. A phone that has since crossed a time zone would
        /// otherwise read its own stored date as another day, and every stop as changed.
        var storedDate: Date?
        var place: TourPlace?
        /// The language spoken here, when it isn't the tour's.
        var spokenLanguage: String? = nil
        /// The documents' shared ids.
        var documents: [String]
    }

    struct Document: Codable, Equatable {
        /// The id every phone knows it by.
        var id: String
        /// `fingerprint` of its name and text.
        var fingerprint: String
        /// This phone's own copy of exactly that text, or nil when the copy here had been changed.
        var localId: String?
    }

    struct Booking: Codable, Equatable {
        /// The id every phone knows it by.
        var id: String
        /// `TourFile.Booking.fingerprint`.
        var fingerprint: String
        /// A digest of its reference, or nil when the file had none.
        var reference: String?

        init(_ booking: TourFile.Booking) {
            id = booking.id
            fingerprint = booking.fingerprint
            reference = booking.reference.map { Self.digest(reference: $0, of: booking.id) }
        }

        static func digest(reference: String, of id: String) -> String {
            TourFile.digest(Data((id + "\n" + reference).utf8))
        }
    }

    /// `TourFile.Contents.version`.
    var version: String
    var plannedOn: String?
    /// The language spoken on the tour.
    var spokenLanguage: String? = nil
    var stops: [Stop]
    var documents: [Document]
    /// Nil for a version kept before bookings were sent (Plan OK P5).
    var bookings: [Booking]? = nil

    func stop(_ id: String) -> Stop? { stops.first { $0.id == id } }
    func document(_ id: String) -> Document? { documents.first { $0.id == id } }
    func booking(_ id: String) -> Booking? { bookings?.first { $0.id == id } }

    /// How many versions a tour remembers. Enough for a few turns each way; an older file is then
    /// judged by its revision alone.
    static let remembered = 5

    /// The same for two copies of one document on two phones. Saving a document rebuilds its line
    /// breaks, so how words are spaced doesn't count.
    static func fingerprint(name: String, text: String) -> String {
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let title = TourText.oneLine(name, limit: TourFile.Limit.documentNameCharacters)
        return TourFile.digest(Data((title + "\n" + words).utf8))
    }

    /// `plan` as it stands on this phone, with the documents in `shared`: pairs of the id other
    /// phones know and this phone's copy. `bookings` are the ones the file has.
    init(version: String, plan: TourPlan, shared: [(id: String, source: TourSending.Source)],
         bookings: [TourFile.Booking] = [], timeZone: TimeZone = .current) {
        let ids = Dictionary(shared.map { ($0.source.id, $0.id) }, uniquingKeysWith: { first, _ in first })
        self.version = version
        plannedOn = plan.plannedOn.map { TourDay.string(from: $0, timeZone: timeZone) }
        spokenLanguage = TourFileCodec.language(plan.spokenLanguage)
        stops = plan.stops.map { stop in
            Stop(id: stop.id, title: TourText.oneLine(stop.title, limit: TourFile.Limit.titleCharacters),
                 date: plan.day(of: stop, timeZone: timeZone), storedDate: stop.date,
                 place: stop.place.flatMap { TourFileCodec.isPlace($0) ? $0 : nil },
                 spokenLanguage: TourFileCodec.language(stop.spokenLanguage),
                 documents: stop.documentIds.compactMap { ids[$0] })
        }
        documents = shared.map {
            Document(id: $0.id, fingerprint: Self.fingerprint(name: $0.source.name, text: $0.source.text), localId: $0.source.id)
        }
        self.bookings = bookings.map(Booking.init)
    }

    init(version: String, plannedOn: String?, spokenLanguage: String?, stops: [Stop], documents: [Document],
         bookings: [Booking]) {
        self.version = version
        self.plannedOn = plannedOn
        self.spokenLanguage = spokenLanguage
        self.stops = stops
        self.documents = documents
        self.bookings = bookings
    }
}

extension TourShare {
    /// Whether this phone has sent or received `version` and still remembers it.
    func knows(_ version: String) -> Bool {
        version == self.version || version == basedOn || (known ?? []).contains { $0.version == version }
    }

    /// Adds a version to the ones remembered, as the newest, or just behind it.
    mutating func remember(_ version: TourVersion, asNewest: Bool = true) {
        var versions = (known ?? []).filter { $0.version != version.version }
        versions.insert(version, at: asNewest ? versions.count : max(versions.count - 1, 0))
        known = Array(versions.suffix(TourVersion.remembered))
    }
}

extension TourPlan {
    /// The day a stop is planned for. A date that arrived in a file is still the day the file said,
    /// wherever the phone is now.
    func day(of stop: TourStop, timeZone: TimeZone = .current) -> String? {
        guard let date = stop.date else { return nil }
        for version in (share?.known ?? []).reversed() {
            if let known = version.stop(stop.id), known.storedDate == date, let day = known.date { return day }
        }
        return TourDay.string(from: date, timeZone: timeZone)
    }
}
