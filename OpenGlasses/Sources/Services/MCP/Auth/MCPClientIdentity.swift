import Foundation

/// Avenkin as an OAuth client of MCP servers. **None of this moves:** the metadata document's
/// address is the app's identity at every server that takes it, and changing it signs every wearer
/// out (Plan OY, decisions 2 and 3).
enum MCPAuthClient {
    static let name = "Avenkin"
    /// The address of the app's Client ID Metadata Document, and so its client id.
    static let metadataDocument = "https://avenkin.com/oauth/mcp-client.json"
    /// The one address a sign-in comes back to.
    static let redirect = "https://avenkin.com/mcp/signed-in"
}

/// A client id that a catalogue entry or the wearer supplied.
struct MCPSuppliedClientID: Equatable, Sendable {
    let clientID: String
    /// The sign-in server it belongs to, when that is known. It is used at no other one.
    var issuer: String?
}

/// Who the app says it is at one sign-in server. Never used at another.
struct MCPClientIdentity: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable { case supplied, registered, metadataDocument }

    let clientID: String
    let source: Source
    let issuer: String

    /// The four ways, in order: an id already held (supplied, or registered here before); the
    /// metadata document, where the server takes one; registration, where it offers that; else the
    /// wearer has to supply an id (`MCPAuthError.clientIDNeeded`).
    static func resolve(for metadata: MCPAuthServerMetadata, supplied: MCPSuppliedClientID?,
                        store: MCPTokenStore, network: any MCPAuthNetwork) async throws -> MCPClientIdentity {
        if let known = held(for: metadata, supplied: supplied, store: store) { return known }
        guard let endpoint = metadata.registrationEndpoint else { throw MCPAuthError.clientIDNeeded }
        let identity = MCPClientIdentity(clientID: try await register(at: endpoint, network: network),
                                         source: .registered, issuer: metadata.issuer)
        // Not kept is not fatal: the next sign-in registers again.
        try? store.saveRegistration(identity)
        return identity
    }

    /// The ways that ask the server nothing.
    static func held(for metadata: MCPAuthServerMetadata, supplied: MCPSuppliedClientID?,
                     store: MCPTokenStore) -> MCPClientIdentity? {
        if let supplied, !supplied.clientID.isEmpty, supplied.issuer == nil || supplied.issuer == metadata.issuer {
            return MCPClientIdentity(clientID: supplied.clientID, source: .supplied, issuer: metadata.issuer)
        }
        if let registered = store.registration(for: metadata.issuer) { return registered }
        if metadata.takesMetadataDocument {
            return MCPClientIdentity(clientID: MCPAuthClient.metadataDocument, source: .metadataDocument,
                                     issuer: metadata.issuer)
        }
        return nil
    }

    static func registrationBody() throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "client_name": MCPAuthClient.name,
            "redirect_uris": [MCPAuthClient.redirect],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none",
            "application_type": "native",
        ] as [String: Any], options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private static func register(at endpoint: URL, network: any MCPAuthNetwork) async throws -> String {
        let answer = try await network.send(.json(.registration, endpoint, try registrationBody()))
        guard !answer.isRedirect else { throw MCPAuthError.redirected }
        guard answer.isSuccess, let json = MCPMetadataFetcher.object(answer.body),
              let clientID = json["client_id"] as? String, !clientID.isEmpty else {
            throw MCPAuthError.registrationRefused
        }
        return clientID
    }
}
