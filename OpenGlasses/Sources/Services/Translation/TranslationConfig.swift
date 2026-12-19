import Foundation

/// Plan BY P2 — translated-caption settings and the cloud-tier gate.
extension Config {

    /// Master toggle for translated captions. Off by default — when off, ambient captions
    /// transcribe exactly as before (no translation path is touched).
    static var translationCaptionsEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "translationCaptionsEnabled") }
        set { UserDefaults.standard.set(newValue, forKey: "translationCaptionsEnabled") }
    }

    /// BCP-47 code the captions render in. Until it is chosen, the phone's own language: someone sent
    /// a tour may never open these settings (Plan OH).
    static var translationTargetLanguage: String {
        get { UserDefaults.standard.string(forKey: "translationTargetLanguage") ?? phoneLanguage }
        set { UserDefaults.standard.set(newValue, forKey: "translationTargetLanguage") }
    }

    private static var phoneLanguage: String {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return TranslationLanguages.curated.contains { $0.code == code } ? code : "en"
    }

    /// The language people nearby are speaking (Plan OH), as a recogniser locale such as "vi-VN".
    /// Nil works it out from what is heard, where something can.
    static var heardLanguage: String? {
        get { UserDefaults.standard.string(forKey: "translationHeardLanguage").flatMap { $0.isEmpty ? nil : $0 } }
        set { UserDefaults.standard.set(newValue, forKey: "translationHeardLanguage") }
    }

    /// The Translation role. A model that is no longer saved reads as Automatic, as Vision's does.
    static var translationRole: TranslationRoleChoice {
        get {
            let choice = TranslationRoleChoice(stored: UserDefaults.standard.string(forKey: "translationRole"))
            if case .model(let id) = choice, !savedModels.contains(where: { $0.id == id }) { return .automatic }
            return choice
        }
        set { UserDefaults.standard.set(newValue.stored, forKey: "translationRole") }
    }

    /// Show the source-language transcript as a secondary ribbon under each translated caption.
    static var translationShowOriginal: Bool {
        get { UserDefaults.standard.bool(forKey: "translationShowOriginal") }
        set { UserDefaults.standard.set(newValue, forKey: "translationShowOriginal") }
    }

    /// Cloud-tier gate — mirrors `isDiarizationConfigured`: explicit opt-in + a usable key +
    /// **not** HIPAA. Checked at session start AND on every audio buffer (`GeminiTranslationProvider`),
    /// so a mid-session HIPAA flip stops audio egress immediately.
    static var isTranslationCloudConfigured: Bool {
        translationCaptionsEnabled && isGeminiLiveConfigured && !hipaaMode
    }

    // MARK: Spoken interpreter

    /// The spoken two-way interpreter. Off by default like the cloud captions above, for the same
    /// reason: the voice of someone who never chose the app goes to Google. An organisation may
    /// pin it off (`SettingKey.interpreterEnabled`), never on.
    static var interpreterEnabled: Bool {
        get {
            PolicyEnvelope.bool(.interpreterEnabled,
                                stored: UserDefaults.standard.object(forKey: "interpreterEnabled") as? Bool ?? false)
        }
        set {
            guard !PolicyEnvelope.isLocked(.interpreterEnabled) else { return }
            UserDefaults.standard.set(newValue, forKey: "interpreterEnabled")
        }
    }

    /// Whether the wearer has been told, ever, that the interpreter goes to the cloud. A done-marker
    /// rather than a setting, so there is nothing to switch off.
    static var interpreterCloudNoticeGiven: Bool {
        get { UserDefaults.standard.bool(forKey: "interpreterCloudNoticeGiven") }
        set { UserDefaults.standard.set(newValue, forKey: "interpreterCloudNoticeGiven") }
    }

    static func interpreterGateInputs(pair: InterpreterPair, usesGeminiLive: Bool) -> InterpreterGate.Inputs {
        InterpreterGate.Inputs(optedIn: interpreterEnabled,
                               orgPinnedOff: PolicyEnvelope.isLocked(.interpreterEnabled),
                               hipaaMode: hipaaMode,
                               localOnly: hipaaLocalOnly,
                               geminiConfigured: isGeminiLiveConfigured,
                               usesGeminiLive: usesGeminiLive,
                               pairIsUsable: pair.isUsable)
    }

    // MARK: Two-way conversation mode (BY P3)

    /// Two-way conversation mode: each side's speech renders in the other's language.
    static var translationTwoWayEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "translationTwoWayEnabled") }
        set { UserDefaults.standard.set(newValue, forKey: "translationTwoWayEnabled") }
    }

    /// The wearer's own language in two-way mode (the leg the HUD shows).
    static var translationLanguageA: String {
        get { UserDefaults.standard.string(forKey: "translationLanguageA") ?? "en" }
        set { UserDefaults.standard.set(newValue, forKey: "translationLanguageA") }
    }

    /// The interlocutor's language in two-way mode.
    static var translationLanguageB: String {
        get { UserDefaults.standard.string(forKey: "translationLanguageB") ?? "es" }
        set { UserDefaults.standard.set(newValue, forKey: "translationLanguageB") }
    }

    /// The language translated captions render in for the *wearer* — leg A in two-way mode,
    /// the target otherwise. Drives the `TranscriptGuard` locale and HUD leg routing.
    static var translationWearerLanguage: String {
        translationTwoWayEnabled ? translationLanguageA : translationTargetLanguage
    }
}

/// Curated language-pair scope for the v1 UI (BY open decision: curated beats free-pick — the
/// picker stays scannable and every entry is a language the cloud tier translates well).
enum TranslationLanguages {
    /// `(BCP-47 code, English display name)`, alphabetical by name.
    static let curated: [(code: String, name: String)] = [
        ("zh", "Chinese"),
        ("en", "English"),
        ("fr", "French"),
        ("de", "German"),
        ("hi", "Hindi"),
        ("it", "Italian"),
        ("ja", "Japanese"),
        ("ko", "Korean"),
        ("pt", "Portuguese"),
        ("es", "Spanish"),
        ("th", "Thai"),
        ("vi", "Vietnamese"),
    ]

    static func displayName(for code: String) -> String {
        curated.first(where: { $0.code == code })?.name
            ?? Locale(identifier: "en").localizedString(forIdentifier: code)
            ?? code
    }
}
