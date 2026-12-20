import Foundation

/// A read that can block for as long as another process likes, made safe to ask for: it runs on a
/// thread of its own, one at a time, and the caller waits no longer than `limit`.
///
/// A read that outlives its limit cannot be cancelled, only left behind. While it is still out
/// (`isStuck`) no second one is started and callers are told at once, so a service that never
/// answers costs one parked thread, not one per question. The late answer, if it comes, is dropped
/// and clears the state.
@MainActor
final class BoundedBlockingRead<Value: Sendable> {

    private let queue: DispatchQueue
    private let limit: Duration
    private let onStuck: () -> Void
    private let work: @Sendable () -> Value

    private var waiters: [UUID: CheckedContinuation<Value?, Never>] = [:]
    private var inFlight = false
    /// A read went past its limit and has still not come back.
    private(set) var isStuck = false

    init(label: String, limit: Duration, onStuck: @escaping () -> Void = {},
         work: @escaping @Sendable () -> Value) {
        self.queue = DispatchQueue(label: label, qos: .userInitiated)
        self.limit = limit
        self.onStuck = onStuck
        self.work = work
    }

    /// What the read returned, or nil when it did not answer within the limit. Callers that ask
    /// while a read is out share its answer.
    func value() async -> Value? {
        guard !isStuck else { return nil }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            waiters[id] = continuation
            startIfNeeded()
            let limit = self.limit
            Task { @MainActor in
                try? await Task.sleep(for: limit)
                self.giveUp(id)
            }
        }
    }

    private func startIfNeeded() {
        guard !inFlight else { return }
        inFlight = true
        let work = self.work
        queue.async {
            let value = work()
            Task { @MainActor in self.finished(value) }
        }
    }

    private func finished(_ value: Value) {
        inFlight = false
        isStuck = false
        let waiting = waiters
        waiters = [:]
        for continuation in waiting.values { continuation.resume(returning: value) }
    }

    private func giveUp(_ id: UUID) {
        guard let continuation = waiters.removeValue(forKey: id) else { return }
        if !isStuck {
            isStuck = true
            onStuck()
        }
        continuation.resume(returning: nil)
    }
}
