import XCTest
@testable import OpenGlasses

/// What a check decides (Plan JO): which headlines and entries count, what is new, when to look
/// again and how it may be told.
final class WatchMatcherTests: XCTestCase {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        return calendar
    }()

    static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { Self.at(day, hour, minute) }

    // MARK: News

    private func headline(_ title: String, _ published: Date) -> WatchHeadline {
        WatchHeadline(title: title, publisher: "The Post", published: published)
    }

    private func check(_ watcher: Watcher, _ headlines: [WatchHeadline], _ now: Date) -> (watcher: Watcher, finding: WatchFinding?) {
        WatchMatcher.check(watcher, headlines: headlines, now: now, calendar: Self.calendar)
    }

    /// A topic whose first check has been made, with nothing found.
    private func topic(_ words: String) -> Watcher {
        check(Watcher(kind: .topic, words: words, createdAt: at(1, 9)), [], at(1, 9)).watcher
    }

    func testTheFirstCheckTellsNothingAndMarksWhereToStart() {
        let made = Watcher(kind: .topic, words: "ferry", createdAt: at(1, 9))
        let first = check(made, [headline("Ferry cancelled", at(1, 10)), headline("Ferry delayed", at(1, 11))], at(1, 12))
        XCTAssertNil(first.finding)
        XCTAssertNil(check(first.watcher, [headline("Ferry delayed", at(1, 11))], at(2, 9)).finding)
        XCTAssertEqual(check(first.watcher, [headline("Ferry back", at(1, 13))], at(2, 9)).finding?.text, "Ferry back")
    }

    func testEveryWordHasToBeThereWhateverItsCaseAndAccents() {
        func matches(_ words: String, _ title: String) -> Bool { check(topic(words), [headline(title, at(1, 10))], at(1, 12)).finding != nil }
        XCTAssertTrue(matches("fat freddy's drop", "Fat Freddy’s Drop announce a summer tour"))
        XCTAssertTrue(matches("Beyonce Zürich", "Beyoncé kommt nach ZURICH"))
        XCTAssertFalse(matches("ferry strike", "Ferry sailings resume"))
        XCTAssertFalse(matches("art", "Party leaders meet"), "part of a word is not the word")
        XCTAssertTrue(matches("地震", "北海道で地震がありました"))
        XCTAssertFalse(matches("...", "Anything"))
    }

    func testOnlyWhatCameOutSinceItWasSetAndSinceTheLastOneTold() {
        XCTAssertNil(check(topic("ferry"), [headline("Ferry old", at(1, 8))], at(1, 12)).finding)
        XCTAssertNil(check(topic("ferry"), [headline("Ferry later", at(1, 13))], at(1, 12)).finding, "dated in the future")
        let told = check(topic("ferry"), [headline("Ferry one", at(1, 10))], at(1, 12)).watcher
        XCTAssertNil(check(told, [headline("Ferry one", at(1, 10)), headline("Ferry earlier", at(1, 9, 30))], at(2, 12)).finding)
    }

    func testATopicTellsOneThingADayTheNewestWithACount() {
        let three = [headline("Ferry one", at(1, 10)), headline("Ferry three", at(1, 11, 30)), headline("Ferry two", at(1, 11))]
        let first = check(topic("ferry"), three, at(1, 12))
        XCTAssertEqual(first.finding?.text, "Ferry three")
        XCTAssertEqual(first.finding?.others, 2)
        let later = three + [headline("Ferry four", at(1, 15)), headline("Ferry five", at(1, 16))]
        let sameDay = check(first.watcher, later, at(1, 17))
        XCTAssertNil(sameDay.finding)
        let nextDay = check(sameDay.watcher, later, at(2, 8))
        XCTAssertEqual(nextDay.finding?.text, "Ferry five")
        XCTAssertEqual(nextDay.finding?.others, 1)
    }

    // MARK: Something awaited

    private func waiting(_ words: String, with entries: [WatchSource: [WatchEntry]] = [.calendar: [], .reminders: []]) -> Watcher {
        WatchMatcher.check(Watcher(kind: .expectation, words: words, createdAt: at(1, 9)), entries: entries, now: at(1, 9)).watcher
    }

    func testWhatIsAlreadyThereIsNotIt() {
        let old = WatchEntry(title: "Council letter")
        let watcher = waiting("a letter from the council", with: [.calendar: [old], .reminders: []])
        XCTAssertNil(WatchMatcher.check(watcher, entries: [.calendar: [old]], now: at(2, 9)).finding)
        // The same entry in Reminders is a new one.
        XCTAssertEqual(WatchMatcher.check(watcher, entries: [.calendar: [old], .reminders: [old]], now: at(2, 9)).finding?.source, .reminders)
    }

    func testAMatchIsToldOnceAndSaysMightBeUnlessEveryWordIsThere() {
        let watcher = waiting("a letter from the council")
        let whole = WatchMatcher.check(watcher, entries: [.reminders: [WatchEntry(title: "Reply to COUNCIL letter")]], now: at(2, 9))
        XCTAssertEqual(whole.finding?.isCertain, true)
        XCTAssertNil(WatchMatcher.check(whole.watcher, entries: [.reminders: [WatchEntry(title: "Reply to COUNCIL letter")]], now: at(3, 9)).finding)
        let part = WatchMatcher.check(watcher, entries: [.calendar: [WatchEntry(title: "Council visit")]], now: at(2, 9))
        XCTAssertEqual(part.finding?.isCertain, false)
        XCTAssertNil(WatchMatcher.check(watcher, entries: [.calendar: [WatchEntry(title: "From the dentist")]], now: at(2, 9)).finding,
                     "the small words are not what is awaited")
        XCTAssertNil(WatchMatcher.check(waiting("blue sofa delivery"), entries: [.calendar: [WatchEntry(title: "Sofa cleaning")]], now: at(2, 9)).finding,
                     "one word of three")
    }

    func testSeveralAtOnceAreOneFindingTheBest() {
        let found = WatchMatcher.check(waiting("council letter"), entries: [
            .calendar: [WatchEntry(title: "Council meeting"), WatchEntry(title: "Meeting", place: "Council offices")],
            .reminders: [WatchEntry(title: "Council letter")],
        ], now: at(2, 9))
        XCTAssertEqual(found.finding?.text, "Council letter")
        XCTAssertEqual(found.finding?.others, 2)
        XCTAssertEqual(found.watcher.findings.count, 1)
    }

    /// Two that match equally well: the calendar gives them in order of time.
    func testOfTwoAsGoodTheSoonestIsTold() {
        let found = WatchMatcher.check(waiting("council letter"), entries: [
            .calendar: [WatchEntry(title: "Council letter due", date: at(3, 9)), WatchEntry(title: "Council letter reply", date: at(8, 9))],
        ], now: at(2, 9))
        XCTAssertEqual(found.finding?.text, "Council letter due")
        XCTAssertEqual(found.finding?.others, 1)
    }

    /// Reminders refused at first and allowed later: what was in it all along is not news.
    func testASourceReadForTheFirstTimeLaterOnlyStartsThen() {
        let watcher = waiting("council letter", with: [.calendar: []])
        let first = WatchMatcher.check(watcher, entries: [.calendar: [], .reminders: [WatchEntry(title: "Council letter")]], now: at(2, 9))
        XCTAssertNil(first.finding)
        let second = WatchMatcher.check(first.watcher, entries: [.reminders: [WatchEntry(title: "Open council letter")]], now: at(3, 9))
        XCTAssertNotNil(second.finding)
    }

    func testItAsksOnceAfterThirtyDays() throws {
        let watcher = waiting("council letter")
        XCTAssertNil(WatchMatcher.stillWaiting(watcher, now: watcher.createdAt.addingTimeInterval(29 * 86_400)))
        let day = watcher.createdAt.addingTimeInterval(30 * 86_400)
        let asked = try XCTUnwrap(WatchMatcher.stillWaiting(watcher, now: day))
        XCTAssertTrue(asked.finding.isStillWaiting)
        XCTAssertNil(WatchMatcher.stillWaiting(asked.watcher, now: day.addingTimeInterval(86_400)))
        XCTAssertNil(WatchMatcher.stillWaiting(topic("ferry"), now: day))
    }

    // MARK: When

    private func checked(_ kind: Watcher.Kind, next: Date?) -> Watcher {
        var watcher = Watcher(kind: kind, words: "ferry", createdAt: at(1, 9))
        watcher.nextCheck = next
        return watcher
    }

    func testDueAndNotDue() {
        let now = at(2, 9)
        func due(_ watcher: Watcher, _ conditions: WatchPlanner.Conditions = .init()) -> Bool {
            !WatchPlanner.due([watcher], now: now, conditions: conditions).isEmpty
        }
        XCTAssertTrue(due(checked(.topic, next: nil)))
        XCTAssertTrue(due(checked(.topic, next: now)))
        XCTAssertFalse(due(checked(.topic, next: at(2, 10))))
        XCTAssertTrue(due(checked(.topic, next: at(9, 9))), "the clock was set back")
        XCTAssertFalse(due(checked(.topic, next: nil), .init(enabled: false)))
        XCTAssertFalse(due(checked(.expectation, next: nil), .init(reservePower: true)))
        XCTAssertFalse(due(checked(.topic, next: nil), .init(medical: true)))
        XCTAssertTrue(due(checked(.expectation, next: nil), .init(medical: true)))
        XCTAssertFalse(due(checked(.topic, next: nil), .init(online: false)))
        XCTAssertTrue(due(checked(.expectation, next: nil), .init(online: false)))
        var paused = checked(.topic, next: nil)
        paused.isPaused = true
        XCTAssertFalse(due(paused))
    }

    func testTheNextWakeIsTheSoonestCheckAndNoneWhenNothingRuns() {
        let now = at(2, 9)
        XCTAssertNil(WatchPlanner.nextDue([], now: now, conditions: .init()))
        XCTAssertNil(WatchPlanner.nextDue([checked(.topic, next: nil)], now: now, conditions: .init(medical: true)))
        XCTAssertEqual(WatchPlanner.nextDue([checked(.topic, next: at(2, 12)), checked(.expectation, next: at(2, 10))],
                                            now: now, conditions: .init()), at(2, 10))
        XCTAssertEqual(WatchPlanner.nextDue([checked(.topic, next: at(2, 8))], now: now, conditions: .init()), now)
    }

    func testATopicThatHasToldTodayWaitsForTomorrow() {
        var told = topic("ferry")
        XCTAssertEqual(WatchPlanner.nextCheck(after: told, now: at(1, 12), calendar: Self.calendar, conditions: .init()), at(1, 16))
        XCTAssertEqual(WatchPlanner.nextCheck(after: told, now: at(1, 12), calendar: Self.calendar, conditions: .init(conservePower: true)), at(1, 20))
        told = check(told, [headline("Ferry one", at(1, 10))], at(1, 12)).watcher
        XCTAssertEqual(WatchPlanner.nextCheck(after: told, now: at(1, 12), calendar: Self.calendar, conditions: .init()), at(2, 0))
    }

    // MARK: How it is told

    func testSaidOnlyWhenItCanBeHeardAndIsAllowed() {
        func decide(heard: Bool = true, quiet: Bool = false, engaged: Bool = false, said: [Date] = [], now: Date) -> WatchPlanner.Delivery {
            var watcher = checked(.topic, next: nil)
            for date in said {
                var finding = WatchFinding(id: UUID(), at: date, source: .news, text: "Ferry")
                finding.wasHeard = true
                watcher.add(finding)
            }
            return WatchPlanner.delivery(canBeHeard: heard, quiet: quiet, engaged: engaged, watchers: [watcher], now: now,
                                         calendar: Self.calendar)
        }
        XCTAssertEqual(decide(now: at(2, 15)), .say)
        XCTAssertEqual(decide(heard: false, now: at(2, 15)), .notify(sound: true))
        XCTAssertEqual(decide(engaged: true, now: at(2, 15)), .notify(sound: true))
        XCTAssertEqual(decide(quiet: true, now: at(2, 15)), .notify(sound: false))
        XCTAssertEqual(decide(said: [at(2, 14, 30)], now: at(2, 15)), .notify(sound: true), "an hour apart")
        XCTAssertEqual(decide(said: [at(2, 9), at(2, 11)], now: at(2, 15)), .say)
        XCTAssertEqual(decide(said: [at(2, 9), at(2, 11), at(2, 13)], now: at(2, 15)), .notify(sound: true), "three a day")
        XCTAssertEqual(decide(said: [at(1, 9), at(1, 11), at(1, 13)], now: at(2, 15)), .say)
    }

    // MARK: The words

    func testALineNamesTheWatcherAndWhereItWasFound() throws {
        let english = Locale(identifier: "en_NZ")
        let news = try XCTUnwrap(check(topic("ferry"), [headline("Ferry one", at(1, 10)), headline("Ferry two", at(1, 11))], at(1, 12)).finding)
        XCTAssertEqual(WatchPhraser.line(news, of: topic("ferry"), now: at(1, 12), calendar: Self.calendar, locale: english),
                       "News about ferry, from The Post: “Ferry two” And 1 more.")
        let watcher = waiting("a letter from the council")
        let maybe = try XCTUnwrap(WatchMatcher.check(watcher, entries: [.calendar: [
            WatchEntry(title: "Council visit", date: at(5, 15), hasTime: true)]], now: at(2, 9)).finding)
        let line = WatchPhraser.line(maybe, of: watcher, now: at(2, 9), calendar: Self.calendar, locale: english)
        XCTAssertTrue(line.hasPrefix("You're waiting on a letter from the council. This might be it, in your calendar: “Council visit, "), line)
        XCTAssertTrue(line.contains("Thu") && line.contains("5 Mar") && line.contains("3:00"), line)
    }

    // MARK: The feed

    func testTheFeedIsReadIntoHeadlines() {
        let feed = """
        <?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>"ferry" - News</title>
        <item><title>Ferry &amp; port reopen - The Post</title><pubDate>Thu, 05 Mar 2026 07:00:00 GMT</pubDate>
        <description>&lt;a&gt;Other&lt;/a&gt;</description><source url="https://example.com">The Post</source></item>
        <item><title><![CDATA[Ferry <b> late]]></title><pubDate>Thu, 05 Mar 2026 08:00:00 GMT</pubDate></item>
        <item><title>No date</title></item>
        <item><title>Cut o
        """
        let headlines = NewsFeedParser.headlines(in: Data(feed.utf8))
        XCTAssertEqual(headlines.map(\.title), ["Ferry & port reopen", "Ferry <b> late"])
        XCTAssertEqual(headlines.map(\.publisher), ["The Post", nil])
        XCTAssertEqual(headlines[1].published.timeIntervalSince(headlines[0].published), 3_600)
        XCTAssertTrue(NewsFeedParser.headlines(in: Data("not a feed".utf8)).isEmpty)
    }

    func testTheSearchAsksForThePhonesOwnLanguageAndCountry() throws {
        func query(_ topic: String, _ locale: String) throws -> [String: String] {
            let url = try XCTUnwrap(NewsWatchSource.address(topic: topic, locale: Locale(identifier: locale)))
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        }
        XCTAssertEqual(try query("rock & roll", "en_NZ"), ["q": "rock & roll when:7d", "hl": "en-NZ", "gl": "NZ", "ceid": "NZ:en"])
        XCTAssertEqual(try query("x", "zh-Hant_TW")["ceid"], "TW:zh-Hant")
        XCTAssertTrue(try XCTUnwrap(NewsWatchSource.address(topic: "C++", locale: Locale(identifier: "en_NZ"))).absoluteString.contains("C%2B%2B"))
    }
}
