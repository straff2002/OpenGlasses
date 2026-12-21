import XCTest
@testable import OpenGlasses

/// Plan OB P1 — grants per address and per tool: the defaults, the first-run rule, Field Assist's
/// read categories, and what `tools/list` shows.
final class AgentGrantTests: XCTestCase {

    // MARK: - Defaults

    func testTheDefaultsAreThePlans() {
        let grant = AgentGrant.defaults
        XCTAssertEqual(grant.level(for: .tellWearer), .always)
        XCTAssertEqual(grant.level(for: .addNote), .always)
        XCTAssertEqual(grant.level(for: .mailboxStatus), .always)
        XCTAssertEqual(grant.level(for: .addReminder), .askFirst)
        XCTAssertEqual(grant.level(for: .runShortcut(name: "Log water")), .never)
        for category in AgentReadCategory.allCases {
            XCTAssertEqual(grant.level(for: .read(category)), .never, category.rawValue)
        }
    }

    func testTheDefaultToolsDecideWithoutAFirstRunAsk() {
        let grant = AgentGrant()
        XCTAssertEqual(grant.decide(.tellWearer, fieldAssist: false), .run)
        XCTAssertEqual(grant.decide(.addNote, fieldAssist: false), .run)
        XCTAssertEqual(grant.decide(.mailboxStatus, fieldAssist: false), .run)
        XCTAssertEqual(grant.decide(.addReminder, fieldAssist: false), .ask)
        XCTAssertEqual(grant.decide(.runShortcut(name: "Log water"), fieldAssist: false), .refuse)
        XCTAssertEqual(grant.decide(.requestStatus, fieldAssist: false), .refuse, "no Shortcut allowed")
        XCTAssertEqual(grant.decide(.read(.notes), fieldAssist: true), .refuse)
    }

    // MARK: - The rule

    func testTheRuleOnItsOwn() {
        XCTAssertEqual(AgentGrant.decide(level: .never, hasRun: true), .refuse)
        XCTAssertEqual(AgentGrant.decide(level: .never, hasRun: false), .refuse)
        XCTAssertEqual(AgentGrant.decide(level: .askFirst, hasRun: true), .ask)
        XCTAssertEqual(AgentGrant.decide(level: .askFirst, hasRun: false), .ask)
        XCTAssertEqual(AgentGrant.decide(level: .always, hasRun: true), .run)
        XCTAssertEqual(AgentGrant.decide(level: .always, hasRun: false), .ask, "first run asked even under Always")
    }

    // MARK: - Shortcuts

    func testAnAddedShortcutStartsAtAskFirstAndNotRunYet() {
        var grant = AgentGrant()
        grant.addShortcut(named: "  Log water ")
        let shortcut = AgentTool.runShortcut(name: "Log water")
        XCTAssertEqual(grant.level(for: shortcut), .askFirst)
        XCTAssertFalse(grant.hasRun(shortcut))
        XCTAssertEqual(grant.decide(shortcut, fieldAssist: false), .ask)
        XCTAssertEqual(grant.shortcutNames, ["Log water"])
    }

    func testAlwaysStillAsksTheFirstRunThenRuns() {
        var grant = AgentGrant()
        grant.addShortcut(named: "Log water")
        let shortcut = AgentTool.runShortcut(name: "Log water")
        grant.set(.always, for: shortcut)
        XCTAssertEqual(grant.decide(shortcut, fieldAssist: false), .ask)
        grant.recordRun(shortcut)
        XCTAssertTrue(grant.hasRun(shortcut))
        XCTAssertEqual(grant.decide(shortcut, fieldAssist: false), .run)
    }

    func testAllowingAgainAfterNeverOwesANewFirstRun() {
        var grant = AgentGrant()
        let shortcut = AgentTool.runShortcut(name: "Log water")
        grant.addShortcut(named: "Log water")
        grant.set(.always, for: shortcut)
        grant.recordRun(shortcut)
        grant.set(.never, for: shortcut)
        XCTAssertEqual(grant.decide(shortcut, fieldAssist: false), .refuse)
        grant.set(.always, for: shortcut)
        XCTAssertFalse(grant.hasRun(shortcut))
        XCTAssertEqual(grant.decide(shortcut, fieldAssist: false), .ask)
    }

    func testAskFirstToAlwaysIsNotNewlyAllowed() {
        var grant = AgentGrant()
        grant.set(.always, for: .addReminder)
        XCTAssertTrue(grant.hasRun(.addReminder))
        XCTAssertEqual(grant.decide(.addReminder, fieldAssist: false), .run)
    }

    func testADefaultToolTurnedOffAndBackOnIsAskedOnce() {
        var grant = AgentGrant()
        grant.set(.never, for: .tellWearer)
        XCTAssertEqual(grant.decide(.tellWearer, fieldAssist: false), .refuse)
        grant.set(.always, for: .tellWearer)
        XCTAssertEqual(grant.decide(.tellWearer, fieldAssist: false), .ask)
        grant.recordRun(.tellWearer)
        XCTAssertEqual(grant.decide(.tellWearer, fieldAssist: false), .run)
    }

    func testShortcutNamesMatchWithoutCaseAndOnlyTheListed() {
        var grant = AgentGrant()
        grant.addShortcut(named: "Log water")
        XCTAssertEqual(grant.level(for: .runShortcut(name: "log WATER")), .askFirst)
        grant.addShortcut(named: "LOG WATER")
        XCTAssertEqual(grant.shortcutNames, ["Log water"], "the same Shortcut is not added twice")
        grant.set(.always, for: .runShortcut(name: "log water"))
        grant.recordRun(.runShortcut(name: "LOG water"))
        XCTAssertEqual(grant.decide(.runShortcut(name: "Log water"), fieldAssist: false), .run)
        XCTAssertEqual(grant.decide(.runShortcut(name: "Delete all photos"), fieldAssist: false), .refuse)
        XCTAssertEqual(grant.decide(.runShortcut(name: ""), fieldAssist: false), .refuse)
    }

    func testABlankShortcutNameIsNotAdded() {
        var grant = AgentGrant()
        grant.addShortcut(named: "   ")
        grant.set(.always, for: .runShortcut(name: ""))
        XCTAssertTrue(grant.shortcutNames.isEmpty)
    }

    func testRemovingAShortcut() {
        var grant = AgentGrant()
        grant.addShortcut(named: "Log water")
        grant.removeShortcut(named: "log water")
        XCTAssertTrue(grant.shortcutNames.isEmpty)
        XCTAssertEqual(grant.decide(.runShortcut(name: "Log water"), fieldAssist: false), .refuse)
        grant.addShortcut(named: "Log water")
        XCTAssertFalse(grant.hasRun(.runShortcut(name: "Log water")), "re-adding owes a first run again")
    }

    func testAllowedShortcutNamesLeaveOutNever() {
        var grant = AgentGrant()
        grant.addShortcut(named: "Start focus")
        grant.addShortcut(named: "Log water")
        grant.addShortcut(named: "Call mum")
        grant.set(.never, for: .runShortcut(name: "Call mum"))
        XCTAssertEqual(grant.shortcutNames, ["Call mum", "Log water", "Start focus"])
        XCTAssertEqual(grant.allowedShortcutNames, ["Log water", "Start focus"])
    }

    // MARK: - Read categories

    func testFieldAssistCategoriesNeedFieldAssist() {
        XCTAssertEqual(AgentReadCategory.allCases.filter(\.needsFieldAssist), [.jobs, .vanStock, .reports])
        var grant = AgentGrant()
        for category in AgentReadCategory.allCases {
            grant.set(.always, for: .read(category))
            grant.recordRun(.read(category))
        }
        XCTAssertEqual(grant.decide(.read(.notes), fieldAssist: false), .run)
        XCTAssertEqual(grant.decide(.read(.daySummaries), fieldAssist: false), .run)
        XCTAssertEqual(grant.decide(.read(.jobs), fieldAssist: false), .refuse)
        XCTAssertEqual(grant.decide(.read(.vanStock), fieldAssist: false), .refuse)
        XCTAssertEqual(grant.decide(.read(.reports), fieldAssist: false), .refuse)
        XCTAssertEqual(grant.decide(.read(.jobs), fieldAssist: true), .run)
    }

    func testTurningOnACategoryOwesAFirstRun() {
        var grant = AgentGrant()
        grant.set(.always, for: .read(.notes))
        XCTAssertEqual(grant.decide(.read(.notes), fieldAssist: false), .ask)
    }

    // MARK: - tools/list

    func testListedToolsByDefault() {
        XCTAssertEqual(AgentGrant().listedTools(fieldAssist: true),
                       ["tell_wearer", "add_note", "add_reminder", "mailbox_status"])
    }

    func testNeverIsNotListed() {
        var grant = AgentGrant()
        grant.set(.never, for: .addReminder)
        grant.set(.never, for: .tellWearer)
        XCTAssertEqual(grant.listedTools(fieldAssist: false), ["add_note", "mailbox_status"])
    }

    func testShortcutToolsAreListedOnlyWithAnAllowedShortcut() {
        var grant = AgentGrant()
        grant.addShortcut(named: "Log water")
        XCTAssertEqual(grant.listedTools(fieldAssist: false),
                       ["tell_wearer", "add_note", "add_reminder", "mailbox_status", "run_shortcut", "request_status"])
        XCTAssertEqual(grant.decide(.requestStatus, fieldAssist: false), .run)

        grant.set(.never, for: .runShortcut(name: "Log water"))
        XCTAssertFalse(grant.listedTools(fieldAssist: false).contains("run_shortcut"))
        XCTAssertFalse(grant.listedTools(fieldAssist: false).contains("request_status"))
        XCTAssertEqual(grant.decide(.requestStatus, fieldAssist: false), .refuse)
    }

    func testReadCategoriesListedWhenOnAndAvailable() {
        var grant = AgentGrant()
        grant.set(.askFirst, for: .read(.notes))
        grant.set(.always, for: .read(.jobs))
        XCTAssertEqual(grant.listedTools(fieldAssist: false),
                       ["tell_wearer", "add_note", "add_reminder", "mailbox_status", "read_notes"])
        XCTAssertEqual(grant.listedTools(fieldAssist: true),
                       ["tell_wearer", "add_note", "add_reminder", "mailbox_status", "read_notes", "read_jobs"])
    }

    func testWireNames() {
        XCTAssertEqual(AgentTool.tellWearer.wireName, "tell_wearer")
        XCTAssertEqual(AgentTool.addNote.wireName, "add_note")
        XCTAssertEqual(AgentTool.addReminder.wireName, "add_reminder")
        XCTAssertEqual(AgentTool.mailboxStatus.wireName, "mailbox_status")
        XCTAssertEqual(AgentTool.runShortcut(name: "x").wireName, "run_shortcut")
        XCTAssertEqual(AgentTool.requestStatus.wireName, "request_status")
        XCTAssertEqual(AgentReadCategory.allCases.map { AgentTool.read($0).wireName },
                       ["read_notes", "read_day_summaries", "read_jobs", "read_van_stock", "read_reports"])
    }

    // MARK: - Codable

    func testRoundTripsThroughJSON() throws {
        var grant = AgentGrant()
        grant.addShortcut(named: "Log water")
        grant.set(.always, for: .runShortcut(name: "Log water"))
        grant.set(.never, for: .tellWearer)
        grant.set(.askFirst, for: .read(.notes))
        let back = try JSONDecoder().decode(AgentGrant.self, from: JSONEncoder().encode(grant))
        XCTAssertEqual(back, grant)
        XCTAssertEqual(back.decide(.runShortcut(name: "Log water"), fieldAssist: false), .ask)
        XCTAssertEqual(back.level(for: .tellWearer), .never)
    }

    func testGrantsArePerAddress() {
        var claude = AgentGrant()
        let desk = AgentGrant()
        claude.set(.never, for: .tellWearer)
        XCTAssertEqual(desk.decide(.tellWearer, fieldAssist: false), .run)
        XCTAssertEqual(claude.decide(.tellWearer, fieldAssist: false), .refuse)
    }
}
