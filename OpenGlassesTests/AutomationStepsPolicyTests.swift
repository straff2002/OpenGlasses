import XCTest
@testable import OpenGlasses

/// Plan PL P2 — how the four steps of Automation & Agents are drawn, and that the page draws them so.
final class AutomationStepsPolicyTests: XCTestCase {

    private func later(_ policy: AutomationStepsPolicy) -> [AutomationStepsPolicy.StepState] {
        [policy.workOnItsOwn, policy.connectAgents, policy.runYourOwn]
    }

    func testStepOneIsOpenWhateverTheSwitchSays() {
        for on in [false, true] {
            for shown in [false, true] {
                XCTAssertEqual(AutomationStepsPolicy(switchOn: on, switchShown: shown).hearWhatNeedsYou, .open,
                               "on \(on), shown \(shown)")
            }
        }
    }

    func testTheLaterStepsAreDimmedUntilTheSwitchIsOn() {
        XCTAssertEqual(later(.init(switchOn: false, switchShown: true)), [.dimmed, .dimmed, .dimmed])
        XCTAssertEqual(later(.init(switchOn: true, switchShown: true)), [.open, .open, .open])
    }

    /// An organisation that pinned the switch hid it: there is nothing to turn on, so nothing waits.
    func testTheLaterStepsAreLeftOutWhereTheSwitchIsHidden() {
        for on in [false, true] {
            XCTAssertEqual(later(.init(switchOn: on, switchShown: false)), [.hidden, .hidden, .hidden], "on \(on)")
        }
    }

    // MARK: - The page itself, read from its source

    private func page() throws -> String {
        try XCTUnwrap(SourceTree.appSource("App/Views/AgenticFeaturesView.swift")).text
    }

    /// The text of one computed property of the page, up to the next `private var` or `private func`.
    private func property(_ name: String, in source: String) throws -> String {
        let start = try XCTUnwrap(source.range(of: "private var \(name): some View {"), name)
        let rest = source[start.upperBound...]
        let ends = ["\n    private var ", "\n    private func ", "\n    @ViewBuilder", "\n}\n"]
            .compactMap { rest.range(of: $0)?.lowerBound }
        return String(rest[..<(ends.min() ?? rest.endIndex)])
    }

    /// Email and Message Checks, the digest and Describe Screenshots run without the switch, so they
    /// must be reachable with it off.
    func testStepOneIsDrawnOutsideTheSwitchsCondition() throws {
        let source = try page()
        let step = try property("hearWhatNeedsYou", in: source)
        for row in ["AutomationChecksView(", "DigestSettingsView(", "DescribeScreenshotsView("] {
            XCTAssertTrue(step.contains(row), row)
        }
        for condition in ["if steps", "if enabled", "agentModeEnabled", ".disabled("] {
            XCTAssertFalse(step.contains(condition), condition)
        }
        let body = try XCTUnwrap(source.range(of: "var body: some View {"))
        let first = try XCTUnwrap(source.range(of: "hearWhatNeedsYou", range: body.upperBound..<source.endIndex))
        XCTAssertFalse(source[body.upperBound..<first.lowerBound].contains("if "), "drawn first, and always")
    }

    func testTheStepsAreDrawnInOrder() throws {
        let source = try page()
        let headers = ["1. Hear what needs you", "2. Let Avenkin work on its own",
                       "3. Connect your computer and agents", "4. Run your own"]
        let places = try headers.map { try XCTUnwrap(source.range(of: $0), $0).lowerBound }
        XCTAssertEqual(places, places.sorted())
    }
}
