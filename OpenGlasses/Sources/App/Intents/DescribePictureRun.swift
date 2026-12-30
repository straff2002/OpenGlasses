import AppIntents
import Foundation

/// One run of `DescribePictureIntent`: prepare the picture, ask the model with no tools and outside the
/// conversation, and tell the wearer once, aloud or as a notification.
enum DescribePictureRun {
    @MainActor
    static func run(_ picture: IntentFile) async throws -> String {
        let deadline = ContinuousClock.now + PictureDescription.timeout
        do {
            // Unpacking a screenshot takes a moment, so not on the main thread.
            let jpeg = try await Task.detached(priority: .userInitiated) {
                try PictureDescription.jpeg(from: picture.data)
            }.value
            let app = try await IntentSupport.awaitConnectedAppState()
            let reply = try await answer(to: jpeg, from: app.llmService, by: deadline)
            let description = try PictureDescription.description(from: reply)
            PrivacyLog.agent(.notifications, .taskCompleted, reason: PictureDescription.logReason,
                             characters: description.count)
            tell(description, app: app)
            return description
        } catch {
            PrivacyLog.agent(.notifications, .taskFailed, reason: PictureDescription.logReason,
                             error: SafeErrorSummary(error))
            throw error
        }
    }

    /// Stops waiting at `deadline`, while there is still time to say so.
    private static func answer(to jpeg: Data, from model: LLMService,
                               by deadline: ContinuousClock.Instant) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                try await model.describePicture(systemPrompt: PictureDescription.systemPrompt(),
                                                userText: PictureDescription.userText, jpeg: jpeg,
                                                maxTokens: PictureDescription.maxTokens)
            }
            group.addTask {
                try await Task.sleep(until: deadline, clock: .continuous)
                throw PictureDescription.Failure.failed
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw PictureDescription.Failure.failed }
            return first
        }
    }

    /// Aloud where the app may already speak unprompted, and as a notification everywhere else. The
    /// action doesn't wait for the voice: a description can outlast the time iOS gives it.
    @MainActor
    private static func tell(_ description: String, app: AppState) {
        guard app.maySpeakUnprompted else {
            return PictureDescription.postToCenter(PictureDescription.notification(for: description))
        }
        Task {
            let outcome = await app.speechService.speakReporting(description, source: .readAloud, mirrorToHUD: false)
            if AgentSpokenResult(outcome) == .notSaid {
                PictureDescription.postToCenter(PictureDescription.notification(for: description))
            }
        }
    }
}
