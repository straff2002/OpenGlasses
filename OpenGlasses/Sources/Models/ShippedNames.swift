import Foundation

/// The names of the modes, prompts, tiles, playbooks and scheduled tasks the app ships, in the
/// app's language.
///
/// Storage keeps the English name a mode shipped with (`Persona.name`), so changing the phone's
/// language changes what is shown and never what is saved. Screens, spoken lines and menus read
/// `displayName`; `name` is for storage, files and comparisons.
///
/// The literals here are what puts these names in the string catalog. Anything shipped
/// without a line here fails `ShippedNamesTests`.
enum ShippedNames {

    static let modes: [String: LocalizedStringResource] = [
        "mode-museum-guide": "Museum Guide",
        "mode-reading-assistant": "Reading Assistant",
        "mode-accessibility": "Accessibility Assistant",
        "mode-travel-guide": "Travel Guide",
        "mode-shopping-assistant": "Shopping Assistant",
        "mode-nature-guide": "Nature Guide",
        "mode-meeting-assistant": "Meeting Assistant",
        "mode-language-tutor": "Language Tutor",
        "mode-cooking-assistant": "Cooking Assistant",
        "mode-wine-sommelier": "Wine Sommelier",
        "mode-clinical-assistant": "Clinical Assistant",
        "mode-nutrition-analyzer": "Nutrition Analyzer",
        "mode-fitness-coach": "Fitness Coach",
        "mode-golf-caddy": "Golf Caddy",
        "mode-feynman": "Researcher",
    ]

    /// What each mode is for, in a few words: the gallery says this instead of a wake phrase to learn.
    static let modeSummaries: [String: LocalizedStringResource] = [
        "mode-museum-guide": "Explains art and exhibits",
        "mode-reading-assistant": "Reads text aloud and translates it",
        "mode-accessibility": "Describes what's around you",
        "mode-travel-guide": "Tells you about the places you see",
        "mode-shopping-assistant": "Reads labels and compares products",
        "mode-nature-guide": "Names plants, birds and animals",
        "mode-meeting-assistant": "Keeps notes and action items",
        "mode-language-tutor": "Conversation practice in another language",
        "mode-cooking-assistant": "Walks you through recipes",
        "mode-wine-sommelier": "Reads wine labels and suggests pairings",
        "mode-clinical-assistant": "Notes observations during patient visits",
        "mode-nutrition-analyzer": "Estimates what's in your food",
        "mode-fitness-coach": "Counts reps and coaches your workout",
        "mode-golf-caddy": "Helps choose clubs and keeps score",
        "mode-feynman": "Answers with sources and says how sure it is",
    ]

    static let presets: [String: LocalizedStringResource] = [
        "preset-default": "Default",
        "preset-tokens": "Tokens Saver",
        "preset-concise": "Concise",
        "preset-technical": "Technical",
        "preset-creative": "Creative",
        "preset-navigation": "Navigation Aid",
        "preset-ultra-concise": "Ultra-Concise",
        "preset-museum-guide": "Museum Guide",
        "preset-reading-assistant": "Reading Assistant",
        "preset-accessibility": "Accessibility Assistant",
        "preset-travel-guide": "Travel Guide",
        "preset-shopping-assistant": "Shopping Assistant",
        "preset-nature-guide": "Nature Guide",
        "preset-meeting-assistant": "Meeting Assistant",
        "preset-language-tutor": "Language Tutor",
        "preset-cooking-assistant": "Cooking Assistant",
        "preset-wine-sommelier": "Wine Sommelier",
        "preset-clinical-assistant": "Clinical Assistant",
        "preset-nutrition-analyzer": "Nutrition Analyzer",
        "preset-fitness-coach": "Fitness Coach",
        "preset-golf-caddy": "Golf Caddy",
    ]

    /// The live modes (`LiveAIMode.builtIn`, then `LiveAIMode.watchModes`), by id.
    static let liveModes: [String: LocalizedStringResource] = [
        "standard": "Standard",
        "museum": "Museum Guide",
        "accessibility": "Blind Assistant",
        "reading": "Reading Assistant",
        "translator": "Live Translator",
        "interpreter": "Interpreter",
        "tutor": "Language Tutor",
        "golf": "Golf Caddy",
        "observation": "Observation",
        "audioDescription": "Audio Description",
        "findSomething": "Find Something",
        "silent": "Silent",
    ]

    /// The home grid's own tiles (`HomeGridAction.builtIns`), by id.
    static let homeActions: [String: LocalizedStringResource] = [
        "meetings-today": LocalizedStringResource("Meetings", comment: "A tile on the Home grid: today's meetings. One line, keep it short."),
        "tasks-today": "Tasks",
        "daily-brief": LocalizedStringResource("Brief", comment: "A tile on the Home grid: a short summary of the day (a noun). One line, keep it short."),
        "weather": "Weather",
        "quick-note": LocalizedStringResource("Note", comment: "A tile on the Home grid: write a note. One line, keep it short."),
        "timer": "Timer",
        "photo-to-event": LocalizedStringResource("Photo → Event", comment: "A tile on the Home grid: a photo becomes a calendar event. One line, keep it short."),
        "photo-to-task": LocalizedStringResource("Photo → Task", comment: "A tile on the Home grid: a photo becomes a reminder. One line, keep it short."),
        "scan-document": LocalizedStringResource("Scan Doc", comment: "A tile on the Home grid: scan a document. One line, keep it short."),
        "read-text": "Read Text",
    ]

    /// The quick actions the app ships: the first speed dial, the travel, Field Assist and trade
    /// tiles, and the ready-made templates, by id.
    static let quickActions: [String: LocalizedStringResource] = [
        "describe": "Describe",
        "record-meeting": LocalizedStringResource("Record (a meeting)", defaultValue: "Record", comment: "A tile on the Home grid that starts an audio recording of a meeting. The English is only the word Record. One line, keep it short."),
        "travel-translate-sign-menu": LocalizedStringResource("Translate Sign", comment: "A tile on the Home grid: translate a sign or menu from a photo. One line, keep it short."),
        "travel-ask-local-phrase": LocalizedStringResource("Local Phrase", comment: "A tile on the Home grid: how to say something in the local language. One line, keep it short."),
        "my-manuals": "My Manuals",
        "field-assist": "Field Assist",
        "fa-log-photo": LocalizedStringResource("Log Photo", comment: "A technician's tile: add a photo to the job's record. One line, keep it short."),
        "fa-fault-code": LocalizedStringResource("Fault Code", comment: "A technician's tile: read a machine's fault code. One line, keep it short."),
        "fa-safety-check": LocalizedStringResource("Safety Check", comment: "A technician's tile. One line, keep it short."),
        "fa-order-part": LocalizedStringResource("Order Part", comment: "A technician's tile: order a spare part. One line, keep it short."),
        "fa-send-report": LocalizedStringResource("Send Report", comment: "A technician's tile: send the job's report. One line, keep it short."),
        "fa-read-gauges": LocalizedStringResource("Read Gauges", comment: "A refrigeration technician's tile: read pressure gauges. One line, keep it short."),
        "fa-pt-lookup": LocalizedStringResource("P-T Lookup", comment: "A refrigeration technician's tile: pressure-temperature lookup. One line, keep it short."),
        "skin-analysis": "Skin Check",
        "nutrition-scan": LocalizedStringResource("Nutrition", comment: "A ready-made action: what is in this food. One line, keep it short."),
        "clinical-note": LocalizedStringResource("SOAP Note", comment: "A ready-made action: a clinical note (subjective, objective, assessment, plan). One line, keep it short."),
        "golf-club": LocalizedStringResource("Club?", comment: "A ready-made action: which golf club should I use? One line, keep it short."),
        "translate-sign": "Translate",
        "summarize-page": "Summarize",
        "identify-plant": LocalizedStringResource("Plant ID", comment: "A ready-made action: identify a plant. One line, keep it short."),
        "price-check": LocalizedStringResource("Price Check", comment: "A ready-made action: read a price tag. One line, keep it short."),
    ]

    /// The scheduled tasks the app ships (`AgentScheduler.ScheduledTask.defaults`), by id.
    static let scheduledTasks: [String: LocalizedStringResource] = [
        "calendar-check": LocalizedStringResource("Upcoming Events", comment: "The name of a scheduled task that checks the calendar."),
        "periodic-awareness": LocalizedStringResource("Context Check", comment: "The name of a scheduled task that checks reminders and timers."),
        "memory-reflection": LocalizedStringResource("Memory Reflection", comment: "The name of a scheduled task that keeps useful facts from recent conversations."),
        "capability-review": LocalizedStringResource("Suggest Improvements", comment: "The name of a scheduled task that suggests automations."),
    ]

    /// The playbooks the app ships (`PlaybookStore.defaults`), by id: each one's name, step titles
    /// and step details. A step's id is made up on each install, so a step is found by its text.
    static let playbooks: [String: [LocalizedStringResource]] = [
        "site-visit": [
            "Site Visit",
            "Start Recording",
            "Begin ambient transcription to capture the full site discussion. Say 'start transcription' or use the ambient captions tool.",
            "Walkthrough",
            "Walk the site with the client. Discuss scope of work, concerns, measurements, and timelines. The transcription is running — just talk naturally.",
            "Photo Documentation",
            "Take photos of key areas discussed — problem spots, measurements, finishes, materials.",
            "Confirm Details",
            "Review what was discussed. Confirm scope, timeline, budget expectations, and next steps with the client.",
            "Generate Emails",
            "Stop transcription. Say 'summarize the site visit and draft two emails: one for the homeowner confirming what we discussed, and one for my team with the action items and technical details. Use the email addresses from the reference material.'",
            "Review & Send",
            "Review the drafted emails, make any edits, then say 'send the homeowner email' and 'send the team email' to open them in Mail.",
        ],
        "meeting-agenda": [
            "Meeting Agenda",
            "Introductions",
            "Welcome everyone, state meeting purpose",
            "Review previous action items",
            "Check status of items from last meeting",
            LocalizedStringResource("Main topics", comment: "A step of a meeting."),
            "Discuss agenda items",
            "Action items",
            "Assign tasks with owners and deadlines",
            LocalizedStringResource("Wrap up", comment: "The last step of a meeting."),
            "Summarize decisions and next steps",
        ],
        "vehicle-inspection": [
            "Vehicle Inspection",
            LocalizedStringResource("Tires", comment: "A vehicle inspection step."),
            "Check pressure and tread depth on all four tires",
            LocalizedStringResource("Fluids", comment: "A vehicle inspection step: oil, coolant and so on."),
            "Check oil, coolant, brake fluid, washer fluid levels",
            LocalizedStringResource("Lights", comment: "A vehicle inspection step."),
            "Test headlights, tail lights, turn signals, brake lights",
            LocalizedStringResource("Mirrors", comment: "A vehicle inspection step."),
            "Adjust side mirrors and rear-view mirror",
            "Seatbelt",
            "Verify seatbelt clicks and retracts properly",
            LocalizedStringResource("Dashboard", comment: "A vehicle inspection step: the car's instrument panel."),
            "Check for warning lights, verify fuel level",
        ],
        "recipe-template": [
            "Recipe Template",
            "Gather ingredients",
            "Check all ingredients are available and measured",
            LocalizedStringResource("Prep", comment: "A cooking step: wash and chop."),
            "Wash, chop, and prepare all ingredients",
            LocalizedStringResource("Cook", comment: "A cooking step."),
            "Follow cooking instructions",
            LocalizedStringResource("Plate", comment: "A cooking step: put the food on plates."),
            "Arrange on plates and garnish",
            LocalizedStringResource("Clean up", comment: "A cooking step: wash the dishes."),
            "Wash dishes and clean workspace",
        ],
        "patient-encounter": [
            "Patient Encounter",
            "Chief Complaint",
            "Greet the patient and establish the chief complaint. Say 'start transcription' to begin ambient documentation. Ask: What brings you in today? Duration, onset, severity.",
            "History of Present Illness",
            "Explore the HPI using OLDCARTS: Onset, Location, Duration, Character, Aggravating/Alleviating factors, Radiation, Timing, Severity. Note relevant negatives.",
            "Review of Systems",
            "Conduct targeted ROS based on the chief complaint. Cover constitutional, relevant organ systems, and pertinent positives/negatives.",
            "Physical Exam",
            "Perform and narrate exam findings. Document skin lesions, wounds, or rashes with photos. Describe morphology, distribution, and measurements aloud.",
            "Assessment & Differential",
            "State your working diagnosis and differential. Say 'what are the differentials for [finding]?' if you want AI-assisted differential generation.",
            LocalizedStringResource("Plan (of care)", defaultValue: "Plan", comment: "A step in a doctor's visit: the treatment plan. The English is only the word Plan."),
            "Dictate the plan: diagnostics ordered (labs, imaging, biopsy), prescriptions, referrals, follow-up timeline, and patient education points.",
            LocalizedStringResource("Generate Note", comment: "A step: write the doctor's note."),
            "Say 'summarize this encounter as a SOAP note' to generate a structured clinical note from the transcription. Review for accuracy before finalizing.",
        ],
        "skin-check": [
            LocalizedStringResource("Skin Check", comment: "The name of a doctor's skin examination checklist, and of a photo action."),
            "Patient History",
            "Ask about skin cancer history (personal and family), sun exposure habits, prior biopsies, changing lesions, and Fitzpatrick skin type.",
            "Scalp & Face",
            "Examine scalp, forehead, ears, nose, lips, and periorbital areas. Note ABCDEs for pigmented lesions.",
            "Neck & Upper Extremities",
            "Check neck, shoulders, arms, hands, and nails. Document actinic keratoses, nevi, and suspicious lesions.",
            LocalizedStringResource("Trunk", comment: "A skin check step: the body, not a car."),
            "Examine chest, abdomen, and back. Pay attention to areas of chronic sun exposure.",
            "Lower Extremities",
            "Check legs, feet, soles, and toenails. Note any stasis changes, melanonychia, or acral lesions.",
            "Document & Plan",
            "Summarize findings. Say 'generate a skin check note listing all documented lesions with locations and descriptions.' Schedule biopsies or follow-ups.",
        ],
    ]

    /// What a Chinese speaker can say to start a shipped mode: a short "… 模式" and the mode's
    /// Chinese name, in Traditional then Simplified.
    ///
    /// The listener runs a recogniser in the wearer's language, and a Chinese one writes Han, so
    /// "hey museum" is only matched when it happens to come out in Latin letters. These are matched
    /// whatever language the app is in, as the recogniser may be Chinese when the app is not. The
    /// matcher compares text, and the two scripts differ (館/馆), so both are listed. Each is four
    /// characters or more, above the matcher's three-character floor inside a sentence.
    static let chineseModePhrases: [String: (traditional: [String], simplified: [String])] = [
        "mode-museum-guide": (["博物館模式", "博物館導覽"], ["博物馆模式", "博物馆导览"]),
        "mode-reading-assistant": (["閱讀模式", "閱讀助手"], ["阅读模式", "阅读助手"]),
        "mode-accessibility": (["無障礙模式", "無障礙助手"], ["无障碍模式", "无障碍助手"]),
        "mode-travel-guide": (["旅遊模式", "旅遊導覽"], ["旅游模式", "旅游导览"]),
        "mode-shopping-assistant": (["購物模式", "購物助手"], ["购物模式", "购物助手"]),
        "mode-nature-guide": (["自然模式", "自然導覽"], ["自然模式", "自然导览"]),
        "mode-meeting-assistant": (["會議模式", "會議助手"], ["会议模式", "会议助手"]),
        "mode-language-tutor": (["語言模式", "語言導師"], ["语言模式", "语言导师"]),
        "mode-cooking-assistant": (["烹飪模式", "烹飪助手", "做菜模式"], ["烹饪模式", "烹饪助手", "做菜模式"]),
        "mode-wine-sommelier": (["品酒模式", "侍酒師模式"], ["品酒模式", "侍酒师模式"]),
        "mode-clinical-assistant": (["臨床模式", "臨床助手"], ["临床模式", "临床助手"]),
        "mode-nutrition-analyzer": (["營養模式", "營養分析"], ["营养模式", "营养分析"]),
        "mode-fitness-coach": (["健身模式", "健身教練"], ["健身模式", "健身教练"]),
        "mode-golf-caddy": (["高爾夫模式", "高爾夫桿弟"], ["高尔夫模式", "高尔夫球童"]),
        "mode-feynman": (["研究模式", "研究員模式"], ["研究模式", "研究员模式"]),
    ]

    /// What a speaker of a recogniser's language other than English or Chinese can say to start a
    /// shipped mode: "modo museo", "guía de museo". Only that language's: a recogniser writes one
    /// language, and close words in another ("modo viagem") would only add false wakes.
    static func modePhrases(modeId: String, language: String) -> [String] {
        ShippedModePhrases.byLanguage[CommandPhrases.languageCode(language)]?[modeId] ?? []
    }

    /// A shipped mode's Chinese phrases, both scripts, with the phone's script first; none for
    /// any other persona.
    static func chinesePhrases(modeId: String,
                               script: Config.ChineseScript = Config.preferredChineseScript) -> [String] {
        guard let phrases = chineseModePhrases[modeId] else { return [] }
        let ordered = script == .simplified
            ? phrases.simplified + phrases.traditional
            : phrases.traditional + phrases.simplified
        var seen = Set<String>()
        return ordered.filter { seen.insert($0).inserted }
    }

    /// A mode's name to show. Translated only while the stored name is the shipped one: a renamed
    /// mode keeps its id, and a persona the wearer made has an id of its own, so in both cases
    /// what they typed is returned untouched.
    static func mode(id: String, name: String, bundle: Bundle = .main) -> String {
        guard let shipped = modes[id], shipped.key == name else { return name }
        return bundle.localizedString(forKey: shipped.key, value: shipped.key, table: nil)
    }

    /// A live mode's name to show, in the app's language.
    static func liveMode(_ mode: LiveAIMode, bundle: Bundle = .main) -> String {
        guard let shipped = liveModes[mode.id] else { return mode.name }
        return bundle.localizedString(forKey: shipped.key, value: shipped.key, table: nil)
    }

    /// What a shipped mode is for, in the app's language; nil for any other persona.
    static func modeSummary(id: String, bundle: Bundle = .main) -> String? {
        modeSummaries[id].map { bundle.localizedString(forKey: $0.key, value: $0.key, table: nil) }
    }

    /// A prompt's name to show. Editing a shipped prompt clears `isBuiltIn`, so the flag is enough.
    static func preset(_ preset: PromptPreset, bundle: Bundle = .main) -> String {
        guard preset.isBuiltIn, let shipped = presets[preset.id] else { return preset.name }
        return bundle.localizedString(forKey: shipped.key, value: shipped.key, table: nil)
    }

    /// A home grid tile's name to show.
    static func homeAction(id: String, label: String, bundle: Bundle = .main) -> String {
        shown(homeActions[id], stored: label, bundle: bundle)
    }

    /// A quick action's name to show: as typed, unless it is one the app ships under its own name.
    static func quickAction(id: String, label: String, bundle: Bundle = .main) -> String {
        shown(quickActions[id], stored: label, bundle: bundle)
    }

    /// A scheduled task's name to show.
    static func scheduledTask(id: String, name: String, bundle: Bundle = .main) -> String {
        shown(scheduledTasks[id], stored: name, bundle: bundle)
    }

    /// A playbook's name, or one of its steps' words, to show. Only the shipped playbook's own
    /// text is translated: an edited step, or one the wearer or the assistant wrote, is not.
    static func playbookText(id: String, text: String, bundle: Bundle = .main) -> String {
        shown(playbooks[id]?.first { english($0) == text }, stored: text, bundle: bundle)
    }

    /// Words another screen uses in another sense, which need a key of their own here: the key,
    /// and the English it stands for.
    private static let wordsWithTheirOwnKey = ["Record (a meeting)": "Record", "Plan (of care)": "Plan"]

    /// The English a line stands for, which is what is stored.
    static func english(_ shipped: LocalizedStringResource) -> String {
        wordsWithTheirOwnKey[shipped.key] ?? shipped.key
    }

    /// The shipped line in the bundle's language while `stored` is still its English; else `stored`.
    private static func shown(_ shipped: LocalizedStringResource?, stored: String, bundle: Bundle) -> String {
        guard let shipped, english(shipped) == stored else { return stored }
        let translated = bundle.localizedString(forKey: shipped.key, value: stored, table: nil)
        return translated == shipped.key ? stored : translated
    }
}

extension Persona {
    /// The name to show or speak: a shipped mode's in the app's language, any other as typed.
    var displayName: String { ShippedNames.mode(id: id, name: name) }

    /// What a shipped mode is for, in the app's language; nil for any other persona.
    var summary: String? { ShippedNames.modeSummary(id: id) }

    /// Takes a name edited on screen. The field starts from `displayName`, so a name left as it
    /// was shown is not a rename, and the stored one stays.
    mutating func rename(to typed: String) {
        let trimmed = typed.trimmingCharacters(in: .whitespaces)
        guard trimmed != displayName else { return }
        name = trimmed
    }
}

extension LiveAIMode {
    /// The name to show or speak, in the app's language.
    var displayName: String { ShippedNames.liveMode(self) }
}

extension PromptPreset {
    /// The name to show: a shipped prompt's in the app's language, any other as typed.
    var displayName: String { ShippedNames.preset(self) }
}

extension HomeGridAction {
    /// The name to show or speak, in the app's language.
    var displayName: String { ShippedNames.homeAction(id: id, label: label) }
}

extension QuickAction {
    /// The name to show or speak: a shipped action's in the app's language, any other as typed.
    var displayName: String { ShippedNames.quickAction(id: id, label: label) }

    /// The name to store after an edit. The field starts from `displayName`, so a name left as it
    /// was shown is not a rename, and the stored one stays.
    func storedLabel(typed: String) -> String {
        typed == displayName ? label : typed
    }
}

extension AgentScheduler.ScheduledTask {
    /// The name to show or speak: a shipped task's in the app's language, any other as typed.
    var displayName: String { ShippedNames.scheduledTask(id: id, name: name) }

    /// Takes a name edited on screen; one left as it was shown is not a rename.
    mutating func rename(to typed: String) {
        let trimmed = typed.trimmingCharacters(in: .whitespaces)
        guard trimmed != displayName else { return }
        name = trimmed
    }
}

extension Playbook {
    /// The name to show or speak: a shipped playbook's in the app's language, any other as typed.
    var displayName: String { ShippedNames.playbookText(id: id, text: name) }

    /// A step's title to show.
    func displayTitle(of step: PlaybookStep) -> String { ShippedNames.playbookText(id: id, text: step.title) }

    /// A step's instructions to show. What the assistant is sent is the stored `detail`.
    func displayDetail(of step: PlaybookStep) -> String { ShippedNames.playbookText(id: id, text: step.detail) }
}
