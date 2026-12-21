import Foundation

/// Removes what "Sign in with Claude" left on the phone. The sign-in was removed on 2026-12-21:
/// Anthropic does not let other developers' apps offer a Claude.ai sign-in or send requests on a
/// subscription's credentials, so Claude is reached with an API key only.
///
/// Someone who had signed in still has an access token and a refresh token in the Keychain. Nothing
/// reads them any more, so they are deleted at the first launch of a build without the sign-in. It
/// runs at launch until it has completed once: a Keychain that cannot be reached before first
/// unlock leaves the done-marker unset, so the next launch tries again. The phone remembers only
/// that there was a sign-in, so the model's settings can say why Claude now asks for a key.
enum RetiredClaudeSignInCleanup {

    /// Written once the tokens are gone.
    static let doneKey = "retiredClaudeSignInCleanup.v1"

    /// Written when there were tokens to delete.
    static let wasSignedInKey = "retiredClaudeSignInCleanup.wasSignedIn"

    /// The Keychain account the tokens were stored under.
    static let tokenKeychainAccount = "claudeOAuthCredentials"

    enum Outcome: Equatable {
        /// Done on an earlier launch.
        case alreadyDone
        /// The tokens, if there were any, are gone.
        case removed
        /// The Keychain was unreachable. Tried again next launch.
        case incomplete
    }

    /// Delete what is left. `OpenGlassesApp.init()` calls it beside the other retired-feature
    /// cleanups. One preference read once done.
    @discardableResult
    static func run(defaults: UserDefaults = .standard,
                    hasKeychainItem: (String) -> Bool = { KeychainService.data(for: $0) != nil },
                    deleteKeychainItem: (String) -> Bool = { KeychainService.delete($0) }) -> Outcome {
        if defaults.bool(forKey: doneKey) { return .alreadyDone }
        if hasKeychainItem(tokenKeychainAccount) { defaults.set(true, forKey: wasSignedInKey) }
        guard deleteKeychainItem(tokenKeychainAccount) else { return .incomplete }
        defaults.set(true, forKey: doneKey)
        return .removed
    }

    /// Whether a Claude model's settings should say the sign-in is gone: this phone had one and
    /// the model has no key yet, or the model's key is a sign-in token pasted before the removal.
    static func needsKeyNotice(apiKey: String, defaults: UserDefaults = .standard) -> Bool {
        if AnthropicAuth.isSignInToken(apiKey) { return true }
        return defaults.bool(forKey: wasSignedInKey) && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
