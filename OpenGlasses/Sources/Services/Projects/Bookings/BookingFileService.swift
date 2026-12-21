import Foundation

/// A boarding pass or a booking email handed to the app from Wallet, Mail, Files or the share sheet
/// (Plan OK P1), while the wearer chooses its tour and what to keep. Reading it changes nothing;
/// the review's button is the only write, and it writes to the tour chosen there.
@MainActor
final class BookingFileService: ObservableObject {

    enum Stage: Equatable {
        case idle
        case refused(String)
        case reviewing(Review)
        case kept(Kept)
    }

    struct Review: Equatable {
        let found: BookingIntake.Found
        let fileName: String
    }

    struct Kept: Equatable {
        let personaId: String
        let tourName: String
        let count: Int
    }

    @Published private(set) var stage: Stage = .idle
    @Published private(set) var isBusy = false

    private let airports: AirportTable

    init(airports: AirportTable = .bundled) {
        self.airports = airports
    }

    /// The tours a booking may go on: every saved tour that isn't signed (a signed tour can't change).
    nonisolated static func tours(in personas: [Persona]) -> [Persona] {
        personas.filter { persona in persona.tour.map { !TourLock.isSigned($0) } ?? false }
    }

    /// Reads a file the system handed over, then lets go of the system's copy.
    func open(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            OpenedFileCopy.discard(url)
        }
        // Sized before it is read, so a huge file is never pulled into memory.
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= BookingIntake.maximumFileBytes else {
            stage = .refused(Self.sentence(.tooLarge))
            return
        }
        guard let data = try? Data(contentsOf: url) else {
            stage = .refused(String(localized: "That file couldn't be opened."))
            return
        }
        handle(data: data, fileName: url.lastPathComponent)
    }

    /// The pure half of `open`, for a file's bytes and name.
    func handle(data: Data, fileName: String) {
        switch BookingIntake.read(data: data, fileName: fileName, airports: airports) {
        case .failure(let refusal):
            stage = .refused(Self.sentence(refusal))
        case .success(let found):
            stage = .reviewing(Review(found: found, fileName: fileName))
        }
    }

    /// Keeps the chosen bookings on the tour of `persona`: the email's text is saved as the tour's
    /// document first, so each booking can open it, then the bookings go on, and the trip is dated
    /// from `startingOn` when that was ticked. A document that can't be saved keeps nothing.
    func keep(_ chosen: Set<String>, startingOn: Date?, onto persona: Persona, store: DocumentStore,
              save: (TourPlan, String) -> Void) async {
        guard case .reviewing(let review) = stage, !isBusy,
              let current = Config.savedPersonas.first(where: { $0.id == persona.id })?.tour ?? persona.tour else { return }
        isBusy = true
        defer { isBusy = false }
        var documentId: String?
        if let document = review.found.document, !BookingIntake.keeping(review.found.reading.bookings, chosen: chosen,
                                                                           documentId: nil, on: current).isEmpty {
            guard let ref = await store.ingest(name: document.name, text: document.text, sourceType: "booking",
                                               namespace: persona.id) else {
                stage = .refused(String(localized: "The email couldn't be saved with the tour, so nothing was kept."))
                return
            }
            documentId = ref.id
        }
        // Read again after the wait, so an edit made meanwhile is kept.
        var plan = Config.savedPersonas.first(where: { $0.id == persona.id })?.tour ?? current
        let count = plan.addBookings(BookingIntake.keeping(review.found.reading.bookings, chosen: chosen,
                                                           documentId: documentId, on: plan))
        if let startingOn { plan = plan.dated(startingOn: startingOn).plan }
        save(plan, persona.id)
        stage = .kept(Kept(personaId: persona.id, tourName: persona.displayName, count: count))
    }

    func dismiss() {
        guard !isBusy else { return }
        stage = .idle
    }

    nonisolated static func sentence(_ refusal: BookingIntake.Refusal) -> String {
        switch refusal {
        case .tooLarge: return String(localized: "That file is too large to be a boarding pass or a booking email.")
        case .unreadable: return String(localized: "That file couldn't be read as a boarding pass or a booking email.")
        }
    }
}
