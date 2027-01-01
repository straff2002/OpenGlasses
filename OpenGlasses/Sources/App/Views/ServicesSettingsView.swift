import SwiftUI
import AVFoundation
import Speech
import UniformTypeIdentifiers

/// Sub-settings view for optional service integrations.
/// Accessed via NavigationLink from the main SettingsView.
struct ServicesSettingsView: View {
    @ObservedObject var appState: AppState
    @AppStorage("diarizationEnabled") private var diarizationEnabled = false
    /// Observed so the view redraws when the mode changes; the value is `Config.hipaaMode`, which an
    /// organisation's profile may pin on (Plan NJ §7).
    @AppStorage("hipaaMode") private var hipaaModeStored = false
    private var hipaaMode: Bool { Config.hipaaMode }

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

    @State private var ttsEnginePreference: TTSEnginePreference = Config.ttsEnginePreference

    // Speech recognition (Additional Capabilities #8 — on-device SenseVoice ASR)
    @State private var asrEnginePreference: ASREnginePreference = Config.asrEnginePreference
    /// The recogniser language: automatic (the phone's language) or a pinned locale. The setting
    /// existed with no way to set it; a bilingual wearer whose phone is in one language and whose
    /// wake phrase and dictation are in another had no switch (Korean tester, 2026-10-09).
    @State private var speechLocale: String = Config.speechRecognitionLocale
    @State private var maoriNoticeShown = false
    private var speechLocales: [(id: String, name: String)] {
        SFSpeechRecognizer.supportedLocales()
            .map { locale -> (id: String, name: String) in
                let id = locale.identifier
                return (id, Locale.current.localizedString(forIdentifier: id) ?? id)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    /// Downloads for transcribing recordings in the language chosen here (Plan PX).
    private var recordingLanguageModels: [TinyASRModelBundle] {
        // Read so the rows follow the picker.
        _ = speechLocale
        return RecordingLanguageModelRow.bundlesForSettings(locale: SpeechLocaleResolver.current)
    }
    /// Drives the on-device SenseVoice model download + status row.
    @StateObject private var asrDownloader = ASRModelDownloader()
    /// Plan JM P2: whether each cloud recogniser's key is saved, read when the screen appears.
    @State private var deepgramDictationKeyPresent = false
    @State private var openAIDictationKeyPresent = false
    @State private var elevenLabsDictationKeyPresent = false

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
        elevenLabsDictationKeyPresent = !Config.elevenLabsAPIKey.isEmpty
    }

    var body: some View {
        Form {
            // MARK: Voice Engine
            // Plan PN: the voice, its keys, its lists and the on-device download are all on
            // Assistant › Voice. This is a link to that page.
            Section {
                NavigationLink {
                    ModelRolePickerScreen(appState: appState, role: .voice) {
                        ttsEnginePreference = Config.ttsEnginePreference
                    }
                } label: {
                    LabeledContent("Voice Engine", value: ttsEnginePreference.displayName)
                }
            }
            .onAppear { ttsEnginePreference = Config.ttsEnginePreference }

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
                    // Only ElevenLabs hears it. A choice already made stays listed, so the row can show it.
                    if recognizerShown == .elevenLabs || speechLocale == SpeechLocaleResolver.maori {
                        Text("Māori").tag(SpeechLocaleResolver.maori)
                    }
                    ForEach(speechLocales, id: \.id) { locale in
                        Text(locale.name).tag(locale.id)
                    }
                }
                .onChange(of: speechLocale) { _, newValue in
                    Config.setSpeechRecognitionLocale(newValue)
                    maoriNoticeShown = newValue == SpeechLocaleResolver.maori
                    appState.wakeWordService.reloadRecognizer()
                    appState.transcriptionService.reloadRecognizer()
                }
                .maoriNotice(isPresented: $maoriNoticeShown)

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

                ForEach(recordingLanguageModels, id: \.id) { bundle in
                    RecordingLanguageModelRow(bundle: bundle, canRemove: true)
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
                        if asrEnginePreference == .elevenLabs, !elevenLabsDictationKeyPresent {
                            Text("No ElevenLabs API key is saved. Add one under Voice to use it.")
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
}
