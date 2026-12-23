import Foundation

/// Opens a tour somebody sent and puts it in front of the person before anything is kept (Plan OG
/// P1). Opening reads and checks the file; only `add` writes. The phone makes the tour's persona
/// itself, with the model it uses now and a wake phrase of its own, and adding never starts it.
///
/// There is no link that adds a tour: files only, as with a job file (`JobFileService`).
@MainActor
final class TourFileService: ObservableObject {

    /// A tour as the review shows it.
    struct Review: Equatable {
        let tour: ReceivedTour
        /// The tour already on this phone that this file is a sending of.
        let existing: Existing?
        /// The phrase that will start it, or nil when another persona already has it.
        let wakePhrase: String?
        /// Whether this phone has an AI that could answer questions about it.
        let canAnswer: Bool
        /// What this file would change in the tour already here, or nil when it has nothing new.
        var update: TourUpdate?
        /// Whether the tour already here is the newer of the two.
        var isNewerHere = false
        /// For a tour that was removed from this phone: how many conversations go back with it.
        var returning: Int?
    }

    struct Existing: Equatable {
        let id: String
        let name: String
    }

    /// A tour that was added.
    struct Added: Equatable {
        let id: String
        let name: String
        let documents: Int
        let canAnswer: Bool
        /// What an update couldn't do in the calendar.
        var calendarProblem: String? = nil
    }

    /// Documents saved, and the ones that weren't, before the tour itself is.
    struct Partial: Equatable {
        let failed: [String]
        let saved: Int
    }

    enum Stage: Equatable {
        case idle
        case review(Review)
        case refused(String)
        case saving(done: Int, total: Int)
        case partlySaved(Partial)
        case added(Added)
        case updated(Added)
        /// An update that couldn't be saved. The tour is as it was.
        case notUpdated
    }

    /// Main-actor closures: they read the app's own stores.
    struct Seams {
        var refusal: @MainActor () -> TourSharingPolicy.Refusal? = {
            TourSharingPolicy.receiving(medicalCompliance: Config.hipaaMode,
                                        organisationAllows: Config.organizationAllowsReceivedTours)
        }
        var personas: @MainActor () -> [Persona] = { Config.savedPersonas }
        /// The phrase that wakes the app whoever is active, and its alternatives.
        var appWakePhrases: @MainActor () -> [String] = { [Config.wakePhrase] + Config.alternativeWakePhrases }
        var modelId: @MainActor () -> String = { Config.chosenModelId }
        var canAnswer: @MainActor () -> Bool = { TourFileService.activeModelCanAnswer }
        var ingest: @MainActor (ReceivedTour.Document, _ namespace: String) async -> String? = { _, _ in nil }
        var removeDocuments: @MainActor (_ namespace: String) -> Void = { _ in }
        var addPersona: @MainActor (Persona) -> Void = { Config.addPersona($0) }
        var newId: @MainActor () -> String = { UUID().uuidString }
        /// The clock, for the day a received tour arrived (`TourPlan.receivedOn`).
        var now: @MainActor () -> Date = { Date() }
        /// Every document of a project, with its text.
        var documents: @MainActor (_ namespace: String) -> [TourSending.Source] = { _ in [] }
        var forgetDocument: @MainActor (String) -> Void = { _ in }
        var saveTour: @MainActor (TourPlan, _ personaId: String) -> Void = { _, _ in }
        /// Keeps the calendar in step with the bookings an update changed and removed.
        var keepCalendarInStep: @MainActor (_ changed: [TourBooking], _ removed: [TourBooking], _ tourName: String) async
            -> BookingCalendar.InStep = { _, _, _ in .init() }
        /// How many conversations a project has, whether or not the project is still here.
        var conversations: @MainActor (_ personaId: String) -> Int = { _ in 0 }
        var removedProject: @MainActor (_ tourId: String) -> String? = { RemovedTours.projectId(ofTour: $0) }
        var forgetRemoved: @MainActor (_ tourId: String) -> Void = { RemovedTours.forget(tour: $0) }
        var unfinishedUpdate: @MainActor () -> UnfinishedTourUpdate? = { UnfinishedTourUpdate.saved() }
        var setUnfinishedUpdate: @MainActor (UnfinishedTourUpdate?) -> Void = { UnfinishedTourUpdate.save($0) }
        /// The project whose documents are being saved, kept so a save the app didn't live to
        /// finish can be cleared away.
        var unfinished: @MainActor () -> String? = { UserDefaults.standard.string(forKey: "tourFileUnfinishedProject") }
        var setUnfinished: @MainActor (String?) -> Void = { UserDefaults.standard.set($0, forKey: "tourFileUnfinishedProject") }
    }

    @Published private(set) var stage: Stage = .idle
    private var seams: Seams
    /// What has been saved of the tour being added, until its persona is.
    private var pending: (review: Review, id: String, newIds: [String: String], asSecondCopy: Bool)?

    init(seams: Seams = Seams()) { self.seams = seams }

    /// Takes the app's own stores, and clears the documents of a tour whose saving was cut short.
    func connect(_ seams: Seams) {
        self.seams = seams
        settleUnfinishedUpdate()
        guard let id = seams.unfinished() else { return }
        if !seams.personas().contains(where: { $0.id == id }) { seams.removeDocuments(id) }
        seams.setUnfinished(nil)
    }

    // MARK: - Opening

    /// Whether a file handed to the app is a tour, by its name.
    static func isTourFile(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == TourFile.fileExtension
    }

    /// Whether a `.json` handed to the app is a tour or project: one an earlier version sent, or a
    /// tour file a messenger renamed. A file too large to look at is judged by its name.
    static func isProjectJSON(_ url: URL) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == "json" else { return false }
        if url.lastPathComponent.lowercased().hasSuffix(".ogproject.json") { return true }
        guard fileSize(url) <= TourFile.Limit.bytes, let data = read(url),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        if let format = root["format"] as? String { return format.hasPrefix(TourFile.formatName) }
        return root["persona"] is [String: Any] && root["documents"] is [Any]
    }

    /// A project that isn't a tour may be larger than a tour: its documents can be whole manuals.
    private static let largestProject = 50 * 1024 * 1024

    /// Reads a file and raises its review, or says why not. `onProject` takes a project that isn't
    /// a tour, as Personas › Import does; without it, such a file is sent there.
    func open(_ url: URL, onProject: ((ProjectBundle) -> Void)? = nil) {
        // Sized before it is read, so a huge file is never pulled into memory.
        guard Self.fileSize(url) <= (onProject == nil ? TourFile.Limit.bytes : Self.largestProject) else {
            return finish(url, .refused(TourFileCodec.Refusal.tooLarge.sentence))
        }
        guard let data = Self.read(url) else {
            return finish(url, .refused(String(localized: "That file couldn't be opened.")))
        }
        switch Self.contents(of: data) {
        case .failure(let refusal):
            finish(url, .refused(refusal.sentence))
        case .success(.project(let bundle)):
            if let onProject {
                finish(url, stage)
                onProject(bundle)
            } else {
                finish(url, .refused(String(localized: "This file is a project, not a tour. To add it, use Import project in Settings › Assistant › Personas.")))
            }
        case .success(.tour(let tour)):
            finish(url, reviewStage(for: tour))
        }
    }

    enum FileContents: Equatable {
        case tour(ReceivedTour)
        case project(ProjectBundle)
    }

    /// What a file's bytes hold: a tour, from this version or an earlier one, or a plain project.
    nonisolated static func contents(of data: Data) -> Result<FileContents, TourFileCodec.Refusal> {
        switch TourFileCodec.decode(data) {
        case .success(let file):
            return .success(.tour(ReceivedTour(file)))
        case .failure(.notATour):
            let bundle: ProjectBundle
            do {
                bundle = try ProjectBundleCodec.decode(data)
            } catch is ProjectBundleCodec.CodecError {
                return .failure(.newerVersion)
            } catch {
                return .failure(.notATour)
            }
            guard bundle.persona.tour != nil else { return .success(.project(bundle)) }
            guard data.count <= TourFile.Limit.bytes else { return .failure(.tooLarge) }
            return ReceivedTour.fromOlderFile(bundle).map(FileContents.tour)
        case .failure(let refusal):
            return .failure(refusal)
        }
    }

    private func reviewStage(for tour: ReceivedTour) -> Stage {
        if let refusal = seams.refusal() { return .refused(refusal.sentence) }
        let personas = seams.personas()
        // A signed tour is its issuer's, so a file anyone could have written is never taken for one.
        let existing = personas.first { persona in
            guard let identity = tour.identity, let plan = persona.tour, !TourLock.isSigned(plan) else { return false }
            return plan.share?.tourId == identity.tourId
        }
        var review = Review(tour: tour, existing: existing.map { Existing(id: $0.id, name: $0.name) },
                            wakePhrase: wakePhrase(named: tour.name), canAnswer: seams.canAnswer())
        if let existing, let plan = existing.tour {
            switch TourUpdate.standing(of: tour, against: plan, documents: seams.documents(existing.id)) {
            case .same: break
            case .newerHere: review.isNewerHere = true
            case .update(let update): review.update = update
            }
        } else if let id = formerProject(of: tour) {
            review.returning = seams.conversations(id)
        }
        return .review(review)
    }

    /// The project a removed tour had, while conversations here still belong to it and nothing else
    /// has taken its place.
    private func formerProject(of tour: ReceivedTour) -> String? {
        guard let tourId = tour.identity?.tourId, let id = seams.removedProject(tourId),
              !seams.personas().contains(where: { $0.id == id }), seams.conversations(id) > 0 else { return nil }
        return id
    }

    private func finish(_ url: URL, _ next: Stage) {
        // A tour half saved is finished or removed first; a file opened meanwhile doesn't replace it.
        if !isBusy { stage = next }
        OpenedFileCopy.discard(url)
    }

    /// Whether documents are saved, or being saved, that no tour holds yet.
    var isBusy: Bool {
        switch stage {
        case .saving, .partlySaved: return true
        case .idle, .review, .refused, .added, .updated, .notUpdated: return false
        }
    }

    /// "hey rome" for a tour called Rome, or nil when something here already answers to it.
    private func wakePhrase(named name: String) -> String? {
        let phrase = Persona.makeTour(named: name, modelId: "").wakePhrase
        let taken = seams.personas().flatMap(\.allPhrases) + seams.appWakePhrases()
        return taken.contains { $0.lowercased() == phrase } ? nil : phrase
    }

    // MARK: - Adding

    /// Saves the tour under review: its documents first, then the tour. A document that can't be
    /// saved stops short of the tour and asks (`keepTheRest`, `removeWhatWasSaved`).
    func add() async {
        guard case .review(let review) = stage else { return }
        // The setting may have changed while the review was open.
        if let refusal = seams.refusal() { stage = .refused(refusal.sentence); return }
        // A tour that was here before takes its old id, which its conversations still carry.
        let id = (review.existing == nil ? formerProject(of: review.tour) : nil) ?? seams.newId()
        let documents = review.tour.documents
        stage = .saving(done: 0, total: documents.count)
        seams.setUnfinished(id)
        var newIds: [String: String] = [:]
        var failed: [String] = []
        for (index, document) in documents.enumerated() {
            if let saved = await seams.ingest(document, id) { newIds[document.id] = saved } else { failed.append(document.name) }
            stage = .saving(done: index + 1, total: documents.count)
        }
        pending = (review, id, newIds, review.existing != nil)
        if failed.isEmpty { addTour() } else { stage = .partlySaved(Partial(failed: failed, saved: newIds.count)) }
    }

    /// Adds the tour without the documents that couldn't be saved.
    func keepTheRest() {
        guard case .partlySaved = stage else { return }
        addTour()
    }

    /// Takes away the documents that were saved. No tour was added.
    func removeWhatWasSaved() {
        guard case .partlySaved = stage, let pending else { return }
        seams.removeDocuments(pending.id)
        seams.setUnfinished(nil)
        self.pending = nil
        stage = .idle
    }

    private func addTour() {
        guard let pending else { return }
        let tour = pending.review.tour
        var persona = Persona.makeTour(named: tour.name, modelId: seams.modelId(), id: pending.id)
        // Asked again: another persona may have taken the phrase since the review opened.
        persona.wakePhrase = wakePhrase(named: tour.name) ?? ""
        persona.tour = tour.plan(newIds: pending.newIds, asSecondCopy: pending.asSecondCopy)
        // The sender's tour, whichever copy: an import never joins it (Plan NZ P6).
        persona.tour?.receivedOn = seams.now()
        seams.addPersona(persona)
        if let tourId = persona.tour?.share?.tourId { seams.forgetRemoved(tourId) }
        seams.setUnfinished(nil)
        self.pending = nil
        stage = .added(Added(id: persona.id, name: persona.name, documents: pending.newIds.count,
                             canAnswer: seams.canAnswer()))
    }

    // MARK: - Updating

    /// Brings the file under review into the tour already here. The new documents are saved first,
    /// then the tour is switched, then the documents it replaced are forgotten, so a document that
    /// can't be saved leaves everything as it was.
    func update(_ mode: TourUpdate.Mode) async {
        guard case .review(let review) = stage, let existing = review.existing, let listed = review.update,
              let identity = review.tour.identity else { return }
        // Looked at again: the tour can be opened and changed from the review. If it was, the review
        // starts over with what is true now.
        let now = reviewStage(for: review.tour)
        guard now == .review(review), let plan = plan(of: existing.id) else { stage = now; return }
        let held = seams.documents(existing.id)
        let update = mode == .keepingMine ? listed : TourUpdate.make(from: review.tour, onto: plan, documents: held, mode: mode)

        stage = .saving(done: 0, total: update.incoming.count)
        seams.setUnfinishedUpdate(.init(projectId: existing.id, version: identity.version,
                                        before: held.map(\.id), outgoing: update.outgoing))
        var ids: [String: String] = [:]
        for (index, incoming) in update.incoming.enumerated() {
            guard let saved = await seams.ingest(incoming.document, existing.id) else { return undo(ids) }
            ids[incoming.token] = saved
            stage = .saving(done: index + 1, total: update.incoming.count)
        }
        guard let latest = self.plan(of: existing.id) else { return undo(ids) }
        var updated = update.plan(savedAs: ids)
        // The person may have moved on a stop while the documents were being saved.
        if latest.currentStopId != plan.currentStopId, updated.stops.contains(where: { $0.id == latest.currentStopId }) {
            updated.currentStopId = latest.currentStopId
            updated.handMovedOn = latest.handMovedOn
        }
        seams.saveTour(updated, existing.id)
        update.outgoing.forEach(seams.forgetDocument)
        seams.setUnfinishedUpdate(nil)
        let problem = await keepCalendarInStep(update, tour: existing)
        stage = .updated(Added(id: existing.id, name: existing.name, documents: update.incoming.count,
                               canAnswer: seams.canAnswer(), calendarProblem: problem))
    }

    /// Changes the events of bookings the update changed or removed, and gives what went wrong. An event
    /// the person had taken out of the calendar isn't put back.
    private func keepCalendarInStep(_ update: TourUpdate, tour: Existing) async -> String? {
        guard !update.changedEvents.isEmpty || !update.removedEvents.isEmpty else { return nil }
        let result = await seams.keepCalendarInStep(update.changedEvents, update.removedEvents, tour.name)
        if !result.gone.isEmpty, var plan = plan(of: tour.id) {
            result.gone.forEach { plan.setCalendarEvent(nil, forBooking: $0) }
            seams.saveTour(plan, tour.id)
        }
        return result.failed == 0 ? nil
            : String(localized: "The bookings were updated, but some of their events in your calendar couldn't be.")
    }

    private func plan(of id: String) -> TourPlan? { seams.personas().first { $0.id == id }?.tour }

    private func undo(_ saved: [String: String]) {
        saved.values.forEach(seams.forgetDocument)
        seams.setUnfinishedUpdate(nil)
        stage = .notUpdated
    }

    /// Finishes or takes back an update the app didn't live to finish. The tour says which: once it
    /// is switched it knows the version that was coming in and holds none of the replaced documents.
    private func settleUnfinishedUpdate() {
        guard let unfinished = seams.unfinishedUpdate() else { return }
        if let plan = plan(of: unfinished.projectId) {
            // Both are asked: a tour put back as it once was brings in a version it already knew.
            let holdsReplaced = unfinished.outgoing.contains { plan.share?.documentIds[$0] != nil }
            let switched = plan.share?.knows(unfinished.version) == true && !holdsReplaced
            let spare = switched ? unfinished.outgoing
                : seams.documents(unfinished.projectId).map(\.id).filter { !unfinished.before.contains($0) }
            spare.forEach(seams.forgetDocument)
        }
        seams.setUnfinishedUpdate(nil)
    }

    /// Closes the sheet. While documents are saved and the tour isn't, there is nothing to go back
    /// to, so this does nothing: the person keeps the rest or removes it.
    func dismiss() {
        guard !isBusy else { return }
        stage = .idle
    }

    // MARK: - Files

    private static func fileSize(_ url: URL) -> Int {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    }

    private static func read(_ url: URL) -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try? Data(contentsOf: url)
    }
}

extension TourFileService.Seams {
    /// The app's own documents, conversations and saved personas.
    @MainActor
    static func live(store: DocumentStore, conversations: ConversationStore, calendar: BookingCalendarStoring,
                     saveTour: @escaping @MainActor (TourPlan, String) -> Void) -> TourFileService.Seams {
        var seams = TourFileService.Seams()
        seams.ingest = { document, namespace in
            await store.ingest(name: document.name, text: document.text, sourceType: document.sourceType,
                               namespace: namespace)?.id
        }
        seams.removeDocuments = { store.clear(namespace: $0) }
        seams.documents = { namespace in
            // Every one of them, even one with no text to rebuild: left out, it would read as removed.
            store.list(namespace: namespace).map { ref in
                TourSending.Source(id: ref.id, name: ref.name, sourceType: ref.sourceType,
                                   text: store.reconstructedText(documentId: ref.id) ?? store.fullText(documentId: ref.id) ?? "")
            }
        }
        seams.forgetDocument = { store.forget(documentId: $0) }
        seams.saveTour = saveTour
        seams.keepCalendarInStep = { changed, removed, name in
            await BookingCalendar.keepInStep(changed: changed, removed: removed, tourName: name, in: calendar)
        }
        seams.conversations = { conversations.threads(forPersona: $0).count }
        return seams
    }
}

extension TourFileService {
    /// Whether the model in use could answer a question now. Every phone lists Apple Intelligence
    /// as a saved model, but not every phone can run it.
    static var activeModelCanAnswer: Bool {
        guard let model = Config.activeModel else { return false }
        if model.llmProvider == .appleOnDevice { return FirstRunDefaults.appleIntelligenceAvailable }
        return ScenarioToolOffer.modelCanAnswer(provider: model.llmProvider, apiKey: model.apiKey, baseURL: model.baseURL,
                                                accountConnected: XAIOAuthService.shared.isConnected)
    }
}

extension ProjectBundle {
    /// A project that isn't a tour, made to use this phone's own AI: its sender's model id means
    /// nothing here, and neither does a prompt of theirs that was never sent (Plan OG).
    func usingThisPhone(modelId: String, presetIds: Set<String>) -> ProjectBundle {
        var copy = self
        copy.persona.modelId = modelId
        if !copy.persona.presetId.isEmpty, !presetIds.contains(copy.persona.presetId) { copy.persona.presetId = "preset-default" }
        return copy
    }
}
