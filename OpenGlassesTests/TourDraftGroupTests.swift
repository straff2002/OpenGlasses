import XCTest
@testable import OpenGlasses

/// Plan NZ, "Fewer, whole suggestions" — one tour from several conversations about one trip: stops
/// from the one with the best plan and never from two, every other conversation kept whole with its
/// own date, and the model never offered. Every conversation is invented.
@MainActor
final class TourDraftGroupTests: XCTestCase {

    private let calendar = AssistantImportFixtures.surveyCalendar

    private func date(_ iso: String) -> Date { ExportConversationReader.isoDate(iso) ?? .distantPast }

    private func chat(_ id: Int, _ title: String, on day: String, replies: [String]) -> ExportConversation {
        let start = date("\(day)T09:00:00Z")
        let turns = replies.enumerated().flatMap { index, reply -> [ExportConversation.Turn] in
            let time = start + Double(index) * 60
            return [.init(role: .wearer, text: "My own question \(index).", time: time, wasCut: false),
                    .init(role: .assistant, text: reply, time: time + 30, wasCut: false)]
        }
        return ExportConversation(id: id, title: title, created: start, updated: nil, turns: turns)
    }

    private var list: ExportConversation {
        chat(0, "Quillhaven food", on: "2026-01-10",
             replies: ["1. The mill\n2. The bakery\n3. The pier\n4. The weir", "Book the pier early."])
    }
    private var shortPlan: ExportConversation {
        chat(1, "Quillhaven weekend", on: "2026-02-10", replies: ["Day 1: Lowmere\nDay 2: Brackwyn"])
    }
    private var plan: ExportConversation {
        chat(2, "Quillhaven trip plan", on: "2026-03-10",
             replies: ["Here it is.\n\nDay 1: Morrowdeep\nDay 2: Okerridge\nDay 3: Vellastra", "Pack light."])
    }
    private var chatter: ExportConversation {
        chat(3, "Quillhaven weather", on: "2026-04-10", replies: ["Mild.", "Windy in June."])
    }

    private func draft(_ conversations: [ExportConversation], to place: String = "Quillhaven") throws -> TourDraft {
        try XCTUnwrap(TourDraftFlow.draft(conversations, tripTo: place, source: .chatGPT, calendar: calendar))
    }

    /// For a trip the list is no plan: after the two day plans, it ranks with the conversation
    /// that has none, and the newer of those comes first.
    func testForATripOnlyDayPlansRank() {
        XCTAssertEqual(TourDraftBuilder.bestPlanFirst([list, shortPlan, plan, chatter], calendar: calendar, byDay: true)
            .map(\.id), [2, 1, 3, 0])
    }

    func testTheBestPlanComesFirst() {
        let expected = [2, 1, 0, 3]
        XCTAssertEqual(TourDraftBuilder.bestPlanFirst([list, shortPlan, plan, chatter], calendar: calendar).map(\.id), expected,
                       "three days, two days, then the longer list that is no day plan, then no structure")
        XCTAssertEqual(TourDraftBuilder.bestPlanFirst([chatter, plan, shortPlan, list], calendar: calendar).map(\.id), expected)
        let again = chat(9, "Quillhaven trip plan", on: "2026-05-10", replies: ["Day 1: Lowmere\nDay 2: Brackwyn\nDay 3: Fenmarrow"])
        XCTAssertEqual(TourDraftBuilder.bestPlanFirst([plan, again], calendar: calendar).map(\.id), [9, 2],
                       "as many stops: the newer")
    }

    func testOneTourFromOnePlanAndTheOthersWhole() throws {
        let made = try draft([list, shortPlan, plan, chatter])
        XCTAssertEqual(made.kind, .tour)
        XCTAssertEqual(made.name, "Quillhaven", "named after the place")
        XCTAssertEqual(made.stops.map(\.title), ["Day 1: Morrowdeep", "Day 2: Okerridge", "Day 3: Vellastra"],
                       "stops of one conversation only")
        XCTAssertEqual(made.plannedOn, date("2026-03-10T09:00:30Z"), "when that plan was written")
        XCTAssertEqual(made.documents, [
            .init(name: TourDraftBuilder.notesName, text: "Here it is.\n\nPack light."),
            .init(name: "Quillhaven food", text: "1. The mill\n2. The bakery\n3. The pier\n4. The weir\n\nBook the pier early.",
                  writtenOn: date("2026-01-10T09:01:30Z")),
            .init(name: "Quillhaven weekend", text: "Day 1: Lowmere\nDay 2: Brackwyn", writtenOn: date("2026-02-10T09:00:30Z")),
            .init(name: "Quillhaven weather", text: "Mild.\n\nWindy in June.", writtenOn: date("2026-04-10T09:01:30Z")),
        ], "the plan's own notes, then each other conversation, oldest first")
        XCTAssertFalse(made.mayAskModel, "the model is asked about one conversation only")
        XCTAssertEqual(made.conversationIDs, [2, 1, 3, 0], "ranked by the trip's rule: the list is no plan")
    }

    func testNoReplyIsLostAndNoWearersWordIsKept() throws {
        let conversations = [list, shortPlan, plan, chatter]
        let made = try draft(conversations)
        let everything = (made.stops.map(\.text) + made.documents.map(\.text)).joined(separator: "\n")
        for line in conversations.flatMap(\.turns).filter({ $0.role == .assistant }).flatMap({ $0.text.split(separator: "\n") }) {
            XCTAssertTrue(everything.contains(line), "lost: \(line)")
        }
        XCTAssertFalse(everything.contains("My own question"))
    }

    func testWithoutAPlanItIsAProjectWithADocumentEach() throws {
        let other = chat(4, "Quillhaven ferry", on: "2026-01-02", replies: ["Twice a day."])
        let made = try draft([chatter, other])
        XCTAssertEqual(made.kind, .project)
        XCTAssertEqual(made.method, .plain)
        XCTAssertEqual(made.name, "Quillhaven")
        XCTAssertEqual(made.documents.map(\.name), ["Quillhaven ferry", "Quillhaven weather"])
        XCTAssertEqual(made.documents.map(\.text), ["Twice a day.", "Mild.\n\nWindy in June."])
        XCTAssertFalse(made.mayAskModel)
    }

    /// The newest conversation is set out in sections and another by night: the nights are the
    /// stops, and the sections are kept whole beside them.
    func testTheStopsComeFromTheNightsAndNotTheSections() throws {
        let sections = chat(5, "Quillhaven evenings", on: "2026-05-10",
                            replies: ["# Getting around\nTrams.\n# Where to eat\nThe mill.\n# Questions for you\nHow long?"])
        let nights = chat(6, "Quillhaven dinners", on: "2026-04-10",
                          replies: ["## Night by night\n### Night 1 – The mill\nGrill.\n### Night 2 – The pier\nFish.\n## Distances\nShort."])
        let made = try draft([sections, nights])
        XCTAssertEqual(made.kind, .tour)
        XCTAssertEqual(made.stops.map(\.title), ["Night 1 – The mill", "Night 2 – The pier"])
        XCTAssertTrue(made.documents.contains { $0.name == "Quillhaven evenings" && $0.text.contains("# Questions for you") })
        XCTAssertEqual(made.conversationIDs, [6, 5])
    }

    /// Neither conversation plans days (one in sections, one by week): no stops, each kept whole.
    func testATripWithoutADayPlanIsAProjectOfItsConversations() throws {
        let sections = chat(5, "Quillhaven allowances", on: "2026-05-10",
                            replies: ["### What the rules say\nA daily rate.\n### Suggested next steps\nKeep receipts."])
        let weeks = chat(7, "Quillhaven manners", on: "2026-04-10",
                         replies: ["### Week 1 — Greetings\nBow.\n### Week 2 — Meetings\nListen."])
        let made = try draft([sections, weeks])
        XCTAssertEqual(made.kind, .project)
        XCTAssertEqual(made.stops, [])
        XCTAssertEqual(made.documents.map(\.name), ["Quillhaven manners", "Quillhaven allowances"])
        XCTAssertFalse(made.mayAskModel)
    }

    func testEachDocumentIsLabelledWithItsOwnDate() throws {
        let bundle = TourDraftMaker.bundle(try draft([list, plan]), modelId: "m", calendar: calendar,
                                           locale: Locale(identifier: "en_US"))
        XCTAssertEqual(bundle.persona.tour?.stops.count, 3)
        XCTAssertEqual(bundle.documents.map { $0.text.components(separatedBy: "\n").first }, [
            "From a ChatGPT conversation, March 2026.", "From a ChatGPT conversation, March 2026.",
            "From a ChatGPT conversation, March 2026.", "From a ChatGPT conversation, March 2026.",
            "From a ChatGPT conversation, January 2026.",
        ], "three stops and the notes from the plan, and the other conversation as written then")
        XCTAssertFalse(bundle.persona.tour?.stops.contains { $0.documentIds.contains(bundle.documents[4].id ?? "") } ?? true)
    }

    func testOneConversationIsDraftedAsBefore() throws {
        let alone = try draft([plan])
        XCTAssertEqual(alone.name, "Quillhaven trip plan")
        XCTAssertEqual(alone.documents.count, 1)
    }

    func testTheWordsSayWhereTheStopsCameFrom() throws {
        let one = try draft([plan])
        let several = try draft([plan, list])
        XCTAssertNotEqual(TourDraftWording.methodLine(one), TourDraftWording.methodLine(several))
        XCTAssertTrue(TourDraftWording.methodLine(several).contains("fullest plan"))
        XCTAssertTrue(TourDraftWording.alsoKept(several).contains("other conversations"))
        XCTAssertFalse(TourDraftWording.alsoKept(one).contains("other conversations"))
    }

    /// The survey's first conversation and the draft's are one rule.
    func testTheSurveysGroupOpensOnTheSamePlan() throws {
        let travel = "Take the flight to Quillhaven; a hotel in Quillhaven, or the hotel near Lowmere and from Brackwyn.\n"
        let conversations = [
            chat(0, "Quillhaven food", on: "2026-01-10", replies: [travel + "1. The mill\n2. The bakery\n3. The pier"]),
            chat(1, "Quillhaven trip plan", on: "2026-02-10", replies: [travel + "Day 1: Morrowdeep\nDay 2: Okerridge"]),
        ]
        let survey = ExportSurvey.make(conversations: conversations, now: AssistantImportFixtures.surveyNow, calendar: calendar)
        let trip = try XCTUnwrap(survey.trips.first)
        XCTAssertEqual(trip.conversationIDs, [1, 0])
        let place = try XCTUnwrap(trip.destination)
        let made = try draft(trip.conversationIDs.map { conversations[$0] }, to: place)
        XCTAssertEqual(made.conversationIDs, trip.conversationIDs)
        XCTAssertEqual(made.stops.map(\.title), ["Day 1: Morrowdeep", "Day 2: Okerridge"])
    }
}
