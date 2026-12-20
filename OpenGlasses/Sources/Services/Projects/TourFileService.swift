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
        var modelId: @MainActor () -> String = { Config.activeModelId }
        var canAnswer: @MainActor () -> Bool = { TourFileService.activeModelCanAnswer }
        var ingest: @MainActor (ReceivedTour.Document, _ namespace: String) async -> String? = { _, _ in nil }
        var removeDocuments: @MainActor (_ namespace: String) -> Void = { _ in }
        var addPersona: @MainActor (Persona) -> Void = { Config.addPersona($0) }
        var newId: @MainActor () -> String = { UUID().uuidString }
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
        return .review(Review(tour: tour, existing: existing.map { Existing(id: $0.id, name: $0.name) },
                              wakePhrase: wakePhrase(named: tour.name), canAnswer: seams.canAnswer()))
    }

    private func finish(_ url: URL, _ next: Stage) {
        // A tour half saved is finished or removed first; a file opened meanwhile doesn't replace it.
        if !isBusy { stage = next }
        Self.discardInboxCopy(url)
    }

    /// Whether documents are saved, or being saved, that no tour holds yet.
    var isBusy: Bool {
        switch stage {
        case .saving, .partlySaved: return true
        case .idle, .review, .refused, .added: return false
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
        let id = seams.newId()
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
        seams.addPersona(persona)
        seams.setUnfinished(nil)
        self.pending = nil
        stage = .added(Added(id: persona.id, name: persona.name, documents: pending.newIds.count,
                             canAnswer: seams.canAnswer()))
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

    /// The system copies an opened file into `Documents/Inbox`. The tour is what is kept, and only
    /// once it is added; the copy never is.
    private static func discardInboxCopy(_ url: URL) {
        guard url.deletingLastPathComponent().lastPathComponent == "Inbox",
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              url.standardizedFileURL.path.hasPrefix(documents.standardizedFileURL.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

extension TourFileService.Seams {
    /// The app's own document store and saved personas.
    @MainActor
    static func live(store: DocumentStore) -> TourFileService.Seams {
        var seams = TourFileService.Seams()
        seams.ingest = { document, namespace in
            await store.ingest(name: document.name, text: document.text, sourceType: document.sourceType,
                               namespace: namespace)?.id
        }
        seams.removeDocuments = { store.clear(namespace: $0) }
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
                                                accountConnected: ClaudeOAuthService.shared.isConnected
                                                    || XAIOAuthService.shared.isConnected)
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
