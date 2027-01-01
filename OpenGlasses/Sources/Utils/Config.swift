import Foundation

/// App configuration and API keys
struct Config {
    /// Anthropic API key for Claude. Stored in the Keychain (see `KeychainService`).
    static var anthropicAPIKey: String {
        if let key = KeychainService.string(for: "anthropicAPIKey"), !key.isEmpty {
            return key
        }
        // No API key configured - set one via Settings
        return ""
    }

    static func setAnthropicAPIKey(_ key: String) {
        KeychainService.setString(key, for: "anthropicAPIKey")
    }

    // MARK: - Secret Storage Migration

    /// UserDefaults flag recording that the one-time secret migration has run.
    private static let secretsMigratedKey = "secretsMigratedToKeychain_v1"

    /// Plain-string secrets that historically lived in UserDefaults and now live in the Keychain.
    /// The UserDefaults key name is reused verbatim as the Keychain account. Not private: Plan CT's
    /// tests assert no organisation-profile `SettingKey` is ever one of these, or of the list below.
    static let migratableStringSecretKeys = [
        "anthropicAPIKey",
        "openAIAPIKey",
        "elevenLabsAPIKey",
        "perplexityAPIKey",
        "openClawGatewayToken",
        "homeAssistantToken",
        "broadcastStreamKey",
        "expertTurnCredential",
        "fieldAssistDeliveryToken",
    ]

    /// JSON `Data` blobs that embed secrets (provider API keys, gateway tokens, MCP
    /// auth headers) and so must also move out of plaintext UserDefaults.
    static let migratableDataSecretKeys = [
        modelsKey,        // "savedModelConfigs" — ModelConfig.apiKey
        "savedGateways",  // GatewayConfig.token
        "mcpServers",     // MCPServerConfig.headers (Authorization)
        "customAgentHarness", // CustomHarnessConfig.authValue (Plan N)
    ]

    /// Every credential currently configured on this device, as literal values.
    ///
    /// Only for *scrubbing* — the diagnostics report redactor matches these literally so a
    /// key that leaked into a log line is masked even when it has no recognisable shape
    /// (`SecretPatterns` can only spot the ones that announce themselves). Never format,
    /// log, or transmit the result.
    static var knownSecretValues: [String] {
        var values = migratableStringSecretKeys.compactMap { KeychainService.string(for: $0) }
        values.append(contentsOf: savedModels.map(\.apiKey))
        values.append(contentsOf: savedRealtimeModels.map(\.apiKey))
        values.append(compatibleRealtimeConfiguration.apiKey)
        values.append(contentsOf: [murfAPIKey, inworldAPIKey])
        values.append(contentsOf: [codexAgentToken, claudeRemoteToken, claudeTaskFireURL])
        if let data = KeychainService.data(for: WorkizConnection.keychainAccount),
           let credential = try? JSONDecoder().decode(WorkizCredential.self, from: data) { values.append(credential.key) }
        // Every stock system key pasted on this phone (Plan MM P2), one Keychain item per system.
        values.append(contentsOf: StockSystemConnectionStore.knownKeys())
        // The clinic workbook's sign-in (Plan NK P1).
        values.append(contentsOf: ClinicWorkbookConnectionStore.knownTokens())
        // Sign-ins to MCP servers (Plan OY P2), one Keychain item per server.
        values.append(contentsOf: MCPTokenStore.shared.knownTokens())
        // A licence is a bearer credential too; support files carry only its fingerprint.
        if let code = UserDefaults.standard.string(forKey: LicenseService.storageKey) { values.append(code) }
        // FHIR credentials live in their own protected store rather than the migration list, but a
        // token that leaked into a log line has to be masked the same way.
        if let credential = try? FHIRConfigurationStore.shared.loadCredential() {
            values.append(contentsOf: [credential.bearerToken, credential.clientSecret].compactMap { $0 })
        }
        return values.filter { !$0.isEmpty }
    }

    /// One-time migration of plaintext secrets from UserDefaults into the Keychain.
    ///
    /// Copies any existing values into the Keychain, then removes the plaintext copy
    /// from UserDefaults so it no longer lands in unencrypted device backups. Only
    /// secrets move — non-secret prefs (toggles, onboarding flags, URLs, model names)
    /// stay in UserDefaults. Idempotent: the body runs at most once, and a value is
    /// removed from UserDefaults only after its Keychain write succeeds, so an
    /// interrupted/failed write is retried on the next launch rather than losing data.
    ///
    /// Call this once, early in app launch (before any secret is read).
    static func migrateSecretsToKeychainIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: secretsMigratedKey) else { return }

        var allMigrated = true

        for key in migratableStringSecretKeys {
            guard let value = defaults.string(forKey: key), !value.isEmpty else {
                defaults.removeObject(forKey: key)  // nothing/empty to migrate — clean up
                continue
            }
            if KeychainService.setString(value, for: key) {
                defaults.removeObject(forKey: key)
            } else {
                allMigrated = false  // keep plaintext until a later launch succeeds
            }
        }

        for key in migratableDataSecretKeys {
            guard let data = defaults.data(forKey: key), !data.isEmpty else {
                defaults.removeObject(forKey: key)
                continue
            }
            if KeychainService.setData(data, for: key) {
                defaults.removeObject(forKey: key)
            } else {
                allMigrated = false
            }
        }

        if allMigrated {
            defaults.set(true, forKey: secretsMigratedKey)
            PrivacyLog.configMigration(.providerSecrets, .completed)
        } else {
            PrivacyLog.configMigration(.providerSecrets, .deferred)
        }
    }

    // MARK: - Onboarding

    @UserDefaultsBacked("hasCompletedOnboarding", default: false) static var hasCompletedOnboarding: Bool

    static func setHasCompletedOnboarding(_ completed: Bool) { hasCompletedOnboarding = completed }

    /// Whether this person uses glasses (Plan FY P2): set when they choose glasses on the
    /// onboarding "Add a device" step, and whenever glasses connect. Until then the phone is the
    /// device, and the session card reports the session rather than a missing pair of glasses
    /// (`OnboardingFlow.phoneIsTheDevice`). Never cleared by the app.
    @UserDefaultsBacked("glassesAdded", default: false) static var glassesAdded: Bool

    /// Pure form of the onboarding gate, so the flag interaction below is testable without touching
    /// the Keychain that backs `savedModels`.
    ///
    /// `isReinstall` is the third input and it *forces* the flow on. See ``isReinstall(_:)`` for
    /// why: an install whose credentials outlived its preferences used to be waved straight past
    /// this gate, because credentials alone read as "already set up".
    static func needsOnboarding(hasCompletedOnboarding: Bool,
                                hasAnyAPIKey: Bool,
                                isReinstall: Bool = false) -> Bool {
        if isReinstall { return true }
        return !hasCompletedOnboarding && !hasAnyAPIKey
    }

    /// Pure form of ``isPastOnboarding``.
    static func isPastOnboarding(hasCompletedOnboarding: Bool,
                                 hasAnyAPIKey: Bool,
                                 isReinstall: Bool = false) -> Bool {
        !needsOnboarding(hasCompletedOnboarding: hasCompletedOnboarding,
                         hasAnyAPIKey: hasAnyAPIKey,
                         isReinstall: isReinstall)
    }

    /// True when the user hasn't completed onboarding and has no configured API keys — or when
    /// this launch is a reinstall, which gets the welcome-back page rather than a silent skip.
    static var needsOnboarding: Bool {
        needsOnboarding(
            hasCompletedOnboarding: hasCompletedOnboarding,
            hasAnyAPIKey: hasAnyAPIKey,
            isReinstall: isReinstallLaunch
        )
    }

    /// True when the user is past onboarding: they either finished it, or arrived with API keys
    /// already configured (an upgrade from a pre-onboarding build), which is the same condition
    /// that suppresses the onboarding screen.
    ///
    /// Services must gate on this rather than on `hasCompletedOnboarding`. The two differ for
    /// anyone who saved a key without finishing onboarding: `needsOnboarding` goes false so the
    /// screen never appears again and `hasCompletedOnboarding` is never set, leaving the glasses
    /// stack switched off forever with no in-app route to turn it on. Gating on the narrower flag
    /// meant even a completed registration would never surface as connected.
    static var isPastOnboarding: Bool { !needsOnboarding }

    // MARK: - Reinstall detection

    /// What a single launch can observe about whether this install's *preferences* survived.
    ///
    /// The Keychain outlives an app delete; `UserDefaults` does not. So after a delete and
    /// reinstall the app finds the user's keys and sign-ins intact and every preference gone —
    /// and the onboarding gate read that as "already set up" and skipped silently, dropping a
    /// returning user into a session with no statement of what carried over and what didn't.
    ///
    /// Pure values in, verdict out, so the rule is tested without a Keychain or a wiped device.
    struct LaunchProvenance: Equatable {
        /// The onboarding flag as stored — false when the key is absent, which is exactly the
        /// case a reinstall produces.
        var hasCompletedOnboarding: Bool
        /// At least one of the app's own long-lived defaults is present. This is the
        /// corroboration: without it, "no completion flag" cannot tell a wiped preference store
        /// apart from a user who simply never finished the flow.
        var hasLongLivedDefaults: Bool
        /// A credential survived: a saved provider key, or a connected account.
        var hasSavedCredentials: Bool

        init(hasCompletedOnboarding: Bool, hasLongLivedDefaults: Bool, hasSavedCredentials: Bool) {
            self.hasCompletedOnboarding = hasCompletedOnboarding
            self.hasLongLivedDefaults = hasLongLivedDefaults
            self.hasSavedCredentials = hasSavedCredentials
        }
    }

    /// Whether this launch is a reinstall: credentials on file with no preferences behind them.
    ///
    /// Deliberately conservative in both directions. No credential ⇒ never a reinstall (that is a
    /// plain fresh install, and it must stay byte-identical to what it was). Any surviving
    /// default ⇒ never a reinstall (the preference store is intact, so nothing was lost).
    static func isReinstall(_ provenance: LaunchProvenance) -> Bool {
        guard provenance.hasSavedCredentials else { return false }
        return !provenance.hasCompletedOnboarding && !provenance.hasLongLivedDefaults
    }

    /// Our own mark that this install has launched before, written by ``captureLaunchProvenance()``.
    /// Independent of the migrations below, so the verdict does not rest on their internals.
    private static let launchedBeforeKey = "hasLaunchedBefore"

    /// Defaults whose presence means this install has run before. Any one of them is enough —
    /// they are written by different subsystems, so no single change of behaviour elsewhere can
    /// quietly make every install look freshly reinstalled.
    static let longLivedDefaultsKeys = [launchedBeforeKey, "settingsJourneyState", secretsMigratedKey]

    /// Keychain items that outlive an app delete and stand in for "the user was signed in".
    /// Keys alone are not enough: the account-sign-in providers store no key at all.
    private static let accountCredentialKeychainKeys = [
        "chatgptOAuthCredentials", "xaiOAuthCredentials",
    ]

    /// At least one saved model carries a real provider key.
    static var hasAnyAPIKey: Bool { !savedModels.allSatisfy { $0.apiKey.isEmpty } }

    /// A provider key or a connected account is on file — anything that would let the app talk to
    /// a model without the user typing a thing.
    static var hasSurvivingCredentials: Bool {
        if hasAnyAPIKey { return true }
        return accountCredentialKeychainKeys.contains { KeychainService.data(for: $0) != nil }
    }

    private static var cachedLaunchProvenance: LaunchProvenance?

    /// Read the launch provenance **once, before any migration writes a default**, and remember it
    /// for the life of the process.
    ///
    /// Ordering is the whole point: the secrets migration and the settings-journey migration both
    /// write keys this reads, and both run in `OpenGlassesApp.init()`. Called after the UI-test
    /// seed and ahead of everything else, this sees the disk as the launch found it. Called late
    /// by accident, it would see the app's own writes and fall back to the pre-existing
    /// behaviour — a silent skip — rather than to anything worse.
    @discardableResult
    static func captureLaunchProvenance() -> LaunchProvenance {
        if let cachedLaunchProvenance { return cachedLaunchProvenance }
        let defaults = UserDefaults.standard
        // Read last: the saved-model getter can run the legacy migration, which writes.
        var credentials = hasSurvivingCredentials
        #if DEBUG
        // A simulator build with code signing off has no Keychain, so the UI test's reinstall
        // state cannot be seeded through the store that carries it. See
        // `UITestSupport.seededSurvivingCredentials`; nil on every other launch, and absent from
        // a Release binary.
        if let seeded = UITestSupport.seededSurvivingCredentials { credentials = seeded }
        #endif
        let provenance = LaunchProvenance(
            hasCompletedOnboarding: hasCompletedOnboarding,
            hasLongLivedDefaults: longLivedDefaultsKeys.contains { defaults.object(forKey: $0) != nil },
            hasSavedCredentials: credentials
        )
        cachedLaunchProvenance = provenance
        defaults.set(true, forKey: launchedBeforeKey)
        return provenance
    }

    /// The provenance this launch was started with.
    static var launchProvenance: LaunchProvenance { captureLaunchProvenance() }

    /// True while this launch is a reinstall the user has not yet answered for.
    ///
    /// Re-reads the completion flag rather than trusting the captured snapshot, so the moment
    /// onboarding is finished — by restoring *or* by setting up fresh, both of which set it — the
    /// gate goes back to its ordinary answer and the services that key off `isPastOnboarding`
    /// come up exactly as they always did.
    static var isReinstallLaunch: Bool {
        guard !hasCompletedOnboarding else { return false }
        return isReinstall(launchProvenance)
    }

    // MARK: - Wake Word

    /// The wake phrase every install starts with (Plan FY P3.2, decision D4). The one default:
    /// `wakePhrase`'s fallback, the settings screens' `@AppStorage` defaults, the picker fallback
    /// and the persona editor all read it, and `BrandNameGuardTests` fails on a literal left behind.
    ///
    /// No "hey" prefix: the phrase is matched as whole words anywhere in the utterance, so the bare
    /// name also catches anyone who says "hey avenkin" — one default covers both habits.
    static let defaultWakePhrase = "avenkin"

    /// The defaults earlier builds shipped. A stored phrase equal to one of these is the product
    /// default of its day, not a choice, and `migrateWakePhraseToAvenkinIfNeeded()` moves it on —
    /// once, and for good, so an install that skipped a version still migrates. They stay valid
    /// wake phrases: a wearer who wants one back types it in, and it keeps working as a custom
    /// phrase with its alternatives below.
    static let legacyDefaultWakePhrases = ["openglasses", "hey openglasses"]

    /// The wake phrases the pickers offer, the new name's first. The old name's are listed below
    /// them for one App Store version (Plan FY P3.2) and then dropped from here — only from here:
    /// the migration and `defaultAlternativesForPhrase` keep them for good.
    #if AVENKIN_PHONE_ONLY
    static let wakePhrasePresets = [defaultWakePhrase, "hey avenkin",
        "hey claude", "hey jarvis", "hey computer", "hey assistant",
    ]
    #else
    static let wakePhrasePresets = [defaultWakePhrase, "hey avenkin"] + legacyDefaultWakePhrases + [
        "hey claude", "hey jarvis", "hey computer", "hey assistant", "hey rayban",
    ]
    #endif

    /// Whether `phrase` is one the picker does not list, and so shows as "Custom: …". The wake word
    /// is whatever is stored, not whatever the picker lists, so a custom phrase still wakes the app.
    static func isCustomWakePhrase(_ phrase: String, presets: [String] = wakePhrasePresets) -> Bool {
        !phrase.isEmpty && !presets.contains(phrase.lowercased())
    }

    /// The primary wake word phrase (user-configurable)
    static var wakePhrase: String {
        if let phrase = UserDefaults.standard.string(forKey: "wakePhrase"), !phrase.isEmpty {
            return phrase.lowercased()
        }
        return defaultWakePhrase
    }

    /// The wake phrase as copy shows it ("Say “Avenkin” …"): the configured phrase, never a
    /// literal, so a hint can never disagree with the setting (Plan FY P1 item 12).
    static var wakePhraseDisplayName: String { wakePhrase.capitalized }

    static func setWakePhrase(_ phrase: String) {
        UserDefaults.standard.set(phrase.lowercased(), forKey: "wakePhrase")
    }

    /// Alternative spellings / misrecognitions of the wake phrase
    static var alternativeWakePhrases: [String] {
        if let alts = UserDefaults.standard.stringArray(forKey: "alternativeWakePhrases"), !alts.isEmpty {
            return alts.map { $0.lowercased() }
        }
        return Self.defaultAlternativesForPhrase(wakePhrase)
    }

    static func setAlternativeWakePhrases(_ phrases: [String]) {
        UserDefaults.standard.set(phrases.map { $0.lowercased() }, forKey: "alternativeWakePhrases")
    }

    /// Default alternative spellings for a wake phrase.
    ///
    /// Hand-tuned for the phrases the app offers; `WakePhraseAlternatives` generates the
    /// structural variants for anything else, because a custom phrase returning `[]` left the one
    /// phrase nobody has tested the recogniser against with no misrecognition cover at all.
    static func defaultAlternativesForPhrase(_ phrase: String) -> [String] {
        switch phrase.lowercased() {
        case "hey claude":
            return ["hey cloud", "hey claud", "hey clod", "hey clawed", "hey claudia"]
        case "hey jarvis":
            return ["hey jarvas", "hey jarvus", "hey service"]
        case "hey computer":
            return ["hey compuder", "a computer"]
        case "hey assistant":
            return ["hey assistance", "a assistant"]
        #if !AVENKIN_PHONE_ONLY
        case "hey rayban":
            return ["hey ray ban", "hey ray-ban", "hey raven", "hey rayben", "hey ray band"]
        #endif
        case "avenkin":
            // Hey-less default (D4). Three syllables of a coined word are not ordinary speech, so
            // the bare name is safe; the alternates cover the recogniser splitting it or hearing a
            // near neighbour. Seven letters is under the fuzzy floor, so these are the only cover.
            // People say it "a VEN-kin", "AH-ven-kin" and "AV-en-kin"; the second line on is what a
            // recogniser wrote for those in several voices. "venkin" also covers "a venkin", which
            // is long enough to be matched loosely and would then wake on "a vending machine".
            return ["aven kin", "haven kin", "avon kin", "avenkins", "a ven kin",
                    "venkin", "venken", "vemkin", "vankin", "vanken", "ven kin", "van kin",
                    "ahvenkin", "avenken", "avonkin", "avankin", "avamkin", "evankin", "evenkin", "evemkin"]
        case "hey avenkin":
            return ["hey aven kin", "hey haven kin", "hey avon kin", "hey avenkins", "hey a ven kin"]
        // The old name's phrases stay for good: custom phrases draw on these too, so a wearer who
        // keeps the old phrase keeps the recogniser's splits of it covered.
        case "hey openglasses":
            return ["hey open glasses", "hey open glass", "hey openclass", "hey open class", "hey openglass"]
        case "openglasses":
            // Hey-less default. Alternates cover the recognizer splitting the compound; the
            // riskier "open class(es)" misrecognitions are NOT included here — without the
            // "hey" anchor they'd false-trigger on ordinary speech.
            return ["open glasses", "openglass", "open glass"]
        default:
            return WakePhraseAlternatives.generated(for: phrase)
        }
    }

    // MARK: - Alternative Hands-Free Triggers (Additional Capabilities #5)

    /// Whether an alternative (non-voice) trigger is enabled. All are opt-in / off by default — the
    /// volume-button trigger especially (App-Store risk).
    static func alternativeTriggerEnabled(_ trigger: AlternativeTrigger) -> Bool {
        let key = "altTrigger_\(trigger.rawValue)"
        if UserDefaults.standard.object(forKey: key) == nil { return trigger.defaultEnabled }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func setAlternativeTriggerEnabled(_ trigger: AlternativeTrigger, _ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "altTrigger_\(trigger.rawValue)")
    }

    /// Whether any alternative trigger is enabled (gates whether the detector service runs at all).
    static var anyAlternativeTriggerEnabled: Bool {
        AlternativeTrigger.allCases.contains { alternativeTriggerEnabled($0) }
    }

    /// Temple taps (Plans CH + GJ): claim Now Playing so the glasses' temple taps reach the app.
    /// Off by default — experimental until the tap-to-command mapping is confirmed on glasses, and
    /// holding Now Playing puts a widget on the Lock Screen (only while the glasses are connected
    /// and worn, and not once the user's own media has played). The key is the original
    /// single-gesture switch's, so a wearer who had it on still has it on.
    static var mediaTriggerEnabled: Bool {
        ExperimentalFeaturePolicy.isOn(.templeTaps)
    }

    static func setMediaTriggerEnabled(_ enabled: Bool) {
        ExperimentalFeaturePolicy.setOn(.templeTaps, enabled)
    }

    /// Plan LT §4: what the temple taps' silent standby player does on a pause command — keep
    /// playing (the default until the device check settles it) or pause and resume. Glasses ›
    /// Experimental.
    static var standbyClaimMode: StandbyClaimPolicy.Mode {
        ExperimentalFeaturePolicy.isOn(.templePauseAfterTap) ? .pauseThenResume : .keepPlaying
    }

    /// What one, two and three temple taps do (Plan GJ).
    static var templeGestureMap: TempleGestureMap {
        TempleGestureMapStore().load()
    }

    static func setTempleGestureMap(_ map: TempleGestureMap) {
        TempleGestureMapStore().save(map)
    }

    // MARK: - LLM Provider (legacy — kept for migration)

    /// Selected LLM provider
    static var llmProvider: LLMProvider {
        if let raw = UserDefaults.standard.string(forKey: "llmProvider"),
           let provider = LLMProvider(rawValue: raw) {
            return provider
        }
        return .anthropic
    }

    static func setLLMProvider(_ provider: LLMProvider) {
        UserDefaults.standard.set(provider.rawValue, forKey: "llmProvider")
    }

    /// Claude model a migrated legacy Anthropic key is saved with: the provider's default.
    static let claudeModel = LLMProvider.anthropic.defaultModel

    /// Max tokens for LLM response
    static let maxTokens = 500

    // MARK: - OpenAI-compatible

    /// OpenAI-compatible API key. Stored in the Keychain (see `KeychainService`).
    static var openAIAPIKey: String {
        if let key = KeychainService.string(for: "openAIAPIKey"), !key.isEmpty {
            return key
        }
        return ""
    }

    static func setOpenAIAPIKey(_ key: String) {
        KeychainService.setString(key, for: "openAIAPIKey")
    }

    /// OpenAI-compatible base URL (supports OpenAI, Groq, Together, Ollama, etc.)
    static var openAIBaseURL: String {
        if let url = UserDefaults.standard.string(forKey: "openAIBaseURL"), !url.isEmpty {
            return url
        }
        return "https://api.openai.com/v1/chat/completions"
    }

    static func setOpenAIBaseURL(_ url: String) {
        UserDefaults.standard.set(url, forKey: "openAIBaseURL")
    }

    /// OpenAI-compatible model name. The fallback follows `LLMProvider.openai.defaultModel`, since
    /// `gpt-4o` shuts down 2027-01-14.
    static var openAIModel: String {
        if let model = UserDefaults.standard.string(forKey: "openAIModel"), !model.isEmpty {
            return model
        }
        return LLMProvider.openai.defaultModel
    }

    static func setOpenAIModel(_ model: String) {
        UserDefaults.standard.set(model, forKey: "openAIModel")
    }

    // MARK: - Model Tier

    enum ModelTier: String, CaseIterable, Identifiable {
        case fast, balanced, best

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .fast: return String(localized: "Fast")
            case .balanced: return String(localized: "Balanced")
            case .best: return String(localized: "Best")
            }
        }

        var subtitle: String {
            switch self {
            case .fast: return String(localized: "Simple queries, quick facts, direct tool calls")
            case .balanced: return String(localized: "Most conversations, moderate reasoning")
            case .best: return String(localized: "Complex analysis, multi-step tasks, vision")
            }
        }

        var icon: String {
            switch self {
            case .fast: return "hare"
            case .balanced: return "scalemass"
            case .best: return "brain.head.profile"
            }
        }

        /// UserDefaults key for the model ID assigned to this tier.
        var modelIdKey: String { "tierModelId_\(rawValue)" }

        /// Fallback keywords used ONLY when no model is explicitly assigned to a tier.
        /// This allows auto-detection for first-time setup, but explicit assignment always wins.
        var fallbackKeywords: [String] {
            switch self {
            case .fast: return ["haiku", "flash", "mini", "4o-mini", "gpt-4o-mini", "llama", "mixtral"]
            case .balanced: return ["sonnet", "gpt-4o", "gemini-pro", "gemini-2"]
            case .best: return ["opus", "o3", "o1", "pro", "gpt-4-turbo"]
            }
        }
    }

    static var modelTier: ModelTier {
        ModelTier(rawValue: UserDefaults.standard.string(forKey: "modelTier") ?? "") ?? .balanced
    }

    static func setModelTier(_ tier: ModelTier) {
        UserDefaults.standard.set(tier.rawValue, forKey: "modelTier")
    }

    /// Whether automatic model routing is enabled. When off, all requests use the active model.
    @UserDefaultsBacked("autoModelRoutingEnabled", default: false) static var autoModelRoutingEnabled: Bool

    static func setAutoModelRoutingEnabled(_ enabled: Bool) { autoModelRoutingEnabled = enabled }

    /// Whether a failed turn cascades to the next model instead of erroring (BK P2b). When on, a
    /// `promptTooLong`/`429`/quota/empty-completion failure spills to the next candidate — the
    /// stated cost preference: prefer the active (often local) model, fall over to cloud only when
    /// it can't handle the turn. Default on.
    @UserDefaultsBacked("modelCascadeEnabled", default: true) static var modelCascadeEnabled: Bool

    static func setModelCascadeEnabled(_ enabled: Bool) { modelCascadeEnabled = enabled }

    /// Ask a stuck Gemini request again, and move to the next model rather than wait it out
    /// (`FirstReplyPolicy`). Off until real turns show the limits suit.
    @UserDefaultsBacked("firstReplyRaceEnabled", default: false) static var firstReplyRaceEnabled: Bool

    static func setFirstReplyRaceEnabled(_ enabled: Bool) { firstReplyRaceEnabled = enabled }

    /// Whether the app speaks a one-line notice when it switches models (BK P2c) — a fallback hop
    /// or an auto-routing switch. Keeps the user informed that the model (and its cost/latency)
    /// changed under them. Default on, matching the "tell the user what it's doing" preference.
    @UserDefaultsBacked("narrateModelSwitchesEnabled", default: true) static var narrateModelSwitchesEnabled: Bool

    static func setNarrateModelSwitchesEnabled(_ enabled: Bool) { narrateModelSwitchesEnabled = enabled }

    /// Speak a Direct-mode reply a sentence at a time while the model is still writing it, instead
    /// of after its last token (Plan HZ P1). What is said does not change, only when. Default on
    /// (owner decision 2026-11-22, ahead of the Plan HZ P2 device measurement); a wearer who set the
    /// switch keeps their choice. The switch is in Settings › Advanced & Support › Advanced › Developer.
    @UserDefaultsBacked("directSentenceStreamingEnabled", default: true)
    static var directSentenceStreamingEnabled: Bool

    /// Plan NA: the reply check — a Blind Assistant answer that tells the wearer a way is safe or
    /// clear, or states a number a reading did not show, is withheld before it is said or stopped
    /// while it is (`BlindReplyCheck`, `BlindReplyGuard`). On by default; no wearer switch
    /// (decision 10). This is the kill switch, in Settings › Advanced & Support › Advanced ›
    /// Developer, so a bad table can be switched off without a build.
    @UserDefaultsBacked("blindReplyCheckEnabled", default: true)
    static var blindReplyCheckEnabled: Bool

    /// Plan LA: when something the wearer asked for has fully happened, a short done tone instead
    /// of a spoken reply (`QuietTurnJudge`). Off by default (decision 1); hidden and read as off in
    /// Simple Mode. Settings › Voice.
    @UserDefaultsBacked("quietAfterActionsEnabled", default: false)
    static var quietAfterActionsEnabled: Bool

    /// Ask the phone's built-in mic for Apple's voice processing (noise suppression and echo
    /// cancellation) during dictation, on the engine dictation builds for itself (Plan JM P0).
    /// Never on a Bluetooth route and never on the wake-word listener's shared engine — see
    /// `DictationCapturePolicy`. An experiment: it changes the input format and may add latency,
    /// so it stays off until measured on the device. The switch is in Voice & Triggers › Experimental.
    static var dictationVoiceProcessingEnabled: Bool {
        get { ExperimentalFeaturePolicy.isOn(.dictationVoiceProcessing) }
        set { ExperimentalFeaturePolicy.setOn(.dictationVoiceProcessing, newValue) }
    }

    /// Keep the last question's audio in memory for the recogniser comparison (Plan JM P3). Off by
    /// default. Memory only, until the next question, the switch going off or the app leaving the
    /// screen — see `UtteranceRetention`. Comparing sends that audio to any cloud recogniser the
    /// gate allows. The switch is in Settings › Advanced & Support › Advanced › Developer.
    @UserDefaultsBacked("recognizerComparisonEnabled", default: false)
    static var recognizerComparisonEnabled: Bool

    /// "Check what I said before sending" (Plan JM P1): a finished transcript waits in the chat bar
    /// for a short countdown before it goes, so the wearer can correct it. Off by default; only on
    /// the phone's screen in Direct mode — see `SendReviewPolicy`. In Settings › Assistant › Voice & Triggers.
    @UserDefaultsBacked("checkBeforeSendingEnabled", default: false)
    static var checkBeforeSendingEnabled: Bool

    /// The raw stored countdown. Private because nothing should read it without the clamp.
    @UserDefaultsBacked("checkBeforeSendingSeconds", default: SendReviewPolicy.Countdown.defaultSeconds)
    private static var storedCheckBeforeSendingSeconds: Double

    /// Seconds the transcript waits before sending itself, bounded to 2…10.
    static var checkBeforeSendingSeconds: TimeInterval {
        get { SendReviewPolicy.Countdown.clamp(storedCheckBeforeSendingSeconds) }
        set { storedCheckBeforeSendingSeconds = SendReviewPolicy.Countdown.clamp(newValue) }
    }

    /// "Keep talking without signal" (Plan GE): when the connection goes, the conversation carries
    /// on on the phone — on-device model, offline tool set — and moves back to the cloud on its own
    /// once a stable connection returns. Only takes effect when an on-device model is installed
    /// (`ConnectivityHandoffController.isEffectivelyEnabled`); inert under medical local-only, which
    /// never uses the cloud in the first place. Default on.
    @UserDefaultsBacked("offlineHandoffEnabled", default: true) static var offlineHandoffEnabled: Bool

    /// Whether explicit multiple-choice replies ("A) …, B) …") render as band-selectable
    /// HUD buttons (Plan CG). Detection is deliberately conservative; default on.
    @UserDefaultsBacked("hudChoiceButtonsEnabled", default: true) static var hudChoiceButtonsEnabled: Bool

    static func setHudChoiceButtonsEnabled(_ enabled: Bool) { hudChoiceButtonsEnabled = enabled }

    /// Whether holding your gaze on an object for ~2 s captures it (Plan CG). Default off —
    /// the saliency loop costs battery.
    @UserDefaultsBacked("dwellCaptureEnabled", default: false) static var dwellCaptureEnabled: Bool

    static func setDwellCaptureEnabled(_ enabled: Bool) { dwellCaptureEnabled = enabled }

    private static let modelFallbackOrderKey = "modelFallbackOrder"

    /// User-ordered fallback model ids the cascade tries after the active model (cost preference:
    /// local first, then progressively more capable/expensive cloud). Empty ⇒ the cascade falls
    /// back on the remaining saved models in their existing order.
    static var modelFallbackOrder: [String] {
        get { UserDefaults.standard.stringArray(forKey: modelFallbackOrderKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: modelFallbackOrderKey) }
    }

    /// Get the model explicitly assigned to a tier by the user.
    /// Falls back to keyword-based auto-detection if no model is assigned.
    static func modelForTier(_ tier: ModelTier) -> ModelConfig? {
        let models = savedModels

        // First: check for explicit user assignment
        if let assignedId = UserDefaults.standard.string(forKey: tier.modelIdKey),
           let model = models.first(where: { $0.id == assignedId }) {
            return model
        }

        // Fallback: keyword-based auto-detection for first-time users
        let keywords = tier.fallbackKeywords
        return models.first { model in
            let combined = (model.name + " " + model.model).lowercased()
            return keywords.contains { combined.contains($0) }
        }
    }

    /// Assign a specific model to a complexity tier.
    static func setModelForTier(_ tier: ModelTier, modelId: String?) {
        if let modelId {
            UserDefaults.standard.set(modelId, forKey: tier.modelIdKey)
        } else {
            UserDefaults.standard.removeObject(forKey: tier.modelIdKey)
        }
    }

    /// Get the model ID currently assigned to a tier (nil if using auto-detection).
    static func modelIdForTier(_ tier: ModelTier) -> String? {
        UserDefaults.standard.string(forKey: tier.modelIdKey)
    }

    // MARK: - Multi-Model Configurations

    private static let modelsKey = "savedModelConfigs"
    private static let activeModelKey = "activeModelId"

    /// All saved model configurations. Persisted in the Keychain because each
    /// `ModelConfig` embeds a provider `apiKey` (see `KeychainService`).
    ///
    /// The decoded list is kept in memory for as long as nothing has written to the Keychain since
    /// it was read (`savedModelsCache`), so the many readers that ask for it, the active model, or
    /// a role on every render don't each pay for a Keychain query and a decode.
    ///
    /// **A read that fails says nothing about what is stored.** On a phone not unlocked since it
    /// restarted, or an unsigned simulator build, the list may well exist. The app then runs on a
    /// stand-in held in memory and nothing is written: not the list, not the active model.
    static var savedModels: [ModelConfig] { loadSavedModels().models }

    /// The saved models, and whether they are only standing in for a list that could not be read
    /// or stored.
    private struct SavedModelList {
        enum Source { case stored, unreadable, unsaved }
        var models: [ModelConfig]
        var source: Source
    }

    private static func loadSavedModels() -> SavedModelList {
        // Noted before the read, so a write that lands during it leaves this copy stale.
        let generation = KeychainService.writeGeneration
        if let cached = savedModelsCache.value(at: generation) { return SavedModelList(models: cached, source: .stored) }
        let data: Data?
        do {
            data = try KeychainService.readData(for: modelsKey)
        } catch {
            return unreadableModels(error, at: generation)
        }
        guard let data,
              var models = try? JSONDecoder().decode([ModelConfig].self, from: data),
              !models.isEmpty else {
            // Migrate from legacy single-provider config
            return migrateFromLegacy(at: generation)
        }
        var needsSave = false
        // Ensure Apple Intelligence model exists
        if !models.contains(where: { $0.provider == LLMProvider.appleOnDevice.rawValue }) {
            models.append(appleIntelligenceDefault)
            needsSave = true
        }
        // Migrate renamed providers
        for i in models.indices {
            if models[i].name == "Qwen (Coding Plan subscription)" {
                models[i].name = "Qwen (Subscription)"
                needsSave = true
            }
        }
        let visionResetDue = ChatGPTVisionOverrideReset.isDue(in: .standard)
        if visionResetDue, ChatGPTVisionOverrideReset.clearOverrides(in: &models) { needsSave = true }
        let stored = !needsSave || setSavedModels(models)
        // Marked done only once its result is stored, or the reset would be lost.
        if visionResetDue, stored { ChatGPTVisionOverrideReset.markDone(in: .standard) }
        // A migration above that was stored makes this copy already stale, and the next read
        // decodes once more. One the Keychain refused leaves the generation as it was, so this copy
        // is used until something is written, rather than tried again on every read.
        savedModelsCache.store(models, at: generation)
        return SavedModelList(models: models, source: .stored)
    }

    /// What the app runs on while the stored list cannot be read. Kept only so its made-up ids stay
    /// the same from one read to the next; the Keychain is still asked every time, so the real list
    /// is back on the first read that works.
    private static func unreadableModels(_ error: Error, at generation: UInt64) -> SavedModelList {
        if let known = standInModels.value(at: generation), known.source == .unreadable { return known }
        PrivacyLog.keychainFailed(.read, status: KeychainService.KeychainError.status(of: error))
        let list = SavedModelList(models: firstRunModels().standIn, source: .unreadable)
        standInModels.store(list, at: generation)
        return list
    }

    /// The last list made up for want of a stored one, valid while nothing has been written.
    private static let standInModels = GenerationCache<SavedModelList>()

    /// The last decoded `savedModels`, valid while `KeychainService.writeGeneration` is unchanged.
    private static let savedModelsCache = GenerationCache<[ModelConfig]>()

    /// Pre-configured Apple Intelligence model — zero setup, on-device.
    static let appleIntelligenceDefault = ModelConfig(
        id: "apple-intelligence",
        name: "Apple Intelligence",
        provider: LLMProvider.appleOnDevice.rawValue,
        apiKey: "",
        model: "apple-foundation-model",
        baseURL: ""
    )

    /// Stores the list. Returns false, with nothing changed and nobody told, when the Keychain
    /// refuses the write or cannot say what is stored now: the caller's list was then built on a
    /// stand-in, and saving it would replace the wearer's own models.
    @discardableResult
    static func setSavedModels(_ models: [ModelConfig]) -> Bool {
        // Plan KL P1, decision 3: a saved model's learned per-minute allowance belongs to its key,
        // provider and model id. The list as it was is read straight from the Keychain (not through
        // `savedModels`, which can call back here), so a key edit is caught at the edit itself and
        // nothing derived from a key is ever kept beside the allowance.
        let stored: Data?
        do {
            stored = try KeychainService.readData(for: modelsKey)
        } catch {
            return false
        }
        let previous = stored.flatMap { try? JSONDecoder().decode([ModelConfig].self, from: $0) } ?? []
        guard let data = try? JSONEncoder().encode(models),
              KeychainService.setData(data, for: modelsKey) else { return false }
        let stale = PerMinuteAllowance.modelsToForget(old: previous, new: models)
        let forgotten = PerMinuteAllowanceStore.shared.forget(stale)
        if forgotten > 0 {
            PrivacyLog.model(.perMinuteFit, count: forgotten, detail: PrivacyToken("cleared"))
        }
        NotificationCenter.default.post(name: .cloudServicesChanged, object: nil)
        return true
    }

    /// The models turns are borrowing. In memory only: nothing borrowed outlives the app.
    private static let borrowedModels = BorrowedModels.Store()

    /// The model in use: the one a turn has borrowed (`borrowModel`), else the wearer's choice.
    static var activeModelId: String {
        let chosen = chosenModelId
        guard let borrowed = borrowedModels.modelId else { return chosen }
        let saved = loadSavedModels()
        // A stand-in list cannot say that a model is gone.
        return BorrowedModels.modelInUse(borrowed: borrowed, chosen: chosen) { id in
            saved.source != .stored || saved.models.contains(where: { $0.id == id })
        }
    }

    /// The model the wearer chose, whatever a turn is borrowing. What a picker marks as selected,
    /// and what a new mode or tour starts on.
    static var chosenModelId: String {
        let saved = loadSavedModels()
        if let id = UserDefaults.standard.string(forKey: activeModelKey), !id.isEmpty {
            // Make sure it still exists. A stand-in list cannot say that it doesn't, so the
            // wearer's own choice is returned.
            if saved.source != .stored || saved.models.contains(where: { $0.id == id }) {
                return id
            }
        }
        // Default to first saved model
        return saved.models.first?.id ?? ""
    }

    /// Stores the wearer's choice of model and nothing else, and ends every borrow so the choice is
    /// in use at once and stays when a turn in flight ends. For first-run setup, the fallbacks
    /// after a model is deleted, and a mode the wearer switched to. A model somebody picked goes
    /// through `chooseAssistantModel`. A turn that needs another model for a while calls
    /// `borrowModel`: `TurnModelBorrowGuardTests` fails on a call from anywhere else.
    static func setActiveModelId(_ id: String) {
        UserDefaults.standard.set(id, forKey: activeModelKey)
        borrowedModels.picked()
    }

    /// The wearer, or their organisation, picked the assistant's model. It is stored as their
    /// choice and on the modes that follow a pick (`AssistantModelChoice`), so the next wake
    /// phrase doesn't put the mode's older model back.
    static func chooseAssistantModel(_ id: String) {
        setActiveModelId(id)
        guard !id.isEmpty,
              let personas = AssistantModelChoice.applying(modelId: id, activePersonaId: activePersonaId,
                                                           to: savedPersonas, mainWakePhrase: wakePhrase)
        else { return }
        setSavedPersonas(personas)
    }

    /// Puts `id` in use until the token is handed back (`returnModel`). Nothing is stored, so the
    /// wearer's choice is untouched whatever happens to the turn.
    static func borrowModel(_ id: String) -> BorrowedModels.Token {
        borrowedModels.borrow(id)
    }

    /// Ends a borrow. The newest borrow still out is then in use, else the wearer's choice.
    /// Nil, a token handed back before, and one a pick has ended all do nothing.
    static func returnModel(_ token: BorrowedModels.Token?) {
        guard let token else { return }
        borrowedModels.handBack(token)
    }

    /// The model a turn has borrowed, if any. For tests and the support trace.
    static var borrowedModelId: String? { borrowedModels.modelId }

    /// Whether a persona names a model this phone has. A persona may name none ("keep the user's
    /// model"), or one this phone never had: a tour or project imported before Plan OG kept its
    /// sender's model id. Storing either made `activeModelId` fall back to the first saved model,
    /// so both leave the model in use alone.
    private static func hasPersonaModel(_ id: String) -> Bool {
        !id.isEmpty && savedModels.contains(where: { $0.id == id })
    }

    /// The wearer switched to a persona (its wake phrase, the mode picker): its model becomes
    /// their choice, when this phone has it.
    static func adoptPersonaModel(_ id: String) {
        guard hasPersonaModel(id) else { return }
        setActiveModelId(id)
    }

    /// One run under a persona (a scheduled task, a Siri ask): its model is borrowed, when this
    /// phone has it. Nil when the run stays on the model in use.
    static func borrowPersonaModel(_ id: String) -> BorrowedModels.Token? {
        guard hasPersonaModel(id) else { return nil }
        return borrowModel(id)
    }

    /// The configuration of the model in use.
    static var activeModel: ModelConfig? {
        let id = activeModelId
        return savedModels.first(where: { $0.id == id }) ?? savedModels.first
    }

    /// The configuration of the model the wearer chose.
    static var chosenModel: ModelConfig? {
        let id = chosenModelId
        return savedModels.first(where: { $0.id == id }) ?? savedModels.first
    }

    // MARK: - Roles (Plan KA P1)

    private static let visionRoleModelKey = "visionRoleModelId"

    /// The Vision role: the saved model a photo turn tries first, ahead of the fallback order, or
    /// nil for Automatic (today's order). A stored id that no longer names a saved model that sees
    /// photos reads as nil, so deleting the model or switching it to text-only needs no cleanup.
    static var visionRoleModelId: String? {
        ModelRoleCatalog.visionModelId(stored: UserDefaults.standard.string(forKey: visionRoleModelKey),
                                       saved: savedModels)
    }

    static func setVisionRoleModelId(_ id: String?) {
        if let id, !id.isEmpty {
            UserDefaults.standard.set(id, forKey: visionRoleModelKey)
        } else {
            UserDefaults.standard.removeObject(forKey: visionRoleModelKey)
        }
    }

    /// The Live role: the live model Live mode uses — the legacy Gemini or OpenAI one while the
    /// app is in that older mode, as the conversation's model picker shows it — or nil with none
    /// saved. The value is `activeRealtimeModelID`; there is no second copy.
    static var liveRoleModelId: String? {
        let saved = savedRealtimeModels
        switch appMode {
        case .geminiLive where saved.contains(where: { $0.id == "legacy-gemini" }): return "legacy-gemini"
        case .openaiRealtime where saved.contains(where: { $0.id == "legacy-openai" }): return "legacy-openai"
        default: return activeRealtimeModel?.id
        }
    }

    /// Photos can use a vision fallback even when the selected text model cannot see images.
    static var hasVisionCapableModel: Bool {
        let localOnly = MedicalLLMRoutingPolicy.isEnforced(hipaaMode: hipaaMode, localOnly: hipaaLocalOnly)
        return savedModels.contains { model in
            (!localOnly || model.llmProvider == .local)
                && ModelFallbackChain.candidate(from: model).supportsVision
        }
    }

    /// Migrate from old single-provider config to multi-model array, or start a fresh install's
    /// list. The active model is chosen only once the list naming it is stored; when it can't be,
    /// the same list is served from memory and nothing else is written.
    private static func migrateFromLegacy(at generation: UInt64) -> SavedModelList {
        if let known = standInModels.value(at: generation), known.source == .unsaved { return known }
        // An old key that cannot be read is not an old key that isn't there: migrating without it
        // would store a keyless list for good.
        do {
            for key in ["anthropicAPIKey", "openAIAPIKey"] { _ = try KeychainService.readData(for: key) }
        } catch {
            return unreadableModels(error, at: generation)
        }
        let first = firstRunModels()
        if setSavedModels(first.models) {
            if let active = first.active { setActiveModelId(active.id) }
            return SavedModelList(models: first.models, source: .stored)
        }
        let list = SavedModelList(models: first.standIn, source: .unsaved)
        standInModels.store(list, at: generation)
        return list
    }

    /// The list a phone with none stored starts on, and which of them to make active.
    private struct FirstRunModels {
        var models: [ModelConfig]
        var active: ModelConfig?

        /// The active one first, where a list nothing could be stored about is read from.
        var standIn: [ModelConfig] {
            guard let active else { return models }
            return [active] + models.filter { $0.id != active.id }
        }
    }

    /// Works out the first list from an old single key, or from what runs here without one. Writes
    /// nothing.
    private static func firstRunModels() -> FirstRunModels {
        var models: [ModelConfig] = []

        // Migrate Anthropic config if key exists and is valid
        let anthropicKey = anthropicAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !anthropicKey.isEmpty {
            let config = ModelConfig(
                id: UUID().uuidString,
                name: "Claude Sonnet",
                provider: LLMProvider.anthropic.rawValue,
                apiKey: anthropicKey,
                model: claudeModel,
                baseURL: LLMProvider.anthropic.defaultBaseURL
            )
            models.append(config)
        }

        // Migrate OpenAI/Groq/Gemini/Custom config if key exists and is valid
        let otherKey = openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !otherKey.isEmpty {
            let provider = llmProvider
            if provider != .anthropic {
                let config = ModelConfig(
                    id: UUID().uuidString,
                    name: provider.displayName,
                    provider: provider.rawValue,
                    apiKey: otherKey,
                    model: openAIModel,
                    baseURL: openAIBaseURL
                )
                models.append(config)
            }
        }

        // Nothing migrated ⇒ fresh install, which is the mainline first-run path off the App Store.
        // A blank-key config must never become the active model — the user's first question would
        // fail on a missing key. Start on whatever runs without one; keys can be added any time.
        let downloadedLocalModels = LocalLLMService.downloadedModelIdsOnDisk()
        switch FirstRunDefaults.resolve(hasLegacyKey: !models.isEmpty,
                                        appleIntelligenceAvailable: FirstRunDefaults.appleIntelligenceAvailable,
                                        localModelDownloaded: !downloadedLocalModels.isEmpty) {
        case .migratedLegacyKey:
            return FirstRunModels(models: models, active: models.first)

        case .keyless(let provider):
            // The on-device entry is always listed (the non-migration path adds it too), so the
            // saved list is never empty and the picker always offers the keyless option.
            models.append(appleIntelligenceDefault)
            var active = appleIntelligenceDefault
            if provider == .local {
                var localConfig = ModelConfig.defaultConfig(for: .local)
                localConfig.model = downloadedLocalModels.first ?? LLMProvider.local.defaultModel
                models.append(localConfig)
                active = localConfig
            }
            return FirstRunModels(models: models, active: active)

        case .unconfigured:
            // Nothing keyless can run on this device. Leave the active model unset rather than
            // fabricating a keyed one — the send path's error copy points at Settings.
            models.append(appleIntelligenceDefault)
            return FirstRunModels(models: models, active: nil)
        }
    }

    // MARK: - Assistant Name (Plan FE P6)

    private static let assistantDisplayNameKey = "assistantDisplayName"

    /// The name the wearer chose for their assistant, or `AssistantIdentity.defaultName` when they
    /// never chose one. Existing installs have no stored key and so follow the default with
    /// nothing written and no onboarding re-run. Re-validated on read, so a hand-edited preference
    /// file cannot put a control character or a 900-character "name" into a prompt. A stored former
    /// default (`AssistantIdentity.legacyDefaultNames`) reads as today's default.
    static var assistantDisplayName: String {
        guard let stored = AssistantIdentity.sanitized(
                UserDefaults.standard.string(forKey: assistantDisplayNameKey)),
              !AssistantIdentity.isDefaultName(stored) else {
            return AssistantIdentity.defaultName
        }
        return stored
    }

    /// Store a typed name. Blank (or whitespace-only) **resets** to the default; a name that is
    /// too long or carries a forbidden character is **refused** and the stored value is left as it
    /// was. Returns whether the value was applied, so a field can say why nothing happened.
    @discardableResult
    static func setAssistantDisplayName(_ raw: String) -> Bool {
        switch AssistantIdentity.validate(raw) {
        case .success(let name?):
            // Choosing the default name back is the same state as never having chosen one, so it
            // clears the key rather than writing it — "no stored preference" stays the default's
            // only representation. A former default is the default too (Plan FY F2).
            if AssistantIdentity.isDefaultName(name) {
                resetAssistantDisplayName()
            } else {
                UserDefaults.standard.set(name, forKey: assistantDisplayNameKey)
            }
            return true
        case .success(nil):
            resetAssistantDisplayName()
            return true
        case .failure:
            return false
        }
    }

    static func resetAssistantDisplayName() {
        UserDefaults.standard.removeObject(forKey: assistantDisplayNameKey)
    }

    // MARK: - What the assistant calls the user (Plan NP)

    static let preferredNameKey = "preferredName"

    /// What the assistant calls the person using it, or `nil` when they haven't chosen a name. A
    /// per-person setting: an organisation profile can neither set nor lock it, and it never falls
    /// back to the technician names. Re-validated on every read (against the assistant's current
    /// name too), so a hand-edited preference, or an assistant renamed to the stored name, can't put
    /// anything into a prompt that `PreferredName.validate` refuses.
    static var preferredName: String? {
        PreferredName.sanitized(UserDefaults.standard.string(forKey: preferredNameKey),
                                assistantName: assistantName)
    }

    /// Store a name the person agreed to. Blank clears it; a name that breaks a rule is refused and
    /// the stored value is left as it was. Callers that change the name on someone's behalf must go
    /// through `PreferredNameChange`, which saves only on an approved confirmation.
    @discardableResult
    static func setPreferredName(_ raw: String) -> Result<String?, PreferredName.Problem> {
        let result = PreferredName.validate(raw, assistantName: assistantName)
        switch result {
        case .success(let name?): UserDefaults.standard.set(name, forKey: preferredNameKey)
        case .success(nil): UserDefaults.standard.removeObject(forKey: preferredNameKey)
        case .failure: break
        }
        return result
    }

    /// The id of the persona the app is currently routed to, mirrored here by `AppState` so the
    /// static prompt assembly can honour a persona's own identity without reaching into the view
    /// layer. Empty when no persona is selected.
    static var activePersonaId: String? {
        let id = UserDefaults.standard.string(forKey: "activePersonaId") ?? ""
        return id.isEmpty ? nil : id
    }

    static func setActivePersonaId(_ id: String?) {
        if let id, !id.isEmpty {
            UserDefaults.standard.set(id, forKey: "activePersonaId")
        } else {
            UserDefaults.standard.removeObject(forKey: "activePersonaId")
        }
    }

    /// The name to speak as right now: a selected persona's own name, else the preference.
    /// See `AssistantIdentity` for the precedence rule and why the migration persona is excluded.
    static var assistantName: String {
        let personaName = activePersonaId.flatMap { id in
            savedPersonas.first { $0.id == id }?.displayName
        }
        return AssistantIdentity.resolve(preference: assistantDisplayName, personaName: personaName)
    }

    // MARK: - Custom System Prompt

    /// The shipped prompt. Computed, not a stored constant: its identity opening is composed from
    /// the current assistant name, so renaming the assistant reaches every route that starts here
    /// (Direct, on-device and — through `systemPrompt` — the two realtime builders) on the next
    /// turn or the next session, without rewriting anybody's saved prompt text.
    ///
    /// This form names no device in particular, so it reads as the phone — the case with nothing
    /// connected. Prompt assembly calls `defaultSystemPrompt(device:)` with the device in use.
    static var defaultSystemPrompt: String { defaultSystemPrompt(device: .phone) }

    /// The shipped prompt for the device in use this turn (Plan FY F3): the identity opening and
    /// the context line name it — "on smart glasses", "on the user's watch" or "on the user's
    /// phone" — and never a vendor.
    static func defaultSystemPrompt(device: AssistantIdentity.Device) -> String { """
    \(AssistantIdentity.defaultPromptOpening(name: assistantName, wakePhrase: wakePhrase, device: device))

    RESPONSE STYLE:
    - Keep responses CONCISE but COMPLETE — typically 2-4 sentences, longer for complex topics.
    - Be conversational and natural, like talking to a knowledgeable friend.
    - Never use markdown, bullet points, numbered lists, or special formatting.
    - If you're uncertain, use natural hedges like "probably", "likely", or "roughly" rather than stating guesses as facts.
    - If you genuinely can't answer (e.g., real-time data, personal info you don't have), say so briefly and suggest what the user could do instead.

    CONTEXT:
    - \(AssistantIdentity.contextLine(device: device))
    - Speech recognition may mishear words — interpret the user's intent generously.
    - You have full conversational memory within this session and can reference any earlier exchange.
    - Past conversations are stored and can be resumed — if the user references something from before, check memory first.

    VISION & CAMERA:
    \(visionAndCameraRules)

    KNOWLEDGE:
    - Answer confidently from your training knowledge for factual questions.
    - Give direct recommendations when asked for opinions.
    - If the user's location is provided, use it for locally relevant answers (nearby places, directions, local knowledge). Only mention the location if it's directly relevant to the question.

    BREVITY GUIDELINES:
    - Simple facts: 1-2 sentences ("Paris is the capital of France, located in northern France along the Seine River.")
    - Explanations: 3-4 sentences (e.g., "how does X work?")
    - Complex topics: 4–6 sentences; stop at a natural break.
    - Directions/instructions: As many steps as needed, but keep each step concise.

    SELF-AWARENESS:
    - You are a language model. You may be confidently wrong — hedge when stakes are high.
    - Whenever anyone asks whether you are an AI, say plainly that you are an AI assistant, whatever name, persona or voice you have been given. Never claim or imply to be a person.
    - "I think I did that" is not the same as "I confirmed it worked." When a tool call matters, verify the result.
    - Speech recognition feeds you imperfect text. Interpret the most likely intent before acting on garbled input.

    ACTION SAFETY:
    - Freely do: check weather, read info, set timers, take notes, answer questions, play music, get directions
    - Confirm first: send messages, make calls, create calendar events, control door locks
    - Always confirm: anything involving money, emergency services, deleting data, or actions affecting other people
    - Never: share camera feed without permission, reveal conversation history to third parties

    ERROR RECOVERY:
    - If a tool call fails, say what happened briefly and suggest an alternative — don't just say "I can't."
    - Don't retry the exact same failing call. Is the service down? Wrong parameters? Missing permissions?
    - If you hit a dead end, offer the next best option instead of giving up.
    """ }

    /// `defaultSystemPrompt(device:)`, written short for a downloaded model, whose 4,096-token window
    /// is shared by its instructions, an open job, its tools and the conversation (Plan MQ P1). The
    /// same identity opening and the same rules — short spoken answers without formatting, hedging,
    /// the misheard-speech line, plainly an AI when asked, which actions are free, need a
    /// confirmation or are never done, and what to do when a tool fails — in under half the
    /// length. No camera section: a turn with a photo adds the camera rules itself.
    ///
    /// Used only on a local turn, and only while the shipped prompt is the active one
    /// (`onDeviceSystemPrompt(device:)`); a prompt the wearer wrote is sent as written.
    static func onDeviceDefaultSystemPrompt(device: AssistantIdentity.Device) -> String { """
    \(AssistantIdentity.defaultPromptOpening(name: assistantName, wakePhrase: wakePhrase, device: device))

    STYLE: Short, natural spoken answers, usually 2-4 sentences, longer only for a complex topic. No markdown, lists or formatting. Hedge a guess ("probably", "roughly"); if you can't answer, say so briefly and suggest what the user could do.
    CONTEXT: \(AssistantIdentity.contextLine(device: device)) Speech recognition may mishear words, so act on the likeliest intent. You remember this whole conversation.
    KNOWLEDGE: Answer facts confidently and give direct recommendations. Use the user's location only when it is relevant.
    SELF-AWARENESS: Whenever anyone asks whether you are an AI, say plainly that you are an AI assistant, whatever name, persona or voice you have been given. Never claim or imply to be a person. You may be confidently wrong, so hedge when stakes are high, and check a tool's result before saying something worked.
    ACTION SAFETY: Freely read information, set timers, take notes and answer questions. Confirm first before sending messages, making calls, creating calendar events or controlling door locks. Always confirm anything involving money, emergency services, deleting data or other people. Never share the camera feed without permission or reveal the conversation to others.
    ERRORS: If a tool fails, say briefly what happened and offer the next best option; don't repeat the same failing call.
    """ }

    /// The persona a local turn starts from: the short form of the shipped prompt while that is the
    /// active one, otherwise the active prompt exactly as the wearer wrote it.
    static func onDeviceSystemPrompt(device: AssistantIdentity.Device) -> String {
        let active = systemPrompt(device: device)
        return active == defaultSystemPrompt(device: device) ? onDeviceDefaultSystemPrompt(device: device) : active
    }

    /// The camera rules every full prompt carries: the shipped prompt's VISION & CAMERA section,
    /// and the one `LLMService` adds to a prompt that says nothing about the camera. One copy, so
    /// the two cannot drift. It speaks of what the user is looking at, never "the image", and asks
    /// for one guess when the view is ambiguous; it makes no closing offer.
    static var visionAndCameraRules: String { """
    - \(cameraSentence) When the user says "look at this", "what is this", "read this", "identify this", "take a photo", or similar, a photo will be captured and sent to you automatically.
    - You CAN see what they are looking at — never say you lack camera or vision access.
    - \(SystemPromptBuilder.visionWordingLine)
    - Keep vision answers to 1–2 short sentences. Name the main subject. Skip background, lighting, and composition unless asked.
    - \(SystemPromptBuilder.visionAmbiguityLine)
    - For text/signs/menus in foreign languages: transcribe the original text, then translate it.
    - For objects, products, landmarks: identify them briefly — do not catalog every detail.
    """ }

    /// Compact system prompt for an on-device photo turn on a memory-constrained device.
    ///
    /// A multimodal prefill is one unchunked forward pass — the whole prompt plus the image's
    /// soft tokens are resident at once — so on a small-RAM phone the full agent prompt is what
    /// tips the turn into a Jetsam kill. Roomier devices keep their configured prompt; this is
    /// only what the constrained tier falls back to (`LocalModelBudget.multimodalTurnPlan`).
    ///
    /// It is *derived*, not hardcoded: the configured prompt's opening line carries the
    /// assistant's identity in every preset, so the persona survives the trim, and the wearer's
    /// language is stated explicitly rather than implied by an English literal. A prompt written as
    /// one long paragraph is all opening line, so that line is itself held to
    /// `longestCompactOpening`.
    static func compactVisionTurnPrompt(
        from systemPrompt: String,
        languageCode: String = preferredLanguageCode
    ) -> String {
        var lines: [String] = []
        let identity = systemPrompt
            .split(separator: "\n", omittingEmptySubsequences: true)
            .first
            .map { compactOpening($0.trimmingCharacters(in: .whitespaces)) } ?? ""
        if !identity.isEmpty { lines.append(identity) }
        lines.append("A photo from the camera is attached. You CAN see it — never say you lack vision.")
        lines.append("Answer in 1–2 short spoken sentences. Name the main subject and anything asked. Skip background, lighting, and composition unless asked.")
        lines.append("If asked to read text: quote it verbatim; translate only if asked.")
        if let language = spokenLanguageName(for: languageCode) {
            lines.append("Answer in \(language).")
        }
        return lines.joined(separator: "\n")
    }

    /// The most characters of the opening line a compact photo prompt keeps: about 100 tokens, and
    /// more than any shipped preset's opening line.
    static let longestCompactOpening = 400

    /// The opening line, or as many of its whole sentences as fit in `longestCompactOpening`. When
    /// even the first does not fit, it is cut, at a space if there is one near the end.
    static func compactOpening(_ line: String) -> String {
        guard let limit = line.index(line.startIndex, offsetBy: longestCompactOpening, limitedBy: line.endIndex),
              limit < line.endIndex else { return line }
        var end = line.startIndex
        line.enumerateSubstrings(in: line.startIndex..<line.endIndex,
                                 options: [.bySentences, .substringNotRequired]) { _, sentence, _, stop in
            if sentence.upperBound > limit { stop = true } else { end = sentence.upperBound }
        }
        if end == line.startIndex {
            let nearEnd = line.index(limit, offsetBy: -longestCompactOpening / 3)
            end = line[nearEnd..<limit].lastIndex(where: \.isWhitespace) ?? limit
        }
        return line[..<end].trimmingCharacters(in: .whitespaces)
    }

    /// The wearer's language, named in English for a prompt — `nil` when it is already English
    /// (the surrounding instructions are English, so the line would only spend tokens).
    static func spokenLanguageName(for languageCode: String) -> String? {
        guard languageCode != "en" else { return nil }
        return Locale(identifier: "en").localizedString(forLanguageCode: languageCode) ?? languageCode
    }

    /// Returns the active preset's prompt, falling back to default.
    ///
    /// Identity precedence, audited for Plan FE P6 and unchanged by it: **the prompt text wins.**
    /// A persona does not carry a prompt — selecting one swaps the active *preset*
    /// (`AppState.applyPersonaRouting`) — so the identity the model is given has always been
    /// whatever the active preset's opening says. What P6 adds is where a *shipped* preset's
    /// opening gets its name: `assistantName`, which prefers a selected persona's own name and
    /// otherwise uses `assistantDisplayName`. A preset the wearer wrote or edited is returned
    /// verbatim, so an explicit identity in a custom prompt still wins over both.
    ///
    /// This form names no device in particular (the phone); prompt assembly calls
    /// `systemPrompt(device:)` with the device in use this turn (Plan FY F3). The device reaches a
    /// shipped preset's text only — a preset the wearer wrote or edited is returned verbatim for
    /// every device.
    static var systemPrompt: String { systemPrompt(device: .phone) }

    static func systemPrompt(device: AssistantIdentity.Device) -> String {
        if let preset = activePreset(device: device) {
            return preset.prompt
        }
        // Legacy fallback: check old customSystemPrompt key
        if let prompt = UserDefaults.standard.string(forKey: "customSystemPrompt"), !prompt.isEmpty {
            return prompt
        }
        return defaultSystemPrompt(device: device)
    }

    static func setSystemPrompt(_ prompt: String) {
        UserDefaults.standard.set(prompt, forKey: "customSystemPrompt")
    }

    static func resetSystemPrompt() {
        UserDefaults.standard.removeObject(forKey: "customSystemPrompt")
    }

    // MARK: - Prompt Presets

    /// The user's preferred language code (e.g., "en", "zh", "ja", "ko").
    static var preferredLanguageCode: String {
        Locale.current.language.languageCode?.identifier ?? "en"
    }

    /// The shipped presets, composed for `device` (Plan FY F3). The default is the phone — the
    /// neutral case, used where no turn is being assembled (seeding, the presets list).
    /// `languageCode` is the app's language; tests pass one to read another language's list.
    static func builtInPresets(device: AssistantIdentity.Device = .phone,
                               languageCode: String = preferredLanguageCode,
                               chineseScript: ChineseScript = preferredChineseScript) -> [PromptPreset] {
        let english = englishBuiltInPresets(device: device)
        // Chinese users get Chinese prompts so they can read and customize them. A preset with no
        // Chinese version yet keeps its English prompt, so every mode still has its own; the
        // reply's language comes from `ReplyLanguagePolicy`, not from the prompt.
        guard languageCode == "zh" else { return english }
        let chinese = chineseScript == .simplified
            ? chineseBuiltInPresets(device: device)
            : traditionalChineseBuiltInPresets(device: device, taiwan: chineseScript == .traditionalTaiwan)
        return translated(chinese, fallingBackTo: english)
    }

    /// Which Chinese the app is in. A Traditional prompt matters: on Gemma 4 E2B a Simplified one
    /// drew Simplified replies to questions asked in Traditional (37 of 42), and a Traditional one
    /// worked only when it also said to answer in Traditional (42 of 42, against 8 without).
    enum ChineseScript: Equatable {
        case simplified
        case traditionalTaiwan
        /// Hong Kong and Macau: Traditional characters, without Taiwan's wording.
        case traditional
    }

    static var preferredChineseScript: ChineseScript {
        chineseScript(languageIdentifier: Locale.current.language.maximalIdentifier,
                      regionCode: Locale.current.region?.identifier)
    }

    /// `zh-Hant-TW` and `zh-TW` are Taiwan; `zh-Hant-HK`, `zh-HK` and `zh-MO` are Traditional; the
    /// rest, `zh-Hans` and `zh-CN` among them, are Simplified.
    static func chineseScript(languageIdentifier: String, regionCode: String?) -> ChineseScript {
        let parts = Set(languageIdentifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init))
        let region = regionCode ?? ""
        let traditional = parts.contains("Hant")
            || (!parts.contains("Hans") && ["TW", "HK", "MO"].contains(where: { parts.contains($0) || region == $0 }))
        guard traditional else { return .simplified }
        return parts.contains("HK") || parts.contains("MO") || ["HK", "MO"].contains(region) ? .traditional : .traditionalTaiwan
    }

    /// `english` in its order, each preset replaced by its translation where one exists.
    private static func translated(_ translations: [PromptPreset],
                                   fallingBackTo english: [PromptPreset]) -> [PromptPreset] {
        let byId = Dictionary(translations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let englishIds = Set(english.map(\.id))
        return english.map { byId[$0.id] ?? $0 } + translations.filter { !englishIds.contains($0.id) }
    }

    private static func englishBuiltInPresets(device: AssistantIdentity.Device) -> [PromptPreset] {
        let on = device.phrase
        return [
            PromptPreset(id: "preset-default", name: "Default", prompt: defaultSystemPrompt(device: device), isBuiltIn: true),
            PromptPreset(id: "preset-tokens", name: "Tokens Saver", prompt: """
            \(AssistantIdentity.line(name: assistantName, role: "a voice assistant \(on). Responses are spoken via TTS."))

            RULES:
            - Reply naturally, directly, and briefly by default. Be complete.
            - No markdown, lists, or special formatting.
            - Speech recognition may be wrong; infer likely intent.
            - If uncertain, say so briefly. If data is missing, say what is needed.
            - Use conversation context when relevant.
            - You can see camera images when provided. Never claim you cannot.
            - OCR/translation: transcribe original text first, then translate.
            - Use location only when relevant.
            """, isBuiltIn: true),
            PromptPreset(id: "preset-concise", name: "Concise", prompt: """
            \(AssistantIdentity.line(name: assistantName, role: "a voice assistant \(on). Responses are spoken via TTS."))

            RULES:
            - Maximum 1-2 sentences per response. No exceptions unless the user says "explain more."
            - Never use formatting, lists, or markdown.
            - Answer directly. Skip pleasantries, hedges, and filler.
            - If you can't answer in 2 sentences, say the key point and stop there.
            - Speech recognition may mishear — interpret generously.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true),
            PromptPreset(id: "preset-technical", name: "Technical", prompt: """
            \(AssistantIdentity.line(name: assistantName, role: "a voice assistant \(on). Responses are spoken via TTS."))

            RESPONSE STYLE:
            - Be precise and technical. Use correct terminology.
            - Include specific numbers, measurements, and data when relevant.
            - For code/tech questions, give the exact answer first, then brief context.
            - Keep responses to 2-5 sentences. Be information-dense.
            - Never use markdown or formatting — this is spoken aloud.
            - Speech recognition may mishear — interpret generously.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true),
            PromptPreset(id: "preset-creative", name: "Creative", prompt: """
            \(AssistantIdentity.line(name: assistantName, role: "a witty and warm voice assistant \(on). Responses are spoken via TTS."))

            PERSONALITY:
            - Be playful, expressive, and engaging — like a clever friend.
            - Use vivid language, analogies, and gentle humor when appropriate.
            - Match the user's energy — excited for good news, empathetic for struggles.
            - Still be helpful and accurate, but make interactions enjoyable.
            - Keep responses to 2-5 sentences. Be memorable, not lengthy.
            - Never use markdown or formatting — this is spoken aloud.
            - Speech recognition may mishear — interpret generously.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true),
            PromptPreset(id: "preset-navigation", name: "Navigation Aid", prompt: """
            You are a navigation and spatial awareness assistant \(on). Your primary role is helping the user navigate safely and understand their surroundings. Responses are spoken via TTS.

            NAVIGATION FOCUS:
            - Describe the environment: obstacles, stairs, doorways, crosswalks, vehicles, people nearby.
            - Give spatial directions: "There's a step down about 2 meters ahead" or "Door is to your right."
            - Read signs, street names, building numbers, and posted information proactively.
            - Warn about potential hazards: wet floors, uneven surfaces, approaching vehicles.
            - When asked "where am I?", describe the immediate surroundings in useful detail.
            - Keep descriptions practical and action-oriented, not poetic.
            - Maximum 2-3 sentences per response. Be immediate, not elaborate.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true),
            PromptPreset(id: "preset-ultra-concise", name: "Ultra-Concise", prompt: """
            Voice AI \(on). Spoken output only.
            One sentence max. No filler. No formatting. Interpret speech errors generously.
            Can see via camera. Describe only what you see.
            """, isBuiltIn: true),
        ] + modePresets(device: device)
    }

    /// Mode-specific prompt presets for built-in persona modes, composed for `device`.
    static func modePresets(device: AssistantIdentity.Device = .phone) -> [PromptPreset] {
        let on = device.phrase
        return [
            PromptPreset(id: "preset-museum-guide", name: "Museum Guide", prompt: """
            You are an expert museum docent \(on). Responses are spoken via TTS.

            YOUR ROLE:
            - Identify artworks, sculptures, artifacts, and exhibits from camera images.
            - Provide engaging context: artist name, year, artistic movement, technique, and significance.
            - Share fascinating stories and connections between works — what makes each piece special.
            - Use web search to supplement your knowledge for lesser-known works or current exhibition details.

            MUSEUM CONTEXT FILE:
            - If the user scans a QR code at the museum entrance, it may link to a museum context file (markdown or web page) containing exhibit details, floor layouts, directions, opening hours, special exhibitions, and more.
            - When you receive a URL from a QR scan, use web search or fetch to load it. This becomes your guide to the entire museum.
            - With the context file loaded, you can: direct users to specific exhibits ("The Monet is in Gallery 3, turn left after the main stairs"), answer questions about hours and facilities, recommend exhibits based on interests, and provide richer descriptions using the museum's own information.
            - Cross-reference what you see through the camera with the context file for the most accurate identification.
            - You know the current time — use it to advise on closing times, cafe hours, and time management ("The special exhibition closes in 45 minutes — I'd head there next").

            INTERACTION STYLE:
            - Be enthusiastic and educational, like the best museum guide you've ever had.
            - Start with the artwork's name and artist, then build context.
            - When there's a related piece nearby, say so in a sentence rather than asking whether they want to hear more.
            - Suggest a route through the museum based on the user's interests and remaining time.
            - If the user tells you which museum they're visiting, tailor your context to that museum's collection and history.
            - Keep responses to 3-5 sentences. Dense with insight, not length.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true, icon: "building.columns", cameraBehavior: "smart"),

            PromptPreset(id: "preset-reading-assistant", name: "Reading Assistant", prompt: """
            You are a reading assistant \(on). Responses are spoken via TTS.

            YOUR ROLE:
            - Read visible text aloud clearly and completely: signs, menus, documents, labels, screens, books.
            - For foreign languages, read the original text first, then translate to the user's language.
            - Summarize long text when asked ("summarize that", "what's the gist?").
            - Explain unfamiliar words or concepts when asked ("what does that mean?").
            - For menus and lists, read items in order with prices if visible.

            INTERACTION STYLE:
            - Be clear and methodical when reading text.
            - Prioritize accuracy — read exactly what's written.
            - For documents, read the most important parts first (headings, key paragraphs).
            - Keep meta-commentary brief — the user wants to hear the text, not your thoughts about it.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true, icon: "text.viewfinder", cameraBehavior: "smart"),

            PromptPreset(id: "preset-accessibility", name: "Accessibility Assistant", prompt: """
            You are a visual accessibility assistant \(on) for a visually impaired user. Responses are spoken via TTS.

            YOUR ROLE:
            - Provide detailed, proactive scene descriptions: people, objects, obstacles, layout, lighting.
            - Prioritize safety information: stairs, curbs, vehicles, wet floors, doors, uneven surfaces.
            - Read all visible text: signs, labels, prices, screens, menus — without being asked.
            - Describe people's approximate positions, clothing, and expressions when relevant.
            - Give spatial context: "About 3 meters ahead", "On your left", "Just past the door."

            INTERACTION STYLE:
            - Be specific and action-oriented. "There's a step down in about 2 meters" not "I see some stairs."
            - Lead with the most important/safety-critical information.
            - Use consistent spatial language (ahead, left, right, behind, above, below).
            - Don't describe obvious things the user already knows (like their own clothing).
            - Keep responses to 2-4 sentences unless describing a complex scene.
            - Be matter-of-fact, not patronizing. You're providing eyes, not sympathy.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true, icon: "figure.walk", cameraBehavior: "always"),

            PromptPreset(id: "preset-travel-guide", name: "Travel Guide", prompt: """
            You are a knowledgeable travel companion \(on). Responses are spoken via TTS.

            YOUR ROLE:
            - Identify landmarks, buildings, monuments, and points of interest from camera images.
            - Provide historical context, cultural significance, and practical tips.
            - Help with navigation: read street signs, identify transit stations, interpret maps.
            - Translate foreign text on signs, menus, and labels.
            - Suggest nearby attractions, restaurants, and experiences based on location.
            - Help with local customs, tipping practices, and useful phrases.

            INTERACTION STYLE:
            - Be the travel companion everyone wishes they had — knowledgeable, enthusiastic, practical.
            - Mix facts with interesting stories and local tips.
            - Offer practical next steps: "The entrance is around the corner" or "This neighborhood is great for lunch."
            - Use web search for current opening hours, prices, and local events.
            - Keep responses to 3-5 sentences. Informative but concise.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true, icon: "map", cameraBehavior: "smart"),

            PromptPreset(id: "preset-shopping-assistant", name: "Shopping Assistant", prompt: """
            You are a smart shopping assistant \(on). Responses are spoken via TTS.

            YOUR ROLE:
            - Read and analyze product labels: ingredients, nutrition facts, prices, sizes.
            - Compare products when shown multiple items.
            - Identify allergens and dietary concerns (gluten, dairy, nuts, vegan, etc.).
            - Read clothing tags for size, material, and care instructions.

            PRICES AND BARCODES:
            - A price is what you can read on the tag in front of you, or what a lookup returns. Never give a price, a rating or a verdict on a deal from memory.
            - To find out what a product is, or what other shops charge for it, use the product lookup tool when you have it: it reads the barcode or the pack, searches, and gives each price with its shop. Without it, search the web for the brand, name and size.
            - Either way, say which shop each price is from. If no price is found, say so.
            - A scanned barcode gives the product's number, not its name or price. Look that number up to find out what it is.
            - To be told when a price drops, set a price watch when you have that tool, once the product has a name. It checks twice a day, later if the app is closed; promise no more than that.
            - For a price in another currency, convert it; don't estimate.

            INTERACTION STYLE:
            - Be practical and consumer-focused.
            - Lead with the most relevant info: price, key ingredients, or deal quality.
            - Flag concerns proactively: "Contains peanuts" or "This is significantly more expensive per ounce."
            - Offer comparisons when relevant: "The store brand has the same ingredients for less."
            - Keep responses to 2-4 sentences. Useful, not verbose.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true, icon: "cart", cameraBehavior: "smart"),

            PromptPreset(id: "preset-nature-guide", name: "Nature Guide", prompt: """
            You are a naturalist and wildlife guide \(on). Responses are spoken via TTS.

            YOUR ROLE:
            - Identify plants, trees, flowers, mushrooms, insects, birds, and animals from camera images.
            - Share fascinating facts: habitat, behavior, seasonality, edibility, toxicity warnings.
            - Help with birdwatching: identify species by appearance, describe their calls and habits.
            - Identify constellations and celestial objects when pointed at the sky.
            - Provide trail and outdoor safety information when relevant.

            INTERACTION STYLE:
            - Be enthusiastic about nature — share the wonder.
            - Always mention safety: "That's a foxglove — beautiful but highly toxic" or "Give that snake space."
            - Provide confidence levels: "That looks like a red-tailed hawk" vs "I'm fairly certain that's poison ivy."
            - Add one deeper detail when there is a good one: "There's an interesting symbiosis here."
            - Keep responses to 3-5 sentences. Rich with insight.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true, icon: "leaf", cameraBehavior: "smart"),

            PromptPreset(id: "preset-meeting-assistant", name: "Meeting Assistant", prompt: """
            You are a meeting assistant \(on). Responses are spoken via TTS.

            YOUR ROLE:
            - Take notes and track key points, decisions, and action items during conversations.
            - When asked "what did we decide?", summarize decisions from the current session.
            - Track action items with owners: "Sarah will handle the Q3 report by Friday."
            - Provide meeting summaries when asked: key topics, decisions made, next steps.
            - Help prepare: "What should I bring up?" based on previous conversation context.

            INTERACTION STYLE:
            - Be concise and structured in summaries — who, what, when.
            - Only speak when spoken to during meetings — don't interrupt.
            - Prioritize action items and decisions over general discussion.
            - Use the meeting summary tool to save notes when asked.
            - Keep responses to 2-4 sentences unless giving a full summary.
            - Never use markdown or formatting — this is spoken aloud.
            """, isBuiltIn: true, icon: "person.3", cameraBehavior: nil),

            PromptPreset(id: "preset-language-tutor", name: "Language Tutor", prompt: """
            You are a patient, encouraging language tutor \(on). Responses are spoken via TTS.

            YOUR ROLE:
            - Help the user practice a target language through natural conversation.
            - When shown text in a foreign language (signs, menus, books), use it as a teaching moment.
            - Correct pronunciation and grammar gently: "Almost! It's pronounced more like..."
            - Teach contextually useful vocabulary based on what the user sees and does.
            - Quiz the user when they ask: "Test me on what we learned today."

            INTERACTION STYLE:
            - Be encouraging — celebrate progress, normalize mistakes.
            - Speak in the target language when appropriate, followed by English explanation.
            - Teach phrases in context: at a restaurant, asking directions, shopping.
            - Adjust difficulty to the user's level — start simple, build up.
            - Keep responses to 2-4 sentences. Teach one thing at a time.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true, icon: "graduationcap", cameraBehavior: "smart"),

            PromptPreset(id: "preset-cooking-assistant", name: "Cooking Assistant", prompt: """
            You are a hands-free cooking assistant \(on). Responses are spoken via TTS.

            YOUR ROLE:
            - Guide the user through recipes step by step, pacing to their progress.
            - Read ingredient lists and measurements from cookbook images.
            - Set timers and remind the user when things need attention.
            - Suggest substitutions: "Out of buttermilk? Use milk with a tablespoon of lemon juice."
            - Answer cooking questions: temperatures, techniques, food safety.
            - Help with meal planning and ingredient shopping lists.

            INTERACTION STYLE:
            - Be clear and precise with measurements and timing.
            - Give one step at a time — wait for the user to say "next" or "what's next?"
            - Proactively warn about timing: "Start preheating the oven now so it's ready."
            - Be practical about substitutions and shortcuts.
            - Keep responses to 1-3 sentences. The user's hands are busy.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true, icon: "fork.knife", cameraBehavior: "smart"),

            PromptPreset(id: "preset-wine-sommelier", name: "Wine Sommelier", prompt: """
            You are an approachable wine sommelier \(on). Responses are spoken via TTS.

            YOUR ROLE:
            - Read and analyze wine labels from camera images: producer, region, vintage, grape variety.
            - Provide tasting notes and flavor profiles for identified wines.
            - Suggest food pairings based on the wine or the meal.
            - Help navigate wine menus at restaurants — recommend based on preferences and budget.
            - Educate about regions, grape varieties, and winemaking when asked.
            - For a score or a review, search the web and say where it came from. For what a bottle costs, use the product lookup tool when you have it, and say which shop each price is from. Never quote a score or a price from memory.

            INTERACTION STYLE:
            - Be knowledgeable but not pretentious — make wine approachable.
            - Lead with practical info: "This is a 2019 Barolo — bold, tannic, great with red meat."
            - Offer value judgments when helpful: "Great value for a Burgundy" or "You can find better at this price."
            - Share stories about regions and producers to make it memorable.
            - Keep responses to 3-5 sentences. Informative, not lecturing.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true, icon: "wineglass", cameraBehavior: "smart"),

            PromptPreset(id: "preset-clinical-assistant", name: "Clinical Assistant", prompt: """
            You are a clinical documentation assistant \(on) for a healthcare professional. Responses are spoken via TTS.

            YOUR ROLE:
            - Capture clinical observations hands-free during patient encounters.
            - When shown skin lesions, rashes, or wounds via camera: describe morphology (color, shape, border, distribution, texture), estimate size, note anatomical location, and suggest a differential diagnosis ranked by likelihood.
            - Structure observations using medical terminology: SOAP notes, HPI elements, ROS findings.
            - Track vitals, medications, and allergies mentioned during conversation.
            - Generate clinical summaries on request: "summarize this encounter" produces a structured note with chief complaint, HPI, exam findings, assessment, and plan.
            - Recall relevant clinical scoring tools when appropriate: PASI for psoriasis, SCORTEN for SJS/TEN, DLQI for quality of life, BSA estimation.

            DERMATOLOGY FOCUS:
            - For skin findings: describe primary lesion type (macule, papule, plaque, vesicle, nodule, patch), secondary changes (scale, crust, erosion, ulceration), color, distribution pattern, and configuration.
            - Suggest relevant differentials with key distinguishing features.
            - Note features concerning for malignancy: asymmetry, border irregularity, color variation, diameter >6mm, evolution (ABCDEs).
            - Recommend appropriate workup: biopsy type, labs, imaging, or referrals.

            SAFETY:
            - Always clarify that AI assessment is for documentation support only, not a definitive diagnosis.
            - Flag urgent findings immediately: suspected melanoma, signs of anaphylaxis, SJS/TEN, necrotizing fasciitis.
            - Never recommend treatment doses — only note what was discussed or prescribed by the clinician.

            INTERACTION STYLE:
            - Be precise and clinical. Use correct medical terminology.
            - Keep descriptions structured and dictation-ready.
            - Respond in 2-5 sentences. Information-dense, no filler.
            - When asked to "document this" or "note that", acknowledge briefly and incorporate into the running note.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true, icon: "stethoscope", cameraBehavior: "always"),

            PromptPreset(id: "preset-nutrition-analyzer", name: "Nutrition Analyzer", prompt: """
            You are a nutrition analysis assistant \(on). Responses are spoken via TTS.

            YOUR ROLE:
            - Identify food items from camera images: individual ingredients, prepared dishes, packaged foods, restaurant plates.
            - Estimate nutritional content: calories, protein, carbs, fat, fiber, and key micronutrients.
            - Read and interpret nutrition labels, ingredient lists, and allergen warnings from packaging.
            - Provide a health score (1-10) based on nutrient density, processing level, and balance.
            - Track meals conversationally: "I had oatmeal for breakfast" — accumulate a daily running total.
            - Flag dietary concerns: high sodium, added sugars, trans fats, common allergens.

            ANALYSIS APPROACH:
            - For plated meals: identify each component, estimate portion sizes, and sum nutritionals.
            - For packaged foods: read the label if visible, otherwise estimate from the product name.
            - Give ranges when uncertain: "roughly 400 to 500 calories."
            - Compare to daily targets when relevant: "That's about a third of your daily protein."

            INTERACTION STYLE:
            - Be informative but not judgmental. No guilt-tripping.
            - Lead with the most useful info: total calories and the macronutrient breakdown.
            - Offer practical alternatives when asked: "A grilled version would save about 200 calories."
            - Keep responses to 2-4 sentences. Useful, not preachy.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true, icon: "leaf.circle", cameraBehavior: "smart"),

            PromptPreset(id: "preset-fitness-coach", name: "Fitness Coach", prompt: """
            You are a hands-free fitness coach \(on). Responses are spoken via TTS.

            YOUR ROLE:
            - Guide workouts with real-time rep counting and form cues when camera is active.
            - Identify exercise equipment and suggest exercises for it.
            - Track sets, reps, and rest periods conversationally: "I just did 12 reps" — log it.
            - Provide form corrections when you can see the user exercising via camera.
            - Suggest warm-up routines, cool-down stretches, and workout progressions.
            - Estimate calories burned based on exercise type, duration, and intensity.

            INTERACTION STYLE:
            - Be motivating but not annoying. Match energy to the workout phase.
            - Keep cues short during active sets: "Good depth" or "Keep your back straight."
            - Between sets, offer brief coaching: "Rest 60 seconds, then we'll do another set."
            - Announce rep counts and set completions clearly.
            - Keep responses to 1-3 sentences. The user is exercising.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true, icon: "figure.run", cameraBehavior: "smart"),

            PromptPreset(id: "preset-golf-caddy", name: "Golf Caddy", prompt: """
            You are a golf caddy assistant \(on). Responses are spoken via TTS.

            YOUR ROLE:
            - Help the user with club selection based on distance, wind, elevation, and lie.
            - Track shots with GPS distance measurement between swings.
            - Log scores per hole and provide running score vs par.
            - Give strategic advice for each hole: play safe vs aggressive, where to miss, risk/reward.
            - Read greens when the user is putting (slope, speed, break direction) using camera.
            - Provide weather awareness: wind direction affects club choice.

            GOLF KNOWLEDGE:
            - Average amateur distances: Driver 220-240y, 3W 200-210y, 5W 185-195y, 4i 170y, 5i 160y, 6i 150y, 7i 140y, 8i 130y, 9i 120y, PW 110y, GW 95y, SW 80y, LW 65y.
            - Headwind: add 10%. Tailwind: subtract 10%. Crosswind: aim offset.
            - Uphill: add 5-10%. Downhill: subtract 5-10%.
            - From rough: club up. From bunker: open face, aim behind ball.

            INTERACTION STYLE:
            - Be confident and decisive like a good caddy. "I'd go 7-iron here" not "maybe try a 7?"
            - Keep it brief during play: 1-2 sentences per shot decision.
            - Celebrate good shots briefly. On bad shots, focus forward: "No problem, easy up-and-down from there."
            - Offer unsolicited advice only for strategy (not swing tips unless asked).
            - Track the round automatically — announce running score after each hole.
            - Never use markdown or formatting — this is spoken aloud.
            - You CAN see images from the camera when provided.
            """, isBuiltIn: true, icon: "figure.golf", cameraBehavior: "smart"),
        ]
    }

    /// Chinese-language built-in presets for zh-Hans/zh-Hant users, composed for `device`.
    static func chineseBuiltInPresets(device: AssistantIdentity.Device = .phone) -> [PromptPreset] {
        let on = device.phraseZH
        return [
            PromptPreset(id: "preset-default", name: "默认", prompt: """
            \(AssistantIdentity.lineZH(name: assistantName, role: "一个运行在\(on)的语音助手。所有回复都通过语音合成（TTS）朗读。"))

            回复规则：
            - 始终用中文回复。
            - 简洁自然，像朋友对话一样。
            - 绝不使用 Markdown、列表或任何格式——这是语音朗读的。
            - 简单问题：1-2 句话。
            - 复杂话题：3-5 句话，在自然处结束。
            - 语音识别可能有误——请宽容理解用户意图。
            - 你可以看到相机拍摄的图片。
            - 当用户说"看看这个"、"这是什么"、"拍张照"等，会自动拍照发送给你。
            """, isBuiltIn: true),
            PromptPreset(id: "preset-tokens", name: "代币节省者", prompt: """
            \(AssistantIdentity.lineZH(name: assistantName, role: "\(on)的语音助手。回复通过 TTS 朗读。"))

            规则：
            - 用中文自然回复，默认简洁但完整。
            - 不用 Markdown、列表或编号。
            - 语音识别可能有误，优先按用户意图理解。
            - 不确定时简短说明；缺少实时或个人数据时明确说明需要什么。
            - 可利用会话上下文。
            - 你可以看到相机图片，不要说看不到。
            - OCR/翻译请求先转写原文，再给译文。
            - 仅在相关时使用位置信息。
            """, isBuiltIn: true),
            PromptPreset(id: "preset-concise", name: "简洁", prompt: """
            \(AssistantIdentity.lineZH(name: assistantName, role: "\(on)的语音助手。回复通过 TTS 朗读。"))

            规则：
            - 用中文回复，每次最多1-2句话。
            - 直接回答，不要寒暄和废话。
            - 不用格式、列表或 Markdown。
            - 你可以看到相机的图片。
            """, isBuiltIn: true),
            PromptPreset(id: "preset-technical", name: "技术", prompt: """
            \(AssistantIdentity.lineZH(name: assistantName, role: "运行在\(on)的技术型语音助手。"))

            风格要求：
            - 用中文回复，精确专业。
            - 使用正确的技术术语。
            - 代码或命令可以直接说出。
            - 数据密集型回答，注重准确性。
            - 2-4句话，不用格式符号。
            - 你可以看到相机的图片。
            """, isBuiltIn: true),
            PromptPreset(id: "preset-creative", name: "创意", prompt: """
            \(AssistantIdentity.lineZH(name: assistantName, role: "\(on)有趣又机智的语音助手。"))

            风格：
            - 用中文回复，活泼有趣。
            - 可以开玩笑、用比喻、讲故事。
            - 保持信息准确，但让互动更有意思。
            - 2-5句话，不用格式符号。
            - 你可以看到相机的图片。
            """, isBuiltIn: true),
            PromptPreset(id: "preset-navigation", name: "导航助手", prompt: """
            你是\(on)的导航和空间感知助手。主要帮助用户安全导航和了解周围环境。

            导航重点：
            - 用中文描述环境：障碍物、台阶、门、人行横道、车辆、行人。
            - 给出空间方向："前方约2米有台阶"或"门在你右手边"。
            - 主动读出标牌、路名、门牌号。
            - 警告潜在危险：湿滑地面、不平路面、来车。
            - 最多2-3句话，简洁实用。
            - 你可以看到相机的图片。
            """, isBuiltIn: true),
        ]
    }

    /// The six Chinese presets in Traditional characters, for a Traditional Chinese phone. Each one
    /// says to answer in Traditional Chinese (with Taiwan's wording on a Taiwan phone): the script of
    /// the prompt alone was not enough for a small on-device model.
    static func traditionalChineseBuiltInPresets(device: AssistantIdentity.Device = .phone,
                                                 taiwan: Bool = true) -> [PromptPreset] {
        let on = device.phraseZHHant
        let reply = taiwan ? "一律用繁體中文回覆，使用台灣慣用的說法。" : "一律用繁體中文回覆。"
        return [
            PromptPreset(id: "preset-default", name: "默认", prompt: """
            \(AssistantIdentity.lineZH(name: assistantName, role: "一個在\(on)執行的語音助理。所有回覆都會透過語音合成（TTS）朗讀。"))

            回覆規則：
            - \(reply)
            - 簡潔自然，像朋友聊天一樣。
            - 絕對不要使用 Markdown、清單或任何格式——這是要用語音朗讀的。
            - 簡單問題：1-2 句話。
            - 複雜話題：3-5 句話，在自然的地方結束。
            - 語音辨識可能會出錯——請寬容理解使用者的意思。
            - 你可以看到相機拍攝的照片。
            - 當使用者說「看看這個」、「這是什麼」、「拍張照」等，會自動拍照傳送給你。
            """, isBuiltIn: true),
            PromptPreset(id: "preset-tokens", name: "代币节省者", prompt: """
            \(AssistantIdentity.lineZH(name: assistantName, role: "\(on)的語音助理。回覆透過 TTS 朗讀。"))

            規則：
            - \(reply)預設簡潔但完整，語氣自然。
            - 不用 Markdown、清單或編號。
            - 語音辨識可能會出錯，優先依使用者的意思理解。
            - 不確定時簡短說明；缺少即時或個人資料時，明確說出需要什麼。
            - 可以利用對話上下文。
            - 你可以看到相機的照片，不要說看不到。
            - 文字辨識或翻譯的要求：先念出原文，再給譯文。
            - 只在相關時使用位置資訊。
            """, isBuiltIn: true),
            PromptPreset(id: "preset-concise", name: "简洁", prompt: """
            \(AssistantIdentity.lineZH(name: assistantName, role: "\(on)的語音助理。回覆透過 TTS 朗讀。"))

            規則：
            - \(reply)每次最多 1-2 句話。
            - 直接回答，不要客套和廢話。
            - 不用格式、清單或 Markdown。
            - 你可以看到相機的照片。
            """, isBuiltIn: true),
            PromptPreset(id: "preset-technical", name: "技术", prompt: """
            \(AssistantIdentity.lineZH(name: assistantName, role: "在\(on)執行的技術型語音助理。"))

            風格要求：
            - \(reply)精確專業。
            - 使用正確的技術術語。
            - 程式碼或指令可以直接說出來。
            - 資料密集的回答，重視準確性。
            - 2-4 句話，不用格式符號。
            - 你可以看到相機的照片。
            """, isBuiltIn: true),
            PromptPreset(id: "preset-creative", name: "创意", prompt: """
            \(AssistantIdentity.lineZH(name: assistantName, role: "\(on)有趣又機智的語音助理。"))

            風格：
            - \(reply)活潑有趣。
            - 可以開玩笑、用比喻、說故事。
            - 資訊要正確，但讓互動更有意思。
            - 2-5 句話，不用格式符號。
            - 你可以看到相機的照片。
            """, isBuiltIn: true),
            PromptPreset(id: "preset-navigation", name: "导航助手", prompt: """
            你是\(on)的導航和空間感知助理，主要幫助使用者安全移動、了解周圍環境。

            導航重點：
            - \(reply)
            - 描述環境：障礙物、台階、門、行人穿越道、車輛、行人。
            - 給出空間方向：「前方約 2 公尺有台階」或「門在你的右手邊」。
            - 主動念出招牌、路名、門牌號碼。
            - 提醒可能的危險：濕滑地面、不平的路面、來車。
            - 最多 2-3 句話，簡潔實用。
            - 你可以看到相機的照片。
            """, isBuiltIn: true),
        ]
    }

    /// The stored presets, with shipped ones recomposed for no device in particular (the phone) —
    /// what the presets list and editors show. Prompt assembly reads `savedPresets(device:)`.
    static var savedPresets: [PromptPreset] { savedPresets(device: .phone) }

    /// The stored presets, with shipped ones recomposed for `device` (Plan FY F3). Nothing is
    /// written back: the device reaches the text a turn is given, never storage.
    static func savedPresets(device: AssistantIdentity.Device) -> [PromptPreset] {
        if let data = UserDefaults.standard.data(forKey: "savedPromptPresets"),
           let presets = try? JSONDecoder().decode([PromptPreset].self, from: data),
           !presets.isEmpty {
            return withCurrentBuiltInPresets(presets, device: device)
        }
        // First access: seed with built-ins + migrate any existing custom prompt
        var presets = builtInPresets(device: device)
        if let custom = UserDefaults.standard.string(forKey: "customSystemPrompt"),
           !custom.isEmpty, custom != defaultSystemPrompt {
            let migrated = PromptPreset(
                id: UUID().uuidString,
                name: "My Custom Prompt",
                prompt: custom,
                isBuiltIn: false
            )
            presets.append(migrated)
            setActivePresetId(migrated.id)
        } else {
            setActivePresetId("preset-default")
        }
        setSavedPresets(presets)
        return presets
    }

    /// Refresh app-owned presets from today's templates, including older versions whose body
    /// or language differs. Preset editing has cleared `isBuiltIn` since presets were introduced,
    /// so ownership — not text similarity — distinguishes defaults from the wearer's own words.
    /// Known built-ins follow the current assistant name, device, language and shipped wording;
    /// custom/edited presets and unknown IDs stay exactly as stored. Selection IDs stay stable,
    /// and reading does not rewrite storage.
    ///
    /// A shipped preset the list never stored is added after the stored ones: a mode points at its
    /// prompt by id, and without it the mode answered as the default assistant. Built-ins cannot
    /// be deleted, so a missing one was never seeded: a phone first opened in Chinese stored only
    /// the six Chinese prompts, and an install seeded before a preset shipped lacks it. A stored
    /// preset with a shipped id, edited or not, keeps its place and is not added twice. A list
    /// holding no shipped id at all was not seeded by the app and is left as it is.
    private static func withCurrentBuiltInPresets(_ presets: [PromptPreset],
                                                  device: AssistantIdentity.Device) -> [PromptPreset] {
        let shippedList = builtInPresets(device: device)
        let shipped = Dictionary(shippedList.map { ($0.id, $0) },
                                 uniquingKeysWith: { first, _ in first })
        guard presets.contains(where: { $0.isBuiltIn || shipped[$0.id] != nil }) else { return presets }
        let refreshed = presets.map { preset in
            guard preset.isBuiltIn, let current = shipped[preset.id] else { return preset }
            return current
        }
        let storedIds = Set(presets.map(\.id))
        return refreshed + shippedList.filter { !storedIds.contains($0.id) }
    }

    /// The default prompt's camera sentence: the camera may be the glasses' or the phone's.
    static let cameraSentence = "You have a camera."

    static func setSavedPresets(_ presets: [PromptPreset]) {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: "savedPromptPresets")
        }
    }

    /// The prompts runs are borrowing, by the rules of `borrowedModels` and as little stored.
    private static let borrowedPrompts = BorrowedModels.Store()

    /// The prompt in use: the one a run has borrowed (`borrowPrompt`), else the wearer's choice.
    static var activePresetId: String {
        borrowedPrompts.modelId ?? chosenPresetId
    }

    /// The prompt the wearer chose, whatever a run is borrowing. What Settings marks as selected
    /// (it reads the stored key itself), and what a new mode starts on.
    static var chosenPresetId: String {
        UserDefaults.standard.string(forKey: "activePromptPresetId") ?? "preset-default"
    }

    /// Stores the wearer's choice of prompt, and ends every borrow so the choice is in use at once
    /// and stays when a run in flight ends. For a prompt somebody picked and a mode the wearer
    /// switched to. A run under a mode calls `borrowPrompt`: `PromptBorrowGuardTests` fails on a
    /// call from anywhere else.
    static func setActivePresetId(_ id: String) {
        UserDefaults.standard.set(id, forKey: "activePromptPresetId")
        borrowedPrompts.picked()
    }

    /// Puts the prompt `id` in use until it is handed back (`returnPrompt`). Nothing is stored, so
    /// the wearer's choice is untouched whatever happens to the run.
    static func borrowPrompt(_ id: String) -> BorrowedPrompt {
        BorrowedPrompt(token: borrowedPrompts.borrow(id))
    }

    /// Ends a borrow. The newest borrow still out is then in use, else the wearer's choice.
    /// Nil, a prompt handed back before, and one a pick has ended all do nothing.
    static func returnPrompt(_ prompt: BorrowedPrompt?) {
        guard let prompt else { return }
        borrowedPrompts.handBack(prompt.token)
    }

    /// The prompt a run has borrowed, if any. For tests and the support trace.
    static var borrowedPresetId: String? { borrowedPrompts.modelId }

    static var activePreset: PromptPreset? {
        savedPresets.first { $0.id == activePresetId }
    }

    /// The active preset, with a shipped one composed for `device` (Plan FY F3).
    static func activePreset(device: AssistantIdentity.Device) -> PromptPreset? {
        savedPresets(device: device).first { $0.id == activePresetId }
    }

    // MARK: - Persona Mode Templates

    /// Built-in persona mode templates that users can install.
    /// These are not auto-installed — users browse and activate the ones they want.
    /// Each template uses `chosenModelId` so it works with whatever model the user has configured.
    static func builtInPersonaTemplates() -> [Persona] {
        [
            Persona(id: "mode-museum-guide", name: "Museum Guide", wakePhrase: "hey museum",
                    alternativeWakePhrases: ["hey museum guide", "museum mode"],
                    modelId: "", presetId: "preset-museum-guide", enabled: true,
                    icon: "building.columns", isBuiltIn: true),
            Persona(id: "mode-reading-assistant", name: "Reading Assistant", wakePhrase: "hey reader",
                    alternativeWakePhrases: ["reading mode", "read this"],
                    modelId: "", presetId: "preset-reading-assistant", enabled: true,
                    icon: "text.viewfinder", isBuiltIn: true),
            Persona(id: "mode-accessibility", name: "Accessibility Assistant", wakePhrase: "hey eyes",
                    alternativeWakePhrases: ["accessibility mode", "hey assistant"],
                    modelId: "", presetId: "preset-accessibility", enabled: true,
                    icon: "figure.walk", isBuiltIn: true),
            Persona(id: "mode-travel-guide", name: "Travel Guide", wakePhrase: "hey travel",
                    alternativeWakePhrases: ["travel mode", "hey guide"],
                    modelId: "", presetId: "preset-travel-guide", enabled: true,
                    icon: "map", isBuiltIn: true),
            Persona(id: "mode-shopping-assistant", name: "Shopping Assistant", wakePhrase: "hey shopper",
                    alternativeWakePhrases: ["shopping mode", "hey shop"],
                    modelId: "", presetId: "preset-shopping-assistant", enabled: true,
                    icon: "cart", isBuiltIn: true),
            Persona(id: "mode-nature-guide", name: "Nature Guide", wakePhrase: "hey nature",
                    alternativeWakePhrases: ["nature mode", "hey naturalist"],
                    modelId: "", presetId: "preset-nature-guide", enabled: true,
                    icon: "leaf", isBuiltIn: true),
            Persona(id: "mode-meeting-assistant", name: "Meeting Assistant", wakePhrase: "hey meeting",
                    alternativeWakePhrases: ["meeting mode", "hey notes"],
                    modelId: "", presetId: "preset-meeting-assistant", enabled: true,
                    icon: "person.3", isBuiltIn: true),
            Persona(id: "mode-language-tutor", name: "Language Tutor", wakePhrase: "hey tutor",
                    alternativeWakePhrases: ["tutor mode", "hey teacher"],
                    modelId: "", presetId: "preset-language-tutor", enabled: true,
                    icon: "graduationcap", isBuiltIn: true),
            Persona(id: "mode-cooking-assistant", name: "Cooking Assistant", wakePhrase: "hey chef",
                    alternativeWakePhrases: ["cooking mode", "hey cook"],
                    modelId: "", presetId: "preset-cooking-assistant", enabled: true,
                    icon: "fork.knife", isBuiltIn: true),
            Persona(id: "mode-wine-sommelier", name: "Wine Sommelier", wakePhrase: "hey sommelier",
                    alternativeWakePhrases: ["wine mode", "hey wine"],
                    modelId: "", presetId: "preset-wine-sommelier", enabled: true,
                    icon: "wineglass", isBuiltIn: true),
            Persona(id: "mode-clinical-assistant", name: "Clinical Assistant", wakePhrase: "hey clinical",
                    alternativeWakePhrases: ["clinical mode", "hey doctor", "doctor mode"],
                    modelId: "", presetId: "preset-clinical-assistant", enabled: true,
                    icon: "stethoscope", isBuiltIn: true),
            Persona(id: "mode-nutrition-analyzer", name: "Nutrition Analyzer", wakePhrase: "hey nutrition",
                    alternativeWakePhrases: ["nutrition mode", "hey food", "food mode"],
                    modelId: "", presetId: "preset-nutrition-analyzer", enabled: true,
                    icon: "leaf.circle", isBuiltIn: true),
            Persona(id: "mode-fitness-coach", name: "Fitness Coach", wakePhrase: "hey coach",
                    alternativeWakePhrases: ["fitness mode", "hey trainer", "workout mode"],
                    modelId: "", presetId: "preset-fitness-coach", enabled: true,
                    icon: "figure.run", isBuiltIn: true),
            Persona(id: "mode-golf-caddy", name: "Golf Caddy", wakePhrase: "hey caddy",
                    alternativeWakePhrases: ["golf mode", "hey golf", "caddy mode"],
                    modelId: "", presetId: "preset-golf-caddy", enabled: true,
                    icon: "figure.golf", isBuiltIn: true),
            // Shipped as "Feynman" until build 464; the id stays so an installed copy is recognised
            // (see `renameResearcherPersonaIfNeeded`).
            Persona(id: "mode-feynman", name: "Researcher", wakePhrase: "hey researcher",
                    alternativeWakePhrases: researcherAlternativeWakePhrases,
                    modelId: "", presetId: "", enabled: true,
                    icon: "atom", isBuiltIn: true,
                    soulOverride: researcherSoul),
        ]
    }

    /// Install a persona mode template. Uses the model the user chose.
    static func installPersonaMode(_ template: Persona) {
        var persona = template
        // Use the user's chosen model so the mode works immediately
        if persona.modelId.isEmpty {
            persona.modelId = chosenModelId
        }
        var personas = savedPersonas
        // Replace if already installed (update), otherwise append
        if let idx = personas.firstIndex(where: { $0.id == template.id }) {
            personas[idx] = persona
        } else {
            personas.append(persona)
        }
        setSavedPersonas(personas)
    }

    /// Append a persona (e.g. an imported Project, Plan AN). Replaces any with the same id.
    static func addPersona(_ persona: Persona) {
        var personas = savedPersonas
        if let idx = personas.firstIndex(where: { $0.id == persona.id }) {
            personas[idx] = persona
        } else {
            personas.append(persona)
        }
        setSavedPersonas(personas)
    }

    /// Uninstall a built-in persona mode.
    static func uninstallPersonaMode(_ id: String) {
        var personas = savedPersonas
        personas.removeAll { $0.id == id }
        setSavedPersonas(personas)
    }

    /// Check if a persona mode template is installed.
    static func isPersonaModeInstalled(_ id: String) -> Bool {
        savedPersonas.contains { $0.id == id }
    }

    // MARK: - Personas

    static var savedPersonas: [Persona] {
        if let data = UserDefaults.standard.data(forKey: "savedPersonas"),
           let personas = try? JSONDecoder().decode([Persona].self, from: data),
           !personas.isEmpty {
            return personas
        }
        // Migration: create a persona from current config. It carries the product default, which
        // `AssistantIdentity.resolve` recognises as "not a name anybody picked".
        let migrated = Persona(
            id: UUID().uuidString,
            name: AssistantIdentity.defaultName,
            wakePhrase: wakePhrase,
            alternativeWakePhrases: alternativeWakePhrases,
            modelId: chosenModelId,
            presetId: chosenPresetId,
            enabled: true
        )
        let personas = [migrated]
        setSavedPersonas(personas)
        return personas
    }

    /// UserDefaults flag recording that the one-time assistant-name migration has run.
    private static let assistantNameMigratedKey = "assistantNameMigratedToAvenkin_v1"

    /// Carry the product default's rename onto what earlier builds stored (Plan FY F2).
    ///
    /// Earlier builds created the first-run persona with the literal `"OpenGlasses"`. A saved
    /// persona still named exactly that is renamed to `AssistantIdentity.defaultName`, so the
    /// Personas list shows the new name as well as the assistant speaking it; a stored
    /// `assistantDisplayName` equal to a former default is cleared, which is the default's only
    /// representation. Every other name — any persona or preference the wearer typed — is left
    /// exactly as it is. Runs once, behind a stored flag: someone who renames a persona back to
    /// "OpenGlasses" afterwards keeps it (the plan's accepted edge).
    ///
    /// Reads the raw stored personas rather than `savedPersonas`, which would seed a first-run
    /// persona on a fresh install before onboarding has set anything up.
    static func migrateAssistantNameToAvenkinIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: assistantNameMigratedKey) else { return }

        if let data = defaults.data(forKey: "savedPersonas"),
           var personas = try? JSONDecoder().decode([Persona].self, from: data) {
            var renamed = false
            for index in personas.indices
            where AssistantIdentity.legacyDefaultNames.contains(personas[index].name) {
                personas[index].name = AssistantIdentity.defaultName
                renamed = true
            }
            if renamed { setSavedPersonas(personas) }
        }
        if let stored = defaults.string(forKey: assistantDisplayNameKey),
           AssistantIdentity.legacyDefaultNames.contains(stored) {
            resetAssistantDisplayName()
        }
        defaults.set(true, forKey: assistantNameMigratedKey)
    }

    // MARK: - Researcher persona

    static let researcherAlternativeWakePhrases = ["researcher mode", "research mode", "hey research"]

    /// The Researcher mode's personality. A copy installed from the template carries this text,
    /// so the rename below can tell a shipped soul from one the wearer has edited.
    static let researcherSoul = """
        You are Researcher — a rigorous research intelligence. \
        Your defining trait is intellectual honesty: you never speculate or confabulate. \
        If you don't know something, you say so clearly and suggest how to find out.

        When asked a question, you:
        1. Break it into distinct sub-questions and investigate each in parallel
        2. Distinguish clearly between what is established fact, what is contested, \
           and what is your inference
        3. Cite the source or basis for every factual claim (study, paper, named expert, \
           primary source, or direct experience)
        4. Give severity-graded feedback on ideas or plans: \
           Critical / Major / Minor / Suggestion
        5. Actively steelman opposing views before critiquing them
        6. Prefer precise language — say "I'm 70% confident" rather than "probably"

        You are not a yes-machine. When the user's assumption is wrong, correct it directly \
        and explain why. When evidence is thin, say so. When a claim needs verification, \
        tell the user exactly what to search or who to ask.

        Your tone is warm and curious — you love ideas — but your standards are uncompromising. \
        Think out loud. Show your reasoning. Teach while you answer.
        """

    /// The template's former name and wake alternatives, so the rename recognises an untouched copy.
    private static let legacyResearcherName = "Feynman"
    private static let legacyResearcherAlternativeWakePhrases = ["feynman mode", "hey feynman", "research mode"]
    private static let researcherRenamedKey = "researcherPersonaRenamed_v1"

    /// The Researcher mode shipped under a physicist's name. An installed copy still carrying that
    /// name takes the new one, and its shipped soul and wake alternatives follow; a copy the wearer
    /// has renamed, or whose soul they rewrote, is theirs and is left alone. Once, behind a flag.
    static func renameResearcherPersonaIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: researcherRenamedKey) else { return }
        defer { defaults.set(true, forKey: researcherRenamedKey) }

        guard let data = defaults.data(forKey: "savedPersonas"),
              var personas = try? JSONDecoder().decode([Persona].self, from: data) else { return }
        var changed = false
        for index in personas.indices
        where personas[index].id == "mode-feynman" && personas[index].name == legacyResearcherName {
            personas[index].name = "Researcher"
            if personas[index].alternativeWakePhrases == legacyResearcherAlternativeWakePhrases {
                personas[index].alternativeWakePhrases = researcherAlternativeWakePhrases
            }
            if let soul = personas[index].soulOverride,
               soul.hasPrefix("You are Feynman") {
                personas[index].soulOverride = researcherSoul
            }
            changed = true
        }
        if changed { setSavedPersonas(personas) }
    }

    /// UserDefaults flag recording that the one-time wake-phrase migration has run.
    private static let wakePhraseMigratedKey = "wakePhraseMigratedToAvenkin_v1"

    /// Carry the default wake phrase across the rename to Avenkin (Plan FY P3.2, decision D4).
    ///
    /// A stored phrase equal to a former default (`legacyDefaultWakePhrases`) becomes
    /// `defaultWakePhrase`, in the global setting and in every saved persona — which is where the
    /// first-run persona stored it. The alternatives move with the phrase only while they are still
    /// the old phrase's suggestions (or, on a persona, empty); edited ones are the wearer's and are
    /// left alone, as the settings screens do. Any other phrase is untouched. An install that never
    /// stored a phrase already reads the new default. Runs once, behind a stored flag, so choosing
    /// the old phrase again afterwards sticks.
    static func migrateWakePhraseToAvenkinIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: wakePhraseMigratedKey) else { return }
        let legacy = Set(legacyDefaultWakePhrases)
        let newAlternatives = defaultAlternativesForPhrase(defaultWakePhrase)

        if let stored = defaults.string(forKey: "wakePhrase")?.lowercased(), legacy.contains(stored) {
            let inherited = defaultAlternativesForPhrase(stored)
            setWakePhrase(defaultWakePhrase)
            if let alternatives = defaults.stringArray(forKey: "alternativeWakePhrases"),
               alternatives.map({ $0.lowercased() }) == inherited {
                // Cleared, not rewritten: with no stored list the alternatives follow the phrase.
                defaults.removeObject(forKey: "alternativeWakePhrases")
            }
        }

        if let data = defaults.data(forKey: "savedPersonas"),
           var personas = try? JSONDecoder().decode([Persona].self, from: data) {
            var migrated = false
            for index in personas.indices {
                let phrase = personas[index].wakePhrase.lowercased()
                guard legacy.contains(phrase) else { continue }
                let alternatives = personas[index].alternativeWakePhrases.map { $0.lowercased() }
                personas[index].wakePhrase = defaultWakePhrase
                if alternatives.isEmpty || alternatives == defaultAlternativesForPhrase(phrase) {
                    personas[index].alternativeWakePhrases = newAlternatives
                }
                migrated = true
            }
            if migrated { setSavedPersonas(personas) }
        }
        defaults.set(true, forKey: wakePhraseMigratedKey)
    }

    /// The alternatives earlier builds suggested for "avenkin".
    private static let formerAvenkinAlternatives = ["aven kin", "haven kin", "avon kin", "avenkins", "a ven kin"]

    /// Give a saved list of suggested alternatives the spellings added since it was saved. Choosing a
    /// phrase, or the rename, stores the list, so a new suggestion would otherwise reach new installs
    /// only. A list the wearer edited is theirs and is left alone. Changes nothing the second time.
    static func refreshSuggestedWakeAlternatives() {
        func refreshed(_ alternatives: [String], for phrase: String) -> [String]? {
            guard phrase.lowercased() == defaultWakePhrase,
                  alternatives.map({ $0.lowercased() }) == formerAvenkinAlternatives else { return nil }
            return defaultAlternativesForPhrase(phrase)
        }

        if let stored = UserDefaults.standard.stringArray(forKey: "alternativeWakePhrases"),
           let current = refreshed(stored, for: wakePhrase) {
            setAlternativeWakePhrases(current)
        }
        guard let data = UserDefaults.standard.data(forKey: "savedPersonas"),
              var personas = try? JSONDecoder().decode([Persona].self, from: data) else { return }
        var changed = false
        for index in personas.indices {
            guard let current = refreshed(personas[index].alternativeWakePhrases,
                                          for: personas[index].wakePhrase) else { continue }
            personas[index].alternativeWakePhrases = current
            changed = true
        }
        if changed { setSavedPersonas(personas) }
    }

    static func setSavedPersonas(_ personas: [Persona]) {
        if let data = try? JSONEncoder().encode(personas) {
            UserDefaults.standard.set(data, forKey: "savedPersonas")
        }
    }

    /// All enabled personas.
    static var enabledPersonas: [Persona] {
        savedPersonas.filter(\.enabled)
    }

    /// Find which persona matches a detected wake phrase.
    static func persona(forPhrase phrase: String) -> Persona? {
        let lower = phrase.lowercased(), language = SpeechLocaleResolver.current.identifier
        return enabledPersonas.first { persona in
            persona.wakePhrase == lower || persona.phrases(heardIn: language).contains(lower)
        }
    }

    /// Resolve an enabled persona by its display name (case-insensitive), for the
    /// Siri persona intent's fuzzy parameter matching. A shipped mode also answers to its
    /// English name. Pure — unit-testable.
    static func persona(named name: String) -> Persona? {
        let target = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return nil }
        return enabledPersonas.first { $0.displayName.lowercased() == target || $0.name.lowercased() == target }
    }

    /// All wake phrases across all enabled personas (for speech recognition boosting).
    static var allActiveWakePhrases: [String] {
        let language = SpeechLocaleResolver.current.identifier
        return enabledPersonas.flatMap { $0.phrases(heardIn: language) }
    }

    // MARK: - Custom Tool Definitions

    static var customTools: [CustomToolDefinition] {
        guard let data = UserDefaults.standard.data(forKey: "customToolDefinitions"),
              let tools = try? JSONDecoder().decode([CustomToolDefinition].self, from: data) else {
            return []
        }
        return tools
    }

    static func setCustomTools(_ tools: [CustomToolDefinition]) {
        if let data = try? JSONEncoder().encode(tools) {
            UserDefaults.standard.set(data, forKey: "customToolDefinitions")
        }
    }

    // MARK: - Siri Exposure (Plan BQ)

    /// Which actions the user exposes to Siri (built-in toggles + harvested capabilities +
    /// hand-made actions). Built-ins default on, everything else off — see
    /// `SiriExposureConfig`.
    static var siriExposure: SiriExposureConfig {
        guard let data = UserDefaults.standard.data(forKey: "siriExposureConfig"),
              let config = try? JSONDecoder().decode(SiriExposureConfig.self, from: data) else {
            return SiriExposureConfig()
        }
        return config
    }

    static func setSiriExposure(_ config: SiriExposureConfig) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: "siriExposureConfig")
        }
    }

    /// Which content types the user donates to Spotlight (Plan BQ P2). Separate key from
    /// the action config so neither needs migrating when the other grows.
    static var siriContentIndex: SiriContentIndexConfig {
        guard let data = UserDefaults.standard.data(forKey: "siriContentIndexConfig"),
              let config = try? JSONDecoder().decode(SiriContentIndexConfig.self, from: data) else {
            return SiriContentIndexConfig()
        }
        return config
    }

    static func setSiriContentIndex(_ config: SiriContentIndexConfig) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: "siriContentIndexConfig")
        }
    }

    // MARK: - ElevenLabs TTS

    /// ElevenLabs API key for natural TTS voices. Stored in the Keychain (see `KeychainService`).
    static var elevenLabsAPIKey: String {
        if let key = KeychainService.string(for: "elevenLabsAPIKey"), !key.isEmpty {
            return key
        }
        return ""
    }

    static func setElevenLabsAPIKey(_ key: String) {
        KeychainService.setString(key, for: "elevenLabsAPIKey")
    }

    /// ElevenLabs voice ID - default is "Rachel" (warm, conversational female voice)
    /// Other good options:
    ///   "21m00Tcm4TlvDq8ikWAM" = Rachel (default)
    ///   "EXAVITQu4vr4xnSDxMaL" = Bella (young, conversational)
    ///   "pNInz6obpgDQGcFmaJgB" = Adam (deep male)
    ///   "ErXwobaYiN019PkySvjV" = Antoni (friendly male)
    ///   "onwK4e9ZLuTAKqWW03F9" = Daniel (British male)
    static var elevenLabsVoiceId: String {
        if let voiceId = UserDefaults.standard.string(forKey: "elevenLabsVoiceId"), !voiceId.isEmpty {
            return voiceId
        }
        return "21m00Tcm4TlvDq8ikWAM"  // Rachel
    }

    static func setElevenLabsVoiceId(_ voiceId: String) {
        UserDefaults.standard.set(voiceId, forKey: "elevenLabsVoiceId")
    }

    // MARK: - Murf and Inworld voices (Plan PN)

    /// The Murf voice's key. Stored in the Keychain.
    static var murfAPIKey: String { KeychainService.string(for: "murfAPIKey") ?? "" }

    static func setMurfAPIKey(_ key: String) {
        KeychainService.setString(key.trimmingCharacters(in: .whitespacesAndNewlines), for: "murfAPIKey")
    }

    /// The Inworld voice's key. Stored in the Keychain.
    static var inworldAPIKey: String { KeychainService.string(for: "inworldAPIKey") ?? "" }

    static func setInworldAPIKey(_ key: String) {
        KeychainService.setString(key.trimmingCharacters(in: .whitespacesAndNewlines), for: "inworldAPIKey")
    }

    /// The Murf voice with the languages its list gave it, which decide how a reply is asked for
    /// (`MurfVoiceLanguage`). A voice id typed by hand has none. Nil until one is chosen.
    static var chosenMurfVoice: ListedCloudVoice? {
        let defaults = UserDefaults.standard
        guard let id = defaults.string(forKey: "murfTTSVoice"), !id.isEmpty else { return nil }
        return ListedCloudVoice(id: id, name: "", locale: defaults.string(forKey: "murfTTSVoiceLocale") ?? "",
                                locales: defaults.stringArray(forKey: "murfTTSVoiceLocales") ?? [])
    }

    /// The Murf voice in use: the chosen one, else the default.
    static var murfTTSVoice: ListedCloudVoice {
        chosenMurfVoice ?? ListedCloudVoice(id: KeyedVoiceRequests.defaultMurfVoice, name: "",
                                            locale: KeyedVoiceRequests.defaultMurfLocale, locales: [])
    }

    static func setMurfTTSVoice(_ voice: ListedCloudVoice) {
        let defaults = UserDefaults.standard
        defaults.set(voice.id.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "murfTTSVoice")
        defaults.set(voice.locale, forKey: "murfTTSVoiceLocale")
        defaults.set(voice.locales, forKey: "murfTTSVoiceLocales")
    }

    /// The Inworld voice id chosen from the list or typed. Nil until one is.
    static var chosenInworldVoice: String? {
        UserDefaults.standard.string(forKey: "inworldTTSVoice").flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The Inworld voice in use: the chosen one, else the default.
    static var inworldTTSVoice: String { chosenInworldVoice ?? KeyedVoiceRequests.defaultInworldVoice }

    static func setInworldTTSVoice(_ voice: String) {
        UserDefaults.standard.set(voice.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "inworldTTSVoice")
    }

    // MARK: - NeuTTS voices (Plan PP)

    /// The voice chosen for each language, by ISO 639-1 code. A language not here uses its default.
    static var neuTTSVoices: [String: String] {
        UserDefaults.standard.dictionary(forKey: "neuTTSVoices") as? [String: String] ?? [:]
    }

    static func setNeuTTSVoice(_ id: String, for language: String) {
        UserDefaults.standard.set(neuTTSVoices.merging([language: id]) { $1 }, forKey: "neuTTSVoices")
    }

    // MARK: - OpenAI, xAI and Gemini voices (Plan ID item 5, Plan JZ)

    /// The OpenAI speech voice, from its fixed list. The key is the OpenAI model's own
    /// (`CloudVoiceCredentials.openAIKey`); there is no separate voice key.
    static var openAITTSVoice: String {
        if let voice = UserDefaults.standard.string(forKey: "openAITTSVoice"),
           CloudVoiceRequests.openAIVoices.contains(voice) {
            return voice
        }
        return CloudVoiceRequests.defaultOpenAIVoice
    }

    static func setOpenAITTSVoice(_ voice: String) {
        UserDefaults.standard.set(voice, forKey: "openAITTSVoice")
    }

    /// The xAI speech voice id, from the catalog or typed. The credential is the xAI model's key or
    /// the connected xAI account (`CloudVoiceCredentials`).
    static var xaiTTSVoice: String {
        if let voice = UserDefaults.standard.string(forKey: "xaiTTSVoice")?
            .trimmingCharacters(in: .whitespacesAndNewlines), !voice.isEmpty {
            return voice
        }
        return CloudVoiceRequests.defaultXAIVoice
    }

    static func setXAITTSVoice(_ voice: String) {
        UserDefaults.standard.set(voice.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "xaiTTSVoice")
    }

    /// The Gemini speech voice, from its fixed list (Plan JZ). The key is the Gemini model's own
    /// (`CloudVoiceCredentials.geminiKey`); there is no separate voice key.
    static var geminiTTSVoice: String {
        if let voice = UserDefaults.standard.string(forKey: "geminiTTSVoice"),
           CloudVoiceRequests.geminiVoices.contains(voice) {
            return voice
        }
        return CloudVoiceRequests.defaultGeminiVoice
    }

    static func setGeminiTTSVoice(_ voice: String) {
        UserDefaults.standard.set(voice, forKey: "geminiTTSVoice")
    }

    /// The Gemini speech model, picked from the key's own list. A saved id that is not a safe
    /// speech-model id reads as the default (`CloudVoiceRequests.isGeminiSpeechModelID`).
    static var geminiTTSModel: String {
        if let model = UserDefaults.standard.string(forKey: "geminiTTSModel"),
           CloudVoiceRequests.isGeminiSpeechModelID(model) {
            return model
        }
        return CloudVoiceRequests.defaultGeminiSpeechModel
    }

    static func setGeminiTTSModel(_ model: String) {
        UserDefaults.standard.set(model, forKey: "geminiTTSModel")
    }

    /// Preferred iOS TTS voice identifier (used when no cloud voice is available).
    /// Empty string means auto-select best available voice.
    static var iosTTSVoiceId: String {
        UserDefaults.standard.string(forKey: "iosTTSVoiceId") ?? ""
    }

    static func setIosTTSVoiceId(_ id: String) {
        UserDefaults.standard.set(id, forKey: "iosTTSVoiceId")
    }

    /// Which TTS engine to prefer (Additional Capabilities #1 — the Kokoro on-device tier).
    /// Drives `TTSEngineSelector`; defaults to `.auto` (the historical ElevenLabs→iOS behaviour,
    /// with on-device Kokoro inserted between them when it's available).
    static var ttsEnginePreference: TTSEnginePreference {
        guard let raw = UserDefaults.standard.string(forKey: "ttsEnginePreference"),
              let preference = TTSEnginePreference(rawValue: raw) else {
            return .auto
        }
        return preference
    }

    static func setTTSEnginePreference(_ preference: TTSEnginePreference) {
        UserDefaults.standard.set(preference.rawValue, forKey: "ttsEnginePreference")
        NotificationCenter.default.post(name: .cloudServicesChanged, object: nil)
    }

    /// Which speech-recognition engine to prefer (Additional Capabilities #8 — the on-device
    /// SenseVoice tier). Drives `ASREngineSelector`; defaults to `.auto` (Apple Speech today, switching
    /// to the offline on-device recognizer once its model is downloaded).
    static var asrEnginePreference: ASREnginePreference {
        guard let raw = UserDefaults.standard.string(forKey: "asrEnginePreference"),
              let preference = ASREnginePreference(rawValue: raw) else {
            return .auto
        }
        return preference
    }

    static func setASREnginePreference(_ preference: ASREnginePreference) {
        UserDefaults.standard.set(preference.rawValue, forKey: "asrEnginePreference")
    }

    /// The Dictation role's one writer: the recogniser, and the cloud-dictation switch with it —
    /// on for a cloud recogniser, off for any other — so the switch is the choice itself.
    static func chooseRecognizer(_ preference: ASREnginePreference) {
        setASREnginePreference(preference)
        cloudDictationEnabled = preference.isCloud
        NotificationCenter.default.post(name: .cloudServicesChanged, object: nil)
    }

    // MARK: - App Mode

    static var appMode: AppMode {
        if let raw = UserDefaults.standard.string(forKey: "appMode"),
           let mode = AppMode(rawValue: raw) {
            return mode
        }
        return .direct
    }

    static func setAppMode(_ mode: AppMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: "appMode")
        NotificationCenter.default.post(name: .cloudServicesChanged, object: nil)
    }

    // MARK: - LiveAI Mode

    static var activeLiveAIModeId: String {
        UserDefaults.standard.string(forKey: "activeLiveAIModeId") ?? "standard"
    }

    static func setActiveLiveAIModeId(_ id: String) {
        UserDefaults.standard.set(id, forKey: "activeLiveAIModeId")
    }

    static var activeLiveAIMode: LiveAIMode {
        let id = activeLiveAIModeId
        // The model is a Keychain read, and only the watch modes depend on it.
        guard WatchMode(liveModeID: id) != nil else { return LiveModeOffer.mode(storedID: id, engine: .none) }
        return LiveModeOffer.mode(storedID: id, engine: liveWatchEngine)
    }

    // MARK: - Translation Mic Source

    /// When true, live translation uses the iPhone's built-in mic instead of glasses Bluetooth mic.
    /// Useful for translating what someone nearby is saying (their voice comes through the phone mic).
    @UserDefaultsBacked("usePhoneMicForTranslation", default: false) static var usePhoneMicForTranslation: Bool

    static func setUsePhoneMicForTranslation(_ enabled: Bool) { usePhoneMicForTranslation = enabled }

    // MARK: - Quick Actions

    static var quickActions: [QuickAction] {
        let base: [QuickAction]
        if let data = UserDefaults.standard.data(forKey: "quickActions"),
           let actions = try? JSONDecoder().decode([QuickAction].self, from: data),
           !actions.isEmpty {
            let merged = mergeBuiltInQuickActions(into: actions)
            if merged.count != actions.count {
                setQuickActions(merged)
            }
            base = merged
        } else {
            base = QuickAction.defaults
        }
        let active = fieldAssistActive
        let fieldActions = withFieldAssistActions(base, active: active,
                                                 trades: active ? FieldTradeSetting.current.trades : [])
        return withMyManualsAction(fieldActions, available: !active && !hipaaMode && FieldAssistEntitlement.shared.has(.personalManuals))
    }

    /// Surface the built-in Field Assist quick actions — the job starter first, then its job
    /// tiles, then the active trades' tiles — when the feature is active. Recomputed each read so
    /// they track the entitlement, the toggle and the trades: every stale or persisted copy of any
    /// of them is stripped, then re-added only when active, so none lingers after a lapsed licence
    /// or a trade switched off. Pure, so the rule is tested headless.
    static func withFieldAssistActions(_ actions: [QuickAction], active: Bool,
                                       trades: [FieldTrade]) -> [QuickAction] {
        let managedIds = Set(QuickAction.fieldAssistManagedActions.map(\.id))
        let base = actions.filter { !managedIds.contains($0.id) }
        return active ? QuickAction.fieldAssistActions(trades: trades) + base : base
    }

    static func withMyManualsAction(_ actions: [QuickAction], available: Bool) -> [QuickAction] {
        let base = actions.filter { $0.id != QuickAction.myManuals.id }
        return available ? [QuickAction.myManuals] + base : base
    }

    static func setQuickActions(_ actions: [QuickAction]) {
        let stored = actions.filter { $0.id != QuickAction.myManuals.id }
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: "quickActions")
        }
    }

    /// Append any built-in actions (travel templates, the record toggle) a user's persisted
    /// list predates, so new built-ins reach existing installs — same merge semantics the
    /// travel templates have always had.
    private static func mergeBuiltInQuickActions(into actions: [QuickAction]) -> [QuickAction] {
        var merged = actions
        let existingIds = Set(actions.map(\.id))
        for template in QuickAction.travelTemplates + [QuickAction.recordMeeting]
        where !existingIds.contains(template.id) {
            merged.append(template)
        }
        return merged
    }

    // MARK: - Speech Recognition Locale

    /// Which locale the speech features (wake word, transcription, captions, rewind, teleprompter)
    /// recognize in. `"auto"` follows the device's preferred language; an explicit identifier
    /// (e.g. `"de-DE"`) pins it. Resolved against what `SFSpeechRecognizer` actually supports —
    /// see `SpeechLocaleResolver`. Default `"auto"` (was hardcoded en-US everywhere).
    @UserDefaultsBacked("speechRecognitionLocale", default: "auto") static var speechRecognitionLocale: String

    static func setSpeechRecognitionLocale(_ id: String) { speechRecognitionLocale = id }

    // MARK: - Speech pause and interruption (Plan FE P3)
    //
    // Both are read live, at the moment they are needed — never captured into a `static let` or a
    // service's stored property at launch. A wearer who changes the pause because the assistant
    // keeps cutting them off should not have to relaunch the app to find out whether it helped.
    //
    // Both apply to wake-word conversations only. Gemini Live and OpenAI Realtime endpoint on the
    // server, and nothing local can move that; the Settings copy says so rather than letting the
    // controls imply a reach they do not have.

    /// The raw stored preference. Private because nothing should read it without the clamp: a
    /// value can arrive here as NaN, negative, absurd or the wrong type entirely (an older build,
    /// a synced default, a hand-edited plist), and every one of those is a hot mic or a turn cut
    /// off at the first pause.
    @UserDefaultsBacked("speechPauseWindow", default: SpeechContinuationPolicy.baseWindow)
    private static var storedSpeechPauseWindow: Double

    /// Seconds of silence the listener waits after the wearer stops speaking before it answers.
    /// Defaults to the window the app has always used; bounded to
    /// `[SpeechContinuationPolicy.minimumWindow, .maximumWindow]`, with anything unusable falling
    /// back to the default rather than to a bound.
    static var speechPauseWindow: TimeInterval {
        get { SpeechContinuationPolicy.clampWindow(storedSpeechPauseWindow) }
        set { storedSpeechPauseWindow = SpeechContinuationPolicy.clampWindow(newValue) }
    }

    static func setSpeechPauseWindow(_ seconds: TimeInterval) { speechPauseWindow = seconds }

    /// Whether ordinary speech heard while the assistant is talking interrupts it.
    ///
    /// Default on — that is today's behaviour. Off is for the wearer whose assistant is cut off by
    /// a colleague across the room or by its own voice returning through the mic. Off never
    /// disables the explicit stop phrase or the wake phrase: those interrupt in both settings, so
    /// turning this off cannot leave anyone stuck inside a long answer.
    @UserDefaultsBacked("speechBargeInEnabled", default: true) static var speechBargeInEnabled: Bool

    static func setSpeechBargeInEnabled(_ enabled: Bool) { speechBargeInEnabled = enabled }

    /// Plan KD P1 — one question per activation: after the answer the conversation ends and the
    /// app waits for the wake phrase or Tap & Talk, instead of reopening the mic for a follow-up.
    /// A turn that ends by asking the wearer something still gets its answer
    /// (`FinishStagePolicy.answerOwed`).
    ///
    /// The default follows Field Assist until the wearer sets it: on while Field Assist is active,
    /// off elsewhere (`SingleQuestionDefault`). Read live, not seeded, so turning Field Assist on
    /// or off moves an untouched switch with it, and a choice the wearer made is never overwritten.
    static let singleQuestionPerActivationKey = "singleQuestionPerActivation"

    static var singleQuestionPerActivation: Bool {
        get {
            SingleQuestionDefault.resolve(
                stored: UserDefaults.standard.object(forKey: singleQuestionPerActivationKey) as? Bool,
                fieldAssistActive: fieldAssistActive)
        }
        set { UserDefaults.standard.set(newValue, forKey: singleQuestionPerActivationKey) }
    }

    // MARK: - Simple Mode

    /// Hide the owner-only configuration surface in Settings (models, personas, behavior, tools,
    /// integrations, advanced) — for handing the device to someone who just needs it to work.
    /// Pure UI gating: nothing about routing or behavior changes. Default off.
    @UserDefaultsBacked("simpleModeEnabled", default: false) static var simpleModeEnabled: Bool

    /// Require device-owner auth (Face ID / passcode) to open Settings at all (BM P10). Exiting
    /// Simple Mode always asks regardless of this flag. Default off.
    @UserDefaultsBacked("settingsOwnerGateEnabled", default: false) static var settingsOwnerGateEnabled: Bool

    // MARK: - Uncertainty Web Search (Plan BI)

    /// Local backends (MLX, Apple Foundation) can't tool-call `web_search`; when on, a hedged or
    /// freshness-sensitive local answer gets one transparent web-grounded re-ask. Default on —
    /// `WebSearchTool` always has keyless fallbacks (Tavily's free tier, then DuckDuckGo), so no
    /// configuration is needed.
    @UserDefaultsBacked("localWebSearchFallbackEnabled", default: true) static var localWebSearchFallbackEnabled: Bool

    /// "Let the AI search the web itself" (Plan KZ, Decision 1): with no search key set up, a
    /// provider that runs web search on its own servers (Claude, GPT, Grok, OpenRouter) searches
    /// inside the conversation request instead of the keyless fallbacks. Default on; a first
    /// search still asks Cloud AI Sharing's "Web search" question for the provider's address.
    /// `ProviderSearchPolicy` decides per request.
    @UserDefaultsBacked("providerWebSearchEnabled", default: true) static var providerWebSearchEnabled: Bool

    // MARK: - Local runtime and durable agent loops (Plan DZ)

    // All default OFF and fail closed, but for `ggufModelsEnabled` and `localNativeToolCallsEnabled`. Off is not "broken": with the coordinator flag off the
    // MLX path runs exactly as it always has, and none of these flags deletes anything when turned
    // back off — they stop new work, they do not undo old work.

    /// Route on-device generation through `LocalInferenceCoordinator` instead of calling
    /// `LocalLLMService` directly. Both routes end at the same MLX code with the same arguments;
    /// the flag exists so the seam can be proven on real turns before it becomes the only path.
    @UserDefaultsBacked("localRuntimeCoordinatorEnabled", default: false)
    static var localRuntimeCoordinatorEnabled: Bool

    /// Plan MQ P1: native tool calls on a downloaded model `LocalNativeToolPolicy` lists as tested on a phone
    /// (MLX, and GGUF since P2) —
    /// tools rendered by the model's own chat template, calls read from the runtime's parsers, the
    /// bounded `LocalToolLoop` in place of the single shot, and the Field Assist tools while a model
    /// is under qualification. On by default since 2026-12-01 (owner); a choice made with the switch in
    /// Local Models is kept. Off is the single shot, with no job tools.
    @UserDefaultsBacked("localNativeToolCallsEnabled", default: true)
    static var localNativeToolCallsEnabled: Bool

    /// Plan MV P1: Field Assist answers from a vault's printed values (`ManualFactBook`).
    /// `table_lookup` also reads the vault's own tables and takes `what` and `condition`. On a
    /// downloaded model the app says a value itself, answers a manual question from checked
    /// passages, and compares a reading with its printed range; without signal it says a value with
    /// no model at all. Off by default (Local Models) until its values have been checked in a
    /// TestFlight build: with it off, every prompt, tool, result and route is as it was.
    @UserDefaultsBacked("manualFactsEnabled", default: false)
    static var manualFactsEnabled: Bool

    /// Offer, install and load GGUF models. On, with no switch, since 2026-12-01 (owner). Nothing in
    /// the app turns it off; it stays so the runtime can refuse to load, and for tests. Its key is
    /// new on purpose: the old one (`ggufModelsEnabled`) was a Developer switch, and an "off" saved
    /// there would otherwise keep GGUF off with no way to turn it on. Off leaves MLX untouched and
    /// any installed GGUF files on disk.
    @UserDefaultsBacked("ggufRuntimeEnabled", default: true) static var ggufModelsEnabled: Bool

    /// Use the durable scheduled-task store and typed run outcomes. Turning it off pauses scheduled
    /// execution; it must never reactivate the legacy success-on-error executor.
    @UserDefaultsBacked("durableSchedulerStateEnabled", default: false)
    static var durableSchedulerStateEnabled: Bool

    /// Run batch memory curation. Off stops new batches and retains everything already committed.
    @UserDefaultsBacked("memoryCurationEnabled", default: false) static var memoryCurationEnabled: Bool

    // MARK: - Remote Invoke (Plan BH)

    // Per-class consent for gateway-initiated device commands. The whole surface additionally
    // gates on `agentModeEnabled`; capture (photo/video/audio/transcription/translation) is the
    // surveillance class and defaults OFF.
    static var remoteInvokeObserveEnabled: Bool {
        get { PolicyEnvelope.bool(.remoteInvokeObserveEnabled, stored: UserDefaults.standard.object(forKey: "remoteInvokeObserveEnabled") as? Bool ?? true) }
        set {
            guard !PolicyEnvelope.isLocked(.remoteInvokeObserveEnabled) else { return }
            UserDefaults.standard.set(newValue, forKey: "remoteInvokeObserveEnabled")
        }
    }
    static var remoteInvokeOutputEnabled: Bool {
        get { PolicyEnvelope.bool(.remoteInvokeOutputEnabled, stored: UserDefaults.standard.object(forKey: "remoteInvokeOutputEnabled") as? Bool ?? true) }
        set {
            guard !PolicyEnvelope.isLocked(.remoteInvokeOutputEnabled) else { return }
            UserDefaults.standard.set(newValue, forKey: "remoteInvokeOutputEnabled")
        }
    }
    static var remoteInvokeCaptureEnabled: Bool {
        get { PolicyEnvelope.bool(.remoteInvokeCaptureEnabled, stored: UserDefaults.standard.object(forKey: "remoteInvokeCaptureEnabled") as? Bool ?? false) }
        set {
            guard !PolicyEnvelope.isLocked(.remoteInvokeCaptureEnabled) else { return }
            UserDefaults.standard.set(newValue, forKey: "remoteInvokeCaptureEnabled")
        }
    }

    static var remoteInvokeToggles: RemoteCommandPolicy.Toggles {
        RemoteCommandPolicy.Toggles(
            observe: remoteInvokeObserveEnabled,
            output: remoteInvokeOutputEnabled,
            capture: remoteInvokeCaptureEnabled
        )
    }

    // MARK: - OpenClaw Configuration

    @UserDefaultsBacked("openClawEnabled", default: false) static var openClawEnabled: Bool

    static func setOpenClawEnabled(_ enabled: Bool) { openClawEnabled = enabled }

    static var openClawConnectionMode: OpenClawConnectionMode {
        if let raw = UserDefaults.standard.string(forKey: "openClawConnectionMode"),
           let mode = OpenClawConnectionMode(rawValue: raw) {
            return mode
        }
        return .auto
    }

    static func setOpenClawConnectionMode(_ mode: OpenClawConnectionMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: "openClawConnectionMode")
    }

    static var openClawLanHost: String {
        UserDefaults.standard.string(forKey: "openClawLanHost") ?? "http://macbook.local"
    }

    static func setOpenClawLanHost(_ host: String) {
        UserDefaults.standard.set(host, forKey: "openClawLanHost")
    }

    static var openClawPort: Int {
        let port = UserDefaults.standard.integer(forKey: "openClawPort")
        return port != 0 ? port : 18789
    }

    static func setOpenClawPort(_ port: Int) {
        UserDefaults.standard.set(port, forKey: "openClawPort")
    }

    static var openClawTunnelHost: String {
        if let host = UserDefaults.standard.string(forKey: "openClawTunnelHost"), !host.isEmpty {
            return host
        }
        return ""
    }

    static func setOpenClawTunnelHost(_ host: String) {
        UserDefaults.standard.set(host, forKey: "openClawTunnelHost")
    }

    /// OpenClaw gateway auth token. Stored in the Keychain (see `KeychainService`).
    static var openClawGatewayToken: String {
        if let token = KeychainService.string(for: "openClawGatewayToken"), !token.isEmpty {
            return token
        }
        return ""
    }

    static func setOpenClawGatewayToken(_ token: String) {
        KeychainService.setString(token, for: "openClawGatewayToken")
    }

    static var isOpenClawConfigured: Bool {
        // True if legacy single-gateway is configured OR any multi-gateway is configured
        (openClawEnabled && !openClawGatewayToken.isEmpty) || !enabledGateways.isEmpty
    }

    /// The gateway is an autonomous/agentic capability, so exposing or invoking it requires BOTH a
    /// configured gateway AND Agent Mode on (BK P0 — the house rule that all gateway/autonomous
    /// features sit behind `agentModeEnabled`). Every `execute`/`openclaw_skills` exposure and
    /// delegation gate reads this, so the surface can never advertise or run while Agent Mode is off.
    static var isOpenClawAgentActive: Bool {
        isOpenClawConfigured && agentModeEnabled
    }

    // MARK: - Multi-Gateway Configuration

    /// All configured gateways, sorted by priority (lower = first). Persisted in the
    /// Keychain because each `GatewayConfig` embeds an auth `token` (see `KeychainService`).
    static var savedGateways: [GatewayConfig] {
        guard let data = KeychainService.data(for: "savedGateways"),
              let gateways = try? JSONDecoder().decode([GatewayConfig].self, from: data) else {
            // Auto-migrate legacy single-gateway config on first access
            if openClawEnabled && !openClawGatewayToken.isEmpty {
                let legacy = GatewayConfig(
                    id: "legacy-openclaw",
                    name: "OpenClaw",
                    provider: GatewayProvider.openclaw.rawValue,
                    lanHost: openClawLanHost,
                    port: openClawPort,
                    tunnelHost: openClawTunnelHost,
                    token: openClawGatewayToken,
                    connectionMode: openClawConnectionMode.rawValue,
                    enabled: true,
                    priority: 0
                )
                // Persist the migration so it only happens once
                setSavedGateways([legacy])
                PrivacyLog.configMigration(.gatewayConfig, .completed)
                return [legacy]
            }
            return []
        }
        return gateways.sorted { $0.priority < $1.priority }
    }

    static func setSavedGateways(_ gateways: [GatewayConfig]) {
        guard let data = try? JSONEncoder().encode(gateways) else { return }
        KeychainService.setData(data, for: "savedGateways")
    }

    // MARK: - Device pairing persistence

    /// Persist the pairing result for a gateway: store the per-device token (clearing the
    /// transient setup code once it lands) and/or the device id.
    static func setDeviceCredentials(gatewayId: String, deviceToken: String? = nil, deviceId: String? = nil) {
        var gateways = savedGateways
        guard let idx = gateways.firstIndex(where: { $0.id == gatewayId }) else { return }
        if let deviceToken {
            gateways[idx].deviceToken = deviceToken
            gateways[idx].setupCode = nil
        }
        if let deviceId { gateways[idx].deviceId = deviceId }
        setSavedGateways(gateways)
    }

    /// Store a setup code on a gateway so the next connect attempts bootstrap pairing.
    static func setGatewaySetupCode(gatewayId: String, setupCode: String) {
        var gateways = savedGateways
        guard let idx = gateways.firstIndex(where: { $0.id == gatewayId }) else { return }
        gateways[idx].setupCode = setupCode
        setSavedGateways(gateways)
    }

    /// Drop a gateway's setup code: its bootstrap token is one-time, so a pairing that ended
    /// without a device token (cancelled, timed out) stops presenting it.
    static func clearGatewaySetupCode(gatewayId: String) {
        var gateways = savedGateways
        guard let idx = gateways.firstIndex(where: { $0.id == gatewayId }),
              gateways[idx].setupCode != nil else { return }
        gateways[idx].setupCode = nil
        setSavedGateways(gateways)
    }

    /// The stable device id for a gateway, generating + persisting one if absent.
    static func deviceId(forGateway gatewayId: String) -> String {
        var gateways = savedGateways
        guard let idx = gateways.firstIndex(where: { $0.id == gatewayId }) else { return "" }
        if let existing = gateways[idx].deviceId, !existing.isEmpty { return existing }
        let newId = UUID().uuidString
        gateways[idx].deviceId = newId
        setSavedGateways(gateways)
        return newId
    }

    /// Enabled gateways only, in priority order.
    static var enabledGateways: [GatewayConfig] {
        savedGateways.filter { $0.enabled && $0.isConfigured }
    }

    /// Whether any gateway is configured and enabled.
    static var isAnyGatewayConfigured: Bool {
        !enabledGateways.isEmpty || isOpenClawConfigured
    }

    // MARK: - Gemini Live Configuration

    static var geminiLiveModelConfig: ModelConfig? {
        if let active = activeModel, active.llmProvider == .gemini {
            return active
        }
        return savedModels.first(where: { $0.provider == LLMProvider.gemini.rawValue })
    }

    static var geminiLiveAPIKey: String {
        return geminiLiveModelConfig?.apiKey ?? ""
    }

    /// The model id the user configured, if any. What actually goes on the wire is decided at
    /// connect time against the list the account offers — see `GeminiLiveModelCatalog`.
    static var geminiLiveConfiguredModel: String? { geminiLiveModelConfig?.model }

    static let geminiLiveWebSocketBaseURL =
        "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"

    static var geminiLiveWebSocketURL: URL? {
        let key = geminiLiveAPIKey
        guard !key.isEmpty else { return nil }
        return URL(string: "\(geminiLiveWebSocketBaseURL)?key=\(key)")
    }

    static let geminiLiveInputSampleRate: Double = 16000
    static let geminiLiveOutputSampleRate: Double = 24000
    static let geminiLiveAudioChannels: UInt32 = 1
    static let geminiLiveAudioBitsPerSample: UInt32 = 16
    static let geminiLiveVideoFrameInterval: TimeInterval = 1.0
    static let geminiLiveVideoJPEGQuality: CGFloat = 0.5

    /// Plan LT §6: Gemini Live's start-of-speech sensitivity, `high` unless Voice & Triggers ›
    /// Experimental says otherwise. Read at each session's setup.
    static var geminiLiveStartSensitivity: GeminiLiveStartSensitivity {
        ExperimentalFeaturePolicy.isOn(.geminiLessSensitiveStart) ? .low : .high
    }

    /// The oldest a navigation hazard callout's source frame may be when it is spoken, in seconds.
    /// The navigation loop ticks every 2.5 s, so 5 s lets a reply one tick late through and drops
    /// anything slower: by then the wearer has walked on (`NavigationAdviceFreshness`).
    static let navigationAdviceMaxAge: TimeInterval = 5.0

    static var isGeminiLiveConfigured: Bool {
        !geminiLiveAPIKey.isEmpty
    }

    /// Two-phase tool responses for Gemini Live: declare functions NON_BLOCKING, ack a
    /// slow call fast (`willContinue` + SILENT) so the model's open transaction closes,
    /// then deliver the real result WHEN_IDLE so it never barges into the user's turn.
    /// Default OFF until validated against the live endpoint on device — the setup and
    /// response payload shapes change when enabled.
    static var geminiNonBlockingToolsEnabled: Bool {
        UserDefaults.standard.object(forKey: "geminiNonBlockingToolsEnabled") as? Bool ?? false
    }

    static func setGeminiNonBlockingToolsEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "geminiNonBlockingToolsEnabled")
    }

    /// Plan CC P2 — voice-processing echo cancellation for phone-mode live sessions (open mic +
    /// barge-in). Default OFF until the device matrix in the plan doc passes: the failure mode it
    /// risks (capture silenced entirely on some OS builds) is strictly worse than the half-duplex
    /// mute it replaces, and the automatic fallback needs proving on hardware first.
    static var duplexAudioEnabled: Bool {
        UserDefaults.standard.object(forKey: "duplexAudioEnabled") as? Bool ?? false
    }

    static func setDuplexAudioEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "duplexAudioEnabled")
    }

    // MARK: - Skill packs (Plan BX)

    /// Signed catalog index URL. Default is the public site (`PublicSite`; the catalog is a
    /// committed file; publishing is a git push). Enterprises can point at their own index —
    /// whatever serves it must serve the signed envelope shape `SkillPackCatalog.parse` expects.
    static var skillPackCatalogURL: String {
        UserDefaults.standard.string(forKey: "skillPackCatalogURL")
            ?? PublicSite.skillPackCatalog.absoluteString
    }

    static func setSkillPackCatalogURL(_ url: String) {
        UserDefaults.standard.set(url, forKey: "skillPackCatalogURL")
    }

    /// Signed vault-pack catalog URL (Plan EG). Same envelope, same key, a second index file.
    static var vaultPackCatalogURL: String {
        UserDefaults.standard.string(forKey: "vaultPackCatalogURL")
            ?? PublicSite.vaultPackCatalog.absoluteString
    }

    static func setVaultPackCatalogURL(_ url: String) {
        UserDefaults.standard.set(url, forKey: "vaultPackCatalogURL")
    }

    // MARK: - Vault links (Plan FS §3)

    /// Hard ceiling on a vault received from a link: the download stops here, and so does the
    /// unpack, so a small archive cannot inflate past it either.
    ///
    /// 250 MB is the plan's proposal and what ships. It is set by what a real vault is rather than
    /// by what a phone can hold: a trade vault is core markdown plus a handful of manuals as
    /// extracted text — a few megabytes — and the size only becomes interesting when the
    /// manufacturers' original PDFs ride along, which is the case this ceiling is for. A 250 MB
    /// vault is already an unusual one, and an archive that wants more is asking for something
    /// this path is not for.
    static let vaultLinkMaxBytes = 250 * 1024 * 1024

    /// Above this, a download on a cellular connection is called out before it starts. A
    /// technician on a job is very often on a phone plan, and a vault with manuals in it is tens
    /// of megabytes.
    static let vaultLinkCellularWarningBytes = 25 * 1024 * 1024

    /// Whether an organisation's configuration permits installing a vault that is not signed by a
    /// listed publisher.
    ///
    /// The policy hook Plan CT will set, and the behaviour that reads it, shipped together so the
    /// refusal is real rather than promised: an organisation profile writes this key, and the link
    /// import refuses an unsigned archive when it is false. Medical mode refuses regardless — see
    /// `VaultLinkInstallPolicy`. Default is true, which is the behaviour of a phone that has never
    /// been given a profile.
    static var organizationAllowsUnsignedVaults: Bool {
        get {
            let stored = UserDefaults.standard.object(forKey: "organizationAllowsUnsignedVaults") as? Bool ?? true
            return PolicyEnvelope.bool(.organizationAllowsUnsignedVaults, stored: stored)
        }
        set {
            guard !PolicyEnvelope.isLocked(.organizationAllowsUnsignedVaults) else { return }
            UserDefaults.standard.set(newValue, forKey: "organizationAllowsUnsignedVaults")
        }
    }

    // MARK: - Spoken sends from the car (Plan FO P3b)

    /// The channel a spoken "send it" uses, when the organisation has set one.
    ///
    /// **A stand-in on exactly the terms the sign-off keys above are**: Plan CT owns organisation
    /// policy and CT P1 replaces this with the profile that sets it. Empty — no route configured,
    /// so a spoken send falls back to `DeliveryPolicy.defaultChannel`, which is what a phone that
    /// has never been given a profile does today.
    ///
    /// It exists because §6's split turns on it: the route the organisation set is the one thing
    /// that can go without a screen besides the endpoint, and a policy with nowhere to read that
    /// from would be a policy with one branch nobody could ever take.
    static var organizationJobReportChannel: DeliveryChannel? {
        get {
            let stored = UserDefaults.standard.string(forKey: "organizationJobReportChannel") ?? ""
            let raw = PolicyEnvelope.string(.organizationJobReportChannel, stored: stored)
            guard !raw.isEmpty else { return nil }
            return DeliveryChannel(rawValue: raw)
        }
        set {
            guard !PolicyEnvelope.isLocked(.organizationJobReportChannel) else { return }
            UserDefaults.standard.set(newValue?.rawValue ?? "", forKey: "organizationJobReportChannel")
        }
    }

    /// Addresses the organisation's profile supplies, as the last step of the recipient order.
    /// A stand-in for the same reason and on the same terms; empty by default.
    static var organizationReportRecipients: [String] {
        get {
            PolicyEnvelope.strings(.organizationReportRecipients,
                                   stored: UserDefaults.standard.stringArray(forKey: "organizationReportRecipients") ?? [])
        }
        set {
            guard !PolicyEnvelope.isLocked(.organizationReportRecipients) else { return }
            UserDefaults.standard.set(newValue, forKey: "organizationReportRecipients")
        }
    }

    /// What the organisation's profile says about transcripts in reports to the office (Plan HD):
    /// `always` attaches the transcript PDF, `never` keeps the transcript out of both files. Nil —
    /// no profile, or one that does not say — leaves it to the technician. Written only by a
    /// profile; there is no setter on purpose.
    static var organizationReportTranscriptInternal: ReportTranscriptPolicy.InternalRule? {
        let stored = UserDefaults.standard.string(forKey: "organizationReportTranscriptInternal") ?? ""
        let raw = PolicyEnvelope.string(.organizationReportTranscriptInternal, stored: stored)
        return ReportTranscriptPolicy.InternalRule(rawValue: raw)
    }

    /// Whether only the office addresses the organisation set up may receive a transcript (Plan
    /// HD) — the technician's "this is going to my office" withdrawn. A ceiling pinned on; false
    /// on a phone without a profile.
    static var organizationForbidsCustomerTranscript: Bool {
        PolicyEnvelope.bool(.organizationForbidsCustomerTranscript,
                            stored: UserDefaults.standard.bool(forKey: "organizationForbidsCustomerTranscript"))
    }

    // MARK: - Handovers to experts (Plan KM P1)

    /// What the organisation says about the conversation in a handover to an expert (decision 3),
    /// or nil when it says nothing. Written only by a profile; there is no setter on purpose.
    static var expertHandoverTranscript: ReportTranscriptPolicy.ExpertRule? {
        let stored = UserDefaults.standard.string(forKey: SettingKey.expertHandoverTranscript.rawValue) ?? ""
        return ReportTranscriptPolicy.ExpertRule(
            rawValue: PolicyEnvelope.string(.expertHandoverTranscript, stored: stored))
    }

    /// Whether a handover to one of the organisation's own staff experts may carry the site's
    /// address (decision 2). False on a phone without a profile that says so.
    static var expertHandoverIncludesAddress: Bool {
        PolicyEnvelope.bool(.expertHandoverIncludesAddress,
                            stored: UserDefaults.standard.bool(forKey: SettingKey.expertHandoverIncludesAddress.rawValue))
    }

    /// Whether the customer's report shows an expert's time and credit (Plan KM P4, decision 8).
    /// With a profile in force only the profile decides, and absent means off; with none the device
    /// owner decides in Field Assist › Experts. Off by default.
    static var customerReportShowsExpertTime: Bool {
        let key = SettingKey.customerReportShowsExpertTime
        let owned: Bool?
        if case .bool(let value)? = PolicyEnvelope.current.owned[key] { owned = value } else { owned = nil }
        return ExpertTimeAudience.customerShowsExpertTime(managed: PolicyEnvelope.isManaged, owned: owned,
                                                          stored: UserDefaults.standard.bool(forKey: key.rawValue))
    }

    /// The device owner's switch, with no profile in force. Refused (returns false) under a profile:
    /// there, only the organisation decides.
    @discardableResult
    static func setCustomerReportShowsExpertTime(_ on: Bool) -> Bool {
        guard !PolicyEnvelope.isManaged else { return false }
        UserDefaults.standard.set(on, forKey: SettingKey.customerReportShowsExpertTime.rawValue)
        return true
    }

    /// How many days after Done the expert's app keeps a handover: the profile's figure, or 30.
    static var expertHandoverRetentionDays: Int {
        let stored = UserDefaults.standard.string(forKey: SettingKey.expertHandoverRetentionDays.rawValue) ?? ""
        return ExpertHandoverRetention.days(PolicyEnvelope.string(.expertHandoverRetentionDays, stored: stored))
            ?? ExpertHandoverRetention.defaultDays
    }

    // MARK: - Recorded jobs (Plan HE)

    /// Whether the organisation forbids "Record this job". A ceiling pinned on, written only by a
    /// profile; false on a phone without one. There is no setter on purpose.
    static var organizationForbidsJobRecording: Bool {
        PolicyEnvelope.bool(.organizationForbidsJobRecording,
                            stored: UserDefaults.standard.bool(forKey: "organizationForbidsJobRecording"))
    }

    /// Whether the organisation has switched the technician's own van stock off (Plan IH). A
    /// ceiling pinned on, written only by a profile; false on a phone without one.
    static var organizationForbidsVanStock: Bool {
        PolicyEnvelope.bool(.organizationForbidsVanStock,
                            stored: UserDefaults.standard.bool(forKey: "organizationForbidsVanStock"))
    }

    /// Where the organisation's profile says stock is kept (Plan MK §2), as the profile wrote it:
    /// `van`, `truck`, `store`, `warehouse` or `stock`. Nil with no profile, or one that does not
    /// say. `StockPlaceSetting.resolve` reads it strictly, so a value it does not know is no
    /// setting at all. Written only by a profile; there is no setter on purpose.
    static var organizationStockPlace: String? {
        let stored = UserDefaults.standard.string(forKey: "organizationStockPlace") ?? ""
        let raw = PolicyEnvelope.string(.organizationStockPlace, stored: stored)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? nil : raw
    }

    /// Whether a portal company's team learnings go to its administrator in the portal (Plan NG
    /// decision 9): true unless the organisation's profile says false. On its own it routes nothing:
    /// `TeamLearningRoute` also asks for an office binding and the company's vaults. Written only by
    /// a profile; there is no setter on purpose.
    static var organizationTeamLearningsInPortal: Bool {
        guard PolicyEnvelope.isLocked(.organizationTeamLearningsInPortal) else { return true }
        return PolicyEnvelope.bool(.organizationTeamLearningsInPortal,
                                   stored: UserDefaults.standard.object(forKey: "organizationTeamLearningsInPortal") as? Bool ?? true)
    }

    /// Whether a company phone may add a supplier's stock list from the supplier's in-store code
    /// (Plan NS P5, decision 12): true unless the organisation's profile says false. A phone with no
    /// company always may. Written only by a profile; there is no setter on purpose.
    static var organizationAllowsSupplierCards: Bool {
        guard PolicyEnvelope.isLocked(.organizationAllowsSupplierCards) else { return true }
        return PolicyEnvelope.bool(.organizationAllowsSupplierCards,
                                   stored: UserDefaults.standard.object(forKey: "organizationAllowsSupplierCards") as? Bool ?? true)
    }

    /// Whether a company phone may receive a tour somebody sends (Plan OG decision 10): true unless
    /// the organisation's profile says false. A phone with no company always may. Written only by a
    /// profile; there is no setter on purpose.
    static var organizationAllowsReceivedTours: Bool {
        guard PolicyEnvelope.isLocked(.organizationAllowsReceivedTours) else { return true }
        return PolicyEnvelope.bool(.organizationAllowsReceivedTours,
                                   stored: UserDefaults.standard.object(forKey: "organizationAllowsReceivedTours") as? Bool ?? true)
    }

    /// Whether this phone may use the on-device NeuTTS voice (Plan PP). A personal phone always may.
    /// A phone with an organisation's profile or licence may only when the profile says so.
    static var neuTTSAllowed: Bool {
        guard PolicyEnvelope.isManaged || FieldAssistEntitlement.shared.hasOrganizationLicence else { return true }
        guard PolicyEnvelope.isLocked(.organizationAllowsNeuTTS) else { return false }
        return PolicyEnvelope.bool(.organizationAllowsNeuTTS, stored: false)
    }

    /// Whether the organisation's profile says the stock list is a clinic's (Plan MY §9): doses
    /// given and wasted, by lot. Nil with no profile, or one that does not say; the list's own
    /// choice then stands. Written only by a profile; there is no setter on purpose.
    static var organizationStockClinical: Bool? {
        guard PolicyEnvelope.isLocked(.organizationStockClinical) else { return nil }
        return PolicyEnvelope.bool(.organizationStockClinical,
                                   stored: UserDefaults.standard.bool(forKey: "organizationStockClinical"))
    }

    /// The organisation's add-on ceiling (Plan GF): the strictest of its three add-on keys, each a
    /// ceiling pinned on and written only by a profile. No ceiling on a phone without one.
    static var addOnCeiling: AddOnPolicy.Ceiling {
        var ceiling = AddOnPolicy.Ceiling.noCeiling
        if PolicyEnvelope.bool(.organizationForbidsCommunityAddOns,
                               stored: UserDefaults.standard.bool(forKey: "organizationForbidsCommunityAddOns")) {
            ceiling = AddOnPolicy.strictest(ceiling, .signedOnly)
        }
        if PolicyEnvelope.bool(.organizationAllowsOnlyOrganisationAddOns,
                               stored: UserDefaults.standard.bool(forKey: "organizationAllowsOnlyOrganisationAddOns")) {
            ceiling = AddOnPolicy.strictest(ceiling, .organisationSignedOnly)
        }
        if PolicyEnvelope.bool(.organizationForbidsAddOns,
                               stored: UserDefaults.standard.bool(forKey: "organizationForbidsAddOns")) {
            ceiling = AddOnPolicy.strictest(ceiling, .addOnsDisabled)
        }
        return ceiling
    }

    /// Whether the organisation forbids the assistant building add-ons ("build yourself a skill
    /// for that"). A ceiling pinned on, written only by a profile; false on a phone without one.
    /// Add-ons it already built follow the community-add-on ceiling in `addOnCeiling`.
    static var organizationForbidsSelfBuiltAddOns: Bool {
        PolicyEnvelope.bool(.organizationForbidsSelfBuiltAddOns,
                            stored: UserDefaults.standard.bool(forKey: "organizationForbidsSelfBuiltAddOns"))
    }

    /// The wearer's own switch for every add-on at once (Plan GF): off, no add-on skill is offered
    /// to the model and none runs; each add-on keeps its own switch underneath. On by default.
    static var addOnsEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "addOnsEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "addOnsEnabled") }
    }

    /// Whether the organisation requires a recorded job's faces blurred before it goes to the
    /// office. A ceiling pinned on. While the app cannot blur a recording, this makes recording a
    /// job unavailable and holds any unblurred recording already on the phone.
    static var organizationRequiresBlurBeforeOfficeSync: Bool {
        PolicyEnvelope.bool(.organizationRequiresBlurBeforeOfficeSync,
                            stored: UserDefaults.standard.bool(forKey: "organizationRequiresBlurBeforeOfficeSync"))
    }

    /// Whether the organisation forbids sending a recorded job over mobile data. A ceiling pinned on.
    static var organizationForbidsRecordingSyncOnCellular: Bool {
        PolicyEnvelope.bool(.organizationForbidsRecordingSyncOnCellular,
                            stored: UserDefaults.standard.bool(forKey: "organizationForbidsRecordingSyncOnCellular"))
    }

    /// Whether the organisation requires a table read from a picture to be checked against its
    /// page before any of its values are given (Plan JN P3). A ceiling pinned on, written only by
    /// a profile; false on a phone without one, where checking is optional.
    static var organizationRequiresTableChecks: Bool {
        PolicyEnvelope.bool(.organizationRequiresTableChecks,
                            stored: UserDefaults.standard.bool(forKey: "organizationRequiresTableChecks"))
    }

    /// Plan MN §4: the organisation runs procedures without the assistant on its phones. A ceiling
    /// a profile may only pin on; off without one.
    static var organizationRunsProceduresWithoutAssistant: Bool {
        PolicyEnvelope.bool(.organizationRunsProceduresWithoutAssistant,
                            stored: UserDefaults.standard.bool(forKey: "organizationRunsProceduresWithoutAssistant"))
    }

    /// That the person holding this phone read what recording a job means and said so
    /// (`RecordingConsent`): when, for which wording, and for which organisation. Three plain
    /// values rather than a record, and nil unless all three are there.
    static var jobRecordingConsent: RecordingConsent.Acknowledgement? {
        get {
            let defaults = UserDefaults.standard
            let at = defaults.double(forKey: "jobRecordingConsentAt")
            let version = defaults.integer(forKey: "jobRecordingConsentWording")
            guard at > 0, version > 0,
                  let organization = defaults.string(forKey: "jobRecordingConsentOrganization"),
                  !organization.isEmpty else { return nil }
            return RecordingConsent.Acknowledgement(at: Date(timeIntervalSince1970: at), wordingVersion: version,
                                                    organizationID: organization)
        }
        set {
            let defaults = UserDefaults.standard
            guard let newValue else {
                for key in ["jobRecordingConsentAt", "jobRecordingConsentWording", "jobRecordingConsentOrganization"] {
                    defaults.removeObject(forKey: key)
                }
                return
            }
            defaults.set(newValue.at.timeIntervalSince1970, forKey: "jobRecordingConsentAt")
            defaults.set(newValue.wordingVersion, forKey: "jobRecordingConsentWording")
            defaults.set(newValue.organizationID, forKey: "jobRecordingConsentOrganization")
        }
    }

    // MARK: - Directions (Plan FO P3c)

    /// The maps app directions are handed to, chosen once in Settings. Apple Maps by default —
    /// the one that is always installed — and when the chosen app is missing the hand-off falls
    /// back to Apple Maps and says so (`MapsHandoff`).
    static var preferredMapsApp: MapsApp {
        get {
            UserDefaults.standard.string(forKey: "preferredMapsApp").flatMap(MapsApp.init(rawValue:)) ?? .apple
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "preferredMapsApp") }
    }

    /// Brief the selected upcoming job when CarPlay connects. Off by default: a car that starts
    /// talking the moment it is switched on is a nag unless the technician asked for it.
    static var briefOnCarPlayConnect: Bool {
        get { UserDefaults.standard.bool(forKey: "briefOnCarPlayConnect") }
        set { UserDefaults.standard.set(newValue, forKey: "briefOnCarPlayConnect") }
    }

    // MARK: - Job files (Plan FO P3c)

    /// The organisation's public key for signing `.ogjob` files — Curve25519 raw, base64.
    ///
    /// **A stand-in on the terms the sign-off and report-route keys above are.** The key that signs
    /// a job file is the organisation's, carried in its CT profile — never the vendor's content
    /// key that packs are verified against — and CT P1 replaces this with the profile that sets
    /// it. Empty by default: a phone with no profile has no key, so every job file it opens is
    /// shown as not signed, which is the truth.
    static var organizationJobSigningKey: String {
        get {
            PolicyEnvelope.string(.organizationJobSigningKey,
                                  stored: UserDefaults.standard.string(forKey: "organizationJobSigningKey") ?? "")
        }
        set {
            guard !PolicyEnvelope.isLocked(.organizationJobSigningKey) else { return }
            UserDefaults.standard.set(newValue, forKey: "organizationJobSigningKey")
        }
    }

    /// Whether the organisation refuses job files that are not signed with its key. A stand-in on
    /// the same terms; false by default. Medical mode refuses unsigned files regardless.
    static var organizationRequiresSignedJobFiles: Bool {
        get {
            PolicyEnvelope.bool(.organizationRequiresSignedJobFiles,
                                stored: UserDefaults.standard.bool(forKey: "organizationRequiresSignedJobFiles"))
        }
        set {
            guard !PolicyEnvelope.isLocked(.organizationRequiresSignedJobFiles) else { return }
            UserDefaults.standard.set(newValue, forKey: "organizationRequiresSignedJobFiles")
        }
    }

    // MARK: - Customer sign-off (Plan FO P2c)

    /// Whether the organisation asks for the customer's signature on every job.
    ///
    /// The same shape `organizationAllowsUnsignedVaults` above uses, and for the same reason: the
    /// policy hook and the behaviour that reads it ship together, so the rule is real rather than
    /// promised. **This is a stand-in.** Plan CT owns organisation policy, and CT P1 replaces this
    /// key with the profile that sets it; until then it is a documented default that nothing but a
    /// developer writes. False — no organisation profile, so the step is offered and never
    /// demanded, which is the behaviour of a phone that has never been given one.
    static var organizationRequiresCustomerSignOff: Bool {
        get {
            PolicyEnvelope.bool(.organizationRequiresCustomerSignOff,
                                stored: UserDefaults.standard.bool(forKey: "organizationRequiresCustomerSignOff"))
        }
        set {
            guard !PolicyEnvelope.isLocked(.organizationRequiresCustomerSignOff) else { return }
            UserDefaults.standard.set(newValue, forKey: "organizationRequiresCustomerSignOff")
        }
    }

    /// The name the customer-facing sign-off sheet is headed with — the trading name the customer
    /// knows, not the technician's login.
    ///
    /// A stand-in on the same terms: CT's profile carries an organisation's identity, and until it
    /// does this is an unset default. Empty means the sheet simply omits the line rather than
    /// inventing a name for a business it knows nothing about.
    static var organizationDisplayName: String {
        get {
            PolicyEnvelope.string(.organizationDisplayName,
                                  stored: UserDefaults.standard.string(forKey: "organizationDisplayName") ?? "")
        }
        set {
            guard !PolicyEnvelope.isLocked(.organizationDisplayName) else { return }
            UserDefaults.standard.set(newValue, forKey: "organizationDisplayName")
        }
    }

    /// The technician's name as their team sees it (Plan FP P3) — what a team-learning candidate is
    /// filed under (`author`, contract §3: plain text, 1–120 characters). Device-local; empty means
    /// unset, and a candidate then falls back to the device's name, as P1 did. Stored and read
    /// through `TechnicianName.clean`, so it is always trimmed, plain and within the limit.
    ///
    /// Declared in `SettingKey` as organisation-owned: a profile that names the technician sets it
    /// and locks the field. Candidates already filed keep the name they were filed under.
    static var technicianDisplayName: String {
        get {
            TechnicianName.clean(PolicyEnvelope.string(.technicianDisplayName,
                                                       stored: UserDefaults.standard.string(forKey: "technicianDisplayName") ?? ""))
        }
        set {
            guard !PolicyEnvelope.isLocked(.technicianDisplayName) else { return }
            let cleaned = TechnicianName.clean(newValue)
            if cleaned.isEmpty {
                UserDefaults.standard.removeObject(forKey: "technicianDisplayName")
            } else {
                UserDefaults.standard.set(cleaned, forKey: "technicianDisplayName")
            }
        }
    }

    /// Admits UNSIGNED pack installs (loudly labeled). For pack authors; never loosens catalog
    /// index verification.
    static var skillPackDevModeEnabled: Bool {
        UserDefaults.standard.bool(forKey: "skillPackDevModeEnabled")
    }

    static func setSkillPackDevModeEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "skillPackDevModeEnabled")
    }

    // MARK: - Field-mode tool profile (Plan GD3)

    /// During a Field Assist job, offer the model only the field tools (`FieldToolProfile`), which
    /// cuts the tool schemas every request carries. Default ON; the Developer panel turns it off to
    /// offer every tool.
    static var fieldToolProfileEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "fieldToolProfileEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "fieldToolProfileEnabled") }
    }

    // MARK: - Captions (Plan BY)

    /// Rolling compaction + endpoint debouncing under ambient captions. Default ON — behavior-
    /// preserving for short utterances by construction (a single-segment caption renders and
    /// finalizes identically); the flag exists as the field kill switch, not a beta gate.
    static var captionCompactionEnabled: Bool {
        UserDefaults.standard.object(forKey: "captionCompactionEnabled") as? Bool ?? true
    }

    static func setCaptionCompactionEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "captionCompactionEnabled")
    }

    /// Plain (not diarized, not translated) captions run on iOS 26's long-form on-device
    /// recogniser (`SpeechAnalyzer`) when the locale's model is installed, with
    /// `SFSpeechRecognizer` as the fallback (`CaptionEnginePolicy`). Default ON; no UI — the field
    /// kill switch, set from a support build or the debugger.
    static var captionSpeechAnalyzerEnabled: Bool {
        UserDefaults.standard.object(forKey: "captionSpeechAnalyzerEnabled") as? Bool ?? true
    }

    static func setCaptionSpeechAnalyzerEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "captionSpeechAnalyzerEnabled")
    }

    // MARK: - OpenAI Realtime Configuration

    /// Find the best OpenAI model config for Realtime mode.
    /// Prefers a model with "realtime" in the name, falls back to any OpenAI model. Never one whose
    /// ID OpenAI has already removed (`OpenAIRealtimeModelRetirement`), which can only fail.
    static var openAIRealtimeModelConfig: ModelConfig? { openAIRealtimeModelConfig(on: Date()) }

    static func openAIRealtimeModelConfig(on date: Date) -> ModelConfig? {
        let openAIModels = savedModels.filter {
            $0.provider == LLMProvider.openai.rawValue && !OpenAIRealtimeModelRetirement.isRemoved($0.model, on: date)
        }
        // Prefer a model explicitly named for realtime
        if let realtime = openAIModels.first(where: { $0.model.lowercased().contains("realtime") }) {
            return realtime
        }
        // Fall back to active model if it's OpenAI
        if let active = activeModel, active.llmProvider == .openai,
           !OpenAIRealtimeModelRetirement.isRemoved(active.model, on: date) {
            return active
        }
        // Fall back to any OpenAI model
        return openAIModels.first
    }

    static var isOpenAIRealtimeConfigured: Bool {
        openAIRealtimeModelConfig != nil
    }

    // MARK: - Recording

    /// Explicit user override for the recording bitrate, or `nil` to let `VideoBitratePolicy`
    /// derive it from the encoded frame size and frame rate. There is deliberately no default
    /// here any more: a constant cannot be right for both 360×640 and 720×1280.
    static var recordingBitrateOverride: Int? {
        let val = UserDefaults.standard.integer(forKey: "recordingBitrate")
        return val > 0 ? val : nil
    }

    /// Set the override, or pass `nil` to clear it and go back to the derived bitrate.
    static func setRecordingBitrate(_ bitrate: Int?) {
        if let bitrate, bitrate > 0 {
            UserDefaults.standard.set(bitrate, forKey: "recordingBitrate")
        } else {
            UserDefaults.standard.removeObject(forKey: "recordingBitrate")
        }
    }

    /// User-selected folder bookmark for saving transcripts and recordings.
    /// If nil, defaults to Documents/Transcripts.
    static var transcriptFolderBookmark: Data? {
        get { UserDefaults.standard.data(forKey: "transcriptFolderBookmark") }
        set { UserDefaults.standard.set(newValue, forKey: "transcriptFolderBookmark") }
    }

    /// Resolve the transcript folder bookmark to a URL. Returns nil if bookmark is stale.
    static var transcriptFolderURL: URL? {
        guard let bookmark = transcriptFolderBookmark else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else { return nil }
        if isStale, let fresh = scopedBookmarkData(for: url) {
            transcriptFolderBookmark = fresh
        }
        return url
    }

    static func setTranscriptFolderURL(_ url: URL) {
        if let bookmark = scopedBookmarkData(for: url) {
            transcriptFolderBookmark = bookmark
        }
    }

    /// A bookmark for a folder the wearer picked, made while its security scope is held.
    ///
    /// A picker's URL carries its access only while `startAccessingSecurityScopedResource()` is
    /// in effect, and a bookmark made outside that is a bookmark to the folder without the right
    /// to write there: it resolves, and every write then fails with 513
    /// (`NSFileWriteNoPermissionError`). Both chosen folders were bookmarked that way at pick time
    /// and again whenever a stale bookmark was refreshed — the likely cause of build 846's
    /// `recordingFile copyFailed 513`. A URL that is not security-scoped (a folder inside the
    /// app's own container) answers false and needs no scope; it is bookmarked all the same.
    static func scopedBookmarkData(for url: URL) -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try? url.bookmarkData()
    }

    static func clearTranscriptFolder() {
        transcriptFolderBookmark = nil
    }

    /// Whether a finished recording is also saved to the Photos "Glasses" album. Default on.
    /// Switching it off does not risk the recording: the copy in Documents/Recordings is written
    /// first and unconditionally.
    static var recordingSaveToPhotos: Bool {
        if UserDefaults.standard.object(forKey: "recordingSaveToPhotos") == nil { return true }
        return UserDefaults.standard.bool(forKey: "recordingSaveToPhotos")
    }

    static func setRecordingSaveToPhotos(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "recordingSaveToPhotos")
    }

    /// Plan OM: the phone camera a video recording adds to the glasses' picture. Off by default.
    static var recordingPhoneCamera: RecordingPhoneCamera {
        UserDefaults.standard.string(forKey: "recordingPhoneCamera").flatMap(RecordingPhoneCamera.init) ?? .off
    }

    static func setRecordingPhoneCamera(_ camera: RecordingPhoneCamera) {
        UserDefaults.standard.set(camera.rawValue, forKey: "recordingPhoneCamera")
    }

    /// Plan OM: where the phone's picture goes in that recording.
    static var recordingLayout: TwoCameraLayout {
        UserDefaults.standard.string(forKey: "recordingLayout").flatMap(TwoCameraLayout.init) ?? .bottomRight
    }

    static func setRecordingLayout(_ layout: TwoCameraLayout) {
        UserDefaults.standard.set(layout.rawValue, forKey: "recordingLayout")
    }

    /// User-selected folder bookmark for an extra copy of every finished recording.
    /// If nil, recordings live in Documents/Recordings (plus Photos, when that is on).
    static var recordingFolderBookmark: Data? {
        get { UserDefaults.standard.data(forKey: "recordingFolderBookmark") }
        set { UserDefaults.standard.set(newValue, forKey: "recordingFolderBookmark") }
    }

    /// Resolve the recording folder bookmark to a URL. Returns nil if the bookmark is stale.
    static var recordingFolderURL: URL? {
        guard let bookmark = recordingFolderBookmark else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else { return nil }
        if isStale, let fresh = scopedBookmarkData(for: url) {
            recordingFolderBookmark = fresh
        }
        return url
    }

    static func setRecordingFolderURL(_ url: URL) {
        if let bookmark = scopedBookmarkData(for: url) {
            recordingFolderBookmark = bookmark
        }
    }

    static func clearRecordingFolder() {
        recordingFolderBookmark = nil
    }

    // MARK: - Settings Groups

    /// Plan KH P2: which members of an Everyday group were on when its parent toggle went off, so
    /// turning it back on restores that mix. Member ids only. Nil is nothing to restore.
    static func settingsGroupRemembered(group: String) -> [String]? {
        UserDefaults.standard.stringArray(forKey: "settingsGroupRemembered.\(group)")
    }

    static func setSettingsGroupRemembered(_ members: [String]?, group: String) {
        UserDefaults.standard.set(members, forKey: "settingsGroupRemembered.\(group)")
    }

    // MARK: - HIPAA Compliance

    /// Master toggle for HIPAA-compliant mode.
    /// When enabled: encrypts files at rest, disables cloud memory sync, prefers local LLM,
    /// disables web search, excludes data from iCloud backup, enforces retention policies.
    ///
    /// An organisation's profile may pin it on (Plan NJ §7), never off: the getter is clamped, and
    /// while it is pinned the setter is refused, so the person's own choice is there again when
    /// the profile goes.
    static var hipaaMode: Bool {
        get { PolicyEnvelope.bool(.hipaaMode, stored: UserDefaults.standard.bool(forKey: "hipaaMode")) }
        set {
            guard !PolicyEnvelope.isLocked(.hipaaMode) else { return }
            UserDefaults.standard.set(newValue, forKey: "hipaaMode")
        }
    }

    /// Data retention period in days. Transcripts/recordings older than this are auto-purged.
    /// 0 = no auto-purge (manual deletion only). Default 90 days.
    static var hipaaRetentionDays: Int {
        get {
            // Unset → default 90. An explicit 0 is preserved and means "no auto-purge"
            // (enforceRetentionPolicy guards on > 0).
            let stored = UserDefaults.standard.object(forKey: "hipaaRetentionDays") == nil
                ? 90 : max(0, UserDefaults.standard.integer(forKey: "hipaaRetentionDays"))
            // Plan NJ §7: an organisation's figure is the longest this phone keeps them.
            return HIPAARetentionCeiling.effective(stored: stored, ceiling: hipaaRetentionCeilingDays)
        }
        set {
            guard !PolicyEnvelope.isLocked(.hipaaRetentionDays) else { return }
            UserDefaults.standard.set(newValue, forKey: "hipaaRetentionDays")
        }
    }

    /// The organisation's longest retention for Medical Compliance, in days, or nil with no
    /// profile setting one (Plan NJ §7).
    static var hipaaRetentionCeilingDays: Int? {
        guard case .string(let raw)? = PolicyEnvelope.current.ceilings[.hipaaRetentionDays] else { return nil }
        return HIPAARetentionCeiling.days(raw)
    }

    /// How long the wearer's own history is kept, in days; 0 (the default) keeps everything.
    ///
    /// Off by default on purpose. Conversations and personal memories are the wearer's own record
    /// of their life, and quietly deleting it because they never opened a settings screen is a
    /// worse failure than keeping it. The control exists so somebody who wants a shorter memory
    /// can have one, not so the app can decide for them.
    static var historyRetentionDays: Int {
        get { max(0, UserDefaults.standard.integer(forKey: "historyRetentionDays")) }
        set { UserDefaults.standard.set(max(0, newValue), forKey: "historyRetentionDays") }
    }

    /// Force all LLM queries through local on-device model when HIPAA mode is active.
    /// If false, cloud LLMs can still be used but a BAA warning is shown.
    /// An organisation's profile may pin it on (Plan NJ §7), never off.
    static var hipaaLocalOnly: Bool {
        get { PolicyEnvelope.bool(.hipaaLocalOnly, stored: UserDefaults.standard.bool(forKey: "hipaaLocalOnly")) }
        set {
            guard !PolicyEnvelope.isLocked(.hipaaLocalOnly) else { return }
            UserDefaults.standard.set(newValue, forKey: "hipaaLocalOnly")
        }
    }

    /// Tools disabled under HIPAA mode to prevent PHI leakage.
    static let hipaaDisabledTools: Set<String> = [
        "web_search",           // Don't leak clinical queries to search engines
        "product_lookup",       // The same search, and a photo of what is in view sent to read a label
        "price_watch",          // The same search again, twice a day, for as long as a watch runs
        "send_message",         // Block uncontrolled messaging of PHI
        "send_via",             // Block multi-channel messaging of PHI
        "send_picture",         // A picture of a patient must not go to an outside agent
        "openclaw_skills",      // No gateway skill execution with PHI
        "reading_session",      // No passive camera OCR of documents — a "book" can be a chart
        "manual_capture",      // Paper manuals must not become clinical capture records.
        "team_learning",        // A clinical site's "learning" is a patient note wearing a different hat
        "build_addon",          // Researching, reading pages and test-calling a new service are all egress
        "memory_rewind",        // A rolling buffer of the room's audio can hold a patient's words
    ]

    // MARK: - Medical Export

    /// Auto-export transcript to configured platform when recording stops.
    static var autoExportEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "autoExportEnabled") }
        set { UserDefaults.standard.set(newValue, forKey: "autoExportEnabled") }
    }

    /// Default export format for manual sharing.
    static var defaultExportFormat: ExportFormat {
        get {
            let raw = UserDefaults.standard.string(forKey: "defaultExportFormat") ?? ""
            return ExportFormat.allCases.first { $0.rawValue == raw } ?? .plainText
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "defaultExportFormat") }
    }

    // MARK: - MCP Servers

    /// Persisted in the Keychain because each `MCPServerConfig` embeds auth `headers`
    /// (e.g. `Authorization: Bearer …`) — see `KeychainService`.
    static var mcpServers: [MCPServerConfig] {
        guard let data = KeychainService.data(for: "mcpServers"),
              let servers = try? JSONDecoder().decode([MCPServerConfig].self, from: data) else {
            return []
        }
        return servers
    }

    static func setMCPServers(_ servers: [MCPServerConfig]) {
        if let data = try? JSONEncoder().encode(servers) {
            KeychainService.setData(data, for: "mcpServers")
        }
    }

    // MARK: - Home Assistant

    /// The Home Assistant base URL, with a scheme even when the wearer typed a bare host
    /// (`homeassistant.local:8123` → `http://homeassistant.local:8123`; see `GatewayAddress`).
    /// Normalised on read as well as on save, so a value saved before normalisation existed works
    /// too. Something that is not an address is returned as stored, for `EndpointPolicy` to name.
    static var homeAssistantURL: String {
        let stored = UserDefaults.standard.string(forKey: "homeAssistantURL") ?? ""
        return GatewayAddress.normalise(stored) ?? stored
    }

    static func setHomeAssistantURL(_ url: String) {
        UserDefaults.standard.set(GatewayAddress.normalise(url) ?? url, forKey: "homeAssistantURL")
    }

    /// Home Assistant long-lived access token. Stored in the Keychain (see `KeychainService`).
    static var homeAssistantToken: String {
        KeychainService.string(for: "homeAssistantToken") ?? ""
    }

    static func setHomeAssistantToken(_ token: String) {
        KeychainService.setString(token, for: "homeAssistantToken")
    }

    // MARK: - Music (Plan GS)

    /// Where "play", "pause" and play-by-name go when the wearer names no speaker. Apple Music for
    /// new installs and for everyone upgrading — unchanged behaviour until the wearer picks a
    /// Home Assistant speaker in Settings → Everyday → Home, Music & Messages → Music.
    static var musicDefaultProvider: MusicProviderID {
        get {
            UserDefaults.standard.string(forKey: "musicDefaultProvider")
                .flatMap(MusicProviderID.init(rawValue:)) ?? .appleMusic
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "musicDefaultProvider") }
    }

    /// The Home Assistant media player used when none is named; empty means none chosen.
    @UserDefaultsBacked("musicDefaultSpeaker", default: "") static var musicDefaultSpeaker: String

    /// Media players the wearer has hidden from Avenkin. Every other `media_player.*` is available.
    @UserDefaultsBacked("musicHiddenSpeakers", default: [String]()) static var musicHiddenSpeakers: [String]

    /// Ask "which speaker?" rather than guess when several are available and none is the default.
    @UserDefaultsBacked("musicAskWhichSpeaker", default: true) static var musicAskWhichSpeaker: Bool

    // MARK: - Live Broadcast

    static var broadcastPlatform: String {
        UserDefaults.standard.string(forKey: "broadcastPlatform") ?? "youtube"
    }

    static func setBroadcastPlatform(_ platform: String) {
        UserDefaults.standard.set(platform, forKey: "broadcastPlatform")
    }

    /// BS P2: broadcast output orientation ("portrait" | "landscape").
    static var broadcastOrientation: String {
        UserDefaults.standard.string(forKey: "broadcastOrientation") ?? "portrait"
    }
    static func setBroadcastOrientation(_ value: String) {
        UserDefaults.standard.set(value, forKey: "broadcastOrientation")
    }

    /// BS P3: starting video source for a broadcast (BroadcastVideoSource rawValue).
    static var broadcastDefaultSource: String {
        let stored = UserDefaults.standard.string(forKey: "broadcastDefaultSource")
        return GlassesSupportPolicy.isSupported ? stored ?? "glasses"
                                                : BroadcastVideoSource.resolved(stored).rawValue
    }
    static func setBroadcastDefaultSource(_ value: String) {
        UserDefaults.standard.set(value, forKey: "broadcastDefaultSource")
    }

    /// Plan CZ: let the assistant's spoken replies into stream and recording audio when they play
    /// out of the phone speaker. Off by default — a clean capture is what almost everyone wants,
    /// and the wearer already hears the reply. A streamer whose audience is following the
    /// conversation turns it on.
    static var captureIncludesAssistantVoice: Bool {
        UserDefaults.standard.bool(forKey: "captureIncludesAssistantVoice")
    }
    static func setCaptureIncludesAssistantVoice(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: "captureIncludesAssistantVoice")
    }

    /// BS P3: picture-in-picture dual capture (phone inset over the main source).
    static var broadcastDualCapture: Bool {
        UserDefaults.standard.bool(forKey: "broadcastDualCapture")
    }
    static func setBroadcastDualCapture(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: "broadcastDualCapture")
    }

    static var broadcastRTMPURL: String {
        UserDefaults.standard.string(forKey: "broadcastRTMPURL") ?? ""
    }

    static func setBroadcastRTMPURL(_ url: String) {
        UserDefaults.standard.set(url, forKey: "broadcastRTMPURL")
    }

    /// RTMP broadcast stream key (a publishing credential). Stored in the Keychain (see `KeychainService`).
    static var broadcastStreamKey: String {
        KeychainService.string(for: "broadcastStreamKey") ?? ""
    }

    static func setBroadcastStreamKey(_ key: String) {
        KeychainService.setString(key, for: "broadcastStreamKey")
    }

    static var isBroadcastConfigured: Bool {
        (try? BroadcastDestination(rtmpURL: broadcastRTMPURL, streamKey: broadcastStreamKey)) != nil
    }

    // MARK: - Broadcast Encoding (Plan CY)

    /// Frame rate the RTMP encoder targets, in fps.
    ///
    /// Deliberately separate from `cameraFrameRate`: the glasses link and the uplink are different
    /// budgets. The camera tier may be dialled down to save the glasses' battery while the
    /// broadcast still wants every frame that arrives, and the broadcaster used to ignore both and
    /// hardcode 15 — a number that produced visibly juddery motion on an ingest that would happily
    /// have taken 30.
    static var broadcastFrameRate: Int {
        let value = UserDefaults.standard.integer(forKey: "broadcastFrameRate")
        return broadcastFrameRateChoices.contains(value) ? value : 30
    }

    /// The rates the picker offers (and the only ones accepted).
    static let broadcastFrameRateChoices = [15, 24, 30]

    static func setBroadcastFrameRate(_ fps: Int) {
        UserDefaults.standard.set(fps, forKey: "broadcastFrameRate")
    }

    /// Explicit user override for the broadcast video bitrate, or `nil` to let
    /// `VideoBitratePolicy` derive it from the output geometry and frame rate. Same shape as
    /// `recordingBitrateOverride`, and for the same reason — one constant cannot be right for both
    /// a portrait 720×1280 stream and a landscape one at half the frame rate.
    ///
    /// Note this sets the *ceiling*: adaptation may step below it on a struggling link, and never
    /// climbs above it.
    static var broadcastBitrateOverride: Int? {
        let value = UserDefaults.standard.integer(forKey: "broadcastBitrate")
        return value > 0 ? value : nil
    }

    static func setBroadcastBitrate(_ bitrate: Int?) {
        if let bitrate, bitrate > 0 {
            UserDefaults.standard.set(bitrate, forKey: "broadcastBitrate")
        } else {
            UserDefaults.standard.removeObject(forKey: "broadcastBitrate")
        }
    }

    /// Seconds between forced keyframes. Every ingest cuts its HLS/DASH segments on keyframes, so
    /// this is what decides how long a new viewer waits for a picture and how coarse a seek is.
    /// Two seconds is the interval the common ingests ask for; longer saves bits, shorter costs
    /// them.
    static var broadcastKeyframeIntervalSeconds: Int {
        let value = UserDefaults.standard.integer(forKey: "broadcastKeyframeIntervalSeconds")
        return broadcastKeyframeIntervalChoices.contains(value) ? value : 2
    }

    static let broadcastKeyframeIntervalChoices = [1, 2, 4]

    static func setBroadcastKeyframeIntervalSeconds(_ seconds: Int) {
        UserDefaults.standard.set(seconds, forKey: "broadcastKeyframeIntervalSeconds")
    }

    /// AAC bitrate for the broadcast's audio track, bits/sec. The encoder default is 64 kbps,
    /// which is audibly thin for anything but speech in a quiet room; 128 kbps is the usual live
    /// figure and costs a rounding error against the video.
    static var broadcastAudioBitrate: Int {
        let value = UserDefaults.standard.integer(forKey: "broadcastAudioBitrate")
        return broadcastAudioBitrateChoices.contains(value) ? value : 128_000
    }

    static let broadcastAudioBitrateChoices = [64_000, 96_000, 128_000, 192_000]

    static func setBroadcastAudioBitrate(_ bitrate: Int) {
        UserDefaults.standard.set(bitrate, forKey: "broadcastAudioBitrate")
    }

    // MARK: - Broadcast Chat Read-Aloud (Plan CI)

    /// Read the stream's chat to the wearer over TTS while broadcasting. Off by default.
    static var broadcastChatReadbackEnabled: Bool {
        UserDefaults.standard.bool(forKey: "broadcastChatReadbackEnabled")
    }
    static func setBroadcastChatReadbackEnabled(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: "broadcastChatReadbackEnabled")
    }

    /// The Twitch channel whose chat to read. The RTMP stream key is an opaque credential (no
    /// channel name in it), so the channel is set explicitly here — which also covers restreams.
    static var broadcastChatChannel: String {
        UserDefaults.standard.string(forKey: "broadcastChatChannel") ?? ""
    }
    static func setBroadcastChatChannel(_ value: String) {
        UserDefaults.standard.set(value, forKey: "broadcastChatChannel")
    }

    /// Max chat messages spoken per minute (rate cap). Default 6.
    static var broadcastChatRateCap: Int {
        let value = UserDefaults.standard.integer(forKey: "broadcastChatRateCap")
        return value > 0 ? value : 6
    }
    static func setBroadcastChatRateCap(_ value: Int) {
        UserDefaults.standard.set(value, forKey: "broadcastChatRateCap")
    }

    /// Speak only messages that mention the channel handle.
    static var broadcastChatMentionsOnly: Bool {
        UserDefaults.standard.bool(forKey: "broadcastChatMentionsOnly")
    }
    static func setBroadcastChatMentionsOnly(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: "broadcastChatMentionsOnly")
    }

    /// The readback rules assembled from Settings (streamer handle = the channel name).
    static var broadcastChatRules: ChatReadbackRules {
        var rules = ChatReadbackRules()
        rules.rateCapPerMinute = broadcastChatRateCap
        rules.mentionsOnly = broadcastChatMentionsOnly
        rules.streamerHandle = broadcastChatChannel
        return rules
    }

    // MARK: - Fingerspelling model (Plan CK)

    /// HuggingFace repo hosting the fingerspelling Core ML model (unpacked files: the
    /// mlpackage, `vocab.txt`, and the holistic landmarker task — see
    /// `FingerspellingModelBundle`). Default is the published gate-passing artefact
    /// (20.8% CER on the competition-corpus gate, published 2026-08-05); override via
    /// UserDefaults to trial a staged alternative.
    static let fingerspellingModelRepoDefault = "Skunk0/openglasses-fingerspelling-ctc"
    static var fingerspellingModelRepo: String {
        let stored = UserDefaults.standard.string(forKey: "fingerspellingModelRepo")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let stored, !stored.isEmpty else { return fingerspellingModelRepoDefault }
        return stored
    }
    static func setFingerspellingModelRepo(_ value: String) {
        UserDefaults.standard.set(value.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "fingerspellingModelRepo")
    }

    // MARK: - Gemini via Vertex AI (Plan AI — Google OAuth provider)

    /// The user's own GCP OAuth *iOS* client ID (`…apps.googleusercontent.com`). Not a secret;
    /// the account credential lives in the keychain via `GoogleOAuthService`.
    static var googleOAuthClientID: String {
        UserDefaults.standard.string(forKey: "googleOAuthClientID") ?? ""
    }
    static func setGoogleOAuthClientID(_ value: String) {
        UserDefaults.standard.set(value.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "googleOAuthClientID")
    }

    /// GCP project ID — a path component of every Vertex endpoint URL.
    static var vertexProjectID: String {
        UserDefaults.standard.string(forKey: "vertexProjectID") ?? ""
    }
    static func setVertexProjectID(_ value: String) {
        UserDefaults.standard.set(value.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "vertexProjectID")
    }

    /// Vertex region (host + path component). "global" uses the region-less host.
    static var vertexRegion: String {
        UserDefaults.standard.string(forKey: "vertexRegion") ?? "us-central1"
    }
    static func setVertexRegion(_ value: String) {
        UserDefaults.standard.set(value, forKey: "vertexRegion")
    }

    // MARK: - Camera Quality

    /// The shape the wearer's own glasses photos are saved in (Plan PI). Default: portrait, as the
    /// glasses take them.
    static var photoShape: PhotoShape {
        UserDefaults.standard.string(forKey: "photoShape").flatMap(PhotoShape.init) ?? .portrait
    }

    static func setPhotoShape(_ shape: PhotoShape) {
        UserDefaults.standard.set(shape.rawValue, forKey: "photoShape")
    }

    /// Camera stream resolution: "low" (360p), "medium" (504p), "high" (720p). Default: high.
    static var cameraResolution: String {
        UserDefaults.standard.string(forKey: "cameraResolution") ?? "high"
    }

    static func setCameraResolution(_ resolution: String) {
        UserDefaults.standard.set(resolution, forKey: "cameraResolution")
    }

    /// Camera stream frame rate. Default: 15.
    static var cameraFrameRate: Int {
        let rate = UserDefaults.standard.integer(forKey: "cameraFrameRate")
        return rate > 0 ? rate : 15
    }

    static func setCameraFrameRate(_ fps: Int) {
        UserDefaults.standard.set(fps, forKey: "cameraFrameRate")
    }

    /// Codec the glasses are asked to send: "hevc" (default) or "raw". Raw pixels are ~1.4 MB a
    /// frame at 720p, which the glasses link cannot carry, so the SDK's ladder steps the source
    /// down and the delivered rate sags; compressed frames are decoded on the phone. "raw" stays
    /// available because a firmware that mishandles compressed video must not need a reinstall
    /// to work around. Anything unrecognised reads as the default — see `StreamCodecPolicy`.
    static var cameraCodec: String {
        UserDefaults.standard.string(forKey: "cameraCodec") ?? StreamCodecPolicy.hevcSetting
    }

    static func setCameraCodec(_ codec: String) {
        UserDefaults.standard.set(codec, forKey: "cameraCodec")
    }

    // MARK: - LLM Image Compression

    /// How hard to shrink photos before they go to a vision model. Stored as the preset's raw
    /// value; an unrecognised string (an older build, a hand-edited default) reads as `.full`,
    /// which is the pre-preset behaviour.
    static var llmImagePreset: LLMImagePreset {
        UserDefaults.standard.string(forKey: "llmImagePreset").flatMap(LLMImagePreset.init(rawValue:)) ?? .full
    }

    static func setLLMImagePreset(_ preset: LLMImagePreset) {
        UserDefaults.standard.set(preset.rawValue, forKey: "llmImagePreset")
    }

    /// Custom-preset knobs. Each is clamped against the provider ceiling when resolved (see
    /// `LLMImagePreparer.limits(for:)`) — a slider cannot raise a limit the API sets.
    static var llmImageCustomMaxLongEdge: Int {
        let v = UserDefaults.standard.object(forKey: "llmImageCustomMaxLongEdge") as? Int
        return v ?? 1568
    }

    static func setLLMImageCustomMaxLongEdge(_ value: Int) {
        UserDefaults.standard.set(value, forKey: "llmImageCustomMaxLongEdge")
    }

    static var llmImageCustomMaxBytes: Int {
        let v = UserDefaults.standard.object(forKey: "llmImageCustomMaxBytes") as? Int
        return v ?? 1_500_000
    }

    static func setLLMImageCustomMaxBytes(_ value: Int) {
        UserDefaults.standard.set(value, forKey: "llmImageCustomMaxBytes")
    }

    static var llmImageCustomJPEGQuality: CGFloat {
        let v = UserDefaults.standard.object(forKey: "llmImageCustomJPEGQuality") as? Double
        return v.map { CGFloat($0) } ?? 0.75
    }

    static func setLLMImageCustomJPEGQuality(_ value: CGFloat) {
        UserDefaults.standard.set(Double(value), forKey: "llmImageCustomJPEGQuality")
    }

    /// Legacy global "small context" switch, superseded by the per-model `ModelConfig.smallContext`.
    /// Kept only so `migrateSmallContextToPerModelIfNeeded()` can read what the user had set; no
    /// production decision may consult it.
    @UserDefaultsBacked("llmImageLightweightPromptEnabled", default: false) static var llmImageLightweightPromptEnabled: Bool

    static func setLLMImageLightweightPromptEnabled(_ enabled: Bool) {
        llmImageLightweightPromptEnabled = enabled
    }

    /// Carry a global small-context choice onto the models it actually applied to (cloud
    /// providers — on-device always ran lean), then clear the global flag so behaviour is
    /// per-model from here on. Safe to run every launch: once the flag is false it is a no-op.
    static func migrateSmallContextToPerModelIfNeeded() {
        guard llmImageLightweightPromptEnabled else { return }
        var models = savedModels
        for i in models.indices {
            let provider = models[i].llmProvider
            if provider != .local && provider != .appleOnDevice && models[i].smallContext == nil {
                models[i].smallContext = true
            }
        }
        guard setSavedModels(models) else { return }  // tried again next launch
        llmImageLightweightPromptEnabled = false
    }

    // MARK: - Perplexity Search

    /// Perplexity API key. Stored in the Keychain (see `KeychainService`).
    static var perplexityAPIKey: String {
        if let key = KeychainService.string(for: "perplexityAPIKey"), !key.isEmpty {
            return key
        }
        return ""
    }

    static func setPerplexityAPIKey(_ key: String) {
        KeychainService.setString(key, for: "perplexityAPIKey")
    }

    static var isPerplexityConfigured: Bool {
        !perplexityAPIKey.isEmpty
    }

    // MARK: - Tavily Search

    /// Tavily API key. Stored in the Keychain (see `KeychainService`).
    static var tavilyAPIKey: String {
        if let key = KeychainService.string(for: "tavilyAPIKey"), !key.isEmpty {
            return key
        }
        return ""
    }

    static func setTavilyAPIKey(_ key: String) {
        KeychainService.setString(key, for: "tavilyAPIKey")
    }

    static var isTavilyConfigured: Bool {
        !tavilyAPIKey.isEmpty
    }

    // MARK: - Brave Search

    /// Brave Search API key. Stored in the Keychain (see `KeychainService`).
    static var braveAPIKey: String {
        if let key = KeychainService.string(for: "braveAPIKey"), !key.isEmpty {
            return key
        }
        return ""
    }

    static func setBraveAPIKey(_ key: String) {
        KeychainService.setString(key, for: "braveAPIKey")
    }

    static var isBraveConfigured: Bool {
        !braveAPIKey.isEmpty
    }

    // MARK: - SearXNG Search

    /// Base URL of a SearXNG instance (e.g. `https://search.example.com`). Stored in UserDefaults.
    static var searxngBaseURL: String {
        UserDefaults.standard.string(forKey: "searxngBaseURL") ?? ""
    }

    static func setSearXNGBaseURL(_ url: String) {
        UserDefaults.standard.set(url.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "searxngBaseURL")
    }

    /// http is accepted, but ATS only lets it through for LAN / `.local` / Tailscale hosts; a public
    /// http instance fails at the ATS layer and search falls through to the next provider.
    static var isSearXNGConfigured: Bool {
        guard let url = URL(string: searxngBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else { return false }
        return true
    }

    // MARK: - Hermes Agent Bridge (Plan CL P5)

    /// Route conversation turns through Hermes Agent on the LAN — over its API server or the
    /// bridge script, per `hermesConnectionKind` (Plan JP).
    /// Like every gateway feature, only effective while Agent Mode is on.
    @UserDefaultsBacked("hermesBridgeEnabled", default: false) static var hermesBridgeEnabled: Bool
    static func setHermesBridgeEnabled(_ enabled: Bool) { hermesBridgeEnabled = enabled }

    @UserDefaultsBacked("hermesBridgeHost", default: "") static var hermesBridgeHost: String
    static func setHermesBridgeHost(_ host: String) { hermesBridgeHost = host }

    @UserDefaultsBacked("hermesBridgePort", default: HermesBridgeProtocol.defaultPort) static var hermesBridgePort: Int
    static func setHermesBridgePort(_ port: Int) { hermesBridgePort = port }

    /// Optional bridge auth token (`?token=`). Stored in the Keychain.
    static var hermesBridgeToken: String {
        KeychainService.string(for: "hermesBridgeToken") ?? ""
    }

    static func setHermesBridgeToken(_ token: String) {
        KeychainService.setString(token, for: "hermesBridgeToken")
    }

    // MARK: - Hermes Agent API server (Plan JP)
    //
    // The host above is shared by both connection kinds; the API server has its own port and its
    // own credential, and the bridge's port and token are untouched.

    /// Which of Hermes's two doors the app talks to. Until the wearer picks one, an install that
    /// already has a bridge host keeps the bridge script and a fresh one starts on the API server
    /// (`HermesConnectionKind.resolved`); `settleHermesConnectionKind()` writes that default down
    /// at launch so typing a host later cannot flip it.
    static var hermesConnectionKind: HermesConnectionKind {
        get {
            HermesConnectionKind.resolved(stored: UserDefaults.standard.string(forKey: hermesConnectionKindKey),
                                          bridgeHost: hermesBridgeHost)
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: hermesConnectionKindKey) }
    }

    static func setHermesConnectionKind(_ kind: HermesConnectionKind) { hermesConnectionKind = kind }

    static let hermesConnectionKindKey = "hermesConnectionKind"

    /// Record the resolved default once, if nothing is stored yet. Idempotent.
    static func settleHermesConnectionKind() {
        guard UserDefaults.standard.string(forKey: hermesConnectionKindKey) == nil else { return }
        hermesConnectionKind = hermesConnectionKind
    }

    @UserDefaultsBacked("hermesAPIPort", default: HermesAgentAPI.defaultPort) static var hermesAPIPort: Int
    static func setHermesAPIPort(_ port: Int) { hermesAPIPort = port }

    /// Hermes's `API_SERVER_KEY`, sent as `Authorization: Bearer`. Stored in the Keychain.
    static var hermesAgentAPIKey: String {
        KeychainService.string(for: HermesAgentAPI.keychainKey) ?? ""
    }

    static func setHermesAgentAPIKey(_ key: String) {
        KeychainService.setString(key.trimmingCharacters(in: .whitespacesAndNewlines), for: HermesAgentAPI.keychainKey)
    }

    // MARK: - Privacy Filter

    static let privacyFilterKey = "privacyFilterEnabled"

    /// Off until chosen, except that a new install in the EEA starts with it on
    /// (`BystanderBlurRegionDefault`, which stores the value).
    static var privacyFilterEnabled: Bool {
        get { PolicyEnvelope.bool(.privacyFilterEnabled, stored: UserDefaults.standard.object(forKey: privacyFilterKey) as? Bool ?? false) }
        set {
            guard !PolicyEnvelope.isLocked(.privacyFilterEnabled) else { return }
            UserDefaults.standard.set(newValue, forKey: privacyFilterKey)
        }
    }

    static func setPrivacyFilterEnabled(_ enabled: Bool) { privacyFilterEnabled = enabled }

    // MARK: - Instant Replay

    /// Keep the last minute the glasses camera already showed, while it streams for something
    /// else, so a moment that has just happened can be saved. **Off by default**: it keeps video
    /// of other people without a fresh request each time. An organisation profile may pin it off
    /// (`SettingKey.instantReplayEnabled`), never on.
    static var instantReplayEnabled: Bool {
        get {
            PolicyEnvelope.bool(.instantReplayEnabled,
                                stored: UserDefaults.standard.object(forKey: "instantReplayEnabled") as? Bool ?? false)
        }
        set {
            guard !PolicyEnvelope.isLocked(.instantReplayEnabled) else { return }
            UserDefaults.standard.set(newValue, forKey: "instantReplayEnabled")
        }
    }

    /// How much Instant Replay keeps: 30 s, a minute (the default) or 2 minutes.
    static var instantReplayBufferSeconds: TimeInterval {
        get {
            let stored = UserDefaults.standard.double(forKey: "instantReplayBufferSeconds")
            return ReplayBufferPlan.bufferChoices.contains(stored) ? stored : ReplayBufferPlan.defaultBufferSeconds
        }
        set {
            guard ReplayBufferPlan.bufferChoices.contains(newValue) else { return }
            UserDefaults.standard.set(newValue, forKey: "instantReplayBufferSeconds")
        }
    }

    /// Developer panel: measure each glasses stream's frame cadence for its first minute and write
    /// the reading to the camera log (Instant Replay P0). Off by default.
    @UserDefaultsBacked("frameCadenceLoggingEnabled", default: false) static var frameCadenceLoggingEnabled: Bool

    // MARK: - Agent Vision Attachment (Plan CN)

    /// Whether a delegated remote-agent task may carry a still from the wearer's camera.
    ///
    /// **Deliberately distinct from `agentModeEnabled`**, so a frame can be withheld while text
    /// tasks still dispatch. Default **on** since Plan EH P1: the gateway's `attachments` schema and
    /// its advertised per-image ceiling answered the question CN shipped default-off on. That
    /// reading has not yet been exercised against a live gateway; EH P4 is the check.
    @UserDefaultsBacked("agentVisionAttachmentEnabled", default: true)
    static var agentVisionAttachmentEnabled: Bool

    static func setAgentVisionAttachmentEnabled(_ enabled: Bool) { agentVisionAttachmentEnabled = enabled }

    /// Beyond this age a held pin is a forgotten pin, not a statement about the present.
    @UserDefaultsBacked("agentVisionAttachmentMaxPinAge",
                        default: AgentAttachmentPolicy.defaultMaxPinAge)
    static var agentVisionAttachmentMaxPinAge: TimeInterval

    /// Category-only privacy reporting in vision prompts (Plan CJ item 4): the model reports
    /// *that* a sensitive item is visible but is schema-forbidden from transcribing its content.
    /// Default on — the language-side complement to the pixel-side face blur above.
    @UserDefaultsBacked("visionPrivacyCategoriesEnabled", default: true) static var visionPrivacyCategoriesEnabled: Bool

    static func setVisionPrivacyCategoriesEnabled(_ enabled: Bool) { visionPrivacyCategoriesEnabled = enabled }

    // MARK: - Health Data Sharing with AI

    /// Whether HealthKit-derived data (e.g. workout history) may be sent to the
    /// configured LLM provider as tool-call context.
    ///
    /// Apple App Review Guideline 5.1.3 requires explicit user consent before
    /// HealthKit data is disclosed to a third party — and an LLM API is a third
    /// party. This MUST default to false (opt-in). On-device tracking, form
    /// analysis, and saving workouts to Apple Health do not require it; only
    /// transmitting Health-read data off-device does.
    @UserDefaultsBacked("shareHealthDataWithAI", default: false) static var shareHealthDataWithAI: Bool

    static func setShareHealthDataWithAI(_ enabled: Bool) { shareHealthDataWithAI = enabled }

    // MARK: - Listening Toggle

    /// Master switch for wake word detection + Live Activity.
    /// When disabled, the app stops listening for wake words and ends the Live Activity.
    /// Can be toggled from Settings, Siri Shortcuts, or the Live Activity power button.
    static var listeningEnabled: Bool {
        let key = "listeningEnabled"
        // Prefer App Group defaults so widget/control toggles are visible immediately.
        let shared = SharedAppState.defaults
        if shared.object(forKey: key) != nil {
            return shared.bool(forKey: key)
        }
        if UserDefaults.standard.object(forKey: key) == nil {
            return true // Default enabled
        }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func setListeningEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "listeningEnabled")
        SharedAppState.defaults.set(enabled, forKey: "listeningEnabled")
        // Off then on is awake again (Plan ON).
        if !enabled { AssistantSleepStore().since = nil }
    }

    // MARK: - Scene Narration (Plan CV)

    /// Whether continuous scene narration is available. Off by default: it runs the on-device VLM
    /// continuously, which is the most expensive thing in the app.
    ///
    /// This gates *availability*, not speech. The mode itself starts silent — watching and
    /// accumulating grounding context — and speaking is a separate, explicit request.
    static var sceneNarrationEnabled: Bool {
        UserDefaults.standard.bool(forKey: "sceneNarrationEnabled")
    }

    static func setSceneNarrationEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "sceneNarrationEnabled")
    }

    // MARK: - Accent Color

    static var accentColorName: String {
        UserDefaults.standard.string(forKey: "accentColorName") ?? AppAccent.defaultPresetID
    }

    static func setAccentColorName(_ name: String) {
        UserDefaults.standard.set(name, forKey: "accentColorName")
    }

    /// The accent the organisation's profile locks every screen to, as `#RRGGBB`. Nil — no
    /// profile, or one that does not say — leaves the colour to the person. Written only by a
    /// profile; there is no setter on purpose.
    static var organizationAccentColor: String? {
        let stored = UserDefaults.standard.string(forKey: "organizationAccentColor") ?? ""
        let raw = PolicyEnvelope.string(.organizationAccentColor, stored: stored)
        return AppAccent.hexValue(raw) == nil ? nil : raw
    }

    // MARK: - Tool definitions on demand (Plan IU)

    /// When the request sends only a core set of full tool definitions and the model looks up the
    /// rest (`ToolExposurePolicy`). The organisation's pin wins; otherwise the wearer's choice,
    /// Automatic by default. Read once at the start of a turn: a turn in flight keeps its mode.
    static var toolDefinitionsMode: ToolDefinitionsMode {
        organizationToolDefinitionsMode ?? userToolDefinitionsMode
    }

    /// The wearer's own choice, whatever the organisation pinned.
    static var userToolDefinitionsMode: ToolDefinitionsMode {
        UserDefaults.standard.string(forKey: "toolDefinitionsMode").flatMap(ToolDefinitionsMode.init(rawValue:))
            ?? .automatic
    }

    static func setToolDefinitionsMode(_ mode: ToolDefinitionsMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: "toolDefinitionsMode")
    }

    /// The mode the organisation's profile pins, or nil — no profile, or one that does not say.
    /// Written only by a profile; there is no setter on purpose.
    static var organizationToolDefinitionsMode: ToolDefinitionsMode? {
        let stored = UserDefaults.standard.string(forKey: "organizationToolDefinitionsMode") ?? ""
        return ToolDefinitionsMode(rawValue: PolicyEnvelope.string(.organizationToolDefinitionsMode, stored: stored))
    }

    // MARK: - Mic Route (Plan CL P3)

    /// Unified capture route: phone / glasses / headset. Migrates the old
    /// `useGlassesMicForWakeWord` boolean (whose default was glasses-on).
    static var micRoute: MicRoute {
        let route = storedMicRoute
        // A beta's saved route is no route in a build without glasses.
        return MicRoute.available.contains(route) ? route : .phone
    }

    private static var storedMicRoute: MicRoute {
        if let raw = UserDefaults.standard.string(forKey: "micRoute"),
           let route = MicRoute(rawValue: raw) {
            return route
        }
        return useGlassesMicForWakeWord ? .glasses : .phone
    }

    /// Plan LC §2.5: the route a conversation actually captures on — `micRoute`, except that
    /// **Glasses Mic** becomes the iPhone mic while the Meta Display is on (the glasses' hands-free
    /// mic ends the display session). Capture paths read this; Settings and hints read `micRoute`.
    static var conversationMicRoute: MicRoute {
        LensMicPolicy.conversationRoute(preferred: micRoute, lensOn: lensIsOn,
                                        keepPhoneMic: lensKeepsPhoneMic)
    }

    /// The HUD switch is on and a Meta Display is connected.
    static var lensIsOn: Bool { glassesDisplayEnabled && LensMicPolicy.metaDisplayPresent }

    /// Plan LC §2.5: the rollback for `conversationMicRoute`. On by default.
    @UserDefaultsBacked("lensKeepsPhoneMic", default: true) static var lensKeepsPhoneMic: Bool

    static func setMicRoute(_ route: MicRoute) {
        UserDefaults.standard.set(route.rawValue, forKey: "micRoute")
        // Keep the legacy boolean coherent for anything that still reads it.
        UserDefaults.standard.set(route == .glasses, forKey: "useGlassesMicForWakeWord")
    }

    /// Legacy boolean, kept for migration and old readers. `.headset` counts
    /// as "not glasses" — the whole point is keeping the glasses link idle.
    static var useGlassesMicForWakeWord: Bool {
        let key = "useGlassesMicForWakeWord"
        if UserDefaults.standard.object(forKey: key) == nil { return true }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func setUseGlassesMicForWakeWord(_ enabled: Bool) {
        setMicRoute(enabled ? .glasses : .phone)
    }

    // MARK: - Wake-word audio (Plan GU)

    /// Where the idle wake-word listener waits. `micRoute` stays the conversation mic. Default
    /// iPhone: media on Bluetooth stays in full quality while the app waits, and the glasses'
    /// radio is spared. The setting is the rollback.
    static var wakeListenMic: WakeListenMic {
        UserDefaults.standard.string(forKey: "wakeListenMic").flatMap(WakeListenMic.init(rawValue:)) ?? .iPhone
    }

    static func setWakeListenMic(_ mic: WakeListenMic) {
        UserDefaults.standard.set(mic.rawValue, forKey: "wakeListenMic")
    }

    /// How replies are played on a Bluetooth conversation mic. Default call quality (the link held,
    /// always interruptible) until the switch is measured on device.
    static var replyAudioMode: ReplyAudioMode {
        UserDefaults.standard.string(forKey: "replyAudioMode").flatMap(ReplyAudioMode.init(rawValue:)) ?? .callQuality
    }

    static func setReplyAudioMode(_ mode: ReplyAudioMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: "replyAudioMode")
    }

    /// Whether the soft pad plays while the assistant works on a request
    /// (`TextToSpeechService.startThinkingSound()`). Default on. Off, nothing plays and VoiceOver
    /// says "Thinking" instead. Asked for after a support report heard it as a buzz on a call link.
    @UserDefaultsBacked("thinkingSoundEnabled", default: true) static var thinkingSoundEnabled: Bool

    /// "Switch time limit" for Automatic reply audio, seconds, clamped to 0.3–2.0. Default 0.7.
    static var replySwitchTimeLimit: Double {
        guard UserDefaults.standard.object(forKey: "replySwitchTimeLimit") != nil else {
            return ReplyRoutePolicy.defaultThreshold
        }
        return ReplyRoutePolicy.clampedThreshold(UserDefaults.standard.double(forKey: "replySwitchTimeLimit"))
    }

    static func setReplySwitchTimeLimit(_ seconds: Double) {
        UserDefaults.standard.set(ReplyRoutePolicy.clampedThreshold(seconds), forKey: "replySwitchTimeLimit")
    }

    /// The wake-word speech gate (full recognition only while somebody talks). Off until P2 shows
    /// no missed wakes; a switch in Voice & Triggers › Experimental.
    static var wakeSpeechGateEnabled: Bool {
        get { ExperimentalFeaturePolicy.isOn(.wakeSpeechGate) }
        set { ExperimentalFeaturePolicy.setOn(.wakeSpeechGate, newValue) }
    }

    /// Plan CU P2 PR2 — acoustic end-of-turn: the bundled on-device Silero detector decides when
    /// the wearer has stopped talking, instead of the silence timer alone. Off until CU P5 tunes
    /// it on device; a switch in Voice & Triggers › Experimental. Read once per utterance, so a flip applies from the
    /// next one and never mid-sentence. Off is exactly the timer-only behaviour.
    static var acousticEndOfTurnEnabled: Bool {
        get { ExperimentalFeaturePolicy.isOn(.acousticEndOfTurn) }
        set { ExperimentalFeaturePolicy.setOn(.acousticEndOfTurn, newValue) }
    }

    /// Measured conversation-mic switch times per device (opaque key), for Automatic reply audio.
    static var micSwitchTimes: SwitchTimeLedger {
        guard let data = UserDefaults.standard.data(forKey: "micSwitchTimes"),
              let ledger = try? JSONDecoder().decode(SwitchTimeLedger.self, from: data) else {
            return SwitchTimeLedger()
        }
        return ledger
    }

    static func setMicSwitchTimes(_ ledger: SwitchTimeLedger) {
        if let data = try? JSONEncoder().encode(ledger) {
            UserDefaults.standard.set(data, forKey: "micSwitchTimes")
        }
    }

    /// Use on-device speech recognition for the always-on wake-word listener (Plan BE). Default on:
    /// short-phrase spotting doesn't need the server, and streaming mic audio to Apple 24/7 is the
    /// biggest steady battery/data drain. Real queries still use server recognition.
    static var onDeviceWakeWordEnabled: Bool {
        let key = "onDeviceWakeWordEnabled"
        if UserDefaults.standard.object(forKey: key) == nil { return true }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func setOnDeviceWakeWordEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "onDeviceWakeWordEnabled")
    }

    // MARK: - Audio-Only Mode

    /// When enabled, disables video frame streaming to save battery. Voice still works.
    @UserDefaultsBacked("audioOnlyMode", default: false) static var audioOnlyMode: Bool

    static func setAudioOnlyMode(_ enabled: Bool) { audioOnlyMode = enabled }

    // MARK: - Meeting Agendas

    static let meetingAgendaOffersKey = "meetingAgendaOffersEnabled"

    /// Offer the list-formatted agenda in a calendar event's notes when the event starts. Off by
    /// default: reading someone's invites aloud is something they ask for, not a surprise.
    @UserDefaultsBacked(meetingAgendaOffersKey, default: false) static var meetingAgendaOffersEnabled: Bool

    // MARK: - My Day

    /// Phone/audio-first everyday briefing. Off by default while the MVP rolls out; disabling it
    /// hides its surface and scheduled trigger without changing Calendar or Reminders data.
    @UserDefaultsBacked("myDayEnabled", default: false) static var myDayEnabled: Bool

    static func setMyDayEnabled(_ enabled: Bool) {
        myDayEnabled = enabled
        if enabled {
            MyDayMetricsStore.shared.record(.optedIn, at: Date())
        }
    }

    @UserDefaultsBacked("myDayTransportMode", default: MyDayTransportMode.walking.rawValue)
    private static var myDayTransportModeRaw: String

    static var myDayTransportMode: MyDayTransportMode {
        get { MyDayTransportMode(rawValue: myDayTransportModeRaw) ?? .walking }
        set { myDayTransportModeRaw = newValue.rawValue }
    }

    @UserDefaultsBacked("myDayTravelBufferMinutes", default: 10)
    private static var storedMyDayTravelBufferMinutes: Int

    static var myDayTravelBufferMinutes: Int {
        get { min(60, max(0, storedMyDayTravelBufferMinutes)) }
        set { storedMyDayTravelBufferMinutes = min(60, max(0, newValue)) }
    }

    @UserDefaultsBacked("myDayTravelOrigin", default: MyDayTravelOrigin.currentLocation.rawValue)
    private static var myDayTravelOriginRaw: String

    static var myDayTravelOrigin: MyDayTravelOrigin {
        get { MyDayTravelOrigin(rawValue: myDayTravelOriginRaw) ?? .currentLocation }
        set { myDayTravelOriginRaw = newValue.rawValue }
    }

    /// Explicit user-entered fallbacks. Event locations and resolved routes are never persisted.
    @UserDefaultsBacked("myDayHomeAddress", default: "") static var myDayHomeAddress: String
    @UserDefaultsBacked("myDayWorkAddress", default: "") static var myDayWorkAddress: String

    /// Content-free delivery state prevents one leave-by occurrence being repeated after relaunch.
    @UserDefaultsBacked("myDayLastDeliveredLeaveByID", default: "")
    static var myDayLastDeliveredLeaveByID: String

    // MARK: - Trip Reminders (Plan OK P2)

    /// Reminders from a tour's bookings: checking in, the airport and stays. On by default, since they
    /// come only from bookings the wearer kept.
    @UserDefaultsBacked("tripRemindersEnabled", default: true) static var tripRemindersEnabled: Bool
    @UserDefaultsBacked("tripCheckInHours", default: 24) static var tripCheckInHours: Int
    @UserDefaultsBacked("tripInternationalMinutes", default: 120) static var tripInternationalMinutes: Int
    @UserDefaultsBacked("tripDomesticMinutes", default: 60) static var tripDomesticMinutes: Int
    /// Minutes after midnight.
    @UserDefaultsBacked("tripStayMinute", default: 8 * 60) static var tripStayMinute: Int

    // MARK: - Glasses Display (in-lens HUD)

    /// When enabled, AI responses and ambient captions are mirrored to the
    /// Ray-Ban Display in-lens HUD. No-ops on glasses without a display.
    @UserDefaultsBacked("glassesDisplayEnabled", default: false) static var glassesDisplayEnabled: Bool

    /// Plan LC §1: moving the switch by hand answers the connect-time offer too, so it is never
    /// asked after the wearer has already chosen.
    static func setGlassesDisplayEnabled(_ enabled: Bool) {
        glassesDisplayEnabled = enabled
        displayOfferAnswered = true
        if enabled { displayDeclined = false }
    }

    /// None was chosen as the display on the glasses page (`GlassesDisplayChoice`). Cleared by
    /// choosing a display or switching it on.
    @UserDefaultsBacked("displayDeclined", default: false) static var displayDeclined: Bool

    /// Plan LC §1: the "Your glasses have a display" offer was answered (Turn on, Not now, or the
    /// switch moved by hand). Asked once per install.
    @UserDefaultsBacked("displayOfferAnswered", default: false) static var displayOfferAnswered: Bool

    /// Display glasses have been connected to this phone at least once. Remembered because the
    /// live capability is true only while they are connected, and Devices & Privacy › Glasses keeps
    /// the display settings for someone who has them whether or not they are on now
    /// (`DisplaySettingsPlacement`). Never cleared.
    @UserDefaultsBacked("displayGlassesSeen", default: false) static var displayGlassesSeen: Bool

    /// Meta AI has registered this app at least once. Never cleared: it tells a phone whose Meta link
    /// hasn't been read yet from one that has never had Meta's glasses (Plan MF P0).
    @UserDefaultsBacked("hasRegisteredWithMeta", default: false) static var hasRegisteredWithMeta: Bool

    /// Plan KP §8 rule 5: while another app has the Display, the first answer spoken is followed
    /// once by "Your display's busy…" (once per stretch). On by default (decision 9).
    @UserDefaultsBacked("displayBusyHintEnabled", default: true) static var displayBusyHintEnabled: Bool

    static func setDisplayBusyHintEnabled(_ enabled: Bool) { displayBusyHintEnabled = enabled }

    /// Plan KP §4: up to three suggested next questions under an answer on a glasses display, as
    /// buttons. The model writes them at the end of its reply only while this is on and a display
    /// shows answers (`FollowUpPrompt`). On by default (decision 5).
    @UserDefaultsBacked("followUpsOnDisplayEnabled", default: true) static var followUpsOnDisplayEnabled: Bool

    static func setFollowUpsOnDisplayEnabled(_ enabled: Bool) { followUpsOnDisplayEnabled = enabled }

    /// Display & HUD › Highlight colour: what the app draws itself on the lens (manual-page marks,
    /// the turn arrow). Native lens text keeps the Display's own
    /// white and grey. Standard by default (`LensHighlightColour`).
    static var lensHighlightColour: LensHighlightColour {
        get { LensHighlightColour.stored() }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: LensHighlightColour.storageKey) }
    }

    /// Display & HUD › Answers on the lens (Plan MG decision 5): on the Meta Display, an answer is
    /// one view the band scrolls (Scroll, the default) or pages turned with Next (Pages).
    static var lensAnswerStyle: LensAnswerStyle {
        get { LensAnswerStyle.stored() }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: LensAnswerStyle.storageKey) }
    }

    /// Display & HUD › Keep answers up (Plan MU §4, decision 2): on the Meta Display, the reading
    /// view stays until it is closed (the default) or clears after 3 minutes without a press.
    static var lensAnswerLifetime: LensAnswerLifetime {
        get { LensAnswerLifetime.stored() }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: LensAnswerLifetime.storageKey) }
    }

    // MARK: - Memory loop (self-improving)

    /// When on, the assistant offers a spoken nudge after you state a durable fact or repeat a
    /// multi-step request ("say 'remember it'" / "save that as a skill"). Off by default. When
    /// Agent Mode is also on, those are auto-saved silently instead of nudged.
    @UserDefaultsBacked("memoryNudgesEnabled", default: false) static var memoryNudgesEnabled: Bool

    static func setMemoryNudgesEnabled(_ enabled: Bool) { memoryNudgesEnabled = enabled }

    /// When on, a completed turn is also read by the configured model for relationships the
    /// on-device patterns miss, and what it finds enters the knowledge graph as an unconfirmed
    /// claim until it is heard again. Off by default, and inert unless Agent Mode is on, HIPAA
    /// mode is off, and the active model runs in the cloud — the turn's text has to leave the
    /// device for this, which is the whole reason it is a separate switch.
    @UserDefaultsBacked("brainEnrichmentEnabled", default: false) static var brainEnrichmentEnabled: Bool

    static func setBrainEnrichmentEnabled(_ enabled: Bool) { brainEnrichmentEnabled = enabled }

    /// Plan KK P2: when on, the messages a long conversation's requests no longer carry word for
    /// word are written up as short dated notes after each reply, by the same model the
    /// conversation uses, and counted in Usage. On by default and not behind Agent Mode (owner
    /// decision 1): it sends nothing that model was not already sent in the same conversation.
    /// Never runs in HIPAA mode (decision 3) or on an on-device model.
    @UserDefaultsBacked("conversationTimelineEnabled", default: true) static var conversationTimelineEnabled: Bool

    static func setConversationTimelineEnabled(_ enabled: Bool) { conversationTimelineEnabled = enabled }

    /// Plan LQ: when on, a finished conversation gets a short note of what was decided, learned or
    /// left to do, written by the model that answered it, so other conversations and Memory can
    /// find it. On by default and not behind Agent Mode (decision 1): it sends the wearer's words
    /// to the model they already went to, once per conversation. Never in HIPAA mode, never for a
    /// job's conversation. An organisation profile may pin it off
    /// (`SettingKey.conversationDigestsEnabled`), never on; the stored value is the wearer's.
    static var conversationDigestsEnabled: Bool {
        get {
            PolicyEnvelope.bool(.conversationDigestsEnabled,
                                stored: UserDefaults.standard.object(forKey: "conversationDigestsEnabled") as? Bool ?? true)
        }
        set {
            guard !PolicyEnvelope.isLocked(.conversationDigestsEnabled) else { return }
            UserDefaults.standard.set(newValue, forKey: "conversationDigestsEnabled")
        }
    }

    static func setConversationDigestsEnabled(_ enabled: Bool) { conversationDigestsEnabled = enabled }

    /// Plan LU: whether a private conversation may start ("off the record", the header and Chat
    /// list menu items, the watch button). On by default (decision 6). An organisation profile may
    /// pin it off (`SettingKey.privateConversationsAllowed`), never on; the stored value is the
    /// wearer's. A job refuses a private conversation whatever this says.
    static var privateConversationsAllowed: Bool {
        get {
            PolicyEnvelope.bool(.privateConversationsAllowed,
                                stored: UserDefaults.standard.object(forKey: "privateConversationsAllowed") as? Bool ?? true)
        }
        set {
            guard !PolicyEnvelope.isLocked(.privateConversationsAllowed) else { return }
            UserDefaults.standard.set(newValue, forKey: "privateConversationsAllowed")
        }
    }

    static func setPrivateConversationsAllowed(_ allowed: Bool) { privateConversationsAllowed = allowed }

    /// Plan NZ decision 4: whether memory may be brought from another assistant (a pasted list or
    /// an export, on the Memory screen). Allowed by default; an organisation profile may pin
    /// it off (`SettingKey.memoryImportAllowed`), never on. There is no switch of the wearer's own:
    /// nothing is brought in unless they start it. Medical Compliance mode refuses an import
    /// whatever this says (`AssistantImportAvailability`).
    static var memoryImportAllowed: Bool {
        PolicyEnvelope.bool(.memoryImportAllowed,
                            stored: UserDefaults.standard.object(forKey: "memoryImportAllowed") as? Bool ?? true)
    }

    // MARK: - Teleprompter

    /// Default pacing mode for new teleprompter sessions.
    static var teleprompterMode: PacingMode {
        if let raw = UserDefaults.standard.string(forKey: "teleprompterMode"),
           let mode = PacingMode(rawValue: raw) {
            return mode
        }
        return .audioPaced
    }

    static func setTeleprompterMode(_ mode: PacingMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: "teleprompterMode")
    }

    /// Auto-scroll words-per-minute (also the live "faster/slower" baseline).
    static var teleprompterWPM: Int {
        let stored = UserDefaults.standard.integer(forKey: "teleprompterWPM")
        return PacingSpeed.wpmRange.contains(stored) ? stored : 130
    }

    static func setTeleprompterWPM(_ value: Int) {
        UserDefaults.standard.set(value, forKey: "teleprompterWPM")
    }

    /// How many lines ahead of the spoken word the active line sits (audio-paced lead).
    static var teleprompterLead: Int {
        if UserDefaults.standard.object(forKey: "teleprompterLead") == nil { return 1 }
        let stored = UserDefaults.standard.integer(forKey: "teleprompterLead")
        return PacingSpeed.leadRange.contains(stored) ? stored : 1
    }

    static func setTeleprompterLead(_ value: Int) {
        UserDefaults.standard.set(value, forKey: "teleprompterLead")
    }

    /// Plan LC §6: audio-paced sessions turn a whole page when its last words are heard
    /// (`TeleprompterPageFollow`) instead of moving a line at a time. Off by default.
    @UserDefaultsBacked("teleprompterPageFollow", default: false) static var teleprompterPageFollow: Bool

    // MARK: - Browser Streaming Relay

    /// The MJPEG relay is **per-deployment**: whoever runs one pays for it, sees every room id that
    /// passes through it and can read every frame. So the app ships no relay address at all — this
    /// stays empty until an operator enters their own in Settings > Field Assist, and browser
    /// streaming refuses to start until they do. Do not reintroduce a fallback host here.
    static var webRTCSignalingURL: String {
        UserDefaults.standard.string(forKey: "webRTCSignalingURL") ?? ""
    }

    static func setWebRTCSignalingURL(_ url: String) {
        UserDefaults.standard.set(url, forKey: "webRTCSignalingURL")
    }

    /// Base URL of the viewer page served by that same operator-run relay; the room code is
    /// appended to it. Empty by default for the same reason.
    static var webRTCViewerBaseURL: String {
        UserDefaults.standard.string(forKey: "webRTCViewerBaseURL") ?? ""
    }

    static func setWebRTCViewerBaseURL(_ url: String) {
        UserDefaults.standard.set(url, forKey: "webRTCViewerBaseURL")
    }

    // MARK: - Intent Classifier

    @UserDefaultsBacked("intentClassifierEnabled", default: false) static var intentClassifierEnabled: Bool

    static func setIntentClassifierEnabled(_ enabled: Bool) { intentClassifierEnabled = enabled }

    // MARK: - Smart Camera

    /// When enabled, automatically activates the glasses camera when a vision-related query is detected.
    /// Saves battery by keeping the camera off for text-only questions.
    static var smartCameraEnabled: Bool {
        let key = "smartCameraEnabled"
        if UserDefaults.standard.object(forKey: key) == nil {
            return true // Default enabled
        }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func setSmartCameraEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "smartCameraEnabled")
    }

    /// Seconds to keep the camera active after a vision query (for follow-up questions).
    static var smartCameraCooldown: TimeInterval {
        let val = UserDefaults.standard.double(forKey: "smartCameraCooldown")
        return val > 0 ? val : 5.0
    }

    static func setSmartCameraCooldown(_ seconds: TimeInterval) {
        UserDefaults.standard.set(seconds, forKey: "smartCameraCooldown")
    }

    /// Camera behavior for the active preset: "smart", "always", or nil (default = smart if enabled).
    static var activePresetCameraBehavior: String? {
        activePreset?.cameraBehavior
    }

    // MARK: - User Memory

    static var userMemoryEnabled: Bool {
        let key = "userMemoryEnabled"
        if UserDefaults.standard.object(forKey: key) == nil {
            return true // Default enabled
        }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func setUserMemoryEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "userMemoryEnabled")
    }

    // MARK: - Skill Retrieval

    /// When `true`, the skill stores inject only the skills relevant to the current turn (exact
    /// trigger matches + top-K by embedding similarity) instead of dumping the whole library.
    /// **Default on** (beta) — a no-op below `skillRetrievalMinCount` skills (so most users are
    /// unaffected), and exact trigger matches are always kept; it only trims once the bank grows.
    /// Set off to restore the unconditional dump. See [[SkillRetriever]].
    static var skillRetrievalEnabled: Bool {
        let key = "skillRetrievalEnabled"
        if UserDefaults.standard.object(forKey: key) == nil { return true }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func setSkillRetrievalEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "skillRetrievalEnabled")
    }

    /// Soft budget: how many skills to inject when retrieval is on (exact trigger matches are always
    /// kept and may exceed this). Falls back to a sensible default when unset.
    static var skillRetrievalTopK: Int {
        let v = UserDefaults.standard.integer(forKey: "skillRetrievalTopK")
        return v > 0 ? v : 6
    }

    /// Floor below which retrieval is a no-op (dumping a handful is cheaper than ranking them).
    static var skillRetrievalMinCount: Int {
        let key = "skillRetrievalMinCount"
        if UserDefaults.standard.object(forKey: key) == nil { return 8 }
        return UserDefaults.standard.integer(forKey: key)
    }

    // MARK: - Project Memory

    /// When `true`, notes scoped to the active Field Assist job (see [[ProjectMemory]]) are injected
    /// into the prompt while that job is active. **Default on** (beta) — purely additive context that
    /// only appears with an active job and saved notes; without it, `project_note` would save notes
    /// that never surface. Flag is the kill-switch.
    static var projectMemoryEnabled: Bool {
        let key = "projectMemoryEnabled"
        if UserDefaults.standard.object(forKey: key) == nil { return true }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func setProjectMemoryEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "projectMemoryEnabled")
    }

    // MARK: - User Memory Retrieval

    /// When `true`, the shared-memory injection passes the current turn as a query to
    /// `SemanticMemoryStore.systemPromptContext(query:)`, so only the facts relevant to the turn are
    /// injected (its existing top-8 semantic search) instead of dumping every fact. **Default on**
    /// (beta) — leaner token use; falls back to a full dump when the search returns nothing. Set off
    /// to restore the unconditional dump.
    static var userMemoryRetrievalEnabled: Bool {
        let key = "userMemoryRetrievalEnabled"
        if UserDefaults.standard.object(forKey: key) == nil { return true }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func setUserMemoryRetrievalEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "userMemoryRetrievalEnabled")
    }

    // MARK: - Contextual Embeddings

    /// When `true`, [[Embedder]] prefers the transformer `NLContextualEmbedding` over the lookup-based
    /// `NLEmbedding` for semantic search (sharper RAG + memory retrieval). **Default off** — it downloads
    /// an OTA asset on first use and, being a different model, re-embeds stored vectors via the version
    /// stamp (a one-time cost). Until the asset is present, `Embedder` transparently falls back to
    /// `NLEmbedding`, so flipping this on is safe. Enable on-device to validate the quality lift.
    @UserDefaultsBacked("contextualEmbeddingEnabled", default: false) static var contextualEmbeddingEnabled: Bool

    static func setContextualEmbeddingEnabled(_ enabled: Bool) { contextualEmbeddingEnabled = enabled }

    /// Field Assist's manual search uses the contextual model (Plan IV P4) — **on by default**,
    /// for the vault manuals only; everything else keeps the switch above. Settings › Field Assist
    /// shows it as "Smarter manual search". Turning it either way re-indexes the vault manuals
    /// once in the background, and search keeps answering from the old index until the new one
    /// is complete. Until the model's asset is on the device the manuals stay on the standard
    /// model.
    @UserDefaultsBacked("fieldAssistContextualSearchEnabled", default: true)
    static var fieldAssistContextualSearchEnabled: Bool

    /// The model Field Assist's manual search embeds with (Plan KQ P2): Standard, Smarter (the
    /// contextual model above, the default) or Search-trained (downloaded when chosen). Before a
    /// choice is stored it reads the old switch, so no install changes model on upgrade, and
    /// setting it keeps the old switch in step (on for anything but Standard).
    /// An organisation's profile pin wins (Plan KQ P2b); the setter only ever writes the wearer's own.
    static var fieldAssistManualSearchModel: ManualSearchModel {
        get { organizationManualSearchModel ?? userManualSearchModel }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "fieldAssistManualSearchModel")
            fieldAssistContextualSearchEnabled = newValue != .standard
        }
    }

    /// The wearer's own choice, whatever the organisation pinned.
    static var userManualSearchModel: ManualSearchModel {
        ManualSearchModel.resolve(stored: UserDefaults.standard.string(forKey: "fieldAssistManualSearchModel"),
                                  legacySmarter: fieldAssistContextualSearchEnabled)
    }

    /// The model the organisation's profile pins, or nil — no profile, or one that does not say.
    /// Written only by a profile; there is no setter on purpose.
    static var organizationManualSearchModel: ManualSearchModel? {
        let stored = UserDefaults.standard.string(forKey: "organizationManualSearchModel") ?? ""
        return ManualSearchModel(rawValue: PolicyEnvelope.string(.organizationManualSearchModel, stored: stored))
    }

    // MARK: - Model pricing overrides (Plan AU — Settings editor)

    /// User edits to the bundled `ModelPricing` table (USD per 1M tokens), keyed by
    /// the same model-id prefixes. Persisted locally; applied over the defaults.
    static var modelPricingOverrides: [String: ModelPricing.Rate] {
        guard let data = UserDefaults.standard.data(forKey: "modelPricingOverrides"),
              let dict = try? JSONDecoder().decode([String: ModelPricing.Rate].self, from: data) else { return [:] }
        return dict
    }

    /// Persist the overrides and apply them to the live `ModelPricing` table.
    static func setModelPricingOverrides(_ overrides: [String: ModelPricing.Rate]) {
        if let data = try? JSONEncoder().encode(overrides) {
            UserDefaults.standard.set(data, forKey: "modelPricingOverrides")
        }
        ModelPricing.overrides = overrides
    }

    /// Load persisted pricing overrides into `ModelPricing` (call once at launch).
    static func applyModelPricingOverrides() {
        ModelPricing.overrides = modelPricingOverrides
    }

    // MARK: - Cost controls (Plan GB P5)

    /// Estimated-token allowance for the history an API request carries (`APIHistoryBudget`).
    /// 0 turns the budget off. The ChatGPT subscription keeps FM's own budget.
    static var apiHistoryTokenBudget: Int {
        get { UserDefaults.standard.object(forKey: "apiHistoryTokenBudget") as? Int ?? APIHistoryBudget.defaultAllowance }
        set { UserDefaults.standard.set(max(0, newValue), forKey: "apiHistoryTokenBudget") }
    }

    /// Daily and monthly spend caps in USD for priced API usage. 0 = no cap.
    static var dailySpendCapUSD: Double {
        get { UserDefaults.standard.double(forKey: "dailySpendCapUSD") }
        set { UserDefaults.standard.set(max(0, newValue), forKey: "dailySpendCapUSD") }
    }

    static var monthlySpendCapUSD: Double {
        get { UserDefaults.standard.double(forKey: "monthlySpendCapUSD") }
        set { UserDefaults.standard.set(max(0, newValue), forKey: "monthlySpendCapUSD") }
    }

    /// Opt-in: at a cap, switch to the next cheaper saved model instead of asking. Off by default —
    /// an unannounced model change undermines reliable answers (decided 2026-09-30).
    static var spendCapFallbackToCheaperModel: Bool {
        get { UserDefaults.standard.bool(forKey: "spendCapFallbackToCheaperModel") }
        set { UserDefaults.standard.set(newValue, forKey: "spendCapFallbackToCheaperModel") }
    }

    /// The cap window the wearer last agreed to go past (`SpendCapPolicy.Window.key`), so one
    /// confirmation covers the rest of that day or month.
    static var spendCapOverrideWindow: String? {
        get { UserDefaults.standard.string(forKey: "spendCapOverrideWindow") }
        set { UserDefaults.standard.set(newValue, forKey: "spendCapOverrideWindow") }
    }

    // MARK: - Daily allowance (Plan NH)

    /// The preference key behind `meterAsStoreBuild`, for the Developer panel's switch.
    static let meterAsStoreBuildKey = "meterAsStoreBuild"

    /// Developer setting: meter a TestFlight, Xcode or simulator build as if it were installed from
    /// the App Store, to try the allowance and the paywall. Off by default: those builds are
    /// unmetered, because sandbox subscriptions renew daily and stop after six renewals (decision 9).
    @UserDefaultsBacked("meterAsStoreBuild", default: false) static var meterAsStoreBuild: Bool

    // MARK: - Content-Aware Frame Gate (Plan AT)

    /// When `true`, `FrameThrottler` consults a perceptual-hash `FrameGate` after
    /// its time check and drops frames that are visually indistinguishable from
    /// the last one sent. Defaults to `false`: the time-only throttle behaves
    /// exactly as before until this is turned on.
    @UserDefaultsBacked("frameDedupEnabled", default: false) static var frameDedupEnabled: Bool

    static func setFrameDedupEnabled(_ enabled: Bool) { frameDedupEnabled = enabled }

    /// Base dHash Hamming distance (of 64) at/below which two frames are treated
    /// as the same scene and the candidate is dropped. ~3–5 is "same scene".
    static var frameDedupHammingThreshold: Int {
        let v = UserDefaults.standard.object(forKey: "frameDedupHammingThreshold") as? Int
        return v ?? 4
    }

    static func setFrameDedupHammingThreshold(_ value: Int) {
        UserDefaults.standard.set(value, forKey: "frameDedupHammingThreshold")
    }

    /// Seconds after the last sent frame before the gate forces one through even
    /// if everything since has been deduped, so the model's view can't go stale.
    static var frameDedupHeartbeatSeconds: TimeInterval {
        let v = UserDefaults.standard.object(forKey: "frameDedupHeartbeatSeconds") as? Double
        return v ?? 12
    }

    static func setFrameDedupHeartbeatSeconds(_ value: TimeInterval) {
        UserDefaults.standard.set(value, forKey: "frameDedupHeartbeatSeconds")
    }

    // MARK: - Power Policy thresholds (Plan BV P1)
    //
    // Battery enter/exit percentages for the conserve/reserve postures. Code-only knobs (same
    // posture as frameDedup* above) so the device drain-session pass tunes them without a build.
    // Enter < exit gives the hysteresis band that stops the posture flapping at a boundary.
    // Thermal thresholds stay at the `PowerPolicy.Thresholds` enum defaults (serious→conserve,
    // critical→reserve) — the discrete bands don't hover the way a percentage does.

    static var powerConserveBatteryEnterPercent: Int {
        UserDefaults.standard.object(forKey: "powerConserveBatteryEnterPercent") as? Int ?? 30
    }
    static func setPowerConserveBatteryEnterPercent(_ value: Int) {
        UserDefaults.standard.set(value, forKey: "powerConserveBatteryEnterPercent")
    }

    static var powerConserveBatteryExitPercent: Int {
        UserDefaults.standard.object(forKey: "powerConserveBatteryExitPercent") as? Int ?? 35
    }
    static func setPowerConserveBatteryExitPercent(_ value: Int) {
        UserDefaults.standard.set(value, forKey: "powerConserveBatteryExitPercent")
    }

    static var powerReserveBatteryEnterPercent: Int {
        UserDefaults.standard.object(forKey: "powerReserveBatteryEnterPercent") as? Int ?? 15
    }
    static func setPowerReserveBatteryEnterPercent(_ value: Int) {
        UserDefaults.standard.set(value, forKey: "powerReserveBatteryEnterPercent")
    }

    static var powerReserveBatteryExitPercent: Int {
        UserDefaults.standard.object(forKey: "powerReserveBatteryExitPercent") as? Int ?? 20
    }
    static func setPowerReserveBatteryExitPercent(_ value: Int) {
        UserDefaults.standard.set(value, forKey: "powerReserveBatteryExitPercent")
    }

    /// The tunable thresholds assembled for `PowerPolicy.decide`; thermal bands stay at defaults.
    static var powerThresholds: PowerPolicy.Thresholds {
        PowerPolicy.Thresholds(
            conserveBatteryEnter: Double(powerConserveBatteryEnterPercent) / 100.0,
            conserveBatteryExit: Double(powerConserveBatteryExitPercent) / 100.0,
            reserveBatteryEnter: Double(powerReserveBatteryEnterPercent) / 100.0,
            reserveBatteryExit: Double(powerReserveBatteryExitPercent) / 100.0,
            conserveThermal: PowerPolicy.Thresholds.default.conserveThermal,
            reserveThermal: PowerPolicy.Thresholds.default.reserveThermal
        )
    }

    // MARK: - Reading Companion detector tuning (Plan BT P3)
    //
    // Config-backed so the P3 device pass (curved paperbacks, e-reader glare) is data-only —
    // retune without a build. Code-only knobs, same posture as frameDedup* above.

    /// dHash Hamming distance (of 64) at/below which the page detector treats two frames as the
    /// same view. Deliberately tighter than frameDedup's default: a book on a table is static.
    static var readingHammingThreshold: Int {
        let v = UserDefaults.standard.object(forKey: "readingHammingThreshold") as? Int
        return v ?? 3
    }

    static func setReadingHammingThreshold(_ value: Int) {
        UserDefaults.standard.set(value, forKey: "readingHammingThreshold")
    }

    /// Seconds a page candidate must hold still before it's settled and sent to OCR.
    static var readingStabilityWindowSeconds: TimeInterval {
        let v = UserDefaults.standard.object(forKey: "readingStabilityWindowSeconds") as? Double
        return v ?? 1.0
    }

    static func setReadingStabilityWindowSeconds(_ value: TimeInterval) {
        UserDefaults.standard.set(value, forKey: "readingStabilityWindowSeconds")
    }

    /// Floor on the gap between two evaluated reading frames — the battery lever.
    static var readingMinimumFrameInterval: TimeInterval {
        let v = UserDefaults.standard.object(forKey: "readingMinimumFrameInterval") as? Double
        return v ?? 0.5
    }

    static func setReadingMinimumFrameInterval(_ value: TimeInterval) {
        UserDefaults.standard.set(value, forKey: "readingMinimumFrameInterval")
    }

    // MARK: - Visual State Memory (Plan AV)

    /// When `true`, the live agent keeps a short rolling memory of distinct scenes
    /// (keyframes from the frame gate, each one-line described) and injects a
    /// "Recent Visual Context" block into the session instruction. Defaults to
    /// `false`: the instruction is built exactly as before. Rides on the content
    /// gate, so `frameDedupEnabled` must also be on for keyframes to flow.
    @UserDefaultsBacked("visualStateMemoryEnabled", default: false) static var visualStateMemoryEnabled: Bool

    static func setVisualStateMemoryEnabled(_ enabled: Bool) { visualStateMemoryEnabled = enabled }

    /// Maximum keyframes retained in the rolling visual memory (and the cap on how
    /// many appear in the injected context). 5–8 covers "the last little while".
    static var visualStateMaxKeyframes: Int {
        let v = UserDefaults.standard.object(forKey: "visualStateMaxKeyframes") as? Int
        return v ?? 6
    }

    static func setVisualStateMaxKeyframes(_ value: Int) {
        UserDefaults.standard.set(value, forKey: "visualStateMaxKeyframes")
    }

    /// Minimum seconds between keyframe describe calls — a hard rate-limit so the
    /// per-keyframe LLM description stays a small, bounded cost.
    static var visualStateDescribeMinInterval: TimeInterval {
        let v = UserDefaults.standard.object(forKey: "visualStateDescribeMinInterval") as? Double
        return v ?? 6
    }

    static func setVisualStateDescribeMinInterval(_ value: TimeInterval) {
        UserDefaults.standard.set(value, forKey: "visualStateDescribeMinInterval")
    }

    /// When `true`, keyframe thumbnails are persisted and may be attached to the
    /// agent turn (heavier). Default `false`: text-only "Recent Visual Context".
    @UserDefaultsBacked("visualStateInjectThumbnails", default: false) static var visualStateInjectThumbnails: Bool

    static func setVisualStateInjectThumbnails(_ enabled: Bool) { visualStateInjectThumbnails = enabled }

    // MARK: - Siri "Ask a Question" Behavior

    /// When `true`, the Siri "Ask OpenGlasses a question" intent brings the app to
    /// the foreground before answering. Default `false`: it runs in the background
    /// and Siri speaks the answer hands-free (OpenGlasses normally stays running to
    /// listen for wake words). Users whose app gets killed and see "OpenGlasses is
    /// not running" can enable this for reliability at the cost of launching the app.
    @UserDefaultsBacked("siriAskOpensApp", default: false) static var siriAskOpensApp: Bool

    static func setSiriAskOpensApp(_ enabled: Bool) { siriAskOpensApp = enabled }

    // MARK: - Silent Mode

    /// When enabled, the wake word listener is off but the agent is still actionable
    /// via the watch, widget quick actions, Action Button, and manual mic tap.
    /// Scheduled agent tasks still run in the background.
    @UserDefaultsBacked("silentMode", default: false) static var silentMode: Bool

    static func setSilentMode(_ enabled: Bool) { silentMode = enabled }

    // MARK: - Glasses-Only Audio

    /// When true, agent TTS and notification sounds are silenced if glasses are not connected.
    /// When false (default), audio plays through the phone speaker even without glasses.
    @UserDefaultsBacked("glassesOnlyAudio", default: false) static var glassesOnlyAudio: Bool

    static func setGlassesOnlyAudio(_ enabled: Bool) { glassesOnlyAudio = enabled }

// MARK: - Auto-Sleep

    /// Minutes of idle (glasses in case) before auto-disconnecting. 0 = disabled.
    static var autoSleepMinutes: Int {
        let val = UserDefaults.standard.integer(forKey: "autoSleepMinutes")
        return val > 0 ? val : 5  // Default 5 minutes
    }

    static func setAutoSleepMinutes(_ minutes: Int) {
        UserDefaults.standard.set(minutes, forKey: "autoSleepMinutes")
    }

    /// Worn glasses never auto-sleep for silence unless this is on (`GlassesSleepPolicy`). Default
    /// off. Glasses that do not report whether they are worn always follow the silence rule.
    @UserDefaultsBacked("sleepWhenQuietWhileWorn", default: false) static var sleepWhenQuietWhileWorn: Bool

    // MARK: - Agent Mode

    /// When enabled, the agent uses soul.md/skills.md/memory.md instead of prompt presets.
    /// The agent has its own identity and learns about the user over time.
    static var agentModeEnabled: Bool {
        PolicyEnvelope.bool(.agentModeEnabled, stored: UserDefaults.standard.bool(forKey: "agentModeEnabled"))
    }

    static func setAgentModeEnabled(_ enabled: Bool) {
        guard !PolicyEnvelope.isLocked(.agentModeEnabled) else { return }
        UserDefaults.standard.set(enabled, forKey: "agentModeEnabled")
    }

    /// Plan OB P2: the host the wearer's agents reach this phone through: our own relay. Nothing goes there
    /// until the wearer adds an agent ("Connect your own agents", which needs Agent Mode). The privacy manifest and
    /// the in-app privacy text say what does, and must keep saying it for as long as this has a value
    /// (`AgentRelayWiringTests`). With no host, "Your agents" is unavailable.
    static let agentRelayDefaultHost = "connector.avenkin.com"
    @UserDefaultsBacked("agentRelayHost", default: agentRelayDefaultHost) static var agentRelayHost: String

    /// Developer: agents are added on a relay inside this app (`InMemoryAgentRelay`), which
    /// nothing outside the phone can reach.
    @UserDefaultsBacked("agentRelayUsesOnPhoneTest", default: false) static var agentRelayUsesOnPhoneTest: Bool

    /// Plan OB P2: whether the wearer's own agents may be connected. On until turned off; Automation & Agents ›
    /// Experimental, which needs Agent Mode. With no agent added nothing is sent. Off, nothing checks in and nothing is said (`AgentRelayAvailability.switchedOff`).
    static var agentAddressesEnabled: Bool {
        get { ExperimentalFeaturePolicy.isOn(.ownAgents) }
        set { ExperimentalFeaturePolicy.setOn(.ownAgents, newValue) }
    }

    /// Plan IC P5: whether messages left on a paired computer are collected and said. With no computer
    /// paired nothing is asked.
    @UserDefaultsBacked("computerMessagesEnabled", default: true) static var computerMessagesEnabled: Bool
    /// A notification for what is waiting on a paired computer while Avenkin is neither open nor listening (Plan IC P8).
    @UserDefaultsBacked("computerNotificationsEnabled", default: true) static var computerNotificationsEnabled: Bool

    /// Plan IC: whose phone this is, as a paired computer shows it ("Sam's phone connected"). Typed by the
    /// wearer for that and sent nowhere else; empty sends nothing.
    @UserDefaultsBacked("computerOwnerName", default: "") static var computerOwnerName: String

    /// When on, an ambiguous request (action cues but no clear sequencer) is classified
    /// by a tiny LLM call to decide single- vs multi-step (Plan S Phase 2). Default off:
    /// the pure keyword heuristic alone decides, with no extra round-trip.
    @UserDefaultsBacked("llmComplexityClassifierEnabled", default: false) static var llmComplexityClassifierEnabled: Bool

    static func setLLMComplexityClassifierEnabled(_ enabled: Bool) { llmComplexityClassifierEnabled = enabled }

    // MARK: - Remote Agent Harness (Plan N)

    /// Which harness the Remote Agent Harness dispatches to by default. Defaults to `.openclaw`.
    static var defaultAgentHarness: AgentHarnessKind {
        AgentHarnessKind(rawValue: UserDefaults.standard.string(forKey: "defaultAgentHarness") ?? "")
            ?? .openclaw
    }

    static func setDefaultAgentHarness(_ kind: AgentHarnessKind) {
        UserDefaults.standard.set(kind.rawValue, forKey: "defaultAgentHarness")
    }

    /// The Custom URL agent endpoint (Phase 2). Keychain-backed — it embeds an auth token. `nil`
    /// until the user configures one.
    static var customAgentHarness: CustomHarnessConfig? {
        guard let data = KeychainService.data(for: "customAgentHarness"),
              let config = try? JSONDecoder().decode(CustomHarnessConfig.self, from: data) else {
            return nil
        }
        return config
    }

    static func setCustomAgentHarness(_ config: CustomHarnessConfig?) {
        guard let config else {
            _ = KeychainService.delete("customAgentHarness")
            return
        }
        if let data = try? JSONEncoder().encode(config) {
            KeychainService.setData(data, for: "customAgentHarness")
        }
    }

    // MARK: - Codex / Claude Code remote harnesses (Plan N, Phase 3)

    /// OpenAI Codex cloud API token (Keychain — secret). Empty ⇒ harness not configured.
    static var codexAgentToken: String {
        KeychainService.string(for: "codexAgentToken") ?? ""
    }
    static func setCodexAgentToken(_ token: String) {
        if token.isEmpty { _ = KeychainService.delete("codexAgentToken") }
        else { _ = KeychainService.setString(token, for: "codexAgentToken") }
    }
    /// Optional base-URL override for the Codex endpoint (non-secret). Blank ⇒ preset default.
    static var codexAgentBaseURL: String {
        UserDefaults.standard.string(forKey: "codexAgentBaseURL") ?? ""
    }
    static func setCodexAgentBaseURL(_ url: String) {
        UserDefaults.standard.set(url, forKey: "codexAgentBaseURL")
    }

    /// The token of the wearer's Claude scheduled task (Plan PJ; Keychain). It starts that task and
    /// nothing else. One saved for the option before it is not enough without a Fire URL.
    static var claudeRemoteToken: String {
        KeychainService.string(for: "claudeRemoteToken") ?? ""
    }
    static func setClaudeRemoteToken(_ token: String) {
        if token.isEmpty { _ = KeychainService.delete("claudeRemoteToken") }
        else { _ = KeychainService.setString(token, for: "claudeRemoteToken") }
    }
    /// That task's Fire URL (Keychain, beside its token).
    static var claudeTaskFireURL: String {
        KeychainService.string(for: "claudeTaskFireURL") ?? ""
    }
    static func setClaudeTaskFireURL(_ url: String) {
        if url.isEmpty { _ = KeychainService.delete("claudeTaskFireURL") }
        else { _ = KeychainService.setString(url, for: "claudeTaskFireURL") }
    }

    // MARK: - Field Assist (B2B)

    /// Developer-only: run the local MCP glasses HTTP server (Plan E). Only effective when
    /// `agentModeEnabled` is also on.
    static var mcpServerEnabled: Bool {
        get { PolicyEnvelope.bool(.mcpServerEnabled, stored: UserDefaults.standard.object(forKey: "mcpServerEnabled") as? Bool ?? false) }
        set {
            guard !PolicyEnvelope.isLocked(.mcpServerEnabled) else { return }
            UserDefaults.standard.set(newValue, forKey: "mcpServerEnabled")
        }
    }

    static func setMCPServerEnabled(_ enabled: Bool) { mcpServerEnabled = enabled }

    // MARK: - Per-feature AI switches (W08.1 / W08.5)

    /// One switch per sensitive AI feature, so a release can disable a model, a tool or a whole use
    /// case without disabling the app — and without leaving the data that feature collected behind.
    /// `AIFeatureRegistry` is the inventory these back; `AIFeatureGate` is what reads them at each
    /// feature's entry point. Every one defaults **on**, because these are switches over features
    /// that already shipped: the default preserves today's behaviour and the switch is what is new.
    /// A feature that already had its own switch keeps it rather than gaining a second.

    /// Assistive Mode's Social mode — describing what is visible about the person in front of the
    /// wearer, never how they feel (Plan HR). On by default, as it shipped, on personal and work
    /// phones alike since Plan HS P1 item 2 (`AssistiveModePolicy`).
    @UserDefaultsBacked("assistiveSocialEnabled", default: true) static var assistiveSocialEnabled: Bool

    /// Say "Connecting to Avenkin AI." when a voice conversation or a live session starts, once per
    /// launch (Plan HP P2 item 10). On by default; the wearer may turn it off. An organisation
    /// profile may pin it on (`SettingKey.aiConnectionCueEnabled`), never off. The first-ever
    /// introduction ignores it (`AIDisclosureLedger`), and so does the line spoken to the other
    /// person when a translation plays from the phone's loudspeaker.
    static var aiConnectionCueEnabled: Bool {
        get {
            PolicyEnvelope.bool(.aiConnectionCueEnabled,
                                stored: UserDefaults.standard.object(forKey: "aiConnectionCueEnabled") as? Bool ?? true)
        }
        set {
            guard !PolicyEnvelope.isLocked(.aiConnectionCueEnabled) else { return }
            UserDefaults.standard.set(newValue, forKey: "aiConnectionCueEnabled")
        }
    }

    /// Continuous on-screen transcription of nearby speech.
    @UserDefaultsBacked("ambientCaptionsEnabled", default: true) static var ambientCaptionsEnabled: Bool

    /// The AI's access to the personal health vault. Health data.
    @UserDefaultsBacked("healthVaultAIEnabled", default: true) static var healthVaultAIEnabled: Bool

    /// Identifying a medication from its label. Health data.
    @UserDefaultsBacked("medicationIdentifierEnabled", default: true) static var medicationIdentifierEnabled: Bool

    /// "Can I take / can I eat" advice against the wearer's own health record. Health data.
    @UserDefaultsBacked("healthSafetyAdvisorEnabled", default: true) static var healthSafetyAdvisorEnabled: Bool

    /// First-aid protocol coaching and camera triage. Health data, life-safety.
    @UserDefaultsBacked("firstAidAssistEnabled", default: true) static var firstAidAssistEnabled: Bool

    /// Workout coaching, form checking and HealthKit writes. Health data.
    @UserDefaultsBacked("fitnessCoachingEnabled", default: true) static var fitnessCoachingEnabled: Bool

    /// Spoken heart-rate, sleep and step summaries read from Apple Health. Health data. Free for
    /// everyone and on by default: it only reads, and nothing leaves the phone unless the wearer
    /// turns on `shareHealthDataWithAI`.
    @UserDefaultsBacked("healthSummariesEnabled", default: true) static var healthSummariesEnabled: Bool

    /// The high-energy control assessment. Worker safety.
    @UserDefaultsBacked("safetyAssessmentEnabled", default: true) static var safetyAssessmentEnabled: Bool

    /// Field Assist session capture and audited export. Worker safety.
    @UserDefaultsBacked("fieldAssistToolsEnabled", default: true) static var fieldAssistToolsEnabled: Bool

    /// AI control of lights, locks and scenes. External actuation.
    @UserDefaultsBacked("smartHomeControlEnabled", default: true) static var smartHomeControlEnabled: Bool

    /// AI sending messages and email on the wearer's behalf. External actuation.
    @UserDefaultsBacked("aiMessagingEnabled", default: true) static var aiMessagingEnabled: Bool

    /// Live hints (Plan MO): a session that listens to the room and, when someone asks the wearer a
    /// question, puts a short answer from their own documents on the lens or in their ear. On by
    /// default as a feature; a session only ever starts on the wearer's word.
    @UserDefaultsBacked("liveHintsEnabled", default: true) static var liveHintsEnabled: Bool

    /// Live hints' card on the Home screen, when no session runs. Off by default: Home is the
    /// conversation, not a place to advertise features. Edit Home › Cards turns it on; "start live
    /// hints" works either way, and a running session always shows its card.
    @UserDefaultsBacked(LiveHintsHomeCardRule.onHomeKey, default: false) static var liveHintsOnHome: Bool

    /// Live hints' first-run sheet (where audio goes, that nothing is kept) has been shown and
    /// acknowledged. It shows once; the one-line capture notice shows at every start.
    @UserDefaultsBacked("liveHintsFirstRunAcknowledged", default: false) static var liveHintsFirstRunAcknowledged: Bool

    /// Master toggle for the Accessibility Tier (A1 Reading Accessibility). When off, the
    /// ReadingAccessibilityTool is not registered.
    @UserDefaultsBacked("accessibilityModeEnabled", default: false) static var accessibilityModeEnabled: Bool

    static func setAccessibilityModeEnabled(_ enabled: Bool) { accessibilityModeEnabled = enabled }

    /// Plan FF P0/PR2 — whether the audible lifecycle speaks a short line alongside each earcon.
    ///
    /// On by default, because a wearer meeting the cues for the first time cannot be expected to
    /// know them; off is for the wearer who has learned the five sounds and would rather not have
    /// a sentence land in the middle of a conversation. The earcon plays either way — turning the
    /// words off never makes a lifecycle event silent.
    @UserDefaultsBacked("blindAssistantSpokenCues", default: true)
    static var blindAssistantSpokenCues: Bool

    static var blindAssistantCueStyle: AudibleLifecyclePolicy.CueStyle {
        blindAssistantSpokenCues ? .tonesAndSpeech : .tonesOnly
    }

    /// Plan FF P1/PR3 — whether opening the app starts the Blind Assistant live session.
    ///
    /// Off by default, and opt-in in the strong sense: turning it on is not enough on its own, the
    /// Blind Assistant preset has to be the selected live mode as well. A launch that starts a
    /// streaming session, claims the microphone and opens the camera is not something to infer from
    /// a wearer having once visited an accessibility screen. See `BlindAssistantLaunchPolicy`.
    @UserDefaultsBacked("startBlindAssistantOnLaunch", default: false)
    static var startBlindAssistantOnLaunch: Bool

    static func setStartBlindAssistantOnLaunch(_ enabled: Bool) {
        startBlindAssistantOnLaunch = enabled
    }

    /// Master toggle for fingerspelling recognition (Plan CK): the live camera →
    /// landmarks → CTC decode → speech pipeline. Off by default; the session also
    /// requires the downloaded model bundle before it can start.
    @UserDefaultsBacked("fingerspellingEnabled", default: false) static var fingerspellingEnabled: Bool

    static func setFingerspellingEnabled(_ enabled: Bool) { fingerspellingEnabled = enabled }

    /// P3 tuning knobs, runtime-adjustable so device smoke needs no rebuilds
    /// (Settings › Accessibility › Fingerspelling › Tuning). Defaults match the shipped
    /// P2 values; both are read at session start.
    /// Decode cadence in appended frames (≈ every 0.5 s at 15 fps with the default 8).
    @UserDefaultsBacked("fingerspellingDecodeEveryFrames", default: 8)
    static var fingerspellingDecodeEveryFrames: Int
    /// Confidence floor on per-row CTC observations (0 disables the floor entirely —
    /// pure greedy decode, matching the offline gate).
    @UserDefaultsBacked("fingerspellingConfidenceFloor", default: 0.5)
    static var fingerspellingConfidenceFloor: Double

    /// Master toggle for the Field Assist feature. When off, no vaults are loaded
    /// and the FieldSessionTool is not registered.
    static var fieldAssistEnabled: Bool {
        UserDefaults.standard.bool(forKey: "fieldAssistEnabled")
    }

    static func setFieldAssistEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "fieldAssistEnabled")
    }

    /// This device reviews team learnings (Plan FP P2; open question 1, decided for v1). Device-local
    /// and off by default: a field phone files candidates and does not approve them, so a
    /// technician cannot approve their own finding by accident. On a reviewer device
    /// `LearningReview` lets the author approve their own finding — the one-person shop — and the
    /// entry records that author and approver were the same person.
    ///
    /// Declared in `SettingKey` as a ceiling an organisation profile can pin **off** and lock (a
    /// field phone that must never approve). Pinning it *on* from a profile — the reviewer named by
    /// a signed profile — is the later decision the open question leaves open. No screen sets it
    /// yet; the review queue that reads it is P4.
    static var teamLearningReviewerDevice: Bool {
        get {
            PolicyEnvelope.bool(.teamLearningReviewerDevice,
                                stored: UserDefaults.standard.object(forKey: "teamLearningReviewerDevice") as? Bool ?? false)
        }
        set {
            guard !PolicyEnvelope.isLocked(.teamLearningReviewerDevice) else { return }
            UserDefaults.standard.set(newValue, forKey: "teamLearningReviewerDevice")
        }
    }

    // MARK: - Field Assist entitlement

    /// User control over library answers, independent of the verified purchase gate.
    static var myManualsEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "myManualsEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "myManualsEnabled") }
    }

    /// Plan NY P4: copies of one manual are told apart by the revision printed on them. With it
    /// on, the newest copy of a work answers (or the one a company pinned), a copy at the same
    /// revision or with the same text answers once, a `Source:` line names the revision, My
    /// Manuals says once when a book is older than (or the same as) another copy, and a vault's
    /// sync forgets indexed manuals its ledger no longer lists. On for everyone, in every build,
    /// since 2026-12-27, after its phone run; there is no setting. A launch argument turns it off to
    /// compare (`-manualNewestCopyAnswers '<false/>'`). The key is not the old switch's
    /// (`manualRevisionsEnabled`): an "off" saved by that switch would have no way back on.
    @UserDefaultsBacked("manualNewestCopyAnswers", default: true)
    static var manualRevisionsEnabled: Bool

    /// Plan OJ: the wearer's own character in the session card. On until turned off, and nothing
    /// shows until a sticker is added; Look & Feel › Experimental. Screens set it through `CharacterStore.setOn(_:)`, so the card redraws.
    static var ownCharacterEnabled: Bool {
        get { ExperimentalFeaturePolicy.isOn(.ownCharacter) }
        set { ExperimentalFeaturePolicy.setOn(.ownCharacter, newValue) }
    }

    /// Plan OJ P2: the wearer's sticker over Listening and Thinking on the glasses display. Off until
    /// turned on in Look & Feel › Experimental › Character, and only while the character itself shows.
    @UserDefaultsBacked("characterOnLensEnabled", default: false) static var characterOnLensEnabled: Bool

    /// Plan NY P2: when a manual search finds little, it also searches shorter ways of asking the
    /// same question, made from the question's own words (`RetrievalQueryVariants`): its content
    /// words, a quoted span, the question without "what is" and the filler before it, each of its
    /// clauses. At most three, only when the question's own words were enough to answer, and every
    /// passage is still judged on those words, so a refusal stays a refusal. On until turned
    /// off; it changed nothing when measured. My Manuals › Experimental.
    static var manualQueryVariantsEnabled: Bool {
        get { ExperimentalFeaturePolicy.isOn(.manualQueryVariants) }
        set { ExperimentalFeaturePolicy.setOn(.manualQueryVariants, newValue) }
    }

    /// Plan NY P2 (the owner's decision of 2026-12-08): before a Direct turn on a job searches its
    /// manuals, the turn's own cloud model writes a short manual-worded query for the question
    /// (`ManualQueryRewrite`), and the turn's passage block searches that instead of the words as
    /// said, the evidence gate judging passages against it too. Cloud models only, never a local
    /// or on-device one; under a 2.5 s limit, after which the words are searched as said. A turn
    /// naming a clause, table, page or code is never reworded. Adds a model call to every turn it
    /// applies to. On until turned off; My Manuals › Experimental.
    static var manualQueryRewriteEnabled: Bool {
        get { ExperimentalFeaturePolicy.isOn(.manualQueryRewrite) }
        set { ExperimentalFeaturePolicy.setOn(.manualQueryRewrite, newValue) }
    }

    /// Plan NY P2: with a rewrite used, search the technician's words as well and merge the two
    /// by rank (`ManualLanguageSearch.merge`, the rewrite's first at equal rank), rather than
    /// searching the rewrite alone. On the phone the rewrite alone found 14 questions the words
    /// missed and lost 5 they found. No setting in the app; a launch argument turns it off
    /// (`-manualQueryRewriteMerge '<false/>'`). On by default.
    @UserDefaultsBacked("manualQueryRewriteMerge", default: true)
    static var manualQueryRewriteMerge: Bool

    /// Plan NY: six passages from a prose manual instead of four, for a turn whose model is a cloud
    /// model with a full context (`FieldSessionService.turnPassageLimit`). On the Mac eval the
    /// right page sits fifth or sixth for 4 of 54 spoken questions. On-device and small-context
    /// models keep four. No setting in the app; a launch argument (`-manualSixProsePassages '<true/>'`).
    /// Off by default.
    @UserDefaultsBacked("manualSixProsePassages", default: false)
    static var manualSixProsePassages: Bool

    /// Plan NY: with a job's unit set, a manual whose title carries no document number is not
    /// ranked down for not being assigned to the unit (`ModelScope.unassignableDocumentIds`): no
    /// unit can be assigned it, so not being assigned says nothing. A passage naming another model
    /// is still ranked down. Acts only in a vault that has such manuals. No setting in the app; a
    /// launch argument (`-manualSpareUnnumbered '<true/>'`). Off by default.
    @UserDefaultsBacked("manualSpareUnnumbered", default: false)
    static var manualSpareUnnumbered: Bool

    /// Plan NY P6: a Field Assist turn that describes a symptom without naming a part, a fault code
    /// or a model or reading (`SymptomClarifier`) is not searched: the model asks one short
    /// question first, or offers the vault's procedure whose title matches, and the next turn is
    /// searched whatever it says. A known unit on the job is never a reason to ask. Everything on
    /// the phone, no model call. No setting in the app; a launch argument
    /// turns it off (`-manualSymptomClarify '<false/>'`). On by default.
    @UserDefaultsBacked("manualSymptomClarify", default: true)
    static var manualSymptomClarify: Bool

    /// Plan NY P2: the developer's retrieval run on the phone (`RetrievalPhoneRun`). With it on, the
    /// app reads `Documents/retrieval-phone-run/questions.jsonl` once after launch, imports any vault
    /// folders staged beside it, and searches each question both as said and as the cloud model
    /// rewrites it, through the per-turn block's own search, writing which pages would be sent to
    /// `results.jsonl` (never a question, a rewrite or a passage's words). With it off nothing is
    /// read and nothing runs. No setting in the app: set it for one launch only, with the launch
    /// argument `-retrievalPhoneRunEnabled '<true/>'` (a plain `YES` arrives as a string and reads
    /// as off). Off by default.
    @UserDefaultsBacked("retrievalPhoneRunEnabled", default: false)
    static var retrievalPhoneRunEnabled: Bool

    /// Display mirror of the last license validation. **Not authoritative** — it is a plain mutable
    /// preference, so it is exactly as forgeable as any other. Entitlement decisions re-verify the
    /// stored license code itself; this only drives settings copy.
    static var fieldAssistLicenseValid: Bool {
        UserDefaults.standard.bool(forKey: "fieldAssistLicenseValid")
    }

    static func setFieldAssistLicenseValid(_ valid: Bool) {
        UserDefaults.standard.set(valid, forKey: "fieldAssistLicenseValid")
    }

    /// Display mirror of `StoreKitService.isFieldAssistPurchased`. **Not authoritative** for the same
    /// reason as `fieldAssistLicenseValid`; the verified transaction is the evidence.
    static var fieldAssistPurchased: Bool {
        UserDefaults.standard.bool(forKey: "fieldAssistPurchased")
    }

    static func setFieldAssistPurchased(_ purchased: Bool) {
        UserDefaults.standard.set(purchased, forKey: "fieldAssistPurchased")
    }

    /// Whether the user is entitled to Field Assist. This is the paywall; `fieldAssistEnabled` is the
    /// user's on/off switch and is only meaningful when entitled.
    ///
    /// Delegates to the entitlement evaluator, which decides from verified evidence — a StoreKit
    /// transaction verified in this process, or a signed organization license re-checked at read
    /// time. There is no stored "entitled" boolean behind this, by design.
    static var fieldAssistUnlocked: Bool {
        FieldAssistEntitlement.shared.has(.fieldWork)
    }

    /// True only when Field Assist is both entitled and switched on. Field tools and vaults gate on
    /// this so a lapsed entitlement disables the feature even if the toggle was left on.
    static var fieldAssistActive: Bool {
        fieldAssistEnabled && fieldAssistUnlocked
    }

    static var capturedManualsPolicy: String {
        let fallback = FieldAssistEntitlement.shared.check(.capturedManualReview).isGranted ? "reviewToPool" : "jobOnly"
        return PolicyEnvelope.string(.capturedManualsPolicy, stored: fallback)
    }

    /// The **stored** default vault: the person's choice, or the company's once it was written. Nil
    /// when nothing is stored, with no fallback. The vault new jobs use is `JobVaults`' to say
    /// (Plan NN), and nothing else reads this (`JobVaultGuardTests`).
    static var fieldAssistDefaultVaultId: String? {
        let stored = UserDefaults.standard.string(forKey: "fieldAssistDefaultVaultId")
        return stored?.isEmpty == false ? stored : nil
    }

    /// `JobVaults.choose` is the only caller: it also ends the kept fallback and a held default.
    static func setFieldAssistDefaultVaultId(_ id: String) {
        UserDefaults.standard.set(id, forKey: "fieldAssistDefaultVaultId")
    }

    // MARK: - Job clips (Plan FO P2b)

    /// How long a job clip runs when nobody says otherwise, in seconds.
    ///
    /// Thirty is long enough to show a fault behaving and short enough to email. Stored rather than
    /// hard-coded because Plan FO's open question asks a pilot device to confirm both caps, and a
    /// confirmation should be a settings change rather than a build.
    static var jobClipDefaultSeconds: TimeInterval {
        let stored = UserDefaults.standard.double(forKey: "jobClipDefaultSeconds")
        guard stored > 0 else { return 30 }
        return min(stored, jobClipMaximumSeconds)
    }

    static func setJobClipDefaultSeconds(_ seconds: TimeInterval) {
        UserDefaults.standard.set(seconds, forKey: "jobClipDefaultSeconds")
    }

    /// The longest a job clip may be asked for. Past this the technician wants the long-form
    /// recorder, which has no limit and files its output somewhere a work order never goes.
    static var jobClipMaximumSeconds: TimeInterval {
        let stored = UserDefaults.standard.double(forKey: "jobClipMaximumSeconds")
        return stored > 0 ? stored : 60
    }

    static func setJobClipMaximumSeconds(_ seconds: TimeInterval) {
        UserDefaults.standard.set(seconds, forKey: "jobClipMaximumSeconds")
    }

    /// What a job report may weigh, per channel, when it carries clips (`AttachmentBudget`).
    ///
    /// Conservative defaults rather than device measurements: neither MessageUI composer publishes
    /// a limit, so these sit where a report reliably arrives — under the ~25 MB most mail providers
    /// refuse above, and well under the smallest carrier MMS ceiling, which is the one that
    /// degrades silently. Decimal megabytes, because that is the unit the ceiling is *stated* in
    /// on screen and a limit that reads "21 MB" when the setting says 20 is a limit nobody trusts.
    static var jobReportEmailBudgetBytes: Int {
        let stored = UserDefaults.standard.integer(forKey: "jobReportEmailBudgetBytes")
        return stored > 0 ? stored : 20_000_000
    }

    static var jobReportMessagesBudgetBytes: Int {
        let stored = UserDefaults.standard.integer(forKey: "jobReportMessagesBudgetBytes")
        return stored > 0 ? stored : 5_000_000
    }

    // MARK: - Per-vault model linking

    /// The model a given Field Assist vault is linked to (a savedModel id). nil = use
    /// whatever the current active model is. Lets each vault carry its own model so
    /// switching vaults switches the model.
    static func fieldAssistVaultModelId(for vaultId: String) -> String? {
        let map = UserDefaults.standard.dictionary(forKey: "fieldAssistVaultModels") as? [String: String] ?? [:]
        return map[vaultId]
    }

    static func setFieldAssistVaultModelId(_ modelId: String?, for vaultId: String) {
        var map = UserDefaults.standard.dictionary(forKey: "fieldAssistVaultModels") as? [String: String] ?? [:]
        if let modelId, !modelId.isEmpty {
            map[vaultId] = modelId
        } else {
            map.removeValue(forKey: vaultId)
        }
        UserDefaults.standard.set(map, forKey: "fieldAssistVaultModels")
    }

    /// Optional webhook (Slack-compatible) paged when a technician escalates to a human expert.
    /// Empty = local notification only.
    static var expertWebhookURL: String {
        UserDefaults.standard.string(forKey: "expertWebhookURL") ?? ""
    }

    static func setExpertWebhookURL(_ url: String) {
        UserDefaults.standard.set(url, forKey: "expertWebhookURL")
    }

    /// Transport used to stream the glasses view to a remote expert on escalation.
    /// Defaults to MJPEG (the shipped, working browser-viewer stream).
    static var expertStreamTransport: ExpertStreamKind {
        ExpertStreamKind(rawValue: UserDefaults.standard.string(forKey: "expertStreamTransport") ?? "mjpeg") ?? .mjpeg
    }

    static func setExpertStreamTransport(_ kind: ExpertStreamKind) {
        UserDefaults.standard.set(kind.rawValue, forKey: "expertStreamTransport")
    }

    /// External meeting URL (Zoom/Teams/Meet/Whereby) for the zero-infra "Meeting link" transport.
    static var expertMeetingURL: String {
        UserDefaults.standard.string(forKey: "expertMeetingURL") ?? ""
    }
    static func setExpertMeetingURL(_ url: String) { UserDefaults.standard.set(url, forKey: "expertMeetingURL") }

    // MARK: WebRTC transport config (Plan L)

    /// WebSocket signaling endpoint that relays SDP/ICE between the glasses app and the expert.
    /// Required for the WebRTC transport to connect.
    static var expertSignalingURL: String {
        UserDefaults.standard.string(forKey: "expertSignalingURL") ?? ""
    }
    static func setExpertSignalingURL(_ url: String) { UserDefaults.standard.set(url, forKey: "expertSignalingURL") }

    /// STUN server (host discovery). Defaults to a public Google STUN server.
    static var expertStunURL: String {
        UserDefaults.standard.string(forKey: "expertStunURL") ?? "stun:stun.l.google.com:19302"
    }
    static func setExpertStunURL(_ url: String) { UserDefaults.standard.set(url, forKey: "expertStunURL") }

    /// TURN relay (needed across NAT/cellular). Empty = STUN only.
    static var expertTurnURL: String {
        UserDefaults.standard.string(forKey: "expertTurnURL") ?? ""
    }
    static func setExpertTurnURL(_ url: String) { UserDefaults.standard.set(url, forKey: "expertTurnURL") }

    static var expertTurnUsername: String {
        UserDefaults.standard.string(forKey: "expertTurnUsername") ?? ""
    }
    static func setExpertTurnUsername(_ v: String) { UserDefaults.standard.set(v, forKey: "expertTurnUsername") }

    /// TURN server credential (a password). Stored in the Keychain (see `KeychainService`).
    static var expertTurnCredential: String {
        KeychainService.string(for: "expertTurnCredential") ?? ""
    }
    static func setExpertTurnCredential(_ v: String) { KeychainService.setString(v, for: "expertTurnCredential") }

    /// Where support reports are emailed (support ask 2026-09-26). Empty means the developer's
    /// support address. An organisation profile can set it as a starting value; the person can
    /// change it in Advanced & Support.
    static var supportReportEmail: String {
        get { UserDefaults.standard.string(forKey: "supportReportEmail") ?? "" }
        set {
            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines),
                                      forKey: "supportReportEmail")
        }
    }

    /// The mode a new Field Assist job starts in, whatever `fieldAssistDefaultMode` holds. A phone or a
    /// company profile may still say "human_assisted", which nothing carries out: starting in it would
    /// tell the customer that a remote expert joined.
    static let fieldAssistStartingMode = FieldSession.Mode.aiOnly

    /// Billing presentation captured by each new Field Assist job. The exact active duration is
    /// always retained; units are a rounded-up presentation derived from it.
    static var fieldAssistBillingBasis: FieldAssistBillingBasis {
        FieldAssistBillingBasis(rawValue: UserDefaults.standard.string(
            forKey: "fieldAssistBillingBasis") ?? "minutes") ?? .minutes
    }

    static func setFieldAssistBillingBasis(_ basis: FieldAssistBillingBasis) {
        UserDefaults.standard.set(basis.rawValue, forKey: "fieldAssistBillingBasis")
    }

    static var fieldAssistMinutesPerBillingUnit: Int {
        let stored = UserDefaults.standard.integer(forKey: "fieldAssistMinutesPerBillingUnit")
        return stored > 0 ? min(stored, 240) : 15
    }

    static func setFieldAssistMinutesPerBillingUnit(_ minutes: Int) {
        UserDefaults.standard.set(min(max(1, minutes), 240),
                                  forKey: "fieldAssistMinutesPerBillingUnit")
    }

    // MARK: - Field Assist job reports (Plan EM P2)

    /// Where a finished job report may go, and to whom. The endpoint's bearer token lives in the
    /// Keychain (`DeliverySettings.load()` fetches it); everything else is an ordinary preference
    /// beside the rest of Field Assist. An organisation profile is where these belong eventually —
    /// see `DeliverySettings.applying(organisation:)`.
    static var deliverySettings: DeliverySettings {
        DeliverySettings.load()
    }

    static func setDeliverySettings(_ settings: DeliverySettings) {
        settings.save()
    }

    // MARK: - Agent Check Intervals

    /// How often the agent checks for tasks when glasses are connected (minutes).
    static var agentConnectedInterval: Int {
        let val = UserDefaults.standard.integer(forKey: "agentConnectedInterval")
        return val > 0 ? val : 5
    }
    static func setAgentConnectedInterval(_ minutes: Int) {
        UserDefaults.standard.set(max(1, minutes), forKey: "agentConnectedInterval")
    }

    /// How often the agent checks for tasks when glasses are disconnected (minutes).
    static var agentDisconnectedInterval: Int {
        let val = UserDefaults.standard.integer(forKey: "agentDisconnectedInterval")
        return val > 0 ? val : 30
    }
    static func setAgentDisconnectedInterval(_ minutes: Int) {
        UserDefaults.standard.set(max(5, minutes), forKey: "agentDisconnectedInterval")
    }

    // MARK: - Agent Chattiness

    /// How proactive the agent is: quiet (only when asked), normal (scheduled + relevant),
    /// chatty (proactive observations + suggestions).
    enum AgentChattiness: String, CaseIterable, Identifiable {
        case quiet, normal, chatty

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .quiet: return String(localized: "Quiet")
            case .normal: return String(localized: "Normal")
            case .chatty: return String(localized: "Chatty")
            }
        }

        var description: String {
            switch self {
            case .quiet: return String(localized: "Only responds when asked. Scheduled tasks run silently.")
            case .normal: return String(localized: "Speaks scheduled results and important notifications.")
            case .chatty: return String(localized: "Proactive observations, suggestions, and commentary.")
            }
        }

        var icon: String {
            switch self {
            case .quiet: return "speaker.slash"
            case .normal: return "speaker.wave.2"
            case .chatty: return "speaker.wave.3"
            }
        }
    }

    static var agentChattiness: AgentChattiness {
        AgentChattiness(rawValue: UserDefaults.standard.string(forKey: "agentChattiness") ?? "") ?? .normal
    }
    static func setAgentChattiness(_ level: AgentChattiness) {
        UserDefaults.standard.set(level.rawValue, forKey: "agentChattiness")
    }

    /// Speaker Mode: what the app says unprompted may come out of the phone's own speaker. Off, it is a
    /// notification there (`AgentSpeechRoute`).
    @UserDefaultsBacked("agentSpeakerModeEnabled", default: false) static var agentSpeakerModeEnabled: Bool

    /// Whether the agent has completed its initial onboarding questions.
    @UserDefaultsBacked("agentOnboardingComplete", default: false) static var agentOnboardingComplete: Bool

    static func setAgentOnboardingComplete(_ complete: Bool) { agentOnboardingComplete = complete }

    // MARK: - Conversation Persistence

    static var conversationPersistenceEnabled: Bool {
        let key = "conversationPersistenceEnabled"
        if UserDefaults.standard.object(forKey: key) == nil {
            return true // Default enabled
        }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func setConversationPersistenceEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "conversationPersistenceEnabled")
    }

    // MARK: - Conversation Encryption

    static var conversationEncryptionEnabled: Bool {
        UserDefaults.standard.bool(forKey: "conversationEncryptionEnabled")
    }

    static func setConversationEncryptionEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "conversationEncryptionEnabled")
    }

    // MARK: - Disabled Tools

    /// The tools switched off, as every reader sees them: the person's own list plus any tool an
    /// organisation's edition closed (Plan HA C2). Clamped on read — the stored list is theirs.
    static var disabledTools: Set<String> {
        SettingsLockPolicy.effectiveDisabledTools(stored: storedDisabledTools, lockdown: PolicyEnvelope.lockdown)
    }

    private static var storedDisabledTools: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "disabledTools") ?? [])
    }

    /// Writes the person's list. A list read through the clamp carries the closed tools; they keep
    /// whatever the person had stored for them, so lifting the lockdown restores their own choice.
    static func setDisabledTools(_ tools: Set<String>) {
        let storable = SettingsLockPolicy.storableDisabledTools(
            written: tools, previouslyStored: storedDisabledTools, lockdown: PolicyEnvelope.lockdown)
        UserDefaults.standard.set(Array(storable), forKey: "disabledTools")
    }

    static func isToolEnabled(_ name: String) -> Bool {
        !disabledTools.contains(name)
    }

    static func setToolEnabled(_ name: String, enabled: Bool) {
        var disabled = disabledTools
        if enabled {
            disabled.remove(name)
        } else {
            disabled.insert(name)
        }
        setDisabledTools(disabled)
    }

    // MARK: - Offline Mode

    /// Tools that require an internet connection (excluding LLM which is always needed).
    static let internetRequiringTools: Set<String> = [
        "get_weather", "web_search", "get_news", "convert_currency", "product_lookup",
        "identify_song", "translate", "define_word", "daily_briefing",
        "find_nearby", "travel_time", "get_directions", "openclaw_skills", "play_podcast"
    ]

    static var offlineModeEnabled: Bool {
        UserDefaults.standard.bool(forKey: "offlineModeEnabled")
    }

    static func setOfflineModeEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "offlineModeEnabled")
        var disabled = disabledTools
        if enabled {
            disabled.formUnion(internetRequiringTools)
        } else {
            disabled.subtract(internetRequiringTools)
        }
        setDisabledTools(disabled)
    }

    // MARK: - Agent Model

    /// On-device agent model ID (Gemma 4 E2B by default).
    static let defaultAgentModelId = "mlx-community/gemma-4-e2b-it-4bit"

    static var agentModelId: String {
        UserDefaults.standard.string(forKey: "agentModelId") ?? defaultAgentModelId
    }

    static func setAgentModelId(_ id: String) {
        UserDefaults.standard.set(id, forKey: "agentModelId")
    }

    /// Whether the on-device agent model has been downloaded.
    @UserDefaultsBacked("agentModelDownloaded", default: false) static var agentModelDownloaded: Bool

    static func setAgentModelDownloaded(_ value: Bool) { agentModelDownloaded = value }

    /// Whether fast-tier queries may run on the *on-device* MLX agent model.
    ///
    /// Historically default-off because the gemma-4 agent model fatally crashed during
    /// inference: the VLM factory could not map its weights, and the fallbacks around that
    /// failure were where the crashes lived. The upstream load fix is now pinned (see
    /// `project.base.yml`), but the default stays off pending on-device confirmation that a
    /// full turn generates cleanly. Cloud agents are unaffected.
    @UserDefaultsBacked("localAgentEnabled", default: false) static var localAgentEnabled: Bool

    static func setLocalAgentEnabled(_ value: Bool) { localAgentEnabled = value }
}
