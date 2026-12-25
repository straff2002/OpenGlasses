import Foundation

/// A token address's answer.
struct MCPTokenAnswer: Equatable, Sendable, MCPAuthRedacted {
    let accessToken: String
    let refreshToken: String?
    let lifetime: TimeInterval?
    let scope: String?

    private static let longestLifetime: TimeInterval = 10 * 365 * 24 * 3600

    /// Reads an answer, or throws a refusal that keeps its status and a listed `error` word only.
    static func read(_ answer: MCPAuthAnswer) throws -> MCPTokenAnswer {
        guard !answer.isRedirect else { throw MCPAuthError.redirected }
        guard answer.isSuccess else { throw OAuthTokenEndpointError(status: answer.status, body: answer.body) }
        guard let json = MCPMetadataFetcher.object(answer.body),
              let access = json["access_token"] as? String, isUsable(access),
              (json["token_type"] as? String)?.lowercased() ?? "bearer" == "bearer" else {
            throw MCPAuthError.tokenAnswerUnreadable
        }
        let refresh = (json["refresh_token"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        var lifetime: TimeInterval?
        if let number = json["expires_in"] as? NSNumber {
            lifetime = number.doubleValue
        } else if let text = json["expires_in"] as? String {
            lifetime = TimeInterval(text)
        }
        if let seconds = lifetime { lifetime = seconds.isFinite ? min(max(seconds, 0), longestLifetime) : nil }
        return MCPTokenAnswer(accessToken: access, refreshToken: refresh,
                              lifetime: lifetime,
                              scope: json["scope"] as? String)
    }

    /// Fit to stand in a header: visible ASCII, with nothing that could start another line.
    private static func isUsable(_ token: String) -> Bool {
        !token.isEmpty && token.utf8.allSatisfy { $0 > 0x20 && $0 < 0x7F }
    }
}

/// One server's sign-in, as this phone keeps it.
struct MCPTokenRecord: Codable, Equatable, Sendable, MCPAuthRedacted {
    let serverID: String
    /// The exact address the token was issued for. Another address is another server.
    let serverURL: String
    var accessToken: String
    var refreshToken: String?
    var issuedAt: Date
    var expiresAt: Date?
    /// In the server's own words.
    var scope: String?
    let issuer: String
    let resource: String
    let clientID: String
    /// From the metadata read at sign-in, so a renewal or a sign-out can go nowhere else.
    let tokenEndpoint: URL
    let revocationEndpoint: URL?
    let signedInAt: Date

    init(server: MCPServerConfig, request: MCPAuthRequest, answer: MCPTokenAnswer, now: Date) {
        serverID = server.id
        serverURL = server.url
        accessToken = answer.accessToken
        refreshToken = answer.refreshToken
        issuedAt = now
        expiresAt = answer.lifetime.map(now.addingTimeInterval)
        // A server that says nothing granted what was asked for.
        scope = answer.scope ?? request.scope
        issuer = request.metadata.issuer
        resource = request.resource
        clientID = request.identity.clientID
        tokenEndpoint = request.metadata.tokenEndpoint
        revocationEndpoint = request.metadata.revocationEndpoint
        signedInAt = now
    }

    /// The same sign-in with the tokens a renewal gave. A server that sends no new refresh token
    /// leaves the old one good.
    func renewed(with answer: MCPTokenAnswer, now: Date) -> MCPTokenRecord {
        var next = self
        next.accessToken = answer.accessToken
        next.refreshToken = answer.refreshToken ?? refreshToken
        next.issuedAt = now
        next.expiresAt = answer.lifetime.map(now.addingTimeInterval)
        next.scope = answer.scope ?? scope
        return next
    }

    static let renewalLead: TimeInterval = 300

    /// Within five minutes of running out. A token that lives ten minutes or less is renewed
    /// halfway instead, or every call would renew it.
    func needsRenewal(now: Date) -> Bool {
        guard let expiresAt else { return false }
        let lead = min(Self.renewalLead, max(0, expiresAt.timeIntervalSince(issuedAt)) / 2)
        return now >= expiresAt.addingTimeInterval(-lead)
    }

    func hasExpired(now: Date) -> Bool { expiresAt.map { now >= $0 } ?? false }

    /// One renewal at a time for this sign-in.
    var refreshKey: SingleFlightRefresher.Key {
        SingleFlightRefresher.Key(provider: "mcp", issuer: issuer, account: serverID, client: clientID, resource: resource)
    }

    func renewal(with refreshToken: String) -> MCPAuthCall {
        .form(.token, tokenEndpoint, [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", clientID),
            ("resource", resource),
        ])
    }

    /// Nil when the sign-in server has no address for it.
    func revocation() -> MCPAuthCall? {
        revocationEndpoint.map { endpoint in
            .form(.revocation, endpoint, [
                ("token", refreshToken ?? accessToken),
                ("token_type_hint", refreshToken == nil ? "access_token" : "refresh_token"),
                ("client_id", clientID),
            ])
        }
    }
}
