import Foundation

/// The camera tools an OpenAI-shape live session declares beside the job tools.
///
/// That session's instructions and tools share one small budget (OpenAI's developer notes give
/// 16,384 tokens), so it cannot be handed the whole registry the way Gemini Live is. It is handed the job tools and these, and these only
/// while the session takes the camera.
///
/// A tool belongs here when all of this is true of its `execute`:
/// - Gemini Live already declares it.
/// - It works from the camera and its arguments alone, with nothing of Direct mode's behind it.
/// - It answers with text, or puts a picture into the live model's own view. A tool that hands back
///   a photo marker (`identify_money`, `capture_photo`) is shown to a live model as a picture too
///   (`ToolCallRouter.liveResult`), but none is declared here: `look_closely` already answers what
///   they answer, and each declaration is paid for out of the budget above.
/// - It speaks nothing itself and leaves nothing running (`navigation_assist`, narration).
/// - Taking the picture is all it does (`scan_document` takes and keeps a new photo on every call,
///   and answers the same "read this" these already answer).
enum LiveSightTools {
    static let names: Set<String> = [
        "look_closely",     // one sharp still, put into the live model's view
        "reading_assist",   // text read on the phone; registered with the accessibility tools
        "identify_color",   // a colour worked out on the phone; registered with them too
    ]
}

/// What an OpenAI-shape live session declares, and what its prompt says about it.
///
/// Both come from ``declarations(registry:takesCamera:suspended:)``, so the prompt cannot name a
/// tool the session was not given.
enum OpenAIShapeLiveTools {

    /// The names asked for, before the registry's own filters.
    static func requestedNames(takesCamera: Bool) -> Set<String> {
        takesCamera ? LiveJobContract.jobToolNames.union(LiveSightTools.names) : LiveJobContract.jobToolNames
    }

    /// The declarations: the names asked for that the phone would run now. The registry leaves out
    /// a tool that is switched off, refused in medical mode, sealed by a vault-only job or outside
    /// the job's own list; a tool whose AI feature is off is left out here, because the router
    /// refuses it by name.
    @MainActor
    static func declarations(registry: NativeToolRegistry?, takesCamera: Bool,
                             suspended: Set<String> = []) -> [[String: Any]] {
        guard let registry else { return [] }
        let names = requestedNames(takesCamera: takesCamera).subtracting(suspended)
            .filter { !AIFeatureGate.isToolDisabled($0) }
        let declared = ToolDeclarations.declarations(registry: registry, names: names)
        let declaredNames = Set(declared.compactMap { $0["name"] as? String })
        let undeclared = Set(registry.allTools.map(\.name)).union(FieldToolProfile.names)
            .subtracting(declaredNames)
        return declared.map { declaration in
            var worded = declaration
            worded["description"] = description(declaration["description"] as? String ?? "",
                                                without: undeclared)
            return worded
        }
    }

    /// A tool's description with the sentences that send the model to a tool this session lacks
    /// taken out. Only names with an underscore are looked for: the others ("task", "reading") are
    /// ordinary words too.
    static func description(_ text: String, without undeclared: Set<String>) -> String {
        let names = undeclared.filter { $0.contains("_") }
        let sentences = text.components(separatedBy: ". ")
        let kept = sentences.filter { sentence in
            let words = sentence.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init)
            return names.isDisjoint(with: words)
        }
        guard kept.count != sentences.count else { return text }
        let joined = kept.joined(separator: ". ")
        return joined.isEmpty || joined.hasSuffix(".") ? joined : joined + "."
    }

    /// The prompt's TOOLS section for those declarations, or nothing when there are none: ending
    /// the session is described by `LiveAddressingInstruction`.
    static func promptSection(for declarations: [[String: Any]]) -> String {
        let tools = declarations.compactMap { declaration -> (name: String, description: String)? in
            guard let name = declaration["name"] as? String else { return nil }
            return (name: name, description: declaration["description"] as? String ?? "")
        }
        guard !tools.isEmpty else { return "" }
        let names = tools.map(\.name)
        var section = """


        TOOLS:
        You have access to tools. Use the appropriate tool when the user's request matches its capability.
        Built-in tools: \(names.joined(separator: ", ")).
        """
        section += "\n\n" + SystemPromptBuilder.toolLines(tools)
        let routingRules = SystemPromptBuilder.routingRules(toolNames: names)
        if !routingRules.isEmpty {
            section += "\n\nMANDATORY ROUTING:\n" + routingRules
        }
        section += """


        TOOL USAGE RULES:
        1. ALWAYS speak a brief verbal acknowledgment BEFORE calling any tool (e.g. "Let me check that", \
        "One moment", "Looking that up"). This prevents awkward silence while the tool runs.
        2. After getting a result, call another of these tools if you need it.
        3. If a tool takes a long time, you may hear "still working" updates — do not repeat them, just wait for the result.
        """
        return section
    }
}
