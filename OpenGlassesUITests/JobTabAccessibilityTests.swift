import XCTest

/// The Job tab, audited in each of its three states — and, first, audited for not being there at
/// all (Plan FO P2).
///
/// The absence case is the one that matters most for everyone who is not a technician: a fifth tab
/// that appeared for consumers, or flashed in and out while an entitlement resolved, would be a
/// regression nobody using the app for its other features would ever think to report.
final class JobTabAccessibilityTests: AccessibilityAuditCase {

    /// Open the Job tab, waiting long enough for a cold first launch.
    ///
    /// `openTab` allows 60s, which is plenty once a run is warm. The first launch of a run
    /// installs a large Debug build and starts it cold, and on a loaded host the tab bar has been
    /// observed to take longer than that to settle — so this waits on the tab itself first, for
    /// the same reason `AccessibilityAuditCase.awaitScreen` is generous.
    private func openJobTab(in app: XCUIApplication,
                            file: StaticString = #filePath, line: UInt = #line) {
        let tab = app.tabBars.buttons["Jobs"]
        if !tab.waitForExistence(timeout: 90) {
            // Same infrastructure symptom `AccessibilityAuditCase.relaunchIfTheUINeverCameUp`
            // exists for, one screen further in: the first launch of a run installs a large Debug
            // build and starts it cold, and on a loaded host that launch occasionally produces a
            // process whose seeded state never lands. One clean restart, then believe it.
            app.terminate()
            app.launch()
            XCTAssertTrue(tab.waitForExistence(timeout: 120),
                          "The Job tab never appeared, even after a clean restart. Tab bar: "
                          + "\(app.tabBars.buttons.allElementsBoundByIndex.map(\.label))",
                          file: file, line: line)
        }
        tab.tap()
    }

    /// A screenshot as an attachment, and — when `OG_SHOT_DIR` names a directory — a PNG there.
    private func save(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        let environment = ProcessInfo.processInfo.environment
        guard let directory = environment["OG_SHOT_DIR"] ?? environment["TEST_RUNNER_OG_SHOT_DIR"],
              !directory.isEmpty else { return }
        let url = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent("\(name).png")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: url)
    }

    /// The open job's page, pushed from the list (Plan HC). The open job's row leads the list.
    private func openTheOpenJob(_ label: String = "Job 1005", in app: XCUIApplication,
                                file: StaticString = #filePath, line: UInt = #line) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label + ",")).firstMatch
        awaitScreen(row, named: "The open job's row", file: file, line: line)
        row.tap()
    }

    /// The audit's own deferrals, plus the two that apply to any `Form`-shaped screen in this app.
    private var formDeferrals: [AuditDeferral] {
        [.systemFormChrome, .secondaryCopyContrast, .singleLineTextEntry]
    }

    // MARK: - Not there for everybody else

    /// Without Field Assist the bar is the four tabs that shipped, in the order they shipped in.
    func testWithoutFieldAssistThereIsNoJobTab() {
        let app = launch([.configured])
        let settings = app.tabBars.buttons["Settings"]
        awaitScreen(settings, named: "The tab bar")

        XCTAssertFalse(app.tabBars.buttons["Jobs"].exists,
                       "a Job tab appeared for a device with no Field Assist entitlement")
        XCTAssertEqual(app.tabBars.buttons.count, 4,
                       "the tab bar grew for a device with no Field Assist entitlement")
    }

    // MARK: - The empty state

    func testJobTabWithNoJobOpen() {
        let app = launch([.configured, .fieldAssist])
        openJobTab(in: app)

        // No job open: the list, with Add new job (Plan HC). Whether it is *empty* depends on
        // what earlier runs left in the simulator's session store, which the launch flags do not
        // wipe — `JobListComposerTests` owns the empty state; this audits the screen.
        let add = app.buttons["Add new job"]
        awaitScreen(add, named: "The Jobs list with no job open")
        save(app, named: "hc-jobs-no-open-job")

        audit(app, screen: "Jobs list — no job open",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])

        // Add new job opens what the tab used to show with no job: the vault and Start job.
        add.tap()
        let start = app.buttons["Start job"]
        awaitScreen(start, named: "The new job page")
        XCTAssertTrue(app.staticTexts["Vault in use"].exists,
                      "the start page should say which vault a new job would run against")
        XCTAssertTrue(app.navigationBars["New job"].buttons["Jobs"].exists,
                      "the start page goes back to the list")
        save(app, named: "hc-new-job")

        audit(app, screen: "Job tab — no job open",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])
    }

    // MARK: - Past jobs

    func testJobTabPastJobsAndOnePastJobPage() {
        // The photos modifier is on so the past-job page's own Photos section — the selection as
        // it was sent, and "Share full-size photos" — is part of what this audit measures rather
        // than a screen nothing ever looks at.
        let app = launch([.configured, .seedFieldHistory, .seedFieldPhotos])
        openJobTab(in: app)

        let pastJob = app.buttons.containing(
            NSPredicate(format: "label CONTAINS %@", "Job 1004")).firstMatch
        reachThePastJobs(pastJob, in: app)

        audit(app, screen: "Jobs list — recent jobs",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])

        pastJob.tap()
        let record = app.staticTexts["Work record"]
        awaitScreen(record, named: "The past job page")

        audit(app, screen: "Job tab — one past job",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])

        // The page grew a Photos section between the record and the actions, so "Send report…" is
        // now below the fold and a `List` has not built it yet. Same assertion, reached the same
        // way the open job's controls already are.
        let send = app.buttons["Send report…"]
        scrollUntilVisible(send, in: app, named: "Send report…")
        XCTAssertTrue(app.buttons["Share full-size photos"].exists,
                      "a past job must offer its full-size pictures again")

        audit(app, screen: "Job tab — a past job's photos and actions",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])

        // The send sheet comes before any composer: who the report is for, and whether the
        // conversation goes with it. The audit's Dynamic Type sweep reflows the list and can leave
        // the button scrolled out of the built rows, so it is reached again before the tap.
        scrollUntilVisible(send, in: app, named: "Send report…")
        send.tap()
        let transcriptToggle = app.switches["Include transcript (internal)"]
        awaitScreen(transcriptToggle, named: "The send sheet")
        XCTAssertTrue(app.buttons["Continue"].exists)

        audit(app, screen: "Job tab — sending a past job's report", deferring: formDeferrals)

        app.buttons["Cancel"].tap()
        XCTAssertTrue(transcriptToggle.waitForNonExistence(timeout: 10),
                      "Cancel closes the sheet")
    }

    // MARK: - A job in progress

    func testJobTabWithAJobOpen() {
        let app = launch([.configured, .seedFieldJob])
        openJobTab(in: app)
        openTheOpenJob(in: app)

        // The number leads the screen, so it is what says the job is open. The controls are down
        // the page and a `List` does not build a row until it is near the viewport, so they are
        // asserted after scrolling rather than by existence alone.
        let number = app.staticTexts["Job 1005"]
        awaitScreen(number, named: "The open job")
        XCTAssertTrue(app.staticTexts["Time on the job"].exists)

        audit(app, screen: "Job tab — job in progress",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])

        let close = app.buttons["Close job"]
        scrollUntilVisible(close, in: app, named: "Close job")
        XCTAssertTrue(app.buttons["Open conversation"].exists)
        XCTAssertTrue(app.buttons["Read back the job"].exists)

        audit(app, screen: "Job tab — a job's controls",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])
    }

    // MARK: - The list (Plan HC)

    /// The open job first, then Add new job, the jobs scheduled and the finished one with what is
    /// still owed on it; a job's page pushed over it, and Back to the list.
    func testTheJobsListWithOpenScheduledAndFinishedJobs() {
        let app = launch([.configured, .seedFieldJob, .seedFieldDay])
        openJobTab(in: app)

        let open = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Job 1005,")).firstMatch
        awaitScreen(open, named: "The Jobs list")
        XCTAssertTrue(app.buttons["Add new job"].exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Job 1006,"))
            .firstMatch.exists, "a job scheduled today is on the list")
        save(app, named: "hc-jobs-list")
        audit(app, screen: "Jobs list — open, scheduled and finished",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])

        let finished = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Job 1004,")).firstMatch
        scrollUntilVisible(finished, in: app, named: "The finished job")
        XCTAssertTrue(finished.label.contains("Report not sent"),
                      "a recent job whose report never went says so: \(finished.label)")
        save(app, named: "hc-jobs-list-recent")

        finished.tap()
        awaitScreen(app.staticTexts["Work record"], named: "The finished job's page")
        save(app, named: "hc-past-job-from-list")
        app.navigationBars.buttons["Jobs"].firstMatch.tap()
        awaitScreen(app.navigationBars["Jobs"], named: "The list, after Back")
        // Back preserves the list's scroll position at the recent job. Add new job is above
        // it and may have been recycled by List, so reach it by scrolling toward the top.
        scrollUntilVisible(app.buttons["Add new job"], in: app,
                           named: "Add new job, after Back", towardTop: true)
        save(app, named: "hc-jobs-list-after-back")
    }

    /// With a job open, Add new job asks — and nothing is closed by asking (Plan HC).
    func testAddNewJobWithAJobOpenAsksFirst() {
        let app = launch([.configured, .seedFieldJob])
        openJobTab(in: app)

        let add = app.buttons["Add new job"]
        awaitScreen(add, named: "The Jobs list")
        add.tap()

        // "Open" while the seeded job runs, "Resume" only if it is paused.
        let resume = app.buttons.matching(NSPredicate(format: "label IN %@",
                                                      ["Open Job 1005", "Resume Job 1005"])).firstMatch
        awaitScreen(resume, named: "The open-job question")
        XCTAssertTrue(app.buttons["Finish Job 1005…"].exists)
        XCTAssertTrue(app.buttons["Schedule a job for later"].exists)
        save(app, named: "hc-add-with-open-job")

        resume.tap()
        awaitScreen(app.staticTexts["Time on the job"], named: "The open job, resumed")
        save(app, named: "hc-open-job-from-list")
        app.navigationBars.buttons["Jobs"].firstMatch.tap()

        // Still open: the question changed nothing.
        let open = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Job 1005,")).firstMatch
        awaitScreen(open, named: "The list, with the job still open")
        XCTAssertTrue(open.label.contains("In progress") || open.label.contains("Paused"), open.label)
    }

    /// Nothing on this screen may clip or become unreachable at the largest accessibility size —
    /// least of all the job number, which is the one thing the whole record is filed under.
    func testJobTabAtTheLargestAccessibilitySize() {
        let app = launch([.configured, .seedFieldJob], contentSizeCategory: Self.ax5)
        // Five tabs at AX5: the bar keeps every label, so the tab is still addressed by name.
        openJobTab(in: app)
        openTheOpenJob(in: app)

        // The page's own number row, not the navigation title that now carries it as well.
        let number = app.collectionViews.staticTexts["Job 1005"]
        awaitScreen(number, named: "The open job at AX5")
        awaitStableFrame(of: number, named: "The job number at AX5")

        audit(app, screen: "Job tab — job in progress at AX5",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])
    }

    // MARK: - The evidence review

    /// The photos section on an open job, and the review step that closing puts in front of the
    /// technician. Both carry pictures, which is exactly where a screen stops being readable by
    /// label alone — every thumbnail has to say what it is, whether it is going out, and whether
    /// its faces were blurred.
    func testTheJobPhotosSectionAndTheCloseReview() {
        let app = launch([.configured, .seedFieldJob, .seedFieldPhotos])
        openJobTab(in: app)
        openTheOpenJob(in: app)

        let number = app.staticTexts["Job 1005"]
        awaitScreen(number, named: "The open job with photos")

        let share = app.buttons["Share full-size photos"]
        scrollUntilVisible(share, in: app, named: "Share full-size photos")
        XCTAssertTrue(app.buttons["Add from the photo library"].exists,
                      "an open job must offer to add a picture from the phone")

        audit(app, screen: "Job tab — photos on the job",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])

        let close = app.buttons["Close job"]
        scrollUntilVisible(close, in: app, named: "Close job")
        close.tap()

        let review = app.navigationBars["Photos for the report"]
        awaitScreen(review, named: "The evidence review")

        audit(app, screen: "Job tab — evidence review at close",
              deferring: formDeferrals + [AuditDeferral.unattributedElementDetection])

        // The four things the step offers are under the grid, so a `List` has not built them yet.
        let skip = app.buttons["Skip photos and close the job"]
        scrollUntilVisible(skip, in: app, named: "Skip photos and close the job")
        XCTAssertTrue(app.buttons["Include all"].exists,
                      "the review must offer to take every picture in one tap")
        XCTAssertTrue(app.buttons["Close job and send these"].exists)

        audit(app, screen: "Job tab — evidence review actions",
              deferring: formDeferrals + [AuditDeferral.unattributedElementDetection])
    }

    /// A job that recorded a clip as well as photographs (Plan FO P2b).
    ///
    /// The clip is the case a label-only screen most easily gets wrong: what tells a sighted
    /// technician it is a video rather than a still is a badge and a play glyph, and both are
    /// pixels. So this walks the section and the review with one on the job, and asserts the
    /// spoken half exists — the tile announces itself as a clip, and the record row says how long
    /// it runs and that it travels as a file of its own.
    func testTheJobPhotosSectionAndReviewWithAClipOnTheJob() {
        let app = launch([.configured, .seedFieldJob, .seedFieldPhotos, .seedFieldClips])
        openJobTab(in: app)
        openTheOpenJob(in: app)

        let number = app.staticTexts["Job 1005"]
        awaitScreen(number, named: "The open job with a clip")

        // The share button says what it actually hands out once a clip is on the job. It is the
        // section's last row, below Record a clip and the photo rows, and a `List` builds only the
        // rows it has reached — so it is scrolled to itself.
        let shareAll = app.buttons["Share full-size photos and clips"]
        scrollUntilVisible(shareAll, in: app, named: "Share full-size photos and clips")
        XCTAssertTrue(shareAll.exists, "a job with a clip must not offer to share only its photographs")
        XCTAssertTrue(app.buttons["Record a clip"].exists, "the job's own recorder sits above the share button")
        XCTAssertFalse(app.buttons["Share full-size photos"].exists)

        audit(app, screen: "Job tab — photos and clips on the job",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])

        let close = app.buttons["Close job"]
        scrollUntilVisible(close, in: app, named: "Close job")
        close.tap()

        // The heading changes once the job carries something that is not a photograph — a title
        // promising only photos would be describing a different report.
        let review = app.navigationBars["Evidence for the report"]
        awaitScreen(review, named: "The evidence review with a clip")

        audit(app, screen: "Job tab — evidence review with a clip",
              deferring: formDeferrals + [AuditDeferral.unattributedElementDetection])

        let skip = app.buttons["Skip photos and close the job"]
        scrollUntilVisible(skip, in: app, named: "Skip photos and close the job")
        audit(app, screen: "Job tab — evidence review with a clip, actions",
              deferring: formDeferrals + [AuditDeferral.unattributedElementDetection])
    }

    /// The review at the largest accessibility size. A grid of thumbnails beside wrapping captions
    /// and two optional mark buttons is the shape most likely to clip, and the one a technician
    /// with low vision most needs to be able to read before a picture goes to a customer.
    func testTheCloseReviewAtTheLargestAccessibilitySize() {
        let app = launch([.configured, .seedFieldJob, .seedFieldPhotos], contentSizeCategory: Self.ax5)
        openJobTab(in: app)
        openTheOpenJob(in: app)

        let number = app.staticTexts["Job 1005"]
        awaitScreen(number, named: "The open job with photos at AX5")

        let close = app.buttons["Close job"]
        // At AX5 the wrapping job and evidence content spans more than eight normal swipes.
        // Still require a tappable control, open the review, and audit that review below.
        scrollUntilVisible(close, in: app, named: "Close job at AX5", swipes: 30)
        save(app, named: "ax5-close-control-reachable")
        close.tap()

        let review = app.navigationBars["Photos for the report"]
        awaitScreen(review, named: "The evidence review at AX5")
        let includeAll = app.buttons["Include all"]
        scrollUntilVisible(includeAll, in: app, named: "Include all at AX5")
        awaitStableFrame(of: includeAll, named: "Include all at AX5")

        audit(app, screen: "Job tab — evidence review at AX5", deferring: formDeferrals)
    }

    // MARK: - Customer sign-off

    /// The step the close flow now puts in front of the technician, and the customer-facing sheet
    /// behind its one button (Plan FO P2c).
    ///
    /// The hand-over sheet is the screen in this app most likely to be read by somebody who has
    /// never seen it before, standing up, holding a phone that is not theirs — so its labels,
    /// its touch targets and its one non-text indicator (the signature pad's border) are audited
    /// rather than assumed.
    func testTheSignOffStepAndTheHandOverSheet() {
        let app = launch([.configured, .seedFieldJob])
        openJobTab(in: app)
        openTheOpenJob(in: app)
        awaitScreen(app.staticTexts["Job 1005"], named: "The open job")

        let close = app.buttons["Close job"]
        scrollUntilVisible(close, in: app, named: "Close job")
        close.tap()
        confirmClose(app)

        let step = app.navigationBars["Customer sign-off"]
        awaitScreen(step, named: "The sign-off step")
        XCTAssertTrue(app.buttons["Hand to customer"].exists)
        XCTAssertTrue(app.buttons["Close without a signature"].exists,
                      "sign-off is optional, so skipping it has to be one tap")
        XCTAssertTrue(app.buttons["The customer declined to sign"].exists)

        audit(app, screen: "Job tab — customer sign-off step", deferring: formDeferrals)

        app.buttons["Hand to customer"].tap()
        let sheet = app.navigationBars["Please sign"]
        awaitScreen(sheet, named: "The hand-over sheet")
        XCTAssertTrue(signaturePad(in: app).waitForExistence(timeout: 20),
                      "the customer needs somewhere to sign that says what it is")
        XCTAssertTrue(app.textFields["Your name"].exists)

        audit(app, screen: "Job tab — the customer's hand-over sheet", deferring: formDeferrals)
    }

    /// The same sheet at the largest accessibility size. A summary, two fields and a signature pad
    /// in one scroll view is the shape most likely to clip, and this is the screen a customer is
    /// asked to agree to.
    func testTheHandOverSheetAtTheLargestAccessibilitySize() {
        let app = launch([.configured, .seedFieldJob], contentSizeCategory: Self.ax5)
        openJobTab(in: app)
        openTheOpenJob(in: app)
        awaitScreen(app.staticTexts["Job 1005"], named: "The open job at AX5")

        let close = app.buttons["Close job"]
        // At AX5 this job sits at about eight swipes, so a swipe that travels a little short on a
        // slow simulator left the button out of reach. The loop stops as soon as it is hittable.
        scrollUntilVisible(close, in: app, named: "Close job at AX5", swipes: 30)
        close.tap()
        confirmClose(app)

        awaitScreen(app.navigationBars["Customer sign-off"], named: "The sign-off step at AX5")
        let handOver = app.buttons["Hand to customer"]
        scrollUntilVisible(handOver, in: app, named: "Hand to customer at AX5")
        handOver.tap()

        awaitScreen(app.navigationBars["Please sign"], named: "The hand-over sheet at AX5")
        let pad = signaturePad(in: app)
        scrollUntilVisible(pad, in: app, named: "The signature pad at AX5")
        awaitStableFrame(of: pad, named: "The signature pad at AX5")

        audit(app, screen: "Job tab — the hand-over sheet at AX5", deferring: formDeferrals)
    }

    /// A finished job that was signed: the acceptance block, with the summary that was agreed to,
    /// the attribution line and the signature picture — which is pixels, so the line above it has
    /// to carry the whole fact in words.
    func testAPastJobsCustomerAcceptanceBlock() {
        let app = launch([.configured, .seedFieldHistory, .seedFieldSignOff])
        openJobTab(in: app)

        let row = app.buttons.containing(
            NSPredicate(format: "label CONTAINS %@", "Job 1004")).firstMatch
        reachThePastJobs(row, in: app)
        row.tap()

        let block = app.staticTexts["Customer acceptance"]
        awaitScreen(block, named: "The acceptance block")
        scrollUntilVisible(app.staticTexts["Signed on the technician's phone"], in: app,
                           named: "The acceptance line")

        audit(app, screen: "Job tab — a past job's customer acceptance",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])
    }

    // MARK: - The debrief and the reports waiting to send (Plan FO P3b)

    /// A finished job carrying a debrief, and the Job tab with three reports waiting for a thumb.
    ///
    /// Both are screens where the *words* carry the whole fact: an item marked "reported, not
    /// verified" is a claim about what a record does and does not establish, and a queued send is
    /// a report nobody has sent. Neither may depend on a colour or a glyph to say so.
    func testTheDebriefSectionAndTheReportsReadyToSendCard() {
        let app = launch([.configured, .seedFieldHistory, .seedFieldSends])
        openJobTab(in: app)

        // The card is first on the tab, because a report nobody sent is the thing a technician
        // must not find out about a week later.
        let card = app.staticTexts["3 reports ready to send"]
        awaitScreen(card, named: "The reports-ready card")
        XCTAssertTrue(app.buttons["Send all"].exists,
                      "more than one waiting report must be openable in one movement")
        XCTAssertTrue(app.buttons["Don't send this one"].exists,
                      "a queued report must be cancellable without sending it")

        audit(app, screen: "Job tab — reports ready to send",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])

        let row = app.buttons.containing(
            NSPredicate(format: "label CONTAINS %@", "Job 1004")).firstMatch
        scrollUntilVisible(row, in: app, named: "The past job row")
        row.tap()

        let block = app.staticTexts["Debrief"]
        awaitScreen(block, named: "The debrief section")
        scrollUntilVisible(app.buttons["What was said"], in: app, named: "What was said")
        XCTAssertTrue(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "reported, not verified")).firstMatch.exists,
                      "an item that reads as completed work must say so in words")
        XCTAssertTrue(app.buttons["Debrief this job"].exists)

        audit(app, screen: "Job tab — a past job's debrief",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])
    }

    /// The same two screens at the largest accessibility size. A queued send's row is three
    /// wrapping lines and two buttons, which is the shape most likely to clip.
    func testTheReportsReadyCardAtTheLargestAccessibilitySize() {
        let app = launch([.configured, .seedFieldHistory, .seedFieldSends],
                         contentSizeCategory: Self.ax5)
        openJobTab(in: app)

        let card = app.staticTexts["3 reports ready to send"]
        awaitScreen(card, named: "The reports-ready card at AX5")
        awaitStableFrame(of: card, named: "The reports-ready card at AX5")

        audit(app, screen: "Job tab — reports ready to send at AX5",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])
    }

    /// The signature pad, however the tree happens to expose a `PKCanvasView` wrapped in SwiftUI.
    // MARK: - The stock list (Plan IH P2, Plan MK P2)

    /// The stock list's row on the Jobs list, then the screen it opens. Below the jobs on a short
    /// phone, so the list is scrolled to it, as the past jobs are.
    private func openTheStockList(in app: XCUIApplication,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let row = app.buttons["van-stock-row"]
        reachThePastJobs(row, in: app, file: file, line: line)
        row.tap()
        // Undo is always in the screen's bar, whether the list is empty, full or unreadable.
        awaitScreen(app.navigationBars.buttons["Undo"], named: "The stock list", file: file, line: line)
    }

    /// The Van Stock screen IH P2 owed an audit entry since October, with the place's title on it.
    func testTheStockList() {
        let app = launch([.configured, .fieldAssist])
        openJobTab(in: app)
        openTheStockList(in: app)
        save(app, named: "mk-stock-list")

        audit(app, screen: "Stock list",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])
    }

    func testTheStockListAtTheLargestAccessibilitySize() {
        let app = launch([.configured, .fieldAssist], contentSizeCategory: Self.ax5)
        openJobTab(in: app)
        openTheStockList(in: app)
        save(app, named: "mk-stock-list-ax5")

        audit(app, screen: "Stock list at AX5",
              deferring: formDeferrals + [AuditDeferral.contentUnderTheTabBar(of: app)])
    }

    /// Name and place: the name, the kind of place and the book numbers are checked against.
    /// Reached through the bar's overflow menu, whose button the system names.
    func testTheNameAndPlaceSheet() throws {
        let app = launch([.configured, .fieldAssist])
        openJobTab(in: app)
        openTheStockList(in: app)

        let more = app.navigationBars.buttons["More"]
        try XCTSkipUnless(more.waitForExistence(timeout: 10),
                          "the navigation bar's overflow menu has no \"More\" button on this system")
        more.tap()
        let item = app.buttons["Name and place…"]
        awaitScreen(item, named: "The Name and place menu item")
        item.tap()

        awaitScreen(app.navigationBars["Name and place"], named: "The Name and place sheet")
        XCTAssertTrue(app.staticTexts["Check numbers against"].exists
                      || app.buttons["Check numbers against"].exists,
                      "the sheet names the book numbers are checked against")
        save(app, named: "mk-name-and-place")

        audit(app, screen: "Name and place", deferring: formDeferrals)
    }

    private func signaturePad(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "Signature pad")).firstMatch
    }

    /// Confirm the "Close this job?" dialog. The destructive button carries the same words as the
    /// row that raised it, so it is reached through the presented dialog rather than by label
    /// alone — and a `confirmationDialog` surfaces as a sheet on the phone and as an alert in some
    /// presentations, so both are tried.
    private func confirmClose(_ app: XCUIApplication, file: StaticString = #filePath,
                              line: UInt = #line) {
        let inSheet = app.sheets.buttons["Close job"]
        if inSheet.waitForExistence(timeout: 10) {
            inSheet.tap()
            return
        }
        let inAlert = app.alerts.buttons["Close job"]
        if inAlert.waitForExistence(timeout: 10) {
            inAlert.tap()
            return
        }
        XCTFail("the close confirmation never appeared", file: file, line: line)
    }

    private static let ax5 = "UICTContentSizeCategoryAccessibilityXXXL"

    /// Swipe the page up until `element` is in the tree, or fail saying it never arrived.
    ///
    /// A `List` builds its rows lazily, so a control below the fold is not merely off-screen — it
    /// does not exist yet. Existence alone would therefore assert nothing about a long screen at a
    /// large text size, which is the case this is here to cover.
    /// Bring a past job's row into reach on the Jobs list.
    ///
    /// Finished jobs sit under the open job, Add new job and the scheduled ones. On a short phone
    /// (CI's iPhone 16e) that can put the first row below the fold, and a `List` has not built a
    /// row it has not reached, so waiting for it alone never succeeds. Wait for the list itself,
    /// then scroll to the row.
    private func reachThePastJobs(_ row: XCUIElement, in app: XCUIApplication,
                                  file: StaticString = #filePath, line: UInt = #line) {
        awaitScreen(app.buttons["Add new job"], named: "The Jobs list",
                    file: file, line: line)
        scrollUntilVisible(row, in: app, named: "A past job row", file: file, line: line)
    }

    private func scrollUntilVisible(_ element: XCUIElement, in app: XCUIApplication,
                                    named name: String, swipes: Int = 8,
                                    towardTop: Bool = false,
                                    file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<swipes {
            if element.exists && element.isHittable { return }
            if towardTop { app.swipeDown() } else { app.swipeUp() }
        }
        XCTAssertTrue(element.exists && element.isHittable,
                      "\(name) never came into reach after \(swipes) swipes", file: file, line: line)
    }
}
