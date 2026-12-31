import XCTest
@testable import OpenGlasses

/// The daily checks of mail and messages, and what is left where the Shortcut templates were.
@MainActor
final class AutomationChecksTests: XCTestCase {

    func testEachCheckHasItsSignedFileUnderTheNameItKeepsInShortcuts() throws {
        for check in AutomationCheck.allCases {
            let file = try XCTUnwrap(check.file(), "\(check.shortcutName) is not in the app")
            XCTAssertEqual(file.lastPathComponent, check.shortcutName + ".shortcut")
            XCTAssertEqual(try Data(contentsOf: file).prefix(4), Data("AEA1".utf8), "it must be signed")
            XCTAssertFalse(check.title.isEmpty)
            XCTAssertNotEqual(check.does, check.leavesOut)
        }
    }

    func testTheShortcutThatRunsTheChecksIsInTheAppAndSigned() throws {
        let file = try XCTUnwrap(RunChecksShortcut.file())
        XCTAssertEqual(try Data(contentsOf: file).prefix(4), Data("AEA1".utf8))
    }

    /// Two of the app's Shortcuts with one name would be one file in the app and "… 2" in Shortcuts.
    func testNoOtherShortcutInTheAppHasACheckName() {
        let others = ShortcutEntryLibrary.shared.entries.map(\.shortcutName) + [AutomationShortcutRelay.shortcutName]
        let checks = AutomationCheck.allCases.map(\.shortcutName)
            + [DescribeScreenshotShortcut.name, ReadNotificationsShortcut.name, RunChecksShortcut.name]
        XCTAssertEqual(Set(checks).count, checks.count)
        for name in checks {
            XCTAssertFalse(others.contains(name), name)
        }
    }

    /// The templates are gone, but a task somebody added from one is theirs to keep or delete.
    func testATaskAddedFromAnOldTemplateIsKept() {
        let task = AgentScheduler.ScheduledTask(id: "shortcut-news-briefing", name: "News Briefing", prompt: "P",
                                                intervalMinutes: 120, enabled: true, speakResult: false)
        XCTAssertEqual(AgentScheduler.withoutRetiredTasks([task]).map(\.id), [task.id])
    }
}
