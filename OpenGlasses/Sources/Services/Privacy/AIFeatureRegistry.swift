import Foundation

/// W08.1 / W08.5 — the AI feature inventory, as code rather than a document.
///
/// The roadmap asks for an inventory of every AI feature, screened for the sensitive categories that
/// carry legal duties, each with a way to switch it off and an honest statement of what stays on
/// disk when it is off. The same argument that made `DataStoreRegistry` code applies here: a table in
/// a plan is accurate on the day it is written and wrong the first time somebody adds a tool.
/// `AIFeatureRegistryTests` checks this one — every feature registered, every switch resolvable,
/// every tool name real, and the erase claim exercised against the actual store.
///
/// Two things this registry deliberately is *not*. It is not a classification: whether a feature is
/// high-risk under a given regulation in a given market is a legal determination with a named owner,
/// and this file records the facts that determination needs, not its outcome. And it is not an
/// authorisation policy: `ToolAuthorizationPolicy` decides whether a *call* is allowed; this decides
/// whether a *feature* exists at all.
enum AIFeature: String, CaseIterable {

    // Person-facing, each screened `.none`. Face recognition, the one feature screened biometric,
    // was removed on 2026-11-13.
    case speakerIdentification
    /// Assistive Mode's Social mode: what is visible about the person in view — expression, gaze,
    /// posture, what they are doing — and never how they feel (Plan HP, redesigned by Plan HR).
    /// Grouped here for history; screened `.none` since HR.
    case assistiveSocial

    // Health
    case healthVault
    case medicationIdentifier
    case healthSafetyAdvisor
    case firstAidAssist
    case fitnessCoaching
    case healthSummaries

    // Worker safety
    case safetyAssessment
    case fieldAssist

    // External actuation
    case smartHomeControl
    case messaging
    case remoteInvoke

    // Neither, but AI and worth inventorying
    case ambientCaptions
    case myManuals
    /// Live hints (Plan MO): a short answer from the wearer's documents when someone asks them a
    /// question. Screened `.none`: it answers the question asked and never identifies, describes or
    /// judges the person asking.
    case liveHints

    // MARK: - Facets

    /// The categories that attract specific duties. A feature may sit in more than one; `none` is a
    /// positive statement that it was screened and sits in none, not that nobody looked.
    enum SensitiveCategory: String, CaseIterable {
        /// Identifies or categorises a person from a body characteristic — a face, a voice.
        case biometric
        /// Reads, infers or writes health information.
        case health
        /// Informs a decision about the safety of a worker at a workplace.
        case workerSafety
        /// Acts on the physical or social world outside the app — a lock, a light, a message sent
        /// under the wearer's name.
        case externalActuation
        case none
    }

    /// How a release disables the feature: the preferences key, and the accessor pair that reads and
    /// writes it. Named rather than closed over so a test can assert the key exists and round-trips.
    struct Switch {
        let key: String
        let isEnabled: () -> Bool
        let setEnabled: (Bool) -> Void
        /// True when the feature already had its own switch before the inventory existed. Recorded
        /// so nobody adds a second switch over the same feature.
        let preexisting: Bool
    }

    struct Record {
        let feature: AIFeature
        let title: String
        let sensitiveCategories: [SensitiveCategory]
        let disableSwitch: Switch
        /// The native tools this feature reaches the model through. Empty for a feature with no tool
        /// surface. Used by `AIFeatureGate.disabledToolNames`.
        let toolNames: [String]
        /// The stores this feature writes into, if any.
        let stores: [SensitiveStore]
        /// What is still on the device after the switch goes off — in words, honestly. "Nothing" is
        /// only written where nothing is true.
        let dataRetainedWhenDisabled: String
        /// What erases that data, or why nothing does.
        let erasure: SensitiveStore.Deletion
        /// Why the feature sits in the categories it does, where that is not obvious from its title
        /// — most of all a `.none` that a reader would otherwise expect to be sensitive.
        var screeningNote: String? = nil
    }

    // MARK: - The inventory

    var record: Record {
        switch self {

        case .speakerIdentification:
            // Screened `.none`, not `.biometric` (EU AI Act review §3.7, Plan HP P1 item 5).
            return Record(feature: self, title: "Speaker identification",
                          sensitiveCategories: [.none],
                          disableSwitch: Switch(key: "diarizationEnabled",
                                                isEnabled: { Config.diarizationEnabled },
                                                setEnabled: { Config.diarizationEnabled = $0 },
                                                preexisting: true),
                          toolNames: [],
                          stores: [],
                          dataRetainedWhenDisabled: "Nothing retained by naming a speaker: the name is held in memory and forgotten when captions stop or pause. A caption session, recording or note the wearer keeps still carries the label its lines had.",
                          erasure: .notSubjectLinked,
                          screeningNote: "Not biometric: the label is a name the wearer typed against the transcription service's per-session speaker cluster id, and no voiceprint, embedding or cross-session voice match exists.")

        case .assistiveSocial:
            // Not a tool: Assistive Mode routes to it from what the wearer says. Its switch is read
            // through `AssistiveModePolicy`. Screened `.none` since Plan HR made it observe-only;
            // the managed-phone and Field Assist refusals were lifted by owner decision on
            // 2026-10-07 (Plan HS P1 item 2), with HR's device run still owed as evidence.
            return Record(feature: self, title: "Assistive Social mode",
                          sensitiveCategories: [.none],
                          disableSwitch: Switch(key: "assistiveSocialEnabled",
                                                isEnabled: { Config.assistiveSocialEnabled },
                                                setEnabled: { Config.assistiveSocialEnabled = $0 },
                                                preexisting: false),
                          toolNames: [],
                          stores: [],
                          dataRetainedWhenDisabled: "Nothing retained — advice is spoken and not written.",
                          erasure: .notSubjectLinked,
                          screeningNote: "Not emotion recognition: it describes visible expression, gaze, posture and what the person is doing, and infers no emotional state or intention. Every answer is checked by a word filter, and one that names a feeling is never spoken. Observation of this kind is outside the definition in Article 3(39) of the EU AI Act.")

        case .healthVault:
            return Record(feature: self, title: "Health vault access",
                          sensitiveCategories: [.health],
                          disableSwitch: Switch(key: "healthVaultAIEnabled",
                                                isEnabled: { Config.healthVaultAIEnabled },
                                                setEnabled: { Config.healthVaultAIEnabled = $0 },
                                                preexisting: false),
                          toolNames: ["health_vault"],
                          stores: [.vaultDocuments],
                          dataRetainedWhenDisabled: "The vault's own contents — the wearer authored them and they are not a by-product of the AI feature. Disabling stops the model reading them.",
                          erasure: .unavailable("vaults are removed individually by identity"))

        case .medicationIdentifier:
            return Record(feature: self, title: "Medication identifier",
                          sensitiveCategories: [.health],
                          disableSwitch: Switch(key: "medicationIdentifierEnabled",
                                                isEnabled: { Config.medicationIdentifierEnabled },
                                                setEnabled: { Config.medicationIdentifierEnabled = $0 },
                                                preexisting: false),
                          toolNames: ["identify_medication"],
                          stores: [],
                          dataRetainedWhenDisabled: "Nothing. The identification is answered and not stored; the frame is not retained.",
                          erasure: .notSubjectLinked)

        case .healthSafetyAdvisor:
            return Record(feature: self, title: "Health safety advisor",
                          sensitiveCategories: [.health],
                          disableSwitch: Switch(key: "healthSafetyAdvisorEnabled",
                                                isEnabled: { Config.healthSafetyAdvisorEnabled },
                                                setEnabled: { Config.healthSafetyAdvisorEnabled = $0 },
                                                preexisting: false),
                          toolNames: ["health_check"],
                          stores: [],
                          dataRetainedWhenDisabled: "Nothing of its own. It reads the health vault, which has its own switch and its own erasure.",
                          erasure: .notSubjectLinked)

        case .firstAidAssist:
            // Covers camera triage as well as coaching: `vision_assess` refuses
            // `kind: first_aid_triage` while this switch is off (Plan HP P1 item 4), so turning it
            // off stops both. `vision_assess` itself is not listed — its other kinds are not first aid.
            // Camera triage is personal-use only (Plan HS P1 item 3): `vision_assess` refuses it and
            // leaves it out of its advertised kinds in a Field Assist edition or on a managed phone.
            return Record(feature: self, title: "First-aid coaching and triage",
                          sensitiveCategories: [.health],
                          disableSwitch: Switch(key: "firstAidAssistEnabled",
                                                isEnabled: { Config.firstAidAssistEnabled },
                                                setEnabled: { Config.firstAidAssistEnabled = $0 },
                                                preexisting: false),
                          toolNames: ["first_aid"],
                          stores: [],
                          dataRetainedWhenDisabled: "Nothing. Triage cards are in memory for the session and are not written to disk.",
                          erasure: .notSubjectLinked,
                          screeningNote: "Camera triage is for personal use only: it is not offered in Field Assist editions or on a phone managed by an organisation, where a first-response aid at work would be the emergency triage use in Annex III 5(d) of the EU AI Act. First-aid coaching, the spoken protocols, is available everywhere.")

        case .fitnessCoaching:
            return Record(feature: self, title: "Fitness coaching",
                          sensitiveCategories: [.health],
                          disableSwitch: Switch(key: "fitnessCoachingEnabled",
                                                isEnabled: { Config.fitnessCoachingEnabled },
                                                setEnabled: { Config.fitnessCoachingEnabled = $0 },
                                                preexisting: false),
                          toolNames: ["fitness_coach"],
                          stores: [],
                          dataRetainedWhenDisabled: "Workouts already written to Apple Health stay there — they are the wearer's health record, held by the operating system, and this app cannot and should not silently remove them.",
                          erasure: .unavailable("workouts belong to Apple Health; the wearer deletes them there"))

        case .healthSummaries:
            return Record(feature: self, title: "Health summaries",
                          sensitiveCategories: [.health],
                          disableSwitch: Switch(key: "healthSummariesEnabled",
                                                isEnabled: { Config.healthSummariesEnabled },
                                                setEnabled: { Config.healthSummariesEnabled = $0 },
                                                preexisting: false),
                          toolNames: ["health_summary"],
                          stores: [.healthSummaryCache],
                          dataRetainedWhenDisabled: "The last summary numbers kept for locked-phone answers stay until they expire after 24 hours or are cleared in Settings → Everyday → Health & Fitness → Health. Apple Health's own data is never touched.",
                          erasure: .api("HealthSummaryCache.clear()"))

        case .safetyAssessment:
            return Record(feature: self, title: "Safety assessment",
                          sensitiveCategories: [.workerSafety],
                          disableSwitch: Switch(key: "safetyAssessmentEnabled",
                                                isEnabled: { Config.safetyAssessmentEnabled },
                                                setEnabled: { Config.safetyAssessmentEnabled = $0 },
                                                preexisting: false),
                          toolNames: ["safety_assessment"],
                          stores: [.safetyAssessments],
                          dataRetainedWhenDisabled: "Assessment history stays: it is the site record, and a worksite assessment is kept deliberately rather than swept.",
                          erasure: .unavailable("assessment history is the site record"))

        case .fieldAssist:
            return Record(feature: self, title: "Field Assist sessions",
                          sensitiveCategories: [.workerSafety],
                          disableSwitch: Switch(key: "fieldAssistToolsEnabled",
                                                isEnabled: { Config.fieldAssistToolsEnabled },
                                                setEnabled: { Config.fieldAssistToolsEnabled = $0 },
                                                preexisting: false),
                          toolNames: ["field_session", "service_history"],
                          stores: [.fieldSessionLogs],
                          dataRetainedWhenDisabled: "Session logs stay: they are the engineer's own compliance record, and a warranty or refrigerant log that vanished with a settings toggle would be worse than one that stayed.",
                          erasure: .unavailable("a session log is the engineer's compliance record"))

        case .myManuals:
            return Record(feature: self, title: "My Manuals",
                          sensitiveCategories: [.none],
                          disableSwitch: Switch(key: "myManualsEnabled", isEnabled: { Config.myManualsEnabled },
                                                setEnabled: { Config.myManualsEnabled = $0 }, preexisting: false),
                          toolNames: ["manual_lookup", "manual_figure", "table_lookup", "show_source"],
                          stores: [.vaultDocuments, .vaultLedger, .ragDocuments, .capturedManuals],
                          dataRetainedWhenDisabled: MyManualsPaywallCopy.disclosure + " Switching answers off keeps your files and index; remove a manual to delete its copy and index.",
                          erasure: .unavailable("remove manuals individually in My Manuals"))

        case .smartHomeControl:
            return Record(feature: self, title: "Smart home control",
                          sensitiveCategories: [.externalActuation],
                          disableSwitch: Switch(key: "smartHomeControlEnabled",
                                                isEnabled: { Config.smartHomeControlEnabled },
                                                setEnabled: { Config.smartHomeControlEnabled = $0 },
                                                preexisting: false),
                          toolNames: ["smart_home", "home_assistant"],
                          stores: [],
                          dataRetainedWhenDisabled: "Nothing. Home state belongs to HomeKit or the Home Assistant instance, not to this app.",
                          erasure: .notSubjectLinked)

        case .messaging:
            return Record(feature: self, title: "Messaging and email",
                          sensitiveCategories: [.externalActuation],
                          disableSwitch: Switch(key: "aiMessagingEnabled",
                                                isEnabled: { Config.aiMessagingEnabled },
                                                setEnabled: { Config.aiMessagingEnabled = $0 },
                                                preexisting: false),
                          toolNames: ["send_message", "send_via", "asian_messaging"],
                          stores: [],
                          dataRetainedWhenDisabled: "Nothing here. A message already sent lives in the messaging app it was sent from.",
                          erasure: .notSubjectLinked)

        case .remoteInvoke:
            return Record(feature: self, title: "Remote invocation",
                          sensitiveCategories: [.externalActuation],
                          disableSwitch: Switch(key: "agentModeEnabled",
                                                isEnabled: { Config.agentModeEnabled },
                                                setEnabled: { Config.setAgentModeEnabled($0) },
                                                preexisting: true),
                          toolNames: [],
                          stores: [.remoteInvokeAudit],
                          dataRetainedWhenDisabled: "The remote-invoke audit log stays, deliberately: the record of what was invoked outlives permission to invoke.",
                          erasure: .unavailable("the trail is what makes remote invocation reviewable"))

        case .ambientCaptions:
            return Record(feature: self, title: "Ambient captions",
                          sensitiveCategories: [.none],
                          disableSwitch: Switch(key: "ambientCaptionsEnabled",
                                                isEnabled: { Config.ambientCaptionsEnabled },
                                                setEnabled: { Config.ambientCaptionsEnabled = $0 },
                                                preexisting: false),
                          toolNames: [],
                          // Plan KP P5: only while Keep caption sessions is on (off by default).
                          stores: [.captionSessions],
                          dataRetainedWhenDisabled: "Kept caption sessions, if Keep caption sessions was turned on: each stays on this phone for seven days from when it began, or until it is deleted. With that switch off, as it is by default, captions are held for the session and are not written to disk.",
                          erasure: .api("CaptionSessionStore.deleteAll()"))

        case .liveHints:
            // Plan MO §9–§10. The session's captions are the caption service's, kept only under its
            // own Keep caption sessions switch; the hints themselves are never written. P2: the talk
            // note, off by default, is kept as a conversation with its note.
            return Record(feature: self, title: "Live hints",
                          sensitiveCategories: [.none],
                          disableSwitch: Switch(key: "liveHintsEnabled",
                                                isEnabled: { Config.liveHintsEnabled },
                                                setEnabled: { Config.liveHintsEnabled = $0 },
                                                preexisting: false),
                          toolNames: [],
                          stores: [.conversationThreads],
                          dataRetainedWhenDisabled: "The talk notes of sessions that had the talk note switched on (off by default): each is kept with your conversations and deleted with them. Hints, the questions they answer and their passages are held in memory for the session and go when it stops; none is written to the conversation, memory or disk.",
                          erasure: .api("ConversationStore.deleteThread(_:)"),
                          screeningNote: "Not biometric: voices are told apart only by the transcription service's per-session speaker cluster, and the wearer's own voice is a tap held in memory for the session, never written to the speaker names. No voiceprint, embedding or cross-session voice match exists. A hint answers the question asked from the wearer's documents and never describes or judges the person asking.")
        }
    }
}

/// Reads the inventory's switches at each feature's entry point (W08.5).
///
/// Deliberately trivial. The value is not in the logic, it is in there being one place every entry
/// point asks, so "can this release turn that off?" has an answer that is checked rather than
/// remembered.
enum AIFeatureGate {

    static func isEnabled(_ feature: AIFeature) -> Bool {
        feature.record.disableSwitch.isEnabled()
    }

    /// The refusal a disabled feature's tool returns. Says which switch, so the wearer can find it.
    static func disabledMessage(_ feature: AIFeature) -> String {
        String(localized: "\(feature.record.title) is turned off in Settings. Turn it back on to use this.")
    }

    /// Every tool name belonging to a currently disabled feature.
    ///
    /// `NativeToolRouter.execute` refuses these by name before any dispatch (Plan HR P2 item 6), so
    /// a feature switched off is unreachable from every surface that funnels through the router —
    /// a model turn in any mode, Siri, a skill pack, a composed tool. The tools that gate themselves
    /// inline keep doing so as a second line.
    static var disabledToolNames: Set<String> {
        Set(AIFeature.allCases
            .filter { appliesToTools($0) && !isEnabled($0) }
            .flatMap { $0.record.toolNames })
    }

    /// Whether a tool call should be refused because its feature is off.
    static func isToolDisabled(_ name: String) -> Bool {
        disabledFeature(forTool: name) != nil
    }

    /// The switched-off feature that owns a tool, or nil when the tool is callable. What the router
    /// asks, because the refusal names the feature (`disabledMessage`), not just the fact.
    static func disabledFeature(forTool name: String) -> AIFeature? {
        AIFeature.allCases.first { appliesToTools($0) && $0.record.toolNames.contains(name) && !isEnabled($0) }
    }

    private static func appliesToTools(_ feature: AIFeature) -> Bool {
        feature != .myManuals || !Config.fieldAssistActive
    }
}
