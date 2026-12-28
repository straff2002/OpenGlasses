import Foundation

/// A branching, step-by-step field-service procedure loaded from a vault's `procedures/*.json`.
///
/// Procedures ground the technician through a diagnostic or task flow. Each step presents an
/// instruction and (optionally) a set of branches the AI can take based on the technician's
/// reported observation. The `ProcedureRunner` enforces the step graph; the AI evaluates which
/// branch condition matches and advances via the `procedure_runner` tool.
struct Procedure: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let version: String
    /// Vault this procedure belongs to (e.g. "refrigeration"). Informational.
    let vault: String?
    let description: String?
    /// Safety reminders injected when the procedure starts.
    let safetyNotes: [String]
    /// Id of the first step. Falls back to the first entry in `steps` when nil.
    let entryStep: String?
    let steps: [Step]
    /// Plan MN §4: `"without_assistant"` asks for the procedure to run rule-only every time, on the
    /// phone with no model, for checks a site never wants an assistant to route. Kept as written,
    /// so a value this build does not know is the validator's issue rather than a decoding failure
    /// that would drop the procedure. Optional; absent is left out when encoding.
    let runs: String?
    /// Plan NT P2: the question a practice run ends with. A run on a job never asks it. Optional;
    /// absent is left out when encoding.
    let knowledgeCheck: KnowledgeCheck?
    /// Set only on an expert's coaching steps walked on a job (Plan KM P3): who wrote them, so
    /// the runner and the tool put them in front of the model **as written** and credited.
    /// **Never read from a file** — it is not one of the coding keys — so a vault's procedure can't
    /// claim to be someone's coaching, and a coaching procedure is never written anywhere.
    private(set) var coaching: Coaching? = nil

    /// Who an expert's coaching walkthrough is credited to (Plan KM P3).
    struct Coaching: Equatable {
        let coachingId: String
        /// "Sam Okafor (staff expert)".
        let credit: String
    }

    enum CodingKeys: String, CodingKey {
        case id, title, version, vault, description, steps, runs
        case safetyNotes = "safety_notes"
        case entryStep = "entry_step"
        case knowledgeCheck = "knowledge_check"
    }

    init(
        id: String,
        title: String,
        version: String,
        vault: String? = nil,
        description: String? = nil,
        safetyNotes: [String] = [],
        entryStep: String? = nil,
        steps: [Step],
        runs: String? = nil,
        knowledgeCheck: KnowledgeCheck? = nil,
        coaching: Coaching? = nil
    ) {
        self.id = id
        self.title = title
        self.version = version
        self.vault = vault
        self.description = description
        self.safetyNotes = safetyNotes
        self.entryStep = entryStep
        self.steps = steps
        self.runs = runs
        self.knowledgeCheck = knowledgeCheck
        self.coaching = coaching
    }

    /// The one value `runs` takes (Plan MN §4).
    static let runsWithoutAssistantValue = "without_assistant"

    /// Whether the procedure asks to run with no assistant, every time.
    var runsWithoutAssistant: Bool { runs == Self.runsWithoutAssistantValue }

    /// A single step in the procedure graph.
    struct Step: Codable, Equatable, Identifiable {
        let id: String
        let title: String
        /// The instruction spoken to the technician.
        let instruction: String
        /// What the technician is expected to report back (drives branch evaluation).
        let expectedInput: String?
        /// Step-specific safety reminder, surfaced before the instruction.
        let safetyNote: String?
        /// Optional hint linking this step to `DomainCalcTool`. Advisory — not auto-executed.
        let calcRef: CalcRef?
        /// Vault source files backing this step's instruction.
        let citations: [String]
        /// Branches the AI may take based on the technician's observation.
        let branches: [Branch]
        /// Step reached by a bare `next` (no choice). Nil when `terminal`.
        let defaultNext: String?
        /// When true, reaching this step completes the procedure.
        let terminal: Bool
        /// Outcome recorded when a terminal step is reached.
        let outcome: String?
        /// A terminal step whose outcome only stands once the technician confirms a check — "run a
        /// full heat cycle … only after the retest passes" (Plan GB P3). Optional in the schema;
        /// absent means false, and is left out when encoding.
        let requiresConfirmation: Bool?
        /// Plan LC §6: a short clip showing the step, as an HTTPS MP4 the Display fetches itself
        /// (at most 400 px a side and 70,000 px in all, Meta's `VideoPlayer` limits). Optional in the
        /// schema; absent is no clip, and is left out when encoding. The lens offers **Watch** only
        /// for a URL `HUDVideo.playable` accepts.
        let videoURL: String?
        /// Plan MN §1: the step's typed answer — a number, a choice, yes or no, text, photos or a
        /// code. Optional in the schema; absent is a step that behaves exactly as before, and it is
        /// left out when encoding.
        let answer: StepAnswer?
        /// Plan JI §7a (talk-through): words the procedure's author wants caught when the
        /// technician says them while talking a job through ("vent to atmosphere"). A match shows
        /// and speaks this step's `safetyNote` at once. Matched as whole words, case ignored; only
        /// these author-written phrases ever trigger it. Optional in the schema; absent is none, and
        /// it is left out when encoding.
        let cautionPhrases: [String]?

        /// Whether completing here needs the technician's confirmation.
        var needsConfirmation: Bool { terminal && requiresConfirmation == true }

        /// Who chooses the way on from this step (Plan MN §2, decision 2).
        enum RouteDecider: Equatable {
            /// No branches: `default_next`, or the end.
            case linear
            /// Every branch has a `when` rule: the app decides from the answers.
            case rules
            /// Branches the person or the assistant chooses from their `condition` words. A step
            /// that mixes rules and words (an issue at import) is treated as this, never guessed.
            case words
        }

        var routeDecider: RouteDecider {
            if branches.isEmpty { return .linear }
            return branches.allSatisfy { $0.when != nil } ? .rules : .words
        }

        /// Whether the app decides this step's route from the answers.
        var isAppDecided: Bool { routeDecider == .rules }

        enum CodingKeys: String, CodingKey {
            case id, title, instruction, branches, terminal, outcome, citations
            case requiresConfirmation = "requires_confirmation"
            case expectedInput = "expected_input"
            case safetyNote = "safety_note"
            case calcRef = "calc_ref"
            case defaultNext = "default_next"
            case videoURL = "video_url"
            case answer
            case cautionPhrases = "caution_phrases"
        }

        init(
            id: String,
            title: String,
            instruction: String,
            expectedInput: String? = nil,
            safetyNote: String? = nil,
            calcRef: CalcRef? = nil,
            citations: [String] = [],
            branches: [Branch] = [],
            defaultNext: String? = nil,
            terminal: Bool = false,
            outcome: String? = nil,
            requiresConfirmation: Bool? = nil,
            videoURL: String? = nil,
            answer: StepAnswer? = nil,
            cautionPhrases: [String]? = nil
        ) {
            self.id = id
            self.title = title
            self.instruction = instruction
            self.expectedInput = expectedInput
            self.safetyNote = safetyNote
            self.calcRef = calcRef
            self.citations = citations
            self.branches = branches
            self.defaultNext = defaultNext
            self.terminal = terminal
            self.outcome = outcome
            self.requiresConfirmation = requiresConfirmation
            self.videoURL = videoURL
            self.answer = answer
            self.cautionPhrases = cautionPhrases
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            title = try c.decode(String.self, forKey: .title)
            instruction = try c.decode(String.self, forKey: .instruction)
            expectedInput = try c.decodeIfPresent(String.self, forKey: .expectedInput)
            safetyNote = try c.decodeIfPresent(String.self, forKey: .safetyNote)
            calcRef = try c.decodeIfPresent(CalcRef.self, forKey: .calcRef)
            citations = try c.decodeIfPresent([String].self, forKey: .citations) ?? []
            branches = try c.decodeIfPresent([Branch].self, forKey: .branches) ?? []
            defaultNext = try c.decodeIfPresent(String.self, forKey: .defaultNext)
            terminal = try c.decodeIfPresent(Bool.self, forKey: .terminal) ?? false
            outcome = try c.decodeIfPresent(String.self, forKey: .outcome)
            requiresConfirmation = try c.decodeIfPresent(Bool.self, forKey: .requiresConfirmation)
            videoURL = try c.decodeIfPresent(String.self, forKey: .videoURL)
            answer = try c.decodeIfPresent(StepAnswer.self, forKey: .answer)
            cautionPhrases = try c.decodeIfPresent([String].self, forKey: .cautionPhrases)
        }
    }

    /// A conditional transition out of a step.
    struct Branch: Codable, Equatable, Identifiable {
        /// Stable, short identifier the AI passes as `choice` (e.g. "low", "calling").
        let id: String
        /// Human-readable condition the AI matches against the technician's observation.
        let condition: String
        /// Target step id.
        let next: String
        /// Plan MN §2: the rule that takes this branch, read from the step's answers. Optional in
        /// the schema; absent is a branch the person or the assistant chooses from `condition`,
        /// and it is left out when encoding. `condition` stays required: it is what an older
        /// build's model reads, what a button prints, and the rule in words.
        let when: BranchRule?

        init(id: String, condition: String, next: String, when: BranchRule? = nil) {
            self.id = id
            self.condition = condition
            self.next = next
            self.when = when
        }
    }

    /// Optional link from a step to a `DomainCalcTool` operation.
    struct CalcRef: Codable, Equatable {
        let tool: String
        let op: String
        let hint: String?
    }

    // MARK: - Lookups

    /// The first step to run.
    var entry: Step? {
        if let entryStep, let step = step(id: entryStep) { return step }
        return steps.first
    }

    func step(id: String) -> Step? {
        steps.first { $0.id == id }
    }
}
