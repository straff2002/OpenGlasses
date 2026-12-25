import Foundation
import os

/// The random parts of one sign-in.
struct MCPAuthSecrets: Sendable, MCPAuthRedacted {
    let verifier: String
    let state: String

    static func fresh() -> MCPAuthSecrets {
        MCPAuthSecrets(verifier: PKCE.makeVerifier(), state: PKCE.makeVerifier())
    }
}

/// One trip to a sign-in page (Plan OY P2, steps 8 and 9): the address to open, and what the
/// answer must be. Made before the page opens, so the sign-in server is on record first. Good for
/// one answer.
final class MCPAuthRequest: Sendable, MCPAuthRedacted {
    let metadata: MCPAuthServerMetadata
    let identity: MCPClientIdentity
    let resource: String
    let scope: String?
    /// The authorization address. It carries the `state`, so it is never logged.
    let address: URL
    let redirect: URL

    private let secrets: MCPAuthSecrets
    private let isSpent = OSAllocatedUnfairLock(initialState: false)

    init(metadata: MCPAuthServerMetadata, identity: MCPClientIdentity, resource: String, scope: String?,
         secrets: MCPAuthSecrets) throws {
        // An id issued by one sign-in server is used at no other.
        guard identity.issuer == metadata.issuer else { throw MCPAuthError.issuerMismatch }
        guard let redirect = URL(string: MCPAuthClient.redirect),
              var parts = URLComponents(url: metadata.authorizationEndpoint, resolvingAgainstBaseURL: false) else {
            throw MCPAuthError.addressNotSecure
        }
        try Self.refuseReservedItems(in: parts.percentEncodedQuery)
        var fields = [
            ("response_type", "code"),
            ("client_id", identity.clientID),
            ("redirect_uri", MCPAuthClient.redirect),
            ("code_challenge", PKCE.challenge(for: secrets.verifier)),
            ("code_challenge_method", "S256"),
            ("state", secrets.state),
            ("resource", resource),
        ]
        if let scope { fields.append(("scope", scope)) }
        let existing = parts.percentEncodedQuery.map { $0.isEmpty ? "" : $0 + "&" } ?? ""
        parts.percentEncodedQuery = existing + GoogleOAuth.formEncode(fields)
        guard let address = parts.url else { throw MCPAuthError.addressNotSecure }

        self.metadata = metadata
        self.identity = identity
        self.resource = resource
        self.scope = scope
        self.address = address
        self.redirect = redirect
        self.secrets = secrets
    }

    /// The names the app sets in the address of the page.
    static let reservedNames: Set<String> = ["response_type", "client_id", "redirect_uri", "code_challenge",
                                             "code_challenge_method", "state", "resource", "scope"]

    /// A query the server put in the address of its page may not set a name of ours, in any case or
    /// encoding. `;` separates items as well, since some servers read it so.
    private static func refuseReservedItems(in query: String?) throws {
        for item in (query ?? "").split(whereSeparator: { $0 == "&" || $0 == ";" }) {
            let name = String(item.prefix(while: { $0 != "=" }))
            guard let plain = name.removingPercentEncoding, !reservedNames.contains(plain.lowercased()) else {
                throw MCPAuthError.reservedQueryItem
            }
        }
    }

    /// The code in the address the page came back to, once everything about it is right. Nothing
    /// in a wrong answer is returned, kept or described.
    func code(from callback: URL) throws -> String {
        guard callback.scheme?.lowercased() == redirect.scheme, callback.user == nil, callback.password == nil,
              callback.port == nil || callback.port == 443,
              MCPAuthAddress.sameHost(callback, redirect),
              callback.path(percentEncoded: true) == redirect.path(percentEncoded: true),
              (callback.fragment ?? "").isEmpty else { throw MCPAuthError.wrongRedirect }

        var values: [String: String] = [:]
        for item in URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            // The same name twice has no one meaning.
            guard values.updateValue(item.value ?? "", forKey: item.name) == nil else { throw MCPAuthError.wrongRedirect }
        }
        guard let state = values["state"], Self.areEqual(state, secrets.state) else { throw MCPAuthError.stateMismatch }
        let wasSpent = isSpent.withLock { spent -> Bool in
            defer { spent = true }
            return spent
        }
        guard !wasSpent else { throw MCPAuthError.stateReused }

        if let issuer = values["iss"] {
            guard issuer == metadata.issuer else { throw MCPAuthError.wrongIssuer }
        } else if metadata.namesItselfInAnswers {
            throw MCPAuthError.issuerMissing
        }
        if let refusal = values["error"] {
            throw refusal == "access_denied" ? MCPAuthError.accessDenied : MCPAuthError.authorizationRefused
        }
        guard let code = values["code"], !code.isEmpty else { throw MCPAuthError.codeMissing }
        return code
    }

    /// The request that turns the code into tokens. It goes to the address in the metadata read
    /// before the page opened, and nowhere else.
    func exchange(code: String) -> MCPAuthCall {
        .form(.token, metadata.tokenEndpoint, [
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", MCPAuthClient.redirect),
            ("client_id", identity.clientID),
            ("code_verifier", secrets.verifier),
            ("resource", resource),
        ])
    }

    /// Compares every byte whatever the first ones say.
    static func areEqual(_ a: String, _ b: String) -> Bool {
        let first = Array(a.utf8), second = Array(b.utf8)
        guard first.count == second.count else { return false }
        return zip(first, second).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
