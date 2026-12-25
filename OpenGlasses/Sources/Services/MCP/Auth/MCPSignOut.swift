import Foundation

/// Ends a sign-in to an MCP server (Plan OY P2). The tokens go from the phone first, which needs no
/// network; telling anyone else is best effort after that.
struct MCPSignOut: Sendable {
    var store: MCPTokenStore = .shared
    var network: any MCPAuthNetwork = URLSessionMCPAuthNetwork()
    var flights: SingleFlightRefresher = .shared

    enum Outcome: String, Equatable, Sendable {
        case notSignedIn
        /// Gone from the phone, and the sign-in server confirmed it.
        case revoked
        /// Gone from the phone. The service may still list the app.
        case onThisPhoneOnly
        /// The phone would not delete the tokens.
        case notDeleted
    }

    struct Local: Sendable {
        /// What was kept, for the requests that say goodbye. Nil when there was nothing readable.
        let record: MCPTokenRecord?
        let isDeleted: Bool
    }

    /// Deletes the tokens before it returns. A renewal still running is not written back.
    @MainActor
    @discardableResult
    func deleteTokens(serverID: String) -> Local {
        let record = store.record(serverID: serverID)
        if let record { flights.invalidate(record.refreshKey) }
        return Local(record: record, isDeleted: store.remove(serverID: serverID))
    }

    /// Whether the sign-in server confirmed that it ended the sign-in.
    func revoke(_ record: MCPTokenRecord) async -> Bool {
        let server = PrivateIdentifier(record.serverID)
        guard let call = record.revocation() else {
            PrivacyLog.mcpSignIn(.signOut, .notRevoked, server: server)
            return false
        }
        do {
            let isConfirmed = try await network.send(call).isSuccess
            PrivacyLog.mcpSignIn(.signOut, isConfirmed ? .revoked : .notRevoked, server: server)
            return isConfirmed
        } catch {
            PrivacyLog.mcpSignIn(.signOut, .notRevoked, server: server, error: MCPAuthError.summary(of: error))
            return false
        }
    }

    /// The whole sign-out. The session on an older server is ended before the token that ends it.
    @MainActor
    func signOut(_ server: MCPServerConfig, transport: HTTPTransport = HTTPTransport()) async -> Outcome {
        let local = deleteTokens(serverID: server.id)
        guard let record = local.record else { return local.isDeleted ? .notSignedIn : .notDeleted }
        await transport.endSession(of: server, carrying: record)
        let isRevoked = await revoke(record)
        guard local.isDeleted else { return .notDeleted }
        return isRevoked ? .revoked : .onThisPhoneOnly
    }
}
