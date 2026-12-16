import Foundation
import UIKit

/// Stops an on-device MLX prefill between chunks when the app goes to the background.
///
/// iOS refuses GPU work from an app in the background, and MLX turns the refused work into a C++
/// exception that no Swift code can catch, so the app aborts. The token loop already stops
/// between tokens (`LocalLLMService.drainTokenStream`), but the prompt is prefilled before the
/// first token, inside `ModelContainer.generate` / `MLXLMCommon.generate`, in chunks of up to 512
/// tokens. A long prompt is many chunks and several seconds of GPU work with nothing watching the
/// app's state. That is where build 821 aborted: a conversation note's prefill (the backlog
/// that runs when the app comes to the front) still running after the phone was put away.
///
/// mlx-swift-lm calls `Task.checkCancellation()` before every prefill chunk
/// (`PrefillParameters.forEachChunk`). So the work runs in a task of its own, and that task is
/// cancelled the moment `didEnterBackgroundNotification` is posted, on the posting thread, so
/// the prefill stops before the next chunk is sent to the GPU. The cancellation then reaches the
/// caller as `LocalLLMError.backgrounded`, which callers already treat as "defer", not as a fault.
///
/// What this does not cover: a chunk already sent when the app leaves still runs, and so does the
/// short tail the library runs after the last chunk (one sync and the first token's forward).
/// That window is one chunk, not the whole prompt. A single-forward prefill (a photo turn) has
/// no chunk boundary to stop at, so only the entry check protects it.
enum LocalPrefillBackgroundGuard {

    /// Run `operation` (an MLX prefill and, for callers that drain inside it, the token loop) in a
    /// task that the app's move to the background cancels.
    ///
    /// - Parameters:
    ///   - notificationCenter: where `didEnterBackgroundNotification` is posted; tests pass their own.
    ///   - isBackgrounded: read once before the task starts. A caller that awaited anything since
    ///     its own entry check may already be in the background, and then nothing is started.
    ///   - stillPrefilling: read when the notification arrives. Return `false` once tokens are
    ///     flowing: from there the caller's token loop stops on its own and keeps the partial
    ///     reply, which a cancellation would throw away.
    ///   - operation: the GPU work.
    /// - Throws: `LocalLLMError.backgrounded` when the app was or went to the background and the
    ///   work stopped because of it; otherwise whatever `operation` throws, including the
    ///   `CancellationError` of a caller's own cancellation (a barge-in), unchanged.
    @MainActor
    static func run<T: Sendable>(
        notificationCenter: NotificationCenter = .default,
        isBackgrounded: () -> Bool = { UIApplication.shared.applicationState == .background },
        stillPrefilling: @escaping @Sendable () -> Bool = { true },
        operation: sending @escaping () async throws -> T
    ) async throws -> T {
        guard !isBackgrounded() else { throw LocalLLMError.backgrounded }

        let leftForBackground = LockedFlag()
        let work = Task { try await operation() }
        // Registered before this function next suspends. The notification is posted on the main
        // thread, which this actor holds until then, so it cannot arrive unobserved in between.
        // `queue: nil` runs the block synchronously as it is posted: the earliest moment there is.
        let observer = notificationCenter.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil
        ) { _ in
            leftForBackground.set()
            if stillPrefilling() { work.cancel() }
        }
        defer { notificationCenter.removeObserver(observer) }

        do {
            // A caller's own cancellation (a barge-in, a stopped turn) reaches the work too, as it
            // did when the prefill ran in the caller's task.
            return try await withTaskCancellationHandler {
                try await work.value
            } onCancel: {
                work.cancel()
            }
        } catch is CancellationError where leftForBackground.isSet && !Task.isCancelled {
            throw LocalLLMError.backgrounded
        }
    }
}
