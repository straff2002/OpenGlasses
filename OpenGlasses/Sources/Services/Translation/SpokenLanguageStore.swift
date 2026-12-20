import Foundation
import Speech
import Translation

/// The languages captions can listen for, which of them are on this phone, and their downloads
/// (Plan OH P0). Apple supplies and stores the models: nothing is hosted by the app, and no audio
/// or text leaves the phone for any of it.
@MainActor
final class SpokenLanguageStore: ObservableObject {
    static let shared = SpokenLanguageStore()

    @Published private(set) var languages: [SpokenLanguage] = []
    @Published private(set) var loaded = false
    /// How far each download has got, 0 to 1.
    @Published private(set) var progress: [String: Double] = [:]
    @Published var failure: String?

    private static let installedKey = "spokenLanguagesInstalled"
    private let defaults: UserDefaults

    private enum DownloadError: Error { case full }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Languages whose speech model was here when last looked. Remembered, so a caption session can
    /// choose its route without waiting; the recogniser checks again as it starts.
    var installedIds: Set<String> { Set(defaults.stringArray(forKey: Self.installedKey) ?? []) }

    func isInstalled(_ id: String) -> Bool { installedIds.contains(id) }

    /// A model that turned out not to be here.
    func noteMissing(_ id: String) { setInstalled(installedIds.subtracting([id])) }

    private func setInstalled(_ ids: Set<String>) { defaults.set(ids.sorted(), forKey: Self.installedKey) }

    /// At launch, only for someone who listens for a language: the look costs a question to the
    /// system for every language it has.
    func refreshIfUsed(tours: [TourPlan]) async {
        let used = Config.heardLanguage != nil || !installedIds.isEmpty
            || tours.contains { $0.spokenLanguage != nil || $0.stops.contains { $0.spokenLanguage != nil } }
        if used { await refresh() }
    }

    func refresh() async {
        var speech: [String] = []
        var installed = Set<String>()
        for locale in await DictationTranscriber.supportedLocales {
            speech.append(locale.identifier(.bcp47))
        }
        if SpeechTranscriber.isAvailable {
            for locale in await SpeechTranscriber.supportedLocales { speech.append(locale.identifier(.bcp47)) }
        }
        speech = Array(Set(speech)).sorted()
        for id in speech where await SpeechAnalyzerCaptionEngine.listener(for: Locale(identifier: id))?.installed == true {
            installed.insert(id)
        }
        let translatable = await LanguageAvailability().supportedLanguages.map(\.maximalIdentifier)
        setInstalled(installed)
        languages = SpokenLanguageCatalog.languages(speech: speech, translatable: translatable,
                                                    installed: installed, downloading: Set(progress.keys))
        loaded = true
    }

    /// Downloads a language's speech model. Returns whether it is on the phone afterwards.
    @discardableResult
    func download(_ id: String) async -> Bool {
        guard progress[id] == nil else { return false }
        failure = nil
        progress[id] = 0
        defer { progress[id] = nil }
        markState(id, .downloading)
        do {
            guard let listener = await SpeechAnalyzerCaptionEngine.listener(for: Locale(identifier: id)) else {
                throw SpeechAnalyzerCaptionEngine.EngineError.localeUnsupported
            }
            let reserved = await AssetInventory.reservedLocales
            if reserved.count >= AssetInventory.maximumReservedLocales,
               !reserved.contains(where: { $0.identifier(.bcp47) == listener.locale.identifier(.bcp47) }) {
                throw DownloadError.full
            }
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [listener.module]) {
                let watched = request.progress
                let watcher = Task { @MainActor [weak self] in
                    while !Task.isCancelled {
                        if self?.progress[id] != nil { self?.progress[id] = watched.fractionCompleted }
                        try? await Task.sleep(nanoseconds: 300_000_000)
                    }
                }
                defer { watcher.cancel() }
                try await request.downloadAndInstall()
            }
            setInstalled(installedIds.union([id]))
            markState(id, .installed)
            return true
        } catch {
            PrivacyLog.speech(.liveTranslation, .assetsFailed, language: PrivacyToken(id), error: SafeErrorSummary(error))
            markState(id, .available)
            if case DownloadError.full = error {
                failure = String(localized: "This phone can't hold another language for captions. Remove one first.")
                return false
            }
            failure = String(localized: "\(SpokenLanguageCatalog.name(id)) couldn't be downloaded. Check your connection and free space, then try again.")
            return false
        }
    }

    /// Gives a language's model back to the system, which removes it when it needs the space.
    func remove(_ id: String) async {
        for locale in await AssetInventory.reservedLocales where locale.identifier(.bcp47) == id {
            await AssetInventory.release(reservedLocale: locale)
        }
        setInstalled(installedIds.subtracting([id]))
        markState(id, .available)
    }

    private func markState(_ id: String, _ state: SpokenLanguage.State) {
        guard let index = languages.firstIndex(where: { $0.id == id }) else { return }
        languages[index].state = state
    }
}
