import Foundation

/// Which native tools Apple's on-device model is offered, and in what order (Plan JD P0).
///
/// The model calls tools through the framework's own constrained decoding, so unlike the MLX path
/// it never has to be taught a markup protocol — but it shares a 4,096-token window between
/// instructions, every tool definition and the conversation. So the set is a **priority list cut
/// to a token budget**, not everything the registry has: what a Field Assist job needs comes first
/// when Field Assist is on, then the everyday on-device essentials, then web search, each kept
/// only while its estimated definition still fits.
///
/// Pure. The registry has already removed disabled and HIPAA-excluded tools from `registered`;
/// this only chooses among what is left.
enum AppleOnDeviceToolSet {

    /// The Field Assist tools a job is run from by voice, in priority order. `field_session` leads
    /// because "open a new job" is the first thing a technician says, and it is the one tool the
    /// Field Assist screen's own prompts depend on.
    ///
    /// `manual_lookup` is not offered: one lookup returns about three thousand characters, which
    /// this window cannot hold beside its instructions and tools. A job turn goes to another model
    /// when one is configured (`OnDeviceJobRoutePolicy`); when none is, the instructions say that
    /// manual answers need a cloud model (`AppleOnDeviceInstructions`).
    ///
    /// `table_lookup` is (Plan JJ P1, decision 7): one cell with its headers, notes and page is a
    /// few hundred characters, which the window holds.
    ///
    /// `manual_figure` is not offered either: a page, figure or table asked for by number
    /// is opened in code before the model runs (`ApplePageRoute`), and any other manual question
    /// is answered with the app's own line (`AppleManualAsk`).
    ///
    /// **Nothing that saves to the job is offered** (owner decision, 2026-12-02): on four phone runs
    /// this model saved wrong values in every one. Readings, photos, parts and stock are saved by a
    /// downloaded or cloud model. `field_session` stays to start, pause, resume and end a job; its
    /// other changes are refused (`AppleRecordCall.admit`, `readOnly`).
    static let fieldAssistPriority: [String] = ["field_session", "deliver_report", "table_lookup"]

    /// Whether this model saves nothing to the job (owner decision, 2026-12-02).
    static let jobRecordIsReadOnly = true

    /// The everyday tools after the field set: the local MLX path's safe set, which each resolve
    /// their own inputs (`where_am_i`, `get_weather` read the location service directly), so the
    /// model is never asked to supply what it does not have.
    static let everydayPriority: [String] = [
        "get_datetime", "get_weather", "where_am_i", "calendar", "reminder", "set_timer",
        "set_alarm", "calculate", "flashlight", "brightness", "music_control", "step_count",
        "health_summary", "device_info", "activity",
        "remember_scene", "memory_search",
        // Last of these: asked for least, and moved up when the turn's words ask for one.
        "size_check", "keep_asking",
    ]

    /// Last, because it needs the network and its answer is the longest: a real search call,
    /// which the uncertainty re-ask (Plan BI) only ever approximated on this backend.
    static let networkPriority: [String] = ["web_search"]

    /// The most of the 4,096-token window tool definitions may take, by Apple's own count, and how
    /// much of that is kept free for the next tools (owner decision, 2026-12-31).
    static let limitTokens = 2_100
    static let reserveTokens = 250

    /// What the definitions themselves may add up to (`AppleToolSize.tokens`): the limit, less the
    /// reserve and the part paid once for having tools at all. All the everyday tools fit in it.
    static let definitionBudgetTokens = limitTokens - reserveTokens - AppleToolSize.sharedTokens

    struct Candidate: Equatable {
        let name: String
        let estimatedTokens: Int
    }

    /// The priority order for a turn: the tools the turn's own words point at (`hinted`,
    /// `AppleEverydayAction.hintedTools`), then the Field Assist tools when the feature is on
    /// (whether or not a job is open — opening one is the point), then the everyday set, then the
    /// network set. Only names in `registered` survive. An offline-handoff turn drops what needs
    /// the network.
    ///
    /// The hinted tools lead because the budget cuts from the end, which it does with Field Assist
    /// on or manuals loaded. When it did so everywhere, on an iOS 27.3 phone run, `web_search`, last,
    /// was never offered, and every news, price and opening-hours question was answered "I can't
    /// access that".
    static func priorityNames(registered: [String], fieldAssistActive: Bool,
                              offlineHandoff: Bool, libraryHasManuals: Bool = false,
                              hinted: [String] = []) -> [String] {
        let available = Set(registered)
        var ordered: [String] = []
        if fieldAssistActive { ordered += fieldAssistPriority }
        // `libraryHasManuals` is only true while My Manuals answers (`ManualAuthority`): never in a
        // job, and with Field Assist on only when no job is open.
        if libraryHasManuals { ordered += ["table_lookup", "manual_figure", "show_source"].filter { !ordered.contains($0) } }
        ordered += everydayPriority
        ordered += networkPriority
        // Only a tool this path offers anyway is moved up, never one it leaves out on purpose.
        let lead = hinted.filter(ordered.contains)
        ordered = lead + ordered.filter { !lead.contains($0) }
        let present = ordered.filter(available.contains)
        return offlineHandoff ? OfflineToolPolicy.offlineNames(present) : present
    }

    /// `candidates` in their given order, kept while the running total stays within `budget`. A
    /// candidate that does not fit is skipped, not the rest: a later, smaller tool may still fit.
    static func fit(_ candidates: [Candidate], budget: Int = definitionBudgetTokens) -> [Candidate] {
        var used = 0
        var kept: [Candidate] = []
        for candidate in candidates where used + candidate.estimatedTokens <= budget {
            used += candidate.estimatedTokens
            kept.append(candidate)
        }
        return kept
    }
}
