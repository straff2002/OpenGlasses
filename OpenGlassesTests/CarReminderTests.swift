import XCTest
@testable import OpenGlasses

/// Plan PC: reminders for getting in and out of the car. Every reminder here is invented.
@MainActor
final class CarReminderTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var suite = ""
    private var defaults: UserDefaults!
    private var service: CarReminderService!
    private var said: [String] = []
    private var notified: [String] = []
    private var clock = Date()

    override func setUp() {
        super.setUp()
        suite = "CarReminderTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        clock = start
        said = []
        notified = []
        service = CarReminderService(defaults: defaults)
        service.speak = { [weak self] in self?.said.append($0) }
        service.notify = { [weak self] in self?.notified.append($0.message) }
        service.now = { [weak self] in self?.clock ?? Date() }
        service.settle = {}
        service.maySpeak = { true }
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func run(_ args: [String: Any]) async throws -> String {
        try await CarReminderTool(service: service).execute(args: args)
    }

    // MARK: - The book

    func testAOnceOnlyReminderIsSaidOnceForItsOwnDirection() {
        var book = CarReminderBook()
        XCTAssertEqual(book.add(message: "Take the parcel in", event: .gettingOut, repeats: false), .added)
        XCTAssertTrue(book.due(for: .gettingIn, at: start).isEmpty)
        XCTAssertEqual(book.due(for: .gettingOut, at: start).map(\.message), ["Take the parcel in"])
        XCTAssertTrue(book.due(for: .gettingOut, at: start).isEmpty, "two reports of one drive")
        XCTAssertTrue(book.reminders.isEmpty)
    }

    func testARepeatingReminderKeepsItsGap() {
        var book = CarReminderBook()
        _ = book.add(message: "Bring the sunglasses", event: .gettingOut, repeats: true)
        XCTAssertEqual(book.due(for: .gettingOut, at: start).count, 1)
        XCTAssertTrue(book.due(for: .gettingOut, at: start.addingTimeInterval(60)).isEmpty, "it dropped and came back")
        XCTAssertEqual(book.due(for: .gettingOut, at: start.addingTimeInterval(CarReminderBook.minimumGap)).count, 1)
        XCTAssertEqual(book.due(for: .gettingOut, at: start.addingTimeInterval(-86_400)).count, 1, "the clock went back")
    }

    func testANewReminderIsNotHeldByAnOldOnesGap() {
        var book = CarReminderBook()
        _ = book.add(message: "Bring the sunglasses", event: .gettingOut, repeats: true)
        _ = book.due(for: .gettingOut, at: start)
        _ = book.add(message: "Post the letter", event: .gettingOut, repeats: false)
        XCTAssertEqual(book.due(for: .gettingOut, at: start.addingTimeInterval(120)).map(\.message), ["Post the letter"])
    }

    func testTheSameReminderIsKeptOnceAndTheListHasALimit() {
        var book = CarReminderBook()
        XCTAssertEqual(book.add(message: "Milk", event: .gettingIn, repeats: false), .added)
        XCTAssertEqual(book.add(message: "milk", event: .gettingIn, repeats: false), .alreadyThere)
        XCTAssertEqual(book.add(message: "Milk", event: .gettingOut, repeats: false), .added)
        for number in 2..<CarReminderBook.mostKept {
            XCTAssertEqual(book.add(message: "Item \(number)", event: .gettingIn, repeats: false), .added)
        }
        XCTAssertEqual(book.add(message: "One more", event: .gettingIn, repeats: false), .full)
    }

    // MARK: - The service

    func testADueReminderIsSpokenAndNotifiedAndKeptAcrossALaunch() async throws {
        _ = try await run(["message": "Take the parcel in", "when": "getting_out"])
        let relaunched = CarReminderService(defaults: defaults)
        XCTAssertEqual(relaunched.book.reminders.map(\.message), ["Take the parcel in"])
        await service.report(.gettingIn)
        XCTAssertTrue(said.isEmpty)
        await service.report(.gettingOut)
        XCTAssertEqual(said, ["Take the parcel in"])
        XCTAssertEqual(notified, ["Take the parcel in"])
        await service.report(.gettingOut)
        XCTAssertEqual(said.count, 1)
    }

    /// Said one after another, each would cut off the one before.
    func testSeveralDueTogetherAreSaidInOneLine() async throws {
        var shown: [String] = []
        service.show = { shown.append($0) }
        for message in ["Take the parcel in", "Is the boot shut?", "Lock up"] {
            _ = try await run(["message": message, "when": "getting_out"])
        }
        await service.report(.gettingOut)
        XCTAssertEqual(said, ["Take the parcel in. Is the boot shut? Lock up."])
        XCTAssertEqual(shown, said)
        XCTAssertEqual(notified, ["Take the parcel in", "Is the boot shut?", "Lock up"])
    }

    func testAConnectionThatComesStraightBackIsNotGettingOut() async throws {
        _ = try await run(["message": "Take the parcel in", "when": "getting_out"])
        service.settle = { [weak self] in await self?.service.report(.gettingIn) }
        let due = await service.report(.gettingOut)
        XCTAssertTrue(due.isEmpty)
        XCTAssertTrue(said.isEmpty)
        XCTAssertEqual(service.book.reminders.count, 1, "still waiting for the end of the drive")
    }

    /// Kept off the phone's speaker, a reminder still has its notification and the lens.
    func testAReminderThatMayNotBeSpokenIsStillShownAndNotified() async throws {
        var shown: [String] = []
        service.show = { shown.append($0) }
        service.maySpeak = { false }
        _ = try await run(["message": "Take the parcel in", "when": "getting_out"])
        await service.report(.gettingOut)
        XCTAssertTrue(said.isEmpty)
        XCTAssertEqual(notified, ["Take the parcel in"])
        XCTAssertEqual(shown, ["Take the parcel in"])
    }

    // MARK: - The tool

    func testANewReminderSaysHowToSetTheCarUpUntilItHasBeenHeard() async throws {
        let first = try await run(["message": "Take the parcel in", "when": "getting_out"])
        XCTAssertTrue(first.hasPrefix("Set for the next time you get out of the car: Take the parcel in."), first)
        XCTAssertTrue(first.contains("Tell Avenkin About the Car"), first)
        XCTAssertTrue(first.contains("Getting Out"), first)
        await service.report(.gettingOut)
        let second = try await run(["message": "Lock up", "when": "getting_out", "repeats": true])
        XCTAssertEqual(second, "Set for every time you get out of the car: Lock up.")
        let other = try await run(["message": "Check the tyres", "when": "getting_in"])
        XCTAssertTrue(other.contains("Getting In"), "only getting out has been heard")
    }

    func testTheToolAsksForWhatIsMissingAndRemovesByWords() async throws {
        let noWords = try await run(["when": "getting_out"])
        XCTAssertEqual(noWords, "What should the reminder say?")
        let noMoment = try await run(["message": "Milk"])
        XCTAssertTrue(noMoment.contains("get in the car, or when they get out"), noMoment)
        _ = try await run(["message": "Take the parcel in", "when": "getting_out"])
        let list = try await run(["action": "list"])
        XCTAssertEqual(list, "When you get out of the car: Take the parcel in")
        let wrong = try await run(["action": "delete", "message": "umbrella"])
        XCTAssertTrue(wrong.hasPrefix("No car reminder has those words"), wrong)
        let gone = try await run(["action": "delete", "message": "parcel"])
        XCTAssertEqual(gone, "Removed: Take the parcel in.")
        let none = try await run(["action": "clear"])
        XCTAssertEqual(none, "No car reminders are set.")
    }

    func testTheShortcutsActionNamesBothMoments() {
        XCTAssertEqual(CarMoment.gettingIn.event, .gettingIn)
        XCTAssertEqual(CarMoment.gettingOut.event, .gettingOut)
    }
}
