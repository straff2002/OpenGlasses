import Foundation

/// What the wearer is asked before the sign-in page of a server they added opens (Plan OY P2). The
/// hosts are as the app read them from the addresses, never as the server calls itself.
struct MCPSignInConfirmation: Equatable, Sendable {
    let serverLabel: String
    let serverHost: String
    let signInHost: String
    /// "That is a different site from the server."
    let isDifferentSite: Bool
    /// What the server calls itself, cut to one line. Only ever shown as its own words.
    let serverCallsItself: String?
    /// The access the app is about to ask for, in the server's own words. Empty when none is named.
    let requestedScopes: [String]
}

/// Where a server came from, which decides how its sign-in is kept honest.
enum MCPSignInOrigin: Equatable, Sendable {
    /// The entry lists the hosts its sign-in may use; any other is refused, and nothing is asked.
    case catalogue(signInHosts: Set<String>)
    /// The wearer confirms the host first, always.
    case addedByWearer
}

/// Plays one sign-in from the first question to the kept tokens (Plan OY P2, steps 1 to 11).
///
/// It opens nothing itself: `openSignInPage` is given the authorization address and the redirect,
/// and gives back the address the page came back to. It is only ever started by the wearer's tap;
/// nothing a server says reaches it. One tap opens the page at most once.
@MainActor
final class MCPSignInCoordinator {
    struct Seams {
        /// Asks the server without a credential and returns what its 401 says.
        var ask: @MainActor (MCPServerConfig) async throws -> MCPAuthChallenge = { try await HTTPTransport().signInChallenge(of: $0) }
        /// Shown before the page opens, for a server the wearer added.
        var confirm: @MainActor (MCPSignInConfirmation) async -> Bool
        var openSignInPage: @MainActor (_ address: URL, _ redirect: URL) async throws -> URL
        /// Whether the server is still set up as it was when the sign-in began.
        var isUnchanged: @MainActor (MCPServerConfig) -> Bool
        var makeSecrets: @MainActor () -> MCPAuthSecrets = { .fresh() }
        var now: @MainActor () -> Date = { Date() }
    }

    private let seams: Seams
    private let store: MCPTokenStore
    private let network: any MCPAuthNetwork
    private let flights: SingleFlightRefresher
    private var isSigningIn = false
    /// The sign-in server of the last try, once its metadata had been read and checked. Nil when the
    /// try stopped before that.
    private(set) var lastIssuer: String?

    init(seams: Seams, store: MCPTokenStore = .shared, network: any MCPAuthNetwork = URLSessionMCPAuthNetwork(),
         flights: SingleFlightRefresher = .shared) {
        self.seams = seams
        self.store = store
        self.network = network
        self.flights = flights
    }

    /// Signs in to `server` and keeps the tokens. `scope` is what a refusal for more access named,
    /// when that is why the wearer is signing in again.
    ///
    /// Every failure is an `MCPAuthError`, an `OAuthTokenEndpointError` or the network's own.
    func signIn(to server: MCPServerConfig, origin: MCPSignInOrigin, supplied: MCPSuppliedClientID? = nil,
                scope: String? = nil) async throws {
        guard !isSigningIn else { throw MCPAuthError.alreadySigningIn }
        isSigningIn = true
        lastIssuer = nil
        defer { isSigningIn = false }

        let id = PrivateIdentifier(server.id)
        var step = PrivacyLog.MCPSignInStep.discovery
        do {
            let address = try MCPAuthAddress.secure(server.url)
            var rules = MCPSignInHostRules(server: address)
            if case .catalogue(let hosts) = origin { rules.pinnedHosts = Set(hosts.map { $0.lowercased() }) }
            let challenge = try await seams.ask(server)
            let resource = try await MCPAuthDiscovery(network: network).resource(for: address, challenge: challenge, rules: rules)
            PrivacyLog.mcpSignIn(step, .succeeded, server: id)

            step = .metadata
            let metadata = try await MCPAuthServerMetadata.fetch(resource.signInServer, rules: rules, network: network)
            lastIssuer = metadata.issuer
            var wanted = MCPAuthScope.choose(challenge: scope ?? challenge.scope, supported: resource.scopes)
            if origin == .addedByWearer {
                // Nothing is asked for that the confirmation does not show. A name too long to show,
                // or one after the most that are shown, is left out of the request as well.
                wanted = MCPAuthScope.joined(MCPAuthScope.fitToShow(wanted, without: []))
            }
            PrivacyLog.mcpSignIn(step, .succeeded, server: id)

            // Before anything is sent in the app's name.
            step = .authorize
            if origin == .addedByWearer {
                let question = try confirmation(for: server, at: address, resource: resource, metadata: metadata,
                                                scope: wanted)
                guard await seams.confirm(question) else { throw MCPAuthError.notConfirmed }
            }

            step = .registration
            let identity = try await MCPClientIdentity.resolve(for: metadata, supplied: supplied, store: store, network: network)
            PrivacyLog.mcpSignIn(step, .succeeded, server: id)

            step = .authorize
            let request = try MCPAuthRequest(
                metadata: metadata, identity: identity, resource: resource.resource,
                scope: wanted, secrets: seams.makeSecrets())
            let code = try request.code(from: try await openPage(request))
            PrivacyLog.mcpSignIn(step, .succeeded, server: id)

            step = .exchange
            let answer = try await exchange(code, request)
            guard seams.isUnchanged(server) else { throw MCPAuthError.serverChanged }
            let record = MCPTokenRecord(server: server, request: request, answer: answer, now: seams.now())
            // A renewal of an earlier sign-in must not be written over this one.
            if let earlier = store.record(serverID: server.id) { flights.invalidate(earlier.refreshKey) }
            flights.invalidate(record.refreshKey)
            try store.save(record)
            HTTPTransport.startOver(with: server)
            PrivacyLog.mcpSignIn(step, .succeeded, server: id)
        } catch {
            PrivacyLog.mcpSignIn(step, .failed, server: id, error: MCPAuthError.summary(of: error))
            throw error
        }
    }

    private func confirmation(for server: MCPServerConfig, at address: URL, resource: MCPProtectedResource,
                              metadata: MCPAuthServerMetadata, scope: String?) throws -> MCPSignInConfirmation {
        guard let host = MCPAuthAddress.asciiHost(of: address),
              let signInHost = MCPAuthAddress.asciiHost(of: metadata.authorizationEndpoint) else {
            throw MCPAuthError.addressNotSecure
        }
        return MCPSignInConfirmation(serverLabel: server.label, serverHost: host, signInHost: signInHost,
                                     isDifferentSite: !MCPAuthAddress.sameSite(host, signInHost),
                                     serverCallsItself: MCPServerWords.line(resource.name),
                                     requestedScopes: MCPAuthScope.fitToShow(scope, without: []))
    }

    /// An error from the page can hold the address it was on, which carries the `state` or the
    /// code, so only the app's own errors are passed on.
    private func openPage(_ request: MCPAuthRequest) async throws -> URL {
        do {
            return try await seams.openSignInPage(request.address, request.redirect)
        } catch let known as MCPAuthError {
            throw known
        } catch {
            throw MCPAuthError.signInPageClosed
        }
    }

    private func exchange(_ code: String, _ request: MCPAuthRequest) async throws -> MCPTokenAnswer {
        do {
            return try MCPTokenAnswer.read(try await network.send(request.exchange(code: code)))
        } catch let refusal as OAuthTokenEndpointError {
            // The sign-in server has forgotten the app it registered: the next try registers again.
            if request.identity.source == .registered,
               refusal.code == .invalidClient || refusal.code == .unauthorizedClient {
                store.forgetRegistration(issuer: request.identity.issuer)
            }
            throw refusal
        }
    }
}
