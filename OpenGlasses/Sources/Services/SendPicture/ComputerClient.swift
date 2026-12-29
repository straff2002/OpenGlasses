import Foundation
import Security

/// Sending to a paired computer. `HTTPComputerClient` is the real one.
protocol ComputerClient: Sendable {
    /// Whether it is there and knows this phone. Returns the address that answered.
    func hello(_ computer: PairedComputer) async throws -> String
    /// Returns the address that answered.
    func send(_ picture: OutgoingPicture, to computer: PairedComputer) async throws -> String
    /// One call to the question endpoints, with whatever status it answered.
    func call(_ call: ComputerCall, on computer: PairedComputer) async throws -> ComputerAnswer
}

/// A request to a paired computer's program. `key` makes a repeat of it the same request.
struct ComputerCall: Equatable, Sendable {
    let method: String
    let path: String
    var body: Data?
    var key: String?
    /// Asked over and over: the network list keeps only the latest, so it doesn't push the rest out.
    var isRoutine = false
    /// Keeps the request open until there is something newer than this, or `longestHold` has passed
    /// (`Tools/avenkin-desk/hold.go`). The computer can't call the phone, so this is how it answers at once.
    var since: ComputerChange?

    static let longestHold: TimeInterval = 25

    /// The path with what the program reads from it.
    var target: String { since.map { "\(path)?wait=\(Int(Self.longestHold))&since=\($0.name)" } ?? path }
}

/// The program's own name for what it last told the phone. An older program gives none, and is asked again
/// after a while instead.
struct ComputerChange: Equatable, Sendable {
    let name: String

    init?(_ name: String?) {
        guard let name, (1...64).contains(name.count),
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        self.name = name
    }

    private struct Answer: Decodable { let change: String? }

    static func read(_ body: Data) -> ComputerChange? {
        ComputerChange((try? JSONDecoder().decode(Answer.self, from: body))?.change)
    }
}

struct ComputerAnswer: Equatable, Sendable {
    /// The address that answered.
    let host: String
    let status: Int
    let body: Data
}

private struct OpenSessions: Decodable { let sessions: [String] }

extension ComputerClient {
    func call(_ call: ComputerCall, on computer: PairedComputer) async throws -> ComputerAnswer { throw ComputerClientError.refused }

    /// The Claude Code sessions open there. Nil when its program is too old to say.
    func sessions(on computer: PairedComputer) async throws -> [String]? {
        let answer = try await call(ComputerCall(method: "GET", path: "/v1/sessions"), on: computer)
        guard answer.status == 200, let listing = try? JSONDecoder().decode(OpenSessions.self, from: answer.body) else { return nil }
        return listing.sessions.prefix(16).compactMap { AgentRelayAddress.claimedName($0) }
    }
}

enum ComputerClientError: Error, Equatable, Sendable {
    /// Nothing answered at any of its addresses.
    case unreachable
    /// Something answered that isn't the computer that was paired, or it no longer knows this phone.
    case pairAgain
    /// It answered, and didn't keep the picture.
    case refused
}

/// HTTPS straight to the computer over the wearer's own network. Its certificate is its own, so it is
/// trusted by the fingerprint in the pairing code and by nothing else. No cookies, cache or redirects,
/// and nothing is logged: each call goes on the app's own network list by host, path, size and status.
struct HTTPComputerClient: ComputerClient {
    static let maximumReplyBytes = 128 * 1024
    static let requestTimeout: TimeInterval = 6

    private let settings: URLSessionConfiguration

    /// Its own copy each time, so one call's time limits aren't another's.
    private var configuration: URLSessionConfiguration { settings.copy() as? URLSessionConfiguration ?? settings }

    /// - Parameter configuration: tests pass one with a stub protocol.
    init(configuration: URLSessionConfiguration = HTTPComputerClient.privateConfiguration()) {
        settings = configuration
    }

    static func privateConfiguration() -> URLSessionConfiguration {
        let configuration = HTTPAgentRelayClient.privateConfiguration()
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = 30
        return configuration
    }

    private struct PictureBody: Encodable { let id: String, note: String, jpeg: String }

    func hello(_ computer: PairedComputer) async throws -> String {
        try await reach(computer, method: "GET", path: "/v1/hello", body: nil)
    }

    func send(_ picture: OutgoingPicture, to computer: PairedComputer) async throws -> String {
        // The same id again is the same picture, so an answer lost on the way does no harm.
        let body = try JSONEncoder().encode(PictureBody(id: picture.id.uuidString.lowercased(), note: picture.note,
                                                        jpeg: picture.jpeg.base64EncodedString()))
        return try await reach(computer, method: "POST", path: "/v1/pictures", body: body)
    }

    /// Tries each address in turn. An address that answers wrongly is passed over too: on another
    /// network the same number can be someone else's machine.
    private func reach(_ computer: PairedComputer, method: String, path: String, body: Data?) async throws -> String {
        let answer = try await call(ComputerCall(method: method, path: path, body: body), on: computer)
        guard answer.status == 200 else { throw ComputerClientError.refused }
        return answer.host
    }

    func call(_ call: ComputerCall, on computer: PairedComputer) async throws -> ComputerAnswer {
        try MedicalEgressGuard.check(.pairedComputer)
        var worst = ComputerClientError.unreachable
        // A request is only held open at the address that answered last: the others would each take as long to fail.
        for host in computer.hosts.filter(PairedComputer.isOwnNetwork).prefix(call.since == nil ? .max : 1) {
            do {
                return try await exchange(call, with: host, of: computer)
            } catch let error as ComputerClientError {
                if error == .refused { throw error }
                if error == .pairAgain { worst = .pairAgain }
            }
        }
        throw worst
    }

    /// The name as in a web address, so any alphabet fits in a header.
    static func ownerHeader(_ name: String) -> String? {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        return name.isEmpty ? nil : name.addingPercentEncoding(withAllowedCharacters: .alphanumerics.intersection(CharacterSet(charactersIn: " "..."~")))
    }

    static func urlRequest(_ host: String, _ computer: PairedComputer, method: String, path: String, body: Data?,
                           key: String? = nil) throws -> URLRequest {
        let url = try EndpointPolicy.require("https://" + host + path, for: .pairedComputer)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: requestTimeout)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("Bearer " + computer.key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let key { request.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
        if let owner = ownerHeader(Config.computerOwnerName) { request.setValue(owner, forHTTPHeaderField: "Avenkin-Owner") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        // The interceptor behind the network list would send it on through a session that doesn't
        // know this computer's certificate; `call` puts it on the list instead.
        guard let marked = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest else { throw ComputerClientError.unreachable }
        URLProtocol.setProperty(true, forKey: NetworkInterceptor.monitoredKey, in: marked)
        return marked as URLRequest
    }

    private func exchange(_ call: ComputerCall, with host: String, of computer: PairedComputer) async throws -> ComputerAnswer {
        let request: URLRequest
        let configuration = self.configuration
        do {
            var asked = try Self.urlRequest(host, computer, method: call.method, path: call.target, body: call.body, key: call.key)
            if call.since != nil {
                asked.timeoutInterval = Self.requestTimeout + ComputerCall.longestHold
                configuration.timeoutIntervalForResource = asked.timeoutInterval + Self.requestTimeout
            }
            request = asked
        } catch { throw ComputerClientError.unreachable }
        let pin = CertificatePin(computer)
        let session = URLSession(configuration: configuration, delegate: pin, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let started = Date()
        if call.isRoutine {
            await NetworkMonitorService.shared.removeEntries(method: call.method, host: request.url?.host ?? "", path: call.path)
        }
        let listed = await HTTPAgentRelayClient.list(request, at: started)
        do {
            let (bytes, response) = try await session.bytes(for: request)
            var received = Data()
            for try await byte in bytes {
                received.append(byte)
                if received.count > Self.maximumReplyBytes { bytes.task.cancel(); break }
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            await HTTPAgentRelayClient.finish(listed, since: started, bytes: received.count, status: status)
            switch status {
            case 401: throw ComputerClientError.pairAgain
            // An answer cut short can't be read, and a redirect isn't followed.
            case _ where received.count > Self.maximumReplyBytes: throw ComputerClientError.refused
            default: return ComputerAnswer(host: host, status: status, body: received)
            }
        } catch let error as ComputerClientError {
            throw error
        } catch {
            await HTTPAgentRelayClient.finish(listed, since: started, bytes: nil, status: nil)
            throw pin.refusedCertificate ? ComputerClientError.pairAgain : ComputerClientError.unreachable
        }
    }
}

extension HTTPComputerClient {
    /// Trusts one certificate, by fingerprint, and follows no redirect: the key must not follow one.
    private final class CertificatePin: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let computer: PairedComputer
        private let lock = NSLock()
        private var refused = false

        init(_ computer: PairedComputer) { self.computer = computer }

        var refusedCertificate: Bool { lock.withLock { refused } }

        // Asked for the connection or for the request, depending on how the request was made. Both answer
        // the same, and as callbacks: the `async` form was never asked for a request made with `bytes(for:)`.
        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            answer(challenge, completionHandler)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            answer(challenge, completionHandler)
        }

        private func answer(_ challenge: URLAuthenticationChallenge,
                            _ reply: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                  let trust = challenge.protectionSpace.serverTrust,
                  let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let certificate = chain.first,
                  computer.shows(certificate: SecCertificateCopyData(certificate) as Data) else {
                lock.withLock { refused = true }
                return reply(.cancelAuthenticationChallenge, nil)
            }
            reply(.useCredential, URLCredential(trust: trust))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}
