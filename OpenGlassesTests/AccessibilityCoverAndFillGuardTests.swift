import XCTest

/// Two faults that look fine in the source and only show in a running app, held by a scan.
final class AccessibilityCoverAndFillGuardTests: XCTestCase {

    private static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("OpenGlasses/Sources")

    /// Filled with the status colours, not the accent, so `.ogProminent` is not a drop-in there.
    private static let notAccentFilled: Set<String> = ["FlashcardView.swift"]

    /// The system's filled button paints white on any accent: 2.8:1 on the dark-mode orange, where
    /// AA needs 4.5. `.ogProminent` and `.ogProminentCompact` pick the label that reads, and
    /// `OGDesignContrastTests.testFilledButtonLabelClearsAAForEveryPreset` measures that choice.
    func testAccentFilledButtonsUseTheStyleThatPicksAReadableLabel() throws {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 500, "the scan found too few files to mean anything")
        var exempt = Set<String>()
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            guard source.contains(".borderedProminent") || source.contains(".glassProminent") else { continue }
            let name = file.lastPathComponent
            if Self.notAccentFilled.contains(name) {
                exempt.insert(name)
            } else {
                XCTFail("\(name): use .ogProminent or .ogProminentCompact, whose label clears AA on every accent")
            }
        }
        XCTAssertEqual(exempt, Self.notAccentFilled, "an exempt file no longer needs to be")
    }

    /// `.accessibilityHidden` around `MainView` un-hides the tabs behind onboarding when it turns
    /// false, so the launch screen is passed in and `MainView` hides for both covers at once.
    /// A UI test cannot hold this: XCUITest lists elements that VoiceOver is not given.
    func testNothingOutsideMainViewHidesItFromAssistiveTechnology() throws {
        let root = try String(contentsOf: Self.sources.appendingPathComponent("App/RootView.swift"), encoding: .utf8)
        let call = "MainView(coveredByLaunchScreen: showLaunchScreen)"
        let after = try XCTUnwrap(root.range(of: call), "RootView no longer tells MainView it is covered")
        let next = root[after.upperBound...].drop { $0.isWhitespace }
        XCTAssertFalse(next.hasPrefix(".accessibilityHidden"), "MainView is hidden from outside again")
        let main = try String(contentsOf: Self.sources.appendingPathComponent("App/Views/MainView.swift"), encoding: .utf8)
        XCTAssertTrue(main.contains(".accessibilityHidden(showOnboarding || coveredByLaunchScreen)"),
                      "the tabs are not hidden behind both covers")
    }
}
