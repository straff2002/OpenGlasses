import UIKit

/// Opens another app by link and says whether it opened, for the tools whose whole work is that.
/// iOS refuses while Avenkin isn't in front, or when nothing installed takes the link, and a tool
/// that didn't ask said a message was opened when nothing was.
@MainActor
struct AppLinkOpener {
    /// Whether an installed app takes this link. iOS answers only for the schemes listed in
    /// `LSApplicationQueriesSchemes`.
    var canOpen: @MainActor (URL) -> Bool
    /// Opens the link; false when iOS refused it.
    var open: @MainActor (URL) async -> Bool

    static let live = AppLinkOpener(
        canOpen: { UIApplication.shared.canOpenURL($0) },
        open: { url in
            await withCheckedContinuation { continuation in
                UIApplication.shared.open(url, options: [:]) { continuation.resume(returning: $0) }
            }
        })

    /// Opens a call link. iOS asks the wearer to tap Call and may not answer until they do, so this
    /// waits only `answerWait`: false is a refusal, which comes at once, and nil is no answer yet.
    func openCall(_ url: URL, answerWait: Duration = .seconds(2)) async -> Bool? {
        let open = self.open
        let (answers, waiting) = AsyncStream.makeStream(of: Bool?.self)
        Task { @MainActor in waiting.yield(await open(url)) }
        let timer = Task {
            try? await Task.sleep(for: answerWait)
            waiting.yield(nil)
        }
        defer {
            timer.cancel()
            waiting.finish()
        }
        for await answer in answers { return answer }
        return nil
    }
}
