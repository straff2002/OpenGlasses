import Foundation

/// The phone's five calls to the relay (Plan OB P2b).
protocol AgentRelayClient: Sendable {
    func makeMailbox(_ request: AgentRelayWire.MakeRequest,
                     as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.MakeResponse
    func checkIn(_ request: AgentRelayWire.CheckInRequest,
                 as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.CheckInResponse
    /// Stops the agent's tokens and holds a new code for the same mailbox. A mailbox that is not there
    /// throws `.gone`: there is nothing to sign in to.
    func newSignIn(_ request: AgentRelayWire.SignInRequest,
                   as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.SignInResponse
    /// Leaves a picture for the agent, in place of the last one. `sealed` is already sealed for it.
    func sendPicture(_ sealed: Data, as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.PictureResponse
    /// Deleting a mailbox that is already gone succeeds.
    func deleteMailbox(as credentials: AgentRelayCredentials) async throws
}

/// Why a call failed. Holds no address, no token and nothing the relay wrote.
enum AgentRelayClientError: String, Error, CaseIterable, Sendable {
    /// No connection, or no answer in time. The call may or may not have reached the relay.
    case unreachable
    /// The owner token is not this mailbox's.
    case unauthorised
    /// The subscription proof was refused.
    case proofRefused
    /// This subscription already holds as many mailboxes as it may.
    case mailboxLimit
    /// Another phone made a mailbox with this id.
    case mailboxExists
    /// The mailbox is not there.
    case gone
    case tooManyRequests
    /// The relay refused the request itself, or answered in a shape this build does not read.
    case badRequest
    case badResponse
    /// The relay failed.
    case relayFailed

    /// Whether the relay certainly did nothing. When false, a mailbox may have been made.
    var isRefusal: Bool {
        switch self {
        case .unauthorised, .proofRefused, .mailboxLimit, .mailboxExists, .gone, .tooManyRequests, .badRequest:
            return true
        case .unreachable, .badResponse, .relayFailed:
            return false
        }
    }

    /// The code a 4xx body carries.
    static func from(code: String) -> AgentRelayClientError? {
        switch code {
        case "unauthorised": return .unauthorised
        case "proof_refused": return .proofRefused
        case "mailbox_limit": return .mailboxLimit
        case "mailbox_exists": return .mailboxExists
        case "gone": return .gone
        case "too_many_requests": return .tooManyRequests
        case "bad_request": return .badRequest
        default: return nil
        }
    }

    /// The status alone, for an answer with no readable code.
    static func from(status: Int) -> AgentRelayClientError {
        switch status {
        case 401: return .unauthorised
        case 402, 403: return .proofRefused
        case 404, 410: return .gone
        case 409: return .mailboxExists
        case 429: return .tooManyRequests
        case 400...499: return .badRequest
        default: return .relayFailed
        }
    }
}

/// The real client: HTTPS only, an ephemeral session with no cookies, cache or stored credentials,
/// no redirects (the owner token and the pairing must not follow one), a timeout and a cap on the
/// reply. It logs nothing: the caller logs a fixed word, never a body. Each call is put on the app's
/// own network list, by host, path, size and status.
struct HTTPAgentRelayClient: AgentRelayClient {

    /// 100 waiting messages at their largest, sealed and encoded, with room to spare.
    static let maximumReplyBytes = 2 * 1024 * 1024
    static let requestTimeout: TimeInterval = 15

    private let session: URLSession
    private let maximumReplyBytes: Int

    /// - Parameter session: tests pass one with a stub protocol.
    init(session: URLSession = HTTPAgentRelayClient.privateSession(),
         maximumReplyBytes: Int = HTTPAgentRelayClient.maximumReplyBytes) {
        self.session = session
        self.maximumReplyBytes = maximumReplyBytes
    }

    static func privateSession() -> URLSession { URLSession(configuration: privateConfiguration()) }

    static func privateConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = requestTimeout
        // Long enough for a picture to go up on a slow connection.
        configuration.timeoutIntervalForResource = requestTimeout * 4
        configuration.waitsForConnectivity = false
        return configuration
    }

    // MARK: - Calls

    func makeMailbox(_ request: AgentRelayWire.MakeRequest,
                     as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.MakeResponse {
        try Self.read(AgentRelayWire.MakeResponse.self,
                      from: await send(.make, body: try AgentRelayWire.encode(request), as: credentials))
    }

    func checkIn(_ request: AgentRelayWire.CheckInRequest,
                 as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.CheckInResponse {
        do {
            return try Self.read(AgentRelayWire.CheckInResponse.self,
                                 from: await send(.checkIn, body: try AgentRelayWire.encode(request), as: credentials))
        } catch AgentRelayClientError.gone {
            return AgentRelayWire.CheckInResponse(standing: .gone, waiting: [], dropped: 0)
        }
    }

    func newSignIn(_ request: AgentRelayWire.SignInRequest,
                   as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.SignInResponse {
        try Self.read(AgentRelayWire.SignInResponse.self,
                      from: await send(.signIn, body: try AgentRelayWire.encode(request), as: credentials))
    }

    func sendPicture(_ sealed: Data, as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.PictureResponse {
        try Self.read(AgentRelayWire.PictureResponse.self, from: await send(.picture, body: sealed, as: credentials))
    }

    func deleteMailbox(as credentials: AgentRelayCredentials) async throws {
        do { _ = try await send(.delete, body: nil, as: credentials) }
        catch AgentRelayClientError.gone { return }
    }

    // MARK: - Transport

    static func urlRequest(_ call: AgentRelayCredentials.Call, body: Data?,
                           as credentials: AgentRelayCredentials) throws -> URLRequest {
        guard let url = credentials.url(for: call), url.scheme == "https" else {
            throw AgentRelayClientError.badRequest
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: requestTimeout)
        request.httpMethod = call.method
        request.httpShouldHandleCookies = false
        request.setValue("Bearer " + credentials.ownerToken.secretText, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue(call.contentType, forHTTPHeaderField: "Content-Type")
        }
        // The interceptor behind the network list sends a request on through a session of its own,
        // which follows redirects and keeps cookies. This one stays with its session, and `send`
        // puts it on the list.
        guard let marked = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest else {
            throw AgentRelayClientError.badRequest
        }
        URLProtocol.setProperty(true, forKey: NetworkInterceptor.monitoredKey, in: marked)
        return marked as URLRequest
    }

    private func send(_ call: AgentRelayCredentials.Call, body: Data?,
                      as credentials: AgentRelayCredentials) async throws -> Data {
        try MedicalEgressGuard.check(.agentRelay)
        let request = try Self.urlRequest(call, body: body, as: credentials)
        let started = Date()
        let listed = await Self.list(request, at: started)
        let answer: (data: Data, status: Int)
        do { answer = try await exchange(request) }
        catch {
            await Self.finish(listed, since: started, bytes: nil, status: nil)
            throw error
        }
        await Self.finish(listed, since: started, bytes: answer.data.count, status: answer.status)
        return try Self.checked(answer.data, status: answer.status)
    }

    private func exchange(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: RefuseRedirects())
            guard let http = response as? HTTPURLResponse,
                  response.expectedContentLength <= Int64(maximumReplyBytes) else {
                bytes.task.cancel()
                throw AgentRelayClientError.badResponse
            }
            var collected = Data()
            for try await byte in bytes {
                collected.append(byte)
                if collected.count > maximumReplyBytes {
                    bytes.task.cancel()
                    throw AgentRelayClientError.badResponse
                }
            }
            return (collected, http.statusCode)
        } catch let error as AgentRelayClientError {
            throw error
        } catch {
            // The system's error text is not ours to pass on.
            throw AgentRelayClientError.unreachable
        }
    }

    private static func checked(_ data: Data, status: Int) throws -> Data {
        guard (200...299).contains(status) else {
            // A redirect that was not followed is not an answer from this relay.
            guard status >= 400 else { throw AgentRelayClientError.badResponse }
            if status < 500, let body = try? AgentRelayWire.decode(AgentRelayWire.ErrorBody.self, from: data),
               let named = AgentRelayClientError.from(code: body.error) { throw named }
            throw AgentRelayClientError.from(status: status)
        }
        return data
    }

    // MARK: - The app's own network list

    /// Host, path, method and size: the body and the headers are never handed over.
    @MainActor
    private static func list(_ request: URLRequest, at date: Date) -> UUID {
        let host = request.url?.host ?? ""
        let entry = NetworkEntry(timestamp: date, method: request.httpMethod ?? "", host: host,
                                 path: request.url?.path ?? "", requestSize: request.httpBody?.count ?? 0,
                                 category: NetworkCategory.categorize(host: host))
        NetworkMonitorService.shared.addEntry(entry)
        return entry.id
    }

    /// `status` nil: no answer came.
    @MainActor
    private static func finish(_ id: UUID, since started: Date, bytes: Int?, status: Int?) {
        NetworkMonitorService.shared.updateEntry(id: id, responseSize: bytes ?? 0, statusCode: status ?? 0,
                                                 duration: Date().timeIntervalSince(started))
    }

    private static func read<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try AgentRelayWire.decode(type, from: data) }
        catch { throw AgentRelayClientError.badResponse }
    }

    private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}
