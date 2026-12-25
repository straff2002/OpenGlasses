import Foundation

/// Why a sign-in to an MCP server stopped (Plan OY P2). Each case is a fixed word and carries
/// nothing: not an address, not a server's text, not a token. That makes the whole type safe to
/// log, and lets a screen choose its own sentence for each one.
enum MCPAuthError: String, Error, Equatable, Sendable, CaseIterable {
    // Finding out where to sign in.
    /// The server was asked without a credential and did not answer 401.
    case signInNotAsked
    /// The server publishes nothing about how to sign in.
    case noMetadata
    /// The server named a metadata address on another host than its own.
    case metadataOnAnotherHost
    case metadataUnavailable
    case metadataTooLarge
    case metadataNotJSON
    case redirected
    /// The metadata describes another server.
    case resourceMismatch
    case noSignInServer
    /// An address that is not `https`, or that cannot be read as a plain web address.
    case addressNotSecure
    /// A sign-in address on a private network, named by a server on another host.
    case privateSignInAddress
    /// A catalogue entry says which hosts its sign-in may use, and this is another one.
    case unexpectedSignInHost

    // The sign-in server's own metadata.
    case issuerMismatch
    case noS256
    case endpointMissing
    /// An address in the metadata is not on the issuer's own host. A real sign-in page beside a
    /// hostile token address would hand the wearer's code to the hostile one.
    case endpointOnAnotherHost
    /// The page's address already sets something the app sets, so its request could be read two ways.
    case reservedQueryItem

    // Who the client is.
    /// The server takes no app it does not know: the wearer has to supply a client id.
    case clientIDNeeded
    case registrationRefused

    // The sign-in page.
    case notConfirmed
    case signInPageClosed
    case wrongRedirect
    case stateMismatch
    case stateReused
    case issuerMissing
    case wrongIssuer
    case accessDenied
    case authorizationRefused
    case codeMissing
    case alreadySigningIn
    /// The server was removed, or its address changed, while the wearer was signing in.
    case serverChanged

    // Tokens.
    case tokenAnswerUnreadable
    case couldNotStore

    // A request that carries a token.
    /// The sign-in is over: only a new one helps.
    case signInEnded
    /// The token could not be renewed this time. The sign-in is kept.
    case renewalFailed
    /// The server refused a token that had just been renewed.
    case tokenRefused
    /// The server asks for more access than was granted. Only the wearer can answer that.
    case moreAccessNeeded
}

extension MCPAuthError {
    /// What the log may say about a failed step: a fixed word, and a status when there was one. A
    /// token address's own `error` word is kept only when it is on the standard's list.
    static func summary(of error: Error) -> SafeErrorSummary {
        switch error {
        case let known as MCPAuthError:
            return SafeErrorSummary(category: .refused, detail: PrivacyToken(known.rawValue))
        case let endpoint as OAuthTokenEndpointError:
            return SafeErrorSummary(category: SafeErrorSummary.http(status: endpoint.status).category,
                                    detail: PrivacyToken(endpoint.code?.rawValue ?? "other"), code: endpoint.status)
        default:
            return SafeErrorSummary(error)
        }
    }
}

/// A type that holds a token, a code, a verifier or a `state`. However it is described or dumped,
/// it says its own name and nothing else.
protocol MCPAuthRedacted: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {}

extension MCPAuthRedacted {
    var description: String { "\(type(of: self))(redacted)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["contents": "redacted"], displayStyle: .struct) }
}
