import Foundation

/// Keeps a sign-in to an MCP server alive (Plan OY P2), one renewal at a time per server.
///
/// A sign-in server replaces the refresh token each time it is used, so a second renewal with the
/// one already spent would end the sign-in. A caller therefore says which record it holds, and a
/// record that has been renewed since is answered from the store without asking anyone.
struct MCPTokenRefresher: Sendable {
    var store: MCPTokenStore = .shared
    var network: any MCPAuthNetwork = URLSessionMCPAuthNetwork()
    var flights: SingleFlightRefresher = .shared
    var clock: @Sendable () -> Date = { Date() }

    enum Outcome: Sendable, Equatable {
        case current(MCPTokenRecord)
        /// The sign-in is over: the server said so, there is no way to renew it, or it is gone.
        case ended
        /// Not renewed this time, and kept. Also when the Keychain could not be read.
        case kept
    }

    private enum Fetched: Sendable {
        case alreadyRenewed
        case answer(MCPTokenAnswer, for: MCPTokenRecord)
    }

    func renew(_ held: MCPTokenRecord) async -> Outcome {
        let stored: MCPTokenRecord
        do {
            guard let found = try storedNow(held) else { return .ended }
            stored = found
        } catch {
            return .kept
        }
        if stored.accessToken != held.accessToken { return .current(stored) }
        guard stored.refreshToken != nil else { return .ended }

        let store = self.store, network = self.network, clock = self.clock
        let server = PrivateIdentifier(held.serverID)
        await flights.refresh(held.refreshKey, fetch: { () async throws -> Fetched in
            // Read again: another renewal may have finished since this one was asked for.
            guard let latest = try store.readRecord(serverID: held.serverID), latest.serverURL == held.serverURL,
                  latest.accessToken == held.accessToken, let refreshToken = latest.refreshToken else { return .alreadyRenewed }
            return .answer(try MCPTokenAnswer.read(try await network.send(latest.renewal(with: refreshToken))), for: latest)
        }, commit: { outcome in
            switch outcome {
            case .success(.alreadyRenewed):
                break
            case .success(.answer(let answer, let latest)):
                do {
                    // Written before anything uses the new access token.
                    // Not written over a sign-out, an erasure or a newer sign-in.
                    let isWritten = try store.replace(latest, with: latest.renewed(with: answer, now: clock()))
                    PrivacyLog.mcpSignIn(.refresh, isWritten ? .succeeded : .ended, server: server)
                } catch {
                    PrivacyLog.mcpSignIn(.refresh, .failed, server: server, error: MCPAuthError.summary(of: error))
                }
            case .failure(let error):
                let isDead = OAuthRefreshFailure.classify(error) == .credentialDead
                if isDead { store.remove(held) }
                if (error as? OAuthTokenEndpointError)?.code == .invalidClient {
                    store.forgetRegistration(issuer: held.issuer, clientID: held.clientID)
                }
                PrivacyLog.mcpSignIn(.refresh, isDead ? .ended : .kept, server: server,
                                     error: MCPAuthError.summary(of: error))
            }
        })

        // The store is the answer, for the caller that asked and for every one that waited.
        do {
            guard let after = try storedNow(held) else { return .ended }
            return after.accessToken == held.accessToken ? .kept : .current(after)
        } catch {
            return .kept
        }
    }

    private func storedNow(_ held: MCPTokenRecord) throws -> MCPTokenRecord? {
        try store.readRecord(serverID: held.serverID).flatMap { $0.serverURL == held.serverURL ? $0 : nil }
    }
}
