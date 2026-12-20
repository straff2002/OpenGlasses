import XCTest
@testable import OpenGlasses

/// Plan NZ P2 — the survey: the invented exports give exactly the planted suggestions in the
/// stated order, whichever layout; each signal and threshold on its own; the order rule; the
/// search by title; and a hostile export that can at most be a suggestion.
@MainActor
final class ExportSurveyTests: XCTestCase {

    private typealias Fixtures = AssistantImportFixtures
    private typealias Survey = ExportSurvey

    private let now = Fixtures.surveyNow
    private let calendar = Fixtures.surveyCalendar

    private func survey(_ data: Data) throws -> ExportSurvey {
        let conversations = try ExportConversationReader.read(data: data).get().conversations
        let memory = (try? ExportArchiveReader.read(data: data).get())?.candidates ?? []
        return Survey.make(conversations: conversations, memory: memory, now: now, calendar: calendar)
    }

    private func date(_ iso: String) -> Date? { ExportConversationReader.isoDate(iso) }

    /// A conversation made in the test: `turns` as (role, text, seconds after `start`).
    private func conversation(_ id: Int, title: String = "Untitled plan", start: String = "2026-11-01T09:00:00Z",
                              turns: [(ExportConversation.Turn.Role, String, TimeInterval)]) -> ExportConversation {
        let begin = date(start) ?? now
        return ExportConversation(id: id, title: title, created: begin, updated: nil,
                                  turns: turns.map { .init(role: $0.0, text: $0.1, time: begin + $0.2, wasCut: false) })
    }

    /// A plan of `days` day headings, each naming one of the invented places, with travel words.
    private func tripReply(days: Int = 3, dated: String? = nil) -> String {
        let places = ["Quillhaven", "Morrowdeep", "Okerridge", "Vellastra", "Thistlewick"]
        var lines = ["Book the flight and the hotel; the hotel has parking."]
        for day in 1...days {
            lines.append("Day \(day): \(places[(day - 1) % places.count])")
        }
        if let dated { lines.append("You leave on \(dated).") }
        return lines.joined(separator: "\n")
    }

    /// The trip one conversation makes, or nil.
    private func trip(_ conversation: ExportConversation) -> (suggestion: ExportSurvey.Suggestion, timing: Int)? {
        Survey.trips(in: [conversation], now: now, calendar: calendar).first
    }

    // MARK: - The planted suggestions

    func testTheChatGPTExportGivesExactlyThePlantedSuggestionsInOrder() throws {
        let survey = try survey(try Fixtures.chatGPTSurvey())

        XCTAssertEqual(survey.trips.map(\.title), ["Quillhaven coast ride", "Vellastra rail week"],
                       "the trip planned for March 2027 above the one from 2024")
        XCTAssertEqual(survey.trips.map(\.conversationIDs), [[1], [2]])
        XCTAssertEqual(survey.trips.map(\.signals), [
            [.dayHeadings(3), .places(5), .travelWords(2), .upcoming],
            [.dayHeadings(4), .places(3), .travelWords(3)],
        ])
        XCTAssertEqual(survey.trips.map(\.score), [23, 24], "coming up first, whatever the score")
        XCTAssertEqual(survey.trips.map(\.date), [date("2027-03-14T00:00:00Z"), date("2024-05-14T00:00:00Z")],
                       "the first date written on or after the day each was planned")

        XCTAssertEqual(survey.projects.map(\.title), ["Workshop layout", "Tubeless Setup 2"])
        XCTAssertEqual(survey.projects.map(\.conversationIDs), [[3], [5, 4]], "a group's newest first")
        XCTAssertEqual(survey.projects.map(\.signals), [
            [.returnVisits(days: 6), .long],
            [.sharedTitle(conversations: 2)],
        ])
        XCTAssertEqual(survey.projects.map(\.score), [15, 10])
        XCTAssertEqual(survey.projects.map(\.date), [date("2026-11-02T18:00:30Z"), date("2026-07-01T12:05:00Z")])

        XCTAssertEqual(survey.suggestions.map(\.kind), [.trip, .trip, .project, .project])
        XCTAssertEqual(survey.conversationCount, 9)
        XCTAssertEqual(survey.otherConversations, 4, "invoice, chain, rainy day (its abandoned plan unread), shipping")
        XCTAssertEqual(survey.aboutYou, 1)
        XCTAssertEqual(survey.howYouLikeAnswers, 1)
    }

    func testTheClaudeExportGivesTheSameSuggestions() throws {
        let chatGPT = try survey(try Fixtures.chatGPTSurvey())
        let claude = try survey(try Fixtures.claudeSurveySingle())
        XCTAssertEqual(claude.suggestions, chatGPT.suggestions)
        XCTAssertEqual(claude.otherConversations, chatGPT.otherConversations)
        XCTAssertEqual(claude.memoryLines, Fixtures.claudeCandidates.count, "the memory file's lines")
        XCTAssertEqual(try survey(try Fixtures.claudeSurveyAllCategories()).suggestions, chatGPT.suggestions)
    }

    func testTheSurveyIsDeterministic() throws {
        let data = try Fixtures.chatGPTSurvey()
        XCTAssertEqual(try survey(data), try survey(data))
    }

    // MARK: - Trips

    func testATripNeedsAStayAWayThereAndAPlanOrPlaces() {
        let onlyTravel = conversation(0, turns: [(.wearer, "Is the flight before the hotel check-in? Which hotel?", 0)])
        XCTAssertNil(trip(onlyTravel), "no day plan and no places")
        let onlyDays = conversation(1, turns: [(.assistant, "Day 1: rest\nDay 2: ride\nDay 3: rest", 0)])
        XCTAssertNil(trip(onlyDays))
        let daysAndTravel = conversation(2, turns: [
            (.assistant, "Day 1: pack\nDay 2: flight out\nThen the hotel, and a hostel after.", 0)])
        XCTAssertEqual(trip(daysAndTravel)?.suggestion.signals.first,
                       .dayHeadings(2))
        let placesAndTravel = conversation(3, title: "Trip by ferry", turns: [
            (.wearer, "A ferry from Quillhaven to Morrowdeep, then on to Okerridge; a hotel there and a hostel after.", 0)])
        XCTAssertEqual(trip(placesAndTravel)?.suggestion.signals,
                       [.places(3), .travelWords(2), .recent], "dated by its last activity, 47 days ago")

        let oneStay = conversation(4, title: "Trip by ferry", turns: [
            (.wearer, "A ferry from Quillhaven to Morrowdeep, then on to Okerridge, and a hotel there.", 0)])
        XCTAssertNil(trip(oneStay), "somewhere to stay, mentioned once")
        let noWayThere = conversation(5, title: "Trip by ferry", turns: [
            (.wearer, "The hotel in Quillhaven, the hotel in Morrowdeep and the hotel in Okerridge.", 0)])
        XCTAssertNil(trip(noWayThere), "no way of getting there")
    }

    func testEverydayWorkWordsMakeNoTrip() {
        let work = conversation(0, title: "Trip wire", turns: [
            (.wearer, "Train the model on logs from Quillhaven, Morrowdeep and Okerridge. Close the ticket.", 0),
            (.assistant, "Check-in the change, then boarding the new hire. The hotel client and the hotel's site are next.", 60)])
        XCTAssertNil(trip(work),
                     "train, ticket, check-in and boarding are not ways of getting there")
    }

    func testDayHeadingsAreReadFromRepliesOnly() {
        let plan = "Day 1: Quillhaven\nDay 2: Morrowdeep\nflights, a hotel, then a hostel"
        let wearerPlan = conversation(0, title: "Trip plan", turns: [(.wearer, plan, 0)])
        XCTAssertNil(trip(wearerPlan),
                     "the wearer's own lines are no headings, which leaves the travel words alone")
        let reply = conversation(1, turns: [(.assistant, plan, 0)])
        XCTAssertEqual(trip(reply)?.suggestion.signals.first, .dayHeadings(2))
    }

    func testHeadings() {
        func read(_ line: String) -> (String, String?)? { Survey.Heading(line).map { ($0.marker, $0.place) } }
        XCTAssertEqual(read("Day 2: Morrowdeep")?.0, "day-2")
        XCTAssertEqual(read("Day 2: Morrowdeep")?.1, "morrowdeep")
        XCTAssertEqual(read("## **Day 3 – Okerridge to Vellastra**")?.1, "okerridge")
        XCTAssertEqual(read("1. Day 1: Vellastra")?.0, "day-1", "a list number is not a date")
        XCTAssertEqual(read("- Monday: Quillhaven")?.0, "weekday-monday")
        XCTAssertEqual(read("2027-03-14: Quillhaven")?.0, "date-2027-03-14")
        XCTAssertEqual(read("14/3: Okerridge")?.0, "date-14-3")
        XCTAssertEqual(read("14.03.2027 Okerridge")?.0, "date-14-03-2027")
        XCTAssertEqual(read("14th March")?.0, "date-3-14")
        XCTAssertEqual(read("March 14 – Quillhaven")?.0, "date-3-14", "either way round, one day")
        XCTAssertNil(read("Day 3: Ride the coast")?.1, "a sentence after the marker names no place")
        XCTAssertNil(read("Ride the coast road"))
        XCTAssertNil(read("1.5 km of gravel"))
        XCTAssertNil(read("Day 1 " + String(repeating: "and more ", count: 30)), "a long line is no heading")
    }

    func testPlaceNames() {
        XCTAssertEqual(Survey.placeNames(in: "Ride from Kettle Bay to Quillhaven in March, near the coast."),
                       ["kettle bay", "quillhaven"], "a month and a lower-case word are no place")
        XCTAssertEqual(Survey.placeNames(in: "Ride with Ivo to The Lodge."), [], "no preposition; a name that starts with an article")
        XCTAssertEqual(Survey.placeNames(in: "via Morrowdeep\nTake the train"), ["morrowdeep"], "a name stays on its line")
    }

    func testTravelWordsCountEachGroupOnce() {
        XCTAssertEqual(Survey.travelWords(in: ["A flight, two flights", "Flights again"]), ["flight"])
        XCTAssertEqual(Survey.travelWords(in: ["Check-in at the hostel; boarding pass ready"]),
                       ["hotel", "boarding pass"])
        XCTAssertEqual(Survey.travelWords(in: ["checklist, retrain, trainers, airports-only"]), [], "whole words only")
        XCTAssertEqual(Survey.travelWords(in: ["Train the model, close the ticket, check-in, boarding"]), [])
    }

    func testStayMentionsCountRepeats() {
        XCTAssertEqual(Survey.stayMentions(in: ["A hotel, two hotels", "then an Airbnb and a B&B"]), 4)
        XCTAssertEqual(Survey.stayMentions(in: ["Hotelier, motelling, accommodating"]), 0, "whole words only")
    }

    func testATripsDate() {
        let planned = conversation(0, start: "2026-11-01T09:00:00Z", turns: [
            (.assistant, "Last time was 3 May 2025. This time: 14 March, then 2026-12-20.", 0)])
        XCTAssertEqual(Survey.tripDate(planned, calendar: calendar), date("2026-12-20T00:00:00Z"),
                       "a date before the conversation is history, and 14 March with no year is 2027")
        let noYear = conversation(1, start: "2026-11-01T09:00:00Z", turns: [(.assistant, "Leave on 14 March.", 0)])
        XCTAssertEqual(Survey.tripDate(noYear, calendar: calendar), date("2027-03-14T00:00:00Z"))
        let farOff = conversation(2, start: "2026-11-01T09:00:00Z", turns: [(.assistant, "Retire by 2040-01-01.", 0)])
        XCTAssertNil(Survey.tripDate(farOff, calendar: calendar), "past the horizon")
    }

    func testTripsUpcomingThenRecentThenOld() {
        let old = conversation(0, title: "Old", start: "2024-01-01T09:00:00Z",
                               turns: [(.assistant, tripReply(days: 5), 0)])
        let recent = conversation(1, title: "Recent", start: "2026-11-01T09:00:00Z",
                                  turns: [(.assistant, tripReply(days: 2), 0)])
        let later = conversation(2, title: "Later", start: "2026-12-01T09:00:00Z",
                                 turns: [(.assistant, tripReply(days: 2, dated: "2027-05-01"), 0)])
        let sooner = conversation(3, title: "Sooner", start: "2026-12-01T09:00:00Z",
                                  turns: [(.assistant, tripReply(days: 2, dated: "2027-01-10"), 0)])
        let bigger = conversation(4, title: "Bigger", start: "2026-12-01T09:00:00Z",
                                  turns: [(.assistant, tripReply(days: 3, dated: "2027-06-01"), 0)])
        let survey = Survey.make(conversations: [old, recent, later, sooner, bigger], now: now, calendar: calendar)
        XCTAssertEqual(survey.trips.map(\.title), ["Bigger", "Sooner", "Later", "Recent", "Old"],
                       "upcoming (higher score, then soonest), then recent, then old whatever its score")
        XCTAssertEqual(survey.trips.last?.signals.contains(.upcoming), false)
        XCTAssertEqual(survey.trips.first { $0.title == "Recent" }?.signals.last, .recent)
    }

    // MARK: - Projects

    func testReturnVisitsNeedFourDays() {
        func visited(_ days: Int, id: Int, title: String) -> ExportConversation {
            conversation(id, title: title, turns: (0..<days).map { (.wearer, "More on it.", Double($0) * 86_400) })
        }
        let survey = Survey.make(conversations: [visited(3, id: 0, title: "Gears"), visited(4, id: 1, title: "Brakes")],
                                 now: now, calendar: calendar)
        XCTAssertEqual(survey.projects.map(\.conversationIDs), [[1]])
        XCTAssertEqual(survey.projects.first?.signals, [.returnVisits(days: 4)])
        XCTAssertEqual(survey.otherConversations, 1)
    }

    func testOnlyTheWearersOwnDaysCount() {
        let replies = conversation(0, turns: [(.wearer, "Start.", 0)]
                                   + (1...5).map { (.assistant, "Reply.", Double($0) * 86_400) })
        XCTAssertEqual(Survey.wearerDays([replies], calendar: calendar), 1)
    }

    func testNormalisedTitles() {
        XCTAssertEqual(Survey.normalisedTitle("Tubeless Setup 2"), "tubeless setup")
        XCTAssertEqual(Survey.normalisedTitle("tubeless setup"), "tubeless setup")
        XCTAssertEqual(Survey.normalisedTitle("Café plans – part 2"), "cafe plans")
        XCTAssertEqual(Survey.normalisedTitle("Shop (continued)"), "shop")
        XCTAssertNil(Survey.normalisedTitle("New chat"), "a provider's default title is never grouped")
        XCTAssertNil(Survey.normalisedTitle("Hi"))
        XCTAssertNil(Survey.normalisedTitle(""))
    }

    func testATripIsNeverAlsoAProject() {
        let trips = (0..<2).map {
            conversation($0, title: "Coast ride", start: "2026-12-01T09:00:00Z",
                         turns: [(.assistant, tripReply(days: 3, dated: "2027-02-01"), 0)])
        }
        let survey = Survey.make(conversations: trips, now: now, calendar: calendar)
        XCTAssertEqual(survey.trips.count, 2)
        XCTAssertEqual(survey.projects, [])
    }

    // MARK: - Search

    func testSearchByTitle() {
        let conversations = [
            conversation(0, title: "Café crawl in Quillhaven", start: "2026-01-01T00:00:00Z", turns: []),
            conversation(1, title: "Quillhaven tide times", start: "2026-06-01T00:00:00Z", turns: []),
            conversation(2, title: "Chain wear", start: "2026-07-01T00:00:00Z", turns: []),
        ]
        XCTAssertEqual(Survey.search("quillhaven", in: conversations).map(\.id), [1, 0], "newest first")
        XCTAssertEqual(Survey.search("CAFE quill", in: conversations).map(\.id), [0], "every word, accents ignored")
        XCTAssertEqual(Survey.search("  ", in: conversations), [])
        XCTAssertEqual(Survey.search("ferry", in: conversations), [])
    }

    // MARK: - Hostile text is data

    func testAHostileExportIsAtMostASuggestion() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = SemanticMemoryStore(directory: directory)
        let before = store.memories

        let result = PreparedExportSurvey.read(data: try Fixtures.chatGPTSurvey(hostile: true),
                                               now: now, calendar: calendar)
        let prepared = try result.get()
        XCTAssertEqual(prepared.survey.suggestions.map(\.title), ["Trip notes"],
                       "the trip-shaped conversation is one suggestion: a title, a date and signals")
        XCTAssertEqual(prepared.survey.suggestions.first?.kind, .trip)
        XCTAssertEqual(prepared.candidates, [], "no line of a conversation becomes a candidate fact")
        XCTAssertEqual(prepared.survey.memoryLines, 0)
        XCTAssertEqual(prepared.survey.otherConversations, 1, "the instruction-shaped title is a title")
        XCTAssertEqual(store.memories, before, "nothing is written to memory")
    }

    // MARK: - Patterns and words

    func testEveryPatternCompiles() {
        var patterns = Survey.Patterns.dayMarkers.map { $0.0 } + Survey.Patterns.travel.map { $0.1 }
        patterns += [Survey.Patterns.placeAfterMarker, Survey.Patterns.placeAfterPreposition,
                     Survey.Patterns.isoDate, Survey.Patterns.dayMonth, Survey.Patterns.monthDay,
                     Survey.Patterns.listNumber, Survey.Patterns.tripWord, Survey.Patterns.languageTask]
        XCTAssertTrue(patterns.allSatisfy(\.compiled))
    }

    func testMonthNames() {
        XCTAssertEqual(Survey.Words.month("March"), 3)
        XCTAssertEqual(Survey.Words.month("sept"), 9)
        XCTAssertEqual(Survey.Words.month("Dec"), 12)
        XCTAssertNil(Survey.Words.month("ma"))
    }

    func testTheSummarySaysOnlyCountsAboveZero() throws {
        let summary = ExportSurveyWording.summary(ShownSuggestions(try survey(try Fixtures.chatGPTSurvey())))
        XCTAssertTrue(summary.contains("2 trips"), summary)
        XCTAssertTrue(summary.contains("2 projects"), summary)
        XCTAssertTrue(summary.contains("2 lines about you"), summary)
        XCTAssertTrue(summary.contains("4 other conversations"), summary)
        let none = Survey.make(conversations: [conversation(0, turns: [])], now: now, calendar: calendar)
        XCTAssertFalse(ExportSurveyWording.summary(ShownSuggestions(none)).contains("trips"))
    }
}
