import Foundation

/// Manages x-callback-url results from Siri Shortcuts.
/// When a shortcut runs via x-callback-url and finishes, it redirects back
/// to openglasses://shortcut-result with the output. This manager bridges
/// the async gap between the URL open and the callback.
///
/// The return leg is an `openglasses://` deep link, which any app on the device can open — so
/// without a check another app could answer a pending `run_shortcut` with text of its choosing
/// while the real shortcut was still running, and that text would be handed to the model as the
/// tool's result. The app therefore mints a fresh token per invocation, stamps it on the three
/// callback URLs it gives to Shortcuts, and accepts a callback only if it carries that token.
/// Unlike [[DeepLinkTrust]]'s app-group secret this one is per-call and burned on use, so a
/// captured callback URL can't be replayed against a later invocation.
@MainActor
class ShortcutCallbackManager {
    static let shared = ShortcutCallbackManager()

    /// What a Shortcut that finished and returned nothing is reported as.
    nonisolated static let finishedWithoutOutput = "Shortcut completed successfully."

    /// Query item carrying the per-invocation token.
    static let queryName = "cb"

    private var pendingToolName: String?
    private var pendingToken: String?
    private var continuation: CheckedContinuation<Reply?, Never>?

    /// A fresh callback token. 128 bits, URL-safe: it rides *unencoded* inside the outer
    /// `shortcuts://x-callback-url` query, so the alphabet must avoid `&`, which is a delimiter
    /// there. Base64url with the padding stripped satisfies that.
    static func makeCallbackToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max) }
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The token carried by a callback URL, if any. Pure — testable without a live callback.
    static func token(in url: URL) -> String? {
        guard let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == queryName })?.value, !value.isEmpty else {
            return nil
        }
        return value
    }

    /// Whether `url` is the answer to the invocation that minted `expected`.
    static func isMatchingCallback(url: URL, expected: String?) -> Bool {
        guard let expected, !expected.isEmpty, let presented = token(in: url) else { return false }
        return DeepLinkTrust.constantTimeEquals(presented, expected)
    }

    /// Mark that we're waiting for a shortcut result, and which token will authenticate it.
    func setPending(toolName: String, callbackToken: String) {
        pendingToolName = toolName
        pendingToken = callbackToken
    }

    /// Drop a pending call that never started (Shortcuts didn't open), if it is still the one
    /// pending.
    func cancelPending(callbackToken: String) {
        guard pendingToken == callbackToken else { return }
        resume(with: nil)
    }

    /// Wait for the shortcut to callback. Returns the output text or nil on timeout.
    ///
    /// One call is pending at a time. A newer call replaces the older one's token in
    /// `setPending`, so the older one can no longer be answered: its wait ends now with nil rather
    /// than being left unresumed. Each timeout ends only the wait it was set for.
    func waitForResult(timeout: TimeInterval = 30) async -> String? {
        await waitForReply(timeout: timeout)?.text
    }

    /// What came back from a Shortcut, and how it said it ended.
    struct Reply: Equatable, Sendable {
        enum Ending: Equatable, Sendable {
            case finished
            case cancelled
            /// Stopped on an error. `reason` is what Shortcuts gave, raw and unframed: text from
            /// outside, which must be framed before a model reads it. Nil when it gave none.
            case failed(reason: String?)
        }

        /// Finished: the Shortcut's output, or a fixed line when it gave none. Cancelled or failed:
        /// the app's own fixed line, never the Shortcut's words.
        let text: String
        let ending: Ending

        var finished: Bool { ending == .finished }
    }

    /// `waitForResult`, with how the Shortcut ended.
    func waitForReply(timeout: TimeInterval = 30) async -> Reply? {
        let token = pendingToken
        return await withCheckedContinuation { cont in
            if let superseded = self.continuation {
                self.continuation = nil
                superseded.resume(returning: nil)
            }
            self.continuation = cont

            // Timeout
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if self.continuation != nil, self.pendingToken == token {
                    self.resume(with: nil)
                }
            }
        }
    }

    /// Called when the app receives a callback URL from a shortcut.
    /// URL format: openglasses://shortcut-result?cb=<token>&output=...
    /// or openglasses://shortcut-error?cb=<token>&errorMessage=...
    func handleCallback(url: URL) {
        guard Self.isMatchingCallback(url: url, expected: pendingToken) else {
            // Either nothing is pending, or this came from something other than the shortcut we
            // launched. Never resolve on it — whatever it carries becomes tool output the model
            // reads.
            PrivacyLog.deepLink(route: .shortcutCallback,
                                source: PrivacyToken("shortcuts"),
                                verdict: .untrusted)
            return
        }

        guard let reply = Self.reply(from: url) else { return }
        switch reply.ending {
        case .finished:
            // The output is whatever the shortcut produced — a calendar, a note, a query against
            // the wearer's own data — and it becomes tool output the model reads. Its length is
            // the only part of it a truncation or empty-result report needs.
            PrivacyLog.deepLink(route: .shortcutCallback, source: PrivacyToken("shortcuts"),
                                verdict: .handled, action: PrivacyToken("result"))
            PrivacyLog.toolRun(.succeeded, tool: "run_shortcut", characters: reply.text.count)

        case .cancelled:
            PrivacyLog.deepLink(route: .shortcutCallback, source: PrivacyToken("shortcuts"),
                                verdict: .handled, action: PrivacyToken("cancelled"))

        case .failed(let reason):
            // The reason is composed by the shortcut and routinely quotes the input it choked on,
            // so it is the same class as the result: its length only.
            PrivacyLog.deepLink(route: .shortcutCallback, source: PrivacyToken("shortcuts"),
                                verdict: .failed, action: PrivacyToken("error"))
            PrivacyLog.toolRun(.failed, tool: "run_shortcut", characters: reason?.count ?? 0,
                               detail: PrivacyToken("shortcutError"))
        }
        resume(with: reply)
    }

    /// What a callback URL says, or nil when its host is none of the three. It checks no token and
    /// touches nothing pending: `handleCallback` reads a URL only once its token has matched.
    nonisolated static func reply(from url: URL) -> Reply? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        switch url.host {
        case "shortcut-result":
            return Reply(text: value("output") ?? value("result") ?? finishedWithoutOutput,
                         ending: .finished)

        case "shortcut-cancel":
            return Reply(text: "Shortcut was cancelled.", ending: .cancelled)

        case "shortcut-error":
            // x-callback-url gives the reason for a failure in `errorMessage`; `result` belongs to
            // x-success. The other two are read only when it says nothing.
            let reason = ["errorMessage", "output", "result"].lazy.compactMap(value)
                .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return Reply(text: "Shortcut encountered an error.", ending: .failed(reason: reason))

        default:
            return nil
        }
    }

    /// Resolve the pending wait and burn the token, so the same callback URL can't be replayed
    /// against whatever invocation comes next.
    private func resume(with result: Reply?) {
        let pending = continuation
        clearPending()
        pending?.resume(returning: result)
    }

    private func clearPending() {
        continuation = nil
        pendingToolName = nil
        pendingToken = nil
    }
}
