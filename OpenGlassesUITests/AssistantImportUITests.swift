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

    // MARK: - Plan NZ P2: what's in an export

    /// The survey's titles, as `UITestAssistantImport.export(now:)` plants them.
    private enum Planted {
        static let upcomingTrip = "Quillhaven coast ride"
        static let oldTrip = "Vellastra rail week"
        static let revisitedProject = "Workshop layout"
        static let sharedProject = "Tubeless setup"
    }

    /// The import screen, with "Choose an export file" pressed: the invented export is read in
    /// place of Files, and "What's in your export" opens on it.
    private func openSurvey(_ app: XCUIApplication) {
        let row = element("memory.import", in: app)
        if !row.waitForExistence(timeout: 30) {
            // Twice on 18 December 2026 the first launch after a fresh install came up as the
            // app's own screens (the home screen, no consent sheet), as if started without its
            // arguments; the next launch in the same run was the Memory screen. One restart,
            // with the same arguments, before believing it.
            app.terminate()
            app.launch()
            dismissConsent(app)
            _ = row.waitForExistence(timeout: 60)
        }
        reveal(row, in: app)
        awaitScreen(row, named: "The Memory screen's import row", timeout: 5)
        row.tap()
        let choose = app.buttons["assistantImport.chooseFile"]
        reveal(choose, in: app)
        awaitScreen(choose, named: "The export file button", timeout: 30)
        choose.tap()
        awaitScreen(element("exportSurvey.summary", in: app), named: "What's in your export", timeout: 30)
    }

    /// The survey's one wrapping button label, named. At the default size the audit predicted it
    /// "may be clipped at larger Dynamic Type sizes" (18 December 2026, with an icon beside it);
    /// `testWhatsInYourExportAtTheLargestTextSize` audits the same row at the largest size with no
    /// clipping deferral, where it is drawn in full. Any other text on the screen still fails.
    private var surveyPredictions: AuditDeferral {
        AuditDeferral(types: .textClipped,
            reason: "Default-size prediction on a wrapping button label; the largest-size audit of the same row draws it in full.",
            matches: { $0.element?.label.hasPrefix("Review what it knew about you") == true })
    }

    func testAnExportOpensWhatsInItAndItsLinesAboutYouOpenTheReview() {
        let app = launch([.configured, .assistantImport])
        dismissConsent(app)
        openSurvey(app)

        // The counts, then a row per planted suggestion, trips first.
        let summary = element("exportSurvey.summary", in: app)
        XCTAssertTrue(summary.label.contains("2 trips"), "The summary doesn't count the trips: \(summary.label)")
        XCTAssertTrue(summary.label.contains("other conversations"), "The summary doesn't count the rest: \(summary.label)")
        let trips = app.descendants(matching: .any).matching(identifier: "exportSurvey.trip")
        let projects = app.descendants(matching: .any).matching(identifier: "exportSurvey.project")
        let lastProject = projects.element(boundBy: 1)
        reveal(lastProject, in: app)
        XCTAssertEqual(trips.count, 2, "Not the two planted trips")
        XCTAssertEqual(projects.count, 2, "Not the two planted projects")
        XCTAssertTrue(trips.element(boundBy: 0).label.hasPrefix(Planted.upcomingTrip), trips.element(boundBy: 0).label)
        XCTAssertTrue(trips.element(boundBy: 0).label.contains("Coming up"), "The trip ahead isn't marked as coming up")
        XCTAssertTrue(trips.element(boundBy: 1).label.hasPrefix(Planted.oldTrip), trips.element(boundBy: 1).label)
        XCTAssertTrue(projects.element(boundBy: 0).label.hasPrefix(Planted.revisitedProject),
                      projects.element(boundBy: 0).label)
        XCTAssertTrue(projects.element(boundBy: 1).label.hasPrefix(Planted.sharedProject),
                      projects.element(boundBy: 1).label)
        audit(app, screen: "What's in your export", deferring: formDeferrals + [surveyPredictions])

        // The lines about the wearer open P1's review; Keep, then back to Memory, as for a paste.
        for _ in 0..<8 where !element("exportSurvey.aboutYou", in: app).isHittable { app.swipeDown() }
        let aboutYou = element("exportSurvey.aboutYou", in: app)
        awaitScreen(aboutYou, named: "The lines about you", timeout: 10)
        aboutYou.tap()
        let keep = app.buttons["assistantImport.keep"]
        awaitScreen(keep, named: "The review's Keep button", timeout: 20)
        XCTAssertTrue(element(containing: "Kettle Bay", in: app).exists, "The custom instructions aren't offered")
        keep.tap()
        let back = app.buttons["assistantImport.back"]
        awaitScreen(back, named: "The result's Back to Memory button", timeout: 20)
        back.tap()

        let remove = app.buttons["memory.import.remove"]
        reveal(remove, in: app)
        awaitScreen(remove, named: "The import's Remove button", timeout: 20)
        XCTAssertTrue(app.buttons["Show everything"].exists, "Memory isn't showing the import alone")
        XCTAssertFalse(element("exportSurvey.summary", in: app).exists, "The survey is still open over Memory")
    }

    /// "What's in your export" at the largest text size, audited with no clipping deferral: the
    /// summary, the lines about you and a trip.
    func testWhatsInYourExportAtTheLargestTextSize() {
        let app = launch([.configured, .assistantImport],
                         contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL")
        dismissConsent(app)
        openSurvey(app)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "nz-survey-ax5"
        shot.lifetime = .keepAlways
        add(shot)
        audit(app, screen: "What's in your export, largest text", deferring: formDeferrals)
        let aboutYou = element("exportSurvey.aboutYou", in: app)
        reveal(aboutYou, in: app)
        XCTAssertTrue(aboutYou.exists, "No lines-about-you row at the largest size")
        let aboutShot = XCTAttachment(screenshot: app.screenshot())
        aboutShot.name = "nz-survey-about-ax5"
        aboutShot.lifetime = .keepAlways
        add(aboutShot)
        audit(app, screen: "What's in your export, about you, largest text", deferring: formDeferrals)
        let trip = app.descendants(matching: .any).matching(identifier: "exportSurvey.trip").firstMatch
        reveal(trip, in: app)
        XCTAssertTrue(trip.exists, "No trip row at the largest size")
        let tripShot = XCTAttachment(screenshot: app.screenshot())
        tripShot.name = "nz-survey-trips-ax5"
        tripShot.lifetime = .keepAlways
        add(tripShot)
        audit(app, screen: "What's in your export, trips, largest text", deferring: formDeferrals)
    }
}
