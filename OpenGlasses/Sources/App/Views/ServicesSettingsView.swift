import SwiftUI
import AVFoundation
import Speech
import UniformTypeIdentifiers

/// Sub-settings view for optional service integrations.
/// Accessed via NavigationLink from the main SettingsView.
struct ServicesSettingsView: View {
    @ObservedObject var appState: AppState
    @AppStorage("digestEnabled") private var digestEnabled = true
    @AppStorage("diarizationEnabled") private var diarizationEnabled = false
    /// Observed so the view redraws when the mode changes; the value is `Config.hipaaMode`, which an
    /// organisation's profile may pin on (Plan NJ §7).
    @AppStorage("hipaaMode") private var hipaaModeStored = false
    private var hipaaMode: Bool { Config.hipaaMode }

    // Text-to-Speech — self-contained: seeded from Config, persisted on change.
    @State private var elevenLabsKeyInput: String = Config.elevenLabsAPIKey
    @State private var selectedVoice: String = Config.elevenLabsVoiceId

    // Web Search
    @State private var perplexityKeyInput: String = Config.perplexityAPIKey
    /// "Let the AI search the web itself" (Plan KZ) and the line under it.
    @State private var providerWebSearch: Bool = Config.providerWebSearchEnabled
    @State private var providerSearchLine: String = ProviderSearchLive.currentLine()
    @State private var tavilyKeyInput: String = Config.tavilyAPIKey
    @State private var braveKeyInput: String = Config.braveAPIKey
    @State private var searxngBaseURLInput: String = Config.searxngBaseURL

    // Live Streaming
    @State private var broadcastPlatform: String = Config.broadcastPlatform
    @State private var broadcastRTMPURL: String = Config.broadcastRTMPURL
    @State private var broadcastStreamKey: String = Config.broadcastStreamKey
    @State private var broadcastOrientation: String = Config.broadcastOrientation
    @State private var broadcastSource: String = Config.broadcastDefaultSource
    @State private var broadcastDualCapture: Bool = Config.broadcastDualCapture
    @State private var captureIncludesAssistantVoice: Bool = Config.captureIncludesAssistantVoice
    @State private var chatReadbackEnabled: Bool = Config.broadcastChatReadbackEnabled
    @State private var chatChannel: String = Config.broadcastChatChannel
    @State private var chatRateCap: Double = Double(Config.broadcastChatRateCap)
    @State private var chatMentionsOnly: Bool = Config.broadcastChatMentionsOnly
    // CY: encoding controls, folded away behind a disclosure.
    @State private var showAdvancedBroadcast = false
    @State private var broadcastFrameRate: Int = Config.broadcastFrameRate
    /// Broadcast bitrate override in bits/sec; 0 means "let VideoBitratePolicy derive it".
    @State private var broadcastBitrate: Int = Config.broadcastBitrateOverride ?? 0
    @State private var broadcastKeyframeInterval: Int = Config.broadcastKeyframeIntervalSeconds
    @State private var broadcastAudioBitrate: Int = Config.broadcastAudioBitrate

    // Camera
    @State private var cameraResolution: String = Config.cameraResolution
    @State private var cameraFrameRate: Int = Config.cameraFrameRate
    @State private var photoShape: PhotoShape = Config.photoShape
    @State private var cameraCodec: String = Config.cameraCodec
    /// Recording bitrate override in bits/sec; 0 means "let VideoBitratePolicy derive it".
    @State private var recordingBitrate: Int = Config.recordingBitrateOverride ?? 0
    @State private var recordingPhoneCamera = Config.recordingPhoneCamera
    @State private var recordingLayout = Config.recordingLayout
    @State private var phoneCameraDenied = false
    @State private var showFolderPicker = false
    @State private var showRecordingFolderPicker = false
    @State private var recordingSaveToPhotos: Bool = Config.recordingSaveToPhotos
    /// Held in state rather than read from `Config` inside the body, so choosing or resetting a
    /// folder redraws the row that names it.
    @State private var transcriptFolderName: String? = Config.transcriptFolderURL?.lastPathComponent
    @State private var recordingFolderName: String? = Config.recordingFolderURL?.lastPathComponent

    @ObservedObject private var adminGate = AdminGate.shared

    // TTS engine preference (Additional Capabilities #1 — Kokoro on-device tier)
    @State private var ttsEnginePreference: TTSEnginePreference = Config.ttsEnginePreference

    // iOS Voice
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

    /// Drives the on-device Kokoro model download + status row.
    @StateObject private var kokoroDownloader = KokoroModelDownloader()

    // Speech recognition (Additional Capabilities #8 — on-device SenseVoice ASR)
    @State private var asrEnginePreference: ASREnginePreference = Config.asrEnginePreference
    /// The recogniser language: automatic (the phone's language) or a pinned locale. The setting
    /// existed with no way to set it; a bilingual wearer whose phone is in one language and whose
    /// wake phrase and dictation are in another had no switch (Korean tester, 2026-10-09).
    @State private var speechLocale: String = Config.speechRecognitionLocale
    private var speechLocales: [(id: String, name: String)] {
        SFSpeechRecognizer.supportedLocales()
            .map { locale -> (id: String, name: String) in
                let id = locale.identifier
                return (id, Locale.current.localizedString(forIdentifier: id) ?? id)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    /// Drives the on-device SenseVoice model download + status row.
    @StateObject private var asrDownloader = ASRModelDownloader()
    /// Plan JM P2: whether each cloud recogniser's key is saved, read when the screen appears.
    @State private var deepgramDictationKeyPresent = false
    @State private var openAIDictationKeyPresent = false

    // ElevenLabs account voices (loaded from the user's key)
    @State private var elevenLabsVoices: [TextToSpeechService.ElevenLabsVoice] = []
    @State private var elevenLabsVoicesLoading = false
    @State private var elevenLabsVoicesError: String?

    // OpenAI and xAI voices (Plan ID item 5). The credentials are the LLM models' own, so whether
    // each voice is offered is read when the screen appears rather than on every render.
    @State private var openAIVoiceAvailable = false
    @State private var xaiVoiceAvailable = false
    /// Plan JZ: the Gemini voice, offered when a Gemini model on Google's own host carries a key.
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

    // The `@AppStorage` properties above exist to make SwiftUI re-render when a setting changes
    // elsewhere; the *values* still come from Config. Re-implementing these predicates here would
    // put a second copy of a HIPAA suppression rule in a view, and two copies is how one of them
    // later drifts from the services that gate real egress on it.
    // The `@AppStorage` properties above are why this view re-renders when a setting changes on
    // another screen — `DynamicProperty` invalidates on the key, not on a read in `body`. The
    // *values* still come from Config: re-implementing these predicates here would put a second
    // copy of a HIPAA suppression rule in a view, and two copies is how one of them later drifts
    // from the services that gate real egress on it.
    private var isDiarizationOn: Bool { Config.isDiarizationConfigured }

    /// Plan JM P2: an organisation profile has pinned cloud dictation off. The cloud choices leave
    /// the picker and a locked row says it is off.
    private var isCloudDictationLocked: Bool {
        !adminGate.presentation(.key(.cloudDictationEnabled)).isEditable
    }

    /// The recogniser shown. A cloud choice the organisation has pinned off reads as Auto, which
    /// is what the turn actually runs; the wearer's stored choice is left alone.
    private var recognizerShown: ASREnginePreference {
        isCloudDictationLocked && asrEnginePreference.isCloud ? .auto : asrEnginePreference
    }

    private func refreshDictationKeys() {
        deepgramDictationKeyPresent = !Config.deepgramAPIKey.isEmpty
        openAIDictationKeyPresent = !Config.dictationOpenAIKey.isEmpty
    }

    var body: some View {
        Form {
            // MARK: Voice Engine
            // Plan KA P1: the voice engine is the Voice role; its picker is the role's, here
            // and under AI & Personality › Roles, so there is one control and one stored value.
            Section {
                NavigationLink {
                    ModelRolePickerScreen(appState: appState, role: .voice) {
                        ttsEnginePreference = Config.ttsEnginePreference
                    }
                } label: {
                    LabeledContent("Voice Engine", value: ttsEnginePreference.displayName)
                }
            } header: {
                Text("Voice Engine")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ttsEnginePreference.detail)
                    if ttsEnginePreference == .openAI, !openAIVoiceAvailable {
                        Text("No OpenAI API key is saved. Add an OpenAI model with an API key under \(SettingsHub.path(to: .intelligence)) to use this voice.")
                    }
                    if ttsEnginePreference == .xai, !xaiVoiceAvailable {
                        Text("No xAI key or sign-in is saved. Add an xAI model under \(SettingsHub.path(to: .intelligence)) to use this voice.")
                    }
                    if ttsEnginePreference == .gemini, !geminiVoiceAvailable {
                        Text("No Gemini API key is saved. Add a Gemini model with an API key under \(SettingsHub.path(to: .intelligence)) to use this voice.")
                    }
                }
            }
            .onAppear {
                refreshCloudVoiceCredentials()
                ttsEnginePreference = Config.ttsEnginePreference
            }

            // MARK: Text-to-Speech
            Section {
                SecretInputField(placeholder: String(localized: "API Key"), text: $elevenLabsKeyInput)
                    .onChange(of: elevenLabsKeyInput) { _, newValue in
                        Config.setElevenLabsAPIKey(newValue)
                        // Reset quota cache in case the user added credits or changed key, and
                        // try a key ElevenLabs refused again.
                        appState.speechService.cloudVoiceKeyChanged(.elevenLabs)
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
                Text("Text-to-Speech")
            } footer: {
                if elevenLabsKeyInput.isEmpty {
                    Text("Add an ElevenLabs API key for natural-sounding voices. Without one, the built-in iOS voice is used.")
                } else {
                    Text("Free ElevenLabs accounts may reject public-library voices — load voices from your account, or paste a Voice ID your key can use. The iOS voice is still used as a fallback.")
                }
            }
            .onAppear {
                if !elevenLabsKeyInput.isEmpty, elevenLabsVoices.isEmpty {
                    loadElevenLabsVoices()
                }
            }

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

            // MARK: On-Device Voice (Kokoro)
            Section {
                switch kokoroDownloader.state {
                case .ready:
                    HStack {
                        Label("On-Device Model", systemImage: "cpu")
                        Spacer()
                        Text("Installed").foregroundStyle(.secondary)
                    }
                    Button("Remove Download", role: .destructive) {
                        kokoroDownloader.deleteModel()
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
                    Button("Download Model (~185 MB)") {
                        Task { await kokoroDownloader.download() }
                    }
                case .notDownloaded:
                    Button("Download Model (~185 MB)") {
                        Task { await kokoroDownloader.download() }
                    }
                }
            } header: {
                Text("On-Device Voice (Kokoro)")
            } footer: {
                Text("A free, offline neural voice that can speak even when the app is in the background. Downloads \(KokoroModelBundle.active.displayName) (~185 MB) over Wi-Fi; until it's installed, on-device speech falls back to the iOS voice.")
            }
            .onAppear { kokoroDownloader.refreshState() }

            // MARK: Speech Recognition (Additional Capabilities #8)
            Section {
                // Plan KA P1: the recogniser is the Dictation role; its picker is the role's
                // (`Config.chooseRecognizer` writes the cloud switch with it).
                NavigationLink {
                    ModelRolePickerScreen(appState: appState, role: .dictation) {
                        asrEnginePreference = Config.asrEnginePreference
                        refreshDictationKeys()
                    }
                } label: {
                    LabeledContent("Recognizer", value: recognizerShown.displayName)
                }

                if isCloudDictationLocked {
                    HStack {
                        Label("Cloud Dictation", systemImage: "lock")
                        Spacer()
                        Text("Off").foregroundStyle(.secondary)
                    }
                    ManagedSettingNote(key: .cloudDictationEnabled)
                }

                Picker("Language", selection: $speechLocale) {
                    Text("Automatic (phone language)").tag(SpeechLocaleResolver.automatic)
                    ForEach(speechLocales, id: \.id) { locale in
                        Text(locale.name).tag(locale.id)
                    }
                }
                .onChange(of: speechLocale) { _, newValue in
                    Config.setSpeechRecognitionLocale(newValue)
                    appState.wakeWordService.reloadRecognizer()
                    appState.transcriptionService.reloadRecognizer()
                }

                switch asrDownloader.state {
                case .ready:
                    HStack {
                        Label("On-Device Model", systemImage: "cpu")
                        Spacer()
                        Text("Installed").foregroundStyle(.secondary)
                    }
                    Button("Remove Download", role: .destructive) {
                        asrDownloader.deleteModel()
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
                    Button("Download Model (~240 MB)") {
                        Task { await asrDownloader.download() }
                    }
                case .notDownloaded:
                    Button("Download Model (~240 MB)") {
                        Task { await asrDownloader.download() }
                    }
                }
            } header: {
                Text("Speech Recognition")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if asrEnginePreference.isCloud && !isCloudDictationLocked {
                        Text(asrEnginePreference.detail)
                        if hipaaMode {
                            Text("HIPAA mode is on, so dictation stays on this phone and this choice isn't used.")
                        }
                        if asrEnginePreference == .deepgram, !deepgramDictationKeyPresent {
                            Text("No Deepgram key is saved. Enter one under Diarization, below — diarization itself doesn't need to be on.")
                        }
                        if asrEnginePreference == .openAI, !openAIDictationKeyPresent {
                            Text("No OpenAI API key is saved. Add an OpenAI model with an API key under \(SettingsHub.path(to: .intelligence)) to use it.")
                        }
                    } else if isCloudDictationLocked {
                        Text("Cloud dictation is off on this phone, so the audio of your questions stays on it.")
                    }
                    Text("On-device \(ASRModelBundle.active.displayName) (~240 MB) transcribes offline and privately — no audio leaves the device. Until it's installed, recognition uses Apple Speech. Language is what the wake word listener and dictation listen in; the wake phrase is also matched as that language's recognizer would spell it.")
                }
            }
            .onAppear {
                asrDownloader.refreshState()
                refreshDictationKeys()
                asrEnginePreference = Config.asrEnginePreference
            }

            // MARK: Diarization
            Section {
                NavigationLink {
                    DiarizationSettingsView()
                } label: {
                    HStack {
                        Label("Diarization", systemImage: "person.2.wave.2")
                        Spacer()
                        Text(isDiarizationOn ? "On" : "Off")
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Label captions and meeting transcripts by speaker (\u{201C}who said what\u{201D}) via Deepgram. Off by default.")
            }

            // MARK: Notification Digest
            Section {
                NavigationLink {
                    DigestSettingsView()
                } label: {
                    HStack {
                        Label("Notification Digest", systemImage: "list.bullet.rectangle")
                        Spacer()
                        Text(digestEnabled ? "On" : "Off")
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                #if AVENKIN_PHONE_ONLY
                Text("\u{201C}What's new\u{201D} — one ranked glance of pending notifications, spoken.")
                #else
                Text("\u{201C}What's new\u{201D} — one ranked glance of pending notifications on the HUD or spoken.")
                #endif
            }

            // MARK: Web Search
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Let the AI search the web itself", isOn: $providerWebSearch)
                        .onChange(of: providerWebSearch) { _, newValue in
                            Config.providerWebSearchEnabled = newValue
                            providerSearchLine = ProviderSearchLive.currentLine()
                            // A new use of the provider's address: Cloud AI Sharing asks about it.
                            NotificationCenter.default.post(name: .cloudServicesChanged, object: nil)
                        }
                    Text(providerSearchLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .onAppear { providerSearchLine = ProviderSearchLive.currentLine() }

                SecretInputField(placeholder: String(localized: "Perplexity API Key"), text: $perplexityKeyInput)
                    .onChange(of: perplexityKeyInput) { _, newValue in
                        Config.setPerplexityAPIKey(newValue)
                        providerSearchLine = ProviderSearchLive.currentLine()
                    }

                if perplexityKeyInput.isEmpty {
                    Link(destination: URL(string: "https://www.perplexity.ai/settings/api")!) {
                        HStack {
                            Label("Get API Key", systemImage: "arrow.up.forward.square")
                            Spacer()
                            Text("perplexity.ai")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                SecretInputField(placeholder: String(localized: "Tavily API Key"), text: $tavilyKeyInput)
                    .onChange(of: tavilyKeyInput) { _, newValue in
                        Config.setTavilyAPIKey(newValue)
                    }

                if tavilyKeyInput.isEmpty {
                    Link(destination: URL(string: "https://app.tavily.com/home")!) {
                        HStack {
                            Label("Get API Key", systemImage: "arrow.up.forward.square")
                            Spacer()
                            Text("tavily.com")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                SecretInputField(placeholder: String(localized: "Brave Search API Key"), text: $braveKeyInput)
                    .onChange(of: braveKeyInput) { _, newValue in
                        Config.setBraveAPIKey(newValue)
                    }

                if braveKeyInput.isEmpty {
                    Link(destination: URL(string: "https://api-dashboard.search.brave.com/")!) {
                        HStack {
                            Label("Get API Key", systemImage: "arrow.up.forward.square")
                            Spacer()
                            Text("brave.com")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                TextField("SearXNG instance URL", text: $searxngBaseURLInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .onChange(of: searxngBaseURLInput) { _, newValue in
                        Config.setSearXNGBaseURL(newValue)
                    }

                if searxngBaseURLInput.isEmpty {
                    Link(destination: URL(string: "https://searx.space")!) {
                        HStack {
                            Label("Find a public instance", systemImage: "arrow.up.forward.square")
                            Spacer()
                            Text("searx.space")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Web Search")
            } footer: {
                Text("Order: Perplexity → Tavily → Brave → SearXNG → Tavily free → DuckDuckGo. With no keys configured, Tavily free runs automatically (rate-limited, no signup). Add a Tavily key to lift the free rate limit.")
            }

            #if !AVENKIN_PHONE_ONLY
            // MARK: Camera Quality
            Section {
                Picker("Resolution", selection: $cameraResolution) {
                    Text("360p (Low)").tag("low")
                    Text("504p (Medium)").tag("medium")
                    Text("720p (High)").tag("high")
                }
                .onChange(of: cameraResolution) { _, value in
                    Config.setCameraResolution(value)
                }

                Picker("Frame Rate", selection: $cameraFrameRate) {
                    Text("2 FPS (Battery Saver)").tag(2)
                    Text("7 FPS").tag(7)
                    Text("15 FPS (Default)").tag(15)
                    Text("24 FPS").tag(24)
                    Text("30 FPS (Max)").tag(30)
                }
                .onChange(of: cameraFrameRate) { _, value in
                    Config.setCameraFrameRate(value)
                }

                Picker("Video Codec", selection: $cameraCodec) {
                    Text("HEVC (Default)").tag(StreamCodecPolicy.hevcSetting)
                    Text("Raw").tag(StreamCodecPolicy.rawSetting)
                }
                .onChange(of: cameraCodec) { _, value in
                    Config.setCameraCodec(value)
                }
            } header: {
                Text("Camera")
            } footer: {
                Text("Changes take effect next time the camera session starts. Higher settings use more battery.\n\nHEVC sends compressed video and the phone decodes it, which is what lets the higher resolutions actually arrive. Switch to Raw only if compressed video misbehaves on your glasses.")
            }

            // MARK: Photos (Plan PI)
            Section {
                Picker("Photo Shape", selection: $photoShape) {
                    Text("Portrait").tag(PhotoShape.portrait)
                    Text("Landscape").tag(PhotoShape.landscape)
                }
                .onChange(of: photoShape) { _, value in
                    Config.setPhotoShape(value)
                }
            } header: {
                Text("Photos")
            } footer: {
                Text("The glasses take upright photos. Landscape keeps the full width and trims the top and bottom of the photos you take with them. In Photos, tap Edit, then Revert to get the whole photo back. For a single photo, say “take a landscape photo”.")
            }
            #endif

            // MARK: Recording & Transcripts
            Section {
                #if !AVENKIN_PHONE_ONLY
                Picker("Video Quality", selection: $recordingBitrate) {
                    Text(automaticBitrateLabel).tag(0)
                    Text("2 Mbps").tag(2_000_000)
                    Text("4 Mbps").tag(4_000_000)
                    Text("8 Mbps").tag(8_000_000)
                    Text("12 Mbps").tag(12_000_000)
                    Text("20 Mbps").tag(20_000_000)
                }
                .onChange(of: recordingBitrate) { _, value in
                    Config.setRecordingBitrate(value == 0 ? nil : value)
                }

                twoCameraRows

                Toggle("Also Save to Photos", isOn: $recordingSaveToPhotos)
                    .onChange(of: recordingSaveToPhotos) { _, value in
                        Config.setRecordingSaveToPhotos(value)
                    }

                folderRow(title: "Video Copy Location",
                          defaultLabel: "None",
                          folderName: recordingFolderName,
                          resetTitle: "Stop Copying to Folder") {
                    showRecordingFolderPicker = true
                } onReset: {
                    Config.clearRecordingFolder()
                    recordingFolderName = nil
                }
                #endif

                folderRow(title: "Transcript Save Location",
                          defaultLabel: "Documents/Transcripts",
                          folderName: transcriptFolderName,
                          resetTitle: "Reset to Default") {
                    showFolderPicker = true
                } onReset: {
                    Config.clearTranscriptFolder()
                    transcriptFolderName = nil
                }
            } header: {
                Text("Recording & Transcripts")
            } footer: {
                #if AVENKIN_PHONE_ONLY
                Text("Every finished recording is kept in the app's own Recordings folder. Pick a folder below to also keep transcripts somewhere you can browse in the Files app.")
                #else
                Text("Automatic scales the recording bitrate to the resolution and frame rate above, which is almost always what you want — a fixed rate either starves 720p or wastes space at 360p. A higher fixed rate fills storage faster and shortens the low-storage warning's estimate.\n\nEvery finished recording is kept in the app's own Recordings folder — that copy always happens, so nothing is lost if you dismiss the share sheet. On top of that it goes to the Glasses album in Photos unless you switch that off. Pick a video or transcript folder below to also keep copies somewhere you can browse in the Files app.")
                #endif
            }
            .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result {
                    Config.setTranscriptFolderURL(url)
                    transcriptFolderName = url.lastPathComponent
                }
            }
            .fileImporter(isPresented: $showRecordingFolderPicker, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result {
                    Config.setRecordingFolderURL(url)
                    recordingFolderName = url.lastPathComponent
                }
            }

            // MARK: Streaming
            Section {
                Picker("Platform", selection: $broadcastPlatform) {
                    Text("YouTube").tag("youtube")
                    Text("Twitch").tag("twitch")
                    Text("Kick").tag("kick")
                    Text("TikTok").tag("tiktok")
                    Text("Custom RTMP").tag("custom")
                }
                .onChange(of: broadcastPlatform) { _, platform in
                    Config.setBroadcastPlatform(platform)
                    // Pre-fill RTMP ingest URL for known platforms (persisted via the
                    // RTMP URL field's own onChange below).
                    switch platform {
                    case "youtube": broadcastRTMPURL = "rtmp://a.rtmp.youtube.com/live2"
                    case "twitch": broadcastRTMPURL = "rtmp://live.twitch.tv/app"
                    case "kick": broadcastRTMPURL = "rtmps://fa723fc1b171.global-contribute.live-video.net/app"
                    case "tiktok": broadcastRTMPURL = "rtmp://push.tiktokcdn.com/live"
                    default: break
                    }
                }

                TextField("RTMP URL", text: $broadcastRTMPURL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onChange(of: broadcastRTMPURL) { _, newValue in
                        Config.setBroadcastRTMPURL(newValue)
                    }

                SecretInputField(placeholder: String(localized: "Stream Key"), text: $broadcastStreamKey)
                    .onChange(of: broadcastStreamKey) { _, newValue in
                        Config.setBroadcastStreamKey(newValue)
                    }

                // Plan KH: folded away for the same reason as Advanced Encoding below. A row each,
                // so VoiceOver stops on every step, and the selected platform's key line only.
                if hipaaMode {
                    Label(BroadcastGoLive.medicalComplianceMessage, systemImage: "lock.shield")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    DisclosureGroup("How to go live") {
                        let platform = GoLivePlatform(stored: broadcastPlatform)
                        ForEach(Array(GoLiveGuide.steps(for: platform).enumerated()), id: \.offset) { index, step in
                            Text(verbatim: "\(index + 1). \(step)")
                                .font(.footnote)
                        }
                        ForEach(GoLiveGuide.phoneCameraNotes, id: \.self) { note in
                            Text(verbatim: note)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Plan KH: the same switch as Hardware & Privacy, where the guide names it.
                BystanderBlurSwitch(appState: appState)

                Picker("Orientation", selection: $broadcastOrientation) {
                    Text("Portrait").tag("portrait")
                    Text("Landscape").tag("landscape")
                }
                .onChange(of: broadcastOrientation) { _, value in
                    Config.setBroadcastOrientation(value)
                }

                Picker("Camera", selection: $broadcastSource) {
                    ForEach(BroadcastVideoSource.available, id: \.rawValue) { source in
                        Text(source.displayLabel).tag(source.rawValue)
                    }
                }
                .onChange(of: broadcastSource) { _, value in
                    Config.setBroadcastDefaultSource(value)
                }

                // Dual Capture is the phone as an inset over the glasses picture.
                #if !AVENKIN_PHONE_ONLY
                Toggle("Dual Capture (picture-in-picture)", isOn: $broadcastDualCapture)
                    .onChange(of: broadcastDualCapture) { _, value in
                        Config.setBroadcastDualCapture(value)
                    }
                #endif

                // Plan CZ: assistant replies played through the phone speaker are audible to the
                // mic and would otherwise be muxed into every stream and recording.
                Toggle("Include Assistant Voice", isOn: $captureIncludesAssistantVoice)
                    .onChange(of: captureIncludesAssistantVoice) { _, value in
                        Config.setCaptureIncludesAssistantVoice(value)
                    }

                // Plan CI: chat read-aloud — read-only Twitch chat spoken to the wearer.
                Toggle("Chat Read-Aloud (Twitch)", isOn: $chatReadbackEnabled)
                    .onChange(of: chatReadbackEnabled) { _, value in
                        Config.setBroadcastChatReadbackEnabled(value)
                    }
                if chatReadbackEnabled {
                    TextField("Twitch Channel", text: $chatChannel)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onChange(of: chatChannel) { _, value in
                            Config.setBroadcastChatChannel(value)
                        }
                    VStack(alignment: .leading) {
                        Text("Spoken messages per minute: \(Int(chatRateCap))")
                        Slider(value: $chatRateCap, in: 2...15, step: 1)
                            .onChange(of: chatRateCap) { _, value in
                                Config.setBroadcastChatRateCap(Int(value))
                            }
                    }
                    Toggle("Mentions Only", isOn: $chatMentionsOnly)
                        .onChange(of: chatMentionsOnly) { _, value in
                            Config.setBroadcastChatMentionsOnly(value)
                        }
                }

                // CY: encoding controls. Folded away because the defaults are the right answer
                // for almost everyone — these exist for the wearer whose ingest or uplink has an
                // opinion, not as a decision the rest have to make on the way to going live.
                DisclosureGroup("Advanced Encoding", isExpanded: $showAdvancedBroadcast) {
                    Picker("Frame Rate", selection: $broadcastFrameRate) {
                        Text("15 FPS").tag(15)
                        Text("24 FPS").tag(24)
                        Text("30 FPS").tag(30)
                    }
                    .onChange(of: broadcastFrameRate) { _, value in
                        Config.setBroadcastFrameRate(value)
                    }

                    Picker("Video Bitrate", selection: $broadcastBitrate) {
                        Text(automaticBroadcastBitrateLabel).tag(0)
                        Text(VideoBitratePolicy.megabitLabel(1_000_000)).tag(1_000_000)
                        Text(VideoBitratePolicy.megabitLabel(2_000_000)).tag(2_000_000)
                        Text(VideoBitratePolicy.megabitLabel(3_000_000)).tag(3_000_000)
                        Text(VideoBitratePolicy.megabitLabel(4_500_000)).tag(4_500_000)
                        Text(VideoBitratePolicy.megabitLabel(6_000_000)).tag(6_000_000)
                    }
                    .onChange(of: broadcastBitrate) { _, value in
                        Config.setBroadcastBitrate(value == 0 ? nil : value)
                    }

                    Picker("Keyframe Interval", selection: $broadcastKeyframeInterval) {
                        Text("1 second").tag(1)
                        Text("2 seconds").tag(2)
                        Text("4 seconds").tag(4)
                    }
                    .onChange(of: broadcastKeyframeInterval) { _, value in
                        Config.setBroadcastKeyframeIntervalSeconds(value)
                    }

                    Picker("Audio Bitrate", selection: $broadcastAudioBitrate) {
                        Text("64 kbps").tag(64_000)
                        Text("96 kbps").tag(96_000)
                        Text("128 kbps").tag(128_000)
                        Text("192 kbps").tag(192_000)
                    }
                    .onChange(of: broadcastAudioBitrate) { _, value in
                        Config.setBroadcastAudioBitrate(value)
                    }

                    Text("The video bitrate is a ceiling, not a promise: a struggling uplink is met by stepping down and recovering slowly, which keeps the stream alive where holding the number would drop it. A dropped connection reconnects on its own and resumes the same broadcast.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Live Streaming")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if hipaaMode {
                        EmptyView()
                    } else if broadcastRTMPURL.isEmpty || broadcastStreamKey.isEmpty {
                        Text("Enter both the RTMP URL and stream key from your streaming platform to go live.")
                    } else {
                        Text(verbatim: GoLiveGuide.readyLine(for: GoLivePlatform(stored: broadcastPlatform)))
                    }
                    Text("Microphone audio keeps flowing to streams and recordings whether or not wake-word listening is on. Spoken replies coming out of the phone speaker are muted from the capture — turn this on to let your audience hear them too.")
                }
            }

        }
        .navigationTitle("Services")
        .ogFormStyle()
    }

    /// One folder-picker row: names the chosen folder with a Change/Reset pair, or offers the
    /// picker with the default destination shown alongside. Shared by the recording-copy and
    /// transcript rows, which differ only in their words.
    @ViewBuilder
    private func folderRow(title: LocalizedStringKey,
                           defaultLabel: LocalizedStringKey,
                           folderName: String?,
                           resetTitle: LocalizedStringKey,
                           onChoose: @escaping () -> Void,
                           onReset: @escaping () -> Void) -> some View {
        if let folderName {
            HStack {
                Image(systemName: "folder.fill")
                    .foregroundStyle(.secondary)
                Text(folderName)
                    .lineLimit(1)
                Spacer()
                Button("Change", action: onChoose)
                    .font(.caption)
            }
            Button(resetTitle, role: .destructive, action: onReset)
        } else {
            Button(action: onChoose) {
                HStack {
                    Text(title)
                    Spacer()
                    Text(defaultLabel)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    #if !AVENKIN_PHONE_ONLY
    /// Plan OM: the phone camera beside the glasses in a saved recording.
    @ViewBuilder
    private var twoCameraRows: some View {
        Picker("Add Phone Camera", selection: $recordingPhoneCamera) {
            Text("Off").tag(RecordingPhoneCamera.off)
            Text("Phone (Back)").tag(RecordingPhoneCamera.back)
            Text("Phone (Front)").tag(RecordingPhoneCamera.front)
        }
        .onChange(of: recordingPhoneCamera) { _, value in
            Config.setRecordingPhoneCamera(value)
            guard value != .off else { return }
            // Asked for here, by the person choosing it, and never by a recording starting.
            Task { phoneCameraDenied = await !AVCaptureDevice.requestAccess(for: .video) }
        }

        if recordingPhoneCamera != .off {
            Picker("Phone Picture", selection: $recordingLayout) {
                Text("Bottom Right").tag(TwoCameraLayout.bottomRight)
                Text("Bottom Left").tag(TwoCameraLayout.bottomLeft)
                Text("Top Right").tag(TwoCameraLayout.topRight)
                Text("Top Left").tag(TwoCameraLayout.topLeft)
                Text("Half and Half").tag(TwoCameraLayout.half)
            }
            .onChange(of: recordingLayout) { _, value in Config.setRecordingLayout(value) }

            Text(phoneCameraDenied
                 ? "Avenkin isn't allowed to use the phone camera, so recordings have the glasses alone. Allow it in iOS Settings › Avenkin."
                 : "Recordings show the glasses and phone cameras together. The phone camera works only while Avenkin is on screen, and it can't be blurred, so it's left out while Blur Bystander Faces is on. The glasses keep recording either way.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .onAppear {
                    let status = AVCaptureDevice.authorizationStatus(for: .video)
                    phoneCameraDenied = status == .denied || status == .restricted
                }
        }
    }
    #endif

    /// "Automatic (~8 Mbps at 720p)" — previews what `VideoBitratePolicy` will pick for the
    /// resolution and frame rate currently selected above, so the row means something. The
    /// recorder measures real frames rather than trusting the tier, hence the "~".
    private var automaticBitrateLabel: String {
        let size = StreamConfigPolicy.encodedSize(for: cameraResolution)
        let bps = VideoBitratePolicy.bitrate(
            width: size.width,
            height: size.height,
            frameRate: Double(cameraFrameRate),
            profile: .disk
        )
        // Width is the short edge (the tiers are portrait), so it names the tier the same way
        // the Resolution picker above does: 360p / 504p / 720p.
        let rate = VideoBitratePolicy.megabitLabel(bps)
        let width = size.width
        return String(localized: "Automatic (~\(rate) at \(width)p)")
    }

    /// CY: the same preview for the broadcast, on the `.rtmp` profile and the broadcast's own
    /// geometry and frame rate — so the "Automatic" row names the number it will actually pick
    /// rather than leaving the wearer to guess against the recording one above.
    private var automaticBroadcastBitrateLabel: String {
        let size = BroadcastGeometry.outputSize(orientation: broadcastOrientation)
        let bps = VideoBitratePolicy.bitrate(
            width: size.width,
            height: size.height,
            frameRate: Double(broadcastFrameRate),
            profile: .rtmp
        )
        let rate = VideoBitratePolicy.megabitLabel(bps)
        return String(localized: "Automatic (~\(rate))")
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
