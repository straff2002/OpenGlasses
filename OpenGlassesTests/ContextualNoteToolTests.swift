import CoreLocation
import XCTest
@testable import OpenGlasses

/// Contextual notes: search by any word, a delete that takes one note after asking, and seven days
/// to bring it back. Every note, name and place here is invented.
@MainActor
final class ContextualNoteToolTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var store: ContextualNoteStore!
    private var asked: [String] = []
    /// A whole second, so seven days added and taken away again is exactly seven days.
    private let now = Date(timeIntervalSinceReferenceDate: Date().timeIntervalSinceReferenceDate.rounded(.down))

    override func setUp() {
        super.setUp()
        suiteName = "ContextualNoteToolTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        store = ContextualNoteStore(defaults: defaults)
        asked = []
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    @discardableResult
    private func keep(_ content: String, tags: [String] = [], at place: String? = nil,
                      hoursAgo: Double = 1) -> ContextualNote {
        let note = ContextualNote(id: UUID().uuidString, content: content, tags: tags,
                                  latitude: nil, longitude: nil, locationName: place,
                                  createdAt: now.addingTimeInterval(-hoursAgo * 3600))
        store.save(note)
        return note
    }

    private func run(_ args: [String: Any], answer: ConfirmationOutcome? = .approved) async throws -> String {
        var tool = ContextualNoteTool(locationService: LocationService())
        tool.store = store
        if let answer {
            tool.confirm = { [weak self] summary in
                self?.asked.append(summary)
                return answer
            }
        }
        return try await tool.execute(args: args)
    }

    private func found(_ query: String) -> [String] { store.search(query).map(\.content) }

    // MARK: - Search

    func testSearchFindsAnyWordBestMatchFirst() {
        keep("Ferry leaves from the north pier", hoursAgo: 1)
        keep("The bakery by the pier has rye bread", hoursAgo: 5)
        keep("Dentist moved upstairs", hoursAgo: 2)
        XCTAssertEqual(found("what was that bakery near the pier"),
                       ["The bakery by the pier has rye bread", "Ferry leaves from the north pier"])
    }

    func testEqualMatchesComeNewestFirst() {
        keep("Old ramen place", hoursAgo: 50)
        keep("New ramen place", hoursAgo: 1)
        XCTAssertEqual(found("ramen"), ["New ramen place", "Old ramen place"])
    }

    func testSearchReadsTagsPlacesAccentsAndEndings() {
        keep("Good flat whites", tags: ["coffee"], at: "Fernhill")
        XCTAssertEqual(found("coffee").count, 1)
        XCTAssertEqual(found("anything in fernhill").count, 1)
        XCTAssertEqual(found("white").count, 1, "the note says whites")
        keep("Café with the blue door")
        XCTAssertEqual(found("cafe"), ["Café with the blue door"])
    }

    func testFillerWordsAloneFindNothing() {
        keep("Dentist moved upstairs")
        XCTAssertTrue(found("what about the").isEmpty)
        XCTAssertTrue(found("  ").isEmpty)
    }

    /// What the old search found inside a word is still found.
    func testPartOfAWordIsFoundWhenNoWholeWordMatches() {
        keep("Try the Supermarket roof parking")
        XCTAssertEqual(found("market").count, 1)
    }

    func testWordsWrittenWithoutSpacesAreFound() {
        keep("駅前のラーメン屋は火曜休み")
        XCTAssertEqual(found("ラーメン").count, 1)
        XCTAssertTrue(found("病院").isEmpty)
    }

    func testTheBestResultsAreReadInFull() async throws {
        let long = "The bakery opens at six and " + String(repeating: "x", count: 100) + " ends here"
        keep(long)
        let reply = try await run(["action": "search", "query": "bakery"])
        XCTAssertTrue(reply.contains("ends here"), reply)
    }

    // MARK: - Delete

    func testDeleteAsksInTheNotesOwnWordsAndTakesOnlyThatNote() async throws {
        keep("Good flat whites", at: "Fernhill")
        keep("Dentist moved upstairs", at: "Fernhill")
        let reply = try await run(["action": "delete", "query": "my note about flat whites"])
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(asked[0].contains("Good flat whites") && asked[0].contains("Fernhill"), asked[0])
        XCTAssertTrue(reply.hasPrefix("Deleted"), reply)
        XCTAssertEqual(store.all().map(\.content), ["Dentist moved upstairs"])
    }

    /// The fault this replaces: one place name used to delete every note saved there.
    func testAPlaceWithSeveralNotesDeletesNothingAndListsThem() async throws {
        let first = keep("Good flat whites", at: "Fernhill")
        keep("Dentist moved upstairs", at: "Fernhill")
        let reply = try await run(["action": "delete", "query": "Fernhill"])
        XCTAssertTrue(asked.isEmpty)
        XCTAssertEqual(store.all().count, 2)
        XCTAssertTrue(reply.contains("nothing was deleted") && reply.contains("Dentist"), reply)

        let ref = ContextualNoteTool.ref(first)
        XCTAssertTrue(reply.contains("[ref \(ref)]"), reply)
        _ = try await run(["action": "delete", "query": "Fernhill", "ref": ref])
        XCTAssertEqual(asked.count, 1, "a ref still asks")
        XCTAssertEqual(store.all().map(\.content), ["Dentist moved upstairs"])
    }

    func testARefThatFitsNothingDeletesNothing() async throws {
        keep("Good flat whites")
        _ = try await run(["action": "delete", "query": "flat whites", "ref": "nope"])
        XCTAssertTrue(asked.isEmpty)
        XCTAssertEqual(store.all().count, 1)
    }

    func testOneSharedWordOfTwoIsNotEnoughToDelete() async throws {
        keep("Bakery has rye bread")
        _ = try await run(["action": "delete", "query": "bakery parking"])
        XCTAssertTrue(asked.isEmpty)
        XCTAssertEqual(store.all().count, 1)
        XCTAssertEqual(found("bakery parking").count, 1, "a search is looser")
    }

    func testAnythingButAYesKeepsTheNote() async throws {
        keep("Good flat whites")
        for answer in [ConfirmationOutcome.declined, .busy, nil] {
            let reply = try await run(["action": "delete", "query": "flat whites"], answer: answer)
            XCTAssertFalse(reply.hasPrefix("Deleted"), reply)
            XCTAssertEqual(store.all().count, 1)
            XCTAssertTrue(store.recentlyDeleted().isEmpty)
        }
    }

    // MARK: - Undo

    func testUndoBringsBackTheLastNoteDeleted() async throws {
        keep("Good flat whites", tags: ["coffee"], at: "Fernhill")
        let last = keep("Dentist moved upstairs")
        _ = try await run(["action": "delete", "query": "flat whites"])
        _ = try await run(["action": "delete", "query": "dentist"])
        let reply = try await run(["action": "undo"])
        XCTAssertTrue(reply.contains("Dentist moved upstairs"), reply)
        XCTAssertEqual(store.all().map(\.id), [last.id])

        _ = try await run(["action": "undo"])
        XCTAssertEqual(Set(store.all().map(\.locationName)), ["Fernhill", nil], "place and all")
        let nothing = try await run(["action": "undo"])
        XCTAssertTrue(nothing.hasPrefix("No note was deleted"), nothing)
        XCTAssertEqual(store.all().count, 2)
    }

    func testUndoCanNameTheNote() async throws {
        keep("Good flat whites")
        keep("Dentist moved upstairs")
        _ = try await run(["action": "delete", "query": "flat whites"])
        _ = try await run(["action": "delete", "query": "dentist"])
        _ = try await run(["action": "undo", "query": "ferry"])
        XCTAssertTrue(store.all().isEmpty, "words that fit no deleted note bring nothing back")
        _ = try await run(["action": "undo", "query": "the flat whites one"])
        XCTAssertEqual(store.all().map(\.content), ["Good flat whites"])
    }

    func testANoteCanBeBroughtBackForSevenDaysAndNoLonger() {
        let note = keep("Good flat whites")
        XCTAssertTrue(store.delete(id: note.id, now: now))
        let edge = now.addingTimeInterval(ContextualNoteStore.undoWindow)
        XCTAssertEqual(store.recentlyDeleted(now: edge).count, 1)
        XCTAssertTrue(store.recentlyDeleted(now: edge.addingTimeInterval(1)).isEmpty)
        XCTAssertFalse(store.restore(id: note.id, now: edge.addingTimeInterval(1)))
        XCTAssertTrue(store.restore(id: note.id, now: edge))
    }

    // MARK: - Gone for good

    /// The sweep removes the note itself, not only its place in the list.
    func testTheRetentionSweepRemovesADeletedNoteAfterSevenDays() throws {
        let note = keep("Good flat whites")
        XCTAssertTrue(store.delete(id: note.id, now: now))
        var sources = RetentionScheduler.Sources()
        sources.contextualNotes = store
        let target = try XCTUnwrap(RetentionScheduler.targets(sources: sources)
            .first { $0.id == .deletedPlaceNotes })
        XCTAssertEqual(target.policyOverride?.trigger, .maxAge(ContextualNoteStore.undoWindow))
        XCTAssertEqual(try target.purge(now), 0, "deleted exactly at the cutoff is inside the period")
        XCTAssertEqual(try target.purge(now.addingTimeInterval(1)), 1)
        XCTAssertTrue(store.recentlyDeleted(now: now).isEmpty)
    }

    func testErasingAPersonAlsoTakesDeletedNotes() {
        let note = keep("Met Rowan Testcase at the depot")
        keep("Rowan Testcase likes rye bread")
        keep("Dentist moved upstairs")
        XCTAssertTrue(store.delete(id: note.id))
        XCTAssertEqual(store.deleteMatching("rowan testcase"), 2)
        XCTAssertTrue(store.recentlyDeleted().isEmpty)
        XCTAssertEqual(store.all().map(\.content), ["Dentist moved upstairs"])
    }
}
