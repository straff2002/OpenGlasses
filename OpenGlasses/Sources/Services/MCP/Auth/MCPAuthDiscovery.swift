import Foundation

/// What a server's refusal says about signing in: the `Bearer` part of `WWW-Authenticate`. The
/// server's own words, untrusted: nothing in it is used without the checks in `MCPAuthDiscovery`.
struct MCPAuthChallenge: Equatable, Sendable {
    var resourceMetadata: String?
    var scope: String?
    var error: String?

    private static let maxLength = 8192

    init(resourceMetadata: String? = nil, scope: String? = nil, error: String? = nil) {
        self.resourceMetadata = resourceMetadata
        self.scope = scope
        self.error = error
    }

    /// The words the standard gives a refusal of a token.
    private static let knownErrors: Set<String> = ["invalid_request", "invalid_token", "insufficient_scope"]
    private static let longestAddress = 1024

    /// What of this may be kept for a screen: an address on the server's own origin, scope names,
    /// and a listed error word. Anything else, and anything that repeats one of `secrets`, is
    /// dropped.
    func fitToShow(from server: URL?, without secrets: [String]) -> MCPAuthChallenge {
        var kept = MCPAuthChallenge()
        if let resourceMetadata, let server, resourceMetadata.count <= Self.longestAddress,
           !MCPAuthScope.repeats(resourceMetadata, anyOf: secrets),
           let address = try? MCPAuthAddress.secure(resourceMetadata), MCPAuthAddress.sameOrigin(address, server) {
            kept.resourceMetadata = resourceMetadata
        }
        kept.scope = MCPAuthScope.joined(MCPAuthScope.fitToShow(scope, without: secrets))
        if let error, Self.knownErrors.contains(error) { kept.error = error }
        return kept
    }

    /// Nil when the header holds no `Bearer` challenge.
    init?(header: String?) {
        guard let header, header.count <= Self.maxLength else { return nil }
        let text = Array(header)
        var index = 0
        var isBearer = false
        var found = false
        var values: [String: String] = [:]

        func skipSpaces() { while index < text.count, text[index] == " " || text[index] == "\t" { index += 1 } }

        while index < text.count {
            let start = index
            while index < text.count, Self.isTokenCharacter(text[index]) { index += 1 }
            guard index > start else {
                // A quoted value with no name is skipped whole, so nothing inside it is read.
                if text[index] == "\"" { _ = Self.quoted(text, &index) } else { index += 1 }
                continue
            }
            let word = String(text[start..<index]).lowercased()
            skipSpaces()
            if index < text.count, text[index] == "=" {
                index += 1
                skipSpaces()
                let value: String
                if index < text.count, text[index] == "\"" {
                    value = Self.quoted(text, &index)
                } else {
                    let from = index
                    while index < text.count, text[index] != ",", text[index] != " ", text[index] != "\t" { index += 1 }
                    value = String(text[from..<index])
                }
                if isBearer, values[word] == nil { values[word] = value }
            } else {
                // A word with no `=` opens the next challenge. The first `Bearer` one is the answer.
                if found { break }
                isBearer = word == "bearer"
                found = isBearer
            }
        }
        guard found else { return nil }
        resourceMetadata = values["resource_metadata"]
        scope = values["scope"]
        error = values["error"]
    }

    private static func isTokenCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || "!#$%&'*+-.^_`|~".contains(character))
    }

    /// The text of the quoted value that starts at `index`, which ends up past it.
    private static func quoted(_ text: [Character], _ index: inout Int) -> String {
        index += 1
        var value = ""
        while index < text.count, text[index] != "\"" {
            if text[index] == "\\", index + 1 < text.count { index += 1 }
            value.append(text[index])
            index += 1
        }
        index += 1
        return value
    }
}

enum MCPAuthScope {
    private static let maxLength = 4096
    private static let mostShown = 32
    private static let longestShown = 128

    private static func isPlain(_ scope: String) -> Bool {
        !scope.isEmpty && scope.utf8.allSatisfy { $0 > 0x20 && $0 < 0x7F && $0 != 0x22 && $0 != 0x5C }
    }

    /// The scope names in a server's refusal that may be kept for a screen: few, short, spelt as
    /// the standard allows, and none that repeats a secret the request carried.
    static func fitToShow(_ text: String?, without secrets: [String]) -> [String] {
        Array(names(in: text).filter { name in
            isPlain(name) && name.count <= longestShown && !repeats(name, anyOf: secrets)
        }.prefix(mostShown))
    }

    static func repeats(_ text: String, anyOf secrets: [String]) -> Bool {
        let plain = text.removingPercentEncoding ?? text
        return secrets.contains { text.contains($0) || plain.contains($0) }
    }

    /// The scopes that are spelt as the standard allows, once each, in order; nil when there are none.
    static func joined(_ scopes: [String]) -> String? {
        var seen: Set<String> = []
        let kept = scopes.filter { isPlain($0) && seen.insert($0).inserted }
        let text = kept.joined(separator: " ")
        return text.isEmpty || text.count > maxLength ? nil : text
    }

    static func names(in text: String?) -> [String] {
        (text ?? "").split(separator: " ").map(String.init)
    }

    /// What to ask for: what the refusal named, else everything the server lists, else nothing.
    static func choose(challenge: String?, supported: [String]) -> String? {
        joined(names(in: challenge)) ?? joined(supported)
    }
}

/// Fetches a JSON document that a server publishes about signing in.
struct MCPMetadataFetcher: Sendable {
    let network: any MCPAuthNetwork

    enum Document: Sendable {
        case found(Data)
        /// Nothing is published at that address.
        case absent
    }

    func document(at url: URL) async throws -> Document {
        let answer = try await network.send(.metadata(try MCPAuthAddress.secure(url)))
        if answer.isRedirect { throw MCPAuthError.redirected }
        if (400...499).contains(answer.status) { return .absent }
        guard answer.isSuccess else { throw MCPAuthError.metadataUnavailable }
        guard answer.body.count <= MCPAuthLimits.maxBytes else { throw MCPAuthError.metadataTooLarge }
        guard answer.contentType?.lowercased().contains("json") ?? true,
              Self.object(answer.body) != nil else { throw MCPAuthError.metadataNotJSON }
        return .found(answer.body)
    }

    /// The first document published at `addresses`. A site that answers every address with a web
    /// page publishes nothing there, so a page is passed over like a refusal.
    func first(of addresses: [URL]) async throws -> Data? {
        for address in addresses {
            do {
                if case .found(let data) = try await document(at: address) { return data }
            } catch MCPAuthError.metadataNotJSON {
                continue
            }
        }
        return nil
    }

    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

/// What a server says about itself as something to sign in to, after the checks.
struct MCPProtectedResource: Equatable, Sendable {
    enum SignInServer: Equatable, Sendable {
        case named(String)
        /// The server publishes no such document: its own host is asked, as the 2025-03-26
        /// revision had it.
        case ownHost
    }

    /// Sent as `resource` with every request for a token.
    let resource: String
    let signInServer: SignInServer
    let scopes: [String]
    /// What the server calls itself. Its own words: never a headline (`MCPServerWords`).
    let name: String?
}

/// Finds where a server wants its callers to sign in (Plan OY P2, steps 2 to 4).
struct MCPAuthDiscovery: Sendable {
    let network: any MCPAuthNetwork

    /// The well-known addresses, in the order they are tried.
    static func wellKnownAddresses(for server: URL) -> [URL] {
        let root = "/.well-known/oauth-protected-resource"
        let path = server.path(percentEncoded: true)
        return (path.isEmpty || path == "/" ? [root] : [root + path, root])
            .compactMap { MCPAuthAddress.onOrigin(of: server, path: $0) }
    }

    func resource(for server: URL, challenge: MCPAuthChallenge?, rules: MCPSignInHostRules) async throws -> MCPProtectedResource {
        let server = try MCPAuthAddress.secure(server)
        let fetcher = MCPMetadataFetcher(network: network)
        let document: Data?
        if let named = challenge?.resourceMetadata {
            let address = try MCPAuthAddress.secure(named)
            guard MCPAuthAddress.sameOrigin(address, server) else { throw MCPAuthError.metadataOnAnotherHost }
            guard case .found(let data) = try await fetcher.document(at: address) else {
                throw MCPAuthError.metadataUnavailable
            }
            document = data
        } else {
            document = try await fetcher.first(of: Self.wellKnownAddresses(for: server))
        }
        guard let document else {
            return MCPProtectedResource(resource: server.absoluteString, signInServer: .ownHost, scopes: [], name: nil)
        }
        return try Self.read(document, server: server, rules: rules)
    }

    static func read(_ document: Data, server: URL, rules: MCPSignInHostRules) throws -> MCPProtectedResource {
        guard let json = MCPMetadataFetcher.object(document) else { throw MCPAuthError.metadataNotJSON }
        guard let resource = json["resource"] as? String, covers(resource, server: server) else {
            throw MCPAuthError.resourceMismatch
        }
        let listed = json["authorization_servers"] as? [String] ?? []
        guard let issuer = listed.first(where: { (try? MCPAuthAddress.secure($0)) != nil }) else {
            throw MCPAuthError.noSignInServer
        }
        _ = try rules.check(issuer)
        return MCPProtectedResource(resource: resource, signInServer: .named(issuer),
                                    scopes: json["scopes_supported"] as? [String] ?? [],
                                    name: json["resource_name"] as? String)
    }

    /// Whether `resource` is the server's address, or its origin with a path the address starts with.
    static func covers(_ resource: String, server: URL) -> Bool {
        guard let named = try? MCPAuthAddress.secure(resource), MCPAuthAddress.sameOrigin(named, server),
              named.query == nil || named.query == server.query else { return false }
        let outer = MCPAuthAddress.path(of: named), inner = MCPAuthAddress.path(of: server)
        return inner == outer || inner.hasPrefix(outer + "/")
    }
}

/// Text a server wrote about itself, made fit to stand beside the app's own words, marked as the
/// server's: one line, no hidden characters, short.
enum MCPServerWords {
    static let maxLength = 60

    static func line(_ text: String?) -> String? {
        guard let text else { return nil }
        var kept = String.UnicodeScalarView()
        for scalar in text.unicodeScalars.prefix(maxLength * 8) {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .spaceSeparator: kept.append(" ")
            case .format, .surrogate, .privateUse, .unassigned: continue
            default: kept.append(scalar)
            }
        }
        let line = String(kept).split(separator: " ").joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(maxLength))
    }
}
