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

    /// Whether iOS allows plain http to a Tailscale name is not established, so no line may point
    /// the wearer at one.
    func testNoLineSuggestsATailscaleName() throws {
        let numeric = try XCTUnwrap(MCPConnectionProblem.line(for: blockedByIOS, host: "100.64.0.1"))
        let other = try XCTUnwrap(MCPConnectionProblem.line(for: blockedByIOS, host: "example.com"))
        for line in MCPAddressRefusal.allCases.map(\.line) + [other] {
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
        let errors: [Error] = [
            URLError(.timedOut), URLError(.cannotFindHost), CancellationError(),
            MCPTransportError.http(status: 500, body: "down"), MCPTransportError.notYetSupported(.sse),
        ]
        for error in errors {
            XCTAssertNil(MCPConnectionProblem.line(for: error, host: "example.com"), "\(error)")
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
