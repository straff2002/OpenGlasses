import XCTest
@testable import OpenGlasses

/// The Lock Screen Live Activity's one row of buttons, held to the slot the system gives it.
///
/// The row used to be a 2 × 2 grid of 44 pt capsules under a header and a status line, and the
/// Lock Screen cut its bottom row off on a phone. These pin the replacement: one row, at most four,
/// Talk first, and a height that leaves margin in the slot at the largest text size the
/// presentation allows.
final class LockScreenActivityLayoutTests: XCTestCase {

    /// Talk holds the first place, so three actions follow it at most, and none are needed.
    func testTalkLeadsAndUpToThreeActionsFollowInOneRow() {
        for available in 0...7 {
            let plan = LockScreenActivityLayout.plan(availableActions: available)
            XCTAssertEqual(plan.actionCount, min(available, 3))
            XCTAssertEqual(plan.buttonCount, plan.actionCount + 1)
            XCTAssertLessThanOrEqual(plan.buttonCount, LockScreenActivityLayout.maxButtons)
        }
    }

    func testOneOrTwoButtonsSitBesideTheirLabelsAndMoreStackThem() {
        XCTAssertEqual(LockScreenActivityLayout.plan(availableActions: 0).style, .glyphBesideLabel)
        XCTAssertEqual(LockScreenActivityLayout.plan(availableActions: 1).style, .glyphBesideLabel)
        XCTAssertEqual(LockScreenActivityLayout.plan(availableActions: 2).style, .glyphOverLabel)
        XCTAssertEqual(LockScreenActivityLayout.plan(availableActions: 5).style, .glyphOverLabel)
    }

    /// The widget draws Talk before the actions in both of its rows, and it is the only button
    /// that starts a turn there.
    func testTheWidgetDrawsTalkFirstInBothRows() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("GlassesActivityWidget/GlassesActivityWidget.swift"), encoding: .utf8)
        let lead = try XCTUnwrap(source.range(of: "rowButton(label: talkItem.label"))
        let actions = try XCTUnwrap(source.range(of: "ForEach(items)"))
        XCTAssertLessThan(lead.lowerBound, actions.lowerBound, "the Lock Screen row does not start with Talk")
        XCTAssertTrue(source.contains("ForEach([talkItem] + "), "the Dynamic Island row does not start with Talk")
        XCTAssertFalse(source.contains("openglasses://connect"), "Connect starts the same turn as Talk")
    }

    /// The slot is 160 pt. The line heights are the system fonts' at the default size and at
    /// xLarge, the presentation's cap: `.caption` (status), `.callout` glyph, `.caption2` caption.
    func testTheRowFitsTheSlotWithMarginUpToTheTextSizeCap() {
        let sizes: [(name: String, status: CGFloat, glyph: CGFloat, caption: CGFloat)] = [
            ("default", 16, 21, 13),
            ("xLarge", 19, 25, 16),
        ]
        for size in sizes {
            for style in [LockScreenActivityLayout.ButtonStyle.glyphOverLabel, .glyphBesideLabel] {
                let height = LockScreenActivityLayout.estimatedHeight(
                    statusLine: size.status, glyph: size.glyph, caption: size.caption, style: style)
                XCTAssertLessThanOrEqual(height, LockScreenActivityLayout.systemHeightLimit - 12,
                                         "\(size.name), \(style): \(height) pt leaves no margin")
            }
        }
    }

    /// Even an empty status line keeps every button a fingertip tall.
    func testButtonsStayATouchTargetTall() {
        let height = LockScreenActivityLayout.estimatedHeight(statusLine: 0, glyph: 10, caption: 8,
                                                              style: .glyphOverLabel)
        let chrome = LockScreenActivityLayout.outerPadding * 2
            + LockScreenActivityLayout.headerRowHeight + LockScreenActivityLayout.sectionSpacing
        XCTAssertGreaterThanOrEqual(height - chrome, LockScreenActivityLayout.minimumButtonHeight)
    }
}
