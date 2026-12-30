import SwiftUI

// MARK: - Voice & Triggers

/// Wake word + hands-free trigger settings (always visible, including Simple Mode).
struct VoiceTriggersSettingsScreen: View {
    @ObservedObject var appState: AppState
    @AppStorage("wakePhrase") private var wakePhrase = Config.defaultWakePhrase

    // Plan FE P3. Seeded from the live preference and written straight back through `Config`, so
    // the clamp and the defaulting stay in one place rather than being re-implemented per control.
    @State private var pauseWindow = SpeechContinuationPolicy.nearestPreset(to: Config.speechPauseWindow)
    @State private var bargeInEnabled = Config.speechBargeInEnabled
    @State private var singleQuestion = Config.singleQuestionPerActivation
    // Plan JM P1 — "Check what I said before sending", read back through `Config` for the clamp.
    @State private var checkBeforeSending = Config.checkBeforeSendingEnabled
    @State private var checkBeforeSendingSeconds = Config.checkBeforeSendingSeconds
    /// Plan KH P2: moved from AI & Personality, in plain words.
    @State private var ignoreNearbyChatter = Config.intentClassifierEnabled

    // Plan FE P6. The typed name, written straight back through `Config` so the validation lives
    // in one place; `nameRefused` carries the one reason a keystroke can be turned away.
    @State private var assistantName = Config.assistantDisplayName
    @State private var nameRefused = false

    // Plan HP P2 item 10 — the "Connecting to Avenkin AI" line, read back through `Config` so an
    // organisation's pin wins.
    @State private var aiConnectionCueEnabled = Config.aiConnectionCueEnabled
    @ObservedObject private var adminGate = AdminGate.shared
    // Plan LA — the done tone after an action. Hidden in Simple Mode, which always speaks.
    @AppStorage("quietAfterActionsEnabled") private var quietAfterActions = false
    @AppStorage("agentSpeakerModeEnabled") private var speakerMode = false
    @AppStorage("simpleModeEnabled") private var simpleModeEnabled = false

    private let wakePhrasePresets = Config.wakePhrasePresets

    /// The misrecognitions currently being listened for alongside the phrase. Shown because a
    /// custom phrase now gets generated ones, and a wake word that answers to words the wearer
    /// never chose should say so.
    private var customAlternatives: [String] {
        wakePhrasePresets.contains(wakePhrase) ? [] : Config.alternativeWakePhrases
    }

    /// Store a new wake phrase, carrying the alternatives with it.
    ///
    /// The alternatives follow the phrase only while they are still the previous phrase's
    /// suggestions. Once they have been edited — in the persona editor, which writes the same
    /// list — they are the wearer's, and changing the phrase must not silently discard them.
    private func adoptWakePhrase(_ phrase: String, replacing previous: String) {
        Config.setWakePhrase(phrase)
        let inherited = Config.defaultAlternativesForPhrase(previous)
        if Config.alternativeWakePhrases == inherited {
            Config.setAlternativeWakePhrases(Config.defaultAlternativesForPhrase(phrase))
        }
        wakePhrase = phrase.lowercased()
    }

    /// Plan ON: what "go to sleep" does, and a button for each way. The words shown are the ones the
    /// speech recogniser's language listens for.
    @ViewBuilder
    private var sleepControls: some View {
        let phrases = AssistantSleepPhrases.set(forLanguage: SpeechLocaleResolver.current.identifier)
        Group {
            if let sleep = phrases?.sleep.first, let wake = phrases?.wake.first {
                Text("Say “\(sleep)” and the assistant ignores its wake phrase until you say the wake phrase and then “\(wake)”, or tap the mic. The microphone stays on while it's asleep. To close the microphone, turn off Listen for Wake Phrase.")
            } else {
                Text("Go to Sleep ends the conversation. Your wake phrase or a tap on the mic wakes the assistant. The microphone stays on while it's asleep. To close the microphone, turn off Listen for Wake Phrase.")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)

        if appState.assistantAsleep {
            Button {
                appState.wakeAssistant(PrivacyToken("settings"))
            } label: {
                Label("Wake Up", systemImage: "sun.max")
            }
        } else {
            Button {
                Task { await appState.putAssistantToSleep(.settings) }
            } label: {
                Label("Go to Sleep", systemImage: "moon.zzz")
            }
        }
    }

    var body: some View {
        Form {
            // MARK: Assistant Name (Plan FE P6)
            Section {
                TextField(AssistantIdentity.defaultName, text: $assistantName)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .accessibilityLabel("Assistant name")
                    .onChange(of: assistantName) { _, newValue in
                        nameRefused = !Config.setAssistantDisplayName(newValue)
                        if !nameRefused { appState.llmService.invalidateOnDeviceSession() }
                    }

                if nameRefused {
                    Text("That name can't be used. Keep it to 40 characters on one line.")
                        .font(.footnote)
                        .foregroundStyle(OGTheme.warnLabel)
                }

                Button("Reset to \(AssistantIdentity.defaultName)") {
                    assistantName = AssistantIdentity.defaultName
                }
                .disabled(AssistantIdentity.isDefaultName(assistantName))
            } header: {
                Text("Assistant Name")
            } footer: {
                Text("What your assistant calls itself, and what this app calls it. Say your wake phrase as before — changing the name does not change voice activation. A name is only a name: \"Claude\" or \"Codex\" does not pick an AI provider or a coding backend. New conversations and new live sessions use the new name; a live session already running keeps the name it started with until it reconnects.")
            }

            // MARK: Wake Word
            Section {
                // The master listening switch. It used to be reachable only from the Lock Screen
                // Live Activity, Control Center, the widget and Siri — so an "off" left by any of
                // them could not be seen or undone in the app, and read as a wake word that
                // worked once per launch (build 420).
                InfoToggle(
                    title: "Listen for Wake Phrase",
                    isOn: Binding(
                        get: { appState.listeningEnabled },
                        set: { appState.setListeningEnabled($0) }
                    ),
                    info: "The master switch for hands-free listening. Off, the app never listens for the wake phrase — not at launch, not after an answer. The Lock Screen button, Control Center, the widget and Siri change this same switch."
                )

                if !appState.listeningEnabled {
                    Text("Listening is off, so the wake phrase won't start a conversation. It may have been turned off from the Lock Screen, Control Center or Siri.")
                        .font(.footnote)
                        .foregroundStyle(OGTheme.warnLabel)
                }

                if appState.assistantCanSleep { sleepControls }

                Picker("Wake Phrase", selection: Binding(
                    get: { wakePhrase.isEmpty ? Config.defaultWakePhrase : wakePhrase },
                    set: { newValue in adoptWakePhrase(newValue, replacing: wakePhrase) }
                )) {
                    // The new name first; the old name's phrases below it for one App Store
                    // version (Plan FY P3.2). Tags match `Config.wakePhrasePresets`.
                    // Verbatim, never translated: the label is what to say, and the listener
                    // matches the English phrase in the tag. Translated, "Ei, computador" was
                    // shown for a phrase that only "hey computer" wakes.
                    Text(verbatim: "Avenkin").tag("avenkin")
                    Text(verbatim: "Hey Avenkin").tag("hey avenkin")
                    #if !AVENKIN_PHONE_ONLY
                    Text(verbatim: "OpenGlasses").tag("openglasses")
                    Text(verbatim: "Hey OpenGlasses").tag("hey openglasses")
                    #endif
                    Text(verbatim: "Hey Claude").tag("hey claude")
                    Text(verbatim: "Hey Jarvis").tag("hey jarvis")
                    Text(verbatim: "Hey Computer").tag("hey computer")
                    Text(verbatim: "Hey Assistant").tag("hey assistant")
                    #if !AVENKIN_PHONE_ONLY
                    Text(verbatim: "Hey Rayban").tag("hey rayban")
                    #endif
                    if Config.isCustomWakePhrase(wakePhrase, presets: wakePhrasePresets) {
                        Text("Custom: \(wakePhrase)").tag(wakePhrase)
                    }
                }

                // Free text, matching the persona editor. The picker alone meant the one phrase a
                // wearer might actually want — their own name for the assistant, or a short call
                // sign — could only be set by editing a persona, which is a different screen with
                // a different list of phrases and no indication it is the same setting.
                TextField("Custom wake phrase", text: Binding(
                    get: { wakePhrase },
                    set: { newValue in
                        let phrase = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        adoptWakePhrase(phrase, replacing: wakePhrase)
                    }
                ))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityLabel("Custom wake phrase")

                if !customAlternatives.isEmpty {
                    Text("Also listening for: \(customAlternatives.joined(separator: ", "))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                InfoToggle(
                    title: "Push-to-Talk Mode",
                    isOn: Binding(
                        get: { Config.silentMode },
                        set: { appState.setPushToTalk($0) }
                    ),
                    info: "Turns off the always-on wake-word listener so the mic isn't held in the background — fixes conflicts with music/podcasts playing at the same time. Start a conversation on demand instead: the iPhone Action Button (\"Ask Avenkin\"), Siri, the home screen widget, the Apple Watch, or a manual mic tap."
                )

                InfoToggle(
                    title: "Open App for Siri Questions",
                    isOn: Binding(
                        get: { Config.siriAskOpensApp },
                        set: { Config.setSiriAskOpensApp($0) }
                    ),
                    info: "When you say \"Hey Siri, ask Avenkin…\", the answer is normally spoken hands-free without opening the app. Turn this on if Siri says Avenkin isn't running — it launches the app first so the question always goes through, at the cost of bringing the app to the foreground."
                )

                // Plan LA decision 1: off by default, and never offered in Simple Mode.
                if !simpleModeEnabled {
                    InfoToggle(
                        title: "Quiet After Actions",
                        isOn: $quietAfterActions,
                        info: "When something you asked for has fully happened, play a short tone instead of saying so. Anything partly done, or any question, is still spoken. The reply still shows on screen, and saying \"what was that?\" straight afterwards reads it out. With VoiceOver and Speak What Each Sound Means on, you also hear \"Done\" after the tone."
                    )
                }

                InfoToggle(
                    title: "Speaker Mode",
                    isOn: $speakerMode,
                    info: "Lets agents, reminders, My Day, the notification digest, price drops, memory suggestions, saved parking spots and stream chat speak through your phone's own speaker. When off, anything that would play there arrives as a notification instead. They still speak through headphones or anything else you're connected to, and answers to what you ask are always spoken."
                )

                // Plan OO: a sound for each moment of a conversation, and the Thinking Sound switch.
                NavigationLink {
                    SoundsSettingsView(appState: appState)
                } label: {
                    Label("Sounds", systemImage: "speaker.wave.2")
                }

                // Plan HP P2 item 10. An organisation may pin it on (drawn read-only, with its
                // name), never off.
                if adminGate.presentation(.key(.aiConnectionCueEnabled)).isShown {
                    InfoToggle(
                        title: String(localized: "Say \"Connecting to Avenkin AI\" at Voice Startup"),
                        isOn: Binding(
                            get: { aiConnectionCueEnabled },
                            set: { newValue in
                                Config.aiConnectionCueEnabled = newValue
                                aiConnectionCueEnabled = Config.aiConnectionCueEnabled
                            }
                        ),
                        info: String(localized: "Once each time you open the app, before the first answer or as a live session connects, the assistant says \"Connecting to Avenkin AI.\" — and \"Starting Avenkin AI translation.\" when a translation starts. The very first conversation always gives a longer introduction, whatever this says. When a translation plays from the iPhone's loudspeaker, the person you're talking to is told it's an AI translation in their language; that line isn't affected by this switch.")
                    )
                    .disabled(PolicyEnvelope.isLocked(.aiConnectionCueEnabled))
                    ManagedSettingNote(key: .aiConnectionCueEnabled)
                }
            } header: {
                Text("Voice")
            } footer: {
                Text("The phrase that starts a conversation — pick one or type your own. A short phrase (one word) is matched exactly, so choose something you don't say often. Push-to-Talk Mode stops the always-listening mic (so it won't fight other audio) — trigger on demand via the Action Button, Siri, widget, or watch.")
            }

            // MARK: Pause & Interruptions (Plan FE P3)
            Section {
                Picker("Pause Before Answering", selection: Binding(
                    get: { pauseWindow },
                    set: { newValue in
                        pauseWindow = newValue
                        Config.setSpeechPauseWindow(newValue)
                    }
                )) {
                    Text("Quick (1.5 seconds)").tag(1.5)
                    Text("Standard (2 seconds)").tag(2.0)
                    Text("Relaxed (3 seconds)").tag(3.0)
                    Text("Patient (4 seconds)").tag(4.0)
                    Text("Dictation (6 seconds)").tag(6.0)
                }

                InfoToggle(
                    title: "Interrupt When You Speak",
                    isOn: Binding(
                        get: { bargeInEnabled },
                        set: { newValue in
                            bargeInEnabled = newValue
                            Config.setSpeechBargeInEnabled(newValue)
                        }
                    ),
                    info: "On, the assistant stops talking the moment it hears you, so you can cut in without waiting for it to finish. Turn it off if it keeps being interrupted by people talking nearby or by its own voice coming back through the microphone. While it is speaking through the iPhone's own loudspeaker — or through anything on Bluetooth while you talk into the iPhone's microphone — only \"stop\" or the wake phrase interrupt it: the phone's microphone hears the answer, and the room, too clearly to tell you apart. Saying \"stop\", or the wake phrase, interrupts it either way."
                )

                InfoToggle(
                    title: "One Question at a Time",
                    isOn: Binding(
                        get: { singleQuestion },
                        set: { newValue in
                            singleQuestion = newValue
                            Config.singleQuestionPerActivation = newValue
                        }
                    ),
                    info: "On, each answer ends the conversation: say the wake phrase or tap the mic to ask the next thing. When the answer asks you something back, the microphone stays open for your reply. Off, the microphone opens again after every answer so you can carry on talking. On by default with Field Assist."
                )
            } header: {
                Text("Pause & Interruptions")
            } footer: {
                Text("How long the assistant waits after you stop speaking before it answers. Choose a longer pause if it cuts you off mid-sentence, or Dictation to speak a paragraph a sentence at a time. Changes apply from your next turn — a turn already under way keeps the pause it started with. These apply to wake-word conversations; live sessions use the provider's own timing.")
            }

            // MARK: Conversation (Plan JM P1)
            Section {
                Toggle("Check what I said before sending", isOn: Binding(
                    get: { checkBeforeSending },
                    set: { newValue in
                        checkBeforeSending = newValue
                        Config.checkBeforeSendingEnabled = newValue
                    }
                ))
                if checkBeforeSending {
                    Stepper(value: Binding(
                        get: { checkBeforeSendingSeconds },
                        set: { newValue in
                            Config.checkBeforeSendingSeconds = newValue
                            checkBeforeSendingSeconds = Config.checkBeforeSendingSeconds
                        }
                    ), in: SendReviewPolicy.Countdown.minimumSeconds...SendReviewPolicy.Countdown.maximumSeconds,
                       step: 1) {
                        HStack {
                            Text("Seconds before sending")
                            Spacer()
                            Text("\(Int(checkBeforeSendingSeconds)) s")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .accessibilityValue("\(Int(checkBeforeSendingSeconds)) seconds")
                }

                InfoToggle(
                    title: "Ignore nearby chatter",
                    isOn: Binding(
                        get: { ignoreNearbyChatter },
                        set: { newValue in
                            ignoreNearbyChatter = newValue
                            Config.setIntentClassifierEnabled(newValue)
                        }
                    ),
                    info: "Checks whether what it heard was meant for the assistant or was just background talk, so it stays quiet for people nearby, the TV, or you thinking aloud. To check, it sends the words it heard to your AI provider, OpenAI or Groq, using the key you added, and it does nothing without one of those models. It works with the wake word, not in live sessions."
                )
            } header: {
                Text("Conversation")
            } footer: {
                Text("Your words appear in the text bar for a moment before they go. Leave them and they send themselves; touch them to edit. Only while this screen is in front of you — a turn with the screen off, in CarPlay or from the Watch sends as usual.")
            }

            // MARK: Hands-Free Triggers
            Section {
                ForEach(AlternativeTrigger.available) { trigger in
                    InfoToggle(
                        title: trigger.displayName,
                        isOn: Binding(
                            get: { Config.alternativeTriggerEnabled(trigger) },
                            set: { newValue in
                                Config.setAlternativeTriggerEnabled(trigger, newValue)
                                appState.alternativeTriggers.refresh()
                            }
                        ),
                        info: trigger.detail
                    )
                }
            } header: {
                Text("Hands-Free Triggers")
            } footer: {
                Text("Shake the phone to start the assistant without the wake word. Off by default.")
            }

            // Plan OF decision 4.
            Section {
                NavigationLink {
                    ButtonsAndGesturesView(appState: appState)
                } label: {
                    Label("Buttons and Gestures", systemImage: "gamecontroller")
                }
            } footer: {
                Text("What a Bluetooth controller's buttons do, and every other button and gesture Avenkin hears.")
            }

            ExperimentalSection(appState: appState, area: .voice)
        }
        .navigationTitle("Voice & Triggers")
        .ogFormStyle()
        // As it did under AI & Personality: the listener reads this when it starts.
        .onDisappear { appState.restartWakeWordIfIdle() }
    }
}

// MARK: - AI & Personality

/// Models, personas, system prompt, and behaviour settings (owner-only; hidden in Simple Mode).
/// When the assistant gets every tool's full definition with each request, and when it gets a
/// core set and looks the rest up (Plan IU, `ToolExposurePolicy`). Hidden with the rest of AI &
/// Personality in Simple Mode.
struct ToolDefinitionsSettingsSection: View {
    let presentation: SettingPresentation
    @State private var mode = Config.userToolDefinitionsMode

    var body: some View {
        if presentation.isShown {
            Section {
                if presentation.isEditable {
                    Picker("Look Up Tools on Demand", selection: $mode) {
                        ForEach(ToolDefinitionsMode.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .onChange(of: mode) { _, newValue in
                        Config.setToolDefinitionsMode(newValue)
                    }
                } else {
                    LabeledContent("Look Up Tools on Demand", value: Config.toolDefinitionsMode.label)
                    ManagedLockNote(organization: ManagedLockReason.organization)
                }
            } header: {
                Text("Tools")
            } footer: {
                Text("With a model that has little room, the assistant gets full instructions for everyday tools and looks up any other tool when it needs it, leaving more room for your conversation. Automatic does this only when the instructions for every tool would fill more than a tenth of the model's room. Always does it with every model. Never sends every tool's instructions with every request.")
            }
        }
    }
}

struct AIPersonalitySettingsScreen: View {
    @ObservedObject var appState: AppState
    /// Plan KH P2: this is the hub's Assistant page, so Voice & Triggers is one row at the top. Both
    /// are too long to share a page, and the models are what most people come here for.
    var showsVoiceLink = false
    /// Plan HA C4: a page whose only control the organisation pinned is not linked.
    @ObservedObject private var adminGate = AdminGate.shared
    @AppStorage("activePromptPresetId") private var activePresetId = "preset-default"
    @AppStorage("savedPersonas") private var savedPersonasData = Data()

    // Model configs editing
    @State private var modelConfigs: [ModelConfig] = Config.savedModels
    @State private var editingModel: ModelConfig? = nil
    @State private var showAddModel = false
    @ScaledMetric(relativeTo: .body) private var modelRowMinHeight: CGFloat = 44
    /// Plan KA P1: what a key just added can also do, until each is used or the card dismissed.
    @State private var keyCard: ModelRoleKeyCard?
    @State private var keyCardError: String?
    @State private var rolesRevision = 0

    // Intelligence settings
    @State private var autoModelRoutingEnabled = Config.autoModelRoutingEnabled
    /// Plan HY P1 — the same key `Config.liveIdleMinutes` reads; `0` is Off.
    @AppStorage(Config.liveIdleMinutesKey) private var liveIdleMinutes = Config.liveIdleMinutesDefault

    var body: some View {
        Form {
            if showsVoiceLink {
                Section {
                    NavigationLink {
                        SettingsCategoryScreen(appState: appState, id: .voice)
                    } label: {
                        SettingsLinkLabel(.voice)
                    }
                }
            }

            // MARK: AI Models
            Section {
                ForEach(modelConfigs) { model in
                    Button {
                        editingModel = model
                    } label: {
                        modelRow(model)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Self.spokenModelRow(
                        name: model.name,
                        provider: model.providerDisplayName,
                        badge: Self.modelAuthBadge(
                            provider: model.llmProvider,
                            hasKey: !model.apiKey.isEmpty,
                            chatgptConnected: ChatGPTOAuthService.shared.isConnected,
                            googleConnected: GoogleOAuthService.shared.isConnected,
                            xaiConnected: XAIOAuthService.shared.isConnected),
                        vision: model.visionEnabled,
                        kindWarning: Self.savedModelWarnings(model).isEmpty
                            ? nil : Self.savedModelWarnings(model).joined(separator: ", ")
                    ))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Double-tap to edit")
                }
                .onDelete { indexSet in
                    modelConfigs.remove(atOffsets: indexSet)
                }

                Button {
                    showAddModel = true
                } label: {
                    Label("Add Model", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("AI Models")
            } footer: {
                Text("Models are the AI you talk to. Add a key for any provider you want — you can switch between them anytime from the main screen.")
            }

            // MARK: Roles (Plan KA P1)
            if let keyCard {
                ModelRoleSuggestionCard(title: keyCard.title, suggestions: keyCard.suggestions,
                                        onUse: { chosen in
                                            let result = keyCard.applying(chosen, appState: appState)
                                            self.keyCard = result.card
                                            keyCardError = result.error
                                            modelConfigs = Config.savedModels
                                            rolesRevision += 1
                                        },
                                        onDismiss: {
                                            self.keyCard = nil
                                            keyCardError = nil
                                        })
                if let keyCardError {
                    OGStatusLabel(keyCardError, kind: .error)
                }
            }
            ModelRolesSection(appState: appState, revision: rolesRevision) {
                modelConfigs = Config.savedModels
            }

            Section {
                NavigationLink {
                    RealtimeModelsView()
                } label: {
                    Label("Realtime Models", systemImage: "waveform")
                }
                // Plan HY P1: how long a live session may go without you before it ends.
                Stepper(value: $liveIdleMinutes, in: 0...Config.liveIdleMinutesRange.upperBound,
                        step: 5) {
                    HStack {
                        Text("End a quiet session")
                        Spacer()
                        Text(LiveIdlePolicy.settingValue(minutes: liveIdleMinutes))
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityValue(LiveIdlePolicy.spokenSettingValue(minutes: liveIdleMinutes))
                LivePresetPicker()
            } header: {
                Text("Live conversation")
            } footer: {
                Text("When nobody has spoken, typed, touched the controls or used a tool for this long, the live session says it is about to end, waits 30 seconds, then ends. The assistant's own speech doesn't count.")
            }

            // MARK: Personality
            Section {
                NavigationLink {
                    PersonasView()
                } label: {
                    HStack {
                        Label("Personas", systemImage: "person.2")
                        Spacer()
                        Text("\(enabledPersonaCount) active")
                            .foregroundStyle(.secondary)
                    }
                }

                NavigationLink {
                    PromptPresetsView(appState: appState)
                } label: {
                    HStack {
                        Label("System Prompt", systemImage: "text.quote")
                        Spacer()
                        Text(Config.savedPresets.first { $0.id == activePresetId }?.displayName ?? String(localized: "Default"))
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Personality")
            } footer: {
                Text("Personas are different characters with their own model + prompt (e.g. a museum docent, a fitness coach). System Prompt tweaks the default voice and behaviour.")
            }

            // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
            // MARK: — Intelligence
            // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

            Section {
                OfflineHandoffSettingsRow(appState: appState)

                NavigationLink {
                    SmartRoutingView(
                        autoModelRoutingEnabled: $autoModelRoutingEnabled,
                        modelConfigs: modelConfigs
                    )
                } label: {
                    HStack {
                        Label("Smart Routing", systemImage: "arrow.triangle.branch")
                        Spacer()
                        Text(autoModelRoutingEnabled ? "On" : "Off")
                            .foregroundStyle(.secondary)
                    }
                }

                NavigationLink {
                    LLMImageSettingsView()
                } label: {
                    HStack {
                        Label("Vision Images", systemImage: "photo.badge.arrow.down")
                        Spacer()
                        Text(Config.llmImagePreset.displayName)
                            .foregroundStyle(.secondary)
                    }
                }

                // With Agent Mode pinned off, the page is its switch and nothing else (the rest of it
                // needs Agent Mode on), so the technician is not given a link to an empty page.
                if adminGate.presentation(.key(.agentModeEnabled)).isShown {
                    NavigationLink {
                        AgenticFeaturesView(agentDocs: appState.agentDocs, localLLM: appState.localLLMService)
                            .environmentObject(appState)
                    } label: {
                        HStack {
                            Label("Agentic Features", systemImage: "bolt.badge.automatic")
                            Spacer()
                            if Config.agentModeEnabled {
                                Text("On")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("How It Behaves")
            } footer: {
                Text("Smart Routing picks the right model for the task; Agentic Features let the AI take multi-step actions on its own.")
            }

            // Plan IU: on-demand tool definitions. Pinned by an organisation's profile, the row is
            // hidden from the technician and read-only for the administrator.
            ToolDefinitionsSettingsSection(presentation: adminGate.presentation(.key(.organizationToolDefinitionsMode)))

            ExperimentalSection(appState: appState, area: .models)
        }
        .navigationTitle(showsVoiceLink ? String(localized: "Assistant") : String(localized: "AI & Personality"))
        .ogFormStyle()
        .sheet(item: $editingModel) { model in
            ModelEditorView(model: model) { updated in
                if let idx = modelConfigs.firstIndex(where: { $0.id == updated.id }) {
                    modelConfigs[idx] = updated
                    Config.setSavedModels(modelConfigs)
                    rolesRevision += 1
                }
            }
        }
        // A live model added from the sheet's Realtime tab becomes the Live role's value.
        .onChange(of: showAddModel) { _, showing in
            if !showing { rolesRevision += 1 }
        }
        .sheet(isPresented: $showAddModel) {
            AddModelView { newModel, listed in
                modelConfigs.append(newModel)
                Config.setSavedModels(modelConfigs)
                keyCardError = nil
                keyCard = ModelRoleKeyCard.forAdded(newModel, listed: listed)
                rolesRevision += 1
            }
        }
        .onDisappear {
            saveSettings()
        }
    }

    private var enabledPersonaCount: Int {
        _ = savedPersonasData
        return Config.enabledPersonas.count
    }

    // MARK: - Model Row

    /// The entry point into the model editor, in the same language as the editor
    /// itself (Plan DG P3): the key state is an `OGStatusLabel` on an audited
    /// token rather than a bare `.green`/`.orange` glyph, and vision is a word,
    /// so neither survives only as colour.
    @ViewBuilder
    private func modelRow(_ model: ModelConfig) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.name)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Text(model.providerDisplayName)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if model.visionEnabled {
                        Text("Vision")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                let badge = Self.modelAuthBadge(
                    provider: model.llmProvider,
                    hasKey: !model.apiKey.isEmpty,
                    chatgptConnected: ChatGPTOAuthService.shared.isConnected,
                    googleConnected: GoogleOAuthService.shared.isConnected,
                    xaiConnected: XAIOAuthService.shared.isConnected)
                OGStatusLabel(badge.label, kind: badge.isReady ? .ok : .warn)
                // A model saved before the pickers labelled non-chat models — a speech model,
                // say — fails every turn, and so does one its provider has retired; say so where
                // the wearer looks for it, and say ahead of time when a retirement is close.
                ForEach(Self.savedModelWarnings(model), id: \.self) { warning in
                    OGStatusLabel(warning, kind: .warn)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: modelRowMinHeight)
        .contentShape(Rectangle())
    }

    /// How a model row's readiness is described. Auth is three-shaped — API key, OAuth account,
    /// or on-device with no auth at all — so a key-only check would warn about providers that
    /// cannot take a key. `isReady` decides ok-vs-warn; the label carries the words.
    struct ModelAuthBadge: Equatable {
        let label: String
        let isReady: Bool
    }

    /// Pure. Mirrors the credential precedence the request builders use: an explicit key wins,
    /// then a connected account; on-device providers never involve either.
    static func modelAuthBadge(provider: LLMProvider, hasKey: Bool,
                               chatgptConnected: Bool, googleConnected: Bool,
                               xaiConnected: Bool = false) -> ModelAuthBadge {
        switch provider {
        case .local, .appleOnDevice:
            return ModelAuthBadge(label: String(localized: "On-device"), isReady: true)
        case .chatgpt:
            return chatgptConnected
                ? ModelAuthBadge(label: String(localized: "ChatGPT account connected"), isReady: true)
                : ModelAuthBadge(label: ChatGPTOAuth.isOffered ? String(localized: "Not signed in")
                                     : String(localized: "Not available on a company phone"), isReady: false)
        case .geminiVertex:
            return googleConnected
                ? ModelAuthBadge(label: String(localized: "Google account connected"), isReady: true)
                : ModelAuthBadge(label: String(localized: "Not signed in"), isReady: false)
        case .xai:
            if hasKey { return ModelAuthBadge(label: String(localized: "Key set"), isReady: true) }
            return xaiConnected
                ? ModelAuthBadge(label: String(localized: "xAI account connected"), isReady: true)
                : ModelAuthBadge(label: String(localized: "No account or key"), isReady: false)
        case .custom:
            return hasKey
                ? ModelAuthBadge(label: String(localized: "Key set"), isReady: true)
                : ModelAuthBadge(label: String(localized: "Key optional"), isReady: true)
        default:
            return hasKey
                ? ModelAuthBadge(label: String(localized: "Key set"), isReady: true)
                : ModelAuthBadge(label: String(localized: "No API key"), isReady: false)
        }
    }

    /// Pure, so the spoken wording is covered headlessly.
    /// What a saved model's row warns about: a kind that can't answer, then a shutdown day that
    /// has passed or is within `ModelShutdownCalendar.warningDays`.
    static func savedModelWarnings(_ model: ModelConfig, today: Date = Date()) -> [String] {
        [ModelKindClassifier.kind(provider: model.llmProvider, typedID: model.model)?.savedModelWarning,
         ModelShutdownCalendar.savedModelWarning(provider: model.llmProvider, id: model.model, today: today)]
            .compactMap { $0 }
    }

    static func spokenModelRow(name: String, provider: String, badge: ModelAuthBadge,
                               vision: Bool, kindWarning: String? = nil) -> String {
        var parts = [name, provider]
        if vision { parts.append(String(localized: "vision enabled")) }
        let badgeLabel = badge.label
        parts.append(badge.isReady ? badgeLabel : String(localized: "needs setup: \(badgeLabel)"))
        if let kindWarning { parts.append(kindWarning) }
        return parts.joined(separator: ", ")
    }

    // MARK: - Save Settings

    private func saveSettings() {
        Config.setSavedModels(modelConfigs)

        if !modelConfigs.contains(where: { $0.id == Config.chosenModelId }) {
            if let first = modelConfigs.first {
                Config.setActiveModelId(first.id)
            }
        }
        appState.llmService.refreshActiveModel()

        appState.restartWakeWordIfIdle()
    }
}

// MARK: - Tools & Actions

/// Tools the AI can use (owner-only; hidden in Simple Mode).
struct ToolsActionsSettingsScreen: View {
    @ObservedObject var appState: AppState

    var body: some View {
        Form {
            ToolsActionsSections(appState: appState)
        }
        .navigationTitle("Tools & Actions")
        .ogFormStyle()
    }
}

/// The section itself, which Connections draws on its own page (Plan KH P2).
struct ToolsActionsSections: View {
    @ObservedObject var appState: AppState
    /// Plan HA C4: a page whose only control the organisation pinned is not linked.
    @ObservedObject private var adminGate = AdminGate.shared

    var body: some View {
        Section {
            NavigationLink {
                QuickActionsSettingsView()
                    .environmentObject(appState)
            } label: {
                Label("Quick Actions", systemImage: "dial.high")
            }

            NavigationLink {
                ToolsSettingsView(appState: appState)
            } label: {
                Label("Tools", systemImage: "wrench.and.screwdriver")
            }

            NavigationLink {
                AlwaysAllowedView()
            } label: {
                Label("Always Allowed", systemImage: "checkmark.shield")
            }

            // Field Assist moved to its own row on the hub (Plan HA).

            NavigationLink {
                VaultManagerView()
            } label: {
                Label("Custom Vaults", systemImage: "tray.full")
            }

            NavigationLink {
                VaultFilesEditorView(vaultId: "notes", title: String(localized: "Personal Notes"))
            } label: {
                Label("Personal Notes", systemImage: "note.text")
            }

            // Your own files the assistant can look things up in: a trip's itinerary, a
            // contract, a leaflet. Beside Personal Notes rather than under Advanced, where nobody
            // looking for "put my documents in" would find it.
            NavigationLink {
                DocumentsView()
            } label: {
                Label("Documents", systemImage: "doc.text.magnifyingglass")
            }

            NavigationLink {
                DeckListView()
            } label: {
                Label("Study Mode", systemImage: "graduationcap")
            }

            #if !AVENKIN_PHONE_ONLY
            NavigationLink {
                ReadingStatsView()
            } label: {
                Label("Reading", systemImage: "book")
            }
            #endif

            NavigationLink {
                HealthVaultEditorView()
            } label: {
                HStack {
                    Label("Health Vault", systemImage: "heart.text.square")
                    Spacer()
                    if VaultRegistry.shared.isUnlocked("health") {
                        Text("Unlocked").foregroundStyle(.secondary)
                    }
                }
            }

            // Accessibility is its own row on the hub, pinned: assistive features are free
            // forever and must never be reachable only through a category that Simple Mode
            // hides outright, or an organisation locks.

            NavigationLink {
                CustomToolsView()
                    .environmentObject(appState)
            } label: {
                Label("Custom Tools", systemImage: "hammer")
            }

            NavigationLink {
                SkillPacksSettingsView()
                    .environmentObject(appState)
            } label: {
                HStack {
                    Label("Skill Packs", systemImage: "shippingbox")
                    Spacer()
                    if !appState.skillPackStore.installedPacks.isEmpty {
                        Text("\(appState.skillPackStore.installedPacks.count) installed")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            NavigationLink {
                AddOnsSettingsView(store: appState.addOnStore)
                    .environmentObject(appState)
            } label: {
                HStack {
                    Label("Add-ons", systemImage: "puzzlepiece.extension")
                    Spacer()
                    if !appState.addOnStore.installed.isEmpty {
                        Text("\(appState.addOnStore.installed.count) installed")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            NavigationLink {
                SiriExposureView()
            } label: {
                Label("Siri & Search", systemImage: "mic.badge.plus")
            }

            #if !AVENKIN_PHONE_ONLY
            if Config.agentModeEnabled, adminGate.presentation(.key(.mcpServerEnabled)).isShown {
                NavigationLink {
                    MCPServerSettingsView()
                        .environmentObject(appState)
                } label: {
                    HStack {
                        Label("MCP Server", systemImage: "macbook.and.iphone")
                        Spacer()
                        if !LocalServiceExposurePolicy.current.permitsListener(for: .mcpGlasses) {
                            Text("Unavailable").foregroundStyle(.secondary)
                        } else if MCPGlassesServer.shared.isRunning {
                            Text("Running").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            #endif

            NavigationLink {
                PlaybooksSettingsView(store: appState.playbookStore)
            } label: {
                Label("Playbooks", systemImage: "list.clipboard")
            }

            NavigationLink {
                ClawHubBrowserView()
            } label: {
                HStack {
                    Label("Skill Store", systemImage: "square.grid.3x3.square")
                    Spacer()
                    let count = InstalledSkillStore.shared.installedSkills.filter(\.enabled).count
                    if count > 0 {
                        Text("\(count) active")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            NavigationLink {
                VoiceSkillsManagerView()
            } label: {
                Label("Voice Skills", systemImage: "waveform")
            }

            if Config.agentModeEnabled {
                NavigationLink {
                    SuggestedSkillsView()
                        .environmentObject(appState)
                } label: {
                    HStack {
                        Label("Suggested Skills", systemImage: "lightbulb.max")
                        Spacer()
                        let count = EvolvedSkillStore.shared.pending().count
                        if count > 0 {
                            Text("\(count)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(OGTheme.onBadge)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(OGTheme.badge))
                        }
                    }
                }
            }
        } header: {
            Text("Tools the AI Can Use")
        } footer: {
            Text("Quick Actions are shortcuts you can tap from the widget. Tools are built-in capabilities (camera, search, HomeKit, music…). Custom Tools and Playbooks let you script your own. The Skill Store adds community-built skills.")
        }
    }
}

// MARK: - Connections

/// Connected apps & services (owner-only; hidden in Simple Mode).
struct ConnectionsSettingsScreen: View {
    @ObservedObject var appState: AppState

    var body: some View {
        Form {
            ConnectionsSections(appState: appState)
        }
        .navigationTitle("Connections")
        .ogFormStyle()
    }
}

/// The sections themselves, drawn with Tools & Actions on the hub's Connections page (Plan KH P2).
struct ConnectionsSections: View {
    @ObservedObject var appState: AppState

    var body: some View {
        // The Apple apps on this phone, and My Day (Plan HA: this was the hub's "Works with
        // your iPhone" row — a connection to the apps you already have).
        Section {
            NavigationLink {
                AppleIntegrationsSettingsScreen()
            } label: {
                Label("Works with your iPhone", systemImage: "iphone.gen3")
            }
        } footer: {
            Text("Home, Calendar, Reminders, Contacts, Music, Maps and Alarms.")
        }

        Section {
            NavigationLink {
                ServicesSettingsView(appState: appState)
            } label: {
                Label("Services & Integrations", systemImage: "square.grid.2x2")
            }

            NavigationLink {
                GatewaySettingsView(appState: appState)
            } label: {
                HStack {
                    Label("Gateways", systemImage: "server.rack")
                    Spacer()
                    let count = Config.enabledGateways.count
                    if count > 0 {
                        Text("\(count) active")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            NavigationLink {
                MCPServersView()
                    .environmentObject(appState)
            } label: {
                Label("MCP Servers", systemImage: "point.3.connected.trianglepath.dotted")
            }
        } header: {
            Text("Connected Apps & Services")
        } footer: {
            Text("Cloud voices (ElevenLabs, OpenAI, xAI), web search, broadcast targets, and live-streaming live under Services. Gateways connect the app to external agents — OpenClaw tool bridges and Hermes Agent. MCP Servers expose external tool servers the AI can call.")
        }
    }
}

// MARK: - Devices & Privacy

/// Glasses, hardware, privacy, and medical compliance (always visible, including Simple Mode).
///
/// Under an organisation's edition this category is locked except for Glasses (a technician has to
/// get the glasses working) and the routing disclosure (a description, not a setting): those two
/// rows stay open and the rest are not shown to the technician (Plan HA C2, C4).
struct GlassesPrivacySettingsScreen: View {
    @ObservedObject private var rokid = RokidSession.shared
    @ObservedObject var appState: AppState
    /// Plan KH P2: the other categories the hub's row shows on this page, in order. This screen
    /// keeps the page because its saved state and `onDisappear` belong to the Form, not a section.
    var alsoShows: [SettingsCategoryID] = []
    @ObservedObject private var adminGate = AdminGate.shared
    @ObservedObject private var watch = WatchConnectivityManager.shared
    /// Observed so the view redraws when the mode changes; the value is `Config.hipaaMode`, which an
    /// organisation's profile may pin on (Plan NJ §7).
    @AppStorage("hipaaMode") private var hipaaModeStored = false
    private var hipaaMode: Bool { Config.hipaaMode }

    @State private var micRoute = Config.micRoute

    // Security
    @State private var conversationEncryptionEnabled = Config.conversationEncryptionEnabled
    @State private var isTogglingEncryption = false

    /// How the rows outside the open areas draw: hidden from the technician while the category is
    /// locked (Plan HA C4).
    private var rest: SettingPresentation { adminGate.presentation(.row(in: .devices)) }
    private var glasses: SettingPresentation { adminGate.presentation(.area(.glasses)) }
    private var requestRouting: SettingPresentation { adminGate.presentation(.area(.requestRouting)) }

    @ObservedObject private var bluetoothAudio = BluetoothAudioPortMonitor.shared

    /// The chosen family's link in a word (Plan OC): Meta's phase for Meta's glasses, the HeyCyan
    /// session's own reading for those, the audio devices in view for voice-only glasses.
    private var glassesStatus: String {
        #if AVENKIN_PHONE_ONLY
        let heyCyan = HeyCyanLinkReading.nothingChosen
        let even = EvenLinkReading.nothingChosen
        let eyevue = EyevueLinkReading.nothingChosen
        #else
        let heyCyan = HeyCyanGlassesSession.shared.linkReading
        let even = EvenSession.shared.reading
        let eyevue = EyevueGlassesSession.shared.linkReading
        #endif
        return GlassesFamilyStatus.rowStatus(family: GlassesFamily.chosen, metaPhase: appState.glassesPhase,
                                             metaPaused: appState.glassesPaused, heyCyan: heyCyan,
                                             audioGlasses: .resolve(
                                                ports: bluetoothAudio.ports,
                                                chosenName: Config.chosenGlassesPortName,
                                                metaLinkConnected: appState.glassesPhase.isConnected),
                                             even: even, eyevue: eyevue,
                                             rokidStatus: rokid.status.label)
    }

    var body: some View {
        Form {
            // Plan HA C3: the glasses' own settings, one row away whatever the hero card shows —
            // on a copy that offers glasses (Plan JE).
            #if !AVENKIN_PHONE_ONLY
            if glasses.isShown && GlassesSupportPolicy.isSupported {
                Section {
                    NavigationLink {
                        GlassesSettingsView(appState: appState)
                    } label: {
                        HStack {
                            Label("Glasses", systemImage: "eyeglasses")
                            Spacer()
                            Text(glassesStatus)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(!glasses.isEditable)
                } footer: {
                    Text("Where the wake word listens, how replies play, sleep, and updates for the glasses themselves.")
                }
            }
            #endif

            // Plan GM: what the phone shows on the wrist. Only with a watch that has the app.
            if rest.isShown && watch.isWatchAppInstalled {
                Section {
                    NavigationLink {
                        AppleWatchSettingsView()
                    } label: {
                        Label("Apple Watch", systemImage: "applewatch")
                    }
                    .disabled(!rest.isEditable)
                } footer: {
                    Text("Map cards on your watch for where you are, how far something is, and places nearby.")
                }
            }

            #if !AVENKIN_PHONE_ONLY
            // Plan MZ: the smart ring, its own row beside Apple Watch — nothing ring-related in
            // general settings. Out of the Developer panel since it worked on the owner's ring.
            if rest.isShown {
                Section {
                    NavigationLink {
                        RingSettingsView(ring: appState.ringService)
                    } label: {
                        Label("Smart Ring", systemImage: "circle.circle")
                    }
                    .disabled(!rest.isEditable)
                } footer: {
                    Text("Heart rate, blood oxygen, sleep and steps from your ring, saved to Apple Health.")
                }
            }
            #endif

            if rest.isShown {
                Section {
                    NavigationLink {
                        HardwarePrivacyView(
                            appState: appState,
                            micRoute: $micRoute,
                            conversationEncryptionEnabled: $conversationEncryptionEnabled,
                            isTogglingEncryption: $isTogglingEncryption
                        )
                    } label: {
                        Label("Hardware & Privacy", systemImage: "lock.shield")
                    }
                    .disabled(!rest.isEditable)

                    // Plan KH P2: where Everyday is not on the hub, the health switches stay a row
                    // away. A link to their one screen, not a second copy of them.
                    if SettingsGroupCatalog.showsHealthLinkUnderDevices(simpleMode: Config.simpleModeEnabled,
                                                                        in: adminGate.settingsContext) {
                        NavigationLink {
                            EverydaySettingsScreen(appState: appState, only: .healthFitness)
                        } label: {
                            Label {
                                Text(verbatim: SettingsGroupCatalog.group(.healthFitness).title)
                            } icon: {
                                Image(systemName: "heart.text.square")
                            }
                        }
                        .disabled(!rest.isEditable)
                    }

                    NavigationLink {
                        MedicalCompliancePaywallView(
                            hipaaService: appState.hipaaService,
                            exportService: appState.medicalExportService
                        )
                    } label: {
                        HStack {
                            Label("Medical Compliance", systemImage: "cross.case.fill")
                            Spacer()
                            if StoreKitService.shared.canAccessMedicalCompliance && hipaaMode {
                                OGStatusLabel("Active", kind: .ok)
                            } else if !StoreKitService.shared.canAccessMedicalCompliance {
                                Text("Subscription")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(!rest.isEditable)
                } header: {
                    Text("Devices & Privacy")
                } footer: {
                    Text("Mic source, on-device bystander-face blurring, and encrypted conversations live in Hardware & Privacy. Medical Compliance adds clinical privacy controls and export formats (separate subscription); it does not certify legal compliance.")
                }
            }

            // A disclosure, not a setting: shown whoever is looking, and always openable
            // (`SettingsVisibilityPolicy.alwaysShown`).
            if requestRouting.isShown {
                Section {
                    NavigationLink {
                        CloudProcessingSettingsView()
                    } label: {
                        Label("Cloud AI Sharing", systemImage: "hand.raised")
                    }
                    NavigationLink {
                        ProcessingSummaryView()
                    } label: {
                        Label("How Your Requests Are Processed", systemImage: "arrow.triangle.branch")
                    }
                    .accessibilityHint("Shows where the camera picture, what you say, the answer, the voice and remote tools each go.")
                } header: {
                    Text("Where Your Requests Go")
                } footer: {
                    Text("One page for the camera picture, what you say, the answer, the voice you hear and any tools running on other machines — each with the destination your settings send it to. It names a mixed setup as mixed, and lists anything that still has to be downloaded before the app could work offline. It describes intended routing; Network Activity, under Advanced, is the separate record of requests the app actually observed.")
                }
            }

            ForEach(alsoShows, id: \.self) { category in
                SettingsInlineSections(appState: appState, category: category)
            }
        }
        .navigationTitle("Devices & Privacy")
        .ogFormStyle()
        .onDisappear {
            saveSettings()
        }
    }

    // MARK: - Save Settings

    private func saveSettings() {
        Config.setMicRoute(micRoute)

        appState.restartWakeWordIfIdle()
    }
}

// MARK: - Look & Feel

/// Theme, accent colour, and languages (always visible, including Simple Mode).
struct LookFeelSettingsScreen: View {
    @ObservedObject var appState: AppState
    @AppStorage("accentColorName") private var accentColorName: String = AppAccent.defaultPresetID
    // Default is "system": an app that arrives following the phone's own appearance is the
    // one that feels like it belongs on it. Kept in sync with `MainView` and `SettingsView`.
    @AppStorage("appAppearance") private var appearance: String = "system"
    @ScaledMetric(relativeTo: .body) private var swatch: CGFloat = 28
    @ScaledMetric(relativeTo: .body) private var swatchTarget: CGFloat = 44
    /// Redraws the picker when a profile arrives, changes or goes.
    @ObservedObject private var orgProfile = OrgProfileManager.shared

    /// The presets, led by the organisation's own colour when its profile offered one as a
    /// starting value — kept so a technician who tried another colour can go back to it.
    private var swatches: [AppAccent.Preset] {
        var custom: [AppAccent.Preset] = []
        if let name = AppAccent.organizationDefaultName {
            custom.append(.init(id: name, name: String(localized: "Organisation"), color: AppAccent.color(for: name)))
        }
        if AppAccent.hexValue(accentColorName) != nil, !custom.contains(where: { $0.id == accentColorName }) {
            custom.append(.init(id: accentColorName, name: String(localized: "Custom"), color: AppAccent.color(for: accentColorName)))
        }
        return custom + AppAccent.presets
    }

    var body: some View {
        Form {
            Section {
                Picker("Theme", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Accent Colour")
                        .font(.subheadline)
                    if let locked = Config.organizationAccentColor {
                        // The organisation's profile locks the accent: show the colour in force
                        // and who set it, rather than swatches that would not take.
                        HStack(spacing: 12) {
                            Circle()
                                .fill(AppAccent.color(for: locked))
                                .frame(width: swatch, height: swatch)
                                .accessibilityHidden(true)
                            ManagedLockNote(organization: ManagedLockReason.organization)
                        }
                        .frame(minHeight: swatchTarget)
                        .accessibilityElement(children: .combine)
                    } else {
                        // The ring is drawn *outside* the swatch in the label colour, not
                        // in white on top of it: a white stroke vanished on the pale presets
                        // in light mode, which made the selected accent a guess. The target
                        // is a full 44pt square around a swatch that scales with Dynamic Type.
                        // A grid, not a row: nine 44pt targets are wider than any iPhone, and a
                        // row pushed the panel past the screen edge with the last swatches unreachable.
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: swatchTarget), spacing: 8)],
                                  alignment: .leading, spacing: 8) {
                            ForEach(swatches) { preset in
                                let selected = accentColorName == preset.id
                                Button {
                                    accentColorName = preset.id
                                    Config.setAccentColorName(preset.id)
                                } label: {
                                    Circle()
                                        .fill(preset.color)
                                        .frame(width: swatch, height: swatch)
                                        .padding(4)
                                        .overlay {
                                            Circle()
                                                .strokeBorder(
                                                    selected ? Color.primary : Color.clear,
                                                    lineWidth: 2
                                                )
                                        }
                                        .frame(width: swatchTarget, height: swatchTarget)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(preset.name) accent colour")
                                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)

                NavigationLink {
                    LanguageSettingsView()
                } label: {
                    HStack {
                        Label("Languages", systemImage: "globe")
                        Spacer()
                        let downloaded = LocalizationManager.shared.downloadableLanguages.filter(\.isDownloaded).count
                        let bundled = LocalizationManager.bundledLanguages.count
                        Text("\(bundled + downloaded) available")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Look & Feel")
            } footer: {
                Text("Theme, accent colour, and which languages the assistant speaks and understands.")
            }

            ExperimentalSection(appState: appState, area: .lookAndFeel)
        }
        .navigationTitle("Look & Feel")
        .ogFormStyle()
    }
}

// MARK: - Advanced

/// Diagnostic / power-user tools (owner-only; hidden in Simple Mode).
struct AdvancedSettingsScreen: View {
    @ObservedObject var appState: AppState

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    DeveloperPanelView(appState: appState)
                } label: {
                    Label("Developer", systemImage: "stethoscope")
                }

                ExperimentalOnly {
                    NavigationLink {
                        ExperimentalFeaturesView(appState: appState)
                    } label: {
                        Label("Experimental Features", systemImage: "flask")
                    }
                }

                NavigationLink {
                    PromptInspectorView(appState: appState)
                } label: {
                    Label("Prompt Inspector", systemImage: "doc.text.magnifyingglass")
                }

                NavigationLink {
                    NetworkMonitorView()
                } label: {
                    Label("Network Activity", systemImage: "antenna.radiowaves.left.and.right")
                }

                NavigationLink {
                    LiveVisionSettingsView()
                } label: {
                    Label("Live Vision", systemImage: "camera.metering.matrix")
                }

                NavigationLink {
                    CaptureFlowAuthorView()
                } label: {
                    Label("Author Capture-Flow", systemImage: "list.bullet.rectangle")
                }
            } header: {
                Text("Advanced")
            } footer: {
                Text("Diagnostic tools for power users — inspect the prompts being sent to the AI and watch live network requests. Useful for debugging or building your own integrations.")
            }
        }
        .navigationTitle("Advanced")
        .ogFormStyle()
    }
}
