import Foundation
import Network
import Security
import Darwin
import os.lock

/// A narrow HTTP client for attacker-selected URLs. Each hop is resolved once, every returned
/// address is classified, and the socket connects to one approved numeric address while TLS still
/// verifies the original hostname. Redirects are parsed by this client rather than URLSession.
///
/// `fetch` is a GET that follows redirects itself. `send` is one request — GET or POST, with the
/// caller's headers and body — over exactly one hop: a redirect comes back as itself, `location`
/// header and all, so a caller with its own allowlist (a recipe add-on's sandbox) judges every hop.
struct BoundedHTTPClient {
    struct Profile: Equatable {
        let name: String
        let maximumBytes: Int
        let acceptedMIMETypes: Set<String>
        let maximumRedirects: Int
        let allowsPrivateHTTP: Bool
        /// Outer bound on the whole fetch, redirects included.
        let totalTimeout: TimeInterval
        /// How long the peer may hold an accepted connection before sending its first byte.
        let firstByteTimeout: TimeInterval
        /// The largest gap allowed between two delivered chunks once bytes are flowing.
        let idleTimeout: TimeInterval
        /// Whether an error answer (4xx or 5xx) reaches the caller as its status alone, its body
        /// never read and its content type never checked. Off by default: the other profiles'
        /// callers read a host's error page as a refusal of its type. On for a lookup whose caller
        /// tells "the host looked and found nothing" (404, 410) from "the host could not look"
        /// (5xx), which an edge's own HTML error page would otherwise blur (Plan LS).
        let readsOnlyTheStatusOfAnError: Bool
        /// Whether, beyond `acceptedMIMETypes`, any `text/…` type and any `…+json` type is accepted.
        /// Off by default; on for a recipe add-on's step, which reads whatever public JSON or text
        /// API the add-on names.
        let acceptsTextAndJSONFamilies: Bool

        /// Three deadlines rather than one, because a single total budget lets a hostile peer
        /// accept the connection and then hold a socket, a task and a staging file open for the
        /// entire window while sending nothing: `firstByteTimeout` bounds "connected and went
        /// quiet", `idleTimeout` bounds "started, then stalled mid-body", and `totalTimeout`
        /// stays the outer bound. The public profiles are tight because they talk to CDNs and
        /// static hosting; the Debug-only internal profile is deliberately loose because its peer
        /// is a hand-run script on the developer's own LAN that may be started after the fetch.
        init(
            name: String,
            maximumBytes: Int,
            acceptedMIMETypes: Set<String>,
            maximumRedirects: Int,
            allowsPrivateHTTP: Bool,
            totalTimeout: TimeInterval,
            firstByteTimeout: TimeInterval = 8,
            idleTimeout: TimeInterval = 5,
            readsOnlyTheStatusOfAnError: Bool = false,
            acceptsTextAndJSONFamilies: Bool = false
        ) {
            self.name = name
            self.maximumBytes = maximumBytes
            self.acceptedMIMETypes = acceptedMIMETypes
            self.maximumRedirects = maximumRedirects
            self.allowsPrivateHTTP = allowsPrivateHTTP
            self.totalTimeout = totalTimeout
            self.firstByteTimeout = firstByteTimeout
            self.idleTimeout = idleTimeout
            self.readsOnlyTheStatusOfAnError = readsOnlyTheStatusOfAnError
            self.acceptsTextAndJSONFamilies = acceptsTextAndJSONFamilies
        }

        /// Whether a response's MIME type (lowercased, without parameters) is one this profile reads.
        func accepts(mimeType mime: String) -> Bool {
            if acceptedMIMETypes.contains(mime) { return true }
            guard acceptsTextAndJSONFamilies else { return false }
            return mime.hasPrefix("text/") || mime.hasSuffix("+json")
        }

        static let qrContext = Profile(
            name: "qrContext",
            maximumBytes: 256 * 1024,
            acceptedMIMETypes: ["application/json", "text/plain", "text/html"],
            maximumRedirects: 3,
            allowsPrivateHTTP: false,
            totalTimeout: 20,
            firstByteTimeout: 8,
            idleTimeout: 5
        )

        static let signedCatalog = Profile(
            name: "signedCatalog",
            maximumBytes: 512 * 1024,
            acceptedMIMETypes: ["application/json"],
            maximumRedirects: 3,
            allowsPrivateHTTP: false,
            totalTimeout: 20,
            firstByteTimeout: 8,
            idleTimeout: 5
        )

        static let skillPack = Profile(
            name: "skillPack",
            maximumBytes: SkillPackArchive.maxArchiveBytes,
            acceptedMIMETypes: ["application/zip", "application/octet-stream", "application/x-zip-compressed"],
            maximumRedirects: 3,
            allowsPrivateHTTP: false,
            // A pack is up to 8 MiB from static hosting: the same "answer promptly" expectation,
            // with a little more room between chunks than a small JSON document needs.
            totalTimeout: 30,
            firstByteTimeout: 10,
            idleTimeout: 8
        )

        /// A vault received from a publisher's link (Plan FS §3). The largest thing this client
        /// fetches by a wide margin, because the point of a received vault is that the manuals
        /// come already extracted — so the byte cap is the feature's own ceiling and the deadlines
        /// are sized for a long transfer on a phone connection rather than for a JSON document.
        static let vaultArchive = Profile(
            name: "vaultArchive",
            maximumBytes: Config.vaultLinkMaxBytes,
            acceptedMIMETypes: ["application/zip", "application/octet-stream", "application/x-zip-compressed"],
            maximumRedirects: 3,
            allowsPrivateHTTP: false,
            totalTimeout: 900,
            firstByteTimeout: 15,
            idleTimeout: 20
        )

        /// An organisation configuration profile (Plan CT): a few kilobytes of signed text from
        /// the organisation's own hosting, so the cap and deadlines are a small document's.
        static let orgProfile = Profile(
            name: "orgProfile",
            maximumBytes: 64 * 1024,
            acceptedMIMETypes: ["text/plain", "application/json", "application/octet-stream"],
            maximumRedirects: 3,
            allowsPrivateHTTP: false,
            totalTimeout: 20,
            firstByteTimeout: 8,
            idleTimeout: 5
        )

        /// A sealed licence for an activation key (Plan CT 3a): a few hundred bytes of base64 from
        /// the licence host or the public site. An error answer reaches the resolver as its status
        /// alone (Plan LS), so a 404 or 410 means the host looked and a 5xx means it could not,
        /// whatever error page came with it. A 2xx in HTML is still refused: it is never a file.
        static let activationKey = Profile(
            name: "activationKey",
            maximumBytes: 8 * 1024,
            acceptedMIMETypes: ["application/octet-stream", "text/plain"],
            maximumRedirects: 3,
            allowsPrivateHTTP: false,
            totalTimeout: 20,
            firstByteTimeout: 8,
            idleTimeout: 5,
            readsOnlyTheStatusOfAnError: true
        )

        /// A supplier's signed in-store card (Plan NS P5): one small JSON document from the licence
        /// host, read by its id. No redirect is followed, so the card is read from the pinned host
        /// only. An error answer reaches the caller as its status alone, so a 404 or 410 means the
        /// host looked and there is no card, and a 5xx that it could not look.
        static let supplierCard = Profile(
            name: "supplierCard",
            maximumBytes: SupplierCardContract.maximumDocumentBytes,
            acceptedMIMETypes: ["application/json"],
            maximumRedirects: 0,
            allowsPrivateHTTP: false,
            totalTimeout: 20,
            firstByteTimeout: 8,
            idleTimeout: 5,
            readsOnlyTheStatusOfAnError: true
        )

        /// A recipe add-on file from a link (Plan GF): one small JSON document — the bare file or
        /// its signed envelope, which wraps the file's bytes in base64 and so is the larger of the
        /// two. Static hosting often labels JSON `text/plain`; the bytes are decoded and validated
        /// whatever the label says.
        static let recipeAddOn = Profile(
            name: "recipeAddOn",
            maximumBytes: AddOnSignature.maxEnvelopeBytes,
            acceptedMIMETypes: ["application/json", "text/plain"],
            maximumRedirects: 3,
            allowsPrivateHTTP: false,
            totalTimeout: 20,
            firstByteTimeout: 8,
            idleTimeout: 5
        )

        /// A documentation page the assistant reads while it builds an add-on the wearer asked
        /// for (the self-built add-on flow): one public HTML, JSON or text page, at most 256 KB,
        /// at most three per building session (`AddOnAuthoringSession`). The text is shown to the
        /// authoring model only as untrusted data.
        static let addOnAuthoring = Profile(
            name: "addOnAuthoring",
            maximumBytes: 256 * 1024,
            acceptedMIMETypes: ["text/html", "application/json", "text/plain"],
            maximumRedirects: 3,
            allowsPrivateHTTP: false,
            totalTimeout: 20,
            firstByteTimeout: 8,
            idleTimeout: 5,
            acceptsTextAndJSONFamilies: true
        )

        /// One `http` step of a running recipe add-on, sent with `send` (one hop: the add-on's
        /// sandbox follows each redirect itself, after checking it against the add-on's own
        /// allowlist). JSON or text of any kind; an error answer arrives as its status alone, so
        /// a host's HTML error page reads as "the host said no" rather than as a transport fault.
        static func recipeAddOnStep(timeout: TimeInterval, maximumBytes: Int) -> Profile {
            Profile(
                name: "recipeAddOnStep",
                maximumBytes: maximumBytes,
                acceptedMIMETypes: ["application/json"],
                maximumRedirects: 0,
                allowsPrivateHTTP: false,
                totalTimeout: max(1, timeout),
                firstByteTimeout: min(10, max(1, timeout)),
                idleTimeout: 5,
                readsOnlyTheStatusOfAnError: true,
                acceptsTextAndJSONFamilies: true
            )
        }

        #if DEBUG
        static let internalSkillPack = Profile(
            name: "internalSkillPack",
            maximumBytes: SkillPackArchive.maxArchiveBytes,
            acceptedMIMETypes: ["application/zip", "application/octet-stream", "application/x-zip-compressed"],
            maximumRedirects: 0,
            allowsPrivateHTTP: true,
            totalTimeout: 30,
            firstByteTimeout: 20,
            idleTimeout: 15
        )
        #endif
    }

    struct PinnedRequest: Equatable {
        let url: URL
        let address: String
        let host: String
        let port: UInt16
        let usesTLS: Bool
        /// `GET` unless `send` was asked for a `POST`.
        var method: String = "GET"
        /// The caller's own header fields, already sanitised (`sanitisedRequestHeaders`).
        var headerFields: [String: String] = [:]
        /// A `POST` body; nil for a `GET`.
        var body: Data? = nil
    }

    /// One request for `send`: the method, the URL, the caller's headers and an optional body.
    struct OutboundRequest: Equatable {
        let method: String
        let url: URL
        let headers: [String: String]
        let body: Data?

        init(method: String = "GET", url: URL, headers: [String: String] = [:], body: Data? = nil) {
            self.method = method
            self.url = url
            self.headers = headers
            self.body = body
        }
    }

    /// The methods `send` will put on the wire.
    static let sendableMethods: Set<String> = ["GET", "POST"]
    /// The most body bytes `send` will send.
    static let maximumRequestBodyBytes = 64 * 1024

    /// Header names the client sets itself, or that would change how the connection is framed or
    /// whom it talks to. A caller's value for any of them is dropped, never sent.
    static let reservedRequestHeaders: Set<String> = [
        "host", "content-length", "connection", "transfer-encoding", "te", "upgrade", "expect",
        "keep-alive", "accept-encoding", "user-agent", "cookie", "cookie2",
    ]

    /// A caller's header fields made safe to write: names must be RFC 7230 tokens and not reserved
    /// (`reservedRequestHeaders`, any `proxy-…`), values lose every control character, so no
    /// value can end a line and start another.
    static func sanitisedRequestHeaders(_ headers: [String: String]) -> [String: String] {
        let token = CharacterSet(charactersIn: "!#$%&'*+-.^_`|~0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
        var out: [String: String] = [:]
        for (name, value) in headers {
            let lower = name.lowercased()
            guard !name.isEmpty, name.unicodeScalars.allSatisfy({ token.contains($0) }),
                  !reservedRequestHeaders.contains(lower), !lower.hasPrefix("proxy-") else { continue }
            let cleaned = String(String.UnicodeScalarView(value.unicodeScalars.filter {
                !CharacterSet.controlCharacters.contains($0)
            })).trimmingCharacters(in: .whitespaces)
            out[name] = cleaned
        }
        return out
    }

    /// The bytes written for one request: the request line, `Host`, `Accept` (the caller's when it
    /// set one, else the profile's types), the fixed framing headers, the caller's sanitised
    /// headers in name order, `Content-Length` for a body, then the body. Pure, so the wire shape
    /// is asserted without a socket.
    static func requestBytes(plan: PinnedConnectionPlan, request: PinnedRequest, profile: Profile) -> Data {
        var extra = request.headerFields
        let callerAccept = extra.first { $0.key.lowercased() == "accept" }
        extra = extra.filter { $0.key.lowercased() != "accept" }
        let accept = callerAccept?.value ?? profile.acceptedMIMETypes.sorted().joined(separator: ", ")
        var head = "\(request.method) \(plan.requestTarget) HTTP/1.1\r\nHost: \(plan.hostHeader)\r\nAccept: \(accept)\r\nAccept-Encoding: identity\r\nConnection: close\r\nUser-Agent: OpenGlasses/BoundedFetch\r\n"
        for name in extra.keys.sorted() {
            head += "\(name): \(extra[name] ?? "")\r\n"
        }
        if let body = request.body {
            head += "Content-Length: \(body.count)\r\n"
        }
        head += "\r\n"
        var bytes = Data(head.utf8)
        if let body = request.body { bytes.append(body) }
        return bytes
    }

    /// Where the socket goes versus which name the peer must prove it owns.
    ///
    /// The endpoint is the approved numeric peer that DNS classification pinned; the TLS server
    /// name, the certificate-policy hostname and the `Host:` header all stay the request's own
    /// hostname, so pinning the address never quietly becomes "trust whatever certificate this IP
    /// literal presents". Split out of the transport as a value so that retention is asserted
    /// without opening a socket.
    struct PinnedConnectionPlan: Equatable {
        /// The numeric address the connection is pinned to.
        let endpointHost: String
        let port: UInt16
        let usesTLS: Bool
        /// SNI name and `SecPolicyCreateSSL` hostname — one field because they must never differ.
        /// Nil only for the Debug-only cleartext profile, which has no certificate to check.
        let tlsServerName: String?
        /// `Host:` header value: bracketed for IPv6 literals, carrying an explicit port only when
        /// the URL did.
        let hostHeader: String
        /// Origin-form request target (path plus query), percent-encoding preserved.
        let requestTarget: String

        init?(request: PinnedRequest) {
            guard let components = URLComponents(url: request.url, resolvingAgainstBaseURL: false) else {
                return nil
            }
            endpointHost = request.address
            port = request.port
            usesTLS = request.usesTLS
            tlsServerName = request.usesTLS ? request.host : nil
            let bracketed = request.host.contains(":") ? "[\(request.host)]" : request.host
            hostHeader = request.url.port == nil ? bracketed : "\(bracketed):\(request.port)"
            let path = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
            requestTarget = path + (components.percentEncodedQuery.map { "?\($0)" } ?? "")
        }

        /// The hostname the certificate must be valid for. Identical to `tlsServerName` by
        /// construction: the pinned numeric peer is never a name to verify against.
        var certificateHostname: String? { tlsServerName }
    }

    struct Response: Equatable {
        let statusCode: Int
        let headers: [String: String]
        let finalURL: URL
        let byteCount: Int
    }

    enum ClientError: Error, Equatable, CustomStringConvertible {
        case invalidURL
        case credentialsOrFragment
        case disallowedScheme
        case disallowedPort
        case resolutionFailed
        case disallowedAddress
        case mixedAddressPolicy
        case redirectMissingLocation
        case redirectLoop
        case tooManyRedirects
        case insecureRedirect
        case badResponse
        case unsupportedTransferEncoding
        case unsupportedContentEncoding
        case unacceptableMIMEType
        case responseTooLarge
        case truncatedResponse
        case timeout
        case firstByteTimeout
        case idleTimeout
        case transport

        var description: String {
            switch self {
            case .invalidURL: return "invalid URL"
            case .credentialsOrFragment: return "credentials and fragments are not allowed"
            case .disallowedScheme: return "only public HTTPS is allowed"
            case .disallowedPort: return "the destination port is not allowed"
            case .resolutionFailed: return "the destination could not be resolved"
            case .disallowedAddress, .mixedAddressPolicy: return "the destination resolved to a private or reserved network"
            case .redirectMissingLocation: return "the redirect had no valid destination"
            case .redirectLoop: return "the redirect looped"
            case .tooManyRedirects: return "too many redirects"
            case .insecureRedirect: return "the redirect weakened transport security"
            case .badResponse: return "the server returned an invalid response"
            case .unsupportedTransferEncoding: return "the response transfer encoding is unsupported"
            case .unsupportedContentEncoding: return "compressed HTTP responses are not accepted"
            case .unacceptableMIMEType: return "the response content type is not allowed"
            case .responseTooLarge: return "the response exceeded its byte limit"
            case .truncatedResponse: return "the response ended before its declared length"
            case .timeout: return "the request timed out"
            case .firstByteTimeout: return "the server accepted the connection but sent nothing"
            case .idleTimeout: return "the server stopped sending part-way through the response"
            case .transport: return "the secure connection failed"
            }
        }

        /// The case for a log line. `description` is a sentence, which `SafeErrorSummary` never
        /// reads, so without this every refusal logged as the type name and the case's ordinal.
        var summary: SafeErrorSummary {
            let category: SafeErrorSummary.Category
            let name: String
            switch self {
            case .invalidURL: (category, name) = (.badURL, "invalidURL")
            case .credentialsOrFragment: (category, name) = (.badURL, "credentialsOrFragment")
            case .disallowedScheme: (category, name) = (.refused, "disallowedScheme")
            case .disallowedPort: (category, name) = (.refused, "disallowedPort")
            case .resolutionFailed: (category, name) = (.cannotConnect, "resolutionFailed")
            case .disallowedAddress: (category, name) = (.refused, "disallowedAddress")
            case .mixedAddressPolicy: (category, name) = (.refused, "mixedAddressPolicy")
            case .redirectMissingLocation: (category, name) = (.badServerResponse, "redirectMissingLocation")
            case .redirectLoop: (category, name) = (.badServerResponse, "redirectLoop")
            case .tooManyRedirects: (category, name) = (.badServerResponse, "tooManyRedirects")
            case .insecureRedirect: (category, name) = (.refused, "insecureRedirect")
            case .badResponse: (category, name) = (.badServerResponse, "badResponse")
            case .unsupportedTransferEncoding: (category, name) = (.badServerResponse, "unsupportedTransferEncoding")
            case .unsupportedContentEncoding: (category, name) = (.badServerResponse, "unsupportedContentEncoding")
            case .unacceptableMIMEType: (category, name) = (.badServerResponse, "unacceptableMIMEType")
            case .responseTooLarge: (category, name) = (.badServerResponse, "responseTooLarge")
            case .truncatedResponse: (category, name) = (.badServerResponse, "truncatedResponse")
            case .timeout: (category, name) = (.timedOut, "timeout")
            case .firstByteTimeout: (category, name) = (.timedOut, "firstByteTimeout")
            case .idleTimeout: (category, name) = (.timedOut, "idleTimeout")
            case .transport: (category, name) = (.cannotConnect, "transport")
            }
            return SafeErrorSummary(category: category, detail: PrivacyToken(name))
        }
    }

    typealias Resolver = (String) async throws -> [String]
    typealias BodySink = (Data) throws -> Void
    typealias Transport = (PinnedRequest, Profile, BodySink) async throws -> Response

    private let resolve: Resolver
    private let transport: Transport

    init(
        resolve: @escaping Resolver = BoundedHTTPClient.resolveHost,
        transport: @escaping Transport = BoundedHTTPClient.performPinnedRequest
    ) {
        self.resolve = resolve
        self.transport = transport
    }

    func fetch(
        _ initialURL: URL,
        profile: Profile,
        bodySink: @escaping BodySink
    ) async throws -> Response {
        try await withThrowingTaskGroup(of: Response.self) { group in
            group.addTask {
                try await fetchWithoutTimeout(initialURL, profile: profile, bodySink: bodySink)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(profile.totalTimeout * 1_000_000_000))
                throw ClientError.timeout
            }
            guard let first = try await group.next() else { throw ClientError.transport }
            group.cancelAll()
            return first
        }
    }

    func fetchData(_ url: URL, profile: Profile) async throws -> (Data, Response) {
        var body = Data()
        let response = try await fetch(url, profile: profile) { body.append($0) }
        return (body, response)
    }

    /// One request over one hop. The address checks, deadlines, byte cap and MIME rules are the
    /// profile's, exactly as for `fetch`; the difference is that a 3xx is returned (its body never
    /// read) rather than followed, and the method may be `POST` with a body of at most
    /// `maximumRequestBodyBytes`. Caller headers are sanitised first (`sanitisedRequestHeaders`).
    func send(_ outbound: OutboundRequest, profile: Profile,
              bodySink: @escaping BodySink) async throws -> Response {
        let method = outbound.method.uppercased()
        guard Self.sendableMethods.contains(method) else { throw ClientError.invalidURL }
        if let body = outbound.body {
            guard method == "POST", body.count <= Self.maximumRequestBodyBytes else {
                throw ClientError.invalidURL
            }
        }
        return try await withThrowingTaskGroup(of: Response.self) { group in
            group.addTask {
                var request = try await pinnedRequest(for: outbound.url, profile: profile)
                request.method = method
                request.headerFields = Self.sanitisedRequestHeaders(outbound.headers)
                request.body = outbound.body
                return try await transport(request, profile, bodySink)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(profile.totalTimeout * 1_000_000_000))
                throw ClientError.timeout
            }
            guard let first = try await group.next() else { throw ClientError.transport }
            group.cancelAll()
            return first
        }
    }

    private func fetchWithoutTimeout(
        _ initialURL: URL,
        profile: Profile,
        bodySink: @escaping BodySink
    ) async throws -> Response {
        var current = initialURL
        var visited = Set<String>()
        for hop in 0...profile.maximumRedirects {
            let request = try await pinnedRequest(for: current, profile: profile)
            let key = canonicalRedirectKey(current)
            guard visited.insert(key).inserted else { throw ClientError.redirectLoop }

            // The transport parses the response head before delivering body bytes and suppresses
            // redirect bodies, so a final response can flow straight to the caller's bounded sink.
            let response = try await transport(request, profile, bodySink)
            guard Self.redirectStatusCodes.contains(response.statusCode) else {
                return response
            }
            guard hop < profile.maximumRedirects else { throw ClientError.tooManyRedirects }
            guard let rawLocation = response.headers["location"],
                  let next = URL(string: rawLocation, relativeTo: current)?.absoluteURL else {
                throw ClientError.redirectMissingLocation
            }
            if current.scheme?.lowercased() == "https", next.scheme?.lowercased() != "https" {
                throw ClientError.insecureRedirect
            }
            current = next
        }
        throw ClientError.tooManyRedirects
    }

    private func pinnedRequest(for url: URL, profile: Profile) async throws -> PinnedRequest {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty else {
            throw ClientError.invalidURL
        }
        guard components.user == nil, components.password == nil, components.fragment == nil else {
            throw ClientError.credentialsOrFragment
        }

        let usesTLS: Bool
        switch scheme {
        case "https": usesTLS = true
        case "http" where profile.allowsPrivateHTTP: usesTLS = false
        default: throw ClientError.disallowedScheme
        }
        let defaultPort: UInt16 = usesTLS ? 443 : 80
        let portValue = components.port ?? Int(defaultPort)
        guard (1...65_535).contains(portValue),
              profile.allowsPrivateHTTP || portValue == Int(defaultPort) else {
            throw ClientError.disallowedPort
        }

        let addresses: [String]
        if Self.isNumericAddress(host) {
            addresses = [host]
        } else {
            do { addresses = try await resolve(host) }
            catch { throw ClientError.resolutionFailed }
        }
        guard !addresses.isEmpty else { throw ClientError.resolutionFailed }
        let blocked = addresses.map(URLFetchGuard.isBlockedHost)
        if profile.allowsPrivateHTTP && !usesTLS {
            guard blocked.allSatisfy({ $0 }) else { throw ClientError.mixedAddressPolicy }
        } else {
            guard blocked.allSatisfy({ !$0 }) else {
                throw blocked.contains(false) ? ClientError.mixedAddressPolicy : ClientError.disallowedAddress
            }
        }

        return PinnedRequest(
            url: url,
            address: addresses.sorted().first!,
            host: host,
            port: UInt16(portValue),
            usesTLS: usesTLS
        )
    }

    private func canonicalRedirectKey(_ url: URL) -> String {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let scheme = components?.scheme?.lowercased()
        let host = components?.host?.lowercased()
        components?.scheme = scheme
        components?.host = host
        return components?.string ?? url.absoluteString
    }

    private static let redirectStatusCodes: Set<Int> = [301, 302, 303, 307, 308]

    private static func isNumericAddress(_ host: String) -> Bool {
        var v4 = in_addr()
        var v6 = in6_addr()
        return host.withCString { inet_pton(AF_INET, $0, &v4) == 1 }
            || host.withCString { inet_pton(AF_INET6, $0, &v6) == 1 }
    }

    private static func resolveHost(_ host: String) async throws -> [String] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var hints = addrinfo(
                    ai_flags: AI_ADDRCONFIG,
                    ai_family: AF_UNSPEC,
                    ai_socktype: SOCK_STREAM,
                    ai_protocol: IPPROTO_TCP,
                    ai_addrlen: 0,
                    ai_canonname: nil,
                    ai_addr: nil,
                    ai_next: nil
                )
                var result: UnsafeMutablePointer<addrinfo>?
                guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else {
                    continuation.resume(throwing: ClientError.resolutionFailed)
                    return
                }
                defer { freeaddrinfo(first) }
                var addresses = Set<String>()
                var cursor: UnsafeMutablePointer<addrinfo>? = first
                while let item = cursor?.pointee {
                    var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(item.ai_addr, item.ai_addrlen, &buffer, socklen_t(buffer.count),
                                   nil, 0, NI_NUMERICHOST) == 0 {
                        addresses.insert(String(cString: buffer))
                    }
                    cursor = item.ai_next
                }
                continuation.resume(returning: addresses.sorted())
            }
        }
    }

    /// One response's inter-byte deadlines, pure over an injected clock.
    ///
    /// Only bytes the peer actually delivered move the clock: a response cannot buy itself more
    /// time with headers, a generous declared `Content-Length`, a redirect, or an empty read.
    struct ResponseDeadline: Equatable {
        let firstByteTimeout: TimeInterval
        let idleTimeout: TimeInterval
        private var lastProgress: TimeInterval
        private var sawBytes = false

        init(profile: Profile, startedAt: TimeInterval) {
            firstByteTimeout = profile.firstByteTimeout
            idleTimeout = profile.idleTimeout
            lastProgress = startedAt
        }

        /// Which failure a lapse in the current state is.
        var lapseError: ClientError { sawBytes ? .idleTimeout : .firstByteTimeout }

        /// Seconds the next chunk still has. Zero or less means the deadline has lapsed.
        func budget(now: TimeInterval) -> TimeInterval {
            lastProgress + (sawBytes ? idleTimeout : firstByteTimeout) - now
        }

        mutating func recordProgress(bytes: Int, at now: TimeInterval) {
            guard bytes > 0 else { return }
            sawBytes = true
            lastProgress = now
        }
    }

    enum ReceivedChunk: Equatable {
        case bytes(Data, complete: Bool)
        /// The budget expired before the peer delivered anything.
        case lapsed
    }

    /// Drives one response to completion under the profile's first-byte and idle deadlines.
    ///
    /// `receive` is handed the remaining budget and answers `.lapsed` when it runs out; `now` is a
    /// monotonic clock. Both are parameters so the two deadlines are exercised headlessly, with no
    /// socket and no real waiting.
    static func readResponse(
        into parser: HTTPResponseParser,
        profile: Profile,
        now: () -> TimeInterval,
        receive: (TimeInterval) async throws -> ReceivedChunk
    ) async throws -> Response {
        var deadline = ResponseDeadline(profile: profile, startedAt: now())
        while true {
            let budget = deadline.budget(now: now())
            guard budget > 0 else { throw deadline.lapseError }
            switch try await receive(budget) {
            case .lapsed:
                throw deadline.lapseError
            case .bytes(let data, let complete):
                // Judged against when the chunk actually landed, so a peer that dribbles one byte
                // after the deadline is still refused rather than granted a fresh window.
                let arrival = now()
                guard deadline.budget(now: arrival) > 0 else { throw deadline.lapseError }
                deadline.recordProgress(bytes: data.count, at: arrival)
                if !data.isEmpty, try parser.feed(data) { return try parser.response() }
                if complete { return try parser.finish() }
            }
        }
    }

    private static func performPinnedRequest(
        _ request: PinnedRequest,
        profile: Profile,
        sink: BodySink
    ) async throws -> Response {
        guard let plan = PinnedConnectionPlan(request: request) else { throw ClientError.invalidURL }

        let parameters: NWParameters
        if let serverName = plan.certificateHostname {
            let tls = NWProtocolTLS.Options()
            let queue = DispatchQueue(label: "nz.co.openglasses.bounded-http.verify")
            sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, serverName)
            sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")
            sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
                let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
                SecTrustSetPolicies(secTrust, SecPolicyCreateSSL(true, serverName as CFString))
                complete(SecTrustEvaluateWithError(secTrust, nil))
            }, queue)
            let tcp = NWProtocolTCP.Options()
            tcp.connectionTimeout = 10
            tcp.connectionDropTime = 5
            parameters = NWParameters(tls: tls, tcp: tcp)
        } else {
            let tcp = NWProtocolTCP.Options()
            tcp.connectionTimeout = 10
            tcp.connectionDropTime = 5
            parameters = NWParameters(tls: nil, tcp: tcp)
        }

        let connection = NWConnection(
            host: NWEndpoint.Host(plan.endpointHost),
            port: NWEndpoint.Port(rawValue: plan.port)!,
            using: parameters
        )
        let queue = DispatchQueue(label: "nz.co.openglasses.bounded-http.connection")
        connection.start(queue: queue)
        defer { connection.cancel() }

        return try await withoutActuallyEscaping(sink) { escapingSink in
            try await withTaskCancellationHandler(operation: {
                try await waitUntilReady(connection)
                try await send(requestBytes(plan: plan, request: request, profile: profile), on: connection)

                let parser = HTTPResponseParser(url: request.url, profile: profile, sink: escapingSink)
                return try await readResponse(
                    into: parser,
                    profile: profile,
                    now: { ProcessInfo.processInfo.systemUptime }
                ) { budget in
                    try await receive(on: connection, within: budget)
                }
            }, onCancel: {
                connection.cancel()
            })
        }
    }

    private static func waitUntilReady(_ connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let resolved = OSAllocatedUnfairLock(initialState: false)
            @Sendable func claim() -> Bool {
                resolved.withLock { alreadyResolved in
                    if alreadyResolved { return false }
                    alreadyResolved = true
                    return true
                }
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard claim() else { return }
                    continuation.resume()
                case .failed, .cancelled:
                    guard claim() else { return }
                    continuation.resume(throwing: ClientError.transport)
                default:
                    break
                }
            }
        }
    }

    private static func send(_ data: Data, on connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { error in
                if error == nil { continuation.resume() }
                else { continuation.resume(throwing: ClientError.transport) }
            })
        }
    }

    /// A single receive under a deadline. The read itself is not cooperatively cancellable, so a
    /// lapse cancels the connection, which is what makes the pending read complete and the child
    /// task finish rather than outliving the fetch.
    private static func receive(
        on connection: NWConnection,
        within budget: TimeInterval
    ) async throws -> ReceivedChunk {
        try await withThrowingTaskGroup(of: ReceivedChunk.self) { group in
            group.addTask {
                try await withTaskCancellationHandler {
                    let (bytes, complete) = try await receive(on: connection)
                    return ReceivedChunk.bytes(bytes, complete: complete)
                } onCancel: {
                    connection.cancel()
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(0, budget) * 1_000_000_000))
                return ReceivedChunk.lapsed
            }
            guard let first = try await group.next() else { throw ClientError.transport }
            group.cancelAll()
            return first
        }
    }

    private static func receive(on connection: NWConnection) async throws -> (Data, Bool) {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
                data, _, complete, error in
                if let error {
                    _ = error
                    continuation.resume(throwing: ClientError.transport)
                } else {
                    continuation.resume(returning: (data ?? Data(), complete))
                }
            }
        }
    }
}

final class HTTPResponseParser {
    private enum Mode {
        case headers
        case fixed(Int)
        case chunkSize
        case chunkData(Int)
        case chunkTerminator
        case chunkTrailer
        case untilClose
        case done
    }

    private let url: URL
    private let profile: BoundedHTTPClient.Profile
    private let sink: BoundedHTTPClient.BodySink
    private var buffer = Data()
    private var mode: Mode = .headers
    private var statusCode = 0
    private var headers: [String: String] = [:]
    private var delivered = 0

    init(url: URL, profile: BoundedHTTPClient.Profile, sink: @escaping BoundedHTTPClient.BodySink) {
        self.url = url
        self.profile = profile
        self.sink = sink
    }

    /// The most a response's status line and headers may take.
    static let maximumHeaderBytes = 32 * 1024

    func feed(_ data: Data) throws -> Bool {
        buffer.append(data)
        while true {
            switch mode {
            case .headers:
                // The limit is on the headers, not on what arrived with them: one read can carry
                // the headers and the first 64 KB of the body, and counting the body as headers
                // refused a sound download as `badResponse` whenever the network delivered that way.
                let window = buffer.startIndex..<min(buffer.endIndex, buffer.startIndex + Self.maximumHeaderBytes + 4)
                guard let range = buffer.range(of: Data("\r\n\r\n".utf8), in: window) else {
                    if buffer.count > Self.maximumHeaderBytes { throw BoundedHTTPClient.ClientError.badResponse }
                    return false
                }
                let head = buffer[..<range.lowerBound]
                buffer.removeSubrange(..<range.upperBound)
                try parseHeaders(Data(head))
            case .fixed(let remaining):
                if remaining == 0 { mode = .done; return true }
                guard !buffer.isEmpty else { return false }
                let count = min(remaining, buffer.count)
                try deliver(Data(buffer.prefix(count)))
                buffer.removeFirst(count)
                mode = .fixed(remaining - count)
            case .untilClose:
                if !buffer.isEmpty { try deliver(buffer); buffer.removeAll(keepingCapacity: true) }
                return false
            case .chunkSize:
                guard let range = buffer.range(of: Data("\r\n".utf8)) else {
                    if buffer.count > 128 { throw BoundedHTTPClient.ClientError.badResponse }
                    return false
                }
                let line = String(decoding: buffer[..<range.lowerBound], as: UTF8.self)
                buffer.removeSubrange(..<range.upperBound)
                let token = line.split(separator: ";", maxSplits: 1).first ?? ""
                guard let count = Int(token.trimmingCharacters(in: .whitespaces), radix: 16), count >= 0,
                      count <= profile.maximumBytes - delivered else {
                    throw BoundedHTTPClient.ClientError.responseTooLarge
                }
                mode = count == 0 ? .chunkTrailer : .chunkData(count)
            case .chunkData(let remaining):
                guard !buffer.isEmpty else { return false }
                let count = min(remaining, buffer.count)
                try deliver(Data(buffer.prefix(count)))
                buffer.removeFirst(count)
                mode = count == remaining ? .chunkTerminator : .chunkData(remaining - count)
            case .chunkTerminator:
                guard buffer.count >= 2 else { return false }
                guard buffer.prefix(2) == Data("\r\n".utf8) else {
                    throw BoundedHTTPClient.ClientError.badResponse
                }
                buffer.removeFirst(2)
                mode = .chunkSize
            case .chunkTrailer:
                if buffer.prefix(2) == Data("\r\n".utf8) {
                    buffer.removeFirst(2); mode = .done; return true
                }
                guard let range = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                    if buffer.count > 8 * 1024 { throw BoundedHTTPClient.ClientError.badResponse }
                    return false
                }
                buffer.removeSubrange(..<range.upperBound)
                mode = .done
                return true
            case .done:
                return true
            }
        }
    }

    func finish() throws -> BoundedHTTPClient.Response {
        if case .untilClose = mode {
            if !buffer.isEmpty { try deliver(buffer); buffer.removeAll() }
            mode = .done
        }
        guard case .done = mode else { throw BoundedHTTPClient.ClientError.truncatedResponse }
        return try response()
    }

    func response() throws -> BoundedHTTPClient.Response {
        guard case .done = mode else { throw BoundedHTTPClient.ClientError.truncatedResponse }
        return .init(statusCode: statusCode, headers: headers, finalURL: url, byteCount: delivered)
    }

    private func parseHeaders(_ bytes: Data) throws {
        let lines = String(decoding: bytes, as: UTF8.self).components(separatedBy: "\r\n")
        guard let status = lines.first?.split(separator: " "), status.count >= 2,
              status[0].hasPrefix("HTTP/1."), let code = Int(status[1]) else {
            throw BoundedHTTPClient.ClientError.badResponse
        }
        statusCode = code
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw BoundedHTTPClient.ClientError.badResponse }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { throw BoundedHTTPClient.ClientError.badResponse }
            if let prior = headers[name] { headers[name] = prior + "," + value }
            else { headers[name] = value }
        }

        if [301, 302, 303, 307, 308].contains(code) {
            mode = .done
            return
        }
        if code == 204 || code == 304 || (100...199).contains(code) {
            mode = .done
            return
        }
        if profile.readsOnlyTheStatusOfAnError, code >= 400 {
            // Only the status is the answer: the body is never read, so its type, encoding and
            // size cannot turn "could not look" into "nothing there".
            mode = .done
            return
        }
        if let encoding = headers["content-encoding"]?.lowercased(), encoding != "identity" {
            throw BoundedHTTPClient.ClientError.unsupportedContentEncoding
        }
        let mime = headers["content-type"]?.split(separator: ";", maxSplits: 1).first?
            .trimmingCharacters(in: .whitespaces).lowercased()
        guard let mime, profile.accepts(mimeType: mime) else {
            throw BoundedHTTPClient.ClientError.unacceptableMIMEType
        }
        if let transfer = headers["transfer-encoding"]?.lowercased() {
            let codings = transfer.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard codings == ["chunked"] else {
                throw BoundedHTTPClient.ClientError.unsupportedTransferEncoding
            }
            mode = .chunkSize
        } else if let rawLength = headers["content-length"] {
            guard let length = Int(rawLength), length >= 0 else {
                throw BoundedHTTPClient.ClientError.badResponse
            }
            guard length <= profile.maximumBytes else { throw BoundedHTTPClient.ClientError.responseTooLarge }
            mode = .fixed(length)
        } else {
            mode = .untilClose
        }
    }

    private func deliver(_ bytes: Data) throws {
        let (next, overflow) = delivered.addingReportingOverflow(bytes.count)
        guard !overflow, next <= profile.maximumBytes else {
            throw BoundedHTTPClient.ClientError.responseTooLarge
        }
        try sink(bytes)
        delivered = next
    }
}
