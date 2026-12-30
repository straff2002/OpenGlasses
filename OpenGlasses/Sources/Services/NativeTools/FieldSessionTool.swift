import Foundation

/// Native tool that lets the LLM start, pause, resume, end, and query Field Assist sessions.
///
/// Sessions ground the conversation in a domain vault (refrigeration, IT, health, etc.) and
/// emit a structured audit log. See `FieldSessionService` and `VaultRegistry`.
@MainActor
final class FieldSessionTool: NativeTool {
    private let sessionService: FieldSessionService?
    /// The guided job flow, when the app has one (Plan FO P1). Starting and closing a job go
    /// through it so the thread binding, the job-number intake and the audit trail happen
    /// identically however the job was started — tool call, quick action, or (P2) the Job tab.
    /// Nil in headless contexts, where the service call alone is the whole behaviour.
    private let flow: GuidedJobFlow?
    /// Which vaults a new job may use (Plan NN): the list the model gets, and what it may start in.
    private let jobVaults: JobVaults
    /// The technician's words this turn, read when a job ends: a passed test said in the same
    /// breath as "close the job" goes on the record even when the model leaves `test_result` out,
    /// and a job ends only when those words ask for it (Plan KD P0).
    private let currentUtterance: @MainActor () -> String?
    /// What the assistant said last, so "yes" to "shall I close the job?" ends it.
    private let previousReply: @MainActor () -> String?

    init(service: FieldSessionService? = nil, flow: GuidedJobFlow? = nil, jobVaults: JobVaults? = nil,
         currentUtterance: @escaping @MainActor () -> String? = { TechnicianWords.current() },
         previousReply: @escaping @MainActor () -> String? = { TechnicianWords.previousReply() }) {
        sessionService = service
        self.flow = flow
        self.jobVaults = jobVaults ?? .shared
        self.currentUtterance = currentUtterance
        self.previousReply = previousReply
    }

    let name = "field_session"
    let description = """
    Start, pause, resume, end, update, or query a Field Assist session for grounded, domain-specific technical support \
    including installed custom vaults. Sessions load a knowledge vault and emit an audit log. \
    Use 'start' when the technician begins work on equipment, 'set_job_reference' whenever the \
    technician gives or corrects a job/work-order number, 'set_job_details' when they name or \
    rename the open job ("call it…", "name it…", "the job name is…"), and 'end' only when they say \
    to end, close, finish or cancel the job. Only confirm that a job reference was recorded after \
    this tool action succeeds. \
    Use 'recall' to retrieve older technician reports, readings and task results for the current \
    equipment when they are absent from the working context. Reports are not independently \
    verified. Read subsequent records for corrections; paginate until the relevant record is complete. \
    For the user's default vault, omit vault or use 'default'. Use 'vaults' to discover installed \
    vault IDs, names and the configured default. Never substitute another vault after a failure \
    without the user's choice. An equipment/asset name does not select its knowledge vault. \
    The default applies to new jobs only, and an open job keeps its vault: never end a job to \
    change its vault or its name — ask the technician; a different vault applies to their next job. \
    'next_unit' when the technician moves to another machine on the same job ("next unit", "now \
    the second furnace") — pass 'unit' with its model if they say it, as said; work from then on \
    is recorded against that unit. \
    'separate_earlier_work' when the technician says work done before the first unit was \
    identified was on a different machine ("that was a different unit", "the earlier work was on \
    the other furnace"): the earlier work stays on an unidentified unit of its own and the \
    identified machine becomes a separate unit. Only after an identification reply said earlier \
    work was attached to it. \
    Jobs ahead: 'add_upcoming_job' records a job the technician describes before going there \
    ("next job: 1007, no heat, Smith Street") — pass only the fields they actually said, word for \
    word, and never fill one in; 'brief_next_job' has the app read the cited brief aloud; \
    'brief_more' reads one section of it in full. For directions to it, use get_directions with next_job.
    """
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "description": "Action: 'start' to begin a new session, 'set_job_reference' to record or correct its job/work-order number, 'set_job_details' to name or rename the open job (and optionally its job_reference), 'next_unit' to move to another machine on the same job, 'separate_earlier_work' when work recorded before the first identification was on a different machine, 'pause' to pause billing, 'resume' to continue, 'end' to finish (only when the technician asks to end, close, finish or cancel the job), 'status' to query the active session, 'list' for history, 'recall' for older current-equipment records, 'vaults' for installed vault IDs/names and the configured default, 'escalate' to flag the session for a human expert (only when the technician asks for a person or says yes to your offer), 'export' to produce a work-order PDF + audit JSON, 'add_upcoming_job' to record a job ahead, 'brief_next_job' to have the app read the next job's brief aloud, 'brief_more' to read one section of it in full."
            ],
            "format": [
                "type": "string",
                "description": "On 'export': 'pdf', 'json', or 'both' (default). 'pdf' is the customer-facing work order; 'json' is the structured audit record."
            ],
            "query": [
                "type": "string",
                "description": "On recall: phrase or source ID to find. Empty retrieves all current-equipment records chronologically."
            ],
            "offset": [
                "type": "integer",
                "description": "On recall: character offset from the previous page's continuation, default 0. Keep the same query."
            ],
            "vault": [
                "type": "string",
                "description": "Installed vault ID or full display name when starting. Omit or use 'default' for the configured default. Use action 'vaults' to discover choices; do not guess a generic domain instead of a custom vault."
            ],
            "asset_id": [
                "type": "string",
                "description": "Optional equipment/asset identifier (e.g. 'Unit 47B', 'Carrier 30RB s/n 1234')."
            ],
            "name": [
                "type": "string",
                "description": "On 'set_job_details': the job's name, exactly as the technician said it."
            ],
            "job_reference": [
                "type": "string",
                "description": "The technician's exact job or work-order number. Required on 'set_job_reference'; optional on 'set_job_details', and on 'start' when they already said it (\"start job 1005\"). Pass only a number they actually gave. Do not invent or normalize it, and never take it from an asset id."
            ],
            "customer": [
                "type": "string",
                "description": "On add_upcoming_job: the customer's name, exactly as said."
            ],
            "address": [
                "type": "string",
                "description": "On add_upcoming_job: the site address, exactly as said. Never looked up or completed."
            ],
            "contact": [
                "type": "string",
                "description": "On add_upcoming_job: the site contact, exactly as said."
            ],
            "fault_report": [
                "type": "string",
                "description": "On add_upcoming_job: the fault as the technician relayed it (\"no heat, showing E200\"), verbatim."
            ],
            "model": [
                "type": "string",
                "description": "On add_upcoming_job: a machine model they named. Omit unless said."
            ],
            "serial": [
                "type": "string",
                "description": "On add_upcoming_job: a serial number they read out. Omit unless said."
            ],
            "notes": [
                "type": "string",
                "description": "On add_upcoming_job: anything else they asked to note."
            ],
            "unit": [
                "type": "string",
                "description": "On next_unit: the next machine's model, exactly as the technician said it. Omit when they did not say one."
            ],
            "section": [
                "type": "string",
                "description": "On brief_more: which part of the brief — 'site', 'equipment', 'fault', 'crew' or 'parts'."
            ],
            // Ignored: every job starts AI-only (`Config.fieldAssistStartingMode`). It stays here because the
            // models were qualified on this exact description (`qualification-fixture.json`).
            "mode": [
                "type": "string",
                "description": "Session mode: 'ai_only' (default) or 'human_assisted' (requires expert escalation infra; reserved)."
            ],
            "outcome": [
                "type": "string",
                "description": "On 'end': 'resolved' (default) — fixed; 'unresolved' — the technician says the job failed, wasn't or couldn't be fixed, and closes it with no return visit and no handover; 'deferred' — not fixed, someone is coming back; 'escalated' — not fixed, handed on to someone else; or 'cancelled'. Use the outcome the technician said."
            ],
            "test_result": [
                "type": "string",
                "description": "On 'end': what the technician said about the final test or check, in their words (\"test run fine, furnace is working\"). Omit when they said nothing about one."
            ],
            "reason": [
                "type": "string",
                "description": "On 'escalate': human-readable reason for the escalation."
            ]
        ],
        "required": ["action"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't update your job session")
        guard AIFeatureGate.isEnabled(.fieldAssist) else {
            return AIFeatureGate.disabledMessage(.fieldAssist)
        }
        guard let action = (args["action"] as? String)?.lowercased() else {
            return "No action specified. Use 'start', 'pause', 'resume', 'end', 'status', 'list', 'recall', 'vaults', 'escalate', or 'export'."
        }

        let service = sessionService ?? FieldSessionService.shared
        service.reconcileAccess()

        switch action {
        case "vaults":
            return vaultSummary()
        case "recall":
            return service.recallContinuity(query: args["query"] as? String, offset: args["offset"] as? Int ?? 0)
        case "start":
            ActivityToolReporting.title("Didn't start a job session")
            return await startSession(args: args, service: service)
        case "set_job_reference":
            ActivityToolReporting.title("Didn't change the job number")
            return setJobReference(args: args, service: service)
        case "set_job_details":
            return setJobDetails(args: args, service: service)
        case "next_unit":
            ActivityToolReporting.title("Didn't move on to the next unit")
            return nextUnit(args: args, service: service)
        case "separate_earlier_work":
            return separateEarlierWork(service: service)
        case "pause":
            ActivityToolReporting.title("Didn't pause your job session")
            return await pauseSession(service: service)
        case "resume":
            ActivityToolReporting.title("Didn't resume your job session")
            return await resumeSession(service: service)
        case "end":
            ActivityToolReporting.title("Didn't end your job session")
            return await endSession(args: args, service: service)
        case "status":
            return await statusSummary(service: service)
        case "list":
            return await historySummary(service: service)
        case "escalate":
            ActivityToolReporting.title("Didn't escalate the job")
            return await escalate(args: args, service: service)
        case "export":
            ActivityToolReporting.title("Didn't export the job record")
            return await exportSession(args: args, service: service)
        case "add_upcoming_job":
            ActivityToolReporting.title("Didn't add an upcoming job")
            return addUpcomingJob(args: args)
        case "brief_next_job":
            return await briefNextJob()
        case "brief_more":
            return await briefMore(args: args)
        default:
            return "Unknown action '\(action)'. Use 'start', 'set_job_reference', 'set_job_details', 'next_unit', 'separate_earlier_work', 'pause', 'resume', 'end', 'status', 'list', 'recall', 'vaults', 'escalate', 'export', 'add_upcoming_job', 'brief_next_job', or 'brief_more'."
        }
    }

    // MARK: - Actions

    private func startSession(args: [String: Any], service: FieldSessionService) async -> String {
        guard Config.fieldAssistActive else {
            return "Field Assist is disabled. Enable it in Settings → Field Assist before starting a session."
        }

        if let value = args["vault"], !(value is String), !(value is NSNull) {
            return "Could not start session: vault must be an installed ID, name, or 'default'. No session was changed."
        }
        let resolved = Result {
            try VaultSelection.resolve(args["vault"] as? String, selection: jobVaults.decision().selection,
                                       manifests: jobVaults.listedManifests())
        }
        if let active = service.activeSession {
            let name = VaultRegistry.shared.manifest(id: active.vaultId)?.name ?? active.vaultId
            let requested = (try? resolved.get()).map { " The requested vault is [\($0)]." } ?? ""
            return "No new session was started. The active job uses \(name) [\(active.vaultId)].\(requested) Changing the default does not change an active job. Ask the user whether to finish the current job before starting another; do not end it automatically."
        }
        let vaultId: String
        do {
            vaultId = try resolved.get()
        } catch {
            return "Could not start session: \(error.localizedDescription) No session was changed. \(vaultSummary()) Do not substitute another vault; ask the user to choose."
        }
        let assetId = args["asset_id"] as? String
        let mode = Config.fieldAssistStartingMode
        // "Start job 1005" in one step (Plan FO P1). Absent, the app asks for the number itself —
        // and the result below says so, so the model neither asks nor supplies one.
        let jobReference = (args["job_reference"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let session: FieldSession
            jobVaults.showVault(vaultId)
            if let flow {
                session = try flow.startJob(vaultId: vaultId, assetId: assetId, mode: mode,
                                            jobReference: jobReference)
            } else {
                session = try service.startSession(vaultId: vaultId, assetId: assetId, mode: mode,
                                                   jobReference: jobReference)
            }
            ActivityToolReporting.title("Started a job session")
            let vaultName = VaultRegistry.shared.manifest(id: vaultId)?.name ?? vaultId
            let asset = assetId.map { " on \($0)" } ?? ""
            let job = session.jobReference.map { " Job \($0) is recorded." }
                ?? " No job number yet — the app asks the technician for it directly, so do not ask for one, do not offer one, and do not infer one."
            return "Started AI-only Field Assist session against the \(vaultName) vault\(asset). Session id: \(session.id.prefix(8)).\(job)"
        } catch {
            return "Could not start session: \(error.localizedDescription)"
        }
    }

    // MARK: - Jobs ahead (Plan FO P3c)

    /// Record a job ahead from what the technician said. Every field is optional and is taken
    /// exactly as the model passed it; a field it did not pass stays empty, and the brief says so.
    private func addUpcomingJob(args: [String: Any]) -> String {
        guard Config.fieldAssistActive else {
            return "Field Assist is disabled. Enable it in Settings → Field Assist before adding a job."
        }
        guard let flow else { return "Jobs ahead can't be recorded here." }
        func text(_ key: String) -> String? { JobSite.cleaned(args[key] as? String) }
        let job = UpcomingJob(
            jobReference: text("job_reference"),
            site: JobSite(customer: text("customer"), address: text("address"), contact: text("contact")),
            faultReport: text("fault_report").map { FaultReport(text: $0, source: .spoken) },
            equipment: [KnownEquipment(model: text("model"), serial: text("serial"))],
            notes: text("notes"),
            origin: .spoken)
        guard job.jobReference != nil || !job.site.isEmpty || job.faultReport != nil else {
            return "Nothing was recorded: a job ahead needs at least a job number, a site or a fault. Ask the technician what the job is."
        }
        guard let added = flow.addUpcomingJob(job) else { return "The job couldn't be recorded." }
        ActivityToolReporting.title("Added a job to your upcoming jobs")
        var missing: [String] = []
        if added.jobReference == nil { missing.append("no job number") }
        if added.site.address == nil { missing.append("no address") }
        if added.faultReport == nil { missing.append("no fault report") }
        let gaps = missing.isEmpty ? "" : " It has \(missing.joined(separator: ", ")); leave those empty unless the technician gives them."
        return "Added \(added.spoken) to upcoming jobs. It has not started and counts no time.\(gaps) Confirm briefly in one sentence."
    }

    /// Have the app read the next job's brief aloud. The app speaks it — the model is told not to
    /// repeat it, because a brief relayed through a model is a brief that can be paraphrased.
    private func briefNextJob() async -> String {
        guard let flow, let next = flow.nextUpcomingJob else {
            return "There is no upcoming job on this phone. Say so in one sentence."
        }
        let spoken = await flow.briefAloud(jobId: next.id)
        return spoken
            ? "The app has just read the brief for \(next.title) aloud. Do not repeat or summarise it; reply with at most a few words."
            : "The brief for \(next.title) could not be assembled."
    }

    private func briefMore(args: [String: Any]) async -> String {
        guard let flow, let next = flow.nextUpcomingJob else {
            return "There is no upcoming job on this phone."
        }
        let request = (args["section"] as? String) ?? ""
        if next.brief == nil { flow.assembleBrief(jobId: next.id) }
        guard await flow.moreOfBrief(jobId: next.id, request: request) != nil else {
            return "Ask which part: the site, the equipment, the fault, what the crew learned, or parts."
        }
        return "The app has just read that part of the brief aloud. Do not repeat it."
    }

    private func vaultSummary() -> String { jobVaults.toolSummary() }

    private func setJobReference(args: [String: Any], service: FieldSessionService) -> String {
        guard service.activeSession != nil else {
            return "Could not record job reference: no Field Assist session is active."
        }
        guard let supplied = args["job_reference"] as? String else {
            return "Could not record job reference: job_reference must be the technician's exact job or work-order number."
        }
        let reference = supplied.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reference.isEmpty else {
            return "Could not record job reference: job_reference cannot be empty."
        }
        // The number it already holds, said again (Plan KD P0): nothing to record, and nothing to
        // write into the job log a second time.
        if service.activeSession?.jobReference == reference {
            return "Job reference \(reference) is already recorded for this job; nothing was changed."
        }
        // Through the flow when there is one, so the intake stops asking and the job's conversation
        // takes the number as its title (Plan FO P1).
        if let flow { flow.supplyJobReference(reference) } else { service.setJobReference(reference) }
        guard service.activeSession?.jobReference == reference else {
            return "Could not record job reference."
        }
        ActivityToolReporting.title("Recorded the job number")
        return "Job reference \(reference) is recorded for this active session and will be included in its submitted record."
    }

    /// Name or rename the open job (Plan KD P0). A job's name could only be given at `start`, so
    /// the model ended and restarted a job to rename it; this changes it in place, and the job
    /// stays open with everything recorded on it.
    private func setJobDetails(args: [String: Any], service: FieldSessionService) -> String {
        guard service.activeSession != nil else {
            return "Could not update the job: no Field Assist session is active."
        }
        func text(_ key: String) -> String? {
            let value = (args[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value?.isEmpty == false ? value : nil
        }
        let name = text("name") ?? text("asset_id")
        let reference = text("job_reference")
        guard name != nil || reference != nil else {
            return "Nothing was changed: pass 'name' (the job's name, as the technician said it) or 'job_reference'."
        }
        var said: [String] = []
        var changed = false
        if let name {
            let renamed = service.setJobName(name)
            changed = renamed
            said.append(renamed
                ? "The job is now named \(name)."
                : "The job is already named \(name); nothing was changed.")
        }
        if let reference {
            let before = service.activeSession?.jobReference
            said.append(setJobReference(args: ["job_reference": reference], service: service))
            changed = changed || service.activeSession?.jobReference != before
        }
        if changed { ActivityToolReporting.title("Updated your job session") }
        return (said + ["The job stays open."]).joined(separator: " ")
    }

    /// "Next unit" (Plan GB P2): the job moves to another machine, identified or not. A model the
    /// vault does not cover is still that unit's model, as said.
    private func nextUnit(args: [String: Any], service: FieldSessionService) -> String {
        guard service.activeSession != nil else {
            return "Could not start the next unit: no Field Assist session is active."
        }
        let said = (args["unit"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var identity: EquipmentIdentity?
        if let said, !said.isEmpty {
            let index = service.modelIndex
            let resolution = EquipmentRecognition.resolve(stated: said, index: index)
            let fragments = resolution.isCovered ? [] : index.match(fragment: said)
            if let model = fragments.first, fragments.count == 1 {
                identity = EquipmentIdentity(
                    model: model, token: model.name, source: .spoken, statedModel: said,
                    vaultMatch: .init(heading: model.heading, section: model.name, kind: .partial))
            } else {
                identity = EquipmentRecognition.identity(stated: said, resolution: resolution, source: .spoken)
            }
        }
        service.startNextUnit(identity)
        ActivityToolReporting.title("Moved on to the next unit")
        let unit = identity.map { ": \($0.stated)" } ?? ""
        let caveat = identity?.isOutOfVault == true
            ? " It is not a model the loaded manuals cover; say so when you answer from them." : ""
        return "Started the next unit on this job\(unit). Work from now on is recorded against it; "
            + "the previous unit keeps its own.\(caveat)"
    }

    /// The sentence an identification reply carries when it attached earlier work to the unit
    /// (Plan GD2) — said, not guessed, so the technician can put it right.
    static let earlierWorkSentence = "Earlier work on this job is now recorded on this unit; say if it was a different machine."

    /// `reply` with `earlierWorkSentence` appended when this call is the one that attached earlier
    /// work — the marker was clear before it and is set after it. Otherwise `reply` unchanged.
    static func withEarlierWorkNote(_ reply: String, markerBefore: Date?,
                                    service: FieldSessionService) -> String {
        guard markerBefore == nil, service.earlierWorkAttached else { return reply }
        return reply + "\n\n" + earlierWorkSentence
    }

    /// "That was a different unit" (Plan GD2): the work before the first identification was on
    /// another machine. Deterministic — the earlier work keeps its scope, the identified machine
    /// takes a new one.
    private func separateEarlierWork(service: FieldSessionService) -> String {
        guard service.activeSession != nil else {
            return "Could not separate earlier work: no Field Assist session is active."
        }
        let unit = service.activeEquipment?.stated
        guard service.separateEarlierWork() else {
            return "No earlier work is attached to the identified unit, so nothing was separated. "
                + "If the technician has moved to another machine, use 'next_unit'."
        }
        ActivityToolReporting.title("Updated your job session")
        let named = unit.map { " \($0) is now a unit of its own;" } ?? " The identified unit is now a unit of its own;"
        return "Separated the earlier work: it stays on an unidentified unit.\(named) "
            + "work from now on is recorded against it."
    }

    private func pauseSession(service: FieldSessionService) async -> String {
        let wasPaused = service.activeSession?.pausedAt != nil
        do {
            _ = try service.pauseSession()
            if !wasPaused { ActivityToolReporting.title("Paused your job session") }
            return "Session paused. Billing stopped."
        } catch {
            return "Could not pause: \(error.localizedDescription)"
        }
    }

    private func resumeSession(service: FieldSessionService) async -> String {
        let wasPaused = service.activeSession?.pausedAt != nil
        do {
            _ = try service.resumeSession()
            if wasPaused { ActivityToolReporting.title("Resumed your job session") }
            return "Session resumed."
        } catch {
            return "Could not resume: \(error.localizedDescription)"
        }
    }

    private func endSession(args: [String: Any], service: FieldSessionService) async -> String {
        let said = currentUtterance()
        let prior = previousReply()
        if let said, TechnicianRequest.asksToKeepJobOpen(said) {
            flow?.cancelPendingVoiceClose()
            return "The job stays open as requested."
        }
        let outcome: FieldSession.Outcome
        switch Self.closingOutcome(argument: args["outcome"] as? String, said: said) {
        case .close(let decided): outcome = decided
        case .refuse(let why): return why
        }
        let refusal = Self.endRefusal(outcome: outcome, said: said, previousReply: prior)
        // Before anything is recorded: a refused end writes no passed check either.
        if refusal == nil, outcome == .resolved,
           let passed = Self.passedTest(stated: args["test_result"] as? String, said: said) {
            service.recordPassedFinalCheck(note: passed)
        }
        if flow?.hasPendingVoiceClose == true, refusal != nil || outcome == .resolved {
            return "The close is already pending. Record the technician's evidence choice and any other "
                + "changes they asked for. The app resumes the close after this turn's tools finish."
        }
        if let refusal { return refusal }
        if outcome != .resolved { flow?.cancelPendingVoiceClose() }
        do {
            // Through the flow when there is one: finishing the job is one of the two things that
            // really do end its conversation (Plan FO P1), and the flow's close sequence is the one
            // the Job tab runs too — checks owed, photos, sign-off (Plan GB P3). A question it
            // raises comes back for the model to put to the technician.
            let session = try flow?.closeJob(outcome: outcome, route: .voice)
                ?? service.endSession(outcome: outcome)
            ActivityToolReporting.title("Ended your job session")
            let billing = WorkRecord.billingSummary(
                seconds: session.billableSeconds, basis: session.billingBasis,
                minutesPerUnit: session.minutesPerBillingUnit)
            return Self.endedResult(outcome: outcome, billing: billing, said: said, previousReply: prior)
        } catch FieldSessionError.jobCloseHeld(let question) {
            if let said {
                let prepareReport = TechnicianRequest.asksForReport(said)
                    || TechnicianRequest.confirmsReport(said, previousReply: prior)
                flow?.holdCloseForEvidence(outcome: outcome, prepareReport: prepareReport, question: question)
            }
            return question
        } catch {
            return "Could not end session: \(error.localizedDescription)"
        }
    }

    /// The outcome a close records, or why it is refused (Plan KR follow-up, build 808).
    enum ClosingOutcome: Equatable {
        case close(FieldSession.Outcome)
        case refuse(String)
    }

    /// The outcome a close records. **The technician's own words win**: an outcome they named in
    /// the closing request (`TechnicianRequest.statedOutcome`) is recorded whatever the model
    /// passed — "close the job as failed" was recorded as the model's `deferred`. Otherwise the
    /// model's argument, read by `FieldSession.Outcome.closing` (so `failed`, `not_fixed` and
    /// `unsuccessful` are `unresolved`); no argument is `resolved`, as before. A value that names
    /// no closing outcome is refused with the valid ones listed — it was recorded as `resolved`,
    /// which said a job was fixed that nobody had said was. Pure.
    static func closingOutcome(argument: String?, said: String?) -> ClosingOutcome {
        if let said, let stated = TechnicianRequest.statedOutcome(said) { return .close(stated) }
        guard let argument = argument?.trimmingCharacters(in: .whitespacesAndNewlines), !argument.isEmpty else {
            return .close(.resolved)
        }
        guard let outcome = FieldSession.Outcome.closing(argument) else {
            let valid = FieldSession.Outcome.closingOutcomes.map { "'\($0.rawValue)'" }.joined(separator: ", ")
            return .refuse("Not ended — '\(argument)' is not an outcome. The job stays open. Call field_session "
                + "'end' again with outcome one of \(valid): the one the technician said.")
        }
        return .close(outcome)
    }

    /// What a close returns (Plan KR P5). The job is closed, not its report: `deliver_report` still
    /// reaches it from this conversation (Plan GB P0), and the model is told so rather than left to
    /// guess. A close the technician did not also ask the report of ends the turn: the partner's
    /// close went on to a status, the day's activity and another status until the budget ran out,
    /// and the fallback read the activity count out as work done. The last line says the outcome
    /// and the billable time, and the loop withholds every tool for the words (`ToolTurnEnd`). A
    /// short yes to a reply that offered the report ("Shall I close the job and send the report?")
    /// asked for it too. A turn with no captured words keeps the offer open, as before. Pure.
    static func endedResult(outcome: FieldSession.Outcome, billing: String, said: String?,
                            previousReply: String? = nil) -> String {
        let record = "Session ended. Status: \(outcome.displayName). Billable time: \(billing). Audit log saved."
        let offer = "If the technician wants the report sent, call deliver_report now — it sends this "
            + "closed job's report; do not start or reopen a job to send it."
        guard let said, !TechnicianRequest.asksForReport(said),
              !TechnicianRequest.confirmsReport(said, previousReply: previousReply) else {
            return record + " " + offer
        }
        return record + " The report can still be sent from this conversation later with deliver_report, "
            + "if the technician asks.\n"
            + ToolTurnEnd.confirmLine("Job closed: \(outcome.displayName.lowercased()), \(billing) billable.")
    }

    /// Why the model's `end` is refused, or nil when the technician asked for it (Plan KD P0).
    ///
    /// Only the model's call is gated. The app's own closes — the Job tab, the close sequence's
    /// screen route, an access withdrawal — reach `GuidedJobFlow.closeJob` or the service without
    /// passing through this tool. A turn with no captured words (an agent turn, a live session)
    /// may still end a job, as before, but never cancel one: a cancelled job drops its record from
    /// delivery, and only the technician can say that. Pure.
    static func endRefusal(outcome: FieldSession.Outcome, said: String?, previousReply: String?) -> String? {
        guard let said else {
            return outcome == .cancelled ? cancelRefusal : nil
        }
        if TechnicianRequest.asksToEndJob(said)
            || TechnicianRequest.confirmsEndingJob(said, previousReply: previousReply) {
            return nil
        }
        return outcome == .cancelled ? cancelRefusal : endRefusalText
    }

    static let endRefusalText = "Not ended — the technician didn't ask to end the job, so it stays open with "
        + "everything recorded on it. Never end a job to rename it or to change its vault: a name goes in with "
        + "'set_job_details', and a different vault applies to the next job. If you think the job is finished, "
        + "ask the technician."
    static let cancelRefusal = "Not cancelled — only the technician can cancel a job, and they didn't say to. "
        + "The job stays open. Ask them what they want done with it."

    /// The words that say the final check passed: the model's `test_result` when it passed one
    /// that reads as a pass, else the technician's own sentence when it does. A test that failed
    /// or was not mentioned records nothing.
    /// The technician's sentence also has to be about a test — "the customer is fine with it"
    /// passes nothing.
    static func passedTest(stated: String?, said: String?) -> String? {
        if let stated = stated?.trimmingCharacters(in: .whitespacesAndNewlines), !stated.isEmpty,
           TaskCompletionStatement.statesPassedCheck(stated) {
            return stated
        }
        if let said = said?.trimmingCharacters(in: .whitespacesAndNewlines), !said.isEmpty,
           TaskCompletionStatement.statesPassedCheck(said), TaskCompletionStatement.mentionsCheck(said) {
            return said
        }
        return nil
    }

    private func statusSummary(service: FieldSessionService) async -> String {
        guard let session = service.activeSession else {
            return "No active Field Assist session. " + vaultSummary()
        }
        let vaultName = VaultRegistry.shared.manifest(id: session.vaultId)?.name ?? session.vaultId
        // Billable time — what the record will say — not the wall clock since the start, which
        // counts pauses and a dead app alike (Plan GB P3).
        let billable = WorkRecord.billingSummary(
            seconds: service.liveBillableSeconds ?? session.billableSeconds,
            basis: session.billingBasis, minutesPerUnit: session.minutesPerBillingUnit)
        let asset = session.assetId.map { ", asset \($0)" } ?? ""
        let pause = session.pausedAt != nil ? " [paused]" : ""
        let owed = session.openVerifications.isEmpty ? ""
            : " Still to verify: " + session.openVerifications.map(\.title).joined(separator: "; ") + "."
        return "Active session: \(vaultName) [\(session.vaultId)]\(asset). Billable time so far: \(billable), \(session.escalations.count) escalation(s).\(pause)\(owed)\n" + vaultSummary()
    }

    private func historySummary(service: FieldSessionService) async -> String {
        let recent = service.history.prefix(5)
        if recent.isEmpty { return "No prior Field Assist sessions." }
        let lines = recent.map { session -> String in
            let vault = VaultRegistry.shared.manifest(id: session.vaultId)?.name ?? session.vaultId
            let date = DateFormatter.localizedString(from: session.startedAt, dateStyle: .short, timeStyle: .short)
            let billing = WorkRecord.billingSummary(
                seconds: session.billableSeconds, basis: session.billingBasis,
                minutesPerUnit: session.minutesPerBillingUnit)
            return "• \(date) — \(vault), \(session.outcome.displayName), \(billing)"
        }
        return "Recent sessions:\n\(lines.joined(separator: "\n"))"
    }

    private func escalate(args: [String: Any], service: FieldSessionService) async -> String {
        guard service.activeSession != nil else {
            return "No active session to escalate."
        }
        let reason = (args["reason"] as? String) ?? "Technician requested human expert."
        // Route through the EscalationCoordinator so the state machine + audit logging stay in one
        // place, and so both escalation paths report the live view the same way.
        let coordinator = EscalationCoordinator.shared
        let logged = coordinator.sessionService.activeSession?.escalations.count ?? 0
        let state = await coordinator.requestExpert(reason: reason)
        // On the job's record even when nobody could be paged.
        if (coordinator.sessionService.activeSession?.escalations.count ?? 0) > logged {
            ActivityToolReporting.title("Escalated the job")
        }
        if case .failed(let message) = state {
            return "Escalation recorded, but paging had an issue: \(message)"
        }
        return "Escalation logged. The expert pool has been notified. \(coordinator.liveViewSummary()) Reason: \(reason)"
    }

    private func exportSession(args: [String: Any], service: FieldSessionService) async -> String {
        let formats: Set<SessionExporter.Format>
        switch (args["format"] as? String)?.lowercased() {
        case "pdf": formats = [.pdf]
        case "json": formats = [.json]
        default: formats = [.json, .pdf]
        }
        do {
            let leases = try service.exportSession(formats: formats)
            if leases.isEmpty { return "Nothing to export — no session found." }
            ActivityToolReporting.title("Exported the job record")
            let names = leases.map(\.displayName).joined(separator: ", ")
            return "Exported session record: \(names). Held in protected storage for up to an hour so you can share it; the session log itself stays on the device and can be re-exported any time."
        } catch {
            return "Could not export: \(error.localizedDescription)"
        }
    }
}
