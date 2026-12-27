import XCTest
@testable import OpenGlasses

/// Roadmap W02.3 — one endpoint rule across every network client.
final class EndpointPolicyTests: XCTestCase {

    // MARK: - Scheme

    func testOnlyWebSchemesAreAccepted() {
        for scheme in ["ftp", "file", "javascript", "data", "gopher"] {
            let result = EndpointPolicy.validate("\(scheme)://example.com/x", for: .webSearch, build: .release)
            XCTAssertEqual(result.rejection, .disallowedScheme(scheme), scheme)
        }
        XCTAssertNil(EndpointPolicy.validate("https://example.com", for: .webSearch, build: .release).rejection)
    }

    func testUnparseableAndHostlessURLsAreRejected() {
        XCTAssertEqual(EndpointPolicy.validate("", for: .webSearch).rejection, .invalidURL(""))
        XCTAssertEqual(EndpointPolicy.validate("https:///path", for: .webSearch).rejection, .missingHost)
    }

    // MARK: - Credentials in the URL

    func testCredentialBearingURLsAreRejectedForEveryRoute() {
        for route in NetworkRoute.allCases {
            XCTAssertEqual(
                EndpointPolicy.validate("https://user:secret@example.com/v1", for: route).rejection,
                .credentialInURL, route.rawValue)
        }
    }

    func testAUsernameAloneIsStillACredential() {
        XCTAssertEqual(EndpointPolicy.validate("https://token@example.com", for: .mcpHTTPTransport).rejection,
                       .credentialInURL)
    }

    // MARK: - Private space

    func testPrivateHostsAreRejectedForNonLocalRoutes() {
        let hosts = ["127.0.0.1", "localhost", "192.168.1.10", "10.0.0.5", "172.16.4.4",
                     "169.254.169.254", "mac.local", "[::1]"]
        for host in hosts {
            let result = EndpointPolicy.validate("https://\(host)/x", for: .llmCompletion, build: .release)
            guard case .privateHostNotPermitted = result.rejection else {
                return XCTFail("\(host) should not be reachable from a cloud route: \(String(describing: result.rejection))")
            }
        }
    }

    func testLocalRoutesMayReachPrivateSpace() {
        for route: NetworkRoute in [.mcpHTTPTransport, .hermesBridgeSession, .hermesAgentAPI, .homeAssistantCommand,
                                    .mcpGlassesListener, .loopbackOAuthCallback,
                                    .openClawGatewaySocket] {
            XCTAssertNil(EndpointPolicy.validate("http://192.168.1.20:8123/api", for: route, build: .release).rejection,
                         route.rawValue)
        }
    }

    /// The point of keying the exception on the route: a local exception granted to the MCP
    /// transport must not let an unrelated route address the wearer's LAN.
    func testALocalExceptionCannotAuthoriseAnUnrelatedRoute() {
        let lan = "http://192.168.1.20:8123/api"
        XCTAssertNil(EndpointPolicy.validate(lan, for: .mcpHTTPTransport, build: .release).rejection)
        for route: NetworkRoute in [.webSearch, .llmCompletion, .twitchChatSocket,
                                    .elevenLabsSpeechSynthesis, .fhirExport, .localModelDownload] {
            guard case .privateHostNotPermitted(_, let named)? =
                    EndpointPolicy.validate(lan, for: route, build: .release).rejection else {
                return XCTFail("\(route.rawValue) borrowed the local-network exception")
            }
            XCTAssertEqual(named, route)
        }
    }

    // MARK: - Cleartext

    /// Socket routes are the same rules under a different spelling — the gateway and the Hermes
    /// bridge speak ws/wss, and an unencrypted ws:// to the open internet is the same mistake as
    /// an http:// one.
    func testWebsocketSchemesFollowTheSameRules() {
        XCTAssertNil(EndpointPolicy.validate("wss://gateway.example.com/ws",
                                             for: .openClawGatewaySocket, build: .release).rejection)
        guard case .cleartextHTTPNotPermitted? =
                EndpointPolicy.validate("ws://gateway.example.com/ws",
                                        for: .openClawGatewaySocket, build: .release).rejection else {
            return XCTFail("cleartext ws to a public host was allowed")
        }
        // A self-hosted gateway on the wearer's own machine is the ordinary case, not a workaround.
        XCTAssertNil(EndpointPolicy.validate("ws://127.0.0.1:8765/ws",
                                             for: .openClawGatewaySocket, build: .release).rejection)
        XCTAssertNil(EndpointPolicy.validate("ws://192.168.1.9:8765/",
                                             for: .hermesBridgeSession, build: .release).rejection)
        // Plan JP: Hermes's API server is the same local-network route over http, and gets no more.
        XCTAssertNil(EndpointPolicy.validate("http://192.168.1.9:8642/v1/responses",
                                             for: .hermesAgentAPI, build: .release).rejection)
        guard case .cleartextHTTPNotPermitted? =
                EndpointPolicy.validate("http://hermes.example.com:8642/v1/responses",
                                        for: .hermesAgentAPI, build: .release).rejection else {
            return XCTFail("cleartext http to a public Hermes host was allowed")
        }
    }

    func testCleartextHTTPToAPublicHostIsRejectedInRelease() {
        for route: NetworkRoute in [.webSearch, .llmCompletion, .clawHubCatalog, .expertSignaling] {
            guard case .cleartextHTTPNotPermitted? =
                    EndpointPolicy.validate("http://example.com/x", for: route, build: .release).rejection else {
                return XCTFail("\(route.rawValue) allowed cleartext to a public host")
            }
        }
    }

    /// A `localNetwork` route pointed at a public host gets no cleartext exception — the exception
    /// is about the destination being on the wearer's own network, not about the route's label.
    func testALocalRouteGetsNoCleartextExceptionOffItsOwnNetwork() {
        guard case .cleartextHTTPNotPermitted? =
                EndpointPolicy.validate("http://example.com/api", for: .homeAssistantCommand, build: .release).rejection else {
            return XCTFail("a local-network route smuggled cleartext to the public internet")
        }
    }

    /// Choosing a scheme for a typed host never widens the rule: a cleartext address to a host
    /// the policy does not accept is refused in release exactly as if it had been typed in full
    /// (Plan ID item 4).
    func testANormalisedCleartextPublicHostIsStillRefusedInRelease() {
        let typed = ["http://example.com:8123", "nuc"]
        let routes: [NetworkRoute] = [.homeAssistantCommand, .openClawBridgeRequest, .gatewayConnectionTest]
        for raw in typed {
            guard let normalised = GatewayAddress.normalise(raw, defaultPort: 8123) else {
                return XCTFail("\(raw) did not normalise")
            }
            XCTAssertTrue(normalised.hasPrefix("http://"), normalised)
            for route in routes {
                guard case .cleartextHTTPNotPermitted? =
                        EndpointPolicy.validate(normalised, for: route, build: .release).rejection else {
                    return XCTFail("\(normalised) reached \(route.rawValue) in cleartext")
                }
            }
        }
        // A tailnet name with a port also normalises to http. It is accepted because the rule itself
        // accepts that name in cleartext on these routes, not because normalising chose the scheme.
        let tailnet = GatewayAddress.normalise("box.tailnet.ts.net:8443", defaultPort: 8123) ?? ""
        XCTAssertEqual(tailnet, "http://box.tailnet.ts.net:8443")
        for route in routes {
            XCTAssertNil(EndpointPolicy.validate(tailnet, for: route, build: .release).rejection, route.rawValue)
        }
        // …while a normalised private address is accepted on a local route, which is the point.
        let lan = GatewayAddress.normalise("192.168.1.20", defaultPort: 8123) ?? ""
        XCTAssertNil(EndpointPolicy.validate(lan, for: .homeAssistantCommand, build: .release).rejection)
    }

    // MARK: - Cleartext to a tailnet name
    //
    // These cover the app's own rule. Whether iOS allows the request is not tested here.

    func testCleartextToATailnetNameIsAcceptedOnTheWearersOwnServerRoutes() {
        let accepted: [(url: String, route: NetworkRoute)] = [
            ("http://foo.ts.net:8123/api/mcp", .mcpHTTPTransport),
            ("http://ts.net/", .mcpHTTPTransport),
            ("http://FOO.TS.NET:8123/api/mcp", .mcpHTTPTransport),
            ("http://Box.Tailnet.Ts.Net/", .mcpHTTPTransport),
            ("ws://box.tailnet.ts.net:8765/", .hermesBridgeSession),
            ("ws://box.tailnet.ts.net:8765/", .openClawGatewaySocket),
        ]
        for (url, route) in accepted {
            XCTAssertNil(EndpointPolicy.validate(url, for: route, build: .release).rejection,
                         "\(url) on \(route.rawValue)")
        }
    }

    /// Pins every route the exception reaches: the wearer's own servers and gateways, and nothing
    /// else. A loopback route is refused too.
    func testCleartextToATailnetNameIsRefusedOnEveryOtherRoute() {
        var allowed: Set<NetworkRoute> = []
        for route in NetworkRoute.allCases {
            let rejection = EndpointPolicy.validate("http://foo.ts.net:8123/x", for: route, build: .release).rejection
            if route.endpointClass == .localNetwork || route.endpointClass == .gateway {
                XCTAssertNil(rejection, route.rawValue)
            } else {
                XCTAssertEqual(rejection, .cleartextHTTPNotPermitted(host: "foo.ts.net", route: route), route.rawValue)
            }
            if rejection == nil { allowed.insert(route) }
        }
        XCTAssertEqual(allowed, [
            .homeAssistantCommand, .homeAssistantEntityCache, .hermesBridgeSession, .hermesAgentAPI,
            .mcpHTTPTransport, .mcpSignIn, .mcpGlassesListener, .jobRecordingOfficeSync, .openAICompatibleRealtimeSession,
            .openClawGatewaySocket, .openClawBridgeRequest, .openClawEventStream, .gatewayConnectionTest,
            .openClawSkillCatalog, .pairedComputer,
        ])
        XCTAssertFalse(NetworkEndpointClass.loopback.permitsCleartextToTailnetName)
    }

    func testANameThatOnlyLooksLikeATailnetNameIsStillRefused() {
        for host in ["ts.net.example.com", "evilts.net", "foo.ts.net.", "foo.ts.net.evil.example", "xts.net"] {
            XCTAssertEqual(EndpointPolicy.validate("http://\(host)/", for: .mcpHTTPTransport, build: .release).rejection,
                           .cleartextHTTPNotPermitted(host: host, route: .mcpHTTPTransport), host)
        }
    }

    /// The rule does not refuse the name in cleartext, but does not treat it as a private host
    /// either: over https it is accepted on a cloud route too.
    func testATailnetNameIsNotAPrivateHost() {
        for route in NetworkRoute.allCases {
            XCTAssertNil(EndpointPolicy.validate("https://foo.ts.net/v1", for: route, build: .release).rejection,
                         route.rawValue)
        }
        XCTAssertNil(EndpointPolicy.validate("https://foo.ts.net/v1", for: .llmCompletion, build: .release).rejection)
        XCTAssertFalse(URLFetchGuard.isBlockedHost("foo.ts.net"))
    }

    func testACredentialIsRefusedBeforeATailnetNameIsAccepted() {
        XCTAssertEqual(EndpointPolicy.validate("http://user:pw@foo.ts.net:8123/", for: .mcpHTTPTransport,
                                               build: .release).rejection, .credentialInURL)
    }

    func testDebugBuildsAcceptATailnetNameAsBefore() {
        for route: NetworkRoute in [.mcpHTTPTransport, .llmCompletion, .webSearch] {
            XCTAssertNil(EndpointPolicy.validate("http://foo.ts.net:8123/x", for: route, build: .debug).rejection,
                         route.rawValue)
        }
    }

    func testIsTailnetName() {
        for host in ["ts.net", "TS.NET", "foo.ts.net", "box.tailnet.ts.net", "Foo.Ts.Net"] {
            XCTAssertTrue(EndpointPolicy.isTailnetName(host), host)
        }
        for host in ["", "net", "ts.net.", "foo.ts.net.", "evilts.net", "xts.net", "ts.net.example.com",
                     "foo.ts.net.evil.example", "foots.net", "example.com", "100.64.0.1", "nuc"] {
            XCTAssertFalse(EndpointPolicy.isTailnetName(host), host)
        }
    }

    func testDebugBuildsKeepTheExistingDevelopmentLoop() {
        XCTAssertNil(EndpointPolicy.validate("http://example.com/x", for: .webSearch, build: .debug).rejection)
    }

    func testHTTPSToAPublicHostIsFineEverywhere() {
        for route in NetworkRoute.allCases {
            XCTAssertNil(EndpointPolicy.validate("https://api.example.com/v1", for: route, build: .release).rejection,
                         route.rawValue)
        }
    }

    // MARK: - Combined with the medical guard

    func testRequireOpenableAppliesTheMedicalRuleBeforeTheEndpointRule() {
        let previous = MedicalEgressGuard.currentMode
        MedicalEgressGuard.currentMode = { .localOnly }
        defer { MedicalEgressGuard.currentMode = previous }

        XCTAssertThrowsError(try EndpointPolicy.requireOpenable("https://api.example.com",
                                                                for: .elevenLabsSpeechSynthesis,
                                                                build: .release)) { error in
            XCTAssertTrue(error is MedicalEgressRefusal)
        }
        XCTAssertNoThrow(try EndpointPolicy.requireOpenable("https://huggingface.co/model",
                                                            for: .localModelDownload, build: .release))
    }

    func testRejectionsDescribeThemselvesUsefully() {
        let rejection = EndpointPolicy.validate("http://10.1.1.1/x", for: .webSearch, build: .release).rejection
        XCTAssertTrue(rejection?.description.contains("webSearch") == true)
        XCTAssertTrue(rejection?.description.contains("10.1.1.1") == true)
    }
}

private extension Result where Success == URL, Failure == EndpointPolicy.Rejection {
    var rejection: EndpointPolicy.Rejection? {
        if case .failure(let rejection) = self { return rejection }
        return nil
    }
}
