import Foundation
import UIKit

/// Keeps every vault's manuals on Field Assist's embedding model (Plan IV P4).
///
/// Field Assist searches manuals with the contextual model while "Smarter manual search" is on —
/// the default — and its asset is on the device. The asset may not be there yet: it downloads from
/// Apple on first use, and a phone offline or a failed request leaves it missing. Until it lands,
/// a vault indexes and answers with the standard model and stays searchable; when it lands, or
/// when the setting changes either way, each vault is re-indexed once in the background
/// (`DocumentStore.upgradeVaultEmbeddings`). The index that answers is untouched until the new one
/// is complete, a run the app leaves behind carries on from where it stopped, and progress shows
/// where every other index's does (`VaultIndexingMonitor`).
///
/// **A model that goes missing.** The asset, or loading it, can also fail on a phone whose vaults
/// are already on that model. A vault on a better index is then held there (`ManualModelHold`):
/// the asset is asked for first, everything that isn't held is brought up to date meanwhile, and
/// the model is looked for again with growing waits. Only once it has been missing for
/// `fallbackGrace`, across launches, is a held vault moved to the next model down, and that too
/// stops when the model comes back, with the index that answers untouched.
///
/// **A live turn comes first.** Re-indexing stops at the next passage when a turn starts, gives up
/// the vault's lock and the background time, and waits for the turn to end **without** them: the
/// turn may call a tool that needs the same lock. Nothing here may wait for a turn while holding it.
///
/// **Per script (Plan JY P1).** A vault's manuals in another script — Cyrillic, Arabic, Urdu, CJK
/// — are on that script's own model instead, and each script is its own index: an English and a
/// Chinese manual in one library each keep the index that answers for them until their own new
/// one is complete. A manual whose script's model is not on the phone has no vectors and is
/// searched by its words; when the model lands (`ScriptModelAssets.onArrival` calls `start`),
/// the next pass embeds it. The script models come from the store (`scriptEmbedder(for:)`).
@MainActor
final class VaultEmbeddingUpgrade {

    static let shared = VaultEmbeddingUpgrade()

    /// Everything this reads or waits on. The tests pass their own to an instance of their own.
    @MainActor
    struct Seams {
        /// The model chosen, by the wearer or by an organisation's pin.
        var choice: () -> ManualSearchModel = {
            .effective(Config.fieldAssistManualSearchModel, searchModelInstalled: SearchModelRuntime.isInstalled)
        }
        /// The model a vault should be on now: the chosen one, or the best that is ready.
        var target: () -> Embedder = { Embedder.fieldAssist() }
        /// Why a choice's own model can't be used now; nil when it can.
        var unavailability: (ManualSearchModel) -> EmbeddingUnavailability? = {
            switch $0 {
            case .standard: return nil
            case .smarter: return NLContextualBackend.unavailability(for: .english)
            case .searchTrained: return SearchModelRuntime.unavailability
            }
        }
        /// Loads the chosen model or asks for its asset. May never return (a phone offline).
        var prepareAssets: () async -> Void = { await Embedder.prepareFieldAssistAssets() }
        var loadMissing: () -> ManualModelHold.Missing? = MissingModelDefaults.load
        var saveMissing: (ManualModelHold.Missing?) -> Void = MissingModelDefaults.save
        var now: () -> Date = { Date() }
        /// Returns early when its task is cancelled.
        var sleep: (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
        /// Whether a turn is under way. The app sets it, without being retained by it.
        var isTurnLive: () -> Bool = { false }
        var isOnScreen: () -> Bool = { UIApplication.shared.applicationState != .background }
    }

    var seams: Seams

    /// How often a pass onto a model below the chosen one looks for a better one.
    static let arrivalCheckInterval: TimeInterval = 30
    /// How often a pause looks for the end of the turn.
    static let turnCheckInterval: TimeInterval = 0.25
    /// A request for the asset still unanswered after this long is made again.
    static let requestRenewal: TimeInterval = 10 * 60

    private var running: Task<Void, Never>?
    private var generation = 0
    private var request: (id: UUID, choice: ManualSearchModel, at: Date, task: Task<Void, Never>)?
    private let retryWait = WakeableWait()
    /// What was last logged, so each line is logged once per change.
    private var loggedMissing: (model: ManualSearchModel, reason: EmbeddingUnavailability)?
    private var loggedHeld = 0

    init(seams: Seams? = nil) {
        self.seams = seams ?? Seams()
    }

    // MARK: - Starting

    static func start(store: DocumentStore) {
        shared.start(store: store)
    }

    /// Bring every installed vault onto the target model — at launch, when the setting changes,
    /// and when the model's asset arrives. A run already going is superseded: it stops at its next
    /// chunk or at once if it is waiting, keeping what it built, and the new run carries on.
    @discardableResult
    func start(store: DocumentStore,
               manifests: @escaping () -> [VaultManifest] = { VaultImporter.installedManifests() },
               monitor: VaultIndexingMonitor? = nil) -> Task<Void, Never> {
        let monitor = monitor ?? .shared
        stop()
        let mine = generation
        let task = Task { @MainActor [weak self, weak store] in
            guard let self else { return }
            await self.follow(store: { store }, manifests: manifests, monitor: monitor) {
                self.generation == mine && !Task.isCancelled
            }
        }
        running = task
        return task
    }

    /// Stop the run under way, if there is one.
    func stop() {
        generation += 1
        running?.cancel()
        running = nil
    }

    /// Ask for the chosen model now if it is missing. At launch this comes before the location
    /// migration `start` waits for, so a launch cut short has still asked.
    func requestMissingModel() async {
        let choice = seams.choice()
        let reason = seams.unavailability(choice)
        note(choice, unavailable: reason)
        if reason != nil { await askForModel(choice) }
    }

    // MARK: - Following the chosen model

    /// Runs a pass whenever there is something for one to do, until the chosen model is here and
    /// every vault has been brought onto it.
    private func follow(store: () -> DocumentStore?, manifests: () -> [VaultManifest],
                        monitor: VaultIndexingMonitor, isCurrent: @escaping () -> Bool) async {
        var attempt = 0
        var passedTag: String?
        var outcomes: [String: DocumentStore.UpgradeOutcome] = [:]
        while isCurrent() {
            let choice = seams.choice()
            let reason = seams.unavailability(choice)
            note(choice, unavailable: reason)
            // With no vault on a model (no manuals), asking once is enough.
            let hasNothingToKeep = attempt > 0 && outcomes.isEmpty
            if reason != nil, !hasNothingToKeep { await askForModel(choice) }

            let model = seams.target()
            let held = Self.heldCount(outcomes)
            // `attempt > 0`: this run has asked for the model and looked for it again, past the
            // minute a failed load is held for, even when the grace ran out before launch.
            let fallsBack = reason != nil && held > 0 && attempt > 0 && graceLeft(choice) <= 0
            if fallsBack || model.version.tag != passedTag {
                guard let store = store() else { return }
                if fallsBack {
                    PrivacyLog.store(.ragDocuments, .reindexFellBack, count: held,
                                     detail: PrivacyToken(DocumentStore.modelClass(model.modelId)))
                    loggedHeld = 0
                }
                passedTag = model.version.tag
                var betterArrived = false
                var lastLook = seams.now()
                outcomes = await run(store: store, manifests: manifests(), monitor: monitor, target: model,
                                     holdingFor: fallsBack ? nil : choice) {
                    guard isCurrent(), !betterArrived else { return false }
                    // Looking may load a model on the main thread, so never during a turn.
                    if reason != nil, abs(self.seams.now().timeIntervalSince(lastLook)) >= Self.arrivalCheckInterval,
                       !self.seams.isTurnLive() {
                        lastLook = self.seams.now()
                        betterArrived = Self.isBetter(self.seams.target(), than: model)
                    }
                    return !betterArrived
                }
                guard isCurrent() else { return }
                if betterArrived {
                    passedTag = nil
                    continue
                }
                noteHeld(Self.heldCount(outcomes), choice: choice)
            }
            // With no manuals, wait only for the request already made, so the first one imported
            // is indexed with the model it brings.
            guard reason != nil, !(hasNothingToKeep && request == nil) else { return }

            let delay = ManualModelHold.retryDelay(
                attempt: attempt, untilFallback: Self.heldCount(outcomes) > 0 ? graceLeft(choice) : nil)
            // The wait ends early when the request does. If that brought nothing, wait again in
            // full: a load it tried and failed is held for a minute.
            var wokenByRequest = true
            while wokenByRequest, isCurrent(),
                  seams.unavailability(choice) != nil, seams.target().version.tag == passedTag {
                wokenByRequest = await retryWait.sleep(delay, using: seams.sleep)
                await waitForTurnToEnd(while: isCurrent)
            }
            attempt += 1
        }
    }

    private static func heldCount(_ outcomes: [String: DocumentStore.UpgradeOutcome]) -> Int {
        outcomes.values.filter { $0 == .held }.count
    }

    private static func isBetter(_ model: Embedder, than other: Embedder) -> Bool {
        guard let family = ManualSearchModel(modelId: model.modelId),
              let otherFamily = ManualSearchModel(modelId: other.modelId) else { return false }
        return otherFamily < family
    }

    /// Ask for the chosen model without waiting for the answer: a request can hang on a phone
    /// offline. Returns once the request has been made, so it comes before any re-indexing. One
    /// request at a time, whichever run made it.
    private func askForModel(_ choice: ManualSearchModel) async {
        if let request, request.choice == choice,
           abs(seams.now().timeIntervalSince(request.at)) < Self.requestRenewal { return }
        request?.task.cancel()
        let id = UUID()
        let prepare = seams.prepareAssets
        await withCheckedContinuation { made in
            let task = Task { @MainActor [weak self] in
                made.resume()
                await prepare()
                guard let self, self.request?.id == id else { return }
                self.request = nil
                self.retryWait.wake()
            }
            request = (id, choice, seams.now(), task)
        }
    }

    private func graceLeft(_ choice: ManualSearchModel) -> TimeInterval {
        guard let missing = seams.loadMissing(), missing.model == choice else { return ManualModelHold.fallbackGrace }
        return ManualModelHold.fallbackGrace - seams.now().timeIntervalSince(missing.since)
    }

    /// Keep the record of how long the chosen model has been missing, and log what changed.
    private func note(_ choice: ManualSearchModel, unavailable reason: EmbeddingUnavailability?) {
        let earlier = seams.loadMissing()
        guard let reason else {
            loggedMissing = nil
            if let earlier {
                seams.saveMissing(nil)
                if earlier.model == choice {
                    PrivacyLog.store(.ragDocuments, .modelArrived, detail: PrivacyToken(choice.logLabel),
                                     durationMs: Int(seams.now().timeIntervalSince(earlier.since) * 1000))
                }
            }
            noteHeld(0, choice: choice)
            return
        }
        let missing = ManualModelHold.recording(earlier, missing: choice, at: seams.now())
        if missing != earlier { seams.saveMissing(missing) }
        if loggedMissing?.model != choice || loggedMissing?.reason != reason {
            loggedMissing = (choice, reason)
            PrivacyLog.store(.ragDocuments, .modelUnavailable,
                             detail: PrivacyToken("\(choice.logLabel).\(reason.rawValue)"))
        }
    }

    private func noteHeld(_ count: Int, choice: ManualSearchModel) {
        guard count != loggedHeld else { return }
        PrivacyLog.store(.ragDocuments, count > 0 ? .reindexHeld : .reindexReleased,
                         count: count > 0 ? count : loggedHeld, detail: PrivacyToken(choice.logLabel))
        loggedHeld = count
    }

    // MARK: - One pass

    /// One pass over the vaults onto `target` (the model a vault should be on now, unless given).
    /// A Latin index better than it is held when `holdingFor`, the chosen model, says so; nil
    /// holds none. Returns each vault's outcome: the Latin index's under the vault's id, and
    /// another script's under `outcomeKey(vaultId:script:)`.
    @discardableResult
    func run(store: DocumentStore, manifests: [VaultManifest], monitor: VaultIndexingMonitor,
             target chosen: Embedder? = nil, holdingFor choice: ManualSearchModel? = nil,
             shouldContinue: @escaping () -> Bool = { true }) async -> [String: DocumentStore.UpgradeOutcome] {
        let model = chosen ?? seams.target()
        store.fieldAssistEmbedder = model
        var outcomes: [String: DocumentStore.UpgradeOutcome] = [:]
        for manifest in manifests where manifest.hasDocuments {
            let namespace = DocumentStore.vaultNamespace(manifest.id)
            await waitForTurnToEnd(while: shouldContinue)
            guard store.documentCount(namespace: namespace) > 0, shouldContinue() else { continue }
            let scripts = store.embeddingScripts(namespace: namespace)
            // Latin first, exactly as before; then each other script whose model is here. A
            // script whose model is not is left by its words until the model lands.
            var targets: [(script: EmbeddingScript, model: Embedder)] = scripts.contains(.latin) ? [(.latin, model)] : []
            for script in scripts where script != .latin {
                if let scriptModel = store.scriptEmbedder(for: script) { targets.append((script, scriptModel)) }
            }
            for (script, target) in targets {
                await waitForTurnToEnd(while: shouldContinue)
                guard shouldContinue() else { break }
                let key = Self.outcomeKey(vaultId: manifest.id, script: script)
                let serving = store.servingVersionTag(namespace: namespace, script: script)
                if script == .latin, let choice, ManualModelHold.keeps(
                    serving: EmbeddingVersion(tag: serving).flatMap { ManualSearchModel(modelId: $0.modelId) },
                    target: ManualSearchModel(modelId: target.modelId), choice: choice) {
                    outcomes[key] = .held
                    continue
                }
                let progress = store.upgradeProgress(namespace: namespace, script: script, targetTag: target.version.tag)
                guard progress.done < progress.total || serving != target.version.tag else {
                    outcomes[key] = .current
                    continue
                }
                outcomes[key] = await reindex(manifest, namespace: namespace, script: script, to: target,
                                              store: store, monitor: monitor, shouldContinue: shouldContinue)
            }
        }
        return outcomes
    }

    /// One vault's index under `script`, stopping for each live turn and carrying on after it.
    ///
    /// The lock and the background time are held only inside the loop's `withLock`, and the wait
    /// for a turn is only ever outside it. A quiet spell always gets at least one passage: it
    /// starts with the turn found over, and the next look is after that passage.
    private func reindex(_ manifest: VaultManifest, namespace: String, script: EmbeddingScript, to target: Embedder,
                         store: DocumentStore, monitor: VaultIndexingMonitor,
                         shouldContinue: @escaping () -> Bool) async -> DocumentStore.UpgradeOutcome {
        let queue = DocumentStore.UpgradeQueue()
        let offMain = target.embedsPassagesOffMainThread
        var isPaused = false
        while true {
            await waitForTurnToEnd(while: shouldContinue)
            var stoppedForTurn = false
            let mayEmbed = { () -> Bool in
                guard shouldContinue() else { return false }
                stoppedForTurn = self.seams.isTurnLive()
                return !stoppedForTurn
            }
            let outcome: DocumentStore.UpgradeOutcome = await VaultOperationLock.withLock(manifest.id) {
                // The lock may have taken a while to come.
                guard mayEmbed() else { return .interrupted(done: queue.done, total: queue.total) }
                if isPaused {
                    isPaused = false
                    PrivacyLog.store(.ragDocuments, .reindexResumed, count: queue.done, total: queue.total)
                }
                monitor.begin(vaultId: manifest.id, titles: manifest.documents.map(\.title))
                let background = monitor.backgroundTasks.begin(name: "Indexing manuals")
                defer {
                    monitor.backgroundTasks.end(background)
                    monitor.end(vaultId: manifest.id)
                }
                return await store.upgradeVaultEmbeddings(
                    namespace: namespace, script: script, to: target, queue: queue,
                    progress: { title, done, total in
                        monitor.progress(vaultId: manifest.id, title: title, completed: done, total: total)
                    },
                    rest: { [weak self] passage in
                        await self?.rest(after: passage, embedsOffMainThread: offMain, while: shouldContinue)
                    },
                    shouldContinue: mayEmbed)
            }
            guard stoppedForTurn, shouldContinue() else { return outcome }
            if !isPaused, queue.total > 0 {
                isPaused = true
                PrivacyLog.store(.ragDocuments, .reindexPaused, count: queue.done, total: queue.total)
            }
        }
    }

    /// Never call this while holding a vault's lock.
    private func waitForTurnToEnd(while shouldContinue: () -> Bool) async {
        while seams.isTurnLive(), shouldContinue() {
            await seams.sleep(Self.turnCheckInterval)
        }
    }

    func rest(after passage: TimeInterval, embedsOffMainThread: Bool, while shouldContinue: () -> Bool) async {
        let total = ReindexRest.seconds(afterPassage: passage, onScreen: seams.isOnScreen(),
                                        embedsOffMainThread: embedsOffMainThread)
        for slice in ReindexRest.slices(of: total) {
            guard !seams.isTurnLive(), shouldContinue() else { return }
            await seams.sleep(slice)
        }
    }

    /// The key a run's outcome for one vault's index under `script` is returned by: the vault's
    /// id for Latin, as before, and `id#script` for any other.
    nonisolated static func outcomeKey(vaultId: String, script: EmbeddingScript) -> String {
        script == .latin ? vaultId : "\(vaultId)#\(script.rawValue)"
    }
}

/// Where `ManualModelHold.Missing` is kept between launches: two plain preferences.
enum MissingModelDefaults {
    private static let modelKey = "manualSearchModelMissing"
    private static let sinceKey = "manualSearchModelMissingSince"

    static func load() -> ManualModelHold.Missing? { load(from: .standard) }
    static func save(_ missing: ManualModelHold.Missing?) { save(missing, to: .standard) }

    static func load(from defaults: UserDefaults) -> ManualModelHold.Missing? {
        guard let model = defaults.string(forKey: modelKey).flatMap(ManualSearchModel.init(rawValue:)),
              let since = defaults.object(forKey: sinceKey) as? Double else { return nil }
        return .init(model: model, since: Date(timeIntervalSince1970: since))
    }

    static func save(_ missing: ManualModelHold.Missing?, to defaults: UserDefaults) {
        defaults.set(missing?.model.rawValue, forKey: modelKey)
        defaults.set(missing?.since.timeIntervalSince1970, forKey: sinceKey)
    }
}
