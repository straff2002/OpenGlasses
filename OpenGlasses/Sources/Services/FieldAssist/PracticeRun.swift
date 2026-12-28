import Foundation

/// Plan NT P2: one practice walk through a procedure, ending in its knowledge check.
///
/// Pure, and apart from the job on purpose. It holds no session, logger or task, so nothing done
/// here can reach a job's record or sign-off. Typed answers and the rules on branches are for real
/// readings: in practice the learner picks the route by its words.
struct PracticeRun: Equatable {
    enum Phase: Equatable {
        case step
        case question
        /// The option chosen was not the right one. The practice stays open.
        case wrong(optionId: String)
        /// Right. The explanation is showing.
        case passed
        case finished
    }

    let procedure: Procedure
    private(set) var phase: Phase = .step
    /// The steps walked, the current one last.
    private(set) var visited: [String]
    private(set) var wrongAnswers = 0

    /// Nil for a procedure with no steps.
    init?(_ procedure: Procedure) {
        guard let entry = procedure.entry else { return nil }
        self.procedure = procedure
        visited = [entry.id]
    }

    var step: Procedure.Step? { visited.last.flatMap { procedure.step(id: $0) } }
    var check: KnowledgeCheck? { procedure.askableCheck }

    /// The routes to choose between on this step. Empty when there is one way on.
    var routes: [Procedure.Branch] {
        guard phase == .step, let step, !step.terminal, step.branches.count > 1 else { return [] }
        return step.branches
    }

    var canGoBack: Bool {
        switch phase {
        case .step: return visited.count > 1
        case .question, .wrong: return true
        case .passed, .finished: return false
        }
    }

    /// The way on when there is only one. A step with a choice of routes, and the question itself,
    /// wait for a choice; after a wrong answer this asks again.
    mutating func advance() {
        switch phase {
        case .step:
            guard let step, routes.isEmpty else { return }
            if !step.terminal, let next = step.branches.first?.next ?? step.defaultNext {
                move(to: next)
            } else {
                phase = check == nil ? .finished : .question
            }
        case .question, .finished: return
        case .wrong: phase = .question
        case .passed: phase = .finished
        }
    }

    mutating func take(route id: String) {
        guard let branch = routes.first(where: { $0.id == id }) else { return }
        move(to: branch.next)
    }

    /// Grade a choice against the author's. Taken only while the question is showing, so a press
    /// that arrives twice is graded once.
    mutating func answer(_ optionId: String) {
        guard phase == .question, let check, check.options.contains(where: { $0.id == optionId }) else { return }
        if optionId == check.answer {
            phase = .passed
        } else {
            wrongAnswers += 1
            phase = .wrong(optionId: optionId)
        }
    }

    /// After a wrong answer: the step that teaches it, then on from there to the question again.
    /// With no step named, the last one.
    mutating func revisit() {
        guard case .wrong = phase else { return }
        if let id = check?.revisitStep {
            if let index = visited.lastIndex(of: id) {
                visited.removeSubrange((index + 1)...)
            } else {
                visited.append(id)
            }
        }
        phase = .step
    }

    mutating func back() {
        guard canGoBack else { return }
        switch phase {
        case .step: visited.removeLast()
        case .question: phase = .step
        case .wrong: phase = .question
        case .passed, .finished: return
        }
    }

    private mutating func move(to id: String) {
        guard procedure.step(id: id) != nil else { return }
        visited.append(id)
    }
}
