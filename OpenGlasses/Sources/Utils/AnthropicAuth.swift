import Foundation

/// Applies Anthropic authentication to a request: an API key, on `x-api-key`.
///
/// An API key is the only way in. Anthropic does not let other developers' apps offer a Claude.ai
/// sign-in, or send requests on a Free, Pro or Max plan's credentials
/// (https://code.claude.com/docs/en/legal-and-compliance), so the account sign-in the app once had
/// was removed on 2026-12-21. Don't bring it back without Anthropic's written permission.
enum AnthropicAuth {

    /// Which kind of credential a request was authenticated with — the one fact about a
    /// credential a support report may carry (Plan IE P0). Never any part of the value.
    enum CredentialKind: String, Sendable {
        /// An API key pasted into the model's configuration.
        case key
        /// An account sign-in token, for a provider that has one (xAI).
        case accountSignIn

        /// How the support report says it.
        var reportLabel: String {
            switch self {
            case .key: return "key"
            case .accountSignIn: return "account sign-in"
            }
        }
    }

    /// The kind of credential `apply(credential:to:)` put on `request`, read back from its header.
    /// `nil` for a request that carries none.
    static func credentialKind(of request: URLRequest) -> CredentialKind? {
        request.value(forHTTPHeaderField: "x-api-key") != nil ? .key : nil
    }

    /// What is wrong with `key` as an Anthropic API key, or nil. A Claude subscription's sign-in
    /// token (the kind Claude Code prints) starts like a key, and is for Anthropic's own apps only.
    static func keyProblem(_ key: String) -> String? {
        guard key.hasPrefix("sk-ant-") else { return String(localized: "Anthropic keys start with sk-ant-") }
        guard !isSignInToken(key) else { return signInTokenProblem }
        return nil
    }

    /// Whether `key` is a Claude sign-in token rather than an API key. Until the sign-in was
    /// removed, one pasted into the key field was sent as a sign-in; one saved that way stays
    /// saved, and is never sent as a key.
    static func isSignInToken(_ key: String) -> Bool {
        key.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("sk-ant-oat")
    }

    static var signInTokenProblem: String {
        String(localized: "That's a Claude sign-in token, not an API key. Create a key at console.anthropic.com.")
    }

    static func apply(credential: String, to request: inout URLRequest) {
        request.setValue(credential, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
    }
}
