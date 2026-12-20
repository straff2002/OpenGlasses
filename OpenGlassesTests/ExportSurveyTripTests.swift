import XCTest
@testable import OpenGlasses

/// Plan NZ, "Fewer, whole suggestions" — which conversations are trips (the second gate), the place
/// a title names, several conversations about one trip as one suggestion, and language tasks that
/// are never projects. Every conversation and every place is invented.
final class ExportSurveyTripTests: XCTestCase {

    private typealias Survey = ExportSurvey

    private let now = AssistantImportFixtures.surveyNow
    private let calendar = AssistantImportFixtures.surveyCalendar

    private func date(_ iso: String) -> Date { ExportConversationReader.isoDate(iso) ?? now }

    private func chat(_ id: Int, _ title: String, on day: String = "2026-11-01", asks: String = "Help me plan.",
                      reply: String) -> ExportConversation {
        let start = date("\(day)T09:00:00Z")
        return ExportConversation(id: id, title: title, created: start, updated: nil, turns: [
            .init(role: .wearer, text: asks, time: start, wasCut: false),
            .init(role: .assistant, text: reply, time: start + 60, wasCut: false),
        ])
    }

    /// Passes the first gate on places: two stays, a way there, three names.
    private static let travelTalk = "Take the flight, then a hotel near Okerridge, a hotel near Thistlewick or one near Lowmere."
    /// Passes the first gate on two days.
    private static let dayPlan = "Take the flight and find a hotel; the hotel has parking.\nDay 1: rest\nDay 2: ride"

    private func survey(_ conversations: [ExportConversation]) -> ExportSurvey {
        Survey.make(conversations: conversations, now: now, calendar: calendar)
    }

    private func tripTitles(_ conversations: [ExportConversation]) -> [String] {
        survey(conversations).trips.map(\.title)
    }

    /// The destination a title names, from names counted in `text`.
    private func destination(_ title: String, in text: String) -> String? {
        var names = Survey.NameCounts()
        names.add(namesIn: text)
        return names.destination(of: title)?.name
    }

    // MARK: - The second gate

    func testAThingToBuyIsNoTripHoweverMuchItsRepliesTravel() {
        let router = chat(0, "Pocket router for travel", reply: Self.travelTalk)
        XCTAssertNotNil(Survey.tripReading(router, calendar: calendar), "it passes the first gate")
        let result = survey([router, chat(1, "Best watch with two time zones", reply: Self.travelTalk)])
        XCTAssertEqual(result.trips, [], "\"travel\" in a title names products, not trips")
        XCTAssertEqual(result.otherConversations, 2)
    }

    func testADayPlanIsATripWhateverItsTitle() {
        XCTAssertEqual(tripTitles([chat(0, "Untitled", reply: Self.dayPlan)]), ["Untitled"])
        XCTAssertEqual(tripTitles([chat(0, "", reply: Self.dayPlan)]), [""])
    }

    func testATripWordInTheTitleIsEnoughAsAWholeWord() {
        for title in ["Trip ideas", "Our honeymoon", "Family HOLIDAY", "Itinerary check", "A road trip north"] {
            XCTAssertEqual(tripTitles([chat(0, title, reply: Self.travelTalk)]), [title])
        }
        for title in ["Tripod for the shop", "Strip lights", "Travelling light", "Holidaymakers"] {
            XCTAssertEqual(tripTitles([chat(0, title, reply: Self.travelTalk)]), [], title)
        }
        XCTAssertEqual(tripTitles([chat(0, "Trip ideas", reply: "Bring a jacket.")]), [],
                       "the first gate still stands: a title alone is not enough")
    }

    func testATitleThatNamesTheDestinationIsEnough() {
        let reply = Self.travelTalk + " Eat in Quillhaven, sleep in Quillhaven and fly home from Quillhaven."
        XCTAssertEqual(tripTitles([chat(0, "Quillhaven with the bikes", reply: reply)]), ["Quillhaven with the bikes"])
        XCTAssertEqual(tripTitles([chat(0, "Somewhere with the bikes", reply: reply)]), [])
    }

    // MARK: - Destinations

    func testANameMustBeWrittenThreeTimes() {
        XCTAssertNil(destination("Quillhaven food", in: "in Quillhaven, to Quillhaven"))
        XCTAssertEqual(destination("Quillhaven food", in: "in Quillhaven, to Quillhaven, from Quillhaven"), "Quillhaven")
        XCTAssertNil(destination("Quillhaven food", in: "Quillhaven, Quillhaven, Quillhaven"),
                     "only names after a place preposition count")
    }

    func testPossessivesAndEndingsStillNameThePlace() {
        let text = "in Vellastra’s old town, to Vellastra, from Vellastra's harbour"
        XCTAssertEqual(destination("Vellastra's best food", in: text), "Vellastra")
        XCTAssertEqual(destination("Vellastran food", in: text), "Vellastra", "one letter more")
        XCTAssertEqual(destination("A Vellastrians guide", in: "in Vellastr, in Vellastr, in Vellastr"), nil, "four letters more")
        XCTAssertNil(destination("vellastra food", in: text), "a lower-case word in a title names no place")
        XCTAssertEqual(destination("VELLASTRA FOOD", in: text), "Vellastra")
        XCTAssertEqual(destination("Vellastra-Okerridge by rail", in: text), "Vellastra")
    }

    func testAccentsAndCaseAreFoldedAndTheUsualSpellingIsShown() {
        XCTAssertEqual(destination("Okerridge walks", in: "in Ökerridge, in Ökerridge, to Okerridge"), "Ökerridge")
    }

    func testTheMostWrittenWinsThenTheAlphabet() {
        let both = "in Lowmere, in Lowmere, in Lowmere, in Brackwyn, in Brackwyn, in Brackwyn"
        XCTAssertEqual(destination("Lowmere or Brackwyn", in: both + ", to Lowmere"), "Lowmere")
        XCTAssertEqual(destination("Lowmere or Brackwyn", in: both), "Brackwyn")
    }

    func testAWholeNameIsTheDestinationWhenTheTitleSaysIt() {
        let text = "in New Quillhaven, across to New Quillhaven, from New Quillhaven Airport"
        XCTAssertEqual(destination("New Quillhaven by bike", in: text), "New Quillhaven")
        XCTAssertEqual(destination("New Quillhaven's beaches", in: text), "New Quillhaven")
        XCTAssertEqual(destination("Quillhaven by bike", in: text), "Quillhaven", "the title does not say the whole name")
        XCTAssertEqual(destination("South Quillhaven by bike", in: "in South Quillhaven, in Quillhaven, to Quillhaven, from Quillhaven"),
                       "Quillhaven", "a name mostly written without the other word is itself")
        XCTAssertEqual(destination("Kettle Bay weekend", in: "in Kettle Bay, to Kettle Bay, from Kettle Bay"), "Kettle Bay")
    }

    func testWordsThatOnlyDescribeAPlaceAreNoDestination() {
        for word in ["North", "City", "Island", "Street"] {
            XCTAssertNil(destination("\(word) plans", in: "in Lowmere \(word), in \(word), to \(word), from \(word), in \(word)"), word)
        }
        XCTAssertNil(destination("Airport food", in: "at Airport, at Airport, at Airport"))
        XCTAssertNil(destination("Monday food", in: "in Monday, to Monday, from Monday"))
    }

    func testNamesArePooledOverTheConversationsThatReadLikeATrip() {
        let plan = chat(0, "Quillhaven with Ivo", reply: Self.travelTalk)
        XCTAssertEqual(tripTitles([plan]), [], "its own text never says the place")
        let sibling = chat(1, "Where to stay", reply: Self.dayPlan + "\nStay in Quillhaven, eat in Quillhaven, fly from Quillhaven.")
        XCTAssertEqual(Set(tripTitles([plan, sibling])), ["Quillhaven with Ivo", "Where to stay"],
                       "and the other, whose title names no place, is not put with it")
        let unrelated = chat(2, "Moving shop", reply: "In time: in Quillhaven, to Quillhaven, from Quillhaven.")
        XCTAssertEqual(tripTitles([plan, unrelated]), [], "a conversation that fails the first gate lends no names")
    }

    // MARK: - One trip, several conversations

    /// Three conversations about Quillhaven: a chat, a two-day plan, a list.
    private func quillhaven(from id: Int = 0) -> [ExportConversation] {
        [
            chat(id, "Quillhaven with Ivo", on: "2025-03-01", reply: Self.travelTalk + " Eat in Quillhaven."),
            chat(id + 1, "Quillhaven trip plan", on: "2025-04-01",
                 reply: "Book the flight to Quillhaven and a hotel in Quillhaven; the hotel is small.\nDay 1: Morrowdeep\nDay 2: Vellastra"),
            chat(id + 2, "Quillhaven hostels", on: "2025-05-01", reply: """
                Hostels near the ferry from Brackwyn to Fenmarrow:
                1. The hostel by the mill
                2. The hostel by the weir
                3. The hostel by the lake
                Each is near Lowmere.
                """),
        ]
    }

    func testThreeConversationsAboutOneTripAreOneRow() throws {
        let result = survey(quillhaven())
        let trip = try XCTUnwrap(result.trips.first)
        XCTAssertEqual(result.trips.count, 1)
        XCTAssertEqual(trip.title, "Quillhaven")
        XCTAssertEqual(trip.destination, "Quillhaven")
        XCTAssertEqual(trip.conversationIDs, [1, 2, 0], "the day plan before the longer list, then the one with neither")
        XCTAssertEqual(trip.date, date("2025-05-01T09:01:00Z"), "the latest of three past dates")
        XCTAssertEqual(trip.signals, [.dayHeadings(2), .places(8), .travelWords(3)], "days of one, places and travel of all")
        XCTAssertEqual(trip.score, 3 * 2 + 2 * 8 + 2 * 3)
        XCTAssertEqual(result.otherConversations, 0)
        XCTAssertTrue(ExportSurveyWording.detail(trip).hasPrefix("3 conversations · "), ExportSurveyWording.detail(trip))
    }

    func testOneConversationKeepsItsTitle() throws {
        let trip = try XCTUnwrap(survey([quillhaven()[1]]).trips.first)
        XCTAssertEqual(trip.title, "Quillhaven trip plan")
        XCTAssertNil(trip.destination)
        XCTAssertFalse(ExportSurveyWording.detail(trip).contains("conversations"))
    }

    func testTheSamePlaceTwoYearsApartIsTwoTrips() {
        let later = chat(9, "Quillhaven again", on: "2026-11-20", reply: Self.dayPlan)
        let result = survey(quillhaven() + [later])
        XCTAssertEqual(result.trips.map(\.title), ["Quillhaven again", "Quillhaven"], "recent before old")
        XCTAssertEqual(result.trips.map(\.conversationIDs.count), [1, 3])
    }

    func testTheGapIsBetweenNeighbours() {
        func pair(_ second: String) -> Int {
            let reply = Self.dayPlan + "\nin Quillhaven, in Quillhaven, in Quillhaven"
            return survey([chat(0, "Quillhaven one", on: "2025-01-01", reply: reply),
                           chat(1, "Quillhaven two", on: second, reply: reply)]).trips.count
        }
        XCTAssertEqual(pair("2025-06-30"), 1, "180 days")
        XCTAssertEqual(pair("2025-07-02"), 2, "182 days")
        // Each within reach of the next, though the first and last are nine months apart.
        let reply = Self.dayPlan + "\nin Quillhaven"
        let chain = ["2025-01-01", "2025-05-15", "2025-10-01"].enumerated().map {
            chat($0.offset, "Quillhaven \($0.offset)", on: $0.element, reply: reply)
        }
        XCTAssertEqual(survey(chain).trips.map(\.conversationIDs.count), [3])
    }

    func testAnUndatedConversationAndOneWithoutAPlaceStayAlone() {
        let undated = ExportConversation(id: 7, title: "Quillhaven some day", created: nil, updated: nil,
                                         turns: [.init(role: .assistant, text: Self.dayPlan, time: nil, wasCut: false)])
        let nowhere = [chat(8, "Trip notes", on: "2025-04-02", reply: Self.dayPlan),
                       chat(9, "Trip notes", on: "2025-04-03", reply: Self.dayPlan)]
        let result = survey(quillhaven() + [undated] + nowhere)
        XCTAssertEqual(result.trips.map(\.conversationIDs.count).sorted(), [1, 1, 1, 3])
        XCTAssertEqual(result.projects, [], "a trip that could not be grouped is still no project")
    }

    func testAGroupIsDatedByItsSoonestDateToCome() throws {
        let conversations = quillhaven() + [
            chat(3, "Quillhaven next year", on: "2025-06-01", reply: Self.dayPlan + "\nLeave on 2027-02-01."),
            chat(4, "Quillhaven flights", on: "2025-06-02", reply: Self.dayPlan + "\nLeave on 2027-01-20."),
        ]
        let trip = try XCTUnwrap(survey(conversations).trips.first)
        XCTAssertEqual(trip.conversationIDs.count, 5)
        XCTAssertEqual(trip.date, date("2027-01-20T00:00:00Z"))
        XCTAssertTrue(trip.signals.contains(.upcoming))
    }

    func testTheOrderOfTheExportMakesNoDifference() {
        let conversations = quillhaven() + [
            chat(3, "Brackwyn trip", on: "2025-03-01", reply: Self.dayPlan + "\nin Brackwyn, in Brackwyn"),
            chat(4, "Brackwyn food", on: "2025-03-01", reply: Self.dayPlan + "\nin Brackwyn"),
            chat(5, "Pocket router", on: "2025-03-01", reply: Self.travelTalk),
            chat(6, "Gears", on: "2025-03-01", reply: "Use a cone spanner."),
            chat(7, "Gears 2", on: "2025-03-01", reply: "Use a longer one."),
        ]
        let expected = survey(conversations)
        XCTAssertEqual(expected.trips.map(\.title), ["Quillhaven", "Brackwyn"])
        XCTAssertEqual(expected.trips.last?.conversationIDs, [3, 4], "alike in every way: the first in the export")
        for shift in 1..<conversations.count {
            let rotated = Array(conversations[shift...] + conversations[..<shift])
            XCTAssertEqual(survey(rotated), expected)
            XCTAssertEqual(survey(rotated.reversed()), expected)
        }
    }

    // MARK: - Language tasks are no projects

    private func visited(_ id: Int, _ title: String) -> ExportConversation {
        ExportConversation(id: id, title: title, created: date("2026-01-01T09:00:00Z"), updated: nil,
                           turns: (0..<6).map { .init(role: .wearer, text: "One more line.", time: date("2026-01-01T09:00:00Z")
                                                        + Double($0) * 86_400, wasCut: false) })
    }

    func testALanguageTaskIsNeverAProject() {
        let titles = ["Translate to Morrowdeepish", "Message translation", "Translating a letter", "Translator",
                      "Proofread my note", "Proofreading", "Rewrite this", "Rewording a message", "Reword it", "Grammar check"]
        let result = survey(titles.enumerated().map { visited($0.offset, $0.element) })
        XCTAssertEqual(result.projects, [])
        XCTAssertEqual(result.otherConversations, titles.count)

        let shared = survey([visited(0, "Translate to Morrowdeepish"), visited(1, "Translate to Morrowdeepish 2")])
        XCTAssertEqual(shared.projects, [], "nor are several with one title")
    }

    func testOtherTitlesAreStillProjects() {
        let result = survey([visited(0, "Shop sign"), visited(1, "Shop sign 2"), visited(2, "Transmission rebuild"),
                             visited(3, "Grammar for the newsletter")])
        XCTAssertEqual(Set(result.projects.map(\.title)), ["Shop sign 2", "Transmission rebuild", "Grammar for the newsletter"])
        let asked = ExportConversation(id: 4, title: "Shop letters", created: nil, updated: nil,
                                       turns: visited(4, "").turns.map { .init(role: .wearer, text: "Translate this.", time: $0.time, wasCut: false) })
        XCTAssertEqual(survey([asked]).projects.count, 1, "the title decides, never the messages")
    }
}
