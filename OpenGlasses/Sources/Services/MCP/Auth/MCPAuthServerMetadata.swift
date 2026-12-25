import Foundation

/// What a sign-in server publishes about itself, after the checks (Plan OY P2, step 5). Every
/// address in it is `https` and on a host this sign-in may use.
struct MCPAuthServerMetadata: Equatable, Sendable {
    let issuer: String
    let authorizationEndpoint: URL
    let tokenEndpoint: URL
    let registrationEndpoint: URL?
    let revocationEndpoint: URL?
    /// Takes the address of a metadata document as a client id.
    let takesMetadataDocument: Bool
    /// Says it names itself (`iss`) when it answers, so an answer without it is refused.
    let namesItselfInAnswers: Bool

    /// Where the metadata of `issuer` is looked for, in order.
    static func addresses(for issuer: URL) -> [URL] {
        let path = MCPAuthAddress.path(of: issuer)
        let oauth = "/.well-known/oauth-authorization-server", openID = "/.well-known/openid-configuration"
        return (path.isEmpty ? [oauth, openID] : [oauth + path, openID + path, path + openID])
            .compactMap { MCPAuthAddress.onOrigin(of: issuer, path: $0) }
    }

    static func fetch(_ signInServer: MCPProtectedResource.SignInServer, rules: MCPSignInHostRules,
                      network: any MCPAuthNetwork) async throws -> MCPAuthServerMetadata {
        let fetcher = MCPMetadataFetcher(network: network)
        switch signInServer {
        case .named(let issuer):
            let address = try rules.check(issuer)
            guard address.query == nil else { throw MCPAuthError.addressNotSecure }
            guard let document = try await fetcher.first(of: addresses(for: address)) else {
                throw MCPAuthError.metadataUnavailable
            }
            return try read(document, issuers: [issuer], rules: rules)
        case .ownHost:
            guard let origin = MCPAuthAddress.origin(of: rules.server), let address = URL(string: origin) else {
                throw MCPAuthError.addressNotSecure
            }
            guard let document = try await fetcher.first(of: addresses(for: address)) else {
                throw MCPAuthError.noMetadata
            }
            // Nothing named the issuer, so there is no spelling to match but the host's own two.
            return try read(document, issuers: [origin, origin + "/"], rules: rules)
        }
    }

    /// `issuers`: the spellings the document's `issuer` may have, character for character.
    static func read(_ document: Data, issuers: [String], rules: MCPSignInHostRules) throws -> MCPAuthServerMetadata {
        guard let json = MCPMetadataFetcher.object(document) else { throw MCPAuthError.metadataNotJSON }
        guard let issuer = json["issuer"] as? String, issuers.contains(issuer) else { throw MCPAuthError.issuerMismatch }
        let issuerAddress = try rules.check(issuer)
        guard let methods = json["code_challenge_methods_supported"] as? [String], methods.contains("S256") else {
            throw MCPAuthError.noS256
        }
        func address(_ key: String) throws -> URL? {
            guard let value = json[key], !(value is NSNull) else { return nil }
            guard let raw = value as? String else { throw MCPAuthError.addressNotSecure }
            // Pinned: `check` holds every address here to the listed hosts. Otherwise all of them
            // are on the issuer's own origin, so the host the wearer confirms is the only one that
            // sees a code, a verifier or a token.
            let url = try rules.check(raw)
            guard rules.pinnedHosts != nil || MCPAuthAddress.sameOrigin(url, issuerAddress) else {
                throw MCPAuthError.endpointOnAnotherHost
            }
            return url
        }
        guard let authorization = try address("authorization_endpoint"), let token = try address("token_endpoint") else {
            throw MCPAuthError.endpointMissing
        }
        return MCPAuthServerMetadata(
            issuer: issuer, authorizationEndpoint: authorization, tokenEndpoint: token,
            registrationEndpoint: try address("registration_endpoint"),
            revocationEndpoint: try address("revocation_endpoint"),
            takesMetadataDocument: json["client_id_metadata_document_supported"] as? Bool ?? false,
            namesItselfInAnswers: json["authorization_response_iss_parameter_supported"] as? Bool ?? false)
    }
}
