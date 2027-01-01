import Foundation

/// A trail row's words for one tool call: the title, and — when the wearer was shown an approval
/// line — that line as the detail.
struct ActivityTitle: Equatable, Sendable {
    let title: String
    let detail: String?
}

/// Titles for the trail (Plan IW): one fixed, past-tense, second-person template per side-effecting
/// native tool, sharpened by the action key where a tool has several actions. A tool whose reply may
/// be a refusal or a question titles its own calls (`ActivityToolReport`), and its template claims
/// nothing.
///
/// The model never writes a title. Where the call went through an approval, the approval line the
/// wearer saw (`ToolEffectClassifier.approvalSummary`) becomes the detail, so the row shows exactly
/// what was approved — minus any quoted message body, because the trail holds the assistant's
/// actions, never the wearer's words. Reads get no title at all: the trail is actions, not a
/// transcript. `ActivityTitlerTests` walks the real registry and fails on any side-effecting tool
/// without a template here.
enum ActivityTitler {

    struct Template: Sendable {
        let title: String
        /// Sharper titles for particular actions (aliases listed as their own keys).
        let actions: [String: String]
        /// Actions of a side-effecting tool that only read, and so are not recorded.
        let reads: Set<String>

        init(_ title: String, actions: [String: String] = [:], reads: Set<String> = []) {
            self.title = title
            self.actions = actions
            self.reads = reads
        }
    }

    /// The title, or nil when the call only reads.
    static func title(tool: String, actionKey: String?, approvalSummary: String? = nil,
                      effectClass: ToolEffectClass) -> ActivityTitle? {
        guard effectClass != .readOnly else { return nil }
        let action = actionKey?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let title: String
        if let template = templates[tool] {
            if let action, template.reads.contains(action) { return nil }
            title = action.flatMap { template.actions[$0] } ?? template.title
        } else if PromptInjectionPolicy.readsAsShortcutEntry(tool) {
            // Each ready-made Shortcut is a tool of its own, and titles its own calls like
            // `run_shortcut`; this is for one that failed or never said.
            title = shortcutEntryTitle
        } else {
            title = genericTitle(tool: tool)
        }
        return ActivityTitle(title: ActivityEntry.clamp(title, to: ActivityEntry.titleLength),
                             detail: approvalSummary.flatMap(approvedDetail))
    }

    /// The words `run_shortcut` has, for a ready-made Shortcut's tool.
    static let shortcutEntryTitle = "Tried to run a Shortcut"

    static func hasTemplate(for tool: String) -> Bool { templates[tool] != nil }

    /// What a tool with no template gets — an MCP server's tool, a user-authored HTTP tool, a skill
    /// pack. Deliberately plain: it names the tool rather than guessing what it did.
    static func genericTitle(tool: String) -> String {
        let readable = tool.replacingOccurrences(of: "__", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return "Used the \(readable.isEmpty ? "unnamed" : readable) tool"
    }

    /// "You approved: Send a message to Mum" — cut before any quoted body.
    static func approvedDetail(_ summary: String) -> String? {
        var line = summary
        if let quote = line.firstIndex(where: { $0 == "“" || $0 == "\"" }) {
            line = String(line[..<quote])
        }
        line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = line.last, last == ":" || last == "," {
            line.removeLast()
            line = line.trimmingCharacters(in: .whitespaces)
        }
        guard !line.isEmpty else { return nil }
        return ActivityEntry.clamp("You approved: " + line, to: ActivityEntry.detailLength)
    }

    // MARK: - Templates

    static let templates: [String: Template] = [
        // Notes, memory and the assistant's own stores
        "save_note": .init("Tried to save a note"),
        "build_addon": .init("Tried to build an add-on", actions: [
            "improve": "Tried to improve an add-on", "cancel": "Tried to stop building an add-on",
        ], reads: ["status"]),
        "notes_vault": .init("Tried to add a note to your vault", reads: ["query", "recall"]),
        "health_vault": .init("Tried to log a health entry", reads: ["query"]),
        "contextual_note": .init("Tried to change your notes about places", actions: [
            "save": "Tried to save a note about where you are",
            "note": "Tried to save a note about where you are",
            "remember": "Tried to save a note about where you are",
            "delete": "Tried to delete a note about a place",
            "undo": "Tried to bring back a note about a place",
            "restore": "Tried to bring back a note about a place",
        ], reads: ["search", "find", "list", "recent"]),
        "project_note": .init("Tried to save a project note", actions: [
            "clear": "Tried to clear your project notes",
        ], reads: ["list", "show"]),
        "playbook": .init("Tried to change a playbook", actions: [
            "start": "Tried to start a playbook", "finish": "Tried to finish a playbook",
            "create": "Tried to make a new playbook", "add_note": "Tried to add a note to the playbook",
            "add_result": "Tried to record a result in the playbook",
            "skip": "Tried to skip a playbook step",
        ], reads: ["list", "status"]),
        "meeting_summary": .init("Tried to save a meeting summary"),
        "social_context": .init("Tried to change what you've noted about someone", reads: [
            "recall", "about", "who", "list", "people",
        ]),
        "brain": .init("Tried to change your memory", actions: [
            "save_need": "Tried to note something you need to follow up",
            "resolve_need": "Tried to mark a follow-up as done",
            "link": "Tried to link two things in your memory",
            "forget": "Tried to forget something you asked me to",
            "log_encounter": "Tried to note who you met",
        ], reads: [
            "query", "search", "ask", "recall", "remember", "history", "insights", "usage", "recap",
            "person", "dossier", "who", "encounters", "sightings", "needs", "follow_ups", "followups",
            "todos", "status", "stats",
        ]),
        "my_memory": .init("Tried to change what I remember about you", actions: [
            "forget": "Tried to forget something you asked me to",
            "correct": "Tried to correct something I remembered",
        ], reads: ["list", "about"]),
        "agent_diary": .init("Tried to write in my diary", reads: ["read", "search"]),
        "edit_agent_docs": .init("Tried to change my instructions", reads: ["read", "list_personas"]),
        // Plan IW P1. Proposing, revising and declining a goal change nothing stored — the goal is
        // kept only on 'accept' — so they are not actions here.
        "goals": .init("Tried to change a goal", actions: [
            "accept": "Tried to add a goal for you", "step_done": "Tried to mark a goal step done",
            "skip": "Tried to skip a goal step", "complete": "Tried to mark a goal done",
            "pause": "Tried to pause a goal", "resume": "Tried to pick a goal back up",
            "abandon": "Tried to set a goal aside",
        ], reads: ["list", "status", "next", "add", "revise", "decline"]),
        "manage_schedule": .init("Tried to change a scheduled task", actions: [
            "create": "Tried to schedule a task for you", "enable": "Tried to turn on a scheduled task",
            "disable": "Tried to turn off a scheduled task", "delete": "Tried to delete a scheduled task",
        ], reads: ["list"]),
        "document_knowledge": .init("Tried to add a document to your library", actions: [
            "forget": "Tried to remove a document from your library",
        ], reads: ["query", "list"]),
        "voice_skills": .init("Tried to change your voice skills", actions: [
            "save": "Tried to save a voice skill", "learn": "Tried to save a voice skill",
            "teach": "Tried to save a voice skill", "delete": "Tried to delete a voice skill",
            "forget": "Tried to delete a voice skill", "remove": "Tried to delete a voice skill",
            "clear": "Tried to clear your voice skills",
        ], reads: ["list"]),
        "object_memory": .init("Tried to remember where you put something", actions: [
            "forget": "Tried to forget where something was",
            "remove": "Tried to forget where something was",
            "delete": "Tried to forget where something was",
        ], reads: ["find", "where", "locate", "list"]),
        "copy_to_clipboard": .init("Tried to copy something to your clipboard"),
        "new_topic": .init("Tried to start a new topic"),
        "pin_frame": .init("Tried to pin a picture from the camera", actions: [
            "unpin": "Tried to let go of the pinned picture",
            "release": "Tried to let go of the pinned picture",
        ], reads: ["status"]),
        // `ReadingTool` titles every call that returns (`ActivityToolReport`).
        "reading": .init("Tried to record a reading", actions: ["correct_reading": "Tried to correct a reading"]),

        // Time and places
        "calendar": .init("Tried to change your calendar", actions: [
            "create": "Tried to add an event to your calendar",
            "add": "Tried to add an event to your calendar",
            "move": "Tried to move an event on your calendar",
            "reschedule": "Tried to move an event on your calendar",
            "delete": "Tried to delete an event from your calendar",
            "cancel": "Tried to delete an event from your calendar",
            "remove": "Tried to delete an event from your calendar",
            "undo": "Tried to undo your last calendar change",
        ], reads: ["today", "schedule", "next", "upcoming", "week", "this_week", "tomorrow"]),
        "reminder": .init("Tried to set a reminder for you", actions: [
            "complete": "Tried to complete a reminder", "done": "Tried to complete a reminder",
            "finish": "Tried to complete a reminder",
        ], reads: ["list", "show"]),
        "set_alarm": .init("Tried to set an alarm for you", actions: [
            "cancel_all": "Tried to cancel your alarms", "cancel": "Tried to cancel an alarm",
            "remove": "Tried to cancel an alarm", "delete": "Tried to cancel an alarm",
            "clear": "Tried to cancel your alarms",
        ], reads: ["list", "show"]),
        "set_timer": .init("Tried to start a timer for you"),
        "pomodoro": .init("Tried to start a focus session", actions: [
            "start_break": "Tried to start a break", "break": "Tried to start a break",
            "stop": "Tried to end your focus session", "cancel": "Tried to end your focus session",
            "end": "Tried to end your focus session",
        ], reads: ["status", "check"]),
        "tour": .init("Tried to change the stop of your tour", actions: [
            "start": "Tried to start a tour",
        ], reads: ["where", "list"]),
        "save_location": .init("Tried to save a place for you"),
        "geofence": .init("Tried to change your place alerts", actions: [
            "create": "Tried to set a place alert", "delete": "Tried to remove a place alert",
            "clear": "Tried to remove your place alerts",
        ], reads: ["list"]),
        "car_reminder": .init("Tried to set a car reminder", actions: [
            "delete": "Tried to remove a car reminder", "clear": "Tried to remove your car reminders",
        ], reads: ["list"]),
        "keep_asking": .init("Tried to change what I keep asking about", actions: [
            "add": "Tried to set something to keep asking about",
            "done": "Tried to mark something done and stop asking",
            "stop_today": "Tried to stop asking for the day",
            "remove": "Tried to stop asking about something for good",
        ], reads: ["list", "show"]),
        "shifts": .init("Tried to change your shifts", actions: [
            "set": "Tried to set your shifts", "swap": "Tried to swap two days in your shifts",
            "change": "Tried to change a day in your shifts", "clear": "Tried to remove your shifts",
        ], reads: ["next", "next_off", "next_shift", "on_date"]),
        "watch": .init("Tried to change what I'm watching for", actions: [
            "add": "Tried to start watching for something", "pause": "Tried to pause something I was watching for",
            "resume": "Tried to go back to watching for something", "remove": "Tried to stop watching for something",
        ], reads: ["list", "show", "why"]),
        "parking": .init("Tried to save where you parked", actions: [
            "update": "Tried to correct where you parked", "correct": "Tried to correct where you parked",
            "fix": "Tried to correct where you parked",
            "directions": "Tried to start directions back to your car",
            "navigate": "Tried to start directions back to your car",
            "guide": "Tried to start directions back to your car",
            "take_me": "Tried to start directions back to your car",
            "clear": "Tried to clear your parking spot", "forget": "Tried to clear your parking spot",
            "delete": "Tried to clear your parking spot", "found": "Tried to clear your parking spot",
        ], reads: ["where", "history", "list"]),
        // Plan IZ P2.
        "price_watch": .init("Tried to change a price watch", actions: [
            "set": "Tried to start a price watch for you", "stop": "Tried to stop a price watch",
        ], reads: ["list"]),
        "get_directions": .init("Tried to open directions for you"),
        "navigate": .init("Tried to start navigation for you", actions: [
            "stop": "Tried to stop navigation", "cancel": "Tried to stop navigation",
            "end": "Tried to stop navigation",
        ], reads: ["status", "eta", "remaining"]),
        "navigation_assist": .init("Tried to start walking guidance", actions: [
            "stop": "Tried to stop walking guidance",
        ], reads: ["status"]),

        // Messages, calls and reports — these reach another person
        // A message, a call, an app: these only open it. The wearer sends or calls.
        "send_message": .init("Tried to open a message"),
        "send_via": .init("Tried to open a message"),
        "phone_call": .init("Tried to open a call"),
        "asian_messaging": .init("Tried to open an app"),
        "chinese_app": .init("Tried to open an app"),
        "escalate_to_expert": .init("Tried to request an expert", actions: [
            "call": "Tried to open a call to an expert",
            "send": "Tried to prepare a job handover",
            "send_it": "Tried to open a job handover",
            "resolve": "Tried to resolve a request for an expert",
            "cancel": "Tried to cancel a request for an expert",
        ], reads: ["status"]),
        // It only gets one ready: the technician taps Send. `DeliverReportTool` says whether it did.
        "deliver_report": .init("Tried to prepare a report"),
        "medical_export": .init("Tried to export your clinical data", reads: ["status"]),

        // Apps, devices and the home
        "open_app": .init("Tried to open an app"),
        "play_podcast": .init("Tried to open a podcast for you", reads: ["search"]),
        "music_control": .init("Tried to change what's playing", reads: [
            "now_playing", "current", "what_is_playing", "devices", "speakers", "list_devices",
        ]),
        "smart_home": .init("Tried to change something in your home", reads: ["list", "list_scenes"]),
        "home_assistant": .init("Tried to send a command to your home", actions: [
            "run_automation": "Tried to run a home automation",
        ], reads: ["get_state", "list_entities", "list"]),
        "quick_action": .init("Tried to run a quick action", reads: ["list"]),
        "run_shortcut": .init(shortcutEntryTitle),
        "flashlight": .init("Tried to switch the torch"),
        "brightness": .init("Tried to change your screen brightness"),
        "openclaw_skills": .init("Tried to look up your gateway's skills", reads: [
            "list_skills", "skill_info", "gateway_status", "search_skills",
        ]),
        "execute": .init("Gave your gateway a task"),
        "code_agent": .init("Tried to change a coding-agent run", actions: [
            "start": "Tried to start a coding-agent run",
            "cancel": "Tried to cancel a coding-agent run",
            "confirm": "Tried to approve a coding-agent step",
            "deny": "Tried to decline a coding-agent step",
            "answer": "Tried to answer a coding agent's question",
            "retry": "Tried to send a coding agent your answer again",
            "switch_harness": "Tried to switch your coding agent",
        ], reads: ["status", "replay", "repeat", "again"]),

        // Camera, recording and reading
        "capture_photo": .init("Tried to take a photo"),
        "photo_log": .init("Tried to log a photo"),
        "refrigerant_gauges": .init("Tried to read the gauges"),
        "audio_recording": .init("Tried to change an audio recording", actions: [
            "start": "Tried to start recording audio", "stop": "Tried to stop recording audio",
        ], reads: ["status"]),
        "video_recording": .init("Tried to change a video recording", actions: [
            "start": "Tried to start recording video", "stop": "Tried to stop recording video",
        ], reads: ["status"]),
        "record_clip": .init("Tried to record a clip for you", actions: [
            "stop": "Tried to stop the clip",
        ], reads: ["status"]),
        "instant_replay": .init("Tried to keep a replay for you", reads: ["status"]),
        "memory_rewind": .init("Tried to change memory rewind", actions: [
            "start": "Tried to start memory rewind", "stop": "Tried to stop memory rewind",
        ], reads: ["rewind", "status"]),
        "scan_document": .init("Tried to scan a document"),
        "smart_capture": .init("Tried to capture what you're looking at"),
        "send_picture": .init("Tried to send a picture"),
        "remember_scene": .init("Tried to remember a scene"),
        "look_closely": .init("Tried to take a closer look with the camera"),
        "reading_assist": .init("Tried to read what's in front of you"),
        "reading_session": .init("Tried to change your reading session", actions: [
            "start": "Tried to start a reading session", "end": "Tried to finish a reading session",
        ], reads: ["status", "where_was_i"]),
        "identify_medication": .init("Tried to read a medication label"),
        "identify_money": .init("Tried to take a picture of a banknote"),
        "live_translate": .init("Tried to change live translation", actions: [
            "start": "Tried to start live translation", "stop": "Tried to stop live translation",
        ], reads: ["status"]),
        "live_conversation": .init("Tried to start a live conversation"),
        "teleprompter": .init("Tried to change the teleprompter", actions: [
            "start": "Tried to start the teleprompter", "stop": "Tried to stop the teleprompter",
        ], reads: ["list"]),
        "study": .init("Tried to change your study session", reads: ["list"]),
        "safety_assessment": .init("Tried to run a safety check", actions: [
            "export": "Tried to prepare a safety report",
        ], reads: ["last", "score", "history", "ask"]),
        "first_aid": .init("Tried to change first-aid guidance", actions: [
            "start": "Tried to start first-aid guidance", "stop": "Tried to stop first-aid guidance",
            "aed": "Tried to find a defibrillator near you",
        ]),
        "live_coach": .init("Tried to change live coaching", actions: [
            "start": "Tried to start live coaching", "stop": "Tried to stop live coaching",
        ], reads: ["status"]),
        "fitness_coach": .init("Tried to change your workout", actions: [
            "start_workout": "Tried to start a workout", "stop_workout": "Tried to finish your workout",
            "log_exercise": "Tried to log an exercise", "step_goal": "Tried to set your step goal",
        ], reads: ["workout_history", "check_form", "status"]),
        "ring": .init("Tried to use your ring", actions: [
            "heart_rate": "Tried to measure your heart rate with your ring",
            "oxygen": "Tried to measure your blood oxygen with your ring",
            "find": "Tried to light up your ring", "sync": "Tried to sync your ring",
        ], reads: ["battery", "last_sync"]),
        "golf_mode": .init("Tried to change your golf round", actions: [
            "start_round": "Tried to start a golf round", "end_round": "Tried to finish a golf round",
            "track_shot": "Tried to mark a golf shot", "log_score": "Tried to log a golf score",
        ], reads: ["club_recommendation", "round_summary", "strategy"]),

        // Field work: a technician's day
        // Each of these tools titles every call that returns (`ActivityToolReport`), so these are
        // only for a call that failed or never said, and claim nothing.
        "field_session": .init("Tried to update your job session", actions: [
            "start": "Tried to start a job session",
            "set_job_reference": "Tried to change the job number",
            "next_unit": "Tried to move on to the next unit",
            "pause": "Tried to pause your job session",
            "resume": "Tried to resume your job session",
            "end": "Tried to end your job session",
            "escalate": "Tried to escalate the job",
            "export": "Tried to export the job record",
            "add_upcoming_job": "Tried to add an upcoming job",
        ], reads: ["status", "list", "vaults", "recall", "brief_next_job", "brief_more"]),
        "parts_request": .init("Tried to request a part"),
        // `VanStockTool` titles every call that returns (`ActivityToolReport`): what changed, and
        // where the list is kept. These are the ones it could not title. 'top_up' only works out
        // what to bring; the top-up itself is a 'load'.
        "van_stock": .init("Tried to update your stock", actions: [
            "send_to_base": "Tried to prepare your stock list for review",
        ], reads: ["check", "list", "low", "unrecorded", "top_up", "report"]),
        "task": .init("Tried to change a job task"),
        "propose_task": .init("Tried to suggest a task for the job"),
        "evidence": .init("Tried to change what goes in the work record"),
        "team_learning": .init("Tried to change your team notes", actions: [
            "note": "Tried to save a note for your team",
            "amend": "Tried to change a team note",
            "withdraw": "Tried to withdraw a team note",
        ], reads: ["list", "read", "status"]),
        "capture_flow": .init("Tried to change a checklist", actions: [
            "start": "Tried to start a checklist",
            "answer": "Tried to record an answer in a checklist",
            "skip": "Tried to skip a checklist question",
            "back": "Tried to go back a checklist question",
            "finish": "Tried to finish a checklist",
            "cancel": "Tried to cancel a checklist",
        ], reads: ["list", "status"]),
        "procedure_runner": .init("Tried to move through a procedure", actions: [
            "start": "Tried to start a procedure",
            "answer": "Tried to record an answer in a procedure",
            "complete": "Tried to finish a procedure",
        ], reads: ["list", "status", "repeat"]),
        "scan_badge": .init("Tried to scan a badge"),
        "scan_assist": .init("Tried to change a scan", actions: [
            "start": "Tried to start a scan",
            "stop": "Tried to finish a scan",
            "pause": "Tried to pause a scan",
            "resume": "Tried to resume a scan",
        ], reads: ["status"]),
        "manual_capture": .init("Tried to open the camera for a manual", actions: [
            "discard": "Tried to remove a photographed manual",
        ], reads: ["status", "list"]),
        // `ManualFigureTool` and `ShowSourceTool` say whether a page opened; with none, no row.
        "manual_figure": .init("Tried to show a page from a manual"),
        "manual_lookup": .init("Tried to look something up in a manual"),
        "equipment_lookup": .init("Tried to look up equipment"),
        "show_source": .init("Tried to show where an answer came from"),
        "table_lookup": .init("Looked up a value in a manual's table"),
        "rule_chain": .init("Tried to change a rule chain", actions: [
            "start": "Tried to start a rule chain",
            "answer": "Tried to answer a rule chain's question",
            "stop": "Tried to stop a rule chain",
            "keep": "Tried to keep a rule chain",
            "share": "Tried to prepare the kept rule chains",
        ], reads: ["list", "status"]),
        "propose_chain": .init("Tried to propose a rule chain", actions: [
            "change": "Tried to change a step of a proposed rule chain",
            "withdraw": "Tried to withdraw a proposed rule chain",
        ], reads: ["show", "status"]),
    ]
}
