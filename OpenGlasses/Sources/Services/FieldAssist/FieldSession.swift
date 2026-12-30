import Foundation
import CoreLocation

/// A long-lived field-service session — represents one technician visit to one asset.
/// Sessions persist across app launches and emit a structured audit log on completion.
struct FieldSession: Codable, Identifiable, Equatable {
    /// Immutable report attribution, captured when this visit begins.
    var reportedBy: ReportIdentity? = nil
    let id: String
    let vaultId: String
    /// The job's name or the equipment it is on, given at the start or renamed while it is open
    /// (`FieldSessionService.setJobName`, Plan KD P0).
    var assetId: String?
    let mode: Mode
    let startedAt: Date
    var endedAt: Date?
    var pausedAt: Date?
    var resumedAt: Date?
    var outcome: Outcome
    /// Security closure, kept so a crash between closing and enqueueing can repair the handover.
    var accessClosureReason: String?
    /// When the security closure's record was queued for handover. Set once the queue holds it,
    /// so the repair on every launch and foreground stops there: a delivered record leaves the
    /// queue, and without this it was queued again as a new revision each time.
    var handoverQueuedAt: Date?
    var startLocation: GeoPoint?
    var endLocation: GeoPoint?
    var escalations: [Escalation]
    var billableSeconds: TimeInterval
    /// Billing presentation captured when the job starts, so later settings changes do not rewrite
    /// an existing work record.
    var billingBasis: FieldAssistBillingBasis = .minutes
    var minutesPerBillingUnit: Int = 15
    /// The machine the session is working on, once it has been recognised (Plan EL). Optional and
    /// synthesized-key, so a session written before this existed decodes with it nil.
    var equipment: EquipmentIdentity?

    /// The job this visit belongs to, as the work order names it. Spoken at the start, or carried
    /// in by an organisation profile.
    var jobReference: String?
    /// The saved conversation this job owns (Plan FO P1). Everything said on the job lives in one
    /// thread, reviewable later under the job number, rather than one thread per wake-word turn.
    /// Nil until the job has a thread to bind — creation is lazy, see `JobThreadPolicy`.
    var conversationThreadId: String?
    /// True once the technician answered "start a separate chat" to the question raised when they
    /// tried to leave the job's thread. The id above is kept so the job can still be reviewed;
    /// turns simply stop resolving to it.
    var conversationThreadDetached: Bool = false
    /// Where the job number stands. Persisted, because "still owed" must survive a restart.
    var jobIntake: JobIntakeState = .needsReference
    /// A change-of-unit question that has been put and not yet answered. Persisted for the same
    /// reason: a question the app forgot it asked is worse than one it never asked.
    var pendingUnitChange: PendingUnitChange?
    /// Every unit this job has covered, in the order they were first seen. `equipment` holds only
    /// the current one; a job may legitimately span several.
    var visitedUnits: [VisitedUnit] = []
    /// What was recommended and what was decided about it, in the order it happened.
    var tasks: [Task] = []
    /// What base is being asked for. A request may stand without a task.
    var partsRequests: [PartsRequest] = []
    /// Model, serial, board part number, firmware, refrigerant — each with where it came from.
    var identityFields: [DeviceIdentityField] = []
    /// Readings, photos, opened citations and verified pages recorded while no task was active.
    var jobEvidence: Evidence = Evidence()
    /// The job's evidence files, described (Plan FO P2a). `Evidence.photos` records *that* a photo
    /// exists; this records when, by which route, against which task, and whether the face blur was
    /// on when the bytes were written — the facts the review at close is made of.
    var media: [JobMediaItem] = []
    /// What the technician chose to send, made once at close. Nil until the review step has been
    /// reached at all; a selection with `reviewed == false` is the text-only record.
    var evidenceSelection: EvidenceSelection?
    /// What the customer put their name to at the end of the job (Plan FO P2c). Nil on a job that
    /// was never offered for sign-off, on one where the technician skipped the step, and on every
    /// session recorded before this existed.
    var signOff: CustomerSignOff?
    /// Debriefs appended to this job (Plan FO P3b) — each one dated, each one its own entry, and
    /// every one of them written only by a technician's explicit save. A debrief never reopens the
    /// visit: nothing here touches `billableSeconds`, `tasks`, `equipment` or `signOff`.
    var debriefs: [JobDebrief] = []
    /// Where the job is, when it was known before the visit (Plan FO P3c) — carried over from the
    /// job ahead it was started from. Nil on a job born on site, and on every older session.
    var site: JobSite?
    /// What the office or the customer said was wrong, verbatim, with who said it.
    var faultReport: FaultReport?
    var connectorNotes: String? = nil
    /// The brief the technician was given on the way, kept so the visit's model context starts
    /// from it (a bounded section of the continuity snapshot). Advisory: nothing in it is a task.
    var brief: JobBrief?
    /// The job file this visit was proposed by, when it was (Plan FO §8): which file, whether it
    /// was signed and by whom, and when it arrived.
    var jobFile: JobFileProvenance?
    /// What the job file said follows the job from the office, kept so a started job still has
    /// the attachments it was sent.
    var jobNeeds: JobNeeds?
    /// What the office knows about the job's units, carried over from the job ahead (Plan HU).
    /// Internal: never in the work record. **Dropped when the job closes**, leaving only
    /// `officeContext`; nil on every older session.
    var officeHistory: OfficeServiceHistory?
    /// What the site asks of the person arriving, from the job ahead (Plan HU). As the history.
    var officeSiteRequirements: OfficeSiteRequirements?
    /// What a closed job keeps of what the office sent: counts and dates, never the text.
    var officeContext: OfficeContextSummary?
    /// The machines the job ahead named, kept only beside the office's history so
    /// `service_history` can tell "the roof unit" or a model from a serial (Plan HU P2). Not the
    /// equipment in front of the technician, which is recognised on site as always. Dropped with
    /// the history; nil on every older session.
    var officeEquipment: [KnownEquipment]?
    /// Which of the vault's documented site systems this job is at, and how strongly that is known
    /// (Plan HV): copied from the job ahead and recomputed when a unit is recognised or a serial
    /// written down. Identifiers and the site's name only; the site's text stays in the vault. Nil,
    /// and absent from the JSON, on every job whose vault has no site documents.
    var siteSystem: SiteSystemMatch?
    /// A new scope on equipment change prevents carrying work onto another machine (FM).
    var continuityScope: String = "initial"
    var taskEquipmentScopes: [String: String] = [:]
    var identityEquipmentScopes: [String: String] = [:]
    var procedureEquipmentScope: String?
    /// The last moment billable time was folded into `billableSeconds` while the job ran — written
    /// when the app goes to the background, so a relaunch knows what is already counted (Plan GB
    /// P3). Nil on every session before that existed.
    var billableCheckpointAt: Date?
    /// Set when a relaunch found the job running and paused it at the app's last sign of life;
    /// cleared on resume. What the Job tab says about the time that was not counted.
    var appClosedPause: AppClosedPause?
    /// Values the technician read out, with their corrections (Plan GB P3).
    var spokenReadings: [SpokenReading] = []
    /// The rule chain running on the job, kept with the job so a relaunch resumes it at the same
    /// step (Plan JJ P3). Nil when none is running — a chain that ends files its read-back and
    /// clears this — and on every session before it existed.
    var ruleChainRun: PersistedChainRun?
    /// When the job's first identification landed on a unit that already had work recorded under
    /// it (Plan GD2). The work stays where it is — the machine just identified is usually the one it
    /// was done on — and the technician is told so, with a way back: `separate_earlier_work`. Cleared
    /// by that, by `next_unit`, and whenever the job moves off the unit. Nil on every older session.
    var earlierWorkAttachedAt: Date?
    /// Team-learning candidates filed on this job (Plan FP P1): that each one exists and where it
    /// stands — id, status, machine, date — and never its words, which live only in
    /// `LearningCandidateStore`. Nil, and absent from the JSON, on a job that filed none and on
    /// every session recorded before this existed.
    var teamLearnings: [LearningCandidateReference]?
    /// Answers on this job that rested on an approved team learning alone (Plan FP P2): the entry
    /// and the approver's role, never the words. Nil, and absent from the JSON, on a job that had
    /// none and on every session recorded before this existed.
    var teamLearningAnswers: [TeamLearningAnswer]?
    /// True when the job's vault said `vault_only` as the job started (Plan KE), kept with the job
    /// so its report states the seal it ran under whatever the vault says later. Nil, and absent
    /// from the JSON, on every other job and on every session recorded before this existed.
    var vaultOnly: Bool?
    /// Parts recorded as used from the van on this job (Plan IH P4), with quantities. Nil when
    /// none were, so a session written before van stock existed encodes exactly as it did.
    var vanStockUses: [VanStockUse]?
    /// Part numbers on this job the technician said did not come off the van — ordered in, or
    /// the customer's — so the close does not ask about them again.
    var vanStockNotFromVan: [String]?
    /// Parts noted on this job for a business's own stock system (Plan MM P4), with where each
    /// stands on its way there. Kept current from the noted lines, so the job's record says what
    /// went where. Nil, and absent from the JSON, on a job that noted none.
    var stockSystemUses: StockSystemJobUses?
    /// The handovers this job sent to experts (Plan KM P1), one per generation: to whom, by what,
    /// and what each carried — counts and photo ids, never pixels. The next "send the latest" reads
    /// it for its generation number. Nil, and absent from the JSON, on a job that sent none.
    var expertHandovers: [ExpertHandoverSent]?
    /// The time replies experts sent back for those handovers (Plan KM P2), as received: minutes,
    /// the generations they saw and their note. Only a reply that answers a handover this job sent,
    /// from the expert it went to, is ever kept here. Reconciled against the observed call when the
    /// record is built (`ExpertTime`, P4).
    /// Nil, and absent from the JSON, on a job that received none.
    var expertReplies: [ExpertReplyReceived]?
    /// Coaching steps experts sent for this job (Plan KM P3), as accepted: only steps that answer a
    /// handover this job sent, on the job while it was open, from the expert it went to, ever get
    /// here (`FieldSessionService.loadCoaching`). They live with the job — walked as a procedure,
    /// never in the procedure library. Nil, and absent from the JSON, on a job that received none.
    var expertCoaching: [ExpertCoachingReceived]?

    /// Whether anything is already recorded against the current unit: a task under its scope (a
    /// task with no recorded scope is `"initial"`), or a reading reported on it. Photos and pages
    /// recorded against a task travel with that task; the job-level evidence list carries no unit
    /// scope at all, so tasks and scoped readings are what can be counted — and are enough.
    /// Drop what the office sent about the job's units and site, keeping only how much it was and
    /// when it was compiled (Plan HU, decided 2026-10-20). What the technician heard stays in
    /// `brief`. Called when the job closes, and when the phone leaves the organisation.
    mutating func dropOfficeSuppliedContext() {
        if let summary = OfficeContextSummary(history: officeHistory, siteRequirements: officeSiteRequirements) {
            officeContext = summary
        }
        officeHistory = nil
        officeSiteRequirements = nil
        officeEquipment = nil
        // The brief keeps what the technician heard of the job, but not the office's lines in
        // it: its history, warranty, flags and site requirements go with the blocks they came
        // from (Plan HU P1).
        brief = brief?.withoutOfficeContent()
    }

    var hasWorkInCurrentScope: Bool {
        tasks.contains(where: belongsToCurrentEquipment)
            || spokenReadings.contains { $0.unitScope == continuityScope }
    }

    /// A reading taken on the current unit, or a size, which belongs to the whole job (Plan PD §3).
    func belongsToCurrentEquipment(_ reading: SpokenReading) -> Bool {
        reading.isDimension || reading.unitScope == continuityScope
    }

    func belongsToCurrentEquipment(_ task: Task) -> Bool {
        (taskEquipmentScopes[task.id] ?? "initial") == continuityScope
    }

    enum Mode: String, Codable {
        /// AI is the remote expert; grounded by vault content.
        case aiOnly = "ai_only"
        /// Human expert joins via WebRTC; AI assists with knowledge lookup + transcription.
        case humanAssisted = "human_assisted"

        var customerDescription: String {
            switch self {
            case .aiOnly: return "AI-assisted (no remote expert joined)"
            case .humanAssisted: return "AI-assisted with a remote expert"
            }
        }
    }

    /// How the visit stands, and once it is closed, how it ended.
    ///
    /// The four closing outcomes say different things about the fault: `resolved` — fixed;
    /// `deferred` — not fixed, and someone is coming back; `escalated` — not fixed, and it has been
    /// handed on; `unresolved` — not fixed, and the job is closed with neither (the technician said
    /// it failed, or could not be fixed). `cancelled` drops the job's record from delivery.
    enum Outcome: String, Codable {
        case inProgress = "in_progress"
        case paused
        case resolved
        case escalated
        case deferred
        case cancelled
        case unresolved

        var displayName: String {
            switch self {
            case .inProgress: return "In progress"
            case .paused: return "Paused"
            case .resolved: return "Resolved"
            case .escalated: return "Escalated"
            case .deferred: return "Deferred"
            case .cancelled: return "Cancelled"
            case .unresolved: return "Unresolved"
            }
        }

        /// What a value nobody here knows decodes to: a record written by a later build, with an
        /// outcome this one has no case for, still loads rather than taking the whole job with it.
        /// `unresolved` claims the least — not fixed, no return visit, no handover — so nothing
        /// counts the job as fixed, no return is promised, and the job stays among those worth
        /// following up. A job that is still open keeps reading as open: openness is `endedAt`.
        static let unknownValueFallback: Outcome = .unresolved

        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Outcome(rawValue: raw) ?? Self.unknownValueFallback
        }

        /// The outcomes a job may be closed with, in the order a model is offered them.
        static let closingOutcomes: [Outcome] = [.resolved, .unresolved, .deferred, .escalated, .cancelled]

        /// Words a model has passed for `unresolved` (Plan KR follow-up).
        static let unresolvedAliases: Set<String> = [
            "failed", "fail", "failure", "not_fixed", "notfixed", "unfixed", "unsuccessful", "not_resolved",
        ]

        /// The closing outcome a model's `outcome` argument names, or nil when it names none.
        /// Case, spaces and hyphens do not matter; `failed`, `not_fixed` and `unsuccessful` mean
        /// `unresolved`, and `canceled` means `cancelled`. An open state (`in_progress`, `paused`)
        /// is not a way to close a job, so it names none. Pure.
        static func closing(_ raw: String) -> Outcome? {
            let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                .replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_")
            if unresolvedAliases.contains(key) { return .unresolved }
            if key == "canceled" { return .cancelled }
            guard let outcome = Outcome(rawValue: key), closingOutcomes.contains(outcome) else { return nil }
            return outcome
        }
    }

    struct GeoPoint: Codable, Equatable {
        let latitude: Double
        let longitude: Double
        let recordedAt: Date

        init(latitude: Double, longitude: Double, recordedAt: Date = Date()) {
            self.latitude = latitude
            self.longitude = longitude
            self.recordedAt = recordedAt
        }

        init(_ location: CLLocation) {
            self.latitude = location.coordinate.latitude
            self.longitude = location.coordinate.longitude
            self.recordedAt = location.timestamp
        }
    }

    struct Escalation: Codable, Equatable {
        let timestamp: Date
        let reason: String
        var resolvedAt: Date?
        /// The expert called (Plan KM P0): id, name and kind, never a rate or a number. Nil for a
        /// page to the pool, and on every escalation recorded before experts existed.
        var expert: ExpertSnapshot? = nil
        /// How the call went (`CallVia`'s raw value), when one was placed.
        var callVia: String? = nil
        /// What this phone saw of the call, from `CXCallObserver`: when it appeared, when it
        /// connected (if it did), and when it ended. Observed, never reported by anyone; each is
        /// nil until seen.
        var callStartedAt: Date? = nil
        var callConnectedAt: Date? = nil
        var callEndedAt: Date? = nil
        /// A contracted expert's billing grain when the call was placed (Plan KM P4): the minimum
        /// and the rounding, never the rate or its currency. Nil for staff, for the pool, and on
        /// every escalation recorded before P4.
        var billing: ExpertBillingRule? = nil
    }

    /// Computed: whether the session is currently accepting input.
    var isActive: Bool {
        endedAt == nil && outcome == .inProgress
    }

    /// The task work is currently being recorded against, if any. The **most recent** one in
    /// progress: "add a task: cleaned the condensate trap" while something else is running means
    /// the technician has moved on to the trap, and the evidence should follow them.
    var activeTask: Task? { tasks.last { $0.status == .inProgress && belongsToCurrentEquipment($0) } }

    /// The most recent recommendation still awaiting a decision — what "do it" and "skip that"
    /// resolve to when the technician names no task.
    var latestRecommendation: Task? {
        tasks.last { $0.status == .recommended && belongsToCurrentEquipment($0) }
    }

    /// The task "start" picks up when the technician names none: something accepted or put off
    /// earlier, most recent first.
    var nextStartable: Task? {
        tasks.last { ($0.status == .accepted || $0.status == .deferred) && belongsToCurrentEquipment($0) }
    }

    // MARK: - Codable

    enum CodingKeys: String, CodingKey {
        case id, vaultId, assetId, mode, startedAt, endedAt, pausedAt, resumedAt, outcome
        case accessClosureReason, handoverQueuedAt, reportedBy
        case startLocation, endLocation, escalations, billableSeconds, billingBasis
        case minutesPerBillingUnit, equipment
        case jobReference, tasks, partsRequests, identityFields, jobEvidence
        case media, evidenceSelection, signOff, debriefs
        case site, faultReport, brief, jobFile, jobNeeds, connectorNotes
        case officeHistory, officeSiteRequirements, officeContext, officeEquipment
        case siteSystem
        case continuityScope, taskEquipmentScopes, identityEquipmentScopes, procedureEquipmentScope
        case conversationThreadId, conversationThreadDetached, jobIntake, pendingUnitChange
        case visitedUnits
        case billableCheckpointAt, appClosedPause, spokenReadings, ruleChainRun
        case earlierWorkAttachedAt
        case teamLearnings
        case teamLearningAnswers
        case vaultOnly
        case vanStockUses, vanStockNotFromVan
        case stockSystemUses
        case expertHandovers
        case expertReplies
        case expertCoaching
    }
}

// MARK: - Codable

extension FieldSession {
    /// Hand-written so a session recorded before any of this existed still decodes.
    ///
    /// Swift's synthesized decoder throws on a missing key for a non-optional property — a default
    /// value on the property is not consulted — so every field added after a session was first
    /// written has to be decoded as "if present". Optional fields would have decoded either way;
    /// the collections would not.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reportedBy = try c.decodeIfPresent(ReportIdentity.self, forKey: .reportedBy)
        id = try c.decode(String.self, forKey: .id)
        vaultId = try c.decode(String.self, forKey: .vaultId)
        assetId = try c.decodeIfPresent(String.self, forKey: .assetId)
        mode = try c.decode(Mode.self, forKey: .mode)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
        pausedAt = try c.decodeIfPresent(Date.self, forKey: .pausedAt)
        resumedAt = try c.decodeIfPresent(Date.self, forKey: .resumedAt)
        outcome = try c.decode(Outcome.self, forKey: .outcome)
        accessClosureReason = try c.decodeIfPresent(String.self, forKey: .accessClosureReason)
        handoverQueuedAt = try c.decodeIfPresent(Date.self, forKey: .handoverQueuedAt)
        startLocation = try c.decodeIfPresent(GeoPoint.self, forKey: .startLocation)
        endLocation = try c.decodeIfPresent(GeoPoint.self, forKey: .endLocation)
        escalations = try c.decodeIfPresent([Escalation].self, forKey: .escalations) ?? []
        billableSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .billableSeconds) ?? 0
        billingBasis = try c.decodeIfPresent(FieldAssistBillingBasis.self, forKey: .billingBasis) ?? .minutes
        minutesPerBillingUnit = max(1, try c.decodeIfPresent(Int.self, forKey: .minutesPerBillingUnit) ?? 15)
        equipment = try c.decodeIfPresent(EquipmentIdentity.self, forKey: .equipment)
        jobReference = try c.decodeIfPresent(String.self, forKey: .jobReference)
        tasks = try c.decodeIfPresent([Task].self, forKey: .tasks) ?? []
        partsRequests = try c.decodeIfPresent([PartsRequest].self, forKey: .partsRequests) ?? []
        identityFields = try c.decodeIfPresent([DeviceIdentityField].self, forKey: .identityFields) ?? []
        jobEvidence = try c.decodeIfPresent(Evidence.self, forKey: .jobEvidence) ?? Evidence()
        media = try c.decodeIfPresent([JobMediaItem].self, forKey: .media) ?? []
        evidenceSelection = try c.decodeIfPresent(EvidenceSelection.self, forKey: .evidenceSelection)
        signOff = try c.decodeIfPresent(CustomerSignOff.self, forKey: .signOff)
        debriefs = try c.decodeIfPresent([JobDebrief].self, forKey: .debriefs) ?? []
        site = try c.decodeIfPresent(JobSite.self, forKey: .site)
        faultReport = try c.decodeIfPresent(FaultReport.self, forKey: .faultReport)
        connectorNotes = try c.decodeIfPresent(String.self, forKey: .connectorNotes)
        brief = try c.decodeIfPresent(JobBrief.self, forKey: .brief)
        jobFile = try c.decodeIfPresent(JobFileProvenance.self, forKey: .jobFile)
        jobNeeds = try c.decodeIfPresent(JobNeeds.self, forKey: .jobNeeds)
        officeHistory = try c.decodeIfPresent(OfficeServiceHistory.self, forKey: .officeHistory)
        officeSiteRequirements = try c.decodeIfPresent(OfficeSiteRequirements.self, forKey: .officeSiteRequirements)
        officeContext = try c.decodeIfPresent(OfficeContextSummary.self, forKey: .officeContext)
        officeEquipment = try c.decodeIfPresent([KnownEquipment].self, forKey: .officeEquipment)
        siteSystem = try? c.decodeIfPresent(SiteSystemMatch.self, forKey: .siteSystem)
        continuityScope = try c.decodeIfPresent(String.self, forKey: .continuityScope) ?? "initial"
        taskEquipmentScopes = try c.decodeIfPresent([String: String].self, forKey: .taskEquipmentScopes) ?? [:]
        identityEquipmentScopes = try c.decodeIfPresent([String: String].self, forKey: .identityEquipmentScopes) ?? [:]
        procedureEquipmentScope = try c.decodeIfPresent(String.self, forKey: .procedureEquipmentScope)
        conversationThreadId = try c.decodeIfPresent(String.self, forKey: .conversationThreadId)
        conversationThreadDetached = try c.decodeIfPresent(Bool.self, forKey: .conversationThreadDetached) ?? false
        // A session written before the guided flow existed has no intake state. Its number is
        // either already recorded or it was never asked for — and asking for it now, days later,
        // would be nonsense, so a legacy session with no number is `.notRequired` rather than
        // outstanding.
        if let intake = try c.decodeIfPresent(JobIntakeState.self, forKey: .jobIntake) {
            jobIntake = intake
        } else if let reference = jobReference {
            jobIntake = .recorded(reference: reference)
        } else {
            jobIntake = .notRequired
        }
        pendingUnitChange = try c.decodeIfPresent(PendingUnitChange.self, forKey: .pendingUnitChange)
        visitedUnits = try c.decodeIfPresent([VisitedUnit].self, forKey: .visitedUnits) ?? []
        billableCheckpointAt = try c.decodeIfPresent(Date.self, forKey: .billableCheckpointAt)
        appClosedPause = try c.decodeIfPresent(AppClosedPause.self, forKey: .appClosedPause)
        spokenReadings = try c.decodeIfPresent([SpokenReading].self, forKey: .spokenReadings) ?? []
        // A record that no longer decodes loses the running chain, never the job.
        ruleChainRun = try? c.decodeIfPresent(PersistedChainRun.self, forKey: .ruleChainRun)
        earlierWorkAttachedAt = try c.decodeIfPresent(Date.self, forKey: .earlierWorkAttachedAt)
        teamLearnings = try c.decodeIfPresent([LearningCandidateReference].self, forKey: .teamLearnings)
        teamLearningAnswers = try c.decodeIfPresent([TeamLearningAnswer].self, forKey: .teamLearningAnswers)
        vaultOnly = try c.decodeIfPresent(Bool.self, forKey: .vaultOnly)
        vanStockUses = try c.decodeIfPresent([VanStockUse].self, forKey: .vanStockUses)
        vanStockNotFromVan = try c.decodeIfPresent([String].self, forKey: .vanStockNotFromVan)
        // A block that no longer decodes loses the system's lines on the session, never the job.
        stockSystemUses = (try? c.decodeIfPresent(StockSystemJobUses.self, forKey: .stockSystemUses)) ?? nil
        // A record that no longer decodes loses the handover history, never the job.
        expertHandovers = try? c.decodeIfPresent([ExpertHandoverSent].self, forKey: .expertHandovers)
        expertReplies = try? c.decodeIfPresent([ExpertReplyReceived].self, forKey: .expertReplies)
        expertCoaching = try? c.decodeIfPresent([ExpertCoachingReceived].self, forKey: .expertCoaching)
    }
}

enum FieldAssistBillingBasis: String, Codable, CaseIterable {
    case minutes
    case units

    var label: String { self == .minutes ? "Minutes" : "Units" }

    static func units(for seconds: TimeInterval, minutesPerUnit: Int) -> Int {
        guard seconds > 0 else { return 0 }
        let unitSeconds = Double(max(1, minutesPerUnit) * 60)
        return max(1, Int(ceil(seconds / unitSeconds)))
    }
}
