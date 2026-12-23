import Foundation

/// The voice verbs that move a task: "do it", "skip that", "later", "done", "add a task".
///
/// Voice verbs are ambiguous — "done" could close a task or a procedure step — so this resolves
/// against the active task first, falls back to the latest recommendation when nothing is running,
/// and **says out loud what it changed**. A confirmation the technician can contradict is the only
/// safe way to run a state machine by voice.
@MainActor
final class TaskTool: NativeTool {
    let name = "task"
    let description = """
    Move a task on the active Field Assist job when the technician decides something. Pass 'verb': \
    'accept' ("do it", "yes, do that") starts the recommendation and its procedure if it names \
    one; 'decline' ("skip that", "no") and 'defer' ("later", "next visit") keep it on the record as \
    recommended-but-not-done; 'start' picks up a task accepted earlier; 'done' closes the task the \
    technician is working on, with 'completion_note' for what they said they did ("replaced the \
    ignitor, 47 ohms before") — only once they have said the work is done: a reading or a finding \
    is not a repair, and 'done' is refused until they say so; 'abandon' gives one up; 'add' with \
    'title' records work the technician did or started ("add a task: cleaned the condensate trap"). \
    Use 'plan' with 'title' to put work the technician intends to do on the Work list ("I'm going to \
    replace the ignitor"). Call it also when they confirm their plan after you clarified what they \
    meant ("Correct" to "You're going to replace the ignitor?"). A plan is queued without starting \
    it or marking it done. Use the tool before replying about the planned work. Work already on \
    the job is not added twice. Omit 'task_id' and the verb applies to the task in progress, or to the latest \
    recommendation when none is running. 'done' and 'abandon' change nothing when it isn't clear which \
    task is meant: ask, then pass its title. Pass 'read_back' to hear the whole job so far. Repeat the \
    confirmation this returns to the technician. Requires an active session.
    """
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "verb": [
                "type": "string",
                "enum": ["accept", "decline", "defer", "start", "done", "abandon", "add", "plan"],
                "description": "What the technician decided."
            ],
            "task_id": [
                "type": "string",
                "description": "The task to move. Omit to use the task in progress, or the latest recommendation."
            ],
            "title": [
                "type": "string",
                "description": "For 'add': what the technician did or is doing. For 'plan': what they intend to do."
            ],
            "why": [
                "type": "string",
                "description": "For 'add': why, when the technician says."
            ],
            "completion_note": [
                "type": "string",
                "description": "For 'done' / 'abandon': what the technician said they did, in their words."
            ],
            "verified": [
                "type": "boolean",
                "description": "For 'done': true only when the technician says the check the fix waits on passed (a retest). Closing a 'Verify: …' task needs it."
            ],
            "read_back": [
                "type": "boolean",
                "description": "Read the whole job back: equipment, tasks by status with their evidence, parts, pages verified and time."
            ]
        ],
        "required": [] as [String]
    ]

    /// Session to act on; nil means the shared service. Injectable for tests.
    private let injectedSession: FieldSessionService?
    /// The technician's words this turn, read at execution time. Nil (nothing spoken or typed)
    /// leaves the completion gate out of the way.
    private let currentUtterance: @MainActor () -> String?
    /// Which turn those words opened. Nil exactly when they are, as in a live session.
    private let currentTurn: @MainActor () -> Int?
    /// What the assistant said last, which a plain "yes" or "no" answers.
    private let previousReply: @MainActor () -> String?

    /// The last close this tool made, for telling a repeat of it from a close of other work.
    private struct LastClose {
        let turn: Int?
        let taskId: String
        let verb: String
        /// Every task's status straight after the close. One that has changed since, or is not
        /// here, was started or added after it, and a later close may be about that.
        let statuses: [String: FieldSession.Task.Status]
    }
    private var lastClose: LastClose?

    /// The tasks a turn's `done` asked about instead of closing. An answer in the very next turn
    /// settles it ("the trap", or a plain yes or no when there was only one), because the work was
    /// already said to be done.
    private struct OpenQuestion {
        let turn: Int
        let taskIds: Set<String>
        let said: String
    }
    private var openQuestion: OpenQuestion?

    /// The task this tool last said it started. `activeTask` is the newest task on the job, which
    /// an older one started after it is not.
    private var lastStartedId: String?

    init(sessionService: FieldSessionService? = nil,
         currentUtterance: @escaping @MainActor () -> String? = { TechnicianWords.current() },
         currentTurn: @escaping @MainActor () -> Int? = { TechnicianWords.currentTurn() },
         previousReply: @escaping @MainActor () -> String? = { TechnicianWords.previousReply() }) {
        self.injectedSession = sessionService
        self.currentUtterance = currentUtterance
        self.currentTurn = currentTurn
        self.previousReply = previousReply
    }

    private var session: FieldSessionService { injectedSession ?? .shared }

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't change a job task")
        guard Config.fieldAssistActive else {
            return "Field Assist is disabled. Enable it in Settings → Field Assist."
        }
        guard session.activeSession != nil else {
            return "No active Field Assist session. Start a session before recording work."
        }

        if (args["read_back"] as? Bool) == true, args["verb"] == nil {
            ActivityToolReporting.noRow()
            return readBack()
        }

        let verb = (args["verb"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch verb {
        case "add", "plan":
            return add(args: args, planned: verb == "plan")
        case "accept", "decline", "defer":
            return decide(verb: verb!, args: args)
        case "start":
            return start(args: args)
        case "done", "abandon":
            return close(verb: verb!, args: args)
        case nil, "":
            return "Say what to do with the task: accept, decline, defer, start, done, abandon, add, or plan."
        default:
            return "'\(verb!)' is not a task verb. Use accept, decline, defer, start, done, abandon, add, or plan."
        }
    }

    // MARK: - Verbs

    private func add(args: [String: Any], planned: Bool) -> String {
        let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else {
            return "Say what the task is — \"add a task: cleaned the condensate trap\"."
        }
        // The same work already on this unit is that task, not a second one: one repair reported
        // twice put two completed replacements on the report. Another unit's is its own work.
        let existing = session.activeSession.map { job in
            Self.tasks(naming: title, in: job.tasks.filter {
                $0.status != .declined && $0.status != .abandoned && job.belongsToCurrentEquipment($0)
            })
        } ?? []
        if existing.count > 1 {
            return Self.couldBe(existing, title: title) + " Nothing was added or started. Ask the technician which "
                + "one they mean, then use its title as task_id. If it is none of them, add it with its own number."
        }
        if let existing = existing.first {
            if !planned { return sameWork(existing) }
            guard existing.status == .recommended else {
                return "'\(existing.title)' is already on this job (\(existing.status.rawValue))."
            }
            do {
                _ = try session.decideTask(id: existing.id, decision: .accept, startImmediately: false)
                ActivityToolReporting.title("Accepted a job task")
                return "Queued \(existing.title) in Work. Say 'start' when you get to it."
            } catch {
                return error.localizedDescription
            }
        }
        do {
            let task = try session.addOperatorTask(
                title: title,
                why: (args["why"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                startImmediately: !planned)
            if !planned { lastStartedId = task.id }
            ActivityToolReporting.title("Added a task to the job")
            if planned { return "Added \(task.title) to Work as planned. Say 'start' when you get to it." }
            return "Added \(task.title) to the job and started it. Nobody recommended this one — "
                + "it is recorded as the technician's own. Say 'done' when it is finished."
        } catch {
            return error.localizedDescription
        }
    }

    /// The task already on the job that `title` names, or each one it could be.
    static func tasks(naming title: String, in tasks: [FieldSession.Task]) -> [FieldSession.Task] {
        TaskTitleMatch.matches(title, in: tasks.map(\.title)).map { tasks[$0] }
    }

    /// "'Replace the zone valve' could be 'Replace the zone 1 valve' (done) or …, already on this job."
    static func couldBe(_ tasks: [FieldSession.Task], title: String) -> String {
        "'\(title)' could be " + tasks.map { "'\($0.title)' (\(words($0.status)))" }.joined(separator: " or ")
            + ", already on this job."
    }

    private func decide(verb: String, args: [String: Any]) -> String {
        guard let task = resolveTask(args: args) else {
            return "There is no recommendation waiting on this job. Name the task, or ask me to look something up first."
        }
        let decision: FieldSessionService.TaskDecision = verb == "accept" ? .accept
            : (verb == "decline" ? .decline : .defer_)
        do {
            let result = try session.decideTask(id: task.id, decision: decision)
            if result.task.status == .inProgress { lastStartedId = result.task.id }
            switch decision {
            case .decline:
                ActivityToolReporting.title("Declined a job task")
                return "Declined \(result.task.title). It stays on the record as recommended and not done."
            case .defer_:
                ActivityToolReporting.title("Put off a job task")
                return "Deferred \(result.task.title). It stays on the record for the next visit."
            case .accept:
                ActivityToolReporting.title("Accepted a job task")
                var lines = ["Accepted \(result.task.title)."]
                if let step = result.procedureStep {
                    lines.append("Starting \(result.task.procedureId ?? "the procedure"): \(step.title). \(step.instruction)")
                    lines.append("The procedure's outcome will close this task.")
                } else if let problem = result.procedureProblem {
                    lines.append("The procedure did not start: \(problem) Work through it yourself and say 'done' when finished.")
                } else if result.task.status == .accepted {
                    lines.append("Another task is still in progress, so this one is queued. Say 'start' when you get to it.")
                } else {
                    lines.append("It is the task in progress now — readings, photos and pages go on it. Say 'done' when finished.")
                }
                if let note = result.task.safetyNote, !note.isEmpty {
                    lines.insert("Safety first: \(note).", at: 1)
                }
                return lines.joined(separator: " ")
            }
        } catch {
            return error.localizedDescription
        }
    }

    private func start(args: [String: Any]) -> String {
        let named = (args["task_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = (named?.isEmpty == false)
            ? resolveTask(args: args)
            : (session.activeSession?.nextStartable ?? session.latestRecommendation)
        guard let task = resolved else {
            return "There is nothing waiting to start on this job."
        }
        do {
            let started = try session.startTask(id: task.id)
            lastStartedId = started.id
            // One already in progress carries on as it was.
            if task.status != .inProgress { ActivityToolReporting.title("Started a job task") }
            return "Started \(started.title). Readings, photos and pages go on it from here."
        } catch {
            return error.localizedDescription
        }
    }

    private func close(verb: String, args: [String: Any]) -> String {
        let target = closeTarget(verb: verb, args: args)
        if let reply = repeatedClose(verb: verb, args: args, candidates: target.candidates) { return reply }
        guard case .task(let task) = target else {
            if verb == "done", !target.candidates.isEmpty { ask(about: target.candidates) }
            return reply(to: target, verb: verb)
        }
        let note = (args["completion_note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let verified = (args["verified"] as? Bool) ?? false
        // One already closed says so below: the refusal tells the model to close it once the
        // technician says it is finished, which invites a question about work already done.
        if verb == "done", task.status.isOpen, let refusal = completionRefusal(task: task, verified: verified) {
            return refusal
        }
        do {
            let closed = verb == "done"
                ? try session.completeTask(id: task.id, note: note, confirmed: verified)
                : try session.abandonTask(id: task.id, note: note)
            ActivityToolReporting.title(verb == "done" ? "Finished a job task" : "Dropped a job task")
            openQuestion = nil
            if let job = session.activeSession {
                lastClose = LastClose(turn: currentTurn(), taskId: closed.id, verb: verb,
                                      statuses: Dictionary(job.tasks.map { ($0.id, $0.status) },
                                                           uniquingKeysWith: { first, _ in first }))
            }
            var line = verb == "done" ? "Closed \(closed.title) as done." : "Marked \(closed.title) abandoned."
            // A fix whose check is still owed is done, not resolved (Plan GB P3).
            if verb == "done", let owed = session.activeSession?.openVerifications
                .first(where: { $0.verification == closed.verification && $0.id != closed.id }) {
                line += " '\(owed.title)' stays open until the technician confirms it. "
                    + VerificationRequirement.notYetVerified
            }
            if let note, !note.isEmpty { line += " Noted: \(note)." }
            if !closed.parts.isEmpty {
                line += " Parts on it: " + closed.parts.map(\.number).joined(separator: ", ") + "."
            }
            return line
        } catch {
            return error.localizedDescription
        }
    }

    /// What to say instead of closing anything when this call only repeats the last close, or nil
    /// to carry on.
    ///
    /// With no task named, a second `done` in the turn went on to the next open task, and the words
    /// that closed the first often passed for that one too: "I replaced the igniter" closed a
    /// recommended "Replace the flame sensor", and "that's done" closed anything. Now a second
    /// close needs the other task named, unless that task was added or started since. A task named
    /// by its id or its own title is never a repeat, and nor is the `verified` close of the check
    /// the last close left owed.
    ///
    /// A live session has no turn to compare. The same untouched task still has to be named there,
    /// but nothing says the call was a repeat, because it may be a later turn's.
    private func repeatedClose(verb: String, args: [String: Any],
                               candidates: [FieldSession.Task]) -> String? {
        let turn = currentTurn()
        guard let last = lastClose, last.verb == verb, last.turn == turn, let job = session.activeSession,
              let closed = session.task(id: last.taskId), closed.status == last.statuses[closed.id]
        else { return nil }
        let named = (args["task_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let verified = (args["verified"] as? Bool) ?? false
        let others = candidates.filter { $0.id != closed.id }
        if others.isEmpty {
            if candidates.isEmpty, !named.isEmpty, !TaskTitleMatch.isSameWork(named, closed.title) { return nil }
        } else {
            let sameTitle = named.lowercased() == closed.title.lowercased()
            if !named.isEmpty, !sameTitle { return nil }
            if others.contains(where: { last.statuses[$0.id] != $0.status }) { return nil }
            if verified, others.count == 1, others[0].isVerificationTask,
               others[0].verification == closed.verification { return nil }
        }
        guard turn != nil else {
            guard others.count == 1, let other = others.first, named.isEmpty else { return nil }
            return "Nothing changed: no task was named, and '\(other.title)' was already on this job "
                + "(\(Self.words(other.status))) when '\(closed.title)' was closed. If the technician means "
                + "'\(other.title)', call '\(verb)' with its title as task_id."
        }
        var line = "'\(closed.title)' is already \(Self.words(closed.status)): it was closed earlier this turn. "
            + "This call changed nothing. "
        line += verb == "done" ? "Do not ask whether it was finished." : "It was given up, not done."
        let owed = job.openVerifications.filter { $0.id != closed.id }
        if !owed.isEmpty {
            line += " Still to verify: " + owed.map(\.title).joined(separator: "; ") + ". "
                + VerificationRequirement.notYetVerified
                + " When they say a check passed, call 'done' with its title as task_id and verified true."
        }
        let open = job.tasks.filter { task in
            task.status.isOpen && job.belongsToCurrentEquipment(task) && !owed.contains { $0.id == task.id }
        }
        if !open.isEmpty {
            line += " Still open: " + open.map { "'\($0.title)' (\(Self.words($0.status)))" }.joined(separator: ", ")
                + ". If the technician said the same of one of these, call '\(verb)' with its title as task_id."
        }
        return line
    }

    private static func words(_ status: FieldSession.Task.Status) -> String {
        status.rawValue.replacingOccurrences(of: "_", with: " ")
    }

    /// Why `done` may not close `task` on what the technician said this turn, or nil when it may.
    ///
    /// A check closes on the technician saying it passed; any other task on them saying the work
    /// is done, in words that don't name a different task's part instead. The note the model
    /// writes is not evidence — it wrote "Replaced hot-surface ignitor" for a technician who had
    /// only measured one. Nor is the task it names.
    private func completionRefusal(task: FieldSession.Task, verified: Bool) -> String? {
        guard let said = technicianWords, !answersTheQuestion(said, task),
              !isTheWorkFirstSaid(said, task) else { return nil }
        if task.isVerificationTask || (verified && task.verification != nil) {
            guard !TaskCompletionStatement.statesPassedCheck(said) else { return nil }
            return "Not closed: the technician has not said '\(task.title)' passed. Ask how the "
                + "check went, and close it with verified true when they say it passed. "
                + VerificationRequirement.notYetVerified
        }
        guard TaskCompletionStatement.states(said, completing: task.title) else {
            return "Not closed: the technician has not said '\(task.title)' is done — what they said "
                + "is not a finished repair. It stays \(task.status.rawValue). Close it when they tell "
                + "you the work is finished, in their words."
        }
        return otherWorkRefusal(task: task, said: said)
    }

    /// Why words that do say something is finished don't say `task` is: they name another task's
    /// part, or a part that isn't in the title. For the task in progress, only its own verb said of
    /// a different part counts: "that's done" and "fixed the leak" are about the work in hand.
    private func otherWorkRefusal(task: FieldSession.Task, said: String) -> String? {
        guard let job = session.activeSession else { return nil }
        let rest = job.tasks.filter { $0.id != task.id && job.belongsToCurrentEquipment($0) }
        let open = rest.filter(\.status.isOpen)
        let reading = StatedWork.read(said, titles: [task.title] + open.map(\.title))
        if reading.named.contains(0) { return nil }
        let running = task.status == .inProgress
        var others = reading.named.sorted().map { open[$0 - 1] }
        if others.isEmpty, running {
            // "I replaced the igniter", once the igniter is closed, is not about this one.
            let done = rest.filter { $0.status == .done }
            let earlier = StatedWork.read(said, titles: [task.title] + done.map(\.title))
            others = earlier.named.sorted().map { done[$0 - 1] }
        }
        if !others.isEmpty {
            ask(about: [task] + others.filter(\.status.isOpen))
            return "Not closed: what the technician said names " + list(others, in: job)
                + ", not '\(task.title)'. It stays \(Self.words(task.status)). Close the task they named. "
                + "If it isn't clear, ask which one is finished."
        }
        guard (running ? reading.ownVerbOfOther : reading.namesOther).contains(0) else { return nil }
        ask(about: [task])
        return reply(to: .otherWork([task]), verb: "done")
    }

    private var technicianWords: String? {
        guard let said = currentUtterance()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !said.isEmpty else { return nil }
        return said
    }

    private func ask(about tasks: [FieldSession.Task]) {
        guard let turn = currentTurn(), let said = technicianWords else { return }
        let earlier = openQuestion?.turn == turn ? openQuestion?.taskIds ?? [] : []
        openQuestion = OpenQuestion(turn: turn, taskIds: earlier.union(tasks.map(\.id)), said: said)
    }

    /// Last turn's question. A turn the app counts twice, or answers itself, misses it, and the
    /// technician is asked again.
    private var lastTurnsQuestion: OpenQuestion? {
        guard let question = openQuestion, currentTurn() == question.turn + 1 else { return nil }
        return question
    }

    /// Whether `said` is this turn's answer to last turn's question and means `task`, when the
    /// words that raised the question already said its kind of work was finished.
    private func answersTheQuestion(_ said: String, _ task: FieldSession.Task) -> Bool {
        guard let question = lastTurnsQuestion, question.taskIds.contains(task.id) else { return false }
        let finished = task.isVerificationTask
            ? TaskCompletionStatement.statesPassedCheck(question.said)
            : TaskCompletionStatement.states(question.said, completing: task.title)
        guard finished else { return false }
        let others = question.taskIds.subtracting([task.id]).compactMap { session.task(id: $0)?.title }
        return StatedWork.answers(said, title: task.title, others: others)
            || (StatedWork.isPlainYes(said) && onlyTaskAsked(in: question)?.id == task.id)
    }

    /// Whether last turn's words said `task` was finished, and this turn's answer says the task
    /// asked about wasn't what they meant: "I replaced the flame sensor", "did you mean the
    /// igniter?", "no". The sensor, once added, is then the work they said was done.
    private func isTheWorkFirstSaid(_ said: String, _ task: FieldSession.Task) -> Bool {
        guard let question = lastTurnsQuestion, !question.taskIds.contains(task.id),
              !task.isVerificationTask else { return false }
        let asked = question.taskIds.compactMap { session.task(id: $0)?.title }
        guard StatedWork.read(question.said, titles: [task.title] + asked).stated == [0] else { return false }
        return StatedWork.answers(StatedWork.withoutOpeningNo(said), title: task.title, others: asked)
            || (StatedWork.isPlainNo(said) && onlyTaskAsked(in: question) != nil)
    }

    /// The one task a plain yes or no is about: the only one the tool asked about, on this unit, in
    /// a reply that ended by asking whether it was finished.
    private func onlyTaskAsked(in question: OpenQuestion) -> FieldSession.Task? {
        guard question.taskIds.count == 1, let id = question.taskIds.first, let task = session.task(id: id),
              !task.isVerificationTask, session.activeSession?.belongsToCurrentEquipment(task) == true,
              let reply = previousReply(),
              StatedWork.asksIfFinished(reply, title: task.title, said: question.said) else { return nil }
        return task
    }

    /// What `add` says when the work is already on the job — and, when that task is still open,
    /// what it did with it instead.
    private func sameWork(_ existing: FieldSession.Task) -> String {
        switch existing.status {
        case .done:
            return "'\(existing.title)' is already on this job as done, so it was not added again. "
                + "Nothing changed."
        case .inProgress:
            return "'\(existing.title)' is already on this job and in progress, so it was not added "
                + "again. Say 'done' on it when the technician says it is finished."
        default:
            do {
                let started = try session.startTask(id: existing.id)
                lastStartedId = started.id
                ActivityToolReporting.title("Started a job task")
                return "'\(started.title)' was already on this job, so it was started rather than "
                    + "added again. Say 'done' on it when the technician says it is finished."
            } catch {
                return error.localizedDescription
            }
        }
    }

    private func readBack() -> String {
        guard let record = session.workRecord() else {
            return "No active Field Assist session."
        }
        return record.summary
    }

    // MARK: - Resolution

    /// The task a deciding verb or `start` names, or the latest recommendation when none is named.
    private func resolveTask(args: [String: Any]) -> FieldSession.Task? {
        if let id = (args["task_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !id.isEmpty {
            return session.task(id: id) ?? session.activeSession?.tasks.first {
                $0.title.lowercased() == id.lowercased()
            }
        }
        // "The retest passed": the check still owed, when nothing else is named (Plan GB P3).
        if (args["verified"] as? Bool) == true, let owed = session.activeSession?.openVerifications.last {
            return owed
        }
        return session.latestRecommendation ?? session.activeTask
    }

    /// What a closing verb is about. Only `.task` may close anything.
    private enum CloseTarget {
        case task(FieldSession.Task)
        /// It could be any of these.
        case unclear([FieldSession.Task])
        /// The words name work that none of these is.
        case otherWork([FieldSession.Task])
        /// Only another unit has it.
        case onAnotherUnit([FieldSession.Task])
        /// No task has the title given.
        case unknownTitle(String)
        case nothing

        var candidates: [FieldSession.Task] {
            switch self {
            case .task(let task): return [task]
            case .unclear(let tasks), .otherWork(let tasks), .onAnotherUnit(let tasks): return tasks
            case .unknownTitle, .nothing: return []
            }
        }
    }

    /// Closing writes work down as finished, so this never picks between tasks on a guess. A title
    /// means the task on this unit; another unit's needs its id. With nothing named, it is the one
    /// task the technician's words name, then the task in progress, then the only one waiting.
    private func closeTarget(verb: String, args: [String: Any]) -> CloseTarget {
        guard let job = session.activeSession else { return .nothing }
        let named = (args["task_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !named.isEmpty { return namedTarget(named, in: job) }

        let open = job.tasks.filter { $0.status.isOpen && job.belongsToCurrentEquipment($0) }
        if (args["verified"] as? Bool) == true,
           let check = owedCheck(in: job, openHere: open) { return check }

        let said = verb == "done" ? technicianWords : nil
        let reading = said.map { StatedWork.read($0, titles: open.map(\.title)) } ?? StatedWork.Reading()
        if let said {
            let answered = open.filter { answersTheQuestion(said, $0) }
            if answered.count == 1 { return .task(answered[0]) }
            let stated = reading.stated.sorted().map { open[$0] }
            if let task = stated.last(where: { $0.status == .inProgress }) ?? stated.last { return .task(task) }
        }
        let contested = reading.contested.sorted().map { open[$0] }
        if let active = session.activeTask {
            if !contested.isEmpty, !contested.contains(active) { return .unclear(contested) }
            if let started = open.first(where: { $0.id == lastStartedId }), started.status == .inProgress,
               started.id != active.id { return .unclear([started, active]) }
            return .task(active)
        }
        if !contested.isEmpty { return .unclear(contested) }

        guard let said else {
            if open.count > 1 { return .unclear(open) }
            return session.latestRecommendation.map { .task($0) } ?? .nothing
        }
        let finished = open.indices.filter { TaskCompletionStatement.states(said, completing: open[$0].title) }
        guard !finished.isEmpty else { return session.latestRecommendation.map { .task($0) } ?? .nothing }
        let possible = finished.filter { !reading.namesOther.contains($0) }
        if possible.isEmpty { return .otherWork(finished.map { open[$0] }) }
        return possible.count == 1 ? .task(open[possible[0]]) : .unclear(possible.map { open[$0] })
    }

    private func namedTarget(_ named: String, in job: FieldSession) -> CloseTarget {
        if let task = session.task(id: named) { return .task(task) }
        let titled = job.tasks.filter { $0.title.lowercased() == named.lowercased() }
        guard !titled.isEmpty else { return .unknownTitle(named) }
        let here = titled.filter(job.belongsToCurrentEquipment)
        let open = here.filter(\.status.isOpen)
        if open.count > 1 { return .unclear(open) }
        if let task = open.first { return .task(task) }
        guard let closed = here.last else { return .onAnotherUnit(titled) }
        // Finished here and still open elsewhere: the title alone can't say which is meant.
        let elsewhere = titled.filter { $0.status.isOpen }
        return elsewhere.isEmpty ? .task(closed) : .unclear([closed] + elsewhere)
    }

    /// The check "it passed" is about, when no task is named: this unit's, and the last fix's when
    /// there is more than one. Nil when none is owed here and the words finish other work that is
    /// open here.
    private func owedCheck(in job: FieldSession, openHere: [FieldSession.Task]) -> CloseTarget? {
        let owed = job.openVerifications
        let here = owed.filter(job.belongsToCurrentEquipment)
        guard here.count > 1 else {
            if let check = here.first { return .task(check) }
            let finishesWorkHere = technicianWords.map { said in
                openHere.contains { TaskCompletionStatement.states(said, completing: $0.title) }
            } ?? false
            return owed.isEmpty || finishesWorkHere ? nil : .onAnotherUnit(owed)
        }
        if let said = technicianWords {
            let answered = here.filter { answersTheQuestion(said, $0) }
            if answered.count == 1 { return .task(answered[0]) }
        }
        if let last = lastClose, last.turn == currentTurn(), let closed = session.task(id: last.taskId) {
            let left = here.filter { $0.isVerificationTask && $0.verification == closed.verification }
            if left.count == 1 { return .task(left[0]) }
        }
        return .unclear(here)
    }

    private func reply(to target: CloseTarget, verb: String) -> String {
        guard let job = session.activeSession else { return "No active Field Assist session." }
        let nothing = "Nothing is in progress on this job, so there is nothing to close. "
            + "Say \"add a task: …\" to record what you did."
        let tasks = target.candidates
        let byId = tasks.contains { needsId($0, among: tasks, in: job) }
        let how = "call '\(verb)' with its \(byId ? "id" : "title") as task_id"
            + (tasks.contains(where: \.isVerificationTask) ? " (and verified true for a check that passed)" : "")
        let addIt = verb == "done" ? " If it is other work, call 'add' with its title, then 'done'." : ""
        switch target {
        case .task, .nothing:
            return nothing
        case .unclear:
            return "Nothing changed: it isn't clear which task this is. It could be " + list(tasks, in: job)
                + ". Ask the technician which one they mean, then \(how)."
        case .otherWork:
            return "Nothing changed: what the technician said doesn't name " + list(tasks, in: job) + "."
                + addIt + " If they may mean \(tasks.count == 1 ? "this task" : "one of these"), ask only "
                + "whether they finished it, using its title, and \(how) once they say so."
        case .onAnotherUnit:
            return "Nothing changed: this unit has no such task. On another unit: " + list(tasks, in: job)
                + ". If the technician means that one, \(how)." + addIt
        case .unknownTitle(let title):
            let open = job.tasks.filter { $0.status.isOpen && job.belongsToCurrentEquipment($0) }
            guard !open.isEmpty else {
                return "Nothing changed: there is no task called '\(title)' on this job, and nothing is open "
                    + "on this unit." + addIt
            }
            return "Nothing changed: there is no task called '\(title)' on this job. Open on this unit: "
                + list(open, in: job) + ". If the technician means one of these, call '\(verb)' with its "
                + "title as task_id." + addIt
        }
    }

    private func list(_ tasks: [FieldSession.Task], in job: FieldSession) -> String {
        tasks.map { task in
            var line = "'\(task.title)' (\(Self.words(task.status))"
            if !job.belongsToCurrentEquipment(task) { line += ", another unit" }
            if needsId(task, among: tasks, in: job) { line += ", id \(task.id)" }
            return line + ")"
        }.joined(separator: ", ")
    }

    private func needsId(_ task: FieldSession.Task, among tasks: [FieldSession.Task], in job: FieldSession) -> Bool {
        !job.belongsToCurrentEquipment(task)
            || tasks.contains { $0.id != task.id && $0.title.lowercased() == task.title.lowercased() }
    }
}
