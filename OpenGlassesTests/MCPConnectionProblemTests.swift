import XCTest
@testable import OpenGlasses

/// What the wearer is told, and what the log keeps, when an MCP server's address was not used.
final class MCPConnectionProblemTests: XCTestCase {

    private let blockedByIOS = URLError(.appTransportSecurityRequiresSecureConnection)

    func testEveryRejectionMapsToAKind() {
        let cases: [(EndpointPolicy.Rejection, MCPAddressRefusal?)] = [
            (.disallowedScheme("ftp"), .notAWebAddress),
            (.credentialInURL, .signInInAddress),
            (.cleartextHTTPNotPermitted(host: "example.com", route: .mcpHTTPTransport), .unencryptedToUnknownHost),
            (.privateHostNotPermitted(host: "192.168.1.20", route: .llmCompletion), .privateAddress),
            (.invalidURL("x"), nil),
            (.missingHost, nil),
        ]
        for (rejection, expected) in cases {
            XCTAssertEqual(MCPAddressRefusal(rejection), expected, "\(rejection)")
        }
    }

    func testARefusalAndABadAddressSayWhatTheyAre() {
        for refusal in MCPAddressRefusal.allCases {
            XCTAssertEqual(MCPConnectionProblem.line(for: MCPTransportError.refused(refusal), host: nil), refusal.line)
            XCTAssertEqual(MCPTransportError.refused(refusal).errorDescription, refusal.line)
        }
        XCTAssertEqual(MCPConnectionProblem.line(for: MCPTransportError.badURL, host: nil),
                       "The server URL is not valid.")
    }

    func testARefusalByIOSDependsOnTheKindOfAddress() throws {
        let numeric = try XCTUnwrap(MCPConnectionProblem.line(for: blockedByIOS, host: "100.64.0.1"))
        XCTAssertTrue(numeric.contains("Tailscale address written as numbers"), numeric)
        let other = try XCTUnwrap(MCPConnectionProblem.line(for: blockedByIOS, host: "example.com"))
        XCTAssertFalse(other.contains("Tailscale"), other)
        XCTAssertEqual(MCPConnectionProblem.line(for: blockedByIOS, host: nil), other)

        let bridged = NSError(domain: NSURLErrorDomain, code: -1022)
        XCTAssertEqual(MCPConnectionProblem.line(for: bridged, host: "100.64.0.1"), numeric)
        XCTAssertNil(MCPConnectionProblem.line(for: NSError(domain: "other", code: -1022), host: "100.64.0.1"))
    }

    // MARK: - What the server or the network did

    private func line(_ error: Error, host: String? = "example.com", sendsHeader: Bool = false) -> String? {
        MCPConnectionProblem.line(for: error, host: host, sendsHeader: sendsHeader)
    }

    private func http(_ status: Int) -> MCPTransportError { .http(status: status, body: "server-words") }

    func testAnHTTPStatusSaysWhatTheServerDid() {
        let cases: [(status: Int, sendsHeader: Bool, expected: String)] = [
            (401, true, "The server did not accept the header value sent with the request. Check the token in the Header value field."),
            (401, false, "The server asks for a token or a sign-in, and none was sent."),
            (403, true, "The server refused the request (HTTP 403). Check that the token is allowed to use this server."),
            (403, false, "The server refused the request (HTTP 403)."),
            (404, false, "The server has nothing at this address (HTTP 404). Check the path at the end of the address."),
            (405, false, "The server does not take this kind of request at this address (HTTP 405). Check the path at the end of the address."),
            (429, false, "The server says it has had too many requests. Try again later."),
            (500, false, "The server reported a fault of its own (HTTP 500)."),
            (503, true, "The server reported a fault of its own (HTTP 503)."),
            (599, false, "The server reported a fault of its own (HTTP 599)."),
            (400, false, "The server refused the request (HTTP 400)."),
            (418, true, "The server refused the request (HTTP 418)."),
        ]
        for (status, sendsHeader, expected) in cases {
            XCTAssertEqual(line(http(status), sendsHeader: sendsHeader), expected)
        }
    }

    private static let networkLines: [(code: URLError.Code, expected: String)] = [
        (.timedOut, "The server did not answer in time."),
        (.cannotFindHost, "iOS could not find a server with this name. Check the address."),
        (.dnsLookupFailed, "iOS could not find a server with this name. Check the address."),
        (.cannotConnectToHost, "No connection could be made to this address. Check the port number, and that the server is running."),
        (.networkConnectionLost, "The connection ended before the server finished answering."),
        (.notConnectedToInternet, "iOS found no network connection to reach the server."),
        (.secureConnectionFailed, "A secure connection to the server could not be made."),
        (.serverCertificateUntrusted, "iOS does not trust the certificate the server presented."),
        (.serverCertificateHasBadDate, "iOS does not trust the certificate the server presented."),
        (.serverCertificateHasUnknownRoot, "iOS does not trust the certificate the server presented."),
        (.serverCertificateNotYetValid, "iOS does not trust the certificate the server presented."),
        (.clientCertificateRequired, "The server asks for a client certificate, which Avenkin does not send."),
        (.clientCertificateRejected, "The server asks for a client certificate, which Avenkin does not send."),
    ]

    func testANetworkFailureSaysWhatHappenedInEitherForm() {
        for (code, expected) in Self.networkLines {
            XCTAssertEqual(line(URLError(code)), expected)
            XCTAssertEqual(line(NSError(domain: NSURLErrorDomain, code: code.rawValue)), expected)
            XCTAssertNil(line(NSError(domain: "other", code: code.rawValue)))
        }
    }

    func testAStreamWithoutAnAnswerSaysWhy() {
        for failure in MCPStreamFailure.allCases {
            let expected: String
            switch failure {
            case .silent, .outOfTime: expected = "The server did not answer in time."
            case .closedBeforeAnswer: expected = "The connection ended before the server finished answering."
            case .tooManyBytes, .tooManyEvents, .eventTooLarge:
                expected = "The server sent more than Avenkin reads for one answer."
            }
            XCTAssertEqual(line(failure), expected, "\(failure)")
        }
    }

    // MARK: - Every line

    /// Every line but the one for a numeric Tailscale address, each from an error that carries the
    /// host, an address and the server's words where it can.
    private func everyOtherLine(host: String) throws -> [String] {
        let carried: [String: Any] = [NSURLErrorFailingURLStringErrorKey: "http://\(host)/private-path"]
        var errors: [Error] = MCPAddressRefusal.allCases.map { MCPTransportError.refused($0) }
        errors += [MCPTransportError.badURL, MCPTransportError.noCommonVersion, MCPTransportError.unsupportedProtocolVersion]
        errors += ([.appTransportSecurityRequiresSecureConnection] + Self.networkLines.map(\.code)).map {
            URLError($0, userInfo: carried)
        }
        errors += MCPStreamFailure.allCases as [Error]
        errors += [400, 401, 403, 404, 405, 429, 500].map(http) as [Error]
        let lines = try errors.flatMap { error in
            try [true, false].map { try XCTUnwrap(line(error, host: host, sendsHeader: $0), "\(error)") }
        }
        return lines + [MCPConnectionProblem.notAToolList, LocalNetworkAccessHint.message(for: .mcpServer)]
    }

    func testNoLineHoldsTheHostTheAddressOrTheServersWords() throws {
        for host in ["secret-box.example.com", "secret-box.local", "192.168.1.20"] {
            for line in try everyOtherLine(host: host) {
                for kept in [host, "secret-box", "private-path", "server-words"] {
                    XCTAssertFalse(line.contains(kept), line)
                }
            }
        }
    }

    func testNoLinePromisesALaterVersion() throws {
        let banned = ["coming", "soon", "deferred", "not yet", "for now", "untested", "beta",
                      "experimental", "currently", "ships"]
        let numeric = try XCTUnwrap(line(blockedByIOS, host: "100.64.0.1"))
        for line in try everyOtherLine(host: "example.com") + [numeric] {
            for word in banned { XCTAssertFalse(line.lowercased().contains(word), "\(word): \(line)") }
            XCTAssertEqual(MCPWordingGuard.findings(in: line), [], line)
            XCTAssertFalse(MCPWordingGuard.namesAPlan(line), line)
        }
    }

    /// Whether iOS allows plain http to a Tailscale name is not established, so no line may point
    /// the wearer at one.
    func testNoLineSuggestsATailscaleName() throws {
        let numeric = try XCTUnwrap(line(blockedByIOS, host: "100.64.0.1"))
        for line in try everyOtherLine(host: "example.com") {
            XCTAssertFalse(line.contains(".ts.net"), line)
            XCTAssertFalse(line.contains("Tailscale"), line)
        }
        XCTAssertFalse(numeric.contains(".ts.net"), numeric)
        XCTAssertFalse(numeric.contains("Tailscale name"), numeric)
    }

    func testTheLocalNetworkLineStillApplies() {
        XCTAssertEqual(MCPConnectionProblem.line(for: URLError(.notConnectedToInternet), host: "192.168.1.20"),
                       LocalNetworkAccessHint.message(for: .mcpServer))
    }

    func testAnythingElseSaysNothing() {
        var errors: [Error] = MCPAuthError.allCases
        errors += [
            URLError(.cancelled), NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled), CancellationError(),
            URLError(.cannotParseResponse), NSError(domain: "other", code: 1),
            MCPTransportError.notYetSupported(.sse),
        ] as [Error]
        for error in errors {
            for sendsHeader in [true, false] {
                XCTAssertNil(line(error, sendsHeader: sendsHeader), "\(error)")
            }
        }
    }

    func testNoLineHoldsTheAddressOrPromisesALaterVersion() throws {
        for host in ["100.64.0.1", "secret-box.example.com", "192.168.1.20"] {
            let failing = URLError(.appTransportSecurityRequiresSecureConnection, userInfo: [
                NSURLErrorFailingURLStringErrorKey: "http://\(host)/private-path",
            ])
            let rejections: [EndpointPolicy.Rejection] = [
                .disallowedScheme(host), .credentialInURL,
                .cleartextHTTPNotPermitted(host: host, route: .mcpHTTPTransport),
                .privateHostNotPermitted(host: host, route: .mcpHTTPTransport),
            ]
            let refusals = try rejections.map {
                MCPTransportError.refused(try XCTUnwrap(MCPAddressRefusal($0))) as Error
            }
            for error in refusals + [MCPTransportError.badURL, failing] {
                let line = try XCTUnwrap(MCPConnectionProblem.line(for: error, host: host))
                XCTAssertFalse(line.contains(host), line)
                XCTAssertFalse(line.contains("private-path"), line)
                XCTAssertEqual(MCPWordingGuard.findings(in: line), [], line)
            }
        }
    }

    // MARK: - The log

    func testTheLogKeepsTheKindOnly() {
        for refusal in MCPAddressRefusal.allCases {
            let summary = SafeErrorSummary(MCPTransportError.refused(refusal))
            XCTAssertEqual(summary.category, .refused)
            XCTAssertEqual(summary.description, "refused(\(refusal.rawValue))")
        }
        XCTAssertEqual(SafeErrorSummary(MCPTransportError.refused(.unencryptedToUnknownHost)).description,
                       "refused(unencryptedToUnknownHost)")
    }
}
