import Foundation

/// The checks every address met while signing in must pass. An address here comes from a server,
/// so it is judged by what it is, never by what the server calls it.
enum MCPAuthAddress {

    /// `raw` as a plain `https` address: a host, no user name or password, no fragment.
    static func secure(_ raw: String) throws -> URL {
        guard let url = URL(string: raw) else { throw MCPAuthError.addressNotSecure }
        return try secure(url)
    }

    static func secure(_ url: URL) throws -> URL {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.fragment == nil,
              asciiHost(of: url) != nil else { throw MCPAuthError.addressNotSecure }
        return url
    }

    /// The host as it goes on the wire, in lower case: a name written in another script reads as
    /// its `xn--` form. Nil for a host that cannot be shown that way, and for one ending in a dot,
    /// which the private-address check cannot read.
    static func asciiHost(of url: URL) -> String? {
        guard let host = URLComponents(url: url, resolvingAgainstBaseURL: false)?.encodedHost?.lowercased(),
              !host.isEmpty, !host.hasSuffix("."),
              host.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F && $0 != UInt8(ascii: "%") }) else { return nil }
        return host
    }

    private static func port(of url: URL) -> Int { url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80) }

    static func sameHost(_ a: URL, _ b: URL) -> Bool {
        guard let first = asciiHost(of: a), let second = asciiHost(of: b) else { return false }
        return first == second
    }

    /// Same scheme, host and port.
    static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        sameHost(a, b) && a.scheme?.lowercased() == b.scheme?.lowercased() && port(of: a) == port(of: b)
    }

    /// Whether a host, as written, is anything but a public one.
    static func isPrivate(_ host: String) -> Bool {
        URLFetchGuard.isBlockedHost(host) || URLFetchGuard.isNAT64Literal(host)
    }

    /// Whether the two hosts are plainly one site: the same, or one inside the other. Two names
    /// under a parent they share are called different, since the app has no list of which parents
    /// are open to anyone.
    static func sameSite(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard !isPrivate(a), !isPrivate(b) else { return false }
        return a.hasSuffix("." + b) || b.hasSuffix("." + a)
    }

    /// `path`, with a single closing slash dropped.
    static func path(of url: URL) -> String {
        let path = url.path(percentEncoded: true)
        return path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// The address on `url`'s own origin with this path (already percent-encoded) and no query.
    static func onOrigin(of url: URL, path: String) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.percentEncodedPath = path
        parts.percentEncodedQuery = nil
        parts.fragment = nil
        return parts.url
    }

    static func origin(of url: URL) -> String? {
        onOrigin(of: url, path: "")?.absoluteString
    }
}

/// Which hosts one server's sign-in may use.
struct MCPSignInHostRules: Sendable {
    /// The MCP server itself, at the address the wearer or the catalogue gave.
    let server: URL
    /// The hosts a catalogue entry lists; nil for a server the wearer added, which shows a
    /// confirmation instead.
    var pinnedHosts: Set<String>?

    /// `raw` as an address this sign-in may use. A private address is taken only on the server's
    /// own host and port: another server must not point the phone at things on the wearer's network.
    /// The check reads the address as written; it does not look a name up.
    func check(_ raw: String) throws -> URL {
        let url = try MCPAuthAddress.secure(raw)
        guard let host = MCPAuthAddress.asciiHost(of: url) else { throw MCPAuthError.addressNotSecure }
        if MCPAuthAddress.isPrivate(host), !MCPAuthAddress.sameOrigin(url, server) {
            throw MCPAuthError.privateSignInAddress
        }
        if let pinnedHosts, !pinnedHosts.contains(host) { throw MCPAuthError.unexpectedSignInHost }
        return url
    }
}
