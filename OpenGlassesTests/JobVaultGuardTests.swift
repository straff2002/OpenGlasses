import XCTest
@testable import OpenGlasses

/// Plan NN P0 — every reader of the stored default vault, of the full vault list, and every place a
/// new session starts, with why it may. A new one fails here: ask `JobVaults`, or add it to the
/// list with the reason it doesn't need to.
final class JobVaultGuardTests: XCTestCase {

    private static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("OpenGlasses/Sources")

    /// Code that names `pattern`, by file: comment lines are left out.
    private func uses(of pattern: String) throws -> [String: Int] {
        let regex = try NSRegularExpression(pattern: pattern)
        let files = try XCTUnwrap(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
        var found: [String: Int] = [:]
        var read = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            read += 1
            let code = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            let count = regex.numberOfMatches(in: code, range: NSRange(code.startIndex..., in: code))
            if count > 0 { found[url.lastPathComponent] = count }
        }
        XCTAssertGreaterThan(read, 500, "the scan found the app's sources")
        return found
    }

    func testOnlyTheJobVaultsReadOrWriteTheStoredDefault() throws {
        XCTAssertEqual(Set(try uses(of: #"[fF]ieldAssistDefaultVaultId"#).keys), [
            // The accessor and its setter.
            "Config.swift",
            // The policy's input, and the write `choose` makes for the person.
            "JobVaults.swift",
            // A company profile's starting value: its name, its type, its content check.
            "SettingKey.swift",
            // Holds, writes, follows and describes that starting value; never reads it for a job.
            "OrgProfileManager.swift",
            // A UI test's technician has chosen a vault.
            "UITestSupport.swift",
        ])
    }

    func testEveryReaderOfTheFullVaultListIsNotAPicker() throws {
        XCTAssertEqual(Set(try uses(of: #"\.allManifests\b"#).keys), [
            // The policy's input.
            "JobVaults.swift",
            // Whether a vault a profile names is on the phone at all.
            "OrgProfileManager.swift",
            // The manuals on the phone, to open. One is asked only in its own job.
            "FieldAssistManualsView.swift",
            // A new vault's id must be free, hidden vaults included.
            "VaultAuthoring.swift",
            // A reviewer's approved learnings go back to the vault they came from.
            "LearningReviewService.swift",
            // A recording is checked against the vault it was made in.
            "SiteRecordingReview.swift",
            // A UI test's empty phone, in Debug only: the policy's input without the vaults already here.
            "UITestVaultSetup.swift",
            // The developer's retrieval run names the vault each question searches; it starts no job.
            "RetrievalPhoneRun.swift",
        ])
    }

    /// The built-in list is compiled in, so reading it directly would go round the one above.
    func testTheBuiltInVaultsAreListedOnlyByTheRegistry() throws {
        XCTAssertEqual(Set(try uses(of: #"\bbuiltInManifests\b"#).keys), ["VaultRegistry.swift"])
    }

    func testNoCodeFallsBackToABuiltInVault() throws {
        XCTAssertEqual(try uses(of: #"\?\?\s*"(refrigeration|it_network|electrical)"|:\s*String\s*=\s*"(refrigeration|it_network|electrical)""#), [:])
    }

    /// Each start either asks `JobVaults` for the vault or is given one that came from it. The
    /// service refuses any other vault, so a missed one fails closed; this keeps it from being missed.
    func testEveryPlaceThatStartsAJobIsKnown() throws {
        XCTAssertEqual(Set(try uses(of: #"\.startSession\(\s*vaultId:|\bstartJob\(\s*vaultId:|\.startUpcomingJob\("#).keys), [
            // The one chokepoint a job starts through, and the next unit's job in the same vault.
            "GuidedJobFlow.swift", "GuidedJobFlow+Upcoming.swift",
            // The Job tab's and the Field Assist tab's, and the vault just picked for a job.
            "JobTabModel.swift", "JobTab.swift", "UpcomingJobViews.swift",
            // `field_session`, the tile, the lens and settings.
            "FieldSessionTool.swift", "OpenGlassesApp.swift", "JobVaults.swift", "FieldAssistSettingsView.swift",
            // Fixtures, in Debug only.
            "UITestSupport.swift", "WorkizFixtureTransport.swift",
        ])
    }

    func testTheServiceChecksEveryNewJobAndNoExistingOne() throws {
        let url = Self.sources.appendingPathComponent("Services/FieldAssist/FieldSessionService.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "offersVaultForNewJob(").count - 1, 1,
                       "asked once, where a new session starts")
        let start = try XCTUnwrap(text.range(of: "    func startSession("))
        let check = try XCTUnwrap(text.range(of: "offersVaultForNewJob("))
        let next = try XCTUnwrap(text.range(of: "    func pauseSession("))
        XCTAssertTrue(start.lowerBound < check.lowerBound && check.lowerBound < next.lowerBound)
    }
}
