import Foundation

// MARK: - Plan BQ P1 — Siri action catalog (pure core)
//
// Merges the three candidate sources — curated built-ins, harvested user-authored
// capabilities, and hand-made user actions — applies enablement + compliance gating, and
// resolves entity ids back to bindings. No AppIntents, no singletons: the intent layer and
// the Settings UI both build a catalog from injected inputs, so all policy is headless-
// testable.

/// A curated built-in Siri action. The `id` triples as the Settings toggle key, the
/// static-intent runtime-guard key (`IntentSupport.requireEnabled`), and the dispatch key in
/// `BuiltinActionRunner`.
struct BuiltinSiriAction: Identifiable, Equatable {
    let id: String
    /// The English name; it also puts the name in the string catalog.
    let name: LocalizedStringResource
    let synonyms: [String]

    /// The name to show, and what Siri matches, in the app's language.
    var displayName: String { String(localized: name) }

    /// Curation rule (plan BQ): only actions Siri/system apps can't already do — glasses
    /// hardware, or OpenGlasses' own data.
    private static let candidates: [BuiltinSiriAction] = [
        .init(id: "take_photo", name: "Take and Describe Photo",
              synonyms: ["describe photo", "what do you see"]),
        .init(id: "capture_photo", name: "Capture Photo",
              synonyms: ["snap a photo", "silent photo"]),
        .init(id: "record_video", name: "Record Video",
              synonyms: ["start recording", "stop recording"]),
        .init(id: "describe_scene", name: "Describe Scene",
              synonyms: ["describe what you see"]),
        .init(id: "read_text", name: "Read Text",
              synonyms: ["read this", "read aloud"]),
        .init(id: "translate_text", name: "Translate Text",
              synonyms: ["translate this"]),
        .init(id: "analyze_food", name: "Analyze Food",
              synonyms: ["is this healthy", "food check"]),
        .init(id: "identify_object", name: "Identify Object",
              synonyms: ["what is this"]),
        .init(id: "describe_environment", name: "Describe Environment",
              synonyms: ["what's around me", "surroundings"]),
        .init(id: "connect_glasses", name: "Connect Glasses",
              synonyms: ["connect"]),
        .init(id: "disconnect_glasses", name: "Disconnect Glasses",
              synonyms: ["disconnect"]),
        .init(id: "toggle_glasses", name: "Toggle Glasses Connection",
              synonyms: []),
        .init(id: "listening_on", name: "Start Listening",
              synonyms: ["wake word on"]),
        .init(id: "listening_off", name: "Stop Listening",
              synonyms: ["wake word off"]),
        .init(id: "assistant_sleep", name: "Go to Sleep",
              synonyms: ["sleep"]),
        .init(id: "assistant_wake", name: "Wake Up",
              synonyms: ["wake"]),
        .init(id: "gemini_live_toggle", name: "Toggle Live Session",
              synonyms: ["live mode"]),
        .init(id: "live_mode_standard", name: "Live Standard Mode",
              synonyms: []),
        .init(id: "live_mode_museum", name: "Museum Guide Mode",
              synonyms: ["museum mode", "docent"]),
        .init(id: "live_mode_accessibility", name: "Blind Assistant Mode",
              synonyms: ["accessibility mode"]),
        .init(id: "live_mode_reading", name: "Reading Assistant Mode",
              synonyms: []),
        .init(id: "live_mode_translator", name: "Live Translator Mode",
              synonyms: ["translator mode"]),
        .init(id: "live_mode_tutor", name: "Language Tutor Mode",
              synonyms: []),
        .init(id: "memory_rewind", name: "Memory Rewind",
              synonyms: ["what did I miss", "what did they just say"]),
        .init(id: "daily_briefing", name: "Daily Briefing",
              synonyms: ["brief me", "morning briefing"]),
        .init(id: "teleprompter_start", name: "Start Teleprompter",
              synonyms: []),
        .init(id: "teleprompter_stop", name: "Stop Teleprompter",
              synonyms: []),
        .init(id: "meeting_summary", name: "Meeting Summary",
              synonyms: ["summarize the meeting", "summarize this conversation"]),
        .init(id: "save_location", name: "Save This Location",
              synonyms: ["remember this spot"]),
        // Needs the wearer's words, so `RunGlassesActionIntent` runs it, not `BuiltinActionRunner`.
        .init(id: "remember_fact", name: "Remember Something",
              synonyms: ["remember a fact", "save a fact"]),
        .init(id: "broadcast_toggle", name: "Toggle Broadcast",
              synonyms: ["start broadcasting", "stop broadcasting", "go live"]),
    ]

    static let glassesOnlyIDs: Set<String> = ["capture_photo", "record_video", "connect_glasses", "disconnect_glasses", "toggle_glasses", "teleprompter_start", "teleprompter_stop"]

    static var all: [BuiltinSiriAction] {
        #if AVENKIN_PHONE_ONLY
        return candidates.filter { !glassesOnlyIDs.contains($0.id) }
        #else
        return candidates
        #endif
    }

    static func action(id: String) -> BuiltinSiriAction? {
        all.first { $0.id == id }
    }
}

/// A user-authored capability discovered by `CapabilityHarvester` and offered as a
/// toggleable Siri-action candidate.
struct HarvestedCapability: Identifiable, Equatable {
    let kind: SiriCapabilityKind
    let capabilityId: String
    let title: String
    /// The stored name, for something shipped whose `title` is translated. It still works by voice.
    var storedName: String? = nil

    /// Stable key, also used in `SiriExposureConfig.enabledCapabilityIds`.
    var id: String { SiriExposureConfig.capabilityKey(kind: kind, id: capabilityId) }
}

/// Discovers user-authored capabilities from injected library snapshots. Pure — the live
/// provider passes real library contents; tests pass fixtures.
enum CapabilityHarvester {
    static func harvest(
        flows: [(id: String, title: String)] = [],
        procedures: [(id: String, title: String)] = [],
        playbooks: [(id: String, name: String)] = [],
        storedPlaybookNames: [String: String] = [:],
        customTools: [CustomToolDefinition] = [],
        gridEntries: [HomeGridEntry] = []
    ) -> [HarvestedCapability] {
        var out: [HarvestedCapability] = []
        out += flows.map { .init(kind: .captureFlow, capabilityId: $0.id, title: $0.title) }
        out += procedures.map { .init(kind: .procedure, capabilityId: $0.id, title: $0.title) }
        out += playbooks.map {
            .init(kind: .playbook, capabilityId: $0.id, title: $0.name, storedName: storedPlaybookNames[$0.id])
        }
        out += customTools.map { .init(kind: .customTool, capabilityId: $0.name, title: $0.name) }
        // The grid's tiles, by the id the grid itself uses. A tile's label is the name the wearer
        // already reads on it, so the spoken name and the drawn one cannot drift apart.
        out += gridEntries.map {
            .init(kind: .gridAction, capabilityId: $0.id, title: $0.label, storedName: $0.storedLabel)
        }
        // Each capability once. Custom tools are keyed by name (the name is what runs), and two
        // can share one; a grid tile id can repeat across built-ins and quick actions. These are
        // rows in the Siri & Shortcuts `List`, keyed by id — a repeated id asserts there.
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }
    }
}

/// Why one App Shortcut covers an unbounded catalog.
///
/// iOS exports at most ten `AppShortcut`s per app, and they are compiled in — a shortcut per
/// exposed action would have run out at the eleventh and cannot be added at runtime anyway. The
/// parameterized `RunGlassesActionIntent` takes exactly one of those ten slots and resolves its
/// `SiriActionEntity` against runtime data, so harvesting the grid, the speed dial, or anything
/// else costs nothing at the cap. Both numbers live here so a test can hold them together.
enum SiriShortcutBudget {
    /// iOS's ceiling on statically-declared App Shortcuts.
    static let systemCap = 10
    /// Slots the parameterized catalog occupies, whatever the catalog holds.
    static let slotsUsedByCatalog = 1
}

/// The merged, gated catalog the entity query and Settings UI both consume.
struct SiriActionCatalog {
    enum Source: Equatable { case builtin, harvested, user }

    struct Entry: Identifiable, Equatable {
        /// Namespaced: "builtin:<id>" / "capability:<kind>:<id>" / "user:<uuid>".
        let id: String
        let displayName: String
        let synonyms: [String]
        let binding: SiriActionBinding
        let source: Source
        let isEnabled: Bool
    }

    let entries: [Entry]

    /// - Parameters:
    ///   - blockedToolNames: tool names compliance currently forbids (pass
    ///     `Config.hipaaDisabledTools` when `Config.hipaaMode`, else empty). Entries whose
    ///     binding resolves to a blocked tool are dropped entirely, not just disabled.
    ///   - agentModeEnabled: custom-tool bindings (Shortcuts / URL-scheme egress) are
    ///     catalog-eligible only when Agent Mode is on.
    init(
        config: SiriExposureConfig,
        harvested: [HarvestedCapability] = [],
        agentModeEnabled: Bool = false,
        blockedToolNames: Set<String> = []
    ) {
        var out: [Entry] = []

        for builtin in BuiltinSiriAction.all {
            out.append(Entry(
                id: "builtin:\(builtin.id)",
                displayName: builtin.displayName,
                // The English name still works when the app is in another language.
                synonyms: builtin.displayName == builtin.name.key
                    ? builtin.synonyms : builtin.synonyms + [builtin.name.key],
                binding: .builtin(id: builtin.id),
                source: .builtin,
                isEnabled: !config.disabledBuiltinActions.contains(builtin.id)
            ))
        }

        for capability in harvested {
            let binding = SiriActionBinding.capability(kind: capability.kind, id: capability.capabilityId)
            guard Self.isEligible(binding, agentModeEnabled: agentModeEnabled, blockedToolNames: blockedToolNames) else { continue }
            out.append(Entry(
                id: "capability:\(capability.id)",
                displayName: capability.title,
                // As with the built-ins: the English name still works.
                synonyms: [capability.storedName].compactMap { $0 }.filter { $0 != capability.title },
                binding: binding,
                source: .harvested,
                isEnabled: config.enabledCapabilityIds.contains(capability.id)
            ))
        }

        for action in config.userActions {
            guard Self.isEligible(action.binding, agentModeEnabled: agentModeEnabled, blockedToolNames: blockedToolNames) else { continue }
            out.append(Entry(
                id: "user:\(action.id)",
                displayName: action.displayName,
                synonyms: action.synonyms,
                binding: action.binding,
                source: .user,
                isEnabled: action.isEnabled
            ))
        }

        self.entries = out
    }

    var enabledEntries: [Entry] { entries.filter(\.isEnabled) }

    func entry(id: String) -> Entry? { entries.first { $0.id == id } }

    /// Enabled entries whose name or a synonym contains the spoken/typed string
    /// (case-insensitive) — backs `EntityStringQuery.entities(matching:)`.
    func entries(matching string: String) -> [Entry] {
        let target = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return [] }
        return enabledEntries.filter { entry in
            entry.displayName.lowercased().contains(target)
                || entry.synonyms.contains { $0.lowercased().contains(target) }
        }
    }

    private static func isEligible(
        _ binding: SiriActionBinding,
        agentModeEnabled: Bool,
        blockedToolNames: Set<String>
    ) -> Bool {
        if case .capability(kind: .customTool, id: _) = binding, !agentModeEnabled { return false }
        guard let tool = binding.toolName else { return true }
        if blockedToolNames.contains(tool) { return false }
        // A bound tool runs straight off the registry, with no router and so no confirmation
        // gate. Compliance blocking (above) and the composition floor are separate screens: an
        // action can be forbidden by either.
        if ComposedToolPolicy.isRestrictedTarget(tool) { return false }
        return true
    }

    // MARK: Validation (user-created actions)

    enum ValidationIssue: Equatable {
        case emptyName
        case duplicateName(String)
        case emptyPrompt
        case unknownTool(String)
        case invalidArgsJSON
        case toolBlockedByCompliance(String)
        case toolNeedsDirectConfirmation(String)
        case agentModeRequired
    }

    /// Validate a new/edited user action against the current catalog.
    /// - Parameter availableToolNames: pass the registry's tool names to catch typos in
    ///   `.tool` bindings; nil skips existence checking (e.g. before registry is up).
    static func validate(
        _ definition: SiriActionDefinition,
        existing: [Entry],
        availableToolNames: Set<String>?,
        agentModeEnabled: Bool,
        blockedToolNames: Set<String>
    ) -> ValidationIssue? {
        let name = definition.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .emptyName }
        let collision = existing.first {
            $0.displayName.lowercased() == name.lowercased() && $0.id != "user:\(definition.id)"
        }
        if let collision { return .duplicateName(collision.displayName) }

        switch definition.binding {
        case .builtin:
            break
        case .prompt(let text):
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .emptyPrompt }
        case .tool(let toolName, let argsJSON):
            if blockedToolNames.contains(toolName) { return .toolBlockedByCompliance(toolName) }
            if ComposedToolPolicy.isRestrictedTarget(toolName) {
                return .toolNeedsDirectConfirmation(toolName)
            }
            if let availableToolNames, !availableToolNames.contains(toolName) {
                return .unknownTool(toolName)
            }
            if !argsJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let data = argsJSON.data(using: .utf8),
                      (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] != nil else {
                    return .invalidArgsJSON
                }
            }
        case .capability(let kind, let id):
            if kind == .customTool {
                if !agentModeEnabled { return .agentModeRequired }
                if blockedToolNames.contains(id) { return .toolBlockedByCompliance(id) }
            } else if let tool = definition.binding.toolName, blockedToolNames.contains(tool) {
                return .toolBlockedByCompliance(tool)
            }
            if let tool = definition.binding.toolName, ComposedToolPolicy.isRestrictedTarget(tool) {
                return .toolNeedsDirectConfirmation(tool)
            }
        }
        return nil
    }
}
