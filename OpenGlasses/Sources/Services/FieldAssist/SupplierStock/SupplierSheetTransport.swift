import Foundation

// Plan NS §1 — how the phone reaches a supplier's sheet: the tab's CSV export by its link
// (`supplierSheetLink`), or `spreadsheets.values.get` with a token (`supplierSheetAPI`). One pinned
// HTTPS client for both, on the common stock transport's pattern (Plan MM): pinned hosts only, no
// cookies, cache or stored credentials, a reply size cap, and the link and token in no description
// or log.

/// The hosts the two routes may reach.
enum SupplierSheetHosts {
    /// Where a sheet's link and its CSV export live.
    static let linkHost = SupplierSheetReference.host
    /// Google's content host, the one place the CSV export may redirect to (whether it does is
    /// unverified; both are handled). Exactly one hop, and only to a host ending in this.
    static let contentHostSuffix = ".googleusercontent.com"
    /// The Sheets API.
    static let apiHost = "sheets.googleapis.com"
    /// Google's sign-in host: a redirect there means the tab isn't shared by link.
    static let signInHost = "accounts.google.com"

    static func isContentHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased(), host.hasSuffix(contentHostSuffix) else { return false }
        let label = host.dropLast(contentHostSuffix.count)
        return !label.isEmpty && StockSystemDestination.isPlainHost(host)
    }

    /// Whether a redirect from `current` (the request as it stands) to `target` is followed: only
    /// a link read still on `linkHost`, to an HTTPS content host with no credentials or port.
    static func followsRedirect(original: URL?, current: URL?, to target: URL?) -> Bool {
        guard original?.host?.lowercased() == linkHost, current?.host?.lowercased() == linkHost,
              let target, target.scheme?.lowercased() == "https", isContentHost(target.host),
              target.user == nil, target.password == nil, target.port == nil else { return false }
        return true
    }

    /// Whether a reply from `host` is one `route` may take.
    static func accepts(_ host: String?, for route: NetworkRoute) -> Bool {
        let host = host?.lowercased()
        switch route {
        case .supplierSheetLink: return host == linkHost || isContentHost(host)
        case .supplierSheetAPI: return host == apiHost
        default: return false
        }
    }
}

/// One GET to a supplier's sheet. The token, when there is one, is never in a description.
struct SupplierSheetRequest: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let route: NetworkRoute
    let url: URL
    let bearer: String?

    var description: String { "SupplierSheetRequest(\(route.rawValue), redacted)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["route": route.rawValue, "url": "redacted", "bearer": "redacted"],
                                      displayStyle: .struct) }

    /// The tab's CSV export, from its link.
    static func csv(_ reference: SupplierSheetReference) -> SupplierSheetRequest? {
        guard let url = URL(string: "https://" + SupplierSheetHosts.linkHost + reference.csvExportPath) else { return nil }
        return SupplierSheetRequest(route: .supplierSheetLink, url: url, bearer: nil)
    }

    /// The spreadsheet's tabs, by number and title: only those two fields.
    static func tabs(_ reference: SupplierSheetReference, token: String) -> SupplierSheetRequest? {
        guard reference.readableByAPI,
              let url = URL(string: "https://\(SupplierSheetHosts.apiHost)/v4/spreadsheets/\(reference.key)?fields=sheets.properties(sheetId,title)")
        else { return nil }
        return SupplierSheetRequest(route: .supplierSheetAPI, url: url, bearer: token)
    }

    /// The whole tab's cells, by row, as the sheet shows them.
    static func values(_ reference: SupplierSheetReference, tab: String, token: String) -> SupplierSheetRequest? {
        guard reference.readableByAPI,
              let range = ("'" + tab.replacingOccurrences(of: "'", with: "''") + "'")
                .addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "https://\(SupplierSheetHosts.apiHost)/v4/spreadsheets/\(reference.key)/values/\(range)?majorDimension=ROWS&valueRenderOption=FORMATTED_VALUE")
        else { return nil }
        return SupplierSheetRequest(route: .supplierSheetAPI, url: url, bearer: token)
    }

    /// The tab a link means, from the spreadsheet's tab list: the one numbered `gid`, else the first.
    static func tabTitle(fromTabs data: Data, gid: String?) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sheets = object["sheets"] as? [[String: Any]] else { return nil }
        let tabs: [(id: String, title: String)] = sheets.compactMap { sheet in
            guard let properties = sheet["properties"] as? [String: Any], let title = properties["title"] as? String,
                  !title.isEmpty, title.count <= SupplierContract.tabLimit else { return nil }
            let id = (properties["sheetId"] as? NSNumber)?.stringValue ?? ""
            return (id, title)
        }
        if let gid { return tabs.first { $0.id == gid }?.title }
        return tabs.first?.title
    }
}

/// Sends one supplier-sheet request. Tests use a fixture transport.
protocol SupplierSheetTransport: Sendable {
    func get(_ request: SupplierSheetRequest) async -> Result<Data, SupplierStockReadFailure>
}

/// The one transport for both supplier routes (`NetworkRoute.owningTypes`): a dedicated ephemeral
/// session with no cookies, cache or stored credentials; HTTPS to the route's pinned hosts only; one
/// redirect, from the link host to Google's content host, and no other; the token added here as a
/// bearer header and dropped from any redirect; the reply capped. The medical guard is asked before
/// every request.
final class URLSessionSupplierSheetTransport: NSObject, SupplierSheetTransport, URLSessionTaskDelegate, @unchecked Sendable {

    /// Long past the three seconds a question waits: a slow read still finishes and replaces the copy.
    static let requestTimeout: TimeInterval = 20
    static let resourceTimeout: TimeInterval = 60
    static let maximumCSVBytes = CSVReader.maximumFileBytes
    static let maximumAPIBytes = SupplierStockSheetReader.maximumSheetsReplyBytes

    private var session: URLSession!

    /// `configuration` is for tests (a stub protocol); caching, cookies and credentials are switched
    /// off whatever it says.
    init(configuration: URLSessionConfiguration = .ephemeral) {
        super.init()
        let config = configuration
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = Self.requestTimeout
        config.timeoutIntervalForResource = Self.resourceTimeout
        config.waitsForConnectivity = false
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func invalidate() { session.invalidateAndCancel() }

    func get(_ request: SupplierSheetRequest) async -> Result<Data, SupplierStockReadFailure> {
        do {
            try MedicalEgressGuard.check(request.route)
        } catch {
            return .failure(.blockedLocalOnly)
        }
        guard let urlRequest = Self.urlRequest(request) else { return .failure(.badLink) }
        let cap = request.route == .supplierSheetAPI ? Self.maximumAPIBytes : Self.maximumCSVBytes
        do {
            let (bytes, response) = try await session.bytes(for: urlRequest)
            guard let http = response as? HTTPURLResponse else { return .failure(.notASheet) }
            if let failure = Self.failure(status: http.statusCode, location: http.value(forHTTPHeaderField: "Location"),
                                          route: request.route) {
                bytes.task.cancel()
                return .failure(failure)
            }
            guard SupplierSheetHosts.accepts(http.url?.host, for: request.route) else {
                bytes.task.cancel()
                return .failure(.redirected)
            }
            if request.route == .supplierSheetLink,
               (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased().contains("text/html") {
                bytes.task.cancel()
                return .failure(.notShared)
            }
            if http.expectedContentLength > Int64(cap) {
                bytes.task.cancel()
                return .failure(.tooLarge)
            }
            var data = Data()
            for try await byte in bytes {
                guard data.count < cap else {
                    bytes.task.cancel()
                    return .failure(.tooLarge)
                }
                data.append(byte)
            }
            return .success(data)
        } catch {
            // Offline, timed out, the host not found, TLS refused, cancelled.
            return .failure(.unreachable)
        }
    }

    /// The request on the wire: HTTPS to the route's pinned host only, GET, no cookies, and the
    /// token as a bearer header for the API. Nil for anything else. Pure.
    static func urlRequest(_ request: SupplierSheetRequest) -> URLRequest? {
        let url = request.url
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil else { return nil }
        switch request.route {
        case .supplierSheetLink:
            guard url.host == SupplierSheetHosts.linkHost, request.bearer == nil else { return nil }
        case .supplierSheetAPI:
            guard url.host == SupplierSheetHosts.apiHost, let token = request.bearer,
                  SeatSupplierTokenCheck.isAcceptableToken(token) else { return nil }
        default:
            return nil
        }
        var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                                    timeoutInterval: requestTimeout)
        urlRequest.httpMethod = "GET"
        urlRequest.httpShouldHandleCookies = false
        urlRequest.setValue(request.route == .supplierSheetAPI ? "application/json" : "text/csv", forHTTPHeaderField: "Accept")
        if let token = request.bearer { urlRequest.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        return urlRequest
    }

    /// What a status means, or nil for a reply to read. Pure.
    static func failure(status: Int, location: String?, route: NetworkRoute) -> SupplierStockReadFailure? {
        switch status {
        case 200..<300: return nil
        case 300..<400:
            let host = location.flatMap { URL(string: $0)?.host?.lowercased() }
            return host == SupplierSheetHosts.signInHost ? .notShared : .redirected
        case 401, 403: return route == .supplierSheetLink ? .notShared : .refused
        case 404: return .notFound
        case 429: return .rateLimited
        default: return .unreachable
        }
    }

    // MARK: - URLSessionTaskDelegate

    /// One hop from the link host to Google's content host, without the bearer header; anything else
    /// comes back as the 3xx itself, which `get` refuses.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard SupplierSheetHosts.followsRedirect(original: task.originalRequest?.url, current: task.currentRequest?.url,
                                                 to: request.url) else {
            completionHandler(nil)
            return
        }
        var next = request
        next.setValue(nil, forHTTPHeaderField: "Authorization")
        next.httpShouldHandleCookies = false
        completionHandler(next)
    }
}
