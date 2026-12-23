import XCTest
@testable import OpenGlasses

/// Only a pick stores the assistant's model. A turn that needs another model for a while borrows
/// it (`Config.borrowModel`), which stores nothing.
///
/// Turns used to store their model and store the old one back, and the borrowed model could stay
/// for good: the app killed mid-turn, or two turns overlapping. Read from the sources, because a
/// new call that stores a turn's model would pass every test of the turn itself.
final class TurnModelBorrowGuardTests: XCTestCase {

    private static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("OpenGlasses/Sources")

    /// The files that may store the wearer's choice, and why each one is a pick.
    private static let storesTheChoice: [String: String] = [
        "Config.swift": "the setting itself, first-run setup, and a mode the wearer switched to",
        "ModelPickerSheet.swift": "the model picker",
        "ModelRoleWriter.swift": "Settings › Assistant, and the on-phone model picker through it",
        "OnboardingView.swift": "the key step of setup",
        "SettingsScreens.swift": "the fallback after the chosen model is deleted",
        "OrgProfileManager.swift": "an organisation's installed model, and the fallback when it goes",
        "UITestSupport.swift": "a UI test's starting state",
    ]

    /// How many times each file may make a mode's model the wearer's choice. Each is the wearer
    /// switching mode, except the last.
    private static let adoptsAModesModel: [String: Int] = [
        "OpenGlassesApp.swift": 2,          // a mode's wake phrase; the lens launcher's mode list
        "PersonaPickerSheet.swift": 2,      // the mode picker, as a sheet and as a tab
        "CarPlaySceneDelegate.swift": 1,    // CarPlay's mode list
        "WatchConnectivityManager.swift": 1, // the watch's mode list
        // The app's own doing: a spoken result from a mode makes it the mode in use, and stays.
        // Counted so that a second one fails here.
        "AgentNotificationQueue.swift": 1,
    ]

    /// Every Swift source with its comment lines taken out, by file name.
    private func code() throws -> [(file: String, text: String)] {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
        var files: [(file: String, text: String)] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
                .components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            files.append((file: url.lastPathComponent, text: text))
        }
        XCTAssertGreaterThan(files.count, 100, "the sources were not found")
        return files
    }

    private func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    /// `setActiveModelId(` and `chooseAssistantModel(` store the choice.
    func testOnlyPickSitesStoreTheChoice() throws {
        var offenders: [String] = []
        for (file, text) in try code() where Self.storesTheChoice[file] == nil {
            if text.contains("setActiveModelId(") || text.contains("chooseAssistantModel(") {
                offenders.append(file)
            }
        }
        XCTAssertEqual(offenders, [], "a turn borrows its model with Config.borrowModel and hands it back")
    }

    func testOnlyConfigTouchesTheStoredKey() throws {
        var offenders: [String] = []
        for (file, text) in try code() where text.contains("\"activeModelId\"") {
            if file == "Config.swift" { continue }
            // Settings reads it to redraw its Assistant row. Its one `=` is the declaration.
            if file == "SettingsView.swift", count("\"activeModelId\"", in: text) == 1,
               count("activeModelId = ", in: text) == 1 { continue }
            offenders.append(file)
        }
        XCTAssertEqual(offenders, [])
        let config = try XCTUnwrap(try code().first(where: { $0.file == "Config.swift" })).text
        XCTAssertEqual(count("forKey: activeModelKey", in: config), 2, "one read and one write")
    }

    func testAModesModelBecomesTheChoiceOnlyWhereTheWearerSwitchesMode() throws {
        var found: [String: Int] = [:]
        for (file, text) in try code() where file != "Config.swift" {
            let calls = count("adoptPersonaModel(", in: text)
            if calls > 0 { found[file] = calls }
        }
        XCTAssertEqual(found, Self.adoptsAModesModel,
                       "one run under a mode borrows its model: Config.borrowPersonaModel")
    }

    /// The borrowers borrow.
    func testTheBorrowersStoreNothing() throws {
        let files = Dictionary(try code().map { ($0.file, $0.text) }, uniquingKeysWith: { first, _ in first })
        for file in ["LLMService.swift", "AgentScheduler.swift", "OpenGlassesApp.swift"] {
            let text = try XCTUnwrap(files[file])
            XCTAssertTrue(text.contains("Config.borrowModel("), file)
            XCTAssertTrue(text.contains("Config.returnModel("), file)
        }
        let scheduler = try XCTUnwrap(files["AgentScheduler.swift"])
        XCTAssertFalse(scheduler.contains("adoptPersonaModel("), "a scheduled run under a mode is a borrow")
    }

    /// A spoken turn that leaves before its runner starts hands its model back on the way out.
    func testTheSpokenTurnHandsItsModelBackWhenItLeavesEarly() throws {
        let app = try String(contentsOf: Self.sources.appendingPathComponent("App/OpenGlassesApp.swift"), encoding: .utf8)
        let early = try XCTUnwrap(app.range(of: "guard spokenTurnGate.ownsRouting(admissionID) else {\n            // Nothing suspends"))
        let body = app[early.upperBound...].prefix(700)
        XCTAssertTrue(body.contains("Config.returnModel(turnModelBorrow)"))
        XCTAssertTrue(body.contains("llmService.offlineHandoffTurn = false"))
    }
}
