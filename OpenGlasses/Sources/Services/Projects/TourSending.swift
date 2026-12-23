import Foundation

/// What a phone remembers about a tour it has sent or received (Plan OG P1), kept with the tour.
/// It is how a tour keeps one identity on every phone, and how sending it again with a change is
/// known to be a newer version of the same one. Nil until a tour is first sent or received.
struct TourShare: Codable, Equatable {
    var tourId: String
    var revision: Int
    /// `TourFile.Contents.version` of what was last sent or received.
    var version: String
    /// The version that one was changed from.
    var basedOn: String?
    /// This phone's document ids to the ids the file uses, which are the same on every phone.
    var documentIds: [String: String]
    /// Documents the sender left out last time, so they start left out the next time too.
    var leftOut: [String] = []
    /// What the last few versions sent or received held, oldest first (Plan OG P2). The last one is
    /// `version`. Nil for a tour shared before that was kept.
    var known: [TourVersion]?
    /// Bookings the sender left out last time, and the ones whose reference was sent (Plan OK P5), so
    /// the switches start the same way the next time.
    var leftOutBookings: [String]?
    var sentReferences: [String]?
}

/// Making the file a tour is sent as (Plan OG P1). Pure apart from reading the documents' text.
enum TourSending {

    /// One of this phone's documents, as the send screen lists it and the file carries it.
    struct Source: Equatable {
        let id: String
        let name: String
        let sourceType: String
        let text: String
    }

    /// The file for `plan`, and what the phone should remember of having sent it. `leavingOut` holds
    /// this phone's document ids, `leavingOutBookings` the ids of bookings, and only the bookings in
    /// `sendingReferences` have their reference in the file.
    ///
    /// A tour sent again unchanged is the same revision. One with a change rises by one and says
    /// which version it was changed from.
    static func file(name: String, plan: TourPlan, documents: [Source], leavingOut: Set<String>,
                     leavingOutBookings: Set<String> = [], sendingReferences: Set<String> = [],
                     newId: () -> String = { UUID().uuidString },
                     timeZone: TimeZone = .current) -> (file: TourFile, share: TourShare) {
        var ids = plan.share?.documentIds ?? [:]
        let sent = documents.filter {
            !leavingOut.contains($0.id) && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        for document in sent where ids[document.id] == nil { ids[document.id] = newId() }
        let sentIds = Set(sent.map(\.id))
        let sendable = bookings(of: plan)
        let sentBookings = sendable.filter { !leavingOutBookings.contains($0.id) }.map { booking in
            TourFile.Booking(booking, reference: sendingReferences.contains(booking.id),
                             document: booking.documentId.flatMap { sentIds.contains($0) ? ids[$0] : nil })
        }

        let contents = TourFile.Contents(
            name: TourText.oneLine(name, limit: TourFile.Limit.titleCharacters),
            plannedOn: plan.plannedOn.map { TourDay.string(from: $0, timeZone: timeZone) },
            stops: plan.stops.map { stop in
                TourFile.Stop(id: stop.id, title: TourText.oneLine(stop.title, limit: TourFile.Limit.titleCharacters),
                              date: plan.day(of: stop, timeZone: timeZone),
                              place: stop.place.flatMap { TourFileCodec.isPlace($0) ? $0 : nil },
                              documents: stop.documentIds.filter(sentIds.contains).compactMap { ids[$0] },
                              spokenLanguage: stop.spokenLanguage.flatMap { TourFileCodec.isLanguage($0) ? $0 : nil })
            },
            documents: sent.compactMap { source in
                ids[source.id].map {
                    TourFile.Document(id: $0, name: TourText.oneLine(source.name, limit: TourFile.Limit.documentNameCharacters),
                                      sourceType: source.sourceType, text: source.text)
                }
            },
            spokenLanguage: plan.spokenLanguage.flatMap { TourFileCodec.isLanguage($0) ? $0 : nil },
            bookings: sentBookings)

        let version = contents.version
        let left = documents.map(\.id).filter(leavingOut.contains)
        var share: TourShare
        if let last = plan.share {
            let same = last.version == version
            share = TourShare(tourId: last.tourId, revision: same ? last.revision : last.revision + 1, version: version,
                              basedOn: same ? last.basedOn : last.version, documentIds: ids, leftOut: left, known: last.known)
        } else {
            share = TourShare(tourId: newId(), revision: 1, version: version, basedOn: nil, documentIds: ids, leftOut: left)
        }
        share.leftOutBookings = sendable.map(\.id).filter(leavingOutBookings.contains)
        share.sentReferences = sentBookings.filter { $0.reference != nil }.map(\.id)
        share.remember(TourVersion(version: version, plan: plan,
                                   shared: sent.compactMap { source in ids[source.id].map { (id: $0, source: source) } },
                                   bookings: sentBookings, timeZone: timeZone))
        let file = TourFile(tourId: share.tourId, revision: share.revision, basedOn: share.basedOn, contents: contents)
        return (file, share)
    }

    /// The tour's bookings that a file can carry, in the order they start: what the send screen lists.
    static func bookings(of plan: TourPlan) -> [TourBooking] {
        plan.bookings.sorted(by: BookingPlacement.startsBefore).filter { TourFile.Booking($0).booking != nil }
    }

    /// A tour's documents with their text, in the order the project lists them. The text is rebuilt
    /// with its line breaks and pages, so an itinerary arrives as lines and not as one paragraph.
    @MainActor
    static func sources(personaId: String, store: DocumentStore) -> [Source] {
        store.list(namespace: personaId).compactMap { ref in
            guard let text = store.reconstructedText(documentId: ref.id) ?? store.fullText(documentId: ref.id),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return Source(id: ref.id, name: ref.name, sourceType: ref.sourceType, text: text)
        }
    }

    /// Writes the file into a folder of its own, for the share sheet to hand on and the caller to
    /// remove after.
    static func write(_ file: TourFile) throws -> (folder: URL, url: URL) {
        let data = try TourFileCodec.encode(file)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SendTour-\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(TourFile.fileName(for: file.contents.name))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return (folder, url)
    }
}
