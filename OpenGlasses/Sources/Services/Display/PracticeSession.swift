import Combine
import Foundation

/// Plan NT P2: a practice run as the phone page shows it and as the lens's task card drives it.
/// The card, its buttons and its spoken words are the ones a real procedure uses.
@MainActor
final class PracticeSession: ObservableObject, HUDTaskSource {
    @Published private(set) var run: PracticeRun?
    private let procedure: Procedure

    init(_ procedure: Procedure) {
        self.procedure = procedure
        run = PracticeRun(procedure)
    }

    static let retryId = "practice.retry"
    static let revisitId = "practice.revisit"

    func restart() { run = PracticeRun(procedure) }

    // MARK: - HUDTaskSource

    var title: String { procedure.title }
    var next: HUDStep? { nil }
    var changes: AnyPublisher<Void, Never> { objectWillChange.map { _ in () }.eraseToAnyPublisher() }

    var current: HUDStep? {
        guard let run else { return nil }
        switch run.phase {
        case .step:
            guard let step = run.step else { return nil }
            return HUDStep(index: 0, total: nil, title: step.title, instruction: step.instruction,
                           safetyNote: step.safetyNote, icon: .navigation, video: HUDVideo.playable(step.videoURL))
        case .question:
            return HUDStep(index: 0, total: nil, title: String(localized: "Check yourself"),
                           instruction: run.check?.question)
        case .wrong:
            return HUDStep(index: 0, total: nil, title: String(localized: "Not that one"),
                           instruction: run.check?.hint)
        case .passed:
            return HUDStep(index: 0, total: nil, title: String(localized: "That's right"),
                           instruction: run.check?.explanation, icon: .success)
        case .finished:
            return nil
        }
    }

    var choices: [HUDChoice] {
        guard let run else { return [] }
        switch run.phase {
        case .step:
            return run.routes.map { HUDChoice(id: $0.id, label: $0.condition) }
        case .question:
            return (run.check?.options ?? []).map { HUDChoice(id: $0.id, label: $0.label) }
        case .wrong:
            return [HUDChoice(id: Self.retryId, label: String(localized: "Try again")),
                    HUDChoice(id: Self.revisitId, label: String(localized: "Look at the step again"))]
        case .passed, .finished:
            return []
        }
    }

    func complete() async { run?.advance() }
    func skip() async { run?.advance() }
    func back() async { run?.back() }
    func choose(_ id: String) async { pick(id) }

    /// One of `choices`, from the phone or the lens.
    func pick(_ id: String) {
        guard var run else { return }
        switch run.phase {
        case .step: run.take(route: id)
        case .question: run.answer(id)
        case .wrong where id == Self.retryId: run.advance()
        case .wrong where id == Self.revisitId: run.revisit()
        case .wrong, .passed, .finished: return
        }
        self.run = run
    }
}
