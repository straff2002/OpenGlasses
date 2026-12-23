import Foundation

/// A tour (Plan NV): a project's ordered stops, a day or a site each, and which one is current.
///
/// Stored as `Persona.tour`, so a project without one decodes exactly as before and a
/// `ProjectBundle` carries the stops with no new bundle version. A tour is not a guide (Plan MJ):
/// nothing is checked off, a stop can be skipped or visited twice, and "next" only moves the current
/// stop.
struct TourPlan: Codable, Equatable {
    var stops: [TourStop]
    /// The stop questions are answered from first. Nil, or an id no stop has, means the first stop.
    var currentStopId: String?
    /// The last time the current stop was moved by hand (a button, the voice, the editor). On that
    /// day the planned date no longer picks the stop: what the person chose wins until tomorrow.
    var handMovedOn: Date?
    /// Where a signed tour came from and how long it may be used (`TourLock`). Nil for a tour the
    /// person made, which is theirs to edit and send.
    var provenance: TourProvenance?
    /// When the plan was written, for a tour made from an old conversation with another assistant
    /// (Plan NZ P3). Its prompt line then says the plan's age once it is older than
    /// `TourScope.planAgeNoticeWeeks`, so a price or an opening time is given as planned, not as
    /// current. Nil for a tour made here, which says nothing of its age.
    var plannedOn: Date?
    /// The old conversations it was made or joined from (Plan NZ P6), so the same trip imported
    /// again joins it. Nil for a tour made here that no import has joined.
    var assistantImport: TourImportRecord?
    /// The day it arrived from a tour file somebody sent (Plan OG), signed or not. Such a tour is
    /// the sender's, so an import never joins it (Plan NZ decision 12). Nil for a tour made here,
    /// and for one received before this was kept, unless it is signed (`provenance`).
    var receivedOn: Date?
    /// The language people speak on this tour, as a recogniser locale such as "vi-VN" (Plan OH P2).
    /// Captions listen for it and translate it while the tour is in use.
    var spokenLanguage: String?
    /// What this phone remembers of sending or receiving the tour (Plan OG). Nil until either
    /// happens, and never written into the file that is sent.
    var share: TourShare?
    /// The trip's flights, stays, ground transport and tickets (Plan OK), each read from a document
    /// the person added or typed in, and pointing at that document. Records on the tour, never
    /// memory facts. A tour file carries the ones the sender leaves switched on, without seats
    /// (`TourFile.Booking`); a project bundle carries none. A tour saved before them decodes with none.
    @EmptyIfMissing var bookings: [TourBooking] = []

    init(stops: [TourStop] = [], currentStopId: String? = nil, handMovedOn: Date? = nil,
         provenance: TourProvenance? = nil, plannedOn: Date? = nil, spokenLanguage: String? = nil,
         share: TourShare? = nil) {
        self.stops = stops
        self.currentStopId = currentStopId
        self.handMovedOn = handMovedOn
        self.provenance = provenance
        self.plannedOn = plannedOn
        self.spokenLanguage = spokenLanguage
        self.share = share
    }

    /// The language at the current stop: the stop's own, else the tour's.
    var currentSpokenLanguage: String? { currentStop?.spokenLanguage ?? spokenLanguage }

    /// The current stop: the one named by `currentStopId`, else the first, else nil for no stops.
    var currentStop: TourStop? {
        stops.first { $0.id == currentStopId } ?? stops.first
    }

    /// 1-based position of the current stop, for "stop 2 of 5".
    var currentPosition: Int? {
        guard let current = currentStop else { return nil }
        return stops.firstIndex { $0.id == current.id }.map { $0 + 1 }
    }

    /// The same tour with each document id replaced through `newIds`, as after an import gives
    /// every document a new id. An id with no entry is dropped: its document didn't arrive.
    func remappingDocumentIds(_ newIds: [String: String]) -> TourPlan {
        var copy = self
        copy.stops = stops.map { stop in
            var moved = stop
            moved.documentIds = stop.documentIds.compactMap { newIds[$0] }
            return moved
        }
        return copy
    }

    /// The same tour with every reference to a document that no longer exists removed. A stop
    /// left with no documents stays: it is still a place on the trip.
    func keepingOnly(documentIds existing: Set<String>) -> TourPlan {
        var copy = self
        copy.stops = stops.map { stop in
            var kept = stop
            kept.documentIds = stop.documentIds.filter(existing.contains)
            return kept
        }
        return copy
    }
}

/// One day or site of a tour.
struct TourStop: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    /// The day this stop is planned for, if it has one.
    var date: Date?
    /// Where it is, for the optional nearby offer (Plan NV P3).
    var place: TourPlace?
    /// The project documents that belong to this stop. A document may belong to several stops.
    var documentIds: [String]
    /// The language spoken here, when it isn't the tour's (Plan OH P2).
    var spokenLanguage: String?

    init(id: String = UUID().uuidString, title: String, date: Date? = nil,
         place: TourPlace? = nil, documentIds: [String] = [], spokenLanguage: String? = nil) {
        self.id = id
        self.title = title
        self.date = date
        self.place = place
        self.documentIds = documentIds
        self.spokenLanguage = spokenLanguage
    }
}

/// A stop's location.
struct TourPlace: Codable, Equatable {
    var latitude: Double
    var longitude: Double
    var radiusMeters: Double
}
