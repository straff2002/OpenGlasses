import Foundation
import Security

/// Sending to a paired computer. `HTTPComputerClient` is the real one.
protocol ComputerClient: Sendable {
    /// Whether it is there and knows this phone. Returns the address that answered.
    func hello(_ computer: PairedComputer) async throws -> String
    /// Returns the address that answered.
    func send(_ picture: OutgoingPicture, to computer: PairedComputer) async throws -> String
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
    static let maximumReplyBytes = 16 * 1024
    static let requestTimeout: TimeInterval = 6

    private let configuration: URLSessionConfiguration

    /// - Parameter configuration: tests pass one with a stub protocol.
    init(configuration: URLSessionConfiguration = HTTPComputerClient.privateConfiguration()) {
        self.configuration = configuration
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
        try MedicalEgressGuard.check(.pairedComputer)
        var worst = ComputerClientError.unreachable
        for host in computer.hosts where PairedComputer.isOwnNetwork(host) {
            do {
                try await call(host, computer, method: method, path: path, body: body)
                return host
            } catch ComputerClientError.refused {
                throw ComputerClientError.refused
            } catch let error as ComputerClientError {
                if error == .pairAgain { worst = .pairAgain }
            }
        }
        throw worst
    }

    static func urlRequest(_ host: String, _ computer: PairedComputer, method: String, path: String, body: Data?) throws -> URLRequest {
        let url = try EndpointPolicy.require("https://" + host + path, for: .pairedComputer)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: requestTimeout)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("Bearer " + computer.key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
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

    private func call(_ host: String, _ computer: PairedComputer, method: String, path: String, body: Data?) async throws {
        let request: URLRequest
        do { request = try Self.urlRequest(host, computer, method: method, path: path, body: body) }
        catch { throw ComputerClientError.unreachable }
        let pin = CertificatePin(computer)
        let session = URLSession(configuration: configuration, delegate: pin, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let started = Date()
        let listed = await HTTPAgentRelayClient.list(request, at: started)
        do {
            let (bytes, response) = try await session.bytes(for: request)
            var size = 0
            for try await _ in bytes {
                size += 1
                if size > Self.maximumReplyBytes { bytes.task.cancel(); break }
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            await HTTPAgentRelayClient.finish(listed, since: started, bytes: size, status: status)
            switch status {
            case 200: return
            case 401: throw ComputerClientError.pairAgain
            default: throw ComputerClientError.refused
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
