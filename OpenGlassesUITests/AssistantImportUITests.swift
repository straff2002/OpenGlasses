import XCTest

/// Plan NZ P1 — bringing memory from another assistant, end to end on the shipping screens: the
/// Memory screen's row opens the import screen, an answer already in the paste box is reviewed,
/// the ticked facts are kept, the Memory screen then shows that import alone, and "Remove
/// everything from this import" takes it all back after a confirmation that says how many.
///
/// The Memory screen is drawn over stores made for the run (`UITestAssistantImport`), in a fresh
/// temporary folder each launch, so nothing here reads or writes the wearer's memory. The pasted
/// answer is invented.
final class AssistantImportUITests: AccessibilityAuditCase {

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func element(containing text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Scrolls the form until `target` is on screen; a form only builds the rows it shows.
    private func reveal(_ target: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(target.exists && target.isHittable) { app.swipeUp() }
    }

    private func dismissConsent(_ app: XCUIApplication) {
        // The configured launch can raise the cloud-sharing consent over everything; this test is
        // about the screens beneath it, and nothing here is sent anywhere.
        let notNow = app.buttons["Not now"]
        if notNow.waitForExistence(timeout: 15) {
            notNow.tap()
            _ = notNow.waitForNonExistence(timeout: 10)
        }
    }

    private var formDeferrals: [AuditDeferral] {
        [.systemFormChrome, .secondaryCopyContrast, .unattributedElementDetection]
    }

    /// The Memory and import screens' own wrapping rows, named. At the default size the audit predicts they
    /// "may be clipped at larger Dynamic Type sizes"; the same screen is audited at the largest
    /// size in `testTheMemoryScreenAndImportScreenAtTheLargestTextSize`, with no clipping
    /// deferral, where these rows are drawn in full. Any other text on the screen still fails.
    private var memoryScreenPredictions: AuditDeferral {
        let named = ["Nothing saved yet", "Say “remember that…”", "Goals",
                     "Bring memory from another assistant", "Copy the request"]
        return AuditDeferral(types: .textClipped,
            reason: "Default-size prediction on wrapping Form rows; the largest-size audit of the same screens draws them in full.",
            matches: { finding in
                // One finding on the import screen carries no element (the paste box, by
                // elimination); the largest-size audit of that screen passes with no deferral.
                guard let label = finding.element?.label else { return finding.element == nil }
                return named.contains { label.hasPrefix($0) }
            })
    }

    func testAPastedAnswerIsKeptShownAsOneImportAndRemovedWhole() {
        let app = launch([.configured, .assistantImport])
        dismissConsent(app)

        // The Memory screen, with nothing saved yet, offers the import.
        let row = element("memory.import", in: app)
        if !row.waitForExistence(timeout: 60) {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "nz-memory-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        reveal(row, in: app)
        awaitScreen(row, named: "The Memory screen's import row", timeout: 5)
        audit(app, screen: "Memory, nothing saved", deferring: formDeferrals + [memoryScreenPredictions])
        row.tap()

        // The import screen: the request with its Copy button, and the invented answer pasted.
        let paste = element("assistantImport.paste", in: app)
        reveal(paste, in: app)
        awaitScreen(paste, named: "The paste box", timeout: 30)
        XCTAssertTrue(element("assistantImport.copy", in: app).exists, "No Copy button for the request")
        XCTAssertTrue((paste.value as? String)?.contains("Spoke & Pedal") == true,
                      "The fixture's answer isn't in the paste box")
        audit(app, screen: "Bring memory", deferring: formDeferrals + [memoryScreenPredictions])

        let review = app.buttons["assistantImport.review"]
        reveal(review, in: app)
        XCTAssertTrue(review.waitForExistence(timeout: 10), "No Review button")
        review.tap()

        // The review: the count line and the one Keep button, which says how many it keeps.
        let keep = app.buttons["assistantImport.keep"]
        awaitScreen(keep, named: "The review's Keep button", timeout: 20)
        XCTAssertTrue(keep.label.hasPrefix("Keep "), "The Keep button doesn't say how many: \(keep.label)")
        XCTAssertTrue(keep.isEnabled, "Nothing is ticked by default")
        XCTAssertTrue(element("assistantImport.countLine", in: app).exists, "No count line above Keep")
        let privateRow = element(containing: "penicillin", in: app)
        reveal(privateRow, in: app)
        XCTAssertTrue(privateRow.exists, "The private fact isn't offered to choose")
        audit(app, screen: "Review an import", deferring: formDeferrals)

        for _ in 0..<8 where !keep.isHittable { app.swipeDown() }
        keep.tap()

        // The result, and the way back to Memory.
        let back = app.buttons["assistantImport.back"]
        awaitScreen(back, named: "The result's Back to Memory button", timeout: 20)
        XCTAssertTrue(element(containing: "Kept ", in: app).exists, "The result doesn't say what was kept")
        back.tap()

        // Memory shows that import alone, with its Remove button.
        let remove = app.buttons["memory.import.remove"]
        reveal(remove, in: app)
        awaitScreen(remove, named: "The import's Remove button", timeout: 20)
        XCTAssertTrue(app.buttons["Show everything"].exists, "The screen isn't showing the import alone")
        XCTAssertTrue(element(containing: "Spoke & Pedal", in: app).exists, "A kept fact isn't listed")
        audit(app, screen: "Memory, one import", deferring: formDeferrals + [memoryScreenPredictions])
        remove.tap()

        // The confirmation says how many facts it removes, and removes them.
        let confirm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove ' AND label ENDSWITH ' facts'")).firstMatch
        awaitScreen(confirm, named: "The removal's confirmation", timeout: 10)
        confirm.tap()

        let removed = element("memory.import.removed", in: app)
        awaitScreen(removed, named: "The removal's result", timeout: 10)
        XCTAssertFalse(app.buttons["memory.import.remove"].exists, "The import is still listed")
        XCTAssertFalse(element(containing: "Spoke & Pedal", in: app).exists, "A removed fact is still listed")
    }

    /// The Memory screen's import row and the import screen at the largest text size, audited
    /// with no clipping deferral, so the default-size predictions above are checked, not assumed.
    func testTheMemoryScreenAndImportScreenAtTheLargestTextSize() {
        let app = launch([.configured, .assistantImport],
                         contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL")
        dismissConsent(app)

        let row = element("memory.import", in: app)
        _ = row.waitForExistence(timeout: 60)
        reveal(row, in: app)
        awaitScreen(row, named: "The Memory screen's import row at the largest size", timeout: 5)
        let memoryShot = XCTAttachment(screenshot: app.screenshot())
        memoryShot.name = "nz-memory-ax5"
        memoryShot.lifetime = .keepAlways
        add(memoryShot)
        audit(app, screen: "Memory, largest text", deferring: formDeferrals)
        row.tap()

        let paste = element("assistantImport.paste", in: app)
        reveal(paste, in: app)
        awaitScreen(paste, named: "The paste box at the largest size", timeout: 30)
        let importShot = XCTAttachment(screenshot: app.screenshot())
        importShot.name = "nz-import-ax5"
        importShot.lifetime = .keepAlways
        add(importShot)
        audit(app, screen: "Bring memory, largest text", deferring: formDeferrals + [.singleLineTextEntry])
    }
}
