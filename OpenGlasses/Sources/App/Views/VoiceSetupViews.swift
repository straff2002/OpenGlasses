import SwiftUI
import AVFoundation

/// Everything a voice needs before it can speak, below the choice of voice on Assistant › Voice
/// (Plan PN): the keys the voices of their own take, which voice each one uses, and the on-device
/// voice's download. The choice itself is `ModelRolePickerScreen`'s.
struct VoiceSetupSections: View {
    @ObservedObject var appState: AppState
    /// The voice chosen above. An on-device voice's download is at the top while it is the one chosen.
    let chosen: TTSEnginePreference
    /// A key was added, changed or removed, so the list above may offer different voices.
    let onKeyChange: () -> Void

    @State private var elevenLabsKeyInput: String = Config.elevenLabsAPIKey
    @State private var selectedVoice: String = Config.elevenLabsVoiceId
    // ElevenLabs account voices (loaded from the user's key)
    @State private var elevenLabsVoices: [TextToSpeechService.ElevenLabsVoice] = []
    @State private var elevenLabsVoicesLoading = false
    @State private var elevenLabsVoicesError: String?

    // OpenAI, xAI and Gemini voices (Plan ID item 5, Plan JZ). The credentials are the chat models'
    // own, so whether each voice is offered is read when the screen appears.
    @State private var credentialsRead = false
    @State private var openAIVoiceAvailable = false
    @State private var xaiVoiceAvailable = false
    @State private var geminiVoiceAvailable = false
    @State private var geminiVoice: String = Config.geminiTTSVoice
    @State private var geminiModel: String = Config.geminiTTSModel
    @State private var geminiModels: [CloudVoiceRequests.GeminiSpeechModel] = []
    @State private var geminiModelsLoading = false
    @State private var geminiModelsError: String?
    @State private var openAIVoice: String = Config.openAITTSVoice
    @State private var xaiVoice: String = Config.xaiTTSVoice
    @State private var xaiVoices: [CloudVoiceRequests.XAIVoice] = []
    @State private var xaiVoicesLoading = false
    @State private var xaiVoicesError: String?

    @State private var iosVoiceId: String = Config.iosTTSVoiceId
    /// Bumped when the app comes back to the foreground, so a voice downloaded in iOS Settings
    /// shows up in the picker and clears the download hint without leaving this screen.
    @State private var installedVoicesGeneration = 0
    private var iosVoices: [AVSpeechSynthesisVoice] {
        _ = installedVoicesGeneration
        return TextToSpeechService.availableVoices()
    }
    private var voiceQualityAdvice: TTSVoiceResolver.QualityAdvice? {
        _ = installedVoicesGeneration
        _ = iosVoiceId
        return TextToSpeechService.systemVoiceQualityAdvice()
    }

    /// A voice still chosen whose chat-model key has gone.
    private var missingKeyNote: String? {
        guard credentialsRead else { return nil }
        switch chosen {
        case .openAI where !openAIVoiceAvailable:
            return String(localized: "No OpenAI API key is saved. Add an OpenAI model with an API key under \(SettingsHub.path(to: .intelligence)) to use this voice.")
        case .xai where !xaiVoiceAvailable:
            return String(localized: "No xAI key or sign-in is saved. Add an xAI model under \(SettingsHub.path(to: .intelligence)) to use this voice.")
        case .gemini where !geminiVoiceAvailable:
            return String(localized: "No Gemini API key is saved. Add a Gemini model with an API key under \(SettingsHub.path(to: .intelligence)) to use this voice.")
        default:
            return nil
        }
    }

    var body: some View {
        Group {
            if let missingKeyNote {
                Section { Text(missingKeyNote).font(.footnote).foregroundStyle(.secondary) }
            }
            if chosen == .neutts, NeuTTSEngine.isOffered { NeuTTSVoiceSection(speech: appState.speechService) }
            if chosen == .kokoro { KokoroVoiceSection() }

            // MARK: ElevenLabs
            Section {
                SecretInputField(placeholder: String(localized: "API Key"), text: $elevenLabsKeyInput)
                    .onChange(of: elevenLabsKeyInput) { _, newValue in
                        Config.setElevenLabsAPIKey(newValue)
                        // Reset quota cache in case the user added credits or changed key, and
                        // try a key ElevenLabs refused again.
                        appState.speechService.cloudVoiceKeyChanged(.elevenLabs)
                        onKeyChange()
                    }

                CloudVoiceKeyRefusedRow(speech: appState.speechService, engine: .elevenLabs,
                                        key: elevenLabsKeyInput)

                if elevenLabsKeyInput.isEmpty {
                    Link(destination: URL(string: "https://elevenlabs.io/app/settings/api-keys")!) {
                        HStack {
                            Label("Get API Key", systemImage: "arrow.up.forward.square")
                            Spacer()
                            Text("elevenlabs.io")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if !elevenLabsKeyInput.isEmpty {
                    // Voices the user's key can actually use (public-library voices are
                    // often rejected on free accounts, so we load the account's voices).
                    if elevenLabsVoices.isEmpty {
                        Button {
                            loadElevenLabsVoices()
                        } label: {
                            Label(elevenLabsVoicesLoading ? "Loading Voices…" : "Load My ElevenLabs Voices",
                                  systemImage: "person.wave.2")
                        }
                        .disabled(elevenLabsVoicesLoading)
                    } else {
                        Picker("Voice", selection: $selectedVoice) {
                            ForEach(elevenLabsVoices) { voice in
                                Text(elevenLabsVoiceLabel(voice)).tag(voice.voiceId)
                            }
                        }
                        .onChange(of: selectedVoice) { _, newValue in
                            Config.setElevenLabsVoiceId(newValue)
                            appState.speechService.resetElevenLabsQuota()
                        }
                    }

                    // Paste any Voice ID (custom/cloned voices not in the list).
                    TextField("Voice ID", text: $selectedVoice)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.system(.body, design: .monospaced))
                        .onChange(of: selectedVoice) { _, newValue in
                            Config.setElevenLabsVoiceId(newValue.trimmingCharacters(in: .whitespacesAndNewlines))
                            appState.speechService.resetElevenLabsQuota()
                        }

                    if let elevenLabsVoicesError {
                        Text(elevenLabsVoicesError)
                            .font(.caption)
                            .foregroundStyle(OGTheme.errorLabel)
                    }
                }
            } header: {
                Text("ElevenLabs")
            } footer: {
                if elevenLabsKeyInput.isEmpty {
                    Text("Add an ElevenLabs API key for natural-sounding voices. Without one, the built-in iOS voice is used.")
                } else {
                    Text("Free ElevenLabs accounts may reject public-library voices — load voices from your account, or paste a Voice ID your key can use. The iOS voice is still used as a fallback.")
                }
            }
            .onAppear {
                refreshCloudVoiceCredentials()
                if !elevenLabsKeyInput.isEmpty, elevenLabsVoices.isEmpty {
                    loadElevenLabsVoices()
                }
            }

            // MARK: Murf and Inworld (Plan PN)
            KeyedVoiceSection(speech: appState.speechService, vendor: .murf, onKeyChange: onKeyChange)
            KeyedVoiceSection(speech: appState.speechService, vendor: .inworld, onKeyChange: onKeyChange)

            // MARK: OpenAI and xAI voices
            if openAIVoiceAvailable || xaiVoiceAvailable {
                Section {
                    if openAIVoiceAvailable {
                        CloudVoiceKeyRefusedRow(speech: appState.speechService, engine: .openAI,
                                                key: CloudVoiceCredentials.openAIKey(
                                                    savedModels: Config.savedModels, legacyKey: Config.openAIAPIKey))
                        Picker("OpenAI Voice", selection: $openAIVoice) {
                            ForEach(CloudVoiceRequests.openAIVoices, id: \.self) { voice in
                                Text(voice.capitalized).tag(voice)
                            }
                        }
                        .onChange(of: openAIVoice) { _, newValue in
                            Config.setOpenAITTSVoice(newValue)
                            appState.speechService.resetCloudVoiceQuota(.openAI)
                        }
                    }

                    if xaiVoiceAvailable {
                        CloudVoiceKeyRefusedRow(speech: appState.speechService, engine: .xai,
                                                key: CloudVoiceCredentials.xaiModelKey(savedModels: Config.savedModels))
                        if xaiVoices.isEmpty {
                            Button {
                                loadXAIVoices()
                            } label: {
                                Label(xaiVoicesLoading ? "Loading Voices…" : "Fetch xAI Voices",
                                      systemImage: "person.wave.2")
                            }
                            .disabled(xaiVoicesLoading)
                        } else {
                            Picker("xAI Voice", selection: $xaiVoice) {
                                ForEach(xaiVoices) { voice in
                                    Text(voice.label).tag(voice.voiceId)
                                }
                            }
                            .onChange(of: xaiVoice) { _, newValue in
                                Config.setXAITTSVoice(newValue)
                                appState.speechService.resetCloudVoiceQuota(.xai)
                            }
                        }

                        // A voice id typed by hand, for one the list does not show.
                        TextField("xAI Voice ID", text: $xaiVoice)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .font(.system(.body, design: .monospaced))
                            .onChange(of: xaiVoice) { _, newValue in
                                Config.setXAITTSVoice(newValue)
                                appState.speechService.resetCloudVoiceQuota(.xai)
                            }

                        if let xaiVoicesError {
                            Text(xaiVoicesError)
                                .font(.caption)
                                .foregroundStyle(OGTheme.errorLabel)
                        }
                    }
                } header: {
                    Text("OpenAI and xAI Voices")
                } footer: {
                    Text("These voices use the keys saved with your OpenAI and xAI models. The OpenAI voice is paid from your OpenAI API credit; a ChatGPT sign-in is not enough. The xAI voice uses your xAI key, or your xAI sign-in.")
                }
            }

            // MARK: Gemini voice (Plan JZ)
            if geminiVoiceAvailable {
                Section {
                    CloudVoiceKeyRefusedRow(speech: appState.speechService, engine: .gemini,
                                            key: CloudVoiceCredentials.geminiKey(savedModels: Config.savedModels))
                    if geminiModels.isEmpty {
                        LabeledContent("Speech Model", value: geminiModel)
                        Button {
                            loadGeminiSpeechModels()
                        } label: {
                            Label(geminiModelsLoading ? "Loading Models…" : "Fetch Gemini Speech Models",
                                  systemImage: "waveform")
                        }
                        .disabled(geminiModelsLoading)
                    } else {
                        Picker("Speech Model", selection: $geminiModel) {
                            ForEach(geminiModels) { model in
                                Text(model.displayName).tag(model.id)
                            }
                        }
                        .onChange(of: geminiModel) { _, newValue in
                            Config.setGeminiTTSModel(newValue)
                            appState.speechService.resetCloudVoiceQuota(.gemini)
                        }
                    }

                    if let geminiModelsError {
                        Text(geminiModelsError)
                            .font(.caption)
                            .foregroundStyle(OGTheme.errorLabel)
                    }

                    Picker("Gemini Voice", selection: $geminiVoice) {
                        ForEach(CloudVoiceRequests.geminiVoices, id: \.self) { voice in
                            Text(voice).tag(voice)
                        }
                    }
                    .onChange(of: geminiVoice) { _, newValue in
                        Config.setGeminiTTSVoice(newValue)
                        appState.speechService.resetCloudVoiceQuota(.gemini)
                    }
                } header: {
                    Text("Gemini Voice")
                } footer: {
                    Text("This voice uses the API key saved with your Gemini model. Spoken replies use that key's quota, separately from chat. Only Gemini's speech models are listed. A Google sign-in for Vertex AI is not enough.")
                }
            }

            // MARK: iOS Voice (fallback)
            Section {
                Picker("iOS Voice", selection: $iosVoiceId) {
                    Text("Auto (best available)").tag("")
                    ForEach(iosVoices, id: \.identifier) { voice in
                        Text("\(voice.name) — \(qualityLabel(voice.quality))")
                            .tag(voice.identifier)
                    }
                }
                .onChange(of: iosVoiceId) { _, newValue in
                    Config.setIosTTSVoiceId(newValue)
                }
                if let advice = voiceQualityAdvice {
                    Label {
                        Text(voiceQualityAdviceText(advice))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "arrow.down.circle")
                            .foregroundStyle(.tint)
                    }
                }
            } header: {
                Text("iOS Voice")
            } footer: {
                Text("Used when no cloud voice is available or its credit has run out. Download more voices in iPhone Settings → Accessibility → Read & Speak → Voices.")
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                installedVoicesGeneration += 1
            }

            if chosen != .neutts, NeuTTSEngine.isOffered { NeuTTSVoiceSection(speech: appState.speechService) }
            if chosen != .kokoro { KokoroVoiceSection() }
        }
    }

    /// What to download and where, in the wearer's words for the language ("Korean"), never a
    /// voice name: which voices exist per language changes with iOS, and the picker already
    /// shows what is installed.
    private func voiceQualityAdviceText(_ advice: TTSVoiceResolver.QualityAdvice) -> String {
        let code = Locale.Language(identifier: advice.language).languageCode?.identifier ?? advice.language
        let language = Locale.current.localizedString(forLanguageCode: code) ?? advice.language
        let have = advice.isCompactOnly
            ? String(localized: "Only the compact \(language) voice is installed.")
            : String(localized: "The Enhanced \(language) voice is installed; a Premium one may be available.")
        return have + " " + String(localized: "Enhanced and Premium voices sound far more natural. Download one in iPhone Settings → Accessibility → Read & Speak → Voices → \(language); on Auto, Avenkin uses the best one installed.")
    }

    private func qualityLabel(_ quality: AVSpeechSynthesisVoiceQuality) -> String {
        switch quality {
        case .premium:  return String(localized: "Premium")
        case .enhanced: return String(localized: "Enhanced")
        default:        return String(localized: "Default")
        }
    }

    private func loadElevenLabsVoices() {
        let apiKey = elevenLabsKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty, !elevenLabsVoicesLoading else { return }
        elevenLabsVoicesLoading = true
        elevenLabsVoicesError = nil
        Task {
            do {
                let voices = try await appState.speechService.fetchVoiceList(.elevenLabs, key: apiKey) {
                    try await TextToSpeechService.fetchElevenLabsVoices(apiKey: apiKey)
                }
                await MainActor.run {
                    elevenLabsVoices = voices
                    elevenLabsVoicesLoading = false
                    elevenLabsVoicesError = voices.isEmpty ? String(localized: "No voices returned for this API key.") : nil
                    // If the saved voice isn't in the account list, default to the first.
                    if !voices.isEmpty, !voices.contains(where: { $0.voiceId == selectedVoice }),
                       let first = voices.first {
                        selectedVoice = first.voiceId
                        Config.setElevenLabsVoiceId(first.voiceId)
                        appState.speechService.resetElevenLabsQuota()
                    }
                }
            } catch {
                await MainActor.run {
                    elevenLabsVoicesLoading = false
                    elevenLabsVoicesError = voiceListError(error, engine: .elevenLabs, key: apiKey,
                                                           unlisted: String(localized: "Could not load voices: \(error.localizedDescription)"))
                }
            }
        }
    }

    /// Whether the OpenAI and xAI voices have a credential to use. Read from the saved models,
    /// the same lookup the speech service makes.
    private func refreshCloudVoiceCredentials() {
        let models = Config.savedModels
        openAIVoiceAvailable = !CloudVoiceCredentials.openAIKey(
            savedModels: models, legacyKey: Config.openAIAPIKey).isEmpty
        xaiVoiceAvailable = CloudVoiceCredentials.xaiSource(
            savedModels: models, accountConnected: XAIOAuthService.shared.isConnected) != .none
        geminiVoiceAvailable = !CloudVoiceCredentials.geminiKey(savedModels: models).isEmpty
        credentialsRead = true
    }

    private func loadGeminiSpeechModels() {
        guard !geminiModelsLoading else { return }
        let apiKey = CloudVoiceCredentials.geminiKey(savedModels: Config.savedModels)
        guard !apiKey.isEmpty else { return }
        geminiModelsLoading = true
        geminiModelsError = nil
        Task { @MainActor in
            do {
                let models = try await appState.speechService.fetchVoiceList(.gemini, key: apiKey) {
                    try await TextToSpeechService.fetchGeminiSpeechModels(apiKey: apiKey)
                }
                geminiModels = models
                geminiModelsLoading = false
                geminiModelsError = models.isEmpty ? String(localized: "This Gemini key lists no speech models.") : nil
                // If the saved model isn't in the list, keep the default when it is listed, else
                // the first.
                if !models.isEmpty, !models.contains(where: { $0.id == geminiModel }) {
                    let fallback = models.first(where: { $0.id == CloudVoiceRequests.defaultGeminiSpeechModel })
                        ?? models[0]
                    geminiModel = fallback.id
                    Config.setGeminiTTSModel(fallback.id)
                    appState.speechService.resetCloudVoiceQuota(.gemini)
                }
            } catch {
                geminiModelsLoading = false
                geminiModelsError = voiceListError(error, engine: .gemini, key: apiKey,
                                                   unlisted: String(localized: "Could not load models: \(error.localizedDescription)"))
            }
        }
    }

    private func loadXAIVoices() {
        guard !xaiVoicesLoading else { return }
        xaiVoicesLoading = true
        xaiVoicesError = nil
        Task { @MainActor in
            let credential = await CloudVoiceCredentials.resolveXAICredential(
                savedModels: Config.savedModels, account: .shared)
            // The latch is keyed on a typed key; a sign-in has none the row can show.
            let xaiKey = CloudVoiceCredentials.xaiModelKey(savedModels: Config.savedModels)
            guard !credential.isEmpty else {
                xaiVoicesLoading = false
                xaiVoicesError = String(localized: "No xAI key or sign-in is available.")
                return
            }
            do {
                let voices = try await appState.speechService.fetchVoiceList(.xai, key: xaiKey) {
                    try await TextToSpeechService.fetchXAIVoices(credential: credential)
                }
                xaiVoices = voices
                xaiVoicesLoading = false
                xaiVoicesError = voices.isEmpty ? String(localized: "No voices returned for this xAI account.") : nil
                // If the saved voice isn't in the list, default to the first.
                if !voices.isEmpty, !voices.contains(where: { $0.voiceId == xaiVoice }),
                   let first = voices.first {
                    xaiVoice = first.voiceId
                    Config.setXAITTSVoice(first.voiceId)
                    appState.speechService.resetCloudVoiceQuota(.xai)
                }
            } catch {
                xaiVoicesLoading = false
                xaiVoicesError = voiceListError(error, engine: .xai, key: xaiKey,
                                                unlisted: String(localized: "Could not load voices: \(error.localizedDescription)"))
            }
        }
    }

    /// What a failed voice list says under the picker. A refused key is said by the key row above
    /// it while the latch holds (Plan KL P3), so it is not said twice; a sign-in, which the row
    /// cannot show, says it here.
    private func voiceListError(_ error: Error, engine: TTSEngine, key: String, unlisted: String) -> String? {
        guard error is CloudVoiceKeyNotAccepted else { return unlisted }
        return appState.speechService.keyNotAccepted(engine, key: key) ? nil : error.localizedDescription
    }

    private func elevenLabsVoiceLabel(_ voice: TextToSpeechService.ElevenLabsVoice) -> String {
        if let category = voice.category, !category.isEmpty {
            return "\(voice.name) — \(category)"
        }
        return voice.name
    }
}

/// Kokoro's download, shared so its progress is still there when the screen is left and reopened.
@MainActor
enum KokoroVoiceDownload {
    static let shared = KokoroModelDownloader()
}

/// NeuTTS's download, shared for the same reason.
@MainActor
enum NeuTTSVoiceDownload {
    static let shared = NeuTTSModelDownloader()
}

/// The NeuTTS voice: which voice speaks the app's language, then the download (Plan PO).
private struct NeuTTSVoiceSection: View {
    let speech: TextToSpeechService
    @ObservedObject private var downloader = NeuTTSVoiceDownload.shared
    @State private var voiceID = ""

    /// The app's language where NeuTTS speaks it, else English.
    private var language: String {
        let app = MurfVoiceLanguage.code(Config.preferredLanguageCode)
        return NeuTTSVoiceCatalog.languages.contains(app) ? app : "en"
    }

    var body: some View {
        Section {
            if downloader.state == .ready {
                Picker("Voice", selection: $voiceID) {
                    ForEach(NeuTTSVoiceCatalog.voices(for: language)) { voice in
                        Text(verbatim: voice.name).tag(voice.id)
                    }
                }
                .onChange(of: voiceID) { _, id in
                    guard !id.isEmpty else { return }
                    Config.setNeuTTSVoice(id, for: language)
                }
            }
            VoiceDownloadRows(downloader: downloader, download: "Download Model (~79 MB)") {
                speech.neuTTSEngine.release()
            }
        } header: {
            Text("On-Device Voice (NeuTTS)")
        } footer: {
            Text("Speaks English, French, German, Spanish, Portuguese, Italian, Korean and Chinese. The iOS voice says anything else.")
        }
        .onAppear {
            downloader.refreshState()
            voiceID = NeuTTSVoiceCatalog.voice(for: language, chosen: Config.neuTTSVoices)?.id ?? ""
        }
    }
}

private struct KokoroVoiceSection: View {
    @ObservedObject private var downloader = KokoroVoiceDownload.shared

    var body: some View {
        Section {
            VoiceDownloadRows(downloader: downloader, download: "Download Model (~185 MB)")
        } header: {
            Text("On-Device Voice (Kokoro)")
        } footer: {
            Text("A free, offline neural voice that can speak even when the app is in the background. Downloads \(KokoroModelBundle.active.displayName) (~185 MB) over Wi-Fi; until it's installed, on-device speech falls back to the iOS voice.")
        }
        .onAppear { downloader.refreshState() }
    }
}

/// An on-device voice's download: installed with a way to remove it, on its way, or offered.
private struct VoiceDownloadRows<Model: DownloadableModelBundle>: View {
    @ObservedObject var downloader: ModelDownloader<Model>
    let download: LocalizedStringKey
    var onRemove: () -> Void = {}

    var body: some View {
        Group {
            switch downloader.state {
            case .ready:
                HStack {
                    Label("On-Device Model", systemImage: "cpu")
                    Spacer()
                    Text("Installed").foregroundStyle(.secondary)
                }
                Button("Remove Download", role: .destructive) {
                    onRemove()
                    downloader.deleteModel()
                }
            case .downloading(let progress):
                VStack(alignment: .leading, spacing: 6) {
                    Text("Downloading… \(Int(progress * 100))%")
                    ProgressView(value: progress)
                }
            case .verifying:
                HStack {
                    Text("Verifying…")
                    Spacer()
                    ProgressView()
                }
            case .failed(let reason):
                Text(reason).font(.caption).foregroundStyle(OGTheme.errorLabel)
                Button(download) {
                    Task { await downloader.download() }
                }
            case .notDownloaded:
                Button(download) {
                    Task { await downloader.download() }
                }
            }
        }
    }
}

/// Murf's or Inworld's row of settings: the key, then the voice, from the vendor's list or typed.
private struct KeyedVoiceSection: View {

    enum Vendor {
        case murf, inworld

        var engine: TTSEngine { self == .murf ? .murf : .inworld }
        var name: String { self == .murf ? "Murf" : "Inworld" }
        var savedKey: String { self == .murf ? Config.murfAPIKey : Config.inworldAPIKey }
        var savedVoice: String { self == .murf ? Config.murfTTSVoice.id : Config.inworldTTSVoice }
        var voiceChosen: Bool { self == .murf ? Config.chosenMurfVoice != nil : Config.chosenInworldVoice != nil }
        var defaultVoice: String {
            self == .murf ? KeyedVoiceRequests.defaultMurfVoice : KeyedVoiceRequests.defaultInworldVoice
        }
        var keyPage: (url: URL, site: String) {
            self == .murf ? (URL(string: "https://murf.ai/api/dashboard")!, "murf.ai")
                : (URL(string: "https://platform.inworld.ai/api-keys")!, "inworld.ai")
        }

        func save(key: String) {
            if self == .murf { Config.setMurfAPIKey(key) } else { Config.setInworldAPIKey(key) }
        }

        func save(voice: ListedCloudVoice) {
            if self == .murf { Config.setMurfTTSVoice(voice) } else { Config.setInworldTTSVoice(voice.id) }
        }

        @MainActor
        func fetchVoices(key: String) async throws -> [ListedCloudVoice] {
            if self == .murf { return try await TextToSpeechService.fetchMurfVoices(apiKey: key) }
            return try await TextToSpeechService.fetchInworldVoices(apiKey: key)
        }
    }

    @ObservedObject var speech: TextToSpeechService
    let vendor: Vendor
    let onKeyChange: () -> Void

    @State private var key: String
    @State private var voiceID: String
    @State private var voices: [ListedCloudVoice] = []
    @State private var loading = false
    @State private var errorText: String?

    init(speech: TextToSpeechService, vendor: Vendor, onKeyChange: @escaping () -> Void) {
        self.speech = speech
        self.vendor = vendor
        self.onKeyChange = onKeyChange
        _key = State(initialValue: vendor.savedKey)
        _voiceID = State(initialValue: vendor.savedVoice)
    }

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isOlderMurfKey: Bool { vendor == .murf && KeyedVoiceRequests.isOlderMurfKey(key) }

    var body: some View {
        Section {
            SecretInputField(placeholder: String(localized: "API Key"), text: $key,
                             accessibilityName: String(localized: "\(vendor.name) API Key"))
                .onChange(of: key) { _, newValue in
                    vendor.save(key: newValue)
                    voices = []
                    errorText = nil
                    speech.cloudVoiceKeyChanged(vendor.engine)
                    onKeyChange()
                }
                // On this row, which is always there, rather than on the section, which would
                // give every row its own.
                .onChange(of: voiceID) { _, newValue in saveVoice(newValue) }
                // The list loads by itself a moment after a key is pasted, and when the screen opens.
                .task(id: key) {
                    guard !trimmedKey.isEmpty, !isOlderMurfKey, voices.isEmpty else { return }
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    await load()
                }

            CloudVoiceKeyRefusedRow(speech: speech, engine: vendor.engine, key: trimmedKey)

            if trimmedKey.isEmpty {
                Link(destination: vendor.keyPage.url) {
                    HStack {
                        Label("Get API Key", systemImage: "arrow.up.forward.square")
                        Spacer()
                        Text(vendor.keyPage.site)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if isOlderMurfKey {
                Text("Murf's voices need a key that starts with ap2_.")
                    .font(.caption)
                    .foregroundStyle(OGTheme.errorLabel)
            } else {
                if voices.isEmpty {
                    Button {
                        Task { await load() }
                    } label: {
                        Label(loading ? String(localized: "Loading Voices…") : String(localized: "Load \(vendor.name) Voices"),
                              systemImage: "person.wave.2")
                    }
                    .disabled(loading)
                } else {
                    Picker("Voice", selection: $voiceID) {
                        if !voices.contains(where: { $0.id == voiceID }) {
                            Text(voiceID).tag(voiceID)
                        }
                        ForEach(voices) { voice in
                            Text(voice.label).tag(voice.id)
                        }
                    }
                    .pickerStyle(.navigationLink)
                }

                TextField("Voice ID", text: $voiceID)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.system(.body, design: .monospaced))
                    .accessibilityLabel(String(localized: "\(vendor.name) Voice ID"))

                if let errorText {
                    Text(errorText)
                        .font(.caption)
                        .foregroundStyle(OGTheme.errorLabel)
                }
            }
        } header: {
            Text(vendor.name)
        }
    }

    /// A listed voice is saved with the languages it reads; one typed by hand has only its id.
    private func saveVoice(_ id: String) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        // Unchanged, and saved with more than an id alone would carry.
        guard trimmed != vendor.savedVoice || voices.contains(where: { $0.id == trimmed }) else { return }
        vendor.save(voice: voices.first { $0.id == trimmed }
                    ?? ListedCloudVoice(id: trimmed, name: "", locale: "", locales: []))
        speech.resetCloudVoiceQuota(vendor.engine)
    }

    private func load() async {
        let asked = trimmedKey
        guard !asked.isEmpty, !loading else { return }
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            let vendor = vendor
            let listed = try await speech.fetchVoiceList(vendor.engine, key: asked) {
                try await vendor.fetchVoices(key: asked)
            }
            guard asked == trimmedKey else { return }
            let language = Locale.preferredLanguages.first ?? "en"
            voices = ListedCloudVoice.ordered(listed, language: language)
            if listed.isEmpty {
                errorText = String(localized: "No voices returned for this API key.")
            } else if !vendor.voiceChosen,
                      let first = ListedCloudVoice.starting(listed, defaultID: vendor.defaultVoice, language: language) {
                voiceID = first.id
                saveVoice(first.id)
            } else if listed.contains(where: { $0.id == voiceID }) {
                // Bring the saved voice's languages up to date.
                saveVoice(voiceID)
            }
        } catch is CancellationError {
            return
        } catch {
            guard asked == trimmedKey else { return }
            // A refused key is said by the row above it.
            if error is CloudVoiceKeyNotAccepted, speech.keyNotAccepted(vendor.engine, key: asked) { return }
            errorText = String(localized: "Could not load voices: \(error.localizedDescription)")
        }
    }
}

/// The voice row's line while that voice's vendor has refused the key now saved (Plan KL P3):
/// "ElevenLabs didn't accept the key". Observes the speech service, so it appears as soon as a
/// reply or a voice list is refused and goes once the key changes.
private struct CloudVoiceKeyRefusedRow: View {
    @ObservedObject var speech: TextToSpeechService
    let engine: TTSEngine
    let key: String

    var body: some View {
        if speech.keyNotAccepted(engine, key: key) {
            Label {
                Text(CloudVoiceKeyLatch.settingsLine(for: engine))
                    .font(.caption)
                    .foregroundStyle(OGTheme.errorLabel)
            } icon: {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(OGTheme.errorLabel)
            }
        }
    }
}
