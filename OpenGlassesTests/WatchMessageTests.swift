import XCTest
@testable import OpenGlasses

/// What is awaited, looked for in the email and notifications a Shortcut hands over (Plan JO): what
/// counts as it, how often it is told, and that none of the words are kept.
@MainActor
final class WatchMessageTests: XCTestCase {
    private func at(_ day: Int, _ hour: Int) -> Date { WatchMatcherTests.at(day, hour) }
    private var zone: TimeZone { WatchMatcherTests.calendar.timeZone }

    private func email(_ line: String, now: Date) -> [WatchMessage] {
        WatchMessage.emails(in: line, now: now, timeZone: zone)
    }

    private func waiting(_ words: String) -> Watcher { Watcher(kind: .expectation, words: words, createdAt: at(1, 9)) }

    private func look(_ watcher: Watcher, _ text: String, _ now: Date) -> (watcher: Watcher, finding: WatchFinding, shown: String)? {
        WatchMatcher.look(for: watcher, in: email(text, now: now), from: .email, now: now, calendar: WatchMatcherTests.calendar)
    }

    // MARK: Reading what is handed over

    func testAnEmailLineIsTakenApart() throws {
        let mail = email("2026-03-02 08:15 | from City Council | Your letter | We have | sent it", now: at(2, 9))
        XCTAssertEqual(mail, [WatchMessage(head: "City Council Your letter", rest: "We have sent it",
                                           shown: "City Council: Your letter", date: at(2, 8).addingTimeInterval(900))])
    }

    func testALineInAnotherShapeIsLookedInWholeAndACodeIsNot() {
        XCTAssertEqual(email("From: Sam\n\n  Re: the quote ", now: at(2, 9)).map(\.shown), ["From: Sam", "Re: the quote"])
        XCTAssertTrue(email("2026-03-02 08:15 | from Council | Your code is 493021 | ", now: at(2, 9)).isEmpty)
    }

    /// A phone set to another calendar or to other digits: the mail is still looked in, undated.
    func testADateThatCannotBeRightIsLeftOut() {
        for date in ["2569-03-02 08:15", "1404-12-11 08:15", "٢٠٢٦-٠٣-٠٢ ٠٨:١٥", ""] {
            let mail = email("\(date) | from Council | Letter | ", now: at(2, 9))
            XCTAssertEqual(mail.count, 1, date)
            XCTAssertEqual(mail.first?.shown, "Council: Letter", date)
        }
        XCTAssertNil(email("2569-03-02 08:15 | from Council | Letter | ", now: at(2, 9)).first?.date)
        XCTAssertNil(email("1404-12-11 08:15 | from Council | Letter | ", now: at(2, 9)).first?.date)
    }

    func testAvenkinsOwnNotificationIsNotLookedIn() {
        XCTAssertNil(WatchMessage.notification("Avenkin. Waiting on: council letter", app: "avenkin ", ours: "Avenkin"))
        XCTAssertNotNil(WatchMessage.notification("Mail. Council letter", app: "Mail", ours: "Avenkin"))
        XCTAssertNotNil(WatchMessage.notification("Council letter", app: nil, ours: "Avenkin"))
    }

    // MARK: What counts

    func testWhoItIsFromCountsForMoreThanWhatIsFurtherIn() {
        let watcher = waiting("a letter from the council")
        XCTAssertEqual(look(watcher, "2026-03-02 08:15 | from City Council | Your parking | Hello", at(2, 9))?.finding.isCertain, false)
        XCTAssertNil(look(watcher, "2026-03-02 08:15 | from Sam | Lunch | I saw the council today", at(2, 9)), "one word of two, further in")
        let whole = look(watcher, "2026-03-02 08:15 | from City Council | Hello | Your letter is attached", at(2, 9))
        XCTAssertEqual(whole?.finding.isCertain, true)
        XCTAssertEqual(whole?.shown, "City Council: Hello")
    }

    func testANotificationNeedsMoreThanHalf() throws {
        func found(_ words: String, _ line: String) throws -> Bool? {
            let message = try XCTUnwrap(WatchMessage.notification(line, app: "Chat", ours: "Avenkin"))
            return WatchMatcher.look(for: waiting(words), in: [message], from: .notification, now: at(2, 9),
                                     calendar: WatchMatcherTests.calendar)?.finding.isCertain
        }
        XCTAssertNil(try found("council letter", "Chat. The council is hopeless"))
        XCTAssertEqual(try found("council letter", "Chat. Letter from the council came"), true)
        XCTAssertEqual(try found("blue sofa delivery", "Chat. Your sofa delivery is tomorrow"), false)
    }

    func testOnlySomethingAwaitedIsLookedFor() {
        let line = "2026-03-02 08:15 | from Council | Council letter | "
        XCTAssertNil(look(Watcher(kind: .topic, words: "council letter", createdAt: at(1, 9)), line, at(2, 9)))
        var paused = waiting("council letter")
        paused.isPaused = true
        XCTAssertNil(look(paused, line, at(2, 9)))
    }

    // MARK: How often

    func testMailFromBeforeTheWaitBeganIsNotIt() {
        XCTAssertNil(look(waiting("council letter"), "2026-03-01 08:15 | from Council | Council letter | ", at(1, 10)))
        XCTAssertNotNil(look(waiting("council letter"), "2026-03-01 09:30 | from Council | Council letter | ", at(1, 10)))
    }

    func testTheSameEmailInTheNextCheckIsNotToldAgain() throws {
        let line = "2026-03-02 08:15 | from Council | Council letter | "
        let first = try XCTUnwrap(look(waiting("council letter"), line, at(2, 9)))
        XCTAssertNil(look(first.watcher, line, at(3, 8)))
        XCTAssertNotNil(look(first.watcher, "2026-03-02 15:00 | from Council | Council letter two | ", at(3, 8)))
    }

    /// The notification first, then the same email in the morning's check.
    func testAnEmailWhoseNotificationWasToldIsNotToldAgain() throws {
        let message = try XCTUnwrap(WatchMessage.notification("Mail. Council letter", app: "Mail", ours: "Avenkin"))
        let first = try XCTUnwrap(WatchMatcher.look(for: waiting("council letter"), in: [message], from: .notification,
                                                    now: at(2, 14), calendar: WatchMatcherTests.calendar))
        XCTAssertNil(look(first.watcher, "2026-03-02 13:59 | from Council | Council letter | ", at(3, 8)))
    }

    func testOneADayUnlessTheRealOneFollowsAMightBe() throws {
        let maybe = try XCTUnwrap(look(waiting("council letter"), "2026-03-02 08:15 | from Council | Parking | ", at(2, 9)))
        XCTAssertFalse(maybe.finding.isCertain)
        XCTAssertNil(look(maybe.watcher, "2026-03-02 10:00 | from Council | Rates | ", at(2, 11)), "a second might be")
        let real = try XCTUnwrap(look(maybe.watcher, "2026-03-02 10:00 | from Council | Your letter | ", at(2, 11)))
        XCTAssertTrue(real.finding.isCertain)
        XCTAssertNil(look(real.watcher, "2026-03-02 12:00 | from Council | Another letter | ", at(2, 13)))
    }

    /// A "might be" from a notification says nothing about the mail that came before it.
    func testAMightBeDoesNotHideMailNotYetLookedIn() throws {
        let message = try XCTUnwrap(WatchMessage.notification("Chat. Sofa delivery?", app: "Chat", ours: "Avenkin"))
        let maybe = try XCTUnwrap(WatchMatcher.look(for: waiting("blue sofa delivery"), in: [message], from: .notification,
                                                    now: at(2, 14), calendar: WatchMatcherTests.calendar))
        XCTAssertNotNil(look(maybe.watcher, "2026-03-02 13:00 | from Shop | Blue sofa delivery | ", at(3, 8)))
    }

    func testSeveralAreOneFindingTheBest() throws {
        let found = try XCTUnwrap(look(waiting("council letter"), """
            2026-03-02 08:15 | from Council | Parking |\u{20}
            2026-03-02 08:20 | from Council | Your letter |\u{20}
            2026-03-02 08:30 | from Sam | Lunch |\u{20}
            """, at(2, 9)))
        XCTAssertEqual(found.shown, "Council: Your letter")
        XCTAssertEqual(found.finding.others, 1)
    }

    // MARK: What is told, and what is kept

    private let mail = "2026-03-02 08:15 | from Council | Zebra letter | Quagga enclosed"

    func testTheWordsAreInTheNotificationAndNowhereElse() async throws {
        let world = WatchWorld()
        await world.openTheApp()
        world.store.replace(with: [waiting("council letter")])
        world.runner.look(inEmails: mail)
        XCTAssertEqual(world.posted.map(\.content.title), ["Waiting on: council letter"])
        XCTAssertEqual(world.posted.map(\.content.body), ["In an email: Council: Zebra letter"])
        XCTAssertNotNil(world.posted.first?.content.sound)
        XCTAssertTrue(world.said.isEmpty, "never said: the words of a message don't go to a voice service")
        XCTAssertEqual(world.recorded, [false])

        let kept = try String(contentsOf: world.folder.appendingPathComponent("watchers.json"), encoding: .utf8).lowercased()
        for word in ["zebra", "quagga"] { XCTAssertFalse(kept.contains(word), word) }
        let watcher = try XCTUnwrap(world.store.watchers.first)
        XCTAssertTrue(watcher.seen.isEmpty, "nor anything made from them")
        XCTAssertEqual(watcher.findings.map(\.text), [""])
        XCTAssertEqual(world.filed.map(\.text), [""])
        let finding = try XCTUnwrap(watcher.findings.first)
        XCTAssertEqual(WatchPhraser.line(finding, of: watcher, now: world.now, calendar: WatchMatcherTests.calendar),
                       "You're waiting on council letter. It looks like it came in an email.")
        XCTAssertEqual(WatchPhraser.body(finding, now: world.now, calendar: WatchMatcherTests.calendar), "In an email")

        var tool = WatchTool()
        tool.runner = world.runner
        let why = try await tool.execute(args: ["action": "why"])
        XCTAssertTrue(why.contains("Found in an email, whose words aren't kept."), why)
    }

    func testQuietHoursMakeItSilentAndTheToolSwitchStopsIt() {
        let world = WatchWorld()
        world.store.replace(with: [waiting("council letter")])
        world.conditions.enabled = false
        world.runner.look(inEmails: mail)
        XCTAssertTrue(world.posted.isEmpty)
        world.conditions.enabled = true
        world.isQuiet = true
        world.runner.look(inEmails: mail)
        XCTAssertEqual(world.posted.count, 1)
        XCTAssertNil(world.posted.first?.content.sound)
    }

    /// Found with the app not running, it is put in the digest when the app is next up.
    func testFoundWithNobodyThereItIsFiledLater() async {
        let world = WatchWorld()
        world.store.replace(with: [waiting("council letter")])
        world.runner.look(inEmails: mail)
        XCTAssertTrue(world.filed.isEmpty)
        await world.openTheApp()
        XCTAssertEqual(world.filed.map(\.source), [.email])
    }

    // MARK: Where it is called from

    /// The look needs no model, so it comes before the review, which can fail for want of one.
    func testTheEmailActionLooksBeforeItReviews() throws {
        let source = try XCTUnwrap(SourceTree.appSource("App/Intents/ReviewEmailIntent.swift")).text
        let look = try XCTUnwrap(source.range(of: "WatchRunner.shared.look(inEmails: emails)"))
        let review = try XCTUnwrap(source.range(of: "AutomationReviewRun.run(EmailReview.review"))
        XCTAssertLessThan(look.lowerBound, review.lowerBound)
    }

    /// After the app's switch and the check for a code, and before anything that keeps it from being said.
    func testANotificationIsLookedInWhetherOrNotItIsSaid() throws {
        let source = try XCTUnwrap(SourceTree.appSource("App/Intents/ReadNotificationRun.swift")).text
        let places = try ["guard apps.isOn(name)", "NotificationReadout.spoken(text: text, app: name)",
                          "WatchRunner.shared.look(in: [message], from: .notification)", "refusal(sayingAnother: isSaying)"]
            .map { try XCTUnwrap(source.range(of: $0), $0).lowerBound }
        XCTAssertEqual(places, places.sorted())
    }
}
