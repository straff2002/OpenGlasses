import Foundation

/// Runs one piece of work at a time: a caller that arrives while it is going waits for it and gets
/// the same result, instead of starting it again.
///
/// Cancelling any caller cancels the shared work. A background wake that reaches its deadline has
/// to stop the run whoever started it.
@MainActor
final class SingleFlight<Value: Sendable> {
    private var inFlight: (id: UUID, task: Task<Value, Never>)?

    func run(_ work: @escaping @MainActor () async -> Value) async -> Value {
        if let inFlight { return await Self.value(of: inFlight.task) }
        let id = UUID()
        let task = Task { @MainActor in await work() }
        inFlight = (id, task)
        let value = await Self.value(of: task)
        if inFlight?.id == id { inFlight = nil }
        return value
    }

    private static func value(of task: Task<Value, Never>) async -> Value {
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
