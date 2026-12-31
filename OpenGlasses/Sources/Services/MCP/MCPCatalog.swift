import Foundation

/// A field the user fills to complete a catalogue server's URL — e.g. a Home Assistant host. The
/// `key` is substituted into `MCPCatalogEntry.urlTemplate` as `{key}`.
struct MCPCatalogField: Decodable, Identifiable, Equatable {
    let key: String
    let label: String
    var placeholder: String = ""

    var id: String { key }

    private enum CodingKeys: String, CodingKey { case key, label, placeholder }

    // Explicit decoder: Swift's *synthesized* Decodable ignores a property's default value and
    // demands every key, so `placeholder` must be decoded as optional to keep its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        label = try c.decode(String.self, forKey: .label)
        placeholder = try c.decodeIfPresent(String.self, forKey: .placeholder) ?? ""
    }
}

/// How a catalogue entry authenticates, with a human hint for the install screen. For
/// `kind: "header"`, `header` names the custom header the token is sent under
/// (`{"kind":"header","header":"X-API-Key"}`) — BM P6.
struct MCPCatalogAuth: Decodable, Equatable {
    let kind: MCPAuthKind
    var hint: String = ""
    var header: String = ""

    private enum CodingKeys: String, CodingKey { case kind, hint, header }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(MCPAuthKind.self, forKey: .kind)
        hint = try c.decodeIfPresent(String.self, forKey: .hint) ?? ""
        header = try c.decodeIfPresent(String.self, forKey: .header) ?? ""
    }
}

/// One vetted, one-tap MCP server, decoded from the bundled `mcp-catalog.json`.
///
/// An install renders `fields`, substitutes them into `urlTemplate`, and produces an ordinary
/// [[MCPServerConfig]] that flows through the *exact* discovery → Plan R screen → router path that
/// a hand-added server uses. The catalogue is convenience over the existing primitive, not a new
/// subsystem — one install funnel, one screen, one router (the "single governance path").
struct MCPCatalogEntry: Decodable, Identifiable, Equatable {
    let id: String
    let label: String
    /// The heading this entry sits under in the list; empty for none.
    var group: String = ""
    let transport: MCPTransportKind
    let urlTemplate: String
    let auth: MCPCatalogAuth
    var fields: [MCPCatalogField] = []
    var scopes: [String] = []
    var icon: String = "puzzlepiece.extension"
    var notes: String = ""
    /// Whether this server may only be installed with Agent Mode on. The catalogue had no agent
    /// gate at all before, and the entries that shipped without one keep the default — a row
    /// opts *in* to the gate, so nothing changes for a server that never asked for it.
    var requiresAgentMode: Bool = false
    /// The only hosts this entry's sign-in may use (Plan OY P3). What the server says about signing
    /// in is refused if it names another, which is why an install needs no confirmation.
    var signInHosts: [String] = []
    /// The app's client id at a sign-in server that takes no other way of naming it.
    var clientID: String?

    enum CodingKeys: String, CodingKey {
        case id, label, group, transport
        case urlTemplate = "url_template"
        case auth, fields, scopes, icon, notes
        case requiresAgentMode = "requires_agent_mode"
        case signInHosts = "sign_in_hosts"
        case clientID = "client_id"
    }

    // `id`/`label`/`urlTemplate` decode leniently (default ""), so a present-but-empty value is
    // caught and *reported* by `validationError` rather than silently dropped at decode time;
    // `transport`/`auth` are required; the rest keep their defaults (synthesized Decodable can't).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id          = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        label       = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        group       = try c.decodeIfPresent(String.self, forKey: .group) ?? ""
        transport   = try c.decode(MCPTransportKind.self, forKey: .transport)
        urlTemplate = try c.decodeIfPresent(String.self, forKey: .urlTemplate) ?? ""
        auth        = try c.decode(MCPCatalogAuth.self, forKey: .auth)
        fields      = try c.decodeIfPresent([MCPCatalogField].self, forKey: .fields) ?? []
        scopes      = try c.decodeIfPresent([String].self, forKey: .scopes) ?? []
        icon        = try c.decodeIfPresent(String.self, forKey: .icon) ?? "puzzlepiece.extension"
        notes       = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        requiresAgentMode = try c.decodeIfPresent(Bool.self, forKey: .requiresAgentMode) ?? false
        signInHosts = try c.decodeIfPresent([String].self, forKey: .signInHosts) ?? []
        clientID    = try c.decodeIfPresent(String.self, forKey: .clientID)
    }
}

extension MCPCatalogEntry {
    /// Whether the wearer signs in on the server's own page, rather than pasting a token.
    var signsIn: Bool { auth.kind == .oauth }

    /// Placeholder keys referenced by `urlTemplate`, e.g. `http://{host}:8123/sse` → `["host"]`.
    var placeholderKeys: [String] {
        Self.placeholderRegex
            .matches(in: urlTemplate, range: NSRange(urlTemplate.startIndex..., in: urlTemplate))
            .compactMap { match in
                guard let range = Range(match.range(at: 1), in: urlTemplate) else { return nil }
                return String(urlTemplate[range])
            }
    }

    /// Fill `urlTemplate` from `values`. Returns `nil` if any placeholder is missing or blank, so a
    /// half-completed install can't produce a broken URL.
    func resolvedURL(from values: [String: String]) -> String? {
        var url = urlTemplate
        for key in placeholderKeys {
            guard let raw = values[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return nil
            }
            url = url.replacingOccurrences(of: "{\(key)}", with: raw)
        }
        return url
    }

    /// Build the `MCPServerConfig` for a one-tap install. Crucially this defaults the egress policy
    /// to **`.redact`** (never `.allow`): a vetted, convenient install still funnels through the
    /// Plan R outbound screen, and — being an ordinary config — its tools are scanned by
    /// `ToolDefinitionScanner` at discovery. For `bearer`, `token` is prefilled as an `Authorization`
    /// header; for `header`, `token` is sent verbatim under the entry's custom header name (BM P6);
    /// `oauth`/`none` leave `headers` empty: a sign-in's token is kept in the Keychain and never in a
    /// server's settings. Returns `nil` if the URL can't be resolved from `values`.
    func makeServerConfig(values: [String: String] = [:], token: String? = nil) -> MCPServerConfig? {
        guard let url = resolvedURL(from: values) else { return nil }

        var headers: [String: String] = [:]
        let trimmedToken = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch auth.kind {
        case .bearer where !trimmedToken.isEmpty:
            headers["Authorization"] = trimmedToken.lowercased().hasPrefix("bearer ") ? trimmedToken : "Bearer \(trimmedToken)"
        case .header where !trimmedToken.isEmpty:
            let name = auth.header.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { headers[name] = trimmedToken }
        default:
            break
        }

        return MCPServerConfig(
            id: UUID().uuidString,
            label: label,
            url: url,
            headers: headers,
            enabled: true,
            policy: .redact,        // SAFE DEFAULT — one-tap convenience never outruns the Plan R screen.
            transport: transport,
            authKind: auth.kind,
            catalogueID: id
        )
    }

    /// Why this entry is unfit to install, or `nil` if it's valid. Used to drop malformed rows so a
    /// single bad entry can't sink the whole catalogue.
    var validationError: String? {
        if id.trimmingCharacters(in: .whitespaces).isEmpty { return "missing id" }
        if label.trimmingCharacters(in: .whitespaces).isEmpty { return "missing label" }
        if urlTemplate.trimmingCharacters(in: .whitespaces).isEmpty { return "missing url_template" }
        if auth.kind == .header, auth.header.trimmingCharacters(in: .whitespaces).isEmpty {
            return "auth kind 'header' requires a header name"
        }

        // Every placeholder the URL references must have a matching field, or install can never
        // complete it.
        let fieldKeys = Set(fields.map(\.key))
        for key in placeholderKeys where !fieldKeys.contains(key) {
            return "url_template references {\(key)} with no matching field"
        }
        return signsIn ? signInError : nil
    }

    private var signInError: String? {
        // A field in the address would let whoever fills it choose the server that gets the token.
        guard placeholderKeys.isEmpty, (try? MCPAuthAddress.secure(urlTemplate)) != nil else {
            return "an entry that signs in requires one fixed https address"
        }
        if signInHosts.isEmpty { return "an entry that signs in requires sign_in_hosts" }
        for host in signInHosts {
            // As the app reads a host from an address, or it would never match one.
            guard let url = URL(string: "https://" + host), MCPAuthAddress.asciiHost(of: url) == host,
                  !MCPAuthAddress.isPrivate(host) else {
                return "sign_in_hosts holds something other than a public host name"
            }
        }
        return nil
    }

    private static let placeholderRegex = try! NSRegularExpression(pattern: #"\{([A-Za-z0-9_]+)\}"#)
}

/// A loaded, validated catalogue of one-tap MCP servers.
struct MCPCatalog: Equatable {
    let version: Int
    let entries: [MCPCatalogEntry]

    struct Group: Identifiable, Equatable {
        let title: String
        var entries: [MCPCatalogEntry]
        var id: String { title }
    }

    /// The entries under their headings, both in the order the file has them.
    var groups: [Group] {
        entries.reduce(into: []) { groups, entry in
            if let index = groups.firstIndex(where: { $0.title == entry.group }) {
                groups[index].entries.append(entry)
            } else {
                groups.append(Group(title: entry.group, entries: [entry]))
            }
        }
    }

    /// Decode + validate a catalogue from JSON `{ "version": Int, "servers": [...] }`. Throws only
    /// if the top-level shape is un-decodable; individual malformed/duplicate entries are dropped
    /// (a bad row shouldn't sink the catalogue). Use `loadStrict` to inspect what was rejected.
    static func load(from data: Data) throws -> MCPCatalog {
        try loadStrict(from: data).catalog
    }

    /// As `load`, additionally returning a human-readable list of rejected entries (for tests/logs).
    static func loadStrict(from data: Data) throws -> (catalog: MCPCatalog, rejected: [String]) {
        let raw = try JSONDecoder().decode(RawCatalog.self, from: data)

        var valid: [MCPCatalogEntry] = []
        var rejected: [String] = []
        var seenIDs = Set<String>()

        for entry in raw.servers {
            if let reason = entry.validationError {
                rejected.append("\(entry.id.isEmpty ? "<no id>" : entry.id): \(reason)")
            } else if !seenIDs.insert(entry.id).inserted {
                rejected.append("\(entry.id): duplicate id")
            } else {
                valid.append(entry)
            }
        }
        return (MCPCatalog(version: raw.version, entries: valid), rejected)
    }

    /// The entry whose sign-in hosts hold for `server`: the one it was installed from, while its
    /// address is still that entry's. A server whose address was changed, or that only says it came
    /// from here, gets nil and is treated as one the wearer added.
    func signInEntry(for server: MCPServerConfig) -> MCPCatalogEntry? {
        guard let id = server.catalogueID else { return nil }
        return entries.first { $0.id == id && $0.signsIn && $0.urlTemplate == server.url }
    }

    /// Load the catalogue shipped in the app bundle. Returns `nil` if the resource is absent or
    /// unparseable — callers fall back to the manual "Add" path.
    static func bundled(_ bundle: Bundle = .main) -> MCPCatalog? {
        guard let url = bundle.url(forResource: "mcp-catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? load(from: data)
    }

    /// Top-level decoder that tolerates a single malformed `servers` element rather than failing the
    /// whole decode. Each element is decoded through `Throwable`, which captures any per-entry error
    /// (and, critically, always advances the unkeyed container's index so this can't loop).
    private struct RawCatalog: Decodable {
        let version: Int
        let servers: [MCPCatalogEntry]

        enum CodingKeys: String, CodingKey { case version, servers }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1

            var list = try container.nestedUnkeyedContainer(forKey: .servers)
            var parsed: [MCPCatalogEntry] = []
            while !list.isAtEnd {
                let element = try list.decode(Throwable<MCPCatalogEntry>.self)
                if case .success(let entry) = element.result {
                    parsed.append(entry)
                }
            }
            servers = parsed
        }
    }

    /// Wraps a `Decodable` so a failed element decode is captured instead of thrown — letting a
    /// lossy array skip bad rows without aborting the rest.
    private struct Throwable<T: Decodable>: Decodable {
        let result: Result<T, Error>
        init(from decoder: Decoder) throws {
            result = Result { try T(from: decoder) }
        }
    }
}
