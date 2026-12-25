import XCTest
@testable import OpenGlasses

/// Plan OB P2: the edges of the agent addresses that live outside `AgentRelay`.
@MainActor
final class AgentRelayWiringTests: XCTestCase {

    /// No build has a relay yet. The change that gives one a host says so in the privacy manifest, and
    /// in the registry, in the same commit.
    func testABuildWithARelayHostDeclaresWhatItSends() throws {
        guard !Config.agentRelayDefaultHost.isEmpty else {
            XCTAssertNil(NetworkDataClass.subscriptionProof.privacyManifestType)
            return
        }
        XCTAssertEqual(NetworkDataClass.subscriptionProof.privacyManifestType, "NSPrivacyCollectedDataTypePurchaseHistory")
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
