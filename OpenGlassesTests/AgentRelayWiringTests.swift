import XCTest
@testable import OpenGlasses

/// Plan OB P2: the edges of the agent addresses that live outside `AgentRelay`.
@MainActor
final class AgentRelayWiringTests: XCTestCase {

    func testTheBuildPointsAtOurRelay() {
        XCTAssertEqual(Config.agentRelayDefaultHost, "connector.avenkin.com")
        XCTAssertEqual(AgentRelayAvailability.relay(host: Config.agentRelayDefaultHost, testRelayOn: false),
                       .hosted(host: "connector.avenkin.com"))
    }

    /// Having a host turns nothing on: the wearer's switch still decides.
    func testTheHostAloneOpensNothing() {
        func decide(switchedOn: Bool) -> AgentRelayAvailability {
            .decide(agentModeOn: true, medicalMode: false, host: Config.agentRelayDefaultHost, testRelayOn: false,
                    switchedOn: switchedOn)
        }
        XCTAssertEqual(decide(switchedOn: false), .unavailable(.switchedOff))
        XCTAssertTrue(decide(switchedOn: true).isAvailable)
    }

    /// The registry, the privacy manifest and the in-app privacy text say what goes to the relay for
    /// as long as a build has a host.
    func testABuildWithARelayHostDeclaresWhatItSends() throws {
        XCTAssertEqual(NetworkRoute.agentRelay.dataClasses, [.credential, .deviceIdentifier, .subscriptionProof, .frame, .promptText])
        XCTAssertEqual(NetworkDataClass.subscriptionProof.privacyManifestType, "NSPrivacyCollectedDataTypePurchaseHistory")

        let url = SourceTree.repoRoot.appendingPathComponent("OpenGlasses/Sources/Resources/PrivacyInfo.xcprivacy")
        let data = try Data(contentsOf: url)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let entries = try XCTUnwrap(plist["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        let types = entries.compactMap { $0["NSPrivacyCollectedDataType"] as? String }
        XCTAssertEqual(types.filter { $0 == "NSPrivacyCollectedDataTypePurchaseHistory" }.count, 1)
        XCTAssertTrue(types.contains("NSPrivacyCollectedDataTypeDeviceID"))
        let manifest = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(manifest.contains(Config.agentRelayDefaultHost), "the manifest's header names the relay")
        XCTAssertFalse(manifest.contains("one developer-operated service"), "the relay is a second one")

        let settings = try XCTUnwrap(SourceTree.appSource("App/Views/SettingsView.swift")).text
        for sentence in [
            "nothing goes to Avenkin's relay at \(Config.agentRelayDefaultHost) until you turn it on and add an agent.",
            "proof of your subscription (the App Store's signed record of it, or your team's licence code, which names your organisation)",
            "When you send an agent a picture, faces in it are blurred and it goes sealed, with what you said about it.",
            "It never sends any other photo, your conversations, recordings, location or your name for the agent.",
            "The relay sees an agent's message for the length of one request, then stores it sealed so that only this phone can open it.",
        ] {
            XCTAssertTrue(settings.contains(sentence), "Settings, Privacy no longer says: \(sentence)")
        }
        let agents = try XCTUnwrap(SourceTree.appSource("App/Views/Agents/YourAgentsView.swift")).text
        XCTAssertTrue(agents.contains("What goes to the relay"))
        XCTAssertTrue(agents.contains("A picture you send an agent has its faces blurred and goes sealed"))
        XCTAssertTrue(agents.contains("proof of your subscription or team licence"))
    }

    func testTheRouteIsBlockedInLocalOnlyAndOwnedByTheClient() {
        XCTAssertTrue(NetworkRoute.agentRelay.medicalPolicy.blocksLocalOnly)
        XCTAssertEqual(NetworkRoute.agentRelay.owningTypes, ["HTTPAgentRelayClient"])
        XCTAssertEqual(NetworkRoute.agentRelay.endpointClass, .firstPartyCloud)
    }

    /// An agent's words in the digest are shown as they are: no model is asked to rewrite them.
    func testADigestWithAnAgentsWordsNeverReachesAModel() {
        func digest(outside: Bool?) -> Digest {
            Digest(items: [DigestItem(source: .agent, title: "From desk: hello", createdAt: Date(), priority: .high,
                                      isOutsideText: outside)], overflowCount: 0)
        }
        XCTAssertFalse(NotificationDigestService.mayReachModel(digest(outside: true)))
        XCTAssertTrue(NotificationDigestService.mayReachModel(digest(outside: nil)))
    }

    /// A note an agent sent is marked as an agent's, and list_notes hands notes to the model as data.
    func testANoteFromAnAgentIsMarkedAndFramed() throws {
        let key = "nativeTool_savedNotes"
        let before = UserDefaults.standard.data(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)

        AgentSavedNotes.add("Water the plants", from: "desk")
        let saved = try JSONDecoder().decode([StoredQuickNote].self, from: XCTUnwrap(UserDefaults.standard.data(forKey: key)))
        XCTAssertEqual(saved.map(\.content), ["Water the plants"])
        XCTAssertEqual(saved.first?.origin, SavedNoteOrigin.agent)
        XCTAssertTrue(PromptInjectionPolicy.isUntrustedOutput(toolName: "list_notes", isKnownNativeTool: true))
    }
}
