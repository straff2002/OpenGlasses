import XCTest
@testable import OpenGlasses

/// Lists whose rows and data could fall out of step in one update, which UIKit's list asserts on
/// ("invalid number of items in section"). Each screen's rule is pure and tested here; the views
/// only call it.
@MainActor
final class ListRowsInStepTests: XCTestCase {

    // MARK: - Advanced Actions: a swipe-delete leaves exactly the rows it did not take

    private func mine(_ id: String) -> QuickAction {
        QuickAction(id: id, label: id.capitalized, icon: "star", type: .prompt, promptText: "Do \(id)")
    }

    /// Reproduced in the simulator on 2026-12-16: Record, swiped and deleted, was merged back by
    /// the next read, and UIKit asserted on the unchanged count.
    func testDeletingAnActionLosesExactlyThatRow() {
        let actions = [mine("one"), QuickAction.recordMeeting, mine("two")]
        let result = AdvancedQuickActionsView.deleting(at: [0], from: actions)
        XCTAssertEqual(result.deleted, ["one"])
        XCTAssertEqual(result.remaining.map(\.id), [QuickAction.recordMeeting.id, "two"])
        XCTAssertEqual(result.remaining.count, actions.count - 1)
    }

    func testTheAppsOwnActionsAreNeverDeletedAndKeepTheirPlace() {
        let managed = [QuickAction.recordMeeting] + QuickAction.travelTemplates
        for action in managed {
            let actions = [mine("one"), action, mine("two")]
            let result = AdvancedQuickActionsView.deleting(at: [1], from: actions)
            XCTAssertEqual(result.deleted, [], "\(action.id) was deleted")
            XCTAssertEqual(result.remaining.map(\.id), actions.map(\.id))
        }
    }

    func testSeveralRowsAtOnceAndAnOffsetPastTheEnd() {
        let actions = [mine("one"), mine("two"), QuickAction.recordMeeting, mine("three")]
        let result = AdvancedQuickActionsView.deleting(at: [0, 3, 9], from: actions)
        XCTAssertEqual(result.deleted, ["one", "three"])
        XCTAssertEqual(result.remaining.map(\.id), ["two", QuickAction.recordMeeting.id])
    }

    // MARK: - Custom Vaults: a swiped vault leaves the data in the swipe

    private func manifest(_ id: String) -> VaultManifest {
        VaultManifest(id: id, name: id.capitalized, version: "1.0.0", files: [])
    }

    func testAVaultBeingUninstalledIsNotListedEvenWhileItIsStillOnDisk() {
        let onDisk = [manifest("alpha"), manifest("beta"), manifest("gamma")]
        XCTAssertEqual(VaultManagerView.listed(onDisk, uninstalling: ["beta"]).map(\.id), ["alpha", "gamma"])
        XCTAssertEqual(VaultManagerView.listed(onDisk, uninstalling: []).map(\.id), ["alpha", "beta", "gamma"])
    }

    func testTwoVaultsClaimingOneIdAreListedOnce() {
        let onDisk = [manifest("alpha"), manifest("beta"), manifest("alpha")]
        XCTAssertEqual(VaultManagerView.listed(onDisk, uninstalling: []).map(\.id), ["alpha", "beta"])
    }

    /// Once the uninstall returns its id leaves the set, so a vault it could not remove is read
    /// back from the disk and listed again.
    func testAVaultTheUninstallLeftOnDiskIsListedAgainWhenItEnds() {
        let stillOnDisk = [manifest("alpha"), manifest("beta")]
        var uninstalling: Set<String> = ["beta"]
        XCTAssertEqual(VaultManagerView.listed(stillOnDisk, uninstalling: uninstalling).map(\.id), ["alpha"])
        uninstalling.subtract(["beta"])
        XCTAssertEqual(VaultManagerView.listed(stillOnDisk, uninstalling: uninstalling).map(\.id), ["alpha", "beta"])
    }

    // MARK: - ClawHub: rows keyed on the slug

    private func skill(_ slug: String, name: String? = nil) -> ClawHubSkill {
        ClawHubSkill(slug: slug, name: name ?? slug, description: "", version: nil, downloads: nil,
                     stars: nil, owner: nil, updatedAt: nil, score: nil)
    }

    func testARepeatedSlugIsListedOnceAndTheFirstIsKept() {
        let page = [skill("weather", name: "Weather"), skill("notes"), skill("weather", name: "Weather 2"),
                    skill("timer"), skill("notes")]
        let listed = ClawHubSkill.firstOfEachSlug(page)
        XCTAssertEqual(listed.map(\.slug), ["weather", "notes", "timer"])
        XCTAssertEqual(listed.first?.name, "Weather")
    }

    /// Load More appends a page to the list: a slug the list already has, or one the page repeats,
    /// is not drawn twice.
    func testAPageAppendedToTheListAddsOnlyNewSlugs() {
        let listed = [skill("weather"), skill("notes")]
        let more = [skill("notes"), skill("timer"), skill("timer"), skill("maps")]
        XCTAssertEqual(ClawHubSkill.firstOfEachSlug(listed + more).map(\.slug),
                       ["weather", "notes", "timer", "maps"])
    }

    func testACompatibilityAnswerLandsOnItsOwnSkillAfterTheListChanged() {
        // The check began on [weather, notes, timer]; a sort then put the list in another order.
        var skills = [skill("timer"), skill("weather"), skill("notes")]
        var meta = ClawHubSkillMetadata()
        meta.emoji = "sun"
        ClawHubSkill.record(metadata: meta, compatibility: .compatible, forSlug: "weather", in: &skills)
        XCTAssertEqual(skills[1].compatibility, .compatible)
        XCTAssertEqual(skills[1].metadata?.emoji, "sun")
        XCTAssertNil(skills[0].compatibility)
        XCTAssertNil(skills[2].compatibility)
    }

    func testACompatibilityAnswerForASkillNoLongerListedChangesNothing() {
        var skills = [skill("timer")]
        ClawHubSkill.record(metadata: nil, compatibility: .openclawRequired, forSlug: "weather", in: &skills)
        XCTAssertEqual(skills.map(\.slug), ["timer"])
        XCTAssertNil(skills[0].compatibility)
    }

    // MARK: - Local model downloads: one row per model in every state

    func testEveryRecommendedModelHasARowWhetherOrNotADownloadIsRunning() {
        XCTAssertEqual(LocalModelOfferRow.row(compatible: true, downloading: false), .download(enabled: true))
        XCTAssertEqual(LocalModelOfferRow.row(compatible: true, downloading: true), .download(enabled: false),
                       "a download running dims the row; it does not take it away")
        XCTAssertEqual(LocalModelOfferRow.row(compatible: false, downloading: false), .needsMemory)
        XCTAssertEqual(LocalModelOfferRow.row(compatible: false, downloading: true), .needsMemory)
    }

    /// Starting or ending a download changes no model's kind of row, only whether it can be pressed.
    func testADownloadStartingOrEndingKeepsEachModelsKindOfRow() {
        for compatible in [true, false] {
            let idle = LocalModelOfferRow.row(compatible: compatible, downloading: false)
            let busy = LocalModelOfferRow.row(compatible: compatible, downloading: true)
            switch (idle, busy) {
            case (.needsMemory, .needsMemory), (.download, .download): break
            default: XCTFail("compatible \(compatible): the row changed kind when a download started")
            }
        }
    }
}
