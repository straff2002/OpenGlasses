import XCTest
@testable import OpenGlasses

@MainActor
final class AgentActivityLogTests: XCTestCase {

    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var file: Data?
    private var locked = false
    private let claude = UUID(), desk = UUID()

    private func log() -> AgentActivityLog {
        AgentActivityLog(backing: .init(read: { [self] in if locked { throw CocoaError(.fileReadNoPermission) }; return file },
                                        write: { [self] in file = $0 }), clock: { [self] in now })
    }

    private func entry(_ text: String, on address: UUID? = nil, at date: Date? = nil) -> AgentActivityEntry {
        AgentActivityEntry(at: date ?? now, addressID: address ?? claude, addressName: "Claude", tool: "tell_wearer",
                           grant: .always, decision: .allowed, input: text, result: .said)
    }

    func testRoundTrip() {
        let first = log()
        first.append(entry("one"))
        first.append(entry("two"))
        XCTAssertEqual(log().entries, first.entries)
        XCTAssertEqual(log().entries.map(\.input), ["one", "two"])
        first.deleteAll()
        XCTAssertNil(file)
        XCTAssertTrue(log().entries.isEmpty)
    }

    func testTheCapIsPerAddressAndOldEntriesGo() {
        let log = log()
        log.append(entry("desk", on: desk))
        for n in 0..<(AgentActivityRules.maxEntriesPerAddress + 5) { log.append(entry("\(n)")) }
        XCTAssertEqual(log.entries.filter { $0.addressID == claude }.count, 100)
        XCTAssertEqual(log.entries.filter { $0.addressID == claude }.first?.input, "5")
        XCTAssertEqual(log.entries.filter { $0.addressID == desk }.count, 1, "a busy agent cannot push out another's")
        now += AgentActivityRules.horizon
        XCTAssertTrue(self.log().entries.isEmpty)
    }

    func testForget() {
        let log = log()
        log.append(entry("Lunch with Sample Person"))
        log.append(entry("The build passed"))
        XCTAssertEqual(log.forget(matching: "sample person"), 1)
        XCTAssertEqual(log.forget(matching: "  "), 0)
        XCTAssertEqual(self.log().entries.map(\.input), ["The build passed"])
    }

    func testAFileThatCannotBeOpenedIsMergedLater() {
        log().append(entry("before"))
        locked = true
        let second = log()
        second.append(entry("while locked"))
        XCTAssertEqual(second.entries.map(\.input), ["while locked"])
        locked = false
        second.append(entry("after"))
        XCTAssertEqual(second.entries.map(\.input), ["before", "while locked", "after"])
        XCTAssertEqual(log().entries.count, 3)
    }

    func testDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Pacific/Auckland"))
        // 2027-01-15 21:00 in Auckland.
        let days = AgentActivityRules.days([entry("last week", at: now - 7 * 86_400), entry("yesterday", at: now - 86_400),
                                            entry("this morning", at: now - 12 * 3600), entry("now")], calendar: calendar, now: now)
        XCTAssertEqual(days.map(\.name), [.today, .yesterday, .date])
        XCTAssertEqual(days.first?.entries.map(\.input), ["now", "this morning"])
        XCTAssertTrue(AgentActivityRules.days([], calendar: calendar, now: now).isEmpty)
    }

    func testStoredWords() {
        XCTAssertEqual(AgentActivityEntry.Decision.allCases.map(\.rawValue),
                       ["allowed", "asked_and_allowed", "refused", "expired", "unreadable", "dropped_over_limit"])
        XCTAssertEqual(AgentActivityEntry.Result.allCases.map(\.rawValue), ["said", "listed", "note_added", "reminder_set", "failed", "cut_short", "picture_sent"])
    }
}
